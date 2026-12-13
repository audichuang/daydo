// Port of DayDoCore Recurrence.swift (RRULE subset) and LocalDayDoAPI.validateRepeat.
import { addDays, addMonths, daysBetween, daysInMonth, isValidDay, weekday } from './schedule';

export type Frequency = 'DAILY' | 'WEEKLY' | 'MONTHLY' | 'YEARLY';

export interface Recurrence {
  frequency: Frequency;
  interval: number;
  /** 0 = Sunday … 6 = Saturday (BYDAY). */
  byWeekday: number[];
  byMonthDay: number | null;
  /** Inclusive last calendar day (`YYYY-MM-DD`), or null when unbounded. */
  until: string | null;
}

const FREQUENCIES: readonly string[] = ['DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY'];
const DAY_CODES = ['SU', 'MO', 'TU', 'WE', 'TH', 'FR', 'SA'];
const INT_RE = /^[+-]?\d+$/;
const UNSIGNED_INT_RE = /^\d+$/;
const UNTIL_DATE_RE = /^(\d{4})(\d{2})(\d{2})$/;
const UNTIL_UTC_RE = /^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z$/;

function parseUntil(value: string): string | null {
  let y: string;
  let m: string;
  let d: string;
  const dm = UNTIL_DATE_RE.exec(value);
  if (dm) {
    y = dm[1]!;
    m = dm[2]!;
    d = dm[3]!;
  } else {
    const tm = UNTIL_UTC_RE.exec(value);
    if (!tm) return null;
    // shortcut: date-time UNTIL is truncated to its date, upgrade if other clients write timed UNTIL
    const hh = Number(tm[4]);
    const mm = Number(tm[5]);
    const ss = Number(tm[6]);
    if (hh > 23 || mm > 59 || ss > 59) return null;
    y = tm[1]!;
    m = tm[2]!;
    d = tm[3]!;
  }
  if (Number(y) < 1) return null;
  const day = `${y}-${m}-${d}`;
  return isValidDay(day) ? day : null;
}

/**
 * Lenient read parser: ignores unknown parts and ordinal prefixes on BYDAY so legacy
 * rules written elsewhere still repeat, while rejecting BYMONTHDAY values outside 1…31
 * that would expand to an invalid day.
 */
export function parseRecurrence(rrule: string): Recurrence | null {
  let s = rrule;
  if (s.toUpperCase().startsWith('RRULE:')) s = s.slice(6);
  let frequency: Frequency | null = null;
  let interval = 1;
  let byWeekday: number[] = [];
  let byMonthDay: number | null = null;
  let until: string | null = null;
  for (const part of s.split(';')) {
    const eq = part.indexOf('=');
    if (eq <= 0 || eq === part.length - 1) continue;
    const key = part.slice(0, eq).toUpperCase();
    const value = part.slice(eq + 1).toUpperCase();
    switch (key) {
      case 'FREQ':
        frequency = FREQUENCIES.includes(value) ? (value as Frequency) : null;
        break;
      case 'INTERVAL':
        // Swift's Int() returns nil on overflow, falling back to 1.
        interval = Math.max(1, INT_RE.test(value) && Number.isSafeInteger(Number(value)) ? Number(value) : 1);
        break;
      case 'BYDAY': {
        const days = value
          .split(',')
          .filter((c) => c !== '')
          .map((c) => DAY_CODES.indexOf(c.slice(-2)))
          .filter((i) => i >= 0);
        byWeekday = [...new Set(days)].sort((a, b) => a - b);
        break;
      }
      case 'BYMONTHDAY': {
        const n = INT_RE.test(value) ? Number(value) : NaN;
        if (!(n >= 1 && n <= 31)) return null;
        byMonthDay = n;
        break;
      }
      case 'UNTIL':
        until = parseUntil(value);
        break;
      default:
        break;
    }
  }
  if (frequency === null) return null;
  return { frequency, interval, byWeekday, byMonthDay, until };
}

/** Canonical `RRULE:` string (drops parts outside the subset). */
export function formatRecurrence(r: Recurrence): string {
  const parts = [`FREQ=${r.frequency}`];
  if (r.interval > 1) parts.push(`INTERVAL=${r.interval}`);
  if (r.byWeekday.length > 0) parts.push(`BYDAY=${r.byWeekday.map((d) => DAY_CODES[d]).join(',')}`);
  if (r.byMonthDay !== null) parts.push(`BYMONTHDAY=${r.byMonthDay}`);
  if (r.until !== null) parts.push(`UNTIL=${r.until.replace(/-/g, '')}`);
  return `RRULE:${parts.join(';')}`;
}

/**
 * Largest INTERVAL we write: beyond it nextOccurrence can leave the supported year range or spend
 * seconds walking weeks. Reading stays lenient so rules written elsewhere still parse.
 */
export const MAX_INTERVAL = 999;

/** Catch-up bound for a long-overdue repeating task, as in the App. */
export const MAX_CATCH_UP = 1000;

/**
 * Strict write parser: accepts only FREQ, INTERVAL (1…MAX_INTERVAL), non-ordinal BYDAY,
 * single BYMONTHDAY (1…31), and UNTIL. Rejects COUNT, ordinal BYDAY (e.g. 2TU, -1FR),
 * BYSETPOS, BYMONTH, BYYEARDAY, WKST, duplicate keys, and malformed parts.
 */
export function parseWritableRecurrence(rrule: string): Recurrence | null {
  let s = rrule;
  if (s.toUpperCase().startsWith('RRULE:')) s = s.slice(6);
  if (s === '') return null;
  let frequency: Frequency | null = null;
  let interval = 1;
  let byWeekday: number[] = [];
  let byMonthDay: number | null = null;
  let until: string | null = null;
  const seenKeys = new Set<string>();

  for (const part of s.split(';')) {
    const eq = part.indexOf('=');
    if (eq <= 0 || eq === part.length - 1) return null;
    const key = part.slice(0, eq).toUpperCase();
    const value = part.slice(eq + 1).toUpperCase();
    if (seenKeys.has(key)) return null;
    seenKeys.add(key);
    switch (key) {
      case 'FREQ':
        if (!FREQUENCIES.includes(value)) return null;
        frequency = value as Frequency;
        break;
      case 'INTERVAL': {
        if (!UNSIGNED_INT_RE.test(value)) return null;
        const n = Number(value);
        if (!Number.isSafeInteger(n) || n < 1 || n > MAX_INTERVAL) return null;
        interval = n;
        break;
      }
      case 'BYDAY': {
        const tokens = value.split(',');
        const days: number[] = [];
        for (const token of tokens) {
          const idx = DAY_CODES.indexOf(token);
          if (idx < 0) return null;
          days.push(idx);
        }
        byWeekday = [...new Set(days)].sort((a, b) => a - b);
        break;
      }
      case 'BYMONTHDAY': {
        if (!UNSIGNED_INT_RE.test(value)) return null;
        const n = Number(value);
        if (!(n >= 1 && n <= 31)) return null;
        byMonthDay = n;
        break;
      }
      case 'UNTIL': {
        const d = parseUntil(value);
        if (d === null) return null;
        until = d;
        break;
      }
      default:
        return null;
    }
  }
  if (frequency === null) return null;
  return { frequency, interval, byWeekday, byMonthDay, until };
}

/** `RRULE:`-prefixed input is stored verbatim; bare rules are canonicalised. */
export function validateRepeat(s: string): string {
  const r = parseWritableRecurrence(s);
  if (!r) throw new Error(`Unsupported repeat rule: ${s}`);
  return s.toUpperCase().startsWith('RRULE:') ? s : formatRecurrence(r);
}

function withDay(monthDay: string, day: number): string {
  return `${monthDay.slice(0, 8)}${String(day).padStart(2, '0')}`;
}

/** First occurrence strictly after `day`. */
export function nextOccurrence(r: Recurrence, day: string): string {
  switch (r.frequency) {
    case 'DAILY':
      return addDays(day, r.interval);
    case 'WEEKLY': {
      if (r.byWeekday.length === 0) return addDays(day, 7 * r.interval);
      // Weeks are anchored on the Sunday of `day`'s week.
      const anchor = addDays(day, -weekday(day));
      let d = addDays(day, 1);
      for (let i = 0; i < 7 * r.interval + 7; i++) {
        const wd = weekday(d);
        const weeksApart = daysBetween(anchor, addDays(d, -wd)) / 7;
        if (r.byWeekday.includes(wd) && weeksApart % r.interval === 0) return d;
        d = addDays(d, 1);
      }
      return addDays(day, 7 * r.interval);
    }
    case 'MONTHLY': {
      const target = r.byMonthDay ?? Number(day.slice(8, 10));
      let m = withDay(day, 1);
      for (let i = 0; i < 48; i++) {
        m = addMonths(m, r.interval);
        if (target <= daysInMonth(m)) return withDay(m, target);
      }
      return addMonths(day, r.interval);
    }
    case 'YEARLY': {
      const [y, month, d] = [Number(day.slice(0, 4)), day.slice(5, 7), Number(day.slice(8, 10))];
      for (let i = 1; i <= 8; i++) {
        const first = `${String(y + i * r.interval).padStart(4, '0')}-${month}-01`;
        if (d <= daysInMonth(first)) return withDay(first, d);
      }
      return addMonths(day, 12 * r.interval);
    }
  }
}

/**
 * First occurrence strictly after `base` that is on or after `today`, catching up at most
 * `MAX_CATCH_UP` steps; null when the next date falls past `rule.until`.
 */
export function nextOccurrenceOnOrAfter(rule: Recurrence, base: string, today: string): string | null {
  if (rule.until !== null && today > rule.until) return null;
  let next = nextOccurrence(rule, base);
  for (let n = 0; next < today && n < MAX_CATCH_UP; n++) {
    if (rule.until !== null && next > rule.until) return null;
    next = nextOccurrence(rule, next);
  }
  if (rule.until !== null && next > rule.until) return null;
  return next;
}
