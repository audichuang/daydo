// Port of DayDoCore Subscription.swift validation, encoding, billing-date calculation, and MCP projection.
import { parseWritableRecurrence, type Recurrence } from './recurrence';
import { addDays, addMonths, daysBetween, daysInMonth, isValidDay, type Schedule } from './schedule';

export const MAX_SUBSCRIPTION_AMOUNT_LEN = 20;
export const MAX_SUBSCRIPTION_IMAGE_BASE64 = 40_000;
export const MAX_SUBSCRIPTION_IMAGE_BYTES = Math.floor(MAX_SUBSCRIPTION_IMAGE_BASE64 / 4) * 3;
export const MAX_SUBSCRIPTION_EMOJI_UTF8 = 64;
export const MAX_APP_STORE_QUERY_LEN = 100;
export const DEFAULT_SUBSCRIPTION_PROJECTION_CAP = 500;

export type SubscriptionIcon = { emoji: string } | { image: string };

export interface Subscription {
  amount: string;
  currency: string;
  icon?: SubscriptionIcon;
}

export interface McpSubscriptionOutput {
  amount: string;
  currency: string;
  icon?: { emoji: string } | { image: true };
}

const AMOUNT_RE = /^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$/;
const CURRENCY_RE = /^[A-Z]{3}$/;
const BASE64_RE = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=|[A-Za-z0-9+/]{4})$/;
const BLANK_EMOJI_RE = /^[\s\u0085\u200B\uFEFF]*$/;
const VISIBLE_EMOJI_RE = /\p{Extended_Pictographic}|[0-9#*]\uFE0F?\u20E3|\p{Regional_Indicator}{2}/u;
const SUBSCRIPTION_KEYS = new Set(['amount', 'currency', 'icon']);
const TEXT_ENCODER = new TextEncoder();

/** Pinned active ISO 4217 currency codes enforced on MCP input only (stored values accept any [A-Z]{3}). */
const ISO_4217_CURRENCIES = new Set([
  'AED', 'AFN', 'ALL', 'AMD', 'ANG', 'AOA', 'ARS', 'AUD', 'AWG', 'AZN',
  'BAM', 'BBD', 'BDT', 'BGN', 'BHD', 'BIF', 'BMD', 'BND', 'BOB', 'BRL',
  'BSD', 'BTN', 'BWP', 'BYN', 'BZD', 'CAD', 'CDF', 'CHF', 'CLP', 'CNY',
  'COP', 'CRC', 'CUC', 'CUP', 'CVE', 'CZK', 'DJF', 'DKK', 'DOP', 'DZD',
  'EGP', 'ERN', 'ETB', 'EUR', 'FJD', 'FKP', 'GBP', 'GEL', 'GHS', 'GIP',
  'GMD', 'GNF', 'GTQ', 'GYD', 'HKD', 'HNL', 'HRK', 'HTG', 'HUF', 'IDR',
  'ILS', 'INR', 'IQD', 'IRR', 'ISK', 'JMD', 'JOD', 'JPY', 'KES', 'KGS',
  'KHR', 'KMF', 'KPW', 'KRW', 'KWD', 'KYD', 'KZT', 'LAK', 'LBP', 'LKR',
  'LRD', 'LSL', 'LYD', 'MAD', 'MDL', 'MGA', 'MKD', 'MMK', 'MNT', 'MOP',
  'MRU', 'MUR', 'MVR', 'MWK', 'MXN', 'MYR', 'MZN', 'NAD', 'NGN', 'NIO',
  'NOK', 'NPR', 'NZD', 'OMR', 'PAB', 'PEN', 'PGK', 'PHP', 'PKR', 'PLN',
  'PYG', 'QAR', 'RON', 'RSD', 'RUB', 'RWF', 'SAR', 'SBD', 'SCR', 'SDG',
  'SEK', 'SGD', 'SHP', 'SLE', 'SLL', 'SOS', 'SRD', 'SSP', 'STN', 'SVC',
  'SYP', 'SZL', 'THB', 'TJS', 'TMT', 'TND', 'TOP', 'TRY', 'TTD', 'TWD',
  'TZS', 'UAH', 'UGX', 'USD', 'UYU', 'UZS', 'VES', 'VND', 'VUV', 'WST',
  'XAF', 'XCD', 'XCG', 'XDR', 'XOF', 'XPF', 'XSU', 'YER', 'ZAR', 'ZMW',
  'ZWG', 'ZWL',
]);

const CURRENCY_ALIAS_HINTS: Readonly<Record<string, string>> = {
  NTD: 'TWD',
  RMB: 'CNY',
};

function isPlainObject(v: unknown): v is Record<string, unknown> {
  return typeof v === 'object' && v !== null && !Array.isArray(v);
}

export function isValidSubscriptionAmount(value: string): boolean {
  return value.length > 0 && value.length <= MAX_SUBSCRIPTION_AMOUNT_LEN && AMOUNT_RE.test(value);
}

export function isValidSubscriptionCurrency(value: string): boolean {
  return CURRENCY_RE.test(value);
}

export function isValidSubscriptionEmoji(value: string): boolean {
  return !BLANK_EMOJI_RE.test(value) && TEXT_ENCODER.encode(value).length <= MAX_SUBSCRIPTION_EMOJI_UTF8;
}

export function isVisibleSubscriptionEmoji(value: string): boolean {
  return isValidSubscriptionEmoji(value) && VISIBLE_EMOJI_RE.test(value);
}

export function isValidSubscriptionImageBase64(value: string): boolean {
  return (
    value.length > 0 &&
    value.length <= MAX_SUBSCRIPTION_IMAGE_BASE64 &&
    value.length % 4 === 0 &&
    BASE64_RE.test(value)
  );
}

export function validateSubscriptionObject(sub: Subscription): void {
  if (!isValidSubscriptionAmount(sub.amount)) {
    throw new Error('subscription.amount must be a non-negative decimal string');
  }
  if (!isValidSubscriptionCurrency(sub.currency)) {
    throw new Error('subscription.currency must be a 3-letter uppercase ISO 4217 code');
  }
  if (sub.icon !== undefined) {
    if ('emoji' in sub.icon) {
      if (!isValidSubscriptionEmoji(sub.icon.emoji)) {
        throw new Error(
          `subscription.icon.emoji must be a non-empty string up to ${MAX_SUBSCRIPTION_EMOJI_UTF8} UTF-8 bytes`,
        );
      }
    } else if (!isValidSubscriptionImageBase64(sub.icon.image)) {
      throw new Error(
        `subscription.icon.image must be valid base64 up to ${MAX_SUBSCRIPTION_IMAGE_BASE64} characters`,
      );
    }
  }
}

/** Encodes a validated subscription to compact sorted-key JSON matching Swift's Subscription.encodedJSON(). */
export function encodeSubscriptionJson(sub: Subscription): string {
  validateSubscriptionObject(sub);
  const out: Record<string, unknown> = {
    amount: sub.amount,
    currency: sub.currency,
  };
  if (sub.icon !== undefined) {
    out.icon = 'emoji' in sub.icon ? { emoji: sub.icon.emoji } : { image: sub.icon.image };
  }
  return JSON.stringify(out);
}

function parseStoredObject(raw: unknown): Subscription {
  if (!isPlainObject(raw)) {
    throw new Error('subscription must be a JSON object');
  }
  for (const key of Object.keys(raw)) {
    if (!SUBSCRIPTION_KEYS.has(key)) {
      throw new Error(`Unknown subscription key '${key}'`);
    }
  }
  if (typeof raw.amount !== 'string') {
    throw new Error('subscription.amount must be a string');
  }
  if (typeof raw.currency !== 'string') {
    throw new Error('subscription.currency must be a string');
  }
  let icon: SubscriptionIcon | undefined;
  if (Object.hasOwn(raw, 'icon') && raw.icon !== undefined) {
    if (!isPlainObject(raw.icon)) {
      throw new Error('subscription.icon must be an object');
    }
    const iconKeys = Object.keys(raw.icon);
    if (iconKeys.length !== 1) {
      throw new Error("subscription.icon must contain exactly one of 'emoji' or 'image'");
    }
    const key = iconKeys[0];
    if (key === 'emoji') {
      if (typeof raw.icon.emoji !== 'string') {
        throw new Error('subscription.icon.emoji must be a string');
      }
      icon = { emoji: raw.icon.emoji };
    } else if (key === 'image') {
      if (typeof raw.icon.image !== 'string') {
        throw new Error('subscription.icon.image must be a string');
      }
      icon = { image: raw.icon.image };
    } else {
      throw new Error(`Unknown subscription.icon key '${key}'`);
    }
  }
  const sub: Subscription = {
    amount: raw.amount,
    currency: raw.currency,
    ...(icon !== undefined && { icon }),
  };
  validateSubscriptionObject(sub);
  return sub;
}

/** Validates a stored JSON string from `task.subscription`. */
export function validateSubscriptionJson(raw: unknown): Subscription {
  if (typeof raw !== 'string') {
    throw new Error('subscription must be a JSON string');
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    throw new Error('subscription must be valid JSON');
  }
  return parseStoredObject(parsed);
}

/** Safely parses a stored `task.subscription` JSON string, returning null when absent or invalid. */
export function parseSubscriptionJson(raw: unknown): Subscription | null {
  if (typeof raw !== 'string') return null;
  try {
    return validateSubscriptionJson(raw);
  } catch {
    return null;
  }
}

/**
 * Parses a subscription RRULE, returning null when invalid or unsupported for subscriptions.
 * Mirrors Swift's `Subscription.validateRule(_:)`.
 */
export function parseSubscriptionRule(rrule: string): Recurrence | null {
  const rec = parseWritableRecurrence(rrule);
  if (
    rec === null ||
    rec.frequency === 'DAILY' ||
    rec.byWeekday.length > 0 ||
    rec.byMonthDay !== null
  ) {
    return null;
  }
  return rec;
}

/**
 * Parses and validates a subscription RRULE: only WEEKLY / MONTHLY / YEARLY with optional
 * INTERVAL and UNTIL; rejects DAILY, BYDAY, BYMONTHDAY, and all unsupported RRULE parts.
 */
export function validateSubscriptionRule(rrule: string): Recurrence {
  const rec = parseSubscriptionRule(rrule);
  if (rec === null) {
    throw new Error(
      'Subscription task requires a WEEKLY, MONTHLY, or YEARLY repeat rule without BYDAY or BYMONTHDAY',
    );
  }
  return rec;
}

export interface SubscriptionTaskState {
  schedule: Schedule | null;
  repeatRule: string | null;
  repeatFrom: string | null;
  isCompleted: boolean;
}

/** Enforces all cross-field invariants required for a task that carries `subscription`. */
export function validateSubscriptionTaskState(sub: Subscription, state: SubscriptionTaskState): void {
  validateSubscriptionObject(sub);
  if (state.isCompleted) {
    throw new Error('Completed task cannot be a subscription');
  }
  if (state.schedule === null) {
    throw new Error('Subscription task requires a start date');
  }
  if (state.schedule.startMinute !== null || state.schedule.endMinute !== null) {
    throw new Error('Subscription task must be all-day');
  }
  if (state.schedule.endDay !== null && state.schedule.endDay !== state.schedule.startDay) {
    throw new Error('Subscription task must be a single all-day date');
  }
  if (state.repeatRule === null) {
    throw new Error(
      'Subscription task requires a WEEKLY, MONTHLY, or YEARLY repeat rule without BYDAY or BYMONTHDAY',
    );
  }
  validateSubscriptionRule(state.repeatRule);
  if (state.repeatFrom !== null) {
    throw new Error('Subscription task cannot use repeat_from');
  }
}

/**
 * Formats a stored `task.subscription` column for MCP output: image icons become `{ image: true }`
 * so base64 payloads never enter AI context.
 */
export function formatSubscriptionForMcp(raw: unknown): McpSubscriptionOutput | null {
  const sub = parseSubscriptionJson(raw);
  if (sub === null) return null;
  if (sub.icon === undefined) {
    return { amount: sub.amount, currency: sub.currency };
  }
  return {
    amount: sub.amount,
    currency: sub.currency,
    icon: 'emoji' in sub.icon ? { emoji: sub.icon.emoji } : { image: true },
  };
}

export interface ParsedMcpSubscriptionInput {
  subscription: Subscription;
  /** Non-empty trimmed App Store search query when caller passed `icon: { app_store }`. */
  appStoreQuery?: string;
}

/**
 * Parses MCP `subscription` input for `create_task` / `update_task` / `batch_add_tasks`:
 * - `undefined` -> untouched (`undefined`)
 * - `null` -> clear (`null`)
 * - object -> accepts `{ emoji }` or `{ app_store }` (not `{ image }`); omitting `icon` preserves
 *   any existing icon (including stored images) when `existingRaw` is supplied; `icon: null` clears
 *   the icon; `{ app_store }` preserves any existing icon as fallback until lookup succeeds.
 */
export function parseMcpSubscriptionInput(
  raw: unknown,
  options?: { existingRaw?: unknown },
): ParsedMcpSubscriptionInput | null | undefined {
  if (raw === undefined) return undefined;
  if (raw === null) return null;
  if (!isPlainObject(raw)) {
    throw new Error("Argument 'subscription' must be an object or null");
  }
  for (const key of Object.keys(raw)) {
    if (!SUBSCRIPTION_KEYS.has(key)) {
      throw new Error(`Unknown subscription key '${key}'; accepted: amount, currency, icon`);
    }
  }
  if (typeof raw.amount !== 'string') {
    throw new Error('subscription.amount must be a non-negative decimal string');
  }
  if (typeof raw.currency !== 'string') {
    throw new Error('subscription.currency must be a 3-letter uppercase ISO 4217 code');
  }
  if (!isValidSubscriptionCurrency(raw.currency)) {
    throw new Error('subscription.currency must be a 3-letter uppercase ISO 4217 code');
  }
  if (!ISO_4217_CURRENCIES.has(raw.currency)) {
    const hint = CURRENCY_ALIAS_HINTS[raw.currency];
    if (hint) {
      throw new Error(`Invalid ISO 4217 currency '${raw.currency}'; use '${hint}' instead`);
    }
    throw new Error(
      `Invalid ISO 4217 currency '${raw.currency}'; use a standard 3-letter ISO 4217 code (e.g. TWD, USD, JPY, EUR, CNY)`,
    );
  }

  let icon: SubscriptionIcon | undefined;
  let appStoreQuery: string | undefined;
  if (!Object.hasOwn(raw, 'icon') || raw.icon === undefined) {
    icon = parseSubscriptionJson(options?.existingRaw)?.icon;
  } else if (raw.icon === null) {
    icon = undefined;
  } else if (isPlainObject(raw.icon)) {
    if (Object.hasOwn(raw.icon, 'image')) {
      throw new Error("MCP subscription.icon accepts 'emoji' or 'app_store', not 'image'");
    }
    const keys = Object.keys(raw.icon);
    if (keys.length !== 1 || (keys[0] !== 'emoji' && keys[0] !== 'app_store')) {
      throw new Error('MCP subscription.icon must be { emoji: string }, { app_store: string }, or null');
    }
    if (keys[0] === 'emoji') {
      if (typeof raw.icon.emoji !== 'string') {
        throw new Error('subscription.icon.emoji must be a string');
      }
      if (!isVisibleSubscriptionEmoji(raw.icon.emoji)) {
        throw new Error('subscription.icon.emoji must contain a visible emoji');
      }
      icon = { emoji: raw.icon.emoji };
    } else {
      if (typeof raw.icon.app_store !== 'string') {
        throw new Error('subscription.icon.app_store must be a string');
      }
      const trimmed = raw.icon.app_store.trim();
      if (trimmed === '' || trimmed.length > MAX_APP_STORE_QUERY_LEN) {
        throw new Error(
          `subscription.icon.app_store must be a non-empty string up to ${MAX_APP_STORE_QUERY_LEN} characters`,
        );
      }
      appStoreQuery = trimmed;
      icon = parseSubscriptionJson(options?.existingRaw)?.icon;
    }
  } else {
    throw new Error('subscription.icon must be { emoji: string }, { app_store: string }, or null');
  }

  const sub: Subscription = {
    amount: raw.amount,
    currency: raw.currency,
    ...(icon !== undefined && { icon }),
  };
  validateSubscriptionObject(sub);
  return {
    subscription: sub,
    ...(appStoreQuery !== undefined && { appStoreQuery }),
  };
}

// MARK: - Billing-date schedule & monthly totals (mirrors DayDoCore SubscriptionSchedule)

function rawBillingDay(start: string, rec: Recurrence, n: number): string | null {
  if (n < 0 || rec.interval < 1) return null;
  const day = unboundedBillingDay(start, rec, n);
  // Days compare as strings, so a 5-digit year would sort before every real day and never end the loop.
  return day !== null && day.length > 10 ? null : day;
}

function unboundedBillingDay(start: string, rec: Recurrence, n: number): string | null {
  switch (rec.frequency) {
    case 'WEEKLY':
      return addDays(start, n * 7 * rec.interval);
    case 'MONTHLY':
      return addMonths(start, n * rec.interval);
    case 'YEARLY':
      return addMonths(start, n * 12 * rec.interval);
    case 'DAILY':
      return null;
  }
}

function splitYearMonth(day: string): [number, number] {
  return [Number(day.slice(0, 4)), Number(day.slice(5, 7))];
}

function initialPeriodIndex(start: string, rec: Recurrence, target: string): number {
  if (target <= start) return 0;
  switch (rec.frequency) {
    case 'WEEKLY': {
      const step = 7 * rec.interval;
      return Math.max(0, Math.floor(daysBetween(start, target) / step) - 1);
    }
    case 'MONTHLY': {
      const [sy, sm] = splitYearMonth(start);
      const [ty, tm] = splitYearMonth(target);
      const monthsDiff = (ty - sy) * 12 + (tm - sm);
      return Math.max(0, Math.floor(monthsDiff / rec.interval) - 1);
    }
    case 'YEARLY': {
      const [sy] = splitYearMonth(start);
      const [ty] = splitYearMonth(target);
      return Math.max(0, Math.floor((ty - sy) / rec.interval) - 1);
    }
    case 'DAILY':
      return 0;
  }
}

/**
 * All billing dates falling inside `[from, to]` (inclusive), always computed from `start`
 * (`n = 0, 1, 2, ...`) with month-end clamping (Jan 31 -> Feb 28/29 -> Mar 31).
 */
export function subscriptionBillingDays(
  start: string,
  rrule: string,
  from: string,
  to: string,
  cap = DEFAULT_SUBSCRIPTION_PROJECTION_CAP,
): string[] {
  if (cap <= 0 || !isValidDay(start) || !isValidDay(from) || !isValidDay(to)) return [];
  const rec = parseSubscriptionRule(rrule);
  if (rec === null || start > to) return [];
  const upper = rec.until !== null && rec.until < to ? rec.until : to;
  if (start > upper || from > upper) return [];

  let n = initialPeriodIndex(start, rec, from);
  const out: string[] = [];
  while (out.length < cap) {
    const day = rawBillingDay(start, rec, n);
    if (day === null || day > upper) break;
    if (day >= from) out.push(day);
    n += 1;
  }
  return out;
}

/** Earliest billing date on or after `onOrAfter`, or null when stopped before any such date. */
export function nextSubscriptionBillingDay(
  start: string,
  rrule: string,
  onOrAfter: string,
): string | null {
  if (!isValidDay(start) || !isValidDay(onOrAfter)) return null;
  const rec = parseSubscriptionRule(rrule);
  if (rec === null) return null;
  if (rec.until !== null && onOrAfter > rec.until) return null;

  let n = initialPeriodIndex(start, rec, onOrAfter);
  for (;;) {
    const candidate = rawBillingDay(start, rec, n);
    if (candidate === null) return null;
    if (rec.until !== null && candidate > rec.until) return null;
    if (candidate >= onOrAfter) return candidate;
    n += 1;
  }
}

/** Inclusive `UNTIL` day of a subscription RRULE, or null when active/unbounded. */
export function subscriptionUntilDay(rrule: string): string | null {
  return parseSubscriptionRule(rrule)?.until ?? null;
}

/** True when the subscription has an `UNTIL` on or before `today`. */
export function isSubscriptionStopped(rrule: string, today: string): boolean {
  const until = subscriptionUntilDay(rrule);
  return until !== null && until <= today;
}

/**
 * Exact non-negative decimal sum using BigInt (never floating-point), returning a canonical
 * decimal string matching Swift's `Decimal.description` (trailing fractional zeros stripped).
 */
export function sumDecimalAmounts(amounts: readonly string[]): string {
  if (amounts.length === 0) return '0';
  let scale = 0;
  for (const raw of amounts) {
    if (!isValidSubscriptionAmount(raw)) {
      throw new Error(`Invalid decimal amount: ${raw}`);
    }
    const dot = raw.indexOf('.');
    if (dot >= 0) {
      const fracLen = raw.length - dot - 1;
      if (fracLen > scale) scale = fracLen;
    }
  }
  let total = 0n;
  for (const raw of amounts) {
    const dot = raw.indexOf('.');
    const intPart = dot >= 0 ? raw.slice(0, dot) : raw;
    const fracPart = dot >= 0 ? raw.slice(dot + 1) : '';
    total += BigInt(intPart + fracPart.padEnd(scale, '0'));
  }
  if (scale === 0) return total.toString();
  const digits = total.toString().padStart(scale + 1, '0');
  const intPart = digits.slice(0, digits.length - scale);
  const fracPart = digits.slice(digits.length - scale).replace(/0+$/, '');
  return fracPart === '' ? intPart : `${intPart}.${fracPart}`;
}

export interface SubscriptionSummaryTask {
  taskId: string;
  projectId: string;
  title: string;
  sortKey: string;
  startDay: string;
  repeatRule: string;
  subscription: Subscription;
}

export interface SubscriptionMonthCharge {
  taskId: string;
  projectId: string;
  title: string;
  sortKey: string;
  date: string;
  amount: string;
  currency: string;
  billed: boolean;
  isToday: boolean;
}

export interface SubscriptionCurrencyTotal {
  currency: string;
  total: string;
  remaining: string;
  billed: string;
}

export interface SubscriptionMonthSummary {
  month: string;
  charges: SubscriptionMonthCharge[];
  totals: SubscriptionCurrencyTotal[];
}

function compareLex(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0;
}

/**
 * Aggregates all subscription billing occurrences in `month` (`YYYY-MM`) and computes exact
 * per-currency totals (`remaining` counts `date >= today`, `billed` counts `date < today`).
 * Matches `SubscriptionSchedule.monthSummary(tasks:month:today:)` in DayDoCore.
 */
export function subscriptionMonthSummary(
  tasks: readonly SubscriptionSummaryTask[],
  month: string,
  today: string,
): SubscriptionMonthSummary {
  const firstDay = `${month}-01`;
  const lastDay = `${month}-${String(daysInMonth(firstDay)).padStart(2, '0')}`;

  const byCurrency = new Map<string, { all: string[]; remaining: string[]; billed: string[] }>();
  const charges: SubscriptionMonthCharge[] = [];

  for (const item of tasks) {
    if (!isValidSubscriptionAmount(item.subscription.amount)) continue;
    const days = subscriptionBillingDays(item.startDay, item.repeatRule, firstDay, lastDay);
    for (const date of days) {
      const billed = date < today;
      const isToday = date === today;
      let bucket = byCurrency.get(item.subscription.currency);
      if (!bucket) {
        bucket = { all: [], remaining: [], billed: [] };
        byCurrency.set(item.subscription.currency, bucket);
      }
      bucket.all.push(item.subscription.amount);
      if (billed) bucket.billed.push(item.subscription.amount);
      else bucket.remaining.push(item.subscription.amount);

      charges.push({
        taskId: item.taskId,
        projectId: item.projectId,
        title: item.title,
        sortKey: item.sortKey,
        date,
        amount: item.subscription.amount,
        currency: item.subscription.currency,
        billed,
        isToday,
      });
    }
  }

  charges.sort(
    (a, b) =>
      compareLex(a.date, b.date) ||
      compareLex(a.sortKey, b.sortKey) ||
      compareLex(a.taskId, b.taskId),
  );

  const totals: SubscriptionCurrencyTotal[] = [...byCurrency.keys()]
    .sort(compareLex)
    .map((currency) => {
      const bucket = byCurrency.get(currency)!;
      return {
        currency,
        total: sumDecimalAmounts(bucket.all),
        remaining: sumDecimalAmounts(bucket.remaining),
        billed: sumDecimalAmounts(bucket.billed),
      };
    });

  return { month, charges, totals };
}
