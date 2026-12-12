// Checklist item write tools (spec/mcp.md 8): add_checklist_item, update_checklist_item,
// delete_checklist_item. Write intents live in serverops/taskWrites.ts.
import { uuidv7 } from '../../domain/uuid';
import type { Snapshot, SnapshotRow } from '../../serverops/snapshot';
import {
  addChecklistItemIntent,
  deleteChecklistItemIntent,
  updateChecklistItemIntent,
} from '../../serverops/taskWrites';
import { isLiveRow, isNil } from '../../serverops/values';
import { formatChecklistItem } from '../format';
import {
  openWriteSession,
  requireStr,
  requireWritableList,
  ToolValidationError,
  type ToolDef,
} from '../toolkit';
import { PROJECT_ID, TASK_ID, taskIn } from './tasksRead';

const ITEM_ID = { type: 'string', description: 'Checklist item `id` from get_task or add_checklist_item.' };

function parseRequiredTitle(args: Record<string, unknown>): string {
  const v = args.title;
  if (typeof v !== 'string') {
    throw new ToolValidationError('title', "Argument 'title' must be a string");
  }
  const title = v.trim();
  if (title === '') {
    throw new ToolValidationError('title', "Argument 'title' must not be empty");
  }
  return title;
}

function parseOptionalTitle(args: Record<string, unknown>): string | undefined {
  const v = args.title;
  if (isNil(v)) return undefined;
  if (typeof v !== 'string') {
    throw new ToolValidationError('title', "Argument 'title' must be a string");
  }
  const title = v.trim();
  if (title === '') {
    throw new ToolValidationError('title', "Argument 'title' must not be empty");
  }
  return title;
}

function parseOptionalDone(args: Record<string, unknown>): boolean | undefined {
  const v = args.done;
  if (isNil(v)) return undefined;
  if (typeof v !== 'boolean') {
    throw new ToolValidationError('done', "Argument 'done' must be a boolean");
  }
  return v;
}

/** A live checklist item that belongs to `taskId`. */
function itemIn(snapshot: Snapshot, itemId: string, taskId: string): SnapshotRow {
  const item = snapshot.findRow('checklistItem', itemId);
  if (!item || !isLiveRow(item.row)) {
    throw new Error(`Unknown item_id '${itemId}'`);
  }
  if (item.row.taskId !== taskId) {
    throw new Error(`Checklist item '${itemId}' does not belong to task '${taskId}'`);
  }
  return item;
}

export function checklistTools(): ToolDef[] {
  return [
    {
      name: 'add_checklist_item',
      description:
        'Append a new unchecked checklist item to an existing task. The task must be in `project_id` and the project must be writable. Returns the created item `{id, title, status, sort_key, completed_at}`.',
      inputSchema: {
        type: 'object',
        required: ['project_id', 'task_id', 'title'],
        properties: {
          project_id: PROJECT_ID,
          task_id: TASK_ID,
          title: {
            type: 'string',
            description: 'Checklist item title; surrounding whitespace is trimmed and it must not be empty.',
          },
        },
      },
      run: async (args, ctx) => {
        const projectId = requireStr(args, 'project_id');
        const taskId = requireStr(args, 'task_id');
        const title = parseRequiredTitle(args);

        const session = await openWriteSession(ctx);
        const { snapshot, now } = session;
        taskIn(snapshot, taskId, projectId);
        requireWritableList(snapshot, projectId);
        const id = uuidv7(now);
        await session.write([addChecklistItemIntent(snapshot, taskId, id, title)]);
        const { row } = session.readBack('checklistItem', id);
        return formatChecklistItem(row);
      },
    },
    {
      name: 'update_checklist_item',
      description:
        'Update a single checklist item on a task: rename it (`title`) and/or toggle its checked state (`done`). Give at least one of `title` or `done`; omitted fields are kept. Setting `done: true` marks status 1 with `completed_at`; `done: false` resets to status 0 and clears `completed_at`. The project must be writable.',
      inputSchema: {
        type: 'object',
        required: ['project_id', 'task_id', 'item_id'],
        properties: {
          project_id: PROJECT_ID,
          task_id: TASK_ID,
          item_id: ITEM_ID,
          title: {
            type: 'string',
            description: 'New checklist item title; surrounding whitespace is trimmed and it must not be empty.',
          },
          done: {
            type: 'boolean',
            description: 'Checked state: true marks done (status 1, sets completed_at), false reopens (status 0, clears completed_at).',
          },
        },
      },
      run: async (args, ctx) => {
        const projectId = requireStr(args, 'project_id');
        const taskId = requireStr(args, 'task_id');
        const itemId = requireStr(args, 'item_id');
        const title = parseOptionalTitle(args);
        const done = parseOptionalDone(args);
        if (title === undefined && done === undefined) {
          throw new Error('Nothing to update: give title or done');
        }

        const session = await openWriteSession(ctx);
        const { snapshot, now } = session;
        taskIn(snapshot, taskId, projectId);
        requireWritableList(snapshot, projectId);
        itemIn(snapshot, itemId, taskId);
        const intent = updateChecklistItemIntent(itemId, { title, done }, now);
        if (intent === null) throw new Error('Nothing to update: give title or done');
        await session.write([intent]);
        const { row } = session.readBack('checklistItem', itemId);
        return formatChecklistItem(row);
      },
    },
    {
      name: 'delete_checklist_item',
      description:
        'Soft-delete a single checklist item from a task. The task must be in `project_id`, the project must be writable, and the item must belong to that task. Returns `{deleted: true, item_id}`.',
      inputSchema: {
        type: 'object',
        required: ['project_id', 'task_id', 'item_id'],
        properties: {
          project_id: PROJECT_ID,
          task_id: TASK_ID,
          item_id: ITEM_ID,
        },
      },
      run: async (args, ctx) => {
        const projectId = requireStr(args, 'project_id');
        const taskId = requireStr(args, 'task_id');
        const itemId = requireStr(args, 'item_id');

        const session = await openWriteSession(ctx);
        const { snapshot, now } = session;
        taskIn(snapshot, taskId, projectId);
        requireWritableList(snapshot, projectId);
        itemIn(snapshot, itemId, taskId);
        await session.write([deleteChecklistItemIntent(itemId, now)]);
        return { deleted: true, item_id: itemId };
      },
    },
  ];
}
