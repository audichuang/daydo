// Shared task argument parsing and schema fields for create_task, update_task, and batch_add_tasks.
import { validateRepeat } from '../../domain/recurrence';
import { parseReminderCsv } from '../../domain/reminders';
import { scheduleFromAPI, type Schedule, type ScheduleContext } from '../../domain/schedule';
import {
  encodeSubscriptionJson,
  parseMcpSubscriptionInput,
  validateSubscriptionTaskState,
  type ParsedMcpSubscriptionInput,
  type Subscription,
} from '../../domain/subscription';
import { normalizeTagLabels } from '../../domain/tags';
import type { Snapshot } from '../../serverops/snapshot';
import type { NewTask } from '../../serverops/taskWrites';
import { isLiveRow, isNil } from '../../serverops/values';
import {
  defaultTimeZoneOf,
  isEmpty,
  parseTitle,
  requireStr,
  ToolValidationError,
  type ToolContext,
} from '../toolkit';

const PRIORITY: Record<string, number> = { none: 0, low: 1, medium: 3, high: 5 };

export function optString(args: Record<string, unknown>, field: string): string | undefined {
  const v = args[field];
  if (isNil(v)) return undefined;
  if (typeof v !== 'string') throw new ToolValidationError(field, `Argument '${field}' must be a string`);
  return v;
}

/** The string, or undefined when absent or blank. */
export function nonBlank(v: string | undefined): string | undefined {
  return v === undefined || v.trim() === '' ? undefined : v;
}

export function optBoolean(args: Record<string, unknown>, field: string): boolean | undefined {
  const v = args[field];
  if (isNil(v)) return undefined;
  if (typeof v !== 'boolean') throw new ToolValidationError(field, `Argument '${field}' must be a boolean`);
  return v;
}

export function optStringList(args: Record<string, unknown>, field: string): string[] | undefined {
  const v = args[field];
  if (isNil(v)) return undefined;
  if (!Array.isArray(v) || !v.every((x) => typeof x === 'string')) {
    throw new ToolValidationError(field, `Argument '${field}' must be an array of strings`);
  }
  return v as string[];
}

/** Some clients deliver the two characters `\n` instead of a real line break. */
export function parseContent(args: Record<string, unknown>): string | undefined {
  return optString(args, 'content')?.replace(/\\r\\n/g, '\n').replace(/\\n/g, '\n');
}

export function parsePriority(args: Record<string, unknown>): number | undefined {
  const v = nonBlank(optString(args, 'priority'));
  if (v === undefined) return undefined;
  const n = PRIORITY[v];
  if (n === undefined) throw new ToolValidationError('priority', "Argument 'priority' must be none, low, medium or high");
  return n;
}

/**
 * Optional string that distinguishes omitted (`undefined`) from explicit clear (`null` or blank string).
 */
export function optNullableString(args: Record<string, unknown>, field: string): string | null | undefined {
  if (!Object.hasOwn(args, field) || args[field] === undefined) return undefined;
  const v = args[field];
  if (v === null) return null;
  if (typeof v !== 'string') {
    throw new ToolValidationError(field, `Argument '${field}' must be a string or null`);
  }
  return v.trim() === '' ? null : v;
}

export function parseRepeatFrom(args: Record<string, unknown>): 'completion' | null | undefined {
  const v = optNullableString(args, 'repeat_from');
  if (v === undefined || v === null) return v;
  if (v !== 'completion') {
    throw new ToolValidationError('repeat_from', "Argument 'repeat_from' must be 'completion' or null");
  }
  return 'completion';
}

export function parseSubscriptionArg(
  args: Record<string, unknown>,
  existingRaw?: unknown,
): ParsedMcpSubscriptionInput | null | undefined {
  if (!Object.hasOwn(args, 'subscription') || args.subscription === undefined) return undefined;
  try {
    return parseMcpSubscriptionInput(args.subscription, { existingRaw });
  } catch (e) {
    throw new ToolValidationError('subscription', e instanceof Error ? e.message : String(e));
  }
}

/**
 * Validates that `assigneeId` may be assigned on `projectId`: must be a live projectMember on
 * shared lists; on inbox or personal lists only the caller's own `meMemberId` is allowed.
 */
export function validateAssignee(snapshot: Snapshot, projectId: string, assigneeId: string): void {
  const project = snapshot.findRow('project', projectId);
  const liveMemberIds = new Set(
    snapshot
      .rows('projectMember')
      .filter((pm) => pm.row.projectId === projectId && isLiveRow(pm.row))
      .map((pm) => String(pm.row.memberId)),
  );
  const isPersonal = project?.row.isInbox === true || liveMemberIds.size <= 1;
  if (isPersonal) {
    if (snapshot.meMemberId === null || assigneeId !== snapshot.meMemberId) {
      throw new ToolValidationError(
        'assignee_id',
        `Invalid 'assignee_id' '${assigneeId}': on inbox or personal lists only your own member_id is allowed`,
      );
    }
    return;
  }
  if (!liveMemberIds.has(assigneeId)) {
    throw new ToolValidationError(
      'assignee_id',
      `Invalid 'assignee_id' '${assigneeId}': must be a member of project '${projectId}' (call list_project_members)`,
    );
  }
}

export function scheduleContext(ctx: ToolContext, originalTimeZone: string | null = null): ScheduleContext {
  return { originalTimeZone, defaultTimeZone: defaultTimeZoneOf(ctx) };
}

export const NEEDS_DATE = (field: string) =>
  `\`${field}\` needs a date: set \`start\` or \`due\` in this same call, or omit \`${field}\`.`;

export const TASK_FIELDS = {
  title: { type: 'string', description: 'Task title; surrounding whitespace is trimmed and it must not be empty.' },
  content: {
    type: 'string',
    description:
      'Notes / description. Use real newline characters for line breaks (a literal \\n is converted to one). The app shows inline links written as [label](https://...), bare URLs and phone numbers as tappable links; other Markdown is displayed as plain text.',
  },
  priority: { type: 'string', enum: ['none', 'low', 'medium', 'high'], description: 'Task priority. Defaults to none on create.' },
  start: {
    type: 'string',
    description: 'ISO 8601 start with an offset for timed tasks (for example 2026-04-20T13:00:00+08:00; call get_user_profile for today and the default timezone) or YYYY-MM-DD for all-day tasks. Without an offset or timezone the time floats with the device.',
  },
  due: { type: 'string', description: 'ISO 8601 end. For all-day tasks, the last day (inclusive).' },
  all_day: { type: 'boolean', description: 'Force all-day (dates only). Defaults to all-day when start has no time.' },
  timezone: { type: 'string', description: 'IANA zone (for example Asia/Taipei; call get_user_profile for the default). Inferred from the offset when omitted.' },
  reminder: {
    type: 'string',
    description: 'One or more triggers, comma-separated, e.g. TRIGGER:-P1D,TRIGGER:-PT30M. Relative to the start (00:00 of the start day for all-day tasks). Each at most a year (366 days) from the start. Needs a date.',
  },
  repeat: {
    type: 'string',
    description: 'Calendar recurrence (RRULE), e.g. RRULE:FREQ=DAILY. Supported: FREQ=DAILY|WEEKLY|MONTHLY|YEARLY with INTERVAL (1-999), BYDAY (WEEKLY only; plain weekdays such as MO,WE), BYMONTHDAY (MONTHLY only; one day, 1-31), UNTIL (YYYYMMDD, inclusive). With any other FREQ, BYDAY and BYMONTHDAY are accepted but ignored: for every weekday use FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR. COUNT, BYSETPOS and ordinal weekdays such as 2TU are rejected; "nth weekday of the month" is not supported. Needs a date. For genuinely repeating commitments only: completing one occurrence does NOT cancel the later ones.',
  },
  repeat_from: {
    type: ['string', 'null'],
    enum: ['completion', '', null],
    description:
      "Base date for repeating tasks: 'completion' advances from the completion date; omit or pass null (or \"\" on update) to repeat from the scheduled due date. Cleared automatically when repeat is absent or cleared.",
  },
  assignee_id: {
    type: ['string', 'null'],
    description:
      'Member id to assign the task to (must be a live member of the project from list_project_members; on inbox or personal lists only your own member_id is allowed). Pass "" or null on update_task to clear.',
  },
  countdown: {
    type: 'boolean',
    description: 'Show a day countdown badge on the task row (only shown when the task has a date). Defaults to false on create.',
  },
  subscription: {
    type: ['object', 'null'],
    description:
      'Paid subscription metadata: { amount (non-negative decimal string), currency (3-letter uppercase ISO 4217), icon?: { emoji: string } | { app_store: string } | null }. `app_store` performs a best-effort App Store lookup (default country tw) and saves a 180px JPEG icon; if lookup fails or does not match, the task is still written (preserving any existing icon on update_task) and `icon_note` explains why. Pass null on update_task to clear the subscription; omitting icon on update_task preserves any existing icon (including images), while icon: null clears it. Subscription tasks must be single-day all-day with start (first billing date) and a WEEKLY/MONTHLY/YEARLY repeat (INTERVAL and UNTIL only, no BYDAY/BYMONTHDAY, no repeat_from).',
  },
  subtasks: {
    type: 'array',
    items: { type: 'string' },
    description:
      'Checklist item titles, in order (blank titles are skipped). On update_task, exact-title matches keep their id and checked state (duplicates pair in order); for single-item edits or toggling checked state, use add_checklist_item, update_checklist_item, or delete_checklist_item.',
  },
  tags: { type: 'array', items: { type: 'string' }, description: 'Tag names; new tags are created.' },
} as const;

const CREATE_TASK_KEYS = new Set<string>(['project_id', ...Object.keys(TASK_FIELDS)]);

export interface ParsedCreateTask {
  task: NewTask;
  /** Present when `subscription.icon` requested an App Store lookup (`{ app_store }`). */
  subscriptionSpec?: {
    subscription: Subscription;
    appStoreQuery: string;
  };
}

/** Shared create_task argument parser used by create_task and batch_add_tasks. */
export function parseCreateTaskArgs(args: Record<string, unknown>, ctx: ToolContext): ParsedCreateTask {
  const accepted = [...CREATE_TASK_KEYS];
  for (const key of Object.keys(args)) {
    if (!CREATE_TASK_KEYS.has(key)) {
      throw new ToolValidationError(
        key,
        `Unknown argument '${key}'; it would be dropped silently. Accepted arguments: ${accepted.join(', ')}`,
      );
    }
  }
  if (!isEmpty(args.project_id) && typeof args.project_id !== 'string') {
    throw new ToolValidationError('project_id', "Argument 'project_id' must be a string");
  }
  if (!isEmpty(args.title) && typeof args.title !== 'string') {
    throw new ToolValidationError('title', "Argument 'title' must be a string");
  }
  const projectId = requireStr(args, 'project_id');
  const title = parseTitle(requireStr(args, 'title'));
  const content = parseContent(args) ?? '';
  const priority = parsePriority(args) ?? 0;
  const reminder = nonBlank(optString(args, 'reminder'));
  const repeat = nonBlank(optString(args, 'repeat'));
  const parsedRepeatFrom = parseRepeatFrom(args);
  const assigneeId = optNullableString(args, 'assignee_id') ?? null;
  const countdown = optBoolean(args, 'countdown');
  const parsedSub = parseSubscriptionArg(args);
  const subtasks = optStringList(args, 'subtasks') ?? [];
  const tags = normalizeTagLabels(optStringList(args, 'tags') ?? []);
  let schedule: Schedule | null;
  try {
    schedule = scheduleFromAPI(
      {
        start: nonBlank(optString(args, 'start')) ?? null,
        due: nonBlank(optString(args, 'due')) ?? null,
        allDay: optBoolean(args, 'all_day') ?? null,
        timeZone: nonBlank(optString(args, 'timezone')) ?? null,
      },
      scheduleContext(ctx),
    );
  } catch (e) {
    if (e instanceof ToolValidationError) throw e;
    const msg = e instanceof Error ? e.message : String(e);
    const field = /time zone/i.test(msg) ? 'timezone' : /\bdue\b/i.test(msg) ? 'due' : 'start';
    throw new ToolValidationError(field, msg);
  }
  if (reminder !== undefined && schedule === null) throw new ToolValidationError('reminder', NEEDS_DATE('reminder'));
  if (repeat !== undefined && schedule === null) throw new ToolValidationError('repeat', NEEDS_DATE('repeat'));
  let reminders: string[];
  try {
    reminders = reminder === undefined ? [] : parseReminderCsv(reminder);
  } catch (e) {
    throw new ToolValidationError('reminder', e instanceof Error ? e.message : String(e));
  }
  let repeatRule: string | null;
  try {
    repeatRule = repeat === undefined ? null : validateRepeat(repeat);
  } catch (e) {
    throw new ToolValidationError('repeat', e instanceof Error ? e.message : String(e));
  }
  const repeatFrom = repeatRule !== null && parsedRepeatFrom === 'completion' ? 'completion' : null;
  let subscription: string | undefined;
  let subscriptionSpec: ParsedCreateTask['subscriptionSpec'];
  if (parsedSub !== undefined && parsedSub !== null) {
    try {
      validateSubscriptionTaskState(parsedSub.subscription, {
        schedule,
        repeatRule,
        repeatFrom,
        isCompleted: false,
      });
      subscription = encodeSubscriptionJson(parsedSub.subscription);
      if (parsedSub.appStoreQuery !== undefined) {
        subscriptionSpec = {
          subscription: parsedSub.subscription,
          appStoreQuery: parsedSub.appStoreQuery,
        };
      }
    } catch (e) {
      throw new ToolValidationError('subscription', e instanceof Error ? e.message : String(e));
    }
  }
  const task: NewTask = {
    projectId, title, content, priority, reminders, tags, subtasks, schedule, repeatRule, repeatFrom, assigneeId,
    ...(countdown !== undefined && { countdown }),
    ...(subscription !== undefined && { subscription }),
  };
  return { task, ...(subscriptionSpec !== undefined && { subscriptionSpec }) };
}
