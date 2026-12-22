import type { RecordingMeta } from '../storage/types';

/**
 * The words of a recording's card in Recordings (DECISIONS.md #210, the iPhone app's `RecordingCard`). Pure: the
 * caller formats the date, length and size, so the tests need no locale.
 */
export const NOT_ANALYSED = 'Not analysed yet · open it to find the birds';

/** The top bird, else the recording's own name; an auto-saved window with no bird left says so plainly. */
export function recordingTitle(r: Pick<RecordingMeta, 'name' | 'source'>, topCommon: string | undefined): string {
  if (topCommon) return topCommon;
  return r.source === 'autoclip' ? 'Kept while listening' : r.name;
}

/** "Dec 20, 2026, 9:12 AM · 0:03 · 281 KB · kept while listening · 95%". An imported file with a bird on top also gives its name. */
export function recordingSubtitle(r: Pick<RecordingMeta, 'name' | 'source' | 'summary'>, when: string, length: string, size: string): string {
  const top = r.summary[0];
  const named = top && r.source !== 'autoclip' ? [r.name] : [];
  return [...named, when, length, size, r.source === 'autoclip' ? 'kept while listening' : r.source, ...(top ? [`${Math.round(top.maxConfidence * 100)}%`] : [])].join(' · ');
}
