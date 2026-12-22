/**
 * Reference values for the iPhone app's tests (DECISIONS.md #147): the web app's own species colours and BirdNET weeks,
 * so the Swift ports can be checked against what the TypeScript really gives.
 *
 *   npx tsx scripts/export-ios-fixtures.mts
 *
 * Writes ios/Birdbrain/BirdbrainTests/Fixtures/species-colors.tsv (every scientific name in V2.4's and V3.0's lists)
 * and birdnet-weeks.tsv (every day of 2024, a leap year, and 2026). Run it again whenever colors.ts or geo.ts change.
 * Also wiki-extract-redpoll.json (the web app's own Wikipedia test fixture) and wiki-sections-redpoll.json: what
 * wiki-sections.ts makes of it (DECISIONS.md #154). And map-areas.json: 300 seeded sightings and the 1 km areas
 * groupIntoAreas (src/geo/areas.ts) makes of them, with formatNear's titles (DECISIONS.md #155). And eclipse.json:
 * the eclipse switch's eclipseLook and eclipseEase over their range (src/ui/components/eclipse-toggle.ts, #156). And
 * web-export.csv / web-export.geojson / web-export-sightings.json: sightings written by the web app's own exporters
 * (src/export/csv.ts, geojson.ts) and the rows they came from, for the iPhone's import (#158). And ask-region.json:
 * regionFor and shapeAskRequest (src/geo/region.ts) on seeded points and sample questions (#159). And shared-list.json:
 * buildSharedSpeciesList (src/species/sharing.ts) on seeded sightings, run with TZ=America/Chicago (#160). The
 * redpoll fixture also holds whereItLives and the words of the "Not usual here" card (not-usual-card.ts, #180).
 * And pluscode.json: plusCode, formatLatLon, googleMapsUrl and the accuracy words of the location block (#182).
 * And status-line.json: Listen's status line and the ~1 km cell its town is looked up for (status-line.ts, #184).
 * And conditions.json: the conditions indicator's measurements and verdicts on the sample clip, made windy and made
 * quiet (src/audio/conditions.ts, #185). And species-list.json: the Species tab's search and list rules on V3.0's
 * labels, with the local list from web-v3-local.json (run export-ios-model-fixtures.mts first; #186). And clips.json:
 * the species clip rules (src/species/clips.ts, clip-layout.ts; #187). And recording-spectrogram.json: the recording
 * page's confidence line, matched-window lines and tap-to-seek (confidence-text.ts, clip-layout.ts; #188). And
 * help.json: the Help page's seven BirdNET steps (pipeline-state.ts; #189).
 */
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { hashString, speciesColor } from '../src/species/colors';
import { weekOfYear48 } from '../src/model/geo';
import { parseSections, pickSections, truncateAtSentence, type WikiSectionsResult } from '../src/species/wiki-sections';
import { NOT_USUAL_TEXT, whereItLives } from '../src/ui/components/not-usual-card';
import { formatLatLon, googleMapsUrl, plusCode } from '../src/geo/pluscode';
import { describeAccuracy, isApproximate, looksImprecise } from '../src/app/position-watch';
import { IMPRECISE_HINT, LEGACY_POSITION_NOTE, PLUS_CODE_HELP } from '../src/ui/components/location-block';
import { nearCell, NO_LOCATION_LINK, statusLine } from '../src/app/status-line';
import { assessConditions, ConditionsMeter, measureConditions } from '../src/audio/conditions';
import { decodeWav, toMono } from '../src/audio/wav';
import { parseV3Labels, searchSpecies } from '../src/model/labels';
import { scopeSpeciesList } from '../src/species/list-scope';
import { clipFocus, clipRange, clipWindows, shouldReplaceClip, whyWindowFor, windowsInClip } from '../src/species/clips';
import { describeWindows, outlineSpans, WINDOW_MEANING } from '../src/species/clip-layout';
import { confidenceLine, windowLines } from '../src/ui/confidence-text';
import { seekSecAt } from '../src/species/clip-layout';
import { PIPELINE_STAGES } from '../src/ui/viz/pipeline-state';
import { groupIntoAreas, haversine } from '../src/geo/areas';
import { formatNear } from '../src/geo/geocode';
import { eclipseEase, eclipseLook } from '../src/ui/components/eclipse-toggle';
import { sightingsToCsv } from '../src/export/csv';
import { sightingsToGeoJson } from '../src/export/geojson';
import type { SightingRecord } from '../src/storage/types';
import { isNearbyQuestion, regionFor, shapeAskRequest } from '../src/geo/region';
import { buildSharedSpeciesList } from '../src/species/sharing';
import { describeSpottedBy, indexFriendsSpecies } from '../src/species/friends';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const out = join(root, 'ios/Birdbrain/BirdbrainTests/Fixtures');
mkdirSync(out, { recursive: true });

const v24 = JSON.parse(readFileSync(join(root, 'public/models/birdnet-v2.4/labels.json'), 'utf8')) as string[];
const v30 = JSON.parse(readFileSync(join(root, 'public/models/birdnet-v3.0/labels.json'), 'utf8')) as { classes: [string, ...unknown[]][] };
// Code-unit order, the same as a bare sort(), spelled out: fixed whatever the machine's locale, so the file is the same
// everywhere (localeCompare would depend on the locale).
const byCodeUnit = (a: string, b: string) => (a < b ? -1 : Number(a > b));
const names = [...new Set([...v24.map((l) => l.slice(0, l.indexOf('_'))), ...v30.classes.map((c) => c[0])])].sort(byCodeUnit);

const colorRows = names.map((name) => {
  const c = speciesColor(name);
  // String(hue) is the shortest text that reads back as the same double, so Swift can compare exactly.
  return [name, hashString(name), String(c.hue), ...c.rgb].join('\t');
});
writeFileSync(join(out, 'species-colors.tsv'), ['# name\thash\thue\tr\tg\tb', ...colorRows].join('\n') + '\n');

const weekRows: string[] = [];
for (const year of [2024, 2026]) {
  for (let d = new Date(year, 0, 1); d.getFullYear() === year; d = new Date(year, d.getMonth(), d.getDate() + 1)) {
    const iso = `${year}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    weekRows.push(`${iso}\t${weekOfYear48(d)}`);
  }
}
writeFileSync(join(out, 'birdnet-weeks.tsv'), ['# date\tweek', ...weekRows].join('\n') + '\n');

const wikiFixture = readFileSync(join(root, 'tests/fixtures/wiki-extract-redpoll.json'), 'utf8');
writeFileSync(join(out, 'wiki-extract-redpoll.json'), wikiFixture);
const extract = (JSON.parse(wikiFixture) as { query: { pages: Array<{ extract: string }> } }).query.pages[0].extract;
const pageUrl = 'https://en.wikipedia.org/wiki/Lesser_redpoll';
const long = 'First sentence is here. Second sentence follows it. Third one is cut.';
writeFileSync(
  join(out, 'wiki-sections-redpoll.json'),
  JSON.stringify(
    {
      pageUrl,
      parsed: parseSections(extract),
      picked: pickSections(parseSections(extract), pageUrl),
      notUsual: {
        text: NOT_USUAL_TEXT,
        cases: (
          [
            { status: 'ok', pageUrl, sections: pickSections(parseSections(extract), pageUrl), fetchedAt: 0 },
            { status: 'ok', pageUrl, sections: pickSections(parseSections(extract), pageUrl).filter((x) => x.kind !== 'habitat'), fetchedAt: 0 },
            { status: 'offline' },
            { status: 'not-found' },
            { status: 'error', message: 'HTTP 500' },
          ] as WikiSectionsResult[]
        ).map((r) => whereItLives(r)),
      },
      truncations: [
        [long, 52, truncateAtSentence(long, 52)],
        ['word '.repeat(40).trim(), 32, truncateAtSentence('word '.repeat(40).trim(), 32)],
        ['A bird. Another bird.', 100, truncateAtSentence('A bird. Another bird.', 100)],
      ],
    },
    null,
    1,
  ) + '\n',
);

// Seeded points within about 4 km of Johnston, Iowa (the web app's own test place), some without a position.
let seed = 147;
const rand = () => {
  seed = (seed * 1103515245 + 12345) % 2147483648;
  return seed / 2147483648;
};
const birds = ['Turdus migratorius', 'Cardinalis cardinalis', 'Spinus tristis', 'Zenaida macroura', 'Melospiza melodia'];
const points = Array.from({ length: 300 }, (_, i) => {
  const t = 1_790_000_000_000 + Math.floor(rand() * 60 * 86_400_000);
  const noPosition = rand() < 0.05;
  return {
    id: `s${i}`,
    scientific: birds[Math.floor(rand() * birds.length)],
    lat: noPosition ? null : 41.68 + (rand() - 0.5) * 0.07,
    lon: noPosition ? null : -93.7 + (rand() - 0.5) * 0.09,
    firstTime: t,
    lastTime: t + Math.floor(rand() * 600_000),
  };
});
const areas = groupIntoAreas(points);
writeFileSync(
  join(out, 'map-areas.json'),
  JSON.stringify({
    points,
    areas: areas.map((a) => ({ key: a.key, lat: a.lat, lon: a.lon, near: formatNear(a.cell), ids: a.sightings.map((s) => s.id), species: a.species })),
    distances: [[41.672, -93.698, 41.681, -93.698, haversine(41.672, -93.698, 41.681, -93.698)], [0, 0, 0, 1, haversine(0, 0, 0, 1)]],
  }) + '\n',
);
console.log(`map-areas.json: ${points.length} sightings in ${areas.length} areas`);

const steps = Array.from({ length: 101 }, (_, i) => i / 100);
writeFileSync(join(out, 'eclipse.json'), JSON.stringify({ looks: steps.map((p) => eclipseLook(p)), ease: steps.map((u) => [u, eclipseEase(u)]) }) + '\n');

// Sightings as the web app stores them, with the awkward cases: a comma and quotes in a name, no position, sound only,
// a V2.4 name V3.0 renamed, an imported recording, a fractional accuracy.
const base = { label: '', recordingId: null, offsetSec: null, sessionId: 'web', peakDetectionId: 'd', fixTime: null };
const webSightings: SightingRecord[] = [
  { ...base, id: 'w1', scientific: 'Catharus ustulatus', common: "Swainson's Thrush, \"olive\"", firstTime: 1_795_000_000_000, lastTime: 1_795_000_045_500, peakConfidence: 0.91234, hits: 7, lat: 41.6721, lon: -93.6983, accuracy: 12.6, source: 'live' },
  { ...base, id: 'w2', scientific: 'Acanthis cabaret', common: 'Lesser Redpoll', firstTime: 1_795_100_000_000, lastTime: 1_795_100_000_000, peakConfidence: 0.7, hits: 1, lat: null, lon: null, accuracy: null, source: 'live' },
  { ...base, id: 'w3', scientific: 'Turdus merula', common: 'Eurasian Blackbird', firstTime: 1_795_200_000_000, lastTime: 1_795_200_003_000, peakConfidence: 0.66, hits: 2, lat: 52.52, lon: 13.405, accuracy: 900, source: 'live', soundOnly: true },
  { ...base, id: 'w4', scientific: 'Cardinalis cardinalis', common: 'Northern Cardinal', firstTime: 1_795_300_000_000, lastTime: 1_795_300_001_500, peakConfidence: 0.8, hits: 2, lat: 41.7, lon: -93.6, accuracy: null, source: 'import', recordingId: 'rec-9', offsetSec: 1.5 },
];
writeFileSync(join(out, 'web-export.csv'), sightingsToCsv(webSightings));
writeFileSync(join(out, 'web-export.geojson'), JSON.stringify(sightingsToGeoJson(webSightings), null, 2) + '\n');
writeFileSync(join(out, 'web-export-sightings.json'), JSON.stringify(webSightings, null, 1) + '\n');

// Points across the five regions, their edges and the Mississippi between Iowa and Illinois, plus a few far away.
seed = 159;
const regionPoints = [
  ...Array.from({ length: 300 }, () => [36 + rand() * 25, -126 + rand() * 52]),
  ...Array.from({ length: 80 }, () => [40.3 + rand() * 2.3, -91.6 + rand() * 1.5]),
  [41.52, -90.58], [42.5, -90.65], [40.39, -91.4], [49.0, -110.0], [52.52, 13.405], [-33.9, 151.2], [0, 0],
  // Southern Ontario's outline (#204): a spread over it and its neighbours, and the border towns of tests/region.test.ts.
  ...Array.from({ length: 200 }, () => [41.4 + rand() * 7.8, -85.2 + rand() * 11.4]),
  [42.3149, -83.0364], [42.1, -83.105], [42.053, -82.6], [42.974, -82.406], [42.984, -81.245], [42.787, -80.2], [42.9, -78.933], [43.0896, -79.0849], [43.159, -79.247], [43.256, -79.87], [44.231, -76.486], [44.33, -76.16], [44.59, -75.684], [44.712, -75.514], [45.021, -74.73], [45.607, -74.604], [45.823, -77.11], [46.309, -79.461], [46.522, -84.346], [48.477, -81.33], [45.917, -82.467], [47.993, -84.77], [42.444, -76.5019], [42.886, -78.878], [43.02, -78.96], [43.0945, -79.045], [43.157, -77.615], [43.048, -76.147], [43.975, -75.911], [44.128, -76.333], [44.336, -75.918], [44.694, -75.486], [44.928, -74.892], [42.129, -80.085], [41.409, -75.662], [41.499, -81.695], [41.865, -80.79], [41.654, -83.536], [42.3314, -83.0458], [42.281, -83.743], [42.971, -82.425], [45.062, -83.433], [46.495, -84.345], [45.477, -75.701], [48.236, -79.023],
].map(([lat, lon]) => [Number(lat.toFixed(5)), Number(lon.toFixed(5))]);
const questions = ['What does it eat?', 'Is it common near me?', 'Seen nearby recently?', 'Any around here?', 'How LOCAL is it?',
  'Does it nest in my state?', 'Where does it winter?', 'Is it rare in this county?', 'Is it nearly extinct?', 'closer to me?'];
writeFileSync(
  join(out, 'ask-region.json'),
  JSON.stringify({
    regions: regionPoints.map(([lat, lon]) => [lat, lon, regionFor(lat, lon)]),
    nearby: questions.map((q) => [q, isNearbyQuestion(q)]),
    shaped: questions.slice(0, 4).map((q) => shapeAskRequest('Turdus migratorius', q, { lat: 41.6721, lon: -93.6983 })),
    shapedNoLocation: shapeAskRequest('Turdus migratorius', 'Is it common near me?', null),
  }) + '\n',
);

// The day a bird was last seen is the phone's local day: written for America/Chicago (the script is run with that
// TZ), with times on both sides of midnight there and in UTC.
seed = 160;
const sharedInput = Array.from({ length: 120 }, (_, i) => ({
  scientific: birds[Math.floor(rand() * birds.length)] + (i % 7 === 0 ? '' : ` ${i % 13}`),
  lastTime: 1_795_000_000_000 + Math.floor(rand() * 20 * 86_400_000),
}));
const friendsInput = [
  { id: 'f1', displayName: 'Alex', species: [{ sci: 'Turdus migratorius', lastSeen: '2026-11-20' }, { sci: 'Spinus tristis', lastSeen: '2026-11-02' }, { sci: 'Turdus migratorius', lastSeen: '2026-11-01' }] },
  { id: 'f2', displayName: 'Sam', species: [{ sci: 'Turdus migratorius', lastSeen: '2026-11-20' }] },
  { id: 'f3', displayName: 'Bea', species: [{ sci: 'Turdus migratorius', lastSeen: '2026-11-21' }] },
  { id: 'f4', displayName: 'Ann', species: [{ sci: 'Turdus migratorius', lastSeen: '2026-10-01' }] },
];
const index = indexFriendsSpecies(friendsInput);
writeFileSync(
  join(out, 'shared-list.json'),
  JSON.stringify({
    timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone,
    sightings: sharedInput,
    list: buildSharedSpeciesList(sharedInput),
    capped: buildSharedSpeciesList(sharedInput, 5),
    friends: friendsInput,
    spotted: Object.fromEntries(index),
    described: [describeSpottedBy(index.get('Turdus migratorius') ?? []), describeSpottedBy(index.get('Spinus tristis') ?? [])],
  }) + '\n',
);

console.log(`species-colors.tsv: ${colorRows.length} names; birdnet-weeks.tsv: ${weekRows.length} days`);

// Plus Codes and the location block's words (src/geo/pluscode.ts, position-watch.ts, location-block.ts; #182).
{
  let pseed = 182;
  const prand = () => {
    pseed = (pseed * 1103515245 + 12345) % 2147483648;
    return pseed / 2147483648;
  };
  const points: Array<[number, number]> = [
    [47.36559, 8.524997], [41.6005, -93.7241], [0, 0], [90, 180], [-90, -180], [89.99999, 179.99999], [-33.8688, 151.2093],
    [1.35, 103.82], [51.4779, -0.0015], [-0.000001, -0.000001], [12.5, 200], [-45, -190], [64.1466, -21.9426],
  ];
  for (let i = 0; i < 300; i++) points.push([prand() * 180 - 90, prand() * 360 - 180]);
  const t = 1_766_000_000_000;
  const stamps: Array<{ accuracy: number | null; fixTime: number | null; time: number }> = [
    { accuracy: 12.4, fixTime: t - 5_000, time: t }, { accuracy: 12.4, fixTime: t - 61_000, time: t }, { accuracy: 150, fixTime: t, time: t },
    { accuracy: 1449.6, fixTime: t, time: t }, { accuracy: 999.6, fixTime: t, time: t }, { accuracy: null, fixTime: t, time: t },
    { accuracy: 8, fixTime: null, time: t }, { accuracy: null, fixTime: null, time: t }, { accuracy: 100, fixTime: t - 60_000, time: t },
  ];
  writeFileSync(
    join(out, 'pluscode.json'),
    JSON.stringify({
      points: points.map(([lat, lon]) => ({ lat, lon, code: plusCode(lat, lon), text: formatLatLon(lat, lon), url: googleMapsUrl(lat, lon) })),
      stamps: stamps.map((s) => ({ ...s, describe: describeAccuracy(s, s.time), approximate: isApproximate(s, s.time), imprecise: looksImprecise(s) })),
      words: { help: PLUS_CODE_HELP, imprecise: IMPRECISE_HINT, legacy: LEGACY_POSITION_NOTE },
    }) + '\n',
  );
  console.log(`pluscode.json: ${points.length} points`);
}

// Listen's status line (src/app/status-line.ts, #108; iPhone #184).
{
  const lines = [];
  for (const [hasLocation, place, threshold, month] of [
    [true, 'Johnston', 0.6, 11], [true, null, 0.7, 0], [false, null, 0.6, 5], [true, 'Ithaca', 0.05, 6], [true, 'Berlin', 0.95, 9],
  ] as Array<[boolean, string | null, number, number]>) {
    const now = new Date(2026, month, 15, 12);
    lines.push({ hasLocation, place, threshold, month: month + 1, ...statusLine({ hasLocation, place, useWeek: true, threshold, now }) });
  }
  const cells = [[41.6005, -93.7241], [41.675, -93.695], [-33.86882, 151.20929], [0.004999, -0.005], [52.52437, 13.41053], [-0.001, 179.996]].map(([lat, lon]) => ({ inLat: lat, inLon: lon, ...nearCell(lat, lon) }));
  writeFileSync(join(out, 'status-line.json'), JSON.stringify({ link: NO_LOCATION_LINK, lines, cells }) + '\n');
  console.log(`status-line.json: ${lines.length} lines, ${cells.length} cells`);
}

// The conditions indicator (src/audio/conditions.ts, #26; iPhone #185) on the sample clip: as it is, with a 60 Hz rumble
// added, and 40 dB quieter; then a meter fed in uneven chunks.
{
  const wavBytes = readFileSync(join(root, 'public/samples/birdnet-sample.wav'));
  const wav = decodeWav(wavBytes.buffer.slice(wavBytes.byteOffset, wavBytes.byteOffset + wavBytes.byteLength) as ArrayBuffer);
  const clip = toMono(wav.channels).subarray(0, 48_000);
  const windy = clip.map((v, i) => v + 0.5 * Math.sin((2 * Math.PI * 60 * i) / 48_000));
  const quiet = clip.map((v) => v * 0.01);
  const blocks = { clip, windy, quiet };
  const measured = Object.fromEntries(Object.entries(blocks).map(([k, b]) => [k, assessConditions(measureConditions(b, 48_000))]));
  const verdicts = [
    { rmsDb: -50.0001, lowFreqRatio: 0.9 }, { rmsDb: -50, lowFreqRatio: 0.6 }, { rmsDb: -30, lowFreqRatio: 0.5999 }, { rmsDb: -20, lowFreqRatio: 0 },
  ].map((m) => assessConditions(m));
  const seen: string[] = [];
  const meter = new ConditionsMeter(48_000, (a) => seen.push(a.label));
  const all = new Float32Array([...clip, ...windy, ...quiet]);
  for (let i = 0, n = 1000; i < all.length; i += n, n = n === 1000 ? 4096 : 1000) meter.push(all.subarray(i, i + n));
  writeFileSync(join(out, 'conditions.json'), JSON.stringify({ measured, verdicts, meter: seen }) + '\n');
  console.log(`conditions.json: ${Object.values(measured).map((a) => a.label).join(', ')}; meter ${seen.join(', ')}`);
}

// The Species tab (src/ui/views/species.ts, list-scope.ts, labels.ts searchSpecies; iPhone #186), on V3.0's labels.
{
  const labels = parseV3Labels(JSON.parse(readFileSync(join(root, 'public/models/birdnet-v3.0/labels.json'), 'utf8')));
  const local = new Set<number>((JSON.parse(readFileSync(join(out, 'web-v3-local.json'), 'utf8')) as { local: number[] }).local);
  const birds = labels.species.filter((x) => x.isBird);
  const withSounds = labels.species;
  const queries = ['robin', 'Robin', 'american', 'turdus', 'gross', 'wood-pew', 'grosbeak', "chuck-will", 'chuckwills', 'thrush', 'zz', 'é', 'ae', 'hawk o', 'owl'];
  const searches = queries.map((q) => ({ q, names: searchSpecies(birds, q, 25).map((x) => x.scientific) }));
  const spotted = new Set(['Turdus migratorius', 'Cardinalis cardinalis', 'Acanthis cabaret', 'Passer domesticus']);
  const friends = new Set(['Cardinalis cardinalis', 'Corvus corax', 'Strix varia']);
  const cases = [
    { name: 'local', all: 'birds', showAll: false, spottedOnly: false, friendsOnly: false, localKnown: true, friendsAvailable: true, friendCount: 2 },
    { name: 'show all', all: 'birds', showAll: true, spottedOnly: false, friendsOnly: false, localKnown: true, friendsAvailable: true, friendCount: 2 },
    { name: 'no location', all: 'birds', showAll: false, spottedOnly: false, friendsOnly: false, localKnown: false, friendsAvailable: false, friendCount: 0 },
    { name: 'spotted', all: 'birds', showAll: false, spottedOnly: true, friendsOnly: false, localKnown: true, friendsAvailable: true, friendCount: 2 },
    { name: 'friends', all: 'birds', showAll: false, spottedOnly: false, friendsOnly: true, localKnown: true, friendsAvailable: true, friendCount: 2 },
    { name: 'both', all: 'birds', showAll: false, spottedOnly: true, friendsOnly: true, localKnown: true, friendsAvailable: true, friendCount: 2 },
    { name: 'friends none', all: 'birds', showAll: false, spottedOnly: false, friendsOnly: true, localKnown: true, friendsAvailable: true, friendCount: 0 },
    { name: 'friends signed out', all: 'birds', showAll: false, spottedOnly: false, friendsOnly: true, localKnown: true, friendsAvailable: false, friendCount: 0 },
    { name: 'non-birds too', all: 'everything', showAll: false, spottedOnly: false, friendsOnly: false, localKnown: true, friendsAvailable: true, friendCount: 2 },
  ].map((c) => {
    const sc = scopeSpeciesList({
      all: c.all === 'birds' ? birds : withSounds,
      localIndices: c.localKnown ? local : null,
      localNote: c.localKnown ? null : 'All species: no location (denied).',
      showAll: c.showAll,
      spotted,
      spottedOnly: c.spottedOnly,
      friendSpecies: c.friendsAvailable ? friends : new Set(),
      friendsAvailable: c.friendsAvailable,
      friendsOnly: c.friendsOnly,
      friendCount: c.friendCount,
    });
    return { ...c, count: sc.shown.length, first: sc.shown.slice(0, 5).map((x) => x.scientific), line: sc.line, note: sc.note, noteKind: sc.noteKind, spottedCount: sc.spottedCount, friendsCount: sc.friendsCount, friendsOnlyOut: sc.friendsOnly };
  });
  writeFileSync(join(out, 'species-list.json'), JSON.stringify({ spotted: [...spotted], friends: [...friends], searches, cases }) + '\n');
  console.log(`species-list.json: ${searches.length} searches, ${cases.length} cases`);
}

// Species clips (src/species/clips.ts, clip-layout.ts, #28, #42; iPhone #187).
{
  const ranges = [
    [{ start: 10, end: 13 }, { start: 0, end: 24 }], [{ start: 0.5, end: 3.5 }, { start: 0, end: 24 }], [{ start: 21, end: 24 }, { start: 0, end: 24 }],
    [{ start: 2, end: 5 }, { start: 0, end: 6 }], [{ start: 0, end: 14 }, { start: 0, end: 30 }], [{ start: 30.25, end: 33.25 }, { start: 14.5, end: 38.5 }],
    [{ start: 5, end: 8 }, { start: 5, end: 5 }],
  ].map(([focus, available]) => ({ focus, available, range: clipRange(focus, available) }));
  const focuses = [
    [{ offsetSec: 3, confidence: 0.7 }],
    [{ offsetSec: 1.5, confidence: 0.6 }, { offsetSec: 4.5, confidence: 0.9 }, { offsetSec: 6, confidence: 0.8 }],
    [{ offsetSec: 0, confidence: 0.6 }, { offsetSec: 15, confidence: 0.95 }, { offsetSec: 30, confidence: 0.7 }],
  ].map((windows) => ({ windows, focus: clipFocus(windows) }));
  const inClip = [
    { windows: [{ startSec: 10, confidence: 0.8 }, { startSec: 11.5, confidence: 0.7 }, { startSec: 14.9, confidence: 0.6 }, { startSec: 3, confidence: 0.9 }, { startSec: 11.5, confidence: 0.75 }, { startSec: 6.95, confidence: 0.5 }], range: { start: 7, end: 17 } },
    { windows: [{ startSec: 1.2345678, confidence: 0.81 }], range: { start: 0.1, end: 10.1 } },
  ].map((c) => ({ ...c, out: windowsInClip(c.windows, c.range) }));
  const clips = [
    { windows: [{ offsetSec: 3.5, confidence: 0.81 }, { offsetSec: 5, confidence: 0.92 }], durationSec: 10, confidence: 0.92 },
    { windows: [{ offsetSec: -0.5, confidence: 0.7 }, { offsetSec: 8.2, confidence: 0.75 }], durationSec: 10, confidence: 0.75 },
    { windows: [], durationSec: 10, confidence: 0.6 },
    { durationSec: 8, confidence: 0.6 },
  ].map((c) => ({ ...c, why: whyWindowFor(c as never), spans: outlineSpans(c as never), describe: describeWindows(clipWindows(c as never)) }));
  const replace = [[null, 0.5], [0.5, 0.5], [0.5, 0.51], [0.9, 0.8]].map(([a, b]) => ({ existing: a, candidate: b, replace: shouldReplaceClip(a == null ? null : { confidence: a as number }, { confidence: b as number }) }));
  writeFileSync(join(out, 'clips.json'), JSON.stringify({ meaning: WINDOW_MEANING, ranges, focuses, inClip, clips, replace }) + '\n');
  console.log(`clips.json: ${ranges.length} ranges, ${clips.length} clips`);
}

// The recording page's Spectrogram card (src/ui/views/recordings.ts, confidence-text.ts; iPhone #188).
{
  const lines = [[0.954, 0.6], [0.605, 0.6], [1, 0.05]].map(([best, threshold]) => ({ best, threshold, text: confidenceLine(best, threshold) }));
  const windowSets = [
    { duration: 3, windows: [{ offsetSec: 0, confidence: 0.95 }] },
    { duration: 7.2, windows: [{ offsetSec: 4.5, confidence: 0.81 }, { offsetSec: 0, confidence: 0.72 }, { offsetSec: 1.5, confidence: 0.9 }] },
    { duration: 125.5, windows: [{ offsetSec: 61.5, confidence: 0.6649 }, { offsetSec: 123, confidence: 0.7 }] },
  ].map((w) => ({ ...w, lines: windowLines(w.windows, w.duration) }));
  const seeks = [[0, 300, 10], [150, 300, 10], [310, 300, 10], [-5, 300, 10], [100, 0, 10], [100, 300, 0]].map(([x, width, d]) => ({ x, width, d, sec: seekSecAt(x, width, d) }));
  writeFileSync(join(out, 'recording-spectrogram.json'), JSON.stringify({ lines, windowSets, seeks }) + '\n');
  console.log(`recording-spectrogram.json: ${lines.length} lines, ${windowSets.length} window sets`);
}

// The Help page (src/ui/views/help.ts; iPhone #189): the seven steps.
{
  // (describeAiServices lives in src/api/ai-services.ts, which needs Vite's import.meta.env: its four cases are tested by hand.)
  writeFileSync(join(out, 'help.json'), JSON.stringify({ steps: PIPELINE_STAGES.map(({ title, text }) => ({ title, text })) }) + '\n');
  console.log(`help.json: ${PIPELINE_STAGES.length} steps`);
}
