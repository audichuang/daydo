// Output shapes for MCP tools (spec/mcp.md 8): snake_case project, task and tag objects.
import { scheduleToAPI, type Schedule } from '../domain/schedule';
import { formatSubscriptionForMcp } from '../domain/subscription';
import type { Snapshot, SnapshotRow } from '../serverops/snapshot';
import { bySortKey, compareKeys, isLiveRow } from '../serverops/values';
import { isOwner } from '../sync/access';
import type { MembershipRole } from '../sync/entities';

export const CONTENT_SUMMARY_LIMIT = 100;

function nil<T>(v: T | undefined | null): T | null {
  return v === undefined ? null : v;
}

function absent(row: Record<string, unknown>, ...fields: string[]): boolean {
  return fields.every((f) => row[f] === undefined || row[f] === null);
}

/** Project with the caller's role; `can_write` tells the model not to try writing a read-only list. */
export function formatProject(snapshot: Snapshot, p: SnapshotRow) {
  const r = p.row;
  const id = String(r.id);
  return {
    id,
    name: String(r.name ?? ''),
    color: nil(r.color as string | null | undefined),
    icon: nil(r.icon as string | null | undefined),
    folder_id: nil(r.folderId as string | null | undefined),
    view_mode: String(r.viewMode ?? 'list'),
    kind: String(r.kind ?? 'TASK'),
    is_inbox: r.isInbox === true,
    owner_id: String(r.ownerId ?? ''),
    sort_key: String(r.sortKey ?? ''),
    show_in_smart: String(r.showInSmart ?? 'all'),
    notify_mode: String(r.notifyMode ?? 'all'),
    archived: !absent(r, 'archivedAt'),
    role: snapshot.memberships.get(id) ?? null,
    can_write: snapshot.canWrite(id),
    created_at: nil(r.createdAt as number | null | undefined),
    updated_at: nil(r.updatedAt as number | null | undefined),
  };
}

function scheduleOf(r: Record<string, unknown>): Schedule | null {
  if (typeof r.startDay !== 'string') return null;
  return {
    startDay: r.startDay,
    startMinute: nil(r.startMinute as number | null | undefined),
    endDay: nil(r.endDay as string | null | undefined),
    endMinute: nil(r.endMinute as number | null | undefined),
    timeZone: nil(r.timeZone as string | null | undefined),
  };
}

export function formatChecklistItem(c: SnapshotRow) {
  return {
    id: String(c.row.id),
    title: String(c.row.title ?? ''),
    status: Number(c.row.status ?? 0),
    sort_key: String(c.row.sortKey ?? ''),
    completed_at: nil(c.row.completedAt as number | null | undefined),
  };
}

function checklistOf(snapshot: Snapshot, taskId: string) {
  return snapshot
    .rows('checklistItem')
    .filter((c) => c.row.taskId === taskId && isLiveRow(c.row))
    .sort(bySortKey)
    .map(formatChecklistItem);
}

function attachmentsOf(snapshot: Snapshot, taskId: string) {
  return snapshot
    .rows('attachment')
    .filter((a) => a.row.taskId === taskId && isLiveRow(a.row))
    .sort(
      (a, b) =>
        Number(a.row.createdAt ?? 0) - Number(b.row.createdAt ?? 0) ||
        compareKeys(String(a.row.id), String(b.row.id)),
    )
    .map((a) => ({
      id: String(a.row.id),
      file_name: String(a.row.fileName ?? ''),
      size: Number(a.row.size ?? 0),
      mime_type: String(a.row.mimeType ?? ''),
      created_at: Number(a.row.createdAt ?? 0),
    }));
}

function commentCountOf(snapshot: Snapshot, taskId: string): number {
  return snapshot
    .rows('comment')
    .filter((c) => c.row.taskId === taskId && isLiveRow(c.row)).length;
}

/**
 * Port of LocalDayDoAPI taskOwnerIds/taskOwnerId:
 * 1. assigneeId if non-empty
 * 2. inbox -> snapshot.meMemberId
 * 3. live projectMember with role 'owner' on the list
 * 4. project.ownerId if non-empty
 * 5. snapshot.meMemberId
 */
function taskOwnerId(snapshot: Snapshot, r: Record<string, unknown>): string | null {
  if (typeof r.assigneeId === 'string' && r.assigneeId !== '') return r.assigneeId;
  const projectId = String(r.projectId ?? '');
  const project = snapshot.findRow('project', projectId);
  if (project?.row.isInbox === true) return snapshot.meMemberId;
  const pmOwner = snapshot
    .rows('projectMember')
    .filter(
      (pm) =>
        pm.row.projectId === projectId &&
        isLiveRow(pm.row) &&
        isOwner(pm.row.role as MembershipRole | null | undefined),
    )
    .sort(
      (a, b) =>
        Number(a.row.createdAt ?? 0) - Number(b.row.createdAt ?? 0) ||
        compareKeys(String(a.row.memberId), String(b.row.memberId)),
    )[0];
  if (pmOwner && typeof pmOwner.row.memberId === 'string' && pmOwner.row.memberId !== '') {
    return pmOwner.row.memberId;
  }
  if (project && typeof project.row.ownerId === 'string' && project.row.ownerId !== '') {
    return project.row.ownerId;
  }
  return snapshot.meMemberId;
}

/** Full task (get_task shape). */
export function formatTask(snapshot: Snapshot, t: SnapshotRow) {
  const r = t.row;
  const taskId = String(r.id);
  const sched = scheduleOf(r);
  const api = sched ? scheduleToAPI(sched) : { start: null, due: null, all_day: false, timezone: nil(r.timeZone as string | null | undefined) };
  const assigneeId = typeof r.assigneeId === 'string' && r.assigneeId !== '' ? r.assigneeId : null;
  return {
    id: taskId,
    project_id: String(r.projectId ?? ''),
    title: String(r.title ?? ''),
    content: String(r.content ?? ''),
    priority: Number(r.priority ?? 0),
    status: Number(r.status ?? 0),
    start: api.start,
    due: api.due,
    all_day: api.all_day,
    timezone: api.timezone,
    reminders: Array.isArray(r.reminders) ? (r.reminders as string[]) : [],
    repeat: nil(r.repeatRule as string | null | undefined),
    repeat_from: nil(r.repeatFrom as string | null | undefined),
    countdown: r.countdown === true,
    subscription: formatSubscriptionForMcp(r.subscription),
    tags: Array.isArray(r.tags) ? (r.tags as string[]) : [],
    assignee_id: assigneeId,
    owner_id: taskOwnerId(snapshot, r),
    items: checklistOf(snapshot, taskId),
    attachments: attachmentsOf(snapshot, taskId),
    comment_count: commentCountOf(snapshot, taskId),
    completed_at: nil(r.completedAt as number | null | undefined),
    completed_by: nil(r.completedBy as string | null | undefined),
    created_at: nil(r.createdAt as number | null | undefined),
    updated_at: nil(r.updatedAt as number | null | undefined),
    import_note: nil(r.importNote as string | null | undefined),
  };
}

/** List-tool shape: `content` cut to 100 characters, `items` and `attachments` reduced to counts. */
export function summarizeTask(snapshot: Snapshot, t: SnapshotRow) {
  const { content, items, attachments, ...rest } = formatTask(snapshot, t);
  return {
    ...rest,
    content: [...content].length > CONTENT_SUMMARY_LIMIT ? `${[...content].slice(0, CONTENT_SUMMARY_LIMIT).join('')}...` : content,
    items: items.length,
    attachments: attachments.length,
  };
}

/** Open task rows of one project (status 0, not trashed). */
export function openTasksOf(snapshot: Snapshot, projectId: string): SnapshotRow[] {
  return snapshot
    .liveTasks()
    .filter((t) => t.row.projectId === projectId && Number(t.row.status ?? 0) === 0)
    .sort(bySortKey);
}
