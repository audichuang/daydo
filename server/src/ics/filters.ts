/** Keyword filtering for ICS sync. The day window is applied by parseIcs. */
import type { IcsFilter, ParsedEvent } from './types';

/**
 * Drops events whose summary/description/location contains any of the filter's
 * `excludeKeywords` (case-insensitive substring match).
 */
export function applyFilter(events: ParsedEvent[], filter: IcsFilter | null | undefined): ParsedEvent[] {
  const keywords = filter?.excludeKeywords?.map((k) => k.toLowerCase()).filter((k) => k.length > 0) ?? [];
  if (keywords.length === 0) return events;

  return events.filter((ev) => {
    const haystack = [ev.summary, ev.description, ev.location]
      .filter((s): s is string => typeof s === 'string')
      .join('\n')
      .toLowerCase();
    return !keywords.some((kw) => haystack.includes(kw));
  });
}
