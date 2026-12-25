// Port of DayDoCore Subscription.swift validation, encoding, and MCP projection.
import { parseWritableRecurrence, type Recurrence } from './recurrence';
import type { Schedule } from './schedule';

export const MAX_SUBSCRIPTION_AMOUNT_LEN = 20;
export const MAX_SUBSCRIPTION_IMAGE_BASE64 = 40_000;
export const MAX_SUBSCRIPTION_EMOJI_UTF8 = 64;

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
 * Parses and validates a subscription RRULE: only WEEKLY / MONTHLY / YEARLY with optional
 * INTERVAL and UNTIL; rejects DAILY, BYDAY, BYMONTHDAY, and all unsupported RRULE parts.
 */
export function validateSubscriptionRule(rrule: string): Recurrence {
  const rec = parseWritableRecurrence(rrule);
  if (
    rec === null ||
    rec.frequency === 'DAILY' ||
    rec.byWeekday.length > 0 ||
    rec.byMonthDay !== null
  ) {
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

/**
 * Parses MCP `subscription` input for `create_task` / `update_task` / `batch_add_tasks`:
 * - `undefined` -> untouched (`undefined`)
 * - `null` -> clear (`null`)
 * - object -> only emoji icons are accepted; omitting `icon` preserves any existing icon
 *   (including stored images) when `existingRaw` is supplied; `icon: null` clears the icon.
 */
export function parseMcpSubscriptionInput(
  raw: unknown,
  options?: { existingRaw?: unknown },
): Subscription | null | undefined {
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
  if (!Object.hasOwn(raw, 'icon') || raw.icon === undefined) {
    icon = parseSubscriptionJson(options?.existingRaw)?.icon;
  } else if (raw.icon === null) {
    icon = undefined;
  } else if (isPlainObject(raw.icon)) {
    if (Object.hasOwn(raw.icon, 'image')) {
      throw new Error("MCP subscription.icon only accepts 'emoji', not 'image'");
    }
    const keys = Object.keys(raw.icon);
    if (keys.length !== 1 || keys[0] !== 'emoji') {
      throw new Error("MCP subscription.icon must be { emoji: string } or null");
    }
    if (typeof raw.icon.emoji !== 'string') {
      throw new Error('subscription.icon.emoji must be a string');
    }
    if (!isVisibleSubscriptionEmoji(raw.icon.emoji)) {
      throw new Error('subscription.icon.emoji must contain a visible emoji');
    }
    icon = { emoji: raw.icon.emoji };
  } else {
    throw new Error("subscription.icon must be { emoji: string } or null");
  }

  const sub: Subscription = {
    amount: raw.amount,
    currency: raw.currency,
    ...(icon !== undefined && { icon }),
  };
  validateSubscriptionObject(sub);
  return sub;
}
