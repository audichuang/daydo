// Server-side writer for MCP tools and ICS sync (spec/mcp.md 6.2): turns write intents into
// sync ops, pushes them through executeParsedSyncPush and reports the server's answer per intent.
import { parseReminder } from '../domain/reminders';
import { MAX_INTERVAL, parseWritableRecurrence } from '../domain/recurrence';
import { isValidDay, isValidTimeZone } from '../domain/schedule';
import { isGeneratedKeyValid } from '../domain/sortKey';
import { formatSubscriptionForMcp } from '../domain/subscription';
import { uuidv7 } from '../domain/uuid';
import { MAX_ATTACHMENT_BYTES } from '../attachments/r2';
import {
  SCHEDULE_FIELDS,
  SCHEDULE_FIELD_SET,
  SUBSCRIPTION_GUARDED_FIELDS,
  isTaskChildEntity,
  missingRequiredFields,
} from '../sync/entities';
import {
  SERVER_HLC_DEVICE_ID,
  formatHlc,
  normalizeHlc,
  parseHlc,
  type Hlc,
  type ServerHlcClock,
} from '../sync/hlc';
import { MAX_OPS_PER_PUSH, toEnvelope, type OpEnvelope } from '../sync/envelope';
import type { AppDb } from '../appDb';
import { executeParsedSyncPush } from '../sync/push';
import type { ScopeStub } from '../scope/api';
import { serverClock } from '../sync/serverClock';
import type { Snapshot } from './snapshot';
import { isNil, sameValue } from './values';

export const NO_DATA_MESSAGE = '請先在 DayDo App 登入並同步一次';

export type WritableEntity = 'project' | 'task' | 'checklistItem' | 'tag' | 'attachment';

export interface WriteIntent {
  entity: WritableEntity;
  /** Entity key (`name` for tags). New ids are UUIDv7 chosen by the caller. */
  entityId: string;
  /** Values to write. A new row needs every non-nullable field; an existing row gets only this delta. */
  set: Record<string, unknown>;
  /** Fields copied as-is from an existing row (e.g. a completed copy's sortKey); skipped by value checks. */
  verbatim?: readonly string[];
  /** Bump an existing row's updatedAt even when `set` changes nothing else. */
  touch?: boolean;
}

export interface WriteOptions {
  /**
   * Time (epoch ms) for the createdAt/updatedAt stamps the writer fills in. Callers pass the
   * value they also wrote into deletedAt or completedAt. HLCs and opIds always use the wall clock.
   */
  nowMs: number;
}

export interface WriterDeps {
  /** `AppDeps.db` (first-primary D1 session). */
  db: AppDb;
  userId: string;
  deviceId: 'mcp' | 'ics';
  getScopeStub: (scope: string) => ScopeStub;
  /** Defaults to the isolate-wide clock shared with /sync/push. */
  clock?: ServerHlcClock;
}

/**
 * applied: every written field is in the server row.
 * purged: the server holds a tombstone for this id (the row carries purgedAt).
 * unapplied: some fields lost LWW to a newer device edit; nothing is resent.
 * rejected: the server refused the op (reason passed through, e.g. Forbidden).
 * skipped: not sent because an earlier chunk failed (writeOrThrow only).
 * writeOrThrow treats purged, unapplied and rejected as failures.
 */
export type WriteStatus = 'applied' | 'purged' | 'unapplied' | 'rejected' | 'skipped';

export interface WriteOutcome {
  entity: WritableEntity;
  entityId: string;
  status: WriteStatus;
  /** Server row from the push response (never the value we meant to write). */
  row: Record<string, unknown> | null;
  clocks: Record<string, string>;
  reason?: string;
  unappliedFields?: string[];
}

/** A bad value caught before anything was pushed. */
export class WriteValidationError extends Error {
  readonly field: string;
  constructor(field: string, message: string) {
    super(message);
    this.name = 'WriteValidationError';
    this.field = field;
  }
}

/** A rejected or partly unapplied op, carrying the server's row. */
export class WriteError extends Error {
  readonly outcome: WriteOutcome;
  constructor(outcome: WriteOutcome) {
    super(describeFailure(outcome));
    this.name = 'WriteError';
    this.outcome = outcome;
  }
}

function sanitizeRowForError(
  entity: WritableEntity,
  row: Record<string, unknown> | null,
): Record<string, unknown> | null {
  if (row === null || entity !== 'task' || !Object.hasOwn(row, 'subscription')) return row;
  return {
    ...row,
    subscription: formatSubscriptionForMcp(row.subscription),
  };
}

function describeFailure(o: WriteOutcome): string {
  const target = `${o.entity} ${o.entityId}`;
  if (o.status === 'purged') {
    return `${target} was permanently deleted; nothing was written. Re-read and retry.`;
  }
  if (o.status === 'unapplied') {
    return (
      `${target}: fields not applied because a newer edit from another device won: ` +
      `${(o.unappliedFields ?? []).join(', ')}. Re-read and retry. Server row: ${JSON.stringify(sanitizeRowForError(o.entity, o.row))}`
    );
  }
  return `${target} rejected: ${o.reason ?? 'unknown reason'}`;
}

/** Accounts without a bound member or inbox have never synced from the App; the server does not create them. */
export function assertHasData(snapshot: Snapshot): void {
  if (snapshot.meMemberId === null || snapshot.inboxProjectId === null) {
    throw new Error(NO_DATA_MESSAGE);
  }
}

const WRITABLE = new Set<string>(['project', 'task', 'checklistItem', 'tag', 'attachment']);
const PRIORITIES = new Set([0, 1, 3, 5]);

interface PlannedOp {
  index: number;
  intent: WriteIntent;
  op: {
    opId: string;
    hlc: string;
    entity: WritableEntity;
    entityId: string;
    op: 'upsert';
    fields: string[];
    row: Record<string, unknown>;
  };
  /** `op` validated once here; the push path reuses it instead of validating again. */
  envelope: OpEnvelope;
}

function keyField(entity: WritableEntity): string {
  return entity === 'tag' ? 'name' : 'id';
}

function maxClockMs(clocks: Record<string, string>): number {
  let max = 0;
  for (const raw of Object.values(clocks)) {
    const h = parseHlc(raw);
    if (h && h.ms > max) max = h.ms;
  }
  return max;
}

function isMinute(v: unknown): boolean {
  return typeof v === 'number' && Number.isInteger(v) && v >= 0 && v <= 1439;
}

/** spec/mcp.md 6.2: the server push only checks types, so domain ranges are enforced here. */
function validateValues(
  intent: WriteIntent,
  current: Record<string, unknown> | undefined,
  snapshot: Snapshot,
): void {
  const { entity, set } = intent;
  const verbatim = new Set(intent.verbatim ?? []);
  const touched = Object.keys(set).filter((f) => !verbatim.has(f));
  const fail = (field: string, why: string): never => {
    throw new WriteValidationError(field, `Invalid ${entity}.${field}: ${why}`);
  };

  for (const field of touched) {
    const v = set[field];
    switch (field) {
      case 'priority':
        if (entity === 'task' && !PRIORITIES.has(v as number)) fail(field, 'must be 0, 1, 3 or 5');
        break;
      case 'status':
        if (entity === 'task' && v !== 0 && v !== 2) fail(field, 'must be 0 or 2');
        if (entity === 'checklistItem' && v !== 0 && v !== 1) fail(field, 'must be 0 or 1');
        break;
      case 'startDay':
      case 'endDay':
        if (!isNil(v) && !(typeof v === 'string' && isValidDay(v))) {
          fail(field, 'must be a real YYYY-MM-DD day');
        }
        break;
      case 'startMinute':
      case 'endMinute':
        if (!isNil(v) && !isMinute(v)) fail(field, 'must be an integer in 0-1439');
        break;
      case 'timeZone':
        if (!isNil(v) && !(typeof v === 'string' && isValidTimeZone(v))) {
          fail(field, 'must be an IANA time zone name');
        }
        break;
      case 'sortKey':
        if (!(typeof v === 'string' && isGeneratedKeyValid(v))) {
          fail(field, 'must match ^[0-9a-z]*[1-9a-z]$');
        }
        break;
      case 'reminders':
        if (
          entity === 'task' &&
          !(Array.isArray(v) && v.every((r) => typeof r === 'string' && parseReminder(r) !== null))
        ) {
          fail(field, 'every reminder must be a valid trigger');
        }
        break;
      case 'repeatRule':
        if (!isNil(v) && !(typeof v === 'string' && parseWritableRecurrence(v) !== null)) {
          fail(field, `unsupported RRULE or INTERVAL above ${MAX_INTERVAL}`);
        }
        break;
      case 'ownerId':
        if (entity === 'project' && v !== snapshot.meMemberId) fail(field, 'must be your member id');
        break;
      case 'isInbox':
        if (entity === 'project' && v !== false) fail(field, 'must be false');
        break;
      case 'size':
        if (
          entity === 'attachment' &&
          (typeof v !== 'number' || !Number.isInteger(v) || v < 0 || v > MAX_ATTACHMENT_BYTES)
        ) {
          fail(field, `must be an integer in 0-${MAX_ATTACHMENT_BYTES}`);
        }
        break;
      case 'fileName':
      case 'mimeType':
        if (entity === 'attachment' && (typeof v !== 'string' || v.trim() === '')) {
          fail(field, 'must be a non-empty string');
        }
        break;
      default:
        break;
    }
  }

  if (entity !== 'task') return;
  const all = Object.keys(set);
  const merged = { ...current, ...set };
  if (all.includes('status') || all.includes('completedAt')) {
    if ((merged.status === 2) !== !isNil(merged.completedAt)) {
      fail('completedAt', 'must be set exactly when status is 2');
    }
  }
  if (all.some((f) => SCHEDULE_FIELD_SET.has(f) || f === 'reminders' || f === 'repeatRule')) {
    if (isNil(merged.startDay)) {
      const reminders = merged.reminders;
      if (Array.isArray(reminders) && reminders.length > 0) {
        fail('reminders', 'must be empty without a schedule');
      }
      if (!isNil(merged.repeatRule)) fail('repeatRule', 'must be null without a schedule');
    }
  }
}

/**
 * The intent's values plus the stamps the caller left out: a new row gets createdAt and updatedAt,
 * an existing row with a delta (or `touch`) gets an updatedAt past its current one.
 */
function stampedSet(
  intent: WriteIntent,
  current: Record<string, unknown> | undefined,
  nowMs: number,
): Record<string, unknown> {
  const set = { ...intent.set };
  if (!current) {
    if (set.createdAt === undefined) set.createdAt = nowMs;
    if (set.updatedAt === undefined) set.updatedAt = nowMs;
    return set;
  }
  if (set.updatedAt !== undefined) return set;
  const key = keyField(intent.entity);
  const hasDelta = Object.keys(set).some((f) => f !== key && f !== 'createdAt');
  if (hasDelta || intent.touch) set.updatedAt = Math.max(nowMs, Number(current.updatedAt ?? 0) + 1);
  return set;
}

function planOps(
  snapshot: Snapshot,
  intents: readonly WriteIntent[],
  clock: ServerHlcClock,
  stampMs: number,
  deviceId: 'mcp' | 'ics',
): PlannedOp[] {
  const nowMs = Date.now();
  const lastHlc = new Map<string, Hlc>();
  const planned = intents.map((intent, index): PlannedOp => {
    const { entity, entityId } = intent;
    if (!WRITABLE.has(entity)) {
      throw new WriteValidationError('entity', `Writer does not handle ${String(entity)}`);
    }
    const key = keyField(entity);
    if (!isNil(intent.set[key]) && intent.set[key] !== entityId) {
      throw new WriteValidationError(key, `${entity}.${key} does not match ${entityId}`);
    }
    const current = snapshot.findRow(entity, entityId);
    const set = stampedSet(intent, current?.row, stampMs);

    let fields: string[];
    const row: Record<string, unknown> = {};
    if (current) {
      // Delta only: re-sending the key and every required field would make push treat
      // a row homed in another scope as a foreign create (id-in-other-scope).
      fields = Object.keys(set).filter((f) => f !== key && f !== 'createdAt');
      for (const f of fields) row[f] = set[f];
    } else {
      Object.assign(row, set);
      fields = Object.keys(row).filter((f) => f !== key);
      const missing = missingRequiredFields(entity, [key, ...fields]);
      if (missing.length > 0) {
        throw new WriteValidationError(
          missing[0] ?? key,
          `New ${entity} ${entityId} is missing required fields: ${missing.join(', ')}`,
        );
      }
      fields.unshift(key);
    }
    row[key] = entityId;

    // mergeOp rewrites all five schedule fields from op.row when any is listed,
    // so the untouched ones carry the current values (absent = null).
    if (entity === 'task' && fields.some((f) => SCHEDULE_FIELD_SET.has(f))) {
      for (const sf of SCHEDULE_FIELDS) {
        if (fields.includes(sf)) continue;
        fields.push(sf);
        const cur = current?.row[sf];
        if (!isNil(cur)) row[sf] = cur;
      }
    }
    // Subscription-aware writes (MCP) always include `subscription` in `fields` when touching any
    // subscription-guarded field on a task that is or was a subscription, so Scope accepts the op.
    // ICS is intentionally not subscription-aware so an incompatible feed update to a converted
    // subscription is rejected per-item by Scope rather than corrupting it or failing the batch.
    if (
      deviceId !== 'ics' &&
      entity === 'task' &&
      current &&
      (!isNil(current.row.subscription) || !isNil(set.subscription)) &&
      fields.some((f) => SUBSCRIPTION_GUARDED_FIELDS.has(f)) &&
      !fields.includes('subscription')
    ) {
      fields.push('subscription');
      if (!isNil(current.row.subscription)) {
        row.subscription = current.row.subscription;
      }
    }
    if (fields.length === 0) {
      throw new WriteValidationError(key, `Nothing to write for ${entity} ${entityId}`);
    }

    validateValues(intent, current?.row, snapshot);

    const rowKey = `${entity}:${entityId}`;
    const prev = lastHlc.get(rowKey);
    let hlc: Hlc;
    if (prev) {
      hlc = normalizeHlc({ ms: prev.ms, counter: prev.counter + 1, deviceId: SERVER_HLC_DEVICE_ID });
    } else if (current) {
      hlc = {
        ms: Math.max(nowMs, maxClockMs(current.clocks)) + 1,
        counter: 0,
        deviceId: SERVER_HLC_DEVICE_ID,
      };
    } else {
      hlc = parseHlc(clock.tick(nowMs))!;
    }
    lastHlc.set(rowKey, hlc);

    const op = {
      opId: uuidv7(nowMs),
      hlc: formatHlc(hlc),
      entity,
      entityId,
      op: 'upsert' as const,
      fields,
      row,
    };
    const envelope = toEnvelope(op);
    if (!envelope.validated.ok) {
      throw new WriteValidationError(key, `Invalid ${entity} ${entityId}: ${envelope.validated.reason}`);
    }
    return { index, intent, op, envelope };
  });

  // Stable: child rows go last so a child never precedes its task in a chunk or lands in an
  // earlier chunk; everything else keeps caller order (delete_project trashes tasks before the list).
  const rank = (e: WritableEntity) => (isTaskChildEntity(e) ? 1 : 0);
  return planned
    .map((p, order) => ({ p, order }))
    .sort((a, b) => rank(a.p.op.entity) - rank(b.p.op.entity) || a.order - b.order)
    .map(({ p }) => p);
}

function classify(
  p: PlannedOp,
  result: { status: string; reason?: string; row: Record<string, unknown> | null; clocks: Record<string, string> } | undefined,
): WriteOutcome {
  const base = { entity: p.op.entity, entityId: p.op.entityId };
  if (!result) {
    return { ...base, status: 'rejected', row: null, clocks: {}, reason: 'No result from server' };
  }
  const row = result.row;
  const clocks = result.clocks ?? {};
  if (result.status === 'rejected') {
    return { ...base, status: 'rejected', row, clocks, reason: result.reason ?? 'Rejected' };
  }
  if (!row) {
    return { ...base, status: 'rejected', row: null, clocks, reason: 'Row is no longer visible' };
  }
  if (!isNil(row.purgedAt)) {
    return { ...base, status: 'purged', row, clocks };
  }
  const key = keyField(p.op.entity);
  const lost = p.op.fields.filter((f) => f !== key && !sameValue(p.op.row[f], row[f]));
  if (lost.length > 0) {
    return { ...base, status: 'unapplied', row, clocks, unappliedFields: lost };
  }
  return { ...base, status: 'applied', row, clocks };
}

function isFailure(o: WriteOutcome): boolean {
  return o.status === 'rejected' || o.status === 'unapplied' || o.status === 'purged';
}

/**
 * Pushes the intents (validated up front, nothing sent on a bad value) and returns one outcome
 * per intent, in intent order.
 *
 * Snapshot contract: existing rows in `snapshot` are refreshed in place from each push response
 * (row and clocks); newly created rows are not inserted into `snapshot` and are returned only in
 * the outcomes (merge them with `withCreated`). Callers that need pre-write values across pushes
 * must copy them before pushing.
 */
export async function pushIntents(
  deps: WriterDeps,
  snapshot: Snapshot,
  intents: readonly WriteIntent[],
  options: WriteOptions & { stopOnFailure?: boolean },
): Promise<WriteOutcome[]> {
  assertHasData(snapshot);
  const clock = deps.clock ?? serverClock;
  const plan = planOps(snapshot, intents, clock, options.nowMs, deps.deviceId);
  const outcomes: WriteOutcome[] = intents.map((i) => ({
    entity: i.entity,
    entityId: i.entityId,
    status: 'skipped',
    row: null,
    clocks: {},
  }));

  for (let start = 0; start < plan.length; start += MAX_OPS_PER_PUSH) {
    const chunk = plan.slice(start, start + MAX_OPS_PER_PUSH);
    const res = await executeParsedSyncPush(deps.db, {
      userId: deps.userId,
      deviceId: deps.deviceId,
      envelopes: chunk.map((p) => p.envelope),
      getScopeStub: deps.getScopeStub,
      clock,
    });
    let failed = false;
    chunk.forEach((p, j) => {
      const outcome = classify(p, res.results[j]);
      outcomes[p.index] = outcome;
      if (isFailure(outcome)) failed = true;
      if (outcome.row) {
        const cached = snapshot.findRow(p.op.entity, p.op.entityId);
        if (cached) {
          cached.row = outcome.row;
          cached.clocks = outcome.clocks;
        }
      }
    });
    if (failed && options.stopOnFailure) break;
  }
  return outcomes;
}

/**
 * Tool-layer variant: stops after the first chunk with a failure and throws a WriteError for the
 * first failing intent (callers that handle tombstones themselves use pushIntents).
 */
export async function writeOrThrow(
  deps: WriterDeps,
  snapshot: Snapshot,
  intents: readonly WriteIntent[],
  options: WriteOptions,
): Promise<WriteOutcome[]> {
  const outcomes = await pushIntents(deps, snapshot, intents, { ...options, stopOnFailure: true });
  const failure = outcomes.find(isFailure);
  if (failure) throw new WriteError(failure);
  return outcomes;
}
