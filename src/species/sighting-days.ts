import type { SightingRecord } from '../storage/types';

/**
 * The Sightings list (DECISIONS.md #209, the iPhone app's #152 and #168): sightings by day, newest first, and the
 * words of a row, a sighting's page and the delete-a-day question. Pure, so the tests can read them.
 */
export interface SightingDay {
  /** Local midnight that starts the day, in epoch milliseconds. */
  day: number;
  /** Newest first. */
  items: SightingRecord[];
}

/** Local midnight of the day `ms` falls on. */
export function startOfDay(ms: number): number {
  const d = new Date(ms);
  return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
}

/** [start, end) of the local day: the end is the next local midnight, so a 23 or 25 hour day is still one day. */
export function dayRange(day: number): [number, number] {
  const d = new Date(startOfDay(day));
  return [d.getTime(), new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1).getTime()];
}

/** Anything dated, by local day: newest day first, newest item first within it. */
export function groupByDayOf<T>(items: readonly T[], time: (item: T) => number): Array<{ day: number; items: T[] }> {
  const days = new Map<number, T[]>();
  for (const item of items) {
    const day = startOfDay(time(item));
    days.set(day, [...(days.get(day) ?? []), item]);
  }
  return [...days.entries()].sort((a, b) => b[0] - a[0]).map(([day, list]) => ({ day, items: list.sort((a, b) => time(b) - time(a)) }));
}

/** A sighting belongs to the day it was last heard, as the iPhone app groups them. */
export function groupByDay(sightings: readonly SightingRecord[]): SightingDay[] {
  return groupByDayOf(sightings, (s) => s.lastTime);
}

/** "Monday, December 21". */
export function dayTitle(day: number, locale?: string): string {
  return new Date(day).toLocaleDateString(locale, { weekday: 'long', month: 'long', day: 'numeric' });
}

const time = (ms: number, locale?: string) => new Date(ms).toLocaleTimeString(locale, { hour: 'numeric', minute: '2-digit' });

/** "4:47 PM · 13 windows · sound only". */
export function sightingSubtitle(s: Pick<SightingRecord, 'firstTime' | 'hits' | 'soundOnly'>, locale?: string): string {
  const parts = [time(s.firstTime, locale)];
  if (s.hits > 1) parts.push(`${s.hits} windows`);
  if (s.soundOnly) parts.push('sound only');
  return parts.join(' · ');
}

/** "Dec 21, 2026, 4:47 PM", and " – 4:52 PM" when it was heard for a minute or more. */
export function heardText(s: Pick<SightingRecord, 'firstTime' | 'lastTime'>, locale?: string): string {
  const first = new Date(s.firstTime).toLocaleString(locale, { dateStyle: 'medium', timeStyle: 'short' });
  return s.lastTime - s.firstTime >= 60_000 ? `${first} – ${time(s.lastTime, locale)}` : first;
}

const count = (n: number, one: string) => `${n} ${one}${n === 1 ? '' : 's'}`;

export const NO_SIGHTINGS_TITLE = 'No sightings yet';
export const NO_SIGHTINGS_TEXT = 'Birds heard on Listen are saved here, on this phone only.';
export const SIGHTINGS_FOOT = 'Kept on this phone only.';
export const DELETE_DAY_CONFIRM = 'Delete this day';
export const DELETE_SIGHTING_TITLE = 'Delete this sighting?';

export function deleteDayTitle(day: number, locale?: string): string {
  return `Delete everything from ${dayTitle(day, locale)}?`;
}

/** "2 sightings and 1 recording will be deleted from this phone. This can’t be undone." */
export function deleteDayText(c: { sightings: number; recordings: number }): string {
  return `${count(c.sightings, 'sighting')} and ${count(c.recordings, 'recording')} will be deleted from this phone. This can’t be undone.`;
}

export function deleteSightingText(hits: number): string {
  return `Its ${hits === 1 ? 'window' : `${hits} windows`} and saved sound are deleted too.`;
}
