import { readFileSync } from 'node:fs';
import { beforeEach, describe, expect, it } from 'vitest';
import { clearAllData, dayContents, deleteDay, deleteSighting, getRecordingMeta, getSighting, listDetections, listSightings, putRecording, recordDetections } from '../src/storage/db';
import type { DetectionRecord, RecordingRecord } from '../src/storage/types';
import { dayRange, dayTitle, deleteDayText, deleteDayTitle, deleteSightingText, groupByDay, heardText, sightingSubtitle, startOfDay } from '../src/species/sighting-days';
import { DEFAULT_SIGHTING_GAP_SECONDS } from '../src/species/sightings';
import { hrefFor, parseHash, sightingsViewOf } from '../src/ui/router';

/** Sightings by day, one sighting, and delete-a-day (DECISIONS.md #209; the iPhone app's #152 and #168). */

const GAP = DEFAULT_SIGHTING_GAP_SECONDS * 1000;
// Local times, so the test means the same in any time zone.
const at = (day: number, h: number, m = 0, s = 0) => new Date(2026, 11, day, h, m, s).getTime();
let n = 0;
const bird = (scientific: string, common: string) => (over: Partial<DetectionRecord> = {}): DetectionRecord => ({
  id: `d${++n}`, time: 0, label: `${scientific}_${common}`, scientific, common, confidence: 0.8, lat: null, lon: null, accuracy: null, recordingId: null, offsetSec: null, source: 'live', sessionId: 'listen-1', ...over,
});
const robin = bird('Turdus migratorius', 'American Robin');
const wren = bird('Troglodytes troglodytes', 'Eurasian Wren');
const rec = (id: string, source: RecordingRecord['source'], createdAt: number): RecordingRecord => ({ id, createdAt, name: id, durationSec: 3, sampleRate: 48000, bytes: 1, blob: new Blob(['x']), source, lat: null, lon: null, accuracy: null, summary: [], analyzedAt: 0 });

beforeEach(async () => {
  await clearAllData();
});

describe('Sightings by day', () => {
  it('groups by the day last heard, newest day and newest sighting first', async () => {
    await recordDetections([robin({ time: at(20, 9) }), wren({ time: at(20, 15) }), robin({ time: at(21, 8) })], GAP);
    const days = groupByDay(await listSightings());
    expect(days.map((d) => d.day)).toEqual([startOfDay(at(21, 8)), startOfDay(at(20, 9))]);
    expect(days[1].items.map((s) => s.common)).toEqual(['Eurasian Wren', 'American Robin']);
    expect(dayTitle(at(21, 8), 'en-US')).toBe('Monday, December 21');
    expect(dayRange(at(21, 8))).toEqual([at(21, 0), at(22, 0)]);
  });

  it('says a row, a sighting and the questions in the iPhone app’s words', () => {
    expect(sightingSubtitle({ firstTime: at(21, 16, 47), hits: 13, soundOnly: true }, 'en-US')).toBe('4:47 PM · 13 windows · sound only');
    expect(sightingSubtitle({ firstTime: at(21, 16, 47), hits: 1 }, 'en-US')).toBe('4:47 PM');
    expect(heardText({ firstTime: at(21, 16, 47), lastTime: at(21, 16, 47, 30) }, 'en-US')).toBe('Dec 21, 2026, 4:47 PM');
    expect(heardText({ firstTime: at(21, 16, 47), lastTime: at(21, 16, 52) }, 'en-US')).toBe('Dec 21, 2026, 4:47 PM – 4:52 PM');
    expect(deleteDayTitle(at(21, 8), 'en-US')).toBe('Delete everything from Monday, December 21?');
    expect(deleteDayText({ sightings: 2, recordings: 1 })).toBe('2 sightings and 1 recording will be deleted from this phone. This can’t be undone.');
    expect(deleteSightingText(1)).toBe('Its window and saved sound are deleted too.');
    expect(deleteSightingText(13)).toBe('Its 13 windows and saved sound are deleted too.');
    const ios = readFileSync(new URL('../ios/Birdbrain/Birdbrain/Storage/DeleteDay.swift', import.meta.url), 'utf8') + readFileSync(new URL('../ios/Birdbrain/Birdbrain/Sightings/SightingsView.swift', import.meta.url), 'utf8');
    for (const words of ['will be deleted from this phone.', 'This can’t be undone.', '"Delete this day"', '"Delete everything from ', '"No sightings yet"', 'Birds heard on Listen are saved here, on this phone only.', '"Kept on this phone only."', '"Delete this sighting?"', ' and saved sound are deleted too.']) expect(ios, words).toContain(words);
  });

  it('routes: the list, a sighting, and the view the tab opens on', () => {
    expect(parseHash('#/sightings')).toEqual({ name: 'sightings' });
    expect(parseHash('#/sightings/abc-1')).toEqual({ name: 'sighting', id: 'abc-1' });
    expect(hrefFor({ name: 'sighting', id: 'abc 1' })).toBe('#/sightings/abc%201');
    expect(sightingsViewOf(null)).toBe('sightings');
    expect(sightingsViewOf('species')).toBe('species');
    expect(sightingsViewOf('something else')).toBe('sightings');
  });
});

describe('Deleting a sighting or a whole day', () => {
  it('one sighting goes with its windows and its auto-saved clip; the rest stays', async () => {
    await putRecording(rec('auto-1', 'autoclip', at(21, 8)));
    await recordDetections([robin({ time: at(21, 8), recordingId: 'auto-1', offsetSec: 0 }), robin({ time: at(21, 8, 0, 3) }), wren({ time: at(21, 8, 0, 3) })], GAP);
    const [robins] = (await listSightings()).filter((s) => s.scientific === 'Turdus migratorius');
    expect((await getSighting(robins.id))?.hits).toBe(2);
    await deleteSighting(robins.id);
    expect(await getSighting(robins.id)).toBeUndefined();
    expect((await listSightings()).map((s) => s.common)).toEqual(['Eurasian Wren']);
    expect((await listDetections()).map((d) => d.common)).toEqual(['Eurasian Wren']);
    expect(await getRecordingMeta('auto-1')).toBeUndefined();
  });

  it('a day goes whole; other days stay, and a sighting across midnight keeps the other day’s windows', async () => {
    await putRecording(rec('auto-20', 'autoclip', at(20, 9)));
    await putRecording(rec('mine-20', 'mic', at(20, 10)));
    await putRecording(rec('auto-21', 'autoclip', at(21, 8)));
    await recordDetections([robin({ time: at(20, 9), recordingId: 'auto-20', offsetSec: 0 })], GAP);
    await recordDetections([wren({ time: at(20, 10), source: 'recording', sessionId: 'rec-mine-20', recordingId: 'mine-20', offsetSec: 0 })], GAP);
    // One wren sighting from 23:59:57 on the 20th to 00:00:03 on the 21st.
    await recordDetections([wren({ time: at(20, 23, 59, 57), sessionId: 'night' }), wren({ time: at(21, 0, 0, 0), sessionId: 'night', confidence: 0.9 }), wren({ time: at(21, 0, 0, 3), sessionId: 'night' })], GAP);
    await recordDetections([robin({ time: at(21, 8), recordingId: 'auto-21', offsetSec: 0 })], GAP);

    const day20 = dayRange(at(20, 12));
    // The night wren is listed on the 21st (when it was last heard), so the 20th counts two sightings.
    expect(await dayContents(day20)).toEqual({ sightings: 2, recordings: 2 });
    expect(await listDetections()).toHaveLength(6); // a count changes nothing
    expect(await deleteDay(day20)).toEqual({ sightings: 2, recordings: 2 });

    expect(await dayContents(day20)).toEqual({ sightings: 0, recordings: 0 });
    expect(await getRecordingMeta('auto-20')).toBeUndefined();
    expect(await getRecordingMeta('mine-20')).toBeUndefined(); // made that day, so it goes with the day
    expect(await getRecordingMeta('auto-21')).toBeDefined();
    const left = await listSightings();
    expect(left.map((s) => s.common).sort()).toEqual(['American Robin', 'Eurasian Wren']);
    const night = left.find((s) => s.common === 'Eurasian Wren')!;
    expect(night).toMatchObject({ hits: 2, firstTime: at(21, 0, 0, 0), peakConfidence: 0.9 });
    expect((await listDetections()).every((d) => d.time >= day20[1])).toBe(true);
  });
});
