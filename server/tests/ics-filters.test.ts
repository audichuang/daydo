import { describe, it, expect } from 'vitest';
import { applyFilter } from '../src/ics/filters';
import type { ParsedEvent } from '../src/ics/types';

// Deterministic clock: 2026-06-11T00:00:00Z
const NOW_MS = Date.parse('2026-06-11T00:00:00Z');
const DAY = 24 * 60 * 60 * 1000;

function ev(partial: Partial<ParsedEvent> & { uid: string; start: string }): ParsedEvent {
  return {
    summary: partial.summary ?? 'Event',
    allDay: partial.allDay ?? false,
    ...partial,
  };
}

function isoFromNow(deltaDays: number): string {
  return new Date(NOW_MS + deltaDays * DAY).toISOString();
}

describe('applyFilter', () => {
  it('returns all events unchanged when filter is null', () => {
    const events = [ev({ uid: 'a', start: isoFromNow(1) }), ev({ uid: 'b', start: isoFromNow(-1) })];
    expect(applyFilter(events, null)).toEqual(events);
  });

  it('returns all events unchanged when filter is undefined', () => {
    const events = [ev({ uid: 'a', start: isoFromNow(1) })];
    expect(applyFilter(events, undefined)).toEqual(events);
  });

  it('returns all events unchanged for an empty filter object', () => {
    const events = [ev({ uid: 'a', start: isoFromNow(100) }), ev({ uid: 'b', start: isoFromNow(-100) })];
    expect(applyFilter(events, {})).toEqual(events);
  });

  it('treats an empty excludeKeywords array as no rule', () => {
    const events = [ev({ uid: 'a', start: isoFromNow(100) })];
    expect(applyFilter(events, { excludeKeywords: [] })).toEqual(events);
  });

  it('leaves the day window to parseIcs', () => {
    const events = [ev({ uid: 'a', start: isoFromNow(100) }), ev({ uid: 'b', start: isoFromNow(-100) })];
    expect(applyFilter(events, { futureDays: 7, pastDays: 7 })).toEqual(events);
  });

  describe('excludeKeywords', () => {
    it('drops events whose summary contains a keyword (case-insensitive)', () => {
      const events = [
        ev({ uid: 'keep', summary: 'Team standup', start: isoFromNow(1) }),
        ev({ uid: 'drop', summary: 'LUNCH with Bob', start: isoFromNow(1) }),
      ];
      const out = applyFilter(events, { excludeKeywords: ['lunch'] });
      expect(out.map((e) => e.uid)).toEqual(['keep']);
    });

    it('matches against description and location too', () => {
      const events = [
        ev({ uid: 'desc', summary: 'Mtg', description: 'Optional sync', start: isoFromNow(1) }),
        ev({ uid: 'loc', summary: 'Mtg', location: 'Optional room', start: isoFromNow(1) }),
        ev({ uid: 'keep', summary: 'Mtg', description: 'Required', start: isoFromNow(1) }),
      ];
      const out = applyFilter(events, { excludeKeywords: ['optional'] });
      expect(out.map((e) => e.uid)).toEqual(['keep']);
    });

    it('drops if any of several keywords matches', () => {
      const events = [
        ev({ uid: 'a', summary: 'Holiday party', start: isoFromNow(1) }),
        ev({ uid: 'b', summary: 'Sprint review', start: isoFromNow(1) }),
        ev({ uid: 'c', summary: 'Birthday lunch', start: isoFromNow(1) }),
      ];
      const out = applyFilter(events, { excludeKeywords: ['holiday', 'lunch'] });
      expect(out.map((e) => e.uid)).toEqual(['b']);
    });
  });

  it('does not mutate the input array', () => {
    const events = [ev({ uid: 'drop', summary: 'drop', start: isoFromNow(100) }), ev({ uid: 'keep', start: isoFromNow(1) })];
    const copy = [...events];
    applyFilter(events, { excludeKeywords: ['drop'] });
    expect(events).toEqual(copy);
  });
});
