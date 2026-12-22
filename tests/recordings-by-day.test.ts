import 'fake-indexeddb/auto';
import { readFileSync } from 'node:fs';
import { beforeEach, describe, expect, it } from 'vitest';
import { groupByDayOf } from '../src/species/sighting-days';
import { NOT_ANALYSED, recordingSubtitle, recordingTitle } from '../src/species/recording-text';
import { DELETE_RECORDING_ONLY, DELETE_RECORDING_WITH_BIRDS, DELETE_SOUND_AND_BIRDS, DELETE_SOUND_KEEP_BIRDS, listenRemovalText } from '../src/ui/remove-birds-text';
import { clearAllData, deleteRecordingKeepBirds, getRecording, getSighting, listDetectionsForRecording, listRecordings, listSightings, putRecording, recordDetections } from '../src/storage/db';
import type { DetectionRecord, RecordingRecord } from '../src/storage/types';

const swift = (file: string) => readFileSync(new URL(`../ios/Birdbrain/Birdbrain/${file}`, import.meta.url), 'utf8');
const at = (h: number, m = 0, d = 21) => new Date(2026, 11, d, h, m).getTime();

describe('Recordings by day (DECISIONS.md #210)', () => {
  it('groups by the day a recording was made, newest day and newest recording first', () => {
    const recs = [{ id: 'a', createdAt: at(9) }, { id: 'b', createdAt: at(23, 59) }, { id: 'c', createdAt: at(0, 0, 22) }, { id: 'd', createdAt: at(8, 0, 20) }];
    const days = groupByDayOf(recs, (r) => r.createdAt);
    expect(days.map((d) => d.items.map((r) => r.id))).toEqual([['c'], ['b', 'a'], ['d']]);
    expect(days.map((d) => d.day)).toEqual([at(0, 0, 22), at(0, 0, 21), at(0, 0, 20)]);
  });

  it('titles a card with its top bird, else its name; the line under it is the iPhone app’s', () => {
    const top = [{ maxConfidence: 0.954 }] as never;
    expect(recordingTitle({ name: 'Detection window: Lesser Redpoll', source: 'autoclip' }, 'Lesser Redpoll')).toBe('Lesser Redpoll');
    expect(recordingTitle({ name: 'garden', source: 'import' }, undefined)).toBe('garden');
    expect(recordingTitle({ name: 'Detection window: Lesser Redpoll', source: 'autoclip' }, undefined)).toBe('Kept while listening');
    expect(recordingSubtitle({ name: 'x', source: 'autoclip', summary: top }, 'Dec 20, 2026, 9:12 AM', '0:03', '281 KB')).toBe('Dec 20, 2026, 9:12 AM · 0:03 · 281 KB · kept while listening · 95%');
    // A file's own name is not lost when a bird takes the title.
    expect(recordingSubtitle({ name: 'garden', source: 'import', summary: top }, 'W', '0:20', '2 MB')).toBe('garden · W · 0:20 · 2 MB · import · 95%');
    expect(recordingSubtitle({ name: 'garden', source: 'mic', summary: [] }, 'W', '0:20', '2 MB')).toBe('W · 0:20 · 2 MB · mic');
    const view = swift('Recordings/RecordingsView.swift');
    expect(view).toContain('"kept while listening"');
    expect(view).toContain(`"${NOT_ANALYSED}"`);
  });

  it('asks about deleting in the iPhone app’s words', () => {
    const view = swift('Recordings/RecordingsView.swift');
    for (const words of [DELETE_SOUND_AND_BIRDS, DELETE_SOUND_KEEP_BIRDS, DELETE_RECORDING_WITH_BIRDS, DELETE_RECORDING_ONLY.lines[0]]) expect(view).toContain(`"${words}"`);
    expect(listenRemovalText({ birds: [], detections: 2, sightings: 0, autoClips: [], speciesClips: [] }, ['Blue Jay']).one).toBe(DELETE_SOUND_AND_BIRDS);
  });
});

describe('"Delete the sound, keep the birds" (DECISIONS.md #210)', () => {
  beforeEach(async () => {
    await clearAllData();
  });

  const recording = (id: string): RecordingRecord => ({ id, name: 'garden', createdAt: at(9), durationSec: 6, sampleRate: 48000, bytes: 10, source: 'import', summary: [], analyzedAt: at(9), blob: new Blob([new Uint8Array(10)]) }) as unknown as RecordingRecord;
  const det = (id: string, recordingId: string, offsetSec: number): DetectionRecord =>
    ({ id, time: at(9) + offsetSec * 1000, label: 'Cyanocitta cristata_Blue Jay', scientific: 'Cyanocitta cristata', common: 'Blue Jay', confidence: 0.8, lat: 41.6, lon: -93.7, accuracy: 10, recordingId, offsetSec, source: 'file', sessionId: `file-${recordingId}` }) as unknown as DetectionRecord;

  it('takes the sound and leaves every window and sighting, no longer pointing at it', async () => {
    await putRecording(recording('r1'));
    await putRecording(recording('r2'));
    const [s1] = await recordDetections([det('a', 'r1', 0), det('b', 'r1', 3)]);
    await recordDetections([det('c', 'r2', 0)]);
    await deleteRecordingKeepBirds('r1');

    expect(await getRecording('r1')).toBeUndefined();
    expect((await listRecordings()).map((r) => r.id)).toEqual(['r2']);
    expect(await listDetectionsForRecording('r1')).toEqual([]);
    const kept = await getSighting(s1.id);
    expect(kept).toMatchObject({ hits: 2, recordingId: null, offsetSec: null, common: 'Blue Jay', lat: 41.6 });
    expect(await listSightings()).toHaveLength(2);
    // The other recording and its bird are untouched.
    expect(await getRecording('r2')).toBeDefined();
    expect(await listDetectionsForRecording('r2')).toHaveLength(1);
  });
});
