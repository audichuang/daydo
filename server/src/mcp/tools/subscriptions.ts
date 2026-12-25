// Paid-subscription read tool (spec/mcp.md 8): list_subscriptions.
import { daysInMonth, wallClockAt } from '../../domain/schedule';
import {
  formatSubscriptionForMcp,
  isSubscriptionStopped,
  nextSubscriptionBillingDay,
  parseSubscriptionJson,
  parseSubscriptionRule,
  subscriptionMonthSummary,
  type SubscriptionSummaryTask,
} from '../../domain/subscription';
import { bySortKey } from '../../serverops/values';
import { openSession, resolveTimeZone, ToolValidationError, type ToolDef } from '../toolkit';
import { idOf, num } from './tasksRead';

const MONTH_RE = /^(\d{4})-(0[1-9]|1[0-2])$/;

function parseOptionalMonth(raw: unknown, fallbackMonth: string): string {
  if (raw === undefined || raw === null) return fallbackMonth;
  if (typeof raw !== 'string') {
    throw new ToolValidationError('month', "Argument 'month' must be a YYYY-MM string");
  }
  const s = raw.trim();
  if (s === '') return fallbackMonth;
  const m = MONTH_RE.exec(s);
  if (!m || Number(m[1]) < 1) {
    throw new ToolValidationError('month', "Argument 'month' must be in YYYY-MM format");
  }
  // Confirm the month yields a valid calendar month length.
  daysInMonth(`${s}-01`);
  return s;
}

function parseOptionalBool(raw: unknown, field: string): boolean {
  if (raw === undefined || raw === null) return false;
  if (typeof raw !== 'boolean') {
    throw new ToolValidationError(field, `Argument '${field}' must be a boolean`);
  }
  return raw;
}

export function subscriptionTools(): ToolDef[] {
  return [
    {
      name: 'list_subscriptions',
      description:
        'List paid subscriptions (recurring paid services, not ICS calendar feeds) together with every billing occurrence in `month` and per-currency totals (`total`, `remaining` for dates >= today including today, and `billed` for dates < today; amounts are summed exactly per currency without conversion). ' +
        'By default, `subscriptions` hides stopped subscriptions (whose repeat UNTIL is on or before today); set `include_stopped: true` to include them. Past billing occurrences inside `month` always appear in `charges` and `totals`. ' +
        'To add a subscription use `create_task` or `batch_add_tasks` with `subscription`, single-day all-day `start` (first billing date), and WEEKLY/MONTHLY/YEARLY `repeat`. ' +
        'To stop a subscription, call `update_task` with `repeat` adding `UNTIL=YYYYMMDD` set to today; to resume, call `update_task` removing `UNTIL` if no billing date fell between `UNTIL` and today, otherwise create a new subscription starting today and keep the stopped one as history; to change price or icon, call `update_task` with `subscription`.',
      inputSchema: {
        type: 'object',
        properties: {
          month: {
            type: 'string',
            description: 'Optional calendar month in YYYY-MM format. Defaults to the current month in `timezone`.',
          },
          timezone: {
            type: 'string',
            description:
              'Optional IANA time zone (for example Asia/Taipei) used to determine "today" and the default `month`. Defaults to the server default timezone (see get_user_profile).',
          },
          include_stopped: {
            type: 'boolean',
            description:
              'Include stopped subscriptions (repeat UNTIL <= today) in the `subscriptions` list. Default false. Billing occurrences already inside `month` are always included in `charges` and `totals`.',
          },
        },
      },
      run: async (args, ctx) => {
        const timezone = resolveTimeZone(args, ctx);
        const includeStopped = parseOptionalBool(args.include_stopped, 'include_stopped');
        // Validate month syntax up front when provided so bad arguments never open a session.
        if (args.month !== undefined && args.month !== null) {
          parseOptionalMonth(args.month, '2000-01');
        }

        const { snapshot, now } = await openSession(ctx);
        const today = wallClockAt(now, timezone).day;
        const month = parseOptionalMonth(args.month, today.slice(0, 7));

        const summaryTasks: SubscriptionSummaryTask[] = [];
        const subscriptions: Array<{
          task_id: string;
          project_id: string;
          title: string;
          amount: string;
          currency: string;
          icon?: { emoji: string } | { image: true };
          repeat: string;
          first_billing_date: string;
          next_billing_date: string | null;
          stopped: boolean;
        }> = [];

        const live = snapshot.liveTasks().sort(bySortKey);
        for (const t of live) {
          if (num(t, 'status') === 2) continue;
          const sub = parseSubscriptionJson(t.row.subscription);
          if (sub === null) continue;
          const startDay = typeof t.row.startDay === 'string' ? t.row.startDay : null;
          const rrule = typeof t.row.repeatRule === 'string' ? t.row.repeatRule : null;
          if (startDay === null || rrule === null || parseSubscriptionRule(rrule) === null) continue;

          const taskId = idOf(t);
          const projectId = String(t.row.projectId ?? '');
          const title = String(t.row.title ?? '');
          const sortKey = String(t.row.sortKey ?? '');

          summaryTasks.push({
            taskId,
            projectId,
            title,
            sortKey,
            startDay,
            repeatRule: rrule,
            subscription: sub,
          });

          const stopped = isSubscriptionStopped(rrule, today);
          if (!includeStopped && stopped) continue;
          const formatted = formatSubscriptionForMcp(t.row.subscription)!;
          subscriptions.push({
            task_id: taskId,
            project_id: projectId,
            title,
            amount: formatted.amount,
            currency: formatted.currency,
            ...(formatted.icon !== undefined && { icon: formatted.icon }),
            repeat: rrule,
            first_billing_date: startDay,
            next_billing_date: nextSubscriptionBillingDay(startDay, rrule, today),
            stopped,
          });
        }

        const summary = subscriptionMonthSummary(summaryTasks, month, today);
        return {
          month: summary.month,
          today,
          timezone,
          subscriptions,
          charges: summary.charges.map((c) => ({
            task_id: c.taskId,
            project_id: c.projectId,
            title: c.title,
            date: c.date,
            amount: c.amount,
            currency: c.currency,
            billed: c.billed,
            is_today: c.isToday,
          })),
          totals: summary.totals,
        };
      },
    },
  ];
}
