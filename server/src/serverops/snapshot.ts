import { user } from '@schema';
import { eq } from 'void/db';
import type { PullScopeRow, ScopeStub } from '../scope/api';
import { canManageListLifecycle, hasWriteRole, roleOf } from '../sync/access';
import { entityIdFromDbRow, type MembershipRole } from '../sync/entities';
import { executeSyncPull, type PullMemberRow } from '../sync/pull';
import type { AppDb } from '../appDb';
import { userScope } from '../sync/scopeName';
import type { WriteOutcome } from './writer';

/**
 * Rows per scope per page. Each page is a full D1 + Scope round trip (~0.5-1 s in production),
 * so this fits the largest account (about 1,400 rows in 2026-11) in one page. Kept at 2000, not
 * higher: pullScope loads up to limit+1 rows per entity before its size budget trims the page.
 * Raise only after every Scope DO runs the budget (Workers and DOs roll out independently).
 */
const PULL_LIMIT = 2000;
/** Safety valve: a scope that keeps reporting hasMore without advancing its cursor is a bug. */
const MAX_PAGES = 1000;

type EntityName = Extract<PullScopeRow, { row: unknown }>['entity'];

export interface SnapshotRow {
  entity: EntityName;
  scope: string;
  row: Record<string, unknown>;
  clocks: Record<string, string>;
  serverSeq: number;
}

export interface Snapshot {
  userId: string;
  meMemberId: string | null;
  inboxProjectId: string | null;
  memberships: Map<string, MembershipRole>;
  /** Raw rows, including trashed (deletedAt) and tombstones (purgedAt); `gone` rows are dropped. */
  rows(entity: EntityName): SnapshotRow[];
  findRow(entity: EntityName, id: string): SnapshotRow | undefined;
  liveProjects(): SnapshotRow[];
  liveTasks(): SnapshotRow[];
  canWrite(projectId: string): boolean;
}

function isAbsent(row: Record<string, unknown>, ...fields: string[]): boolean {
  return fields.every((f) => row[f] === undefined || row[f] === null);
}

export async function loadSnapshot(
  db: AppDb,
  userId: string,
  getScopeStub: (scope: string) => Pick<ScopeStub, 'pull' | 'purgeProject'>,
  pageLimit: number = PULL_LIMIT,
): Promise<Snapshot> {
  const byEntity = new Map<EntityName, Map<string, SnapshotRow>>();
  const cursors: Record<string, number> = {};
  const memberships = new Map<string, MembershipRole>();
  let pullMembers: PullMemberRow[] = [];
  const inProgress = new Set<string>();

  for (let page = 0; page < MAX_PAGES; page += 1) {
    const res = await executeSyncPull(db, {
      userId,
      cursors,
      limit: pageLimit,
      getScopeStub,
    });
    if (page === 0) {
      for (const m of res.memberships) memberships.set(m.projectId, m.role);
      pullMembers = res.members;
    }
    inProgress.clear();
    for (const s of res.scopes) {
      for (const r of s.rows) {
        let bucket = byEntity.get(r.entity);
        if (!bucket) {
          bucket = new Map();
          byEntity.set(r.entity, bucket);
        }
        if ('gone' in r) {
          bucket.delete(r.entityId);
          continue;
        }
        const id = entityIdFromDbRow(r.entity, r.row);
        bucket.set(id, {
          entity: r.entity,
          scope: s.scope,
          row: r.row,
          clocks: r.clocks,
          serverSeq: r.serverSeq,
        });
      }
      cursors[s.scope] = s.cursor;
      if (s.hasMore) inProgress.add(s.scope);
    }
    if (inProgress.size === 0) break;
    if (page === MAX_PAGES - 1) throw new Error('snapshot pagination did not converge');
  }

  const userRows = (await db
    .select({ meMemberId: user.meMemberId })
    .from(user)
    .where(eq(user.id, userId))) as Array<{ meMemberId: string | null }>;
  const meMemberId =
    userRows[0] && typeof userRows[0].meMemberId === 'string' ? userRows[0].meMemberId : null;

  // Co-members arrive in executeSyncPull's `members` directory (member is owner-only in Scope DO),
  // mirroring SyncEngine: D1 user profiles populate non-me rows while the caller's own row stays from scope.
  if (pullMembers.length > 0) {
    let memberBucket = byEntity.get('member');
    if (!memberBucket) {
      memberBucket = new Map();
      byEntity.set('member', memberBucket);
    }
    for (const m of pullMembers) {
      if (m.id === meMemberId) continue;
      memberBucket.set(m.id, {
        entity: 'member',
        scope: '',
        row: {
          id: m.id,
          name: m.name,
          initial: m.initial,
          color: m.color,
          avatarUrl: m.avatarUrl,
          isMe: false,
          createdAt: m.createdAt,
          updatedAt: m.updatedAt,
        },
        clocks: {},
        serverSeq: 0,
      });
    }
  }

  const ownScope = userScope(userId);
  // Same definition as the Scope DO's getInboxProjectId (login/refresh): own scope, isInbox, not
  // trashed or purged, lowest serverSeq when there are several.
  let inboxSeq = Infinity;
  let inboxProjectId: string | null = null;
  for (const p of byEntity.get('project')?.values() ?? []) {
    if (
      p.scope === ownScope &&
      p.row.isInbox === true &&
      isAbsent(p.row, 'deletedAt', 'purgedAt') &&
      p.serverSeq < inboxSeq
    ) {
      inboxSeq = p.serverSeq;
      inboxProjectId = String(p.row.id);
    }
  }

  const rows = (entity: EntityName) => [...(byEntity.get(entity)?.values() ?? [])];
  const findRow = (entity: EntityName, id: string) => byEntity.get(entity)?.get(id);
  const liveProjects = () =>
    rows('project').filter((p) => isAbsent(p.row, 'deletedAt', 'archivedAt', 'purgedAt'));

  return {
    userId,
    meMemberId,
    inboxProjectId,
    memberships,
    rows,
    findRow,
    liveProjects,
    liveTasks() {
      const live = new Set(liveProjects().map((p) => String(p.row.id)));
      return rows('task').filter(
        (t) => isAbsent(t.row, 'deletedAt', 'purgedAt') && live.has(String(t.row.projectId)),
      );
    },
    canWrite(projectId: string) {
      // Pulls never return purged lists' memberships, so the role decides; the Scope DO re-checks.
      return hasWriteRole(memberships, projectId);
    },
  };
}

/** The snapshot user's membership role on `projectId`, or undefined when not a member. */
export function snapshotRole(snapshot: Snapshot, projectId: string): MembershipRole | undefined {
  return roleOf(snapshot.memberships, projectId);
}

/** Whether the snapshot user may change `projectId`'s lifecycle (trash, restore, archive, delete). */
export function canManageLifecycle(snapshot: Snapshot, projectId: string): boolean {
  return canManageListLifecycle(roleOf(snapshot.memberships, projectId));
}

/** The snapshot plus rows created by a write, so a result can show new tasks and checklist items. */
export function withCreated(snapshot: Snapshot, outcomes: readonly WriteOutcome[]): Snapshot {
  const created: SnapshotRow[] = outcomes
    .filter((o) => o.row && !snapshot.findRow(o.entity, o.entityId))
    .map((o) => ({ entity: o.entity, scope: '', row: o.row!, clocks: o.clocks, serverSeq: 0 }));
  const keyOf = (r: SnapshotRow) => entityIdFromDbRow(r.entity, r.row);
  return {
    ...snapshot,
    rows: (entity) => [...snapshot.rows(entity), ...created.filter((r) => r.entity === entity)],
    findRow: (entity, id) => snapshot.findRow(entity, id) ?? created.find((r) => r.entity === entity && keyOf(r) === id),
  };
}
