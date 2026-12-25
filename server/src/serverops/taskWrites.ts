// Task writes shared by the MCP task tools and the ICS engine, following the App's LocalDayDoAPI:
// which lists take task writes, where a new task sorts, the intents for create, edit, complete,
// trash and move, and the completion of a repeating task's occurrence. Callers own argument
// parsing, error wording and result formatting.
import { nextOccurrenceOnOrAfter, type Recurrence } from '../domain/recurrence';
import { movedSchedule, wallClockAt, type Schedule } from '../domain/schedule';
import { after, before, between } from '../domain/sortKey';
import type { NormalizedTag } from '../domain/tags';
import { uuidv5, uuidv7 } from '../domain/uuid';
import { ENTITY_FIELDS } from '../sync/entities';
import { userScope } from '../sync/scopeName';
import type { Snapshot, SnapshotRow } from './snapshot';
import { bySortKey, compareKeys, isLiveRow, isNil, rowSchedule, sameSchedule, scheduleColumns } from './values';
import { pushIntents, WriteError, writeOrThrow, type WriteIntent, type WriteOutcome, type WriterDeps } from './writer';

// MARK: - Lists

/** Why tasks of a list may not be written: unknown, trashed or purged; archived; or read-only. */
export type TaskListDenial = 'missing' | 'archived' | 'read-only';

/**
 * Why the caller may not add or change tasks in `projectId`, or null when it may. Each caller
 * decides about archived lists: MCP treats them as unknown (as list_projects hides them), an ICS
 * subscription keeps syncing into them (`allowArchived`). Existence is checked before the role.
 */
export function taskListDenial(
  snapshot: Snapshot,
  projectId: string,
  options: { allowArchived?: boolean } = {},
): TaskListDenial | null {
  const project = snapshot.findRow('project', projectId)?.row;
  if (!project || !isLiveRow(project)) return 'missing';
  if (!options.allowArchived && !isNil(project.archivedAt)) return 'archived';
  return snapshot.canWrite(projectId) ? null : 'read-only';
}

/** The smallest sortKey among the list's task rows, trashed and completed included (the App's MIN(sortKey)). */
export function firstTaskSortKey(snapshot: Snapshot, projectId: string): string | null {
  return snapshot
    .rows('task')
    .filter((t) => t.row.projectId === projectId && typeof t.row.sortKey === 'string' && t.row.sortKey !== '')
    .map((t) => String(t.row.sortKey))
    .reduce<string | null>((a, b) => (a === null || compareKeys(b, a) < 0 ? b : a), null);
}

// MARK: - Intents

/** Columns every new task carries. */
export interface NewTaskColumns {
  projectId: string;
  title: string;
  content: string;
  priority: number;
  reminders: readonly string[];
  tags: readonly string[];
  sortKey: string;
}

/**
 * A new open task. `extra` columns (schedule, repeatRule, importNote) follow the base ones; a column
 * left out stays unset, as in the App's op.
 */
export function createTaskIntent(id: string, columns: NewTaskColumns, extra: Record<string, unknown> = {}): WriteIntent {
  const { projectId, title, content, priority, reminders, tags, sortKey } = columns;
  return {
    entity: 'task',
    entityId: id,
    set: { id, projectId, title, content, priority, status: 0, reminders, tags, sortKey, ...extra },
  };
}

/** Changed columns of an existing task. */
export function patchTaskIntent(id: string, set: Record<string, unknown>): WriteIntent {
  return { entity: 'task', entityId: id, set };
}

/** The completion columns travel together: completedBy is null when no member completed it (ICS). */
export function completedFields(nowMs: number, completedBy: string | null) {
  return { status: 2, completedAt: nowMs, completedBy };
}

export function reopenedFields() {
  return { status: 0, completedAt: null, completedBy: null };
}

export function completeTaskIntent(id: string, nowMs: number, completedBy: string | null): WriteIntent {
  return patchTaskIntent(id, completedFields(nowMs, completedBy));
}

export function uncompleteTaskIntent(id: string): WriteIntent {
  return patchTaskIntent(id, reopenedFields());
}

/** Restores a trashed task, optionally moving it (e.g. to the inbox when its original list is gone). */
export function restoreTaskIntent(id: string, projectId?: string): WriteIntent {
  return patchTaskIntent(id, {
    deletedAt: null,
    ...(projectId !== undefined && { projectId }),
  });
}

/** A soft delete: the task goes to the trash, where the App can restore it. */
export function trashTaskIntent(id: string, nowMs: number): WriteIntent {
  return patchTaskIntent(id, { deletedAt: nowMs });
}

/** Trashes the list's live tasks, then the list itself (MCP delete_project). Returns the number of tasks trashed. */
export async function trashProjectWithTasks(deps: WriterDeps, snapshot: Snapshot, projectId: string, nowMs: number): Promise<number> {
  const tasks = snapshot.rows('task').filter((t) => t.row.projectId === projectId && isLiveRow(t.row));
  // Tasks in their own push first: they may live in other members' scopes, which one push
  // does not apply atomically. The list goes only once every task is trashed, so a failed
  // run leaves the list live and a retry can finish it.
  if (tasks.length > 0) {
    await writeOrThrow(deps, snapshot, tasks.map((t) => trashTaskIntent(String(t.row.id), nowMs)), { nowMs });
  }
  await writeOrThrow(deps, snapshot, [{ entity: 'project', entityId: projectId, set: { deletedAt: nowMs } }], { nowMs });
  return tasks.length;
}

export function moveTaskIntent(id: string, projectId: string): WriteIntent {
  return patchTaskIntent(id, { projectId });
}

/** Tag rows for a task's tags (LocalDayDoAPI.normalizeTags): create missing ones, revive trashed ones. */
export function tagIntents(snapshot: Snapshot, userId: string, tags: readonly NormalizedTag[]): WriteIntent[] {
  const own = snapshot.rows('tag').filter((t) => t.scope === userScope(userId));
  let last: string | null = own
    .map((t) => String(t.row.sortKey ?? ''))
    .reduce<string | null>((a, b) => (a === null || compareKeys(b, a) > 0 ? b : a), null);
  const intents: WriteIntent[] = [];
  for (const tag of tags) {
    const existing = own.find((t) => t.row.name === tag.name);
    if (existing) {
      if (!isNil(existing.row.deletedAt)) {
        intents.push({ entity: 'tag', entityId: tag.name, set: { deletedAt: null } });
      }
      continue;
    }
    last = after(last);
    intents.push({
      entity: 'tag',
      entityId: tag.name,
      set: { name: tag.name, label: tag.label, sortKey: last },
    });
  }
  return intents;
}

/** The row shape of a new open checklist item. */
function newChecklistItemIntent(taskId: string, id: string, title: string, sortKey: string): WriteIntent {
  return { entity: 'checklistItem', entityId: id, set: { id, taskId, title, status: 0, sortKey } };
}

/** New checklist rows in order; blank titles are skipped (as in the App). */
export function checklistIntents(taskId: string, titles: readonly string[], nowMs: number): WriteIntent[] {
  let key: string | null = null;
  return titles
    .filter((t) => t.trim() !== '')
    .map((title): WriteIntent => {
      key = after(key);
      return newChecklistItemIntent(taskId, uuidv7(nowMs), title, key);
    });
}

function liveChecklist(snapshot: Snapshot, taskId: string): SnapshotRow[] {
  return snapshot
    .rows('checklistItem')
    .filter((c) => c.row.taskId === taskId && isLiveRow(c.row))
    .sort(bySortKey);
}

/** The largest sortKey among the task's checklist rows, deleted included (the App's MAX(sortKey)). */
export function lastChecklistSortKey(snapshot: Snapshot, taskId: string): string | null {
  return snapshot
    .rows('checklistItem')
    .filter((c) => c.row.taskId === taskId && typeof c.row.sortKey === 'string' && c.row.sortKey !== '')
    .map((c) => String(c.row.sortKey))
    .reduce<string | null>((a, b) => (a === null || compareKeys(b, a) > 0 ? b : a), null);
}

/** A new open checklist item appended after the task's largest existing sortKey (deleted included). */
export function addChecklistItemIntent(
  snapshot: Snapshot,
  taskId: string,
  id: string,
  title: string,
): WriteIntent {
  return newChecklistItemIntent(taskId, id, title, after(lastChecklistSortKey(snapshot, taskId)));
}

export interface ChecklistItemPatch {
  title?: string;
  done?: boolean;
}

/** Changes a live checklist item's title and/or done state (status 1/0 with completedAt now/null). */
export function updateChecklistItemIntent(
  id: string,
  patch: ChecklistItemPatch,
  nowMs: number,
): WriteIntent | null {
  const set: Record<string, unknown> = {
    ...(patch.title !== undefined && { title: patch.title }),
    ...(patch.done !== undefined && { status: patch.done ? 1 : 0, completedAt: patch.done ? nowMs : null }),
  };
  if (Object.keys(set).length === 0) return null;
  return { entity: 'checklistItem', entityId: id, set };
}

/** Soft-deletes a checklist item. */
export function deleteChecklistItemIntent(id: string, nowMs: number): WriteIntent {
  return { entity: 'checklistItem', entityId: id, set: { deletedAt: nowMs } };
}

/**
 * Reconciles a task's live checklist to `titles` by exact title (intentionally differing from
 * App LocalDayDoAPI.updateTask, which deletes and recreates): duplicate titles pair in sortKey
 * order, each old item is used at most once, matched items keep id/status/completedAt and only
 * rewrite sortKey when order changed, unmatched old items are soft-deleted, unmatched new titles
 * create open items, and blank titles are skipped.
 */
function reconcileChecklistIntents(
  snapshot: Snapshot,
  taskId: string,
  titles: readonly string[],
  nowMs: number,
): WriteIntent[] {
  const existing = liveChecklist(snapshot, taskId);
  const buckets = new Map<string, SnapshotRow[]>();
  for (const item of existing) {
    const title = String(item.row.title ?? '');
    const queue = buckets.get(title);
    if (queue) queue.push(item);
    else buckets.set(title, [item]);
  }

  const usedIds = new Set<string>();
  const target: Array<{ kind: 'matched'; item: SnapshotRow } | { kind: 'new'; title: string }> = [];
  for (const title of titles) {
    if (title.trim() === '') continue;
    const queue = buckets.get(title);
    const matched = queue && queue.length > 0 ? queue.shift()! : null;
    if (matched) {
      usedIds.add(String(matched.row.id));
      target.push({ kind: 'matched', item: matched });
    } else {
      target.push({ kind: 'new', title });
    }
  }

  const intents: WriteIntent[] = [];
  for (const item of existing) {
    const id = String(item.row.id);
    if (!usedIds.has(id)) intents.push(deleteChecklistItemIntent(id, nowMs));
  }

  let prevKey: string | null = null;
  for (const entry of target) {
    if (entry.kind === 'matched') {
      const { row } = entry.item;
      const curKey = typeof row.sortKey === 'string' && row.sortKey !== '' ? row.sortKey : null;
      if (curKey !== null && (prevKey === null || compareKeys(curKey, prevKey) > 0)) {
        prevKey = curKey;
      } else {
        prevKey = after(prevKey);
        intents.push({ entity: 'checklistItem', entityId: String(row.id), set: { sortKey: prevKey } });
      }
    } else {
      prevKey = after(prevKey);
      intents.push(newChecklistItemIntent(taskId, uuidv7(nowMs), entry.title, prevKey));
    }
  }
  return intents;
}

/** A task to create (LocalDayDoAPI.createTask). A null schedule or repeatRule leaves those columns out. */
export interface NewTask {
  projectId: string;
  title: string;
  content: string;
  priority: number;
  reminders: readonly string[];
  tags: readonly NormalizedTag[];
  subtasks: readonly string[];
  schedule: Schedule | null;
  repeatRule: string | null;
  repeatFrom?: 'completion' | null;
  assigneeId?: string | null;
  countdown?: boolean;
  subscription?: string | null;
}

export interface NewTaskIntentOptions {
  /** Explicit sortKey (used by batch creation to chain distinct ascending keys within a list). */
  sortKey?: string;
  /** Skip per-task tag intents when the caller emits deduplicated tag intents once for a batch. */
  skipTags?: boolean;
}

/** The new task first in its list (or at `options.sortKey`), then its tag rows and its checklist. */
export function newTaskIntents(
  snapshot: Snapshot,
  userId: string,
  id: string,
  task: NewTask,
  nowMs: number,
  options: NewTaskIntentOptions = {},
): WriteIntent[] {
  const columns: NewTaskColumns = {
    projectId: task.projectId,
    title: task.title,
    content: task.content,
    priority: task.priority,
    reminders: task.reminders,
    tags: task.tags.map((t) => t.name),
    sortKey: options.sortKey ?? before(firstTaskSortKey(snapshot, task.projectId)),
  };
  return [
    createTaskIntent(id, columns, {
      ...(task.countdown !== undefined && { countdown: task.countdown }),
      ...(!isNil(task.subscription) && { subscription: task.subscription }),
      ...(task.repeatRule !== null && { repeatRule: task.repeatRule }),
      ...(task.repeatRule !== null && task.repeatFrom === 'completion' && { repeatFrom: 'completion' }),
      ...(!isNil(task.assigneeId) && { assigneeId: task.assigneeId }),
      ...(task.schedule !== null && scheduleColumns(task.schedule)),
    }),
    ...(options.skipTags ? [] : tagIntents(snapshot, userId, task.tags)),
    ...checklistIntents(id, task.subtasks, nowMs),
  ];
}

/**
 * Batch variant of `newTaskIntents`: chains distinct ascending sortKeys per list (all before any
 * existing task in that list) and deduplicates new/revived tag rows across the whole batch.
 */
export function batchNewTaskIntents(
  snapshot: Snapshot,
  userId: string,
  entries: ReadonlyArray<{ id: string; task: NewTask }>,
  nowMs: number,
): WriteIntent[] {
  const listKeys = new Map<string, { first: string | null; prev: string }>();
  const uniqueTags = new Map<string, NormalizedTag>();
  const intents: WriteIntent[] = [];

  for (const { id, task } of entries) {
    const state = listKeys.get(task.projectId);
    let sortKey: string;
    if (!state) {
      const first = firstTaskSortKey(snapshot, task.projectId);
      sortKey = before(first);
      listKeys.set(task.projectId, { first, prev: sortKey });
    } else {
      sortKey = between(state.prev, state.first);
      state.prev = sortKey;
    }
    for (const tag of task.tags) {
      if (!uniqueTags.has(tag.name)) uniqueTags.set(tag.name, tag);
    }
    intents.push(...newTaskIntents(snapshot, userId, id, task, nowMs, { sortKey, skipTags: true }));
  }

  if (uniqueTags.size > 0) {
    intents.push(...tagIntents(snapshot, userId, [...uniqueTags.values()]));
  }
  return intents;
}

/**
 * An edit of an existing task (LocalDayDoAPI.updateTask). undefined leaves a field alone; a null
 * schedule clears the date. `tags` and `subtasks` replace the whole set.
 */
export interface TaskPatch {
  title?: string;
  content?: string;
  priority?: number;
  schedule?: Schedule | null;
  reminders?: readonly string[];
  repeatRule?: string | null;
  repeatFrom?: 'completion' | null;
  assigneeId?: string | null;
  tags?: readonly NormalizedTag[];
  subtasks?: readonly string[];
  countdown?: boolean;
  subscription?: string | null;
}

export interface ResolvedTaskTiming {
  currentSchedule: Schedule | null;
  effectiveSchedule: Schedule | null;
  clearedSchedule: boolean;
  effectiveRepeat: string | null;
  effectiveRepeatFrom: 'completion' | null;
}

/**
 * Resolves the post-patch schedule, repeatRule, and repeatFrom of a task.
 * Shared by `patchTaskIntents` and MCP `update_task` validation so clearing cascades have one rule.
 */
export function resolveTaskTimingPatch(
  row: Record<string, unknown>,
  patch: Pick<TaskPatch, 'schedule' | 'repeatRule' | 'repeatFrom'>,
): ResolvedTaskTiming {
  const currentSchedule = rowSchedule(row);
  const next = patch.schedule;
  const effectiveSchedule = next === undefined ? currentSchedule : next;
  const clearedSchedule = next === null && currentSchedule !== null;
  const curRepeat = typeof row.repeatRule === 'string' && row.repeatRule !== '' ? row.repeatRule : null;
  const effectiveRepeat = clearedSchedule
    ? null
    : patch.repeatRule !== undefined
      ? patch.repeatRule
      : curRepeat;
  const curRepeatFrom: 'completion' | null = row.repeatFrom === 'completion' ? 'completion' : null;
  const effectiveRepeatFrom =
    effectiveRepeat === null
      ? null
      : patch.repeatFrom !== undefined
        ? patch.repeatFrom
        : curRepeatFrom;
  return {
    currentSchedule,
    effectiveSchedule,
    clearedSchedule,
    effectiveRepeat,
    effectiveRepeatFrom,
  };
}

/**
 * The task's changed columns, then its tag rows and reconciled checklist (matched exact titles keep
 * id, status and completedAt; unmatched old items are trashed; new titles are created). The schedule
 * goes out only when it differs, so the zone is not rewritten; a cleared date takes its reminders
 * and repeat with it. The task is touched, so a tags- or subtasks-only edit still bumps its
 * updatedAt. Null when no field was given; an empty list when
 * the given fields (e.g. an unchanged subtasks list) need no write.
 */
export function patchTaskIntents(
  snapshot: Snapshot,
  userId: string,
  task: SnapshotRow,
  patch: TaskPatch,
  nowMs: number,
): WriteIntent[] | null {
  const taskId = String(task.row.id);
  const { currentSchedule: cur, clearedSchedule, effectiveRepeat } = resolveTaskTimingPatch(task.row, patch);
  const next = patch.schedule;
  const set: Record<string, unknown> = {
    ...(patch.title !== undefined && { title: patch.title }),
    ...(patch.content !== undefined && { content: patch.content }),
    ...(patch.priority !== undefined && { priority: patch.priority }),
    ...(next !== undefined && !sameSchedule(next, cur) && scheduleColumns(next)),
    ...(patch.reminders !== undefined && { reminders: patch.reminders }),
    ...(patch.repeatRule !== undefined && {
      repeatRule: patch.repeatRule,
      ...(patch.repeatRule === null && { repeatFrom: null }),
    }),
    ...(patch.repeatFrom !== undefined && {
      repeatFrom: effectiveRepeat === null ? null : patch.repeatFrom,
    }),
    ...(patch.assigneeId !== undefined && { assigneeId: patch.assigneeId }),
    ...(patch.countdown !== undefined && { countdown: patch.countdown }),
    ...(patch.subscription !== undefined && { subscription: patch.subscription }),
    ...(clearedSchedule && { reminders: [], repeatRule: null, repeatFrom: null }),
  };
  const extra: WriteIntent[] = [];
  if (patch.tags !== undefined) {
    set.tags = patch.tags.map((t) => t.name);
    extra.push(...tagIntents(snapshot, userId, patch.tags));
  }
  if (patch.subtasks !== undefined) {
    extra.push(...reconcileChecklistIntents(snapshot, taskId, patch.subtasks, nowMs));
  }
  if (Object.keys(set).length === 0 && extra.length === 0) return patch.subtasks !== undefined ? [] : null;
  return [{ ...patchTaskIntent(taskId, set), touch: true }, ...extra];
}

// MARK: - Completing a repeating task (LocalDayDoAPI.completeTask)

/** Columns a completed copy takes from the original as they are (Swift `copy = t`). */
const COPIED_TASK_COLUMNS = Object.keys(ENTITY_FIELDS.task).filter(
  (k) =>
    ![
      'id',
      'status',
      'completedAt',
      'completedBy',
      'repeatRule',
      'repeatFrom',
      'createdAt',
      'updatedAt',
      'deletedAt',
    ].includes(k),
);

/**
 * The write that records the completed copy `copyId`, or null when it already exists completed.
 * A live open copy only gets its status; a new or trashed one is rebuilt from the original.
 */
function copyIntent(snapshot: Snapshot, original: Record<string, unknown>, copyId: string, nowMs: number): WriteIntent | null {
  const existing = snapshot.findRow('task', copyId);
  if (existing && isNil(existing.row.deletedAt)) {
    if (Number(existing.row.status ?? 0) === 2) return null;
    return completeTaskIntent(copyId, nowMs, snapshot.meMemberId);
  }
  // A new row omits empty columns (as the App's op); a trashed one is overwritten column by column.
  const copied = Object.fromEntries(
    COPIED_TASK_COLUMNS.filter((k) => existing || !isNil(original[k])).map((k) => [k, original[k] ?? null]),
  );
  return {
    entity: 'task',
    entityId: copyId,
    set: {
      id: copyId,
      ...copied,
      status: 2,
      completedAt: nowMs,
      ...(snapshot.meMemberId !== null
        ? { completedBy: snapshot.meMemberId }
        : existing
          ? { completedBy: null }
          : {}),
      ...(existing && { repeatRule: null, repeatFrom: null, deletedAt: null }),
    },
    verbatim: Object.keys(copied),
  };
}

/**
 * Copies of the live checklist (v5 ids under the copy) and the reopened originals, kept apart:
 * copies live in the completer's scope and originals in the task's, so one push is not atomic and
 * the originals may only be reopened once every copy is stored.
 */
async function checklistCopyIntents(
  snapshot: Snapshot,
  items: readonly Record<string, unknown>[],
  copyId: string,
  nowMs: number,
): Promise<{ copies: WriteIntent[]; reopens: WriteIntent[] }> {
  const copies: WriteIntent[] = [];
  const reopens: WriteIntent[] = [];
  for (const item of items) {
    const id = await uuidv5(`${copyId}|${String(item.id)}`);
    const existing = snapshot.findRow('checklistItem', id);
    if (!existing || (!isNil(existing.row.deletedAt) && isNil(existing.row.purgedAt))) {
      copies.push({
        entity: 'checklistItem',
        entityId: id,
        set: {
          id,
          taskId: copyId,
          title: item.title,
          status: item.status,
          sortKey: item.sortKey,
          ...(!isNil(item.completedAt)
            ? { completedAt: item.completedAt }
            : existing
              ? { completedAt: null }
              : {}),
          createdAt: existing?.row.createdAt ?? nowMs,
          updatedAt: nowMs,
          ...(existing && { deletedAt: null }),
        },
        verbatim: ['sortKey'],
      });
    }
    if (Number(item.status ?? 0) !== 0 || !isNil(item.completedAt)) {
      reopens.push({ entity: 'checklistItem', entityId: String(item.id), set: { status: 0, completedAt: null } });
    }
  }
  return { copies, reopens };
}

export interface CompleteOccurrenceOptions {
  /** Zone for "today" when the task floats (`DEFAULT_TIMEZONE`). */
  defaultTimeZone: string;
  nowMs: number;
}

/**
 * Records a completed copy of the current occurrence and moves the task to its next one on or after
 * today. The next occurrence is computed before anything is written, so a rule it cannot handle
 * writes nothing, and one whose next date is past UNTIL returns null and writes nothing (the caller
 * completes the task itself). Then pushes in the App's order (copy, checklist copies, reopened
 * checklist, original), each only after the previous one succeeded: the original moves last, so a
 * failure leaves it on the same occurrence with its checklist intact, and a retry reuses the same
 * v5 ids. Returns the copy's id and the outcomes of the copy and checklist writes (for
 * withCreated), or null when the series has ended past UNTIL.
 */
export async function completeOccurrence(
  deps: WriterDeps,
  snapshot: Snapshot,
  task: SnapshotRow,
  rule: Recurrence,
  schedule: Schedule,
  { defaultTimeZone, nowMs }: CompleteOccurrenceOptions,
): Promise<{ copyId: string; outcomes: WriteOutcome[] } | null> {
  const today = wallClockAt(nowMs, schedule.timeZone ?? defaultTimeZone).day;
  const base = task.row.repeatFrom === 'completion' ? today : schedule.startDay;
  const next = nextOccurrenceOnOrAfter(rule, base, today);
  if (next === null) return null;

  const taskId = String(task.row.id);
  // Taken before any push: pushIntents refreshes cached rows from the response.
  const original = { ...task.row };
  const items = liveChecklist(snapshot, taskId).map((c) => ({ ...c.row }));

  const v5 = await uuidv5(`${taskId}|${schedule.startDay}|${schedule.startMinute ?? ''}`);
  let copyId = isNil(snapshot.findRow('task', v5)?.row.purgedAt) ? v5 : uuidv7(nowMs);
  const outcomes: WriteOutcome[] = [];
  const intent = copyIntent(snapshot, original, copyId, nowMs);
  if (intent) {
    let [out] = await pushIntents(deps, snapshot, [intent], { nowMs });
    if (out?.status === 'purged') {
      // A tombstone the snapshot could not see (its list is not visible to us).
      copyId = uuidv7(nowMs);
      [out] = await pushIntents(deps, snapshot, [copyIntent(snapshot, original, copyId, nowMs)!], { nowMs });
    }
    if (out?.status !== 'applied') throw new WriteError(out!);
    outcomes.push(out);
  }

  const { copies, reopens } = await checklistCopyIntents(snapshot, items, copyId, nowMs);
  if (copies.length > 0) outcomes.push(...(await writeOrThrow(deps, snapshot, copies, { nowMs })));
  if (reopens.length > 0) outcomes.push(...(await writeOrThrow(deps, snapshot, reopens, { nowMs })));

  await writeOrThrow(deps, snapshot, [patchTaskIntent(taskId, scheduleColumns(movedSchedule(schedule, next)))], { nowMs });
  return { copyId, outcomes };
}
