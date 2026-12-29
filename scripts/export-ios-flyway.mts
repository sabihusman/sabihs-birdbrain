/**
 * The dots of the iPhone's migration map (DECISIONS.md #218): the Americas as an even pattern of places about 220 km
 * apart. No coastline file: a place counts as land where BirdNET+ V3.0's location model expects any land bird, that is
 * any bird it does not also expect far out at sea.
 *
 *   npx tsx scripts/export-ios-flyway.mts        needs scripts/fetch-model-v3.sh first; about 20 s
 *
 * Writes ios/Birdbrain/Birdbrain/Season/flyway-americas.json: the centre of the projection (Lambert azimuthal
 * equal-area) and each dot's x (east) and y (north) in kilometres from it. FlywayMap.swift turns them back into places.
 */
import * as fs from 'node:fs';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';
import * as ort from 'onnxruntime-web';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const CENTRE = { latitude: 12, longitude: -85 };
const SPACING = 220;
const HALF_WIDTH = 5900;
const HALF_HEIGHT = 7600;
const LAND = 0.5;
const AT_SEA = 0.03;
const EARTH = 6371;
const RAD = Math.PI / 180;

type Place = [latitude: number, longitude: number];

/** The place `x` km east and `y` km north of the centre on the map. */
function place(x: number, y: number): Place {
  const r = Math.hypot(x, y);
  if (r < 1e-6) return [CENTRE.latitude, CENTRE.longitude];
  const c = 2 * Math.asin(Math.min(1, r / 2 / EARTH));
  const a = CENTRE.latitude * RAD;
  return [
    Math.asin(Math.cos(c) * Math.sin(a) + (y * Math.sin(c) * Math.cos(a)) / r) / RAD,
    CENTRE.longitude + Math.atan2(x * Math.sin(c), r * Math.cos(a) * Math.cos(c) - y * Math.sin(a) * Math.sin(c)) / RAD,
  ];
}

/** Alaska to Cape Horn, without Greenland, the Azores, Antarctica and the islands of the open Pacific. */
function inTheAmericas([latitude, longitude]: Place): boolean {
  if (latitude < -56 || latitude > 72 || longitude < -169 || longitude > -33) return false;
  if (latitude > 57 && longitude > -61) return false;
  if (latitude > 15 && longitude > -50) return false;
  if (latitude < -48 && longitude > -63) return false;
  return !(latitude < 14 && longitude < -83 && latitude < 7);
}

const SEA: Place[] = [
  [30, -50], [0, -30], [-30, -20], [0, -120], [30, -150], [-35, -110], [45, -35], [50, -150], [10, -130], [-20, -10],
  [-45, -140], [60, -30], [15, -40], [35, -65], [25, -135], [-10, -90], [-40, -85], [25, -70], [55, -45], [40, -60],
  [-25, -35], [15, -105], [0, -88], [-15, -80],
];

ort.env.wasm.numThreads = 1;
ort.env.wasm.wasmPaths = path.join(ROOT, 'node_modules/onnxruntime-web/dist/');
const session = await ort.InferenceSession.create(new Uint8Array(fs.readFileSync(path.join(ROOT, 'models/birdnet-v3.0/geo.onnx'))));
const labels = JSON.parse(fs.readFileSync(path.join(ROOT, 'public/models/birdnet-v3.0/labels.json'), 'utf8')) as {
  classes: [string, string, string, number][];
};
const birds = labels.classes.filter((c) => c[2] === 'Aves' && c[3] >= 0).map((c) => c[3]);

/** The highest score of each of `rows` at each place over a few weeks of the year, handed to `each`. */
async function scores(places: Place[], weeks: number[], rows: number[], each: (place: number, row: number, score: number) => void) {
  for (const week of weeks) {
    for (let from = 0; from < places.length; from += 256) {
      const part = places.slice(from, from + 256);
      const input = new ort.Tensor('float32', Float32Array.from(part.flatMap((p) => [...p, week])), [part.length, 3]);
      const out = (await session.run({ input })).probabilities!;
      const data = out.data as Float32Array;
      const size = out.dims[1]!;
      for (let p = 0; p < part.length; p++) for (const row of rows) each(from + p, row, data[p * size + row]!);
    }
  }
}

const atSea = new Set<number>();
await scores(SEA, [4, 14, 22, 34, 42], birds, (_, row, score) => { if (score >= AT_SEA) atSea.add(row); });
const landBirds = birds.filter((row) => !atSea.has(row));

const grid: { x: number; y: number; at: Place }[] = [];
const line = (SPACING * Math.sqrt(3)) / 2;
for (let row = 0; row * line <= 2 * HALF_HEIGHT; row++) {
  const y = HALF_HEIGHT - row * line;
  for (let x = -HALF_WIDTH + (row % 2 ? SPACING / 2 : 0); x <= HALF_WIDTH; x += SPACING) {
    const at = place(x, y);
    if (inTheAmericas(at)) grid.push({ x: Math.round(x), y: Math.round(y), at });
  }
}
const land = new Float32Array(grid.length);
await scores(grid.map((g) => g.at), [4, 22, 40], landBirds, (p, _, score) => { if (score > land[p]!) land[p] = score; });
const dots = grid.filter((_, i) => land[i]! > LAND).map((g) => [g.x, g.y]);

const file = path.join(ROOT, 'ios/Birdbrain/Birdbrain/Season/flyway-americas.json');
fs.writeFileSync(file, `${JSON.stringify({ ...CENTRE, spacing: SPACING, dots })}\n`);
console.log(`${landBirds.length} land birds of ${birds.length}; ${dots.length} dots of ${grid.length} places; ${fs.statSync(file).size} bytes`);
