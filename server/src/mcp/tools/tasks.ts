// Task write tools (spec/mcp.md 8): create_task, update_task, complete_task, uncomplete_task,
// restore_task, delete_task, move_task, move_all. Read tools live in tasksRead.ts.
import { parseRecurrence, validateRepeat } from '../../domain/recurrence';
import { parseReminderCsv } from '../../domain/reminders';
import {
  isValidTimeZone,
  scheduleFromAPI,
  scheduleWithDue,
  type Schedule,
} from '../../domain/schedule';
import {
  encodeSubscriptionJson,
  parseSubscriptionJson,
  validateSubscriptionTaskState,
  type Subscription,
} from '../../domain/subscription';
import { normalizeTagLabels } from '../../domain/tags';
import { uuidv7 } from '../../domain/uuid';
import { snapshotRole, type SnapshotRow } from '../../serverops/snapshot';
import {
  completeOccurrence,
  completeTaskIntent,
  moveTaskIntent,
  newTaskIntents,
  patchTaskIntents,
  resolveTaskTimingPatch,
  restoreTaskIntent,
  trashTaskIntent,
  uncompleteTaskIntent,
} from '../../serverops/taskWrites';
import { isLiveRow, isNil, rowSchedule } from '../../serverops/values';
import { formatIconLookupNote, lookupAppStoreIcon, type AppStoreLookupResult } from '../appStoreIcon';
import { formatTask, openTasksOf } from '../format';
import {
  defaultTimeZoneOf,
  openWriteSession,
  parseTitle,
  requireStr,
  requireWritableList,
  ToolValidationError,
  type ToolDef,
  type WriteSession,
} from '../toolkit';
import {
  NEEDS_DATE,
  nonBlank,
  optBoolean,
  optNullableString,
  optString,
  optStringList,
  parseContent,
  parseCreateTaskArgs,
  parsePriority,
  parseRepeatFrom,
  parseSubscriptionArg,
  scheduleContext,
  TASK_FIELDS,
  validateAssignee,
} from './taskInput';
import { idOf, num, PROJECT_ID, requireLiveProject, TASK_ID, taskIn } from './tasksRead';

export { taskReadTools } from './tasksRead';

// MARK: - Write tools

function parseOptionalProjectId(args: Record<string, unknown>): string | undefined {
  if (!Object.hasOwn(args, 'project_id') || args.project_id === undefined) return undefined;
  const raw = args.project_id;
  if (typeof raw !== 'string') {
    throw new ToolValidationError('project_id', "Argument 'project_id' must be a string");
  }
  if (raw.trim() === '') {
    throw new ToolValidationError('project_id', "Argument 'project_id' must not be empty");
  }
  return raw;
}

/** Recurrence and schedule of a task that completes by occurrence; null when it completes outright. */
function repeatingOf(task: SnapshotRow) {
  const rule = typeof task.row.repeatRule === 'string' ? parseRecurrence(task.row.repeatRule) : null;
  const schedule = rowSchedule(task.row);
  return rule !== null && schedule !== null ? { rule, schedule } : null;
}

/** Rejects completing a subscription task (shared by complete_task and complete_tasks). */
export function assertNotSubscriptionTask(task: SnapshotRow): void {
  if (!isNil(task.row.subscription)) {
    throw new ToolValidationError('task_id', `Paid-subscription task '${idOf(task)}' cannot be completed`);
  }
}

/** Whether completing this task advances to the next occurrence (complete_task and complete_tasks agree). */
export function isRepeatingOpen(task: SnapshotRow): boolean {
  return repeatingOf(task) !== null;
}

/**
 * Completes one open task: repeating tasks go through completeOccurrence (including C1's null ->
 * completeTaskIntent fallback past UNTIL); non-repeating tasks use completeTaskIntent directly.
 * Shared by complete_task and complete_tasks.
 */
export async function completeSingleOpenTask(
  session: WriteSession,
  task: SnapshotRow,
  defaultTimeZone: string,
) {
  const { snapshot, deps, now } = session;
  const taskId = idOf(task);
  const repeating = repeatingOf(task);
  if (repeating !== null) {
    const { rule, schedule } = repeating;
    const completed = await completeOccurrence(deps, snapshot, task, rule, schedule, { defaultTimeZone, nowMs: now });
    if (completed !== null) {
      const { view, row } = session.readBack('task', completed.copyId, completed.outcomes);
      return formatTask(view, row);
    }
  }
  await session.write([completeTaskIntent(taskId, now, snapshot.meMemberId)]);
  const { view, row } = session.readBack('task', taskId);
  return formatTask(view, row);
}

export function taskWriteTools(): ToolDef[] {
  return [
    {
      name: 'create_task',
      description:
        'Create a task. Rules:\n' +
        '1. Before creating, look for a task with the same title or intent (search_tasks covers every list that is not archived, completed tasks included). If an active one exists, change it with update_task instead. If the match is completed, reopen it with uncomplete_task only when that completion should be undone (ticked by mistake, or not actually finished); it keeps its old dates and reminders, so follow with update_task if they changed. A new round of the same errand is a new task.\n' +
        '2. Timed items (meetings, classes, workouts, a to-do you want pinged at a set time): set both `start` and `due` in ISO 8601 with the appropriate offset (for example 2026-04-20T13:00:00+08:00; call get_user_profile for today and the default timezone); a timed task needs both.\n' +
        '3. All-day items: set `start` to the date (2026-04-20) and, for several days, `due` to the last day. Never combine a time with `all_day`.\n' +
        "4. One piece of work you want reminding about on several days but finish once (chasing a colleague, a follow-up before a deadline): one task with `start` on the last day and relative reminders for the earlier ones, e.g. start Thu 09:00 with reminder 'TRIGGER:-P2D,TRIGGER:-P1D,TRIGGER:PT0S'. Ticking it off then stops the rest; `repeat` or one task per day would keep firing after the work is done. Split into separate tasks only when the clock times themselves differ.\n" +
        "5. Keep times out of the title (not 'Badminton 13:00-14:00'); put them in start/due.\n" +
        '6. Match existing task formatting conventions within the same project (title style, content structure, reminder, tags).\n' +
        '7. Paid subscriptions: set `subscription` ({ amount, currency, icon?: { emoji } | { app_store } }), single-day all-day `start` (first billing date), and WEEKLY/MONTHLY/YEARLY `repeat` (INTERVAL/UNTIL only, no BYDAY/BYMONTHDAY or `repeat_from`). `{ app_store: "Netflix" }` fetches a 180px JPEG icon best-effort (on failure the task is still created without an icon and returns `icon_note`). To stop, resume, or change price/icon later, use `update_task`; to inspect subscriptions and monthly totals, use `list_subscriptions`.\n' +
        '`reminder` and `repeat` need a date in the same call; the call is rejected without one. The project must be writable (can_write in list_projects). To create multiple tasks in one call, use batch_add_tasks.',
      inputSchema: {
        type: 'object',
        required: ['project_id', 'title'],
        properties: { project_id: PROJECT_ID, ...TASK_FIELDS },
      },
      run: async (args, ctx) => {
        const { task, subscriptionSpec } = parseCreateTaskArgs(args, ctx);
        let iconNote: string | undefined;
        if (subscriptionSpec !== undefined) {
          const lookup = await lookupAppStoreIcon(subscriptionSpec.appStoreQuery, { fetch: ctx.services?.fetch });
          if (lookup.ok) {
            task.subscription = encodeSubscriptionJson({
              ...subscriptionSpec.subscription,
              icon: { image: lookup.imageBase64 },
            });
          } else {
            iconNote = formatIconLookupNote(subscriptionSpec.appStoreQuery, lookup.reason, false);
          }
        }
        const session = await openWriteSession(ctx);
        const { snapshot, now } = session;
        requireWritableList(snapshot, task.projectId);
        if (task.assigneeId) validateAssignee(snapshot, task.projectId, task.assigneeId);
        const id = uuidv7(now);
        await session.write(newTaskIntents(snapshot, ctx.userId, id, task, now));
        const { view, row } = session.readBack('task', id);
        return { ...formatTask(view, row), ...(iconNote !== undefined && { icon_note: iconNote }) };
      },
    },
    {
      name: 'update_task',
      description:
        'Update fields of an existing task. Pass only the fields you want to change; omitted fields are kept.\n' +
        '- The schedule is rebuilt only when `start` or `due` is given. `start` alone removes the end; send both to keep a duration. `due` alone keeps the current start. `timezone` alone moves the task to that zone at the same wall-clock time. `all_day` needs `start` or `due`. On a repeating task there is no single-occurrence change: a new `start` moves the series, so without BYDAY/BYMONTHDAY later occurrences follow the new date.\n' +
        '- `start: ""` removes the date, together with its reminders and repeat. `due: ""` removes only the end.\n' +
        '- `repeat: ""` stops repeating (and clears `repeat_from`). `repeat_from: "completion"` repeats from the completion date; `""` or `null` resets to the scheduled due date. `reminder` replaces all reminders (`""` removes them) and needs the task to have a date.\n' +
        '- `assignee_id` assigns the task to a project member (`""` or `null` clears it; on inbox or personal lists only your own member_id is allowed).\n' +
        '- `subscription` sets or clears paid-subscription metadata (`null` clears; omitting `icon` preserves any existing icon including images; `icon: null` clears the icon; `icon` accepts `{ emoji }` or `{ app_store }` for best-effort App Store 180px JPEG lookup—on failure the existing icon is preserved and `icon_note` explains why). To change price/currency/icon pass `subscription`; to stop a subscription pass `repeat` with `UNTIL=YYYYMMDD` set to today; to resume pass `repeat` without `UNTIL`, but only if no billing date fell between `UNTIL` and today; otherwise leave the stopped one as history and create a new subscription starting today, so skipped periods are not counted. Subscription tasks must remain single-day all-day with `start` and a WEEKLY/MONTHLY/YEARLY `repeat` (no BYDAY/BYMONTHDAY, no `repeat_from`).\n' +
        '- `subtasks` reconciles the checklist to this ordered title list (omit to leave items untouched): items matching an existing exact title keep their id and checked state (duplicates pair in order), unmatched old items are deleted, and unmatched new titles are added unchecked. Prefer add_checklist_item, update_checklist_item, or delete_checklist_item for single-item changes or toggling checked state. `tags` replaces all tags.\n' +
        '- `project_id` must be the task\'s current project; use move_task to move it.',
      inputSchema: {
        type: 'object',
        required: ['project_id', 'task_id'],
        properties: {
          project_id: PROJECT_ID,
          task_id: TASK_ID,
          ...TASK_FIELDS,
          priority: { ...TASK_FIELDS.priority, description: 'Task priority; omit to keep the current one.' },
          subtasks: {
            ...TASK_FIELDS.subtasks,
            description:
              'Reconciles the checklist to this ordered list of titles: exact-title matches keep id and checked state (duplicates pair in order), unmatched old items are deleted, new titles are added unchecked. Use add_checklist_item, update_checklist_item, or delete_checklist_item for single-item edits.',
          },
        },
      },
      run: async (args, ctx) => {
        const projectId = requireStr(args, 'project_id');
        const taskId = requireStr(args, 'task_id');
        const rawTitle = optString(args, 'title');
        const title = rawTitle === undefined ? undefined : parseTitle(rawTitle);
        const content = parseContent(args);
        const priority = parsePriority(args);
        const start = optString(args, 'start');
        const due = optString(args, 'due');
        const allDay = optBoolean(args, 'all_day');
        const timezone = nonBlank(optString(args, 'timezone'));
        const reminder = optString(args, 'reminder');
        const repeat = optString(args, 'repeat');
        const repeatFrom = parseRepeatFrom(args);
        const assigneeId = optNullableString(args, 'assignee_id');
        const countdown = optBoolean(args, 'countdown');
        // Validate subscription syntax up front before loading a snapshot; existing icon preservation
        // is resolved once the current task row is read.
        const preParsedSub = parseSubscriptionArg(args);
        const subtasks = optStringList(args, 'subtasks');
        const rawTags = optStringList(args, 'tags');
        if (allDay !== undefined && start === undefined && nonBlank(due) === undefined) {
          throw new ToolValidationError('all_day', "'all_day' only applies together with start or due");
        }
        const reminders = reminder === undefined ? undefined : parseReminderCsv(reminder);
        const repeatRule = repeat === undefined ? undefined : repeat.trim() === '' ? null : validateRepeat(repeat);

        let appStoreLookup: AppStoreLookupResult | undefined;
        if (preParsedSub?.appStoreQuery !== undefined) {
          appStoreLookup = await lookupAppStoreIcon(preParsedSub.appStoreQuery, { fetch: ctx.services?.fetch });
        }

        const session = await openWriteSession(ctx);
        const { snapshot, now } = session;
        const task = taskIn(snapshot, taskId, projectId);
        requireWritableList(snapshot, projectId);
        if (assigneeId) validateAssignee(snapshot, projectId, assigneeId);
        const cur = rowSchedule(task.row);
        const sctx = scheduleContext(ctx, cur?.timeZone ?? null);

        // undefined = schedule untouched (its columns stay out of the op so the zone is not rewritten).
        let next: Schedule | null | undefined;
        if (start !== undefined) {
          next =
            start.trim() === ''
              ? null
              : scheduleFromAPI({ start, due: nonBlank(due) ?? null, allDay: allDay ?? null, timeZone: timezone ?? null }, sctx);
        } else if (nonBlank(due) !== undefined) {
          next = cur
            ? scheduleWithDue(cur, { due: due!, allDay: allDay ?? null, timeZone: timezone ?? null }, sctx)
            : scheduleFromAPI({ due: due!, allDay: allDay ?? null, timeZone: timezone ?? null }, sctx);
        } else if (due !== undefined && cur) {
          next = { ...cur, endDay: null, endMinute: null };
        } else if (timezone !== undefined) {
          if (!cur) throw new ToolValidationError('timezone', "'timezone' needs a task with a date; give start or due too");
          if (!isValidTimeZone(timezone)) throw new ToolValidationError('timezone', `Unknown IANA time zone: ${timezone}`);
          next = { ...cur, timeZone: timezone };
        }
        const timing = resolveTaskTimingPatch(task.row, { schedule: next, repeatRule, repeatFrom });
        if (timing.effectiveSchedule === null) {
          if (reminders !== undefined && reminders.length > 0) throw new ToolValidationError('reminder', NEEDS_DATE('reminder'));
          if (repeatRule) throw new ToolValidationError('repeat', NEEDS_DATE('repeat'));
        }

        const parsedSub = parseSubscriptionArg(args, task.row.subscription);
        const existingSub = parseSubscriptionJson(task.row.subscription);
        let effectiveSub: Subscription | null;
        let subscriptionPatch: string | null | undefined;
        let iconNote: string | undefined;
        if (parsedSub === undefined) {
          effectiveSub = existingSub;
          subscriptionPatch = undefined;
        } else if (parsedSub === null) {
          effectiveSub = null;
          subscriptionPatch = null;
        } else if (parsedSub.appStoreQuery !== undefined && appStoreLookup !== undefined) {
          if (appStoreLookup.ok) {
            effectiveSub = { ...parsedSub.subscription, icon: { image: appStoreLookup.imageBase64 } };
          } else {
            effectiveSub = parsedSub.subscription;
            iconNote = formatIconLookupNote(
              parsedSub.appStoreQuery,
              appStoreLookup.reason,
              existingSub?.icon !== undefined,
            );
          }
          subscriptionPatch = encodeSubscriptionJson(effectiveSub);
        } else {
          effectiveSub = parsedSub.subscription;
          subscriptionPatch = encodeSubscriptionJson(effectiveSub);
        }

        if (effectiveSub !== null) {
          try {
            validateSubscriptionTaskState(effectiveSub, {
              schedule: timing.effectiveSchedule,
              repeatRule: timing.effectiveRepeat,
              repeatFrom: timing.effectiveRepeatFrom,
              isCompleted: num(task, 'status') === 2,
            });
          } catch (e) {
            throw new ToolValidationError('subscription', e instanceof Error ? e.message : String(e));
          }
        }

        const tags = rawTags === undefined ? undefined : normalizeTagLabels(rawTags);
        const patch = {
          title, content, priority, schedule: next, reminders, repeatRule, repeatFrom, assigneeId, countdown,
          subscription: subscriptionPatch, tags, subtasks,
        };
        const intents = patchTaskIntents(snapshot, ctx.userId, task, patch, now);
        if (intents === null) throw new Error('Nothing to update: give at least one field to change');
        if (intents.length > 0) await session.write(intents);
        const { view, row } = session.readBack('task', taskId);
        return { ...formatTask(view, row), ...(iconNote !== undefined && { icon_note: iconNote }) };
      },
    },
    {
      name: 'complete_task',
      description:
        'Mark a task completed. For a repeating task, the current occurrence is recorded as a separate completed task (returned, with a copy of the checklist) and the task itself moves to its next occurrence on or after today, with its checklist reopened; later occurrences are not cancelled. Completing an already completed task returns it unchanged. Paid-subscription tasks (with `subscription` set) are rejected; to stop one, use update_task to pass its `repeat` with UNTIL=YYYYMMDD set to today. Errors when the task is not in that project; the project must be writable. To complete multiple tasks in one call, use complete_tasks.',
      inputSchema: {
        type: 'object',
        required: ['project_id', 'task_id'],
        properties: { project_id: PROJECT_ID, task_id: TASK_ID },
      },
      run: async (args, ctx) => {
        const projectId = requireStr(args, 'project_id');
        const taskId = requireStr(args, 'task_id');
        const session = await openWriteSession(ctx);
        const { snapshot } = session;
        const task = taskIn(snapshot, taskId, projectId);
        requireWritableList(snapshot, projectId);
        assertNotSubscriptionTask(task);
        if (num(task, 'status') === 2) return formatTask(snapshot, task);
        return completeSingleOpenTask(session, task, defaultTimeZoneOf(ctx));
      },
    },
    {
      name: 'uncomplete_task',
      description:
        'Reopen a completed task (sets status to 0 and clears completed_at). Returns an already active task unchanged. Reopening a completed copy of a repeating task only reopens that copy without affecting the original repeating task. Errors when the task is not in that project; the project must be writable.',
      inputSchema: {
        type: 'object',
        required: ['project_id', 'task_id'],
        properties: { project_id: PROJECT_ID, task_id: TASK_ID },
      },
      run: async (args, ctx) => {
        const projectId = requireStr(args, 'project_id');
        const taskId = requireStr(args, 'task_id');
        const session = await openWriteSession(ctx);
        const { snapshot } = session;
        const task = taskIn(snapshot, taskId, projectId);
        requireWritableList(snapshot, projectId);
        if (num(task, 'status') === 0) return formatTask(snapshot, task);
        await session.write([uncompleteTaskIntent(taskId)]);
        const { view, row } = session.readBack('task', taskId);
        return formatTask(view, row);
      },
    },
    {
      name: 'restore_task',
      description:
        'Restore a soft-deleted task from the trash. If its original project still exists and is writable, restores in place (if that project is archived, the task stays hidden from the list, search and write tools until it is unarchived; tell the user); if its original project was deleted or is missing, moves the task to your inbox (which must be writable) and restores it. Returns an un-deleted task unchanged; errors if permanently deleted (purged) or if project_id is given and does not match. If search_tasks cannot find the task, it may be in the trash—call search_tasks with include_deleted: true to find its task_id.',
      inputSchema: {
        type: 'object',
        required: ['task_id'],
        properties: {
          task_id: TASK_ID,
          project_id: {
            type: 'string',
            description: 'Optional. Expected current project id of the task; errors if it belongs to a different project.',
          },
        },
      },
      run: async (args, ctx) => {
        const taskId = requireStr(args, 'task_id');
        const expectedProjectId = parseOptionalProjectId(args);
        const session = await openWriteSession(ctx);
        const { snapshot } = session;
        const task = snapshot.findRow('task', taskId);
        if (!task) throw new Error(`Unknown task_id '${taskId}'`);
        if (!isNil(task.row.purgedAt)) {
          throw new Error(`Task '${taskId}' was permanently deleted and cannot be restored`);
        }
        const origProjectId = String(task.row.projectId ?? '');
        const origProject = snapshot.findRow('project', origProjectId);
        const origAlive = origProject !== undefined && isLiveRow(origProject.row);
        if (origProject !== undefined && isNil(origProject.row.purgedAt) && !snapshot.canWrite(origProjectId)) {
          throw new Error(
            `Project '${origProjectId}' is read-only for you (role: ${snapshotRole(snapshot, origProjectId) ?? 'none'})`,
          );
        }
        if (isNil(task.row.deletedAt)) return formatTask(snapshot, task);
        if (expectedProjectId !== undefined && origProjectId !== expectedProjectId) {
          throw new Error(`Task '${taskId}' is not in project '${expectedProjectId}' (it is in '${origProjectId}')`);
        }
        let targetProjectId: string | undefined;
        if (!origAlive) {
          const inboxId = snapshot.inboxProjectId!;
          requireWritableList(snapshot, inboxId);
          targetProjectId = inboxId;
        }
        await session.write([restoreTaskIntent(taskId, targetProjectId)]);
        const { view, row } = session.readBack('task', taskId);
        return formatTask(view, row);
      },
    },
    {
      name: 'delete_task',
      description:
        'Move a task to the trash; it can be restored with restore_task or from the DayDo app\'s trash. Confirm with the user before calling unless they explicitly asked to delete; prefer complete_task for finished work. Errors when the task is not in that project; on success returns {deleted:true, task_id, title}.',
      inputSchema: {
        type: 'object',
        required: ['project_id', 'task_id'],
        properties: { project_id: PROJECT_ID, task_id: TASK_ID },
      },
      run: async (args, ctx) => {
        const projectId = requireStr(args, 'project_id');
        const taskId = requireStr(args, 'task_id');
        const session = await openWriteSession(ctx);
        const { snapshot, now } = session;
        const task = taskIn(snapshot, taskId, projectId);
        requireWritableList(snapshot, projectId);
        await session.write([trashTaskIntent(taskId, now)]);
        return { deleted: true, task_id: taskId, title: String(task.row.title ?? '') };
      },
    },
    {
      name: 'move_task',
      description:
        "Move a single task to a different project (list). Requires the task's current project (from_project_id) and the destination (to_project_id); you need write access to both. `assignee_id` is kept; clear it with update_task if the assignee should not follow.",
      inputSchema: {
        type: 'object',
        required: ['task_id', 'from_project_id', 'to_project_id'],
        properties: {
          task_id: TASK_ID,
          from_project_id: { type: 'string', description: "The task's current project id." },
          to_project_id: { type: 'string', description: 'Destination project id.' },
        },
      },
      run: async (args, ctx) => {
        const taskId = requireStr(args, 'task_id');
        const from = requireStr(args, 'from_project_id');
        const to = requireStr(args, 'to_project_id');
        const session = await openWriteSession(ctx);
        const { snapshot } = session;
        taskIn(snapshot, taskId, from);
        requireLiveProject(snapshot, to);
        requireWritableList(snapshot, from);
        requireWritableList(snapshot, to);
        if (from !== to) {
          await session.write([moveTaskIntent(taskId, to)]);
        }
        const { view, row } = session.readBack('task', taskId);
        return formatTask(view, row);
      },
    },
    {
      name: 'move_all',
      description:
        'Move ALL active (incomplete) tasks from one project (list) to another in one call; completed tasks stay. It moves every active task in the source project, so confirm with the user before calling. You need write access to both. Assignees are kept.',
      inputSchema: {
        type: 'object',
        required: ['from_project_id', 'to_project_id'],
        properties: {
          from_project_id: { type: 'string', description: 'Source project id.' },
          to_project_id: { type: 'string', description: 'Destination project id.' },
        },
      },
      run: async (args, ctx) => {
        const from = requireStr(args, 'from_project_id');
        const to = requireStr(args, 'to_project_id');
        const session = await openWriteSession(ctx);
        const { snapshot } = session;
        requireLiveProject(snapshot, from);
        requireLiveProject(snapshot, to);
        requireWritableList(snapshot, from);
        requireWritableList(snapshot, to);
        const tasks = from === to ? [] : openTasksOf(snapshot, from);
        if (tasks.length > 0) {
          await session.write(tasks.map((t) => moveTaskIntent(idOf(t), to)));
        }
        return { moved: tasks.length, from_project_id: from, to_project_id: to, task_ids: tasks.map(idOf) };
      },
    },
  ];
}
