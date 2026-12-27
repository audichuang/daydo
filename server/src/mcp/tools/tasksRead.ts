// Read-only task tools (spec/mcp.md 8): list_recent_tasks, list_tasks, search_tasks, get_task, get_completed_tasks.
// Visibility comes from snapshot.liveTasks(): no trashed tasks, nothing in trashed or archived lists.
import {
  addDays,
  isValidDay,
  scheduleLastDay,
  scheduleOccursOn,
  scheduleOverlaps,
  wallClockAt,
  type Schedule,
} from '../../domain/schedule';
import { normalizeTags } from '../../domain/tags';
import type { Snapshot, SnapshotRow } from '../../serverops/snapshot';
import { bySortKey, compareKeys, isLiveRow, isNil, rowSchedule } from '../../serverops/values';
import { formatTask, summarizeTask } from '../format';
import { openSession, requireStr, resolveTimeZone, ToolValidationError, type ToolDef } from '../toolkit';

export const MAX_LIMIT = 200;
const DEFAULT_RECENT_LIMIT = 10;
const DEFAULT_COMPLETED_LIMIT = 50;

export const num = (t: SnapshotRow, field: string) => Number(t.row[field] ?? 0);
export const isOpen = (t: SnapshotRow) => num(t, 'status') === 0;
export const idOf = (t: SnapshotRow) => String(t.row.id);
const byUpdatedDesc = (a: SnapshotRow, b: SnapshotRow) =>
  num(b, 'updatedAt') - num(a, 'updatedAt') || compareKeys(idOf(a), idOf(b));

export function requireLiveProject(snapshot: Snapshot, id: string): SnapshotRow {
  const p = snapshot.liveProjects().find((x) => String(x.row.id) === id);
  if (!p) throw new Error(`Unknown project_id '${id}'; call list_projects first`);
  return p;
}

function optionalProject(snapshot: Snapshot, args: Record<string, unknown>): string | undefined {
  const raw = args.project_id;
  if (raw === undefined || raw === null || raw === '') return undefined;
  const id = String(raw);
  requireLiveProject(snapshot, id);
  return id;
}

export function optionalBool(args: Record<string, unknown>, field: string): boolean {
  const v = args[field];
  if (v === undefined || v === null) return false;
  if (typeof v !== 'boolean') throw new ToolValidationError(field, `Argument '${field}' must be a boolean`);
  return v;
}

function optionalTag(args: Record<string, unknown>): string | undefined {
  const raw = args.tag;
  if (raw === undefined || raw === null) return undefined;
  if (typeof raw !== 'string') throw new ToolValidationError('tag', "Argument 'tag' must be a string");
  if (raw.trim() === '') return undefined;
  const normalized = normalizeTags([raw])[0];
  if (normalized === undefined) throw new ToolValidationError('tag', "Argument 'tag' must be a valid tag name");
  return normalized;
}

function hasTag(t: SnapshotRow, tag: string): boolean {
  return Array.isArray(t.row.tags) && (t.row.tags as unknown[]).includes(tag);
}

function optionalDay(args: Record<string, unknown>, field: string): string | undefined {
  const raw = args[field];
  if (raw === undefined || raw === null) return undefined;
  if (typeof raw !== 'string') {
    throw new ToolValidationError(field, `Argument '${field}' must be a YYYY-MM-DD date string`);
  }
  const s = raw.trim();
  if (s === '') return undefined;
  if (!isValidDay(s)) {
    throw new ToolValidationError(field, `Argument '${field}' must be a valid YYYY-MM-DD date`);
  }
  return s;
}

type WhenFilter = 'today' | 'tomorrow' | 'next7';

function optionalWhen(args: Record<string, unknown>): WhenFilter | undefined {
  const raw = args.when;
  if (raw === undefined || raw === null || (typeof raw === 'string' && raw.trim() === '')) return undefined;
  if (raw !== 'today' && raw !== 'tomorrow' && raw !== 'next7') {
    throw new ToolValidationError('when', "Argument 'when' must be today, tomorrow or next7");
  }
  return raw;
}

function matchesWhen(s: Schedule, when: WhenFilter, today: string, open: boolean): boolean {
  const lastDay = scheduleLastDay(s);
  const overdue = open && lastDay < today;
  switch (when) {
    case 'today':
      return overdue || scheduleOccursOn(s, today);
    case 'tomorrow':
      return scheduleOccursOn(s, addDays(today, 1)) && lastDay >= today;
    case 'next7':
      return overdue || scheduleOverlaps(s, today, addDays(today, 6));
  }
}

function parseLimit(v: unknown, defaultLimit: number): number {
  if (v === undefined || v === null || v === '') return defaultLimit;
  const n = typeof v === 'string' && /^\d+$/.test(v.trim()) ? Number(v) : v;
  if (typeof n !== 'number' || !Number.isInteger(n) || n < 1) {
    throw new ToolValidationError('limit', "Argument 'limit' must be a positive integer");
  }
  return Math.min(n, MAX_LIMIT);
}

/** A live task that must sit in `projectId`. */
export function taskIn(snapshot: Snapshot, taskId: string, projectId: string): SnapshotRow {
  const task = snapshot.liveTasks().find((t) => idOf(t) === taskId);
  if (!task) throw new Error(`Unknown task_id '${taskId}'`);
  if (task.row.projectId !== projectId) {
    throw new Error(`Task '${taskId}' is not in project '${projectId}' (it is in '${String(task.row.projectId)}')`);
  }
  return task;
}

function checklistTitles(snapshot: Snapshot, taskId: string): string[] {
  return snapshot
    .rows('checklistItem')
    .filter((c) => c.row.taskId === taskId && isLiveRow(c.row))
    .map((c) => String(c.row.title ?? '').toLowerCase());
}

function searchableTasksWithDeleted(snapshot: Snapshot): SnapshotRow[] {
  const liveIds = new Set(snapshot.liveProjects().map((p) => String(p.row.id)));
  const projectsById = new Map(snapshot.rows('project').map((p) => [String(p.row.id), p]));
  return snapshot.rows('task').filter((t) => {
    if (t.row.purgedAt != null) return false;
    const pid = String(t.row.projectId ?? '');
    if (t.row.deletedAt == null) return liveIds.has(pid);
    if (!snapshot.memberships.has(pid)) return false;
    const p = projectsById.get(pid);
    return !p || p.row.purgedAt == null;
  });
}

export const PROJECT_ID = { type: 'string', description: 'Project id from list_projects.' };
export const TASK_ID = { type: 'string', description: 'The task `id` field returned by the list, search and get tools.' };
const OPTIONAL_PROJECT = { type: 'string', description: 'Optional. Restrict to this project; omit for all projects.' };

export function taskReadTools(): ToolDef[] {
  return [
    {
      name: 'list_recent_tasks',
      description:
        'List recent tasks in a project (newest update first), including completed ones by default, so it also finds a finished task with the same title or intent. Each task carries status: 0 active or 2 completed. Returns task summaries (content cut to 100 characters, items and attachments as counts; see get_task).',
      inputSchema: {
        type: 'object',
        required: ['project_id'],
        properties: {
          project_id: PROJECT_ID,
          limit: { type: 'integer', description: `Maximum number of tasks. Default ${DEFAULT_RECENT_LIMIT}, max ${MAX_LIMIT}.` },
          active_only: { type: 'boolean', description: 'Exclude completed tasks.' },
          tag: { type: 'string', description: 'Filter by tag name.' },
        },
      },
      run: async (args, ctx) => {
        const projectId = requireStr(args, 'project_id');
        const limit = parseLimit(args.limit, DEFAULT_RECENT_LIMIT);
        const activeOnly = optionalBool(args, 'active_only');
        const tag = optionalTag(args);
        const { snapshot } = await openSession(ctx);
        requireLiveProject(snapshot, projectId);
        return snapshot
          .liveTasks()
          .filter((t) => t.row.projectId === projectId)
          .filter((t) => !activeOnly || isOpen(t))
          .filter((t) => tag === undefined || hasTag(t, tag))
          .sort(byUpdatedDesc)
          .slice(0, limit)
          .map((t) => summarizeTask(snapshot, t));
      },
    },
    {
      name: 'list_tasks',
      description:
        'List tasks across all your projects (or one project via project_id), in list order. ' +
        'By default returns only active (incomplete) tasks; set include_completed: true to also include completed tasks. ' +
        'Filter by date with either `when` ("today" = overdue + scheduled today; "tomorrow" = scheduled tomorrow; "next7" = overdue + overlap with today..today+6; excludes undated tasks, subscription tasks, and lists hidden from smart lists with showInSmart="none") ' +
        'OR `from`/`to` (YYYY-MM-DD inclusive schedule overlap; `to` defaults to `from`; excludes undated tasks; ignores showInSmart) — `when` cannot be combined with `from`/`to`. ' +
        'Date filters match only the stored (current) occurrence of a repeating task; for future days also check `repeat` on open tasks listed without a date filter, and use list_subscriptions for billing dates. ' +
        'Filter by `tag` (case-insensitive tag name; ignores showInSmart). ' +
        'Pass optional IANA `timezone` to compute "today" for `when` (defaults to the server default timezone; see get_user_profile). ' +
        'Returns task summaries (see get_task).',
      inputSchema: {
        type: 'object',
        properties: {
          project_id: OPTIONAL_PROJECT,
          when: {
            type: 'string',
            enum: ['today', 'tomorrow', 'next7'],
            description:
              'Smart date window relative to today in `timezone`: "today" (overdue + scheduled today), "tomorrow" (scheduled tomorrow), or "next7" (overdue + today..today+6). Excludes undated tasks, subscription tasks, and lists with showInSmart="none". Cannot be combined with `from` or `to`.',
          },
          from: {
            type: 'string',
            description:
              'Inclusive start date (YYYY-MM-DD) for schedule overlap; excludes undated tasks and ignores showInSmart. Cannot be combined with `when`.',
          },
          to: {
            type: 'string',
            description:
              'Inclusive end date (YYYY-MM-DD) for schedule overlap; defaults to `from` when omitted. Requires `from`. Cannot be combined with `when`.',
          },
          tag: {
            type: 'string',
            description: 'Optional tag name filter (case-insensitive, surrounding # stripped; ignores showInSmart).',
          },
          include_completed: {
            type: 'boolean',
            description: 'Include completed tasks (status 2). Default false.',
          },
          timezone: {
            type: 'string',
            description:
              'Optional IANA time zone (for example Asia/Taipei) used to determine "today" for `when`. Defaults to the server default timezone (see get_user_profile).',
          },
        },
      },
      run: async (args, ctx) => {
        const when = optionalWhen(args);
        const from = optionalDay(args, 'from');
        const to = optionalDay(args, 'to');
        if (when !== undefined && (from !== undefined || to !== undefined)) {
          throw new ToolValidationError('when', "Cannot combine 'when' with 'from' or 'to'");
        }
        if (to !== undefined && from === undefined) {
          throw new ToolValidationError('from', "Argument 'to' requires 'from'");
        }
        const rangeEnd = from !== undefined ? (to ?? from) : undefined;
        if (from !== undefined && rangeEnd !== undefined && rangeEnd < from) {
          throw new ToolValidationError('to', "Argument 'to' must not be before 'from'");
        }
        const tag = optionalTag(args);
        const includeCompleted = optionalBool(args, 'include_completed');
        const zone = resolveTimeZone(args, ctx);

        const { snapshot, now } = await openSession(ctx);
        const projectId = optionalProject(snapshot, args);
        const today = when !== undefined ? wallClockAt(now, zone).day : undefined;
        const smartAllowed =
          when !== undefined
            ? new Set(
                snapshot
                  .liveProjects()
                  .filter((p) => String(p.row.showInSmart ?? 'all') !== 'none')
                  .map((p) => String(p.row.id)),
              )
            : undefined;

        return snapshot
          .liveTasks()
          .filter((t) => includeCompleted || isOpen(t))
          .filter((t) => projectId === undefined || t.row.projectId === projectId)
          .filter((t) => smartAllowed === undefined || smartAllowed.has(String(t.row.projectId)))
          .filter((t) => tag === undefined || hasTag(t, tag))
          .filter((t) => {
            if (when !== undefined) {
              if (!isNil(t.row.subscription)) return false;
              const sched = rowSchedule(t.row);
              if (sched === null) return false;
              return matchesWhen(sched, when, today!, isOpen(t));
            }
            if (from !== undefined) {
              const sched = rowSchedule(t.row);
              if (sched === null) return false;
              return scheduleOverlaps(sched, from, rangeEnd!);
            }
            return true;
          })
          .sort(bySortKey)
          .map((t) => summarizeTask(snapshot, t));
      },
    },
    {
      name: 'search_tasks',
      description: `Case-insensitive substring search across task titles, content, tags and checklist item titles. The query is matched as one string (not split into words), so search one keyword at a time. By default includes completed tasks; set active_only to restrict to pending. Set include_deleted to also search trashed tasks (marked with deleted: true, e.g. to find a task_id before calling restore_task). Archived lists are not searched (except their trashed tasks, with include_deleted). Active tasks come first, newest update first; at most ${MAX_LIMIT} results. Returns task summaries (see get_task).`,
      inputSchema: {
        type: 'object',
        required: ['query'],
        properties: {
          query: { type: 'string', description: 'Text to look for (one substring, case-insensitive).' },
          active_only: { type: 'boolean', description: 'Exclude completed tasks.' },
          include_deleted: {
            type: 'boolean',
            description: 'Include trashed (soft-deleted) tasks in results (marked with deleted: true). Default false.',
          },
        },
      },
      run: async (args, ctx) => {
        const query = requireStr(args, 'query').trim().toLowerCase();
        const activeOnly = optionalBool(args, 'active_only');
        const includeDeleted = optionalBool(args, 'include_deleted');
        const { snapshot } = await openSession(ctx);
        const candidates = includeDeleted ? searchableTasksWithDeleted(snapshot) : snapshot.liveTasks();
        return candidates
          .filter((t) => !activeOnly || isOpen(t))
          .filter((t) => {
            const tags = Array.isArray(t.row.tags) ? (t.row.tags as unknown[]).map((x) => String(x).toLowerCase()) : [];
            return (
              [String(t.row.title ?? ''), String(t.row.content ?? '')].some((s) => s.toLowerCase().includes(query)) ||
              tags.some((s) => s.includes(query)) ||
              checklistTitles(snapshot, idOf(t)).some((s) => s.includes(query))
            );
          })
          .sort((a, b) => num(a, 'status') - num(b, 'status') || byUpdatedDesc(a, b))
          .slice(0, MAX_LIMIT)
          .map((t) => ({
            ...summarizeTask(snapshot, t),
            ...(t.row.deletedAt != null && { deleted: true }),
          }));
      },
    },
    {
      name: 'get_task',
      description:
        'Fetch the full record for a single task (including full content, checklist items and attachments). List/search tools return summaries only (content cut to 100 characters, checklist and attachments as counts); call this for the rest. Set include_deleted to true to also read trashed tasks or tasks in archived lists (marked with deleted: true and/or archived: true); purged tasks/lists and non-member lists remain inaccessible. Errors when the task is not in the given project.',
      inputSchema: {
        type: 'object',
        required: ['project_id', 'task_id'],
        properties: {
          project_id: PROJECT_ID,
          task_id: TASK_ID,
          include_deleted: {
            type: 'boolean',
            description:
              'Allow fetching trashed tasks or tasks in archived lists (marked deleted: true / archived: true); still excludes purged tasks/lists and non-member lists. Default false.',
          },
        },
      },
      run: async (args, ctx) => {
        const projectId = requireStr(args, 'project_id');
        const taskId = requireStr(args, 'task_id');
        const includeDeleted = optionalBool(args, 'include_deleted');
        const { snapshot } = await openSession(ctx);
        if (!includeDeleted) {
          return formatTask(snapshot, taskIn(snapshot, taskId, projectId));
        }
        const task = snapshot.findRow('task', taskId);
        if (!task || task.row.purgedAt != null) {
          throw new Error(`Unknown task_id '${taskId}'`);
        }
        const pid = String(task.row.projectId ?? '');
        const project = snapshot.findRow('project', pid);
        if (!project || project.row.purgedAt != null || !snapshot.memberships.has(pid)) {
          throw new Error(`Unknown task_id '${taskId}'`);
        }
        if (pid !== projectId) {
          throw new Error(`Task '${taskId}' is not in project '${projectId}' (it is in '${pid}')`);
        }
        return {
          ...formatTask(snapshot, task),
          ...(task.row.deletedAt != null && { deleted: true }),
          ...(project.row.archivedAt != null && { archived: true }),
        };
      },
    },
    {
      name: 'get_completed_tasks',
      description:
        `List completed tasks, most recently completed first, optionally filtered by project_id and/or completion date range (from/to, YYYY-MM-DD, inclusive, matched against completed_at in timezone). Returns up to limit tasks (default ${DEFAULT_COMPLETED_LIMIT}, max ${MAX_LIMIT}) as task summaries (see get_task).`,
      inputSchema: {
        type: 'object',
        properties: {
          project_id: OPTIONAL_PROJECT,
          from: {
            type: 'string',
            description: 'Optional inclusive start date (YYYY-MM-DD) matched against completed_at in `timezone`.',
          },
          to: {
            type: 'string',
            description: 'Optional inclusive end date (YYYY-MM-DD) matched against completed_at in `timezone`.',
          },
          limit: {
            type: 'integer',
            description: `Maximum number of tasks. Default ${DEFAULT_COMPLETED_LIMIT}, max ${MAX_LIMIT}.`,
          },
          timezone: {
            type: 'string',
            description:
              'Optional IANA time zone (for example Asia/Taipei) for interpreting `from`/`to` against completed_at. Defaults to the server default timezone (see get_user_profile).',
          },
        },
      },
      run: async (args, ctx) => {
        const from = optionalDay(args, 'from');
        const to = optionalDay(args, 'to');
        if (from !== undefined && to !== undefined && to < from) {
          throw new ToolValidationError('to', "Argument 'to' must not be before 'from'");
        }
        const limit = parseLimit(args.limit, DEFAULT_COMPLETED_LIMIT);
        const zone = resolveTimeZone(args, ctx);
        const { snapshot } = await openSession(ctx);
        const projectId = optionalProject(snapshot, args);
        return snapshot
          .liveTasks()
          .filter((t) => num(t, 'status') === 2 && (projectId === undefined || t.row.projectId === projectId))
          .filter((t) => {
            if (from === undefined && to === undefined) return true;
            const completedAt = t.row.completedAt;
            if (typeof completedAt !== 'number') return false;
            const day = wallClockAt(completedAt, zone).day;
            if (from !== undefined && day < from) return false;
            if (to !== undefined && day > to) return false;
            return true;
          })
          .sort((a, b) => num(b, 'completedAt') - num(a, 'completedAt') || compareKeys(idOf(a), idOf(b)))
          .slice(0, limit)
          .map((t) => summarizeTask(snapshot, t));
      },
    },
  ];
}
