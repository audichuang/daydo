// Batch task write tools (spec/mcp.md 8): batch_add_tasks, complete_tasks.
import { encodeSubscriptionJson } from '../../domain/subscription';
import { uuidv7 } from '../../domain/uuid';
import type { SnapshotRow } from '../../serverops/snapshot';
import { batchNewTaskIntents, completeTaskIntent } from '../../serverops/taskWrites';
import {
  formatIconLookupNote,
  lookupAppStoreIconsBatch,
  MAX_APP_STORE_LOOKUPS_PER_BATCH,
} from '../appStoreIcon';
import { formatTask } from '../format';
import {
  defaultTimeZoneOf,
  openWriteSession,
  requireWritableList,
  ToolValidationError,
  type ToolDef,
} from '../toolkit';
import { assertNotSubscriptionTask, completeSingleOpenTask, isRepeatingOpen } from './tasks';
import { parseCreateTaskArgs, TASK_FIELDS, validateAssignee, type ParsedCreateTask } from './taskInput';
import { idOf, num, PROJECT_ID } from './tasksRead';

const MAX_BATCH_SIZE = 20;

const BATCH_TASK_ITEM_SCHEMA = {
  type: 'object',
  required: ['project_id', 'title'],
  properties: { project_id: PROJECT_ID, ...TASK_FIELDS },
} as const;

function isPlainObject(v: unknown): v is Record<string, unknown> {
  return typeof v === 'object' && v !== null && !Array.isArray(v);
}

export function taskBatchTools(): ToolDef[] {
  return [
    {
      name: 'batch_add_tasks',
      description:
        `Create 1 to ${MAX_BATCH_SIZE} tasks in a single call. Each element of \`tasks\` accepts the same arguments as \`create_task\` (including paid subscriptions). Every task is validated before anything is written; validation errors carry the failing index (tasks[i].field). Tasks for the same list receive distinct ascending sortKeys in input order, and shared new tags are created once. App Store icon lookups (\`subscription.icon: { app_store }\`) are deduplicated across the batch and capped at ${MAX_APP_STORE_LOOKUPS_PER_BATCH} unique apps per call; failed or capped lookups still create the task without an icon and attach \`icon_note\`. Returns an array of created tasks in input order.`,
      inputSchema: {
        type: 'object',
        required: ['tasks'],
        properties: {
          tasks: {
            type: 'array',
            items: BATCH_TASK_ITEM_SCHEMA,
            description: `Array of 1 to ${MAX_BATCH_SIZE} create_task argument objects.`,
          },
        },
      },
      run: async (args, ctx) => {
        const rawTasks = args.tasks;
        if (!Array.isArray(rawTasks)) {
          throw new ToolValidationError('tasks', `Argument 'tasks' must be an array of 1-${MAX_BATCH_SIZE} task objects`);
        }
        if (rawTasks.length < 1 || rawTasks.length > MAX_BATCH_SIZE) {
          throw new ToolValidationError('tasks', `Argument 'tasks' must contain between 1 and ${MAX_BATCH_SIZE} tasks`);
        }

        const parsed: ParsedCreateTask[] = [];
        for (let i = 0; i < rawTasks.length; i += 1) {
          const item = rawTasks[i];
          if (!isPlainObject(item)) {
            throw new ToolValidationError(`tasks[${i}]`, `tasks[${i}] must be an object`);
          }
          try {
            parsed.push(parseCreateTaskArgs(item, ctx));
          } catch (e) {
            if (e instanceof ToolValidationError) {
              throw new ToolValidationError(`tasks[${i}].${e.field}`, `tasks[${i}].${e.field}: ${e.message}`);
            }
            const msg = e instanceof Error ? e.message : String(e);
            throw new ToolValidationError(`tasks[${i}]`, `tasks[${i}]: ${msg}`);
          }
        }

        const iconNotes: Array<string | undefined> = parsed.map(() => undefined);
        const queries = parsed.map((p) => p.subscriptionSpec?.appStoreQuery);
        if (queries.some((q) => q !== undefined)) {
          const lookups = await lookupAppStoreIconsBatch(queries, { fetch: ctx.services?.fetch });
          for (let i = 0; i < parsed.length; i += 1) {
            const spec = parsed[i]!.subscriptionSpec;
            const res = lookups[i];
            if (spec === undefined || res === undefined) continue;
            if (res.ok) {
              parsed[i]!.task.subscription = encodeSubscriptionJson({
                ...spec.subscription,
                icon: { image: res.imageBase64 },
              });
            } else {
              iconNotes[i] = formatIconLookupNote(spec.appStoreQuery, res.reason, false);
            }
          }
        }

        const session = await openWriteSession(ctx);
        const { snapshot, now } = session;
        for (let i = 0; i < parsed.length; i += 1) {
          const { task } = parsed[i]!;
          try {
            requireWritableList(snapshot, task.projectId);
          } catch (e) {
            const msg = e instanceof Error ? e.message : String(e);
            throw new ToolValidationError(`tasks[${i}].project_id`, `tasks[${i}].project_id: ${msg}`);
          }
          if (task.assigneeId) {
            try {
              validateAssignee(snapshot, task.projectId, task.assigneeId);
            } catch (e) {
              if (e instanceof ToolValidationError) {
                throw new ToolValidationError(`tasks[${i}].${e.field}`, `tasks[${i}].${e.field}: ${e.message}`);
              }
              throw e;
            }
          }
        }

        const entries = parsed.map(({ task }) => ({ id: uuidv7(now), task }));
        await session.write(batchNewTaskIntents(snapshot, ctx.userId, entries, now));
        return entries.map(({ id }, i) => {
          const { view, row } = session.readBack('task', id);
          const note = iconNotes[i];
          return { ...formatTask(view, row), ...(note !== undefined && { icon_note: note }) };
        });
      },
    },
    {
      name: 'complete_tasks',
      description:
        `Mark 1 to ${MAX_BATCH_SIZE} tasks completed in one call (duplicates in \`task_ids\` are deduplicated in order). Every task is validated (live task, writable list, not a paid subscription) before anything is written, so one invalid task rejects the whole call. Already completed tasks are returned as-is. Non-repeating tasks are written together in one batch; repeating tasks advance one at a time via the same occurrence logic as \`complete_task\`. Returns [{task_id, result}] in deduplicated input order.`,
      inputSchema: {
        type: 'object',
        required: ['task_ids'],
        properties: {
          task_ids: {
            type: 'array',
            items: { type: 'string' },
            description: `1 to ${MAX_BATCH_SIZE} task IDs to complete (duplicates are deduplicated, preserving order).`,
          },
        },
      },
      run: async (args, ctx) => {
        const rawIds = args.task_ids;
        if (!Array.isArray(rawIds)) {
          throw new ToolValidationError('task_ids', `Argument 'task_ids' must be an array of 1-${MAX_BATCH_SIZE} task IDs`);
        }
        if (rawIds.length < 1 || rawIds.length > MAX_BATCH_SIZE) {
          throw new ToolValidationError('task_ids', `Argument 'task_ids' must contain between 1 and ${MAX_BATCH_SIZE} task IDs`);
        }
        const taskIds: string[] = [];
        const seen = new Set<string>();
        for (let i = 0; i < rawIds.length; i += 1) {
          const id = rawIds[i];
          if (typeof id !== 'string' || id.trim() === '') {
            throw new ToolValidationError(`task_ids[${i}]`, `task_ids[${i}] must be a non-empty string`);
          }
          if (!seen.has(id)) {
            seen.add(id);
            taskIds.push(id);
          }
        }

        const session = await openWriteSession(ctx);
        const { snapshot, now } = session;
        const liveById = new Map(snapshot.liveTasks().map((t) => [idOf(t), t]));
        const validated: SnapshotRow[] = [];
        for (const taskId of taskIds) {
          const task = liveById.get(taskId);
          if (!task) throw new Error(`Unknown task_id '${taskId}'`);
          requireWritableList(snapshot, String(task.row.projectId));
          assertNotSubscriptionTask(task);
          validated.push(task);
        }

        const resultsById = new Map<string, ReturnType<typeof formatTask>>();
        const plainTasks: SnapshotRow[] = [];
        const repeatingTasks: SnapshotRow[] = [];
        for (const task of validated) {
          const taskId = idOf(task);
          if (num(task, 'status') === 2) {
            resultsById.set(taskId, formatTask(snapshot, task));
            continue;
          }
          if (isRepeatingOpen(task)) {
            repeatingTasks.push(task);
          } else {
            plainTasks.push(task);
          }
        }

        if (plainTasks.length > 0) {
          await session.write(plainTasks.map((t) => completeTaskIntent(idOf(t), now, snapshot.meMemberId)));
          for (const task of plainTasks) {
            const taskId = idOf(task);
            const { view, row } = session.readBack('task', taskId);
            resultsById.set(taskId, formatTask(view, row));
          }
        }

        const defaultTimeZone = defaultTimeZoneOf(ctx);
        for (const task of repeatingTasks) {
          const taskId = idOf(task);
          resultsById.set(taskId, await completeSingleOpenTask(session, task, defaultTimeZone));
        }

        return taskIds.map((task_id) => ({ task_id, result: resultsById.get(task_id)! }));
      },
    },
  ];
}
