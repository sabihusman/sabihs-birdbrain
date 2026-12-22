/**
 * On-device region for "Ask about this bird": the state/province code that
 * goes to the server instead of a position. Five regions, each a simple
 * latitude/longitude bounding box (WGS84, degrees), except southern Ontario,
 * an outline along its real border; a point outside all of them is "none".
 * Boxes are tested in the order below, the first match wins, then the outline.
 *
 * Boxes (south, north, west, east), from the states' extreme points:
 *   US-IA  40.37 … 43.50,  −96.64 … −90.14
 *   US-IL  36.97 … 42.51,  −91.51 … −87.49
 *   US-WA  45.54 … 49.00, −124.85 … −116.92
 *   CA-AB  49.00 … 60.00, −120.00 … −110.00
 *   CA-ON  two boxes: north 49.00 … 56.86, −95.16 … −79.00, and the Lake
 *          Superior north shore 48.30 … 49.00, −91.00 … −84.80 (Thunder Bay);
 *          the rest is the outline SOUTHERN_ONTARIO, so that New York,
 *          Pennsylvania, Ohio, Michigan and Quebec are not read as Ontario
 *          (a box there took in Ithaca, Buffalo and Detroit; DECISIONS.md #204)
 * Known limits: the Iowa/Illinois overlap along the Mississippi is split by a
 * five-point polyline following the river (Dubuque, Clinton, Muscatine,
 * Burlington, Keokuk), so towns right on the bank, and the Quad Cities where
 * the river runs east–west, can land on either side; the
 * Illinois box is tried before Ontario's, so Chicago is Illinois; the
 * outline has straight stretches, so a spot right on a border river, or an
 * island in one, can land on either side; and the boxes include some water
 * and slivers of neighbours.
 * The note under the Ask box shows the code before anything is sent.
 */
export const REGION_CODES = ['US-IA', 'US-IL', 'US-WA', 'CA-AB', 'CA-ON'] as const;
export type RegionCode = (typeof REGION_CODES)[number];
export type Region = RegionCode | 'none';

export const REGION_NAMES: Record<RegionCode, string> = {
  'US-IA': 'Iowa',
  'US-IL': 'Illinois',
  'US-WA': 'Washington',
  'CA-AB': 'Alberta',
  'CA-ON': 'Ontario',
};

interface Box {
  south: number;
  north: number;
  west: number;
  east: number;
}

const BOXES: Array<{ code: RegionCode; box: Box }> = [
  { code: 'US-IA', box: { south: 40.37, north: 43.5, west: -96.64, east: -90.14 } },
  { code: 'US-IL', box: { south: 36.97, north: 42.51, west: -91.51, east: -87.49 } },
  { code: 'US-WA', box: { south: 45.54, north: 49.0, west: -124.85, east: -116.92 } },
  { code: 'CA-AB', box: { south: 49.0, north: 60.0, west: -120.0, east: -110.0 } },
  { code: 'CA-ON', box: { south: 49.0, north: 56.86, west: -95.16, east: -79.0 } },
  { code: 'CA-ON', box: { south: 48.3, north: 49.0, west: -91.0, east: -84.8 } },
];

const inBox = (lat: number, lon: number, b: Box) => lat >= b.south && lat <= b.north && lon >= b.west && lon <= b.east;

/**
 * The Mississippi between Dubuque and Keokuk as a polyline (lat, lon), north
 * to south; used only inside the Iowa/Illinois overlap. Returns the river's
 * longitude at this latitude (clamped at the ends).
 */
const MISSISSIPPI: Array<[number, number]> = [
  [42.5, -90.65], // Dubuque
  [41.84, -90.18], // Clinton
  [41.42, -91.03], // Muscatine
  [40.8, -91.09], // Burlington
  [40.39, -91.4], // Keokuk
];
function mississippiLon(lat: number): number {
  if (lat >= MISSISSIPPI[0][0]) return MISSISSIPPI[0][1];
  for (let i = 1; i < MISSISSIPPI.length; i++) {
    const [lat0, lon0] = MISSISSIPPI[i - 1];
    const [lat1, lon1] = MISSISSIPPI[i];
    if (lat >= lat1) return lon0 + ((lat0 - lat) / (lat0 - lat1)) * (lon1 - lon0);
  }
  return MISSISSIPPI[MISSISSIPPI.length - 1][1];
}

/**
 * Ontario south of 49° as an outline (lat, lon) from the north-west: the St Marys, St Clair and Detroit rivers and the
 * lakes between them, the Niagara and St Lawrence rivers, then Quebec along the Ottawa River. `AskRegion.swift` holds
 * the same points (its test compares both on ask-region.json).
 */
const SOUTHERN_ONTARIO: Array<[number, number]> = [
  [49.0, -84.8], // Lake Superior, east end of the north-shore box
  [46.6, -84.8], // Whitefish Bay
  [46.5, -84.45],
  [46.506, -84.34], // Sault Ste Marie: Ontario north, Michigan south
  [46.53, -84.13], // north of Sugar Island MI
  [46.25, -84.11], // St Marys River, west of St Joseph Island ON
  [46.08, -83.9],
  [46.1, -83.58], // north of Drummond Island MI
  [45.82, -83.5],
  [45.35, -82.52], // Lake Huron
  [43.6, -82.13],
  [43.0, -82.415], // Port Huron MI / Sarnia ON
  [42.96, -82.42],
  [42.9, -82.46], // St Clair River
  [42.71, -82.483],
  [42.61, -82.515],
  [42.55, -82.58],
  [42.42, -82.78], // Lake St Clair
  [42.35, -82.92],
  [42.333, -82.97], // south of Belle Isle MI
  [42.323, -83.04], // Detroit MI north, Windsor ON south
  [42.3, -83.09],
  [42.24, -83.12], // Detroit River
  [42.1, -83.125],
  [41.96, -83.11],
  [41.68, -82.7], // Lake Erie, south of Pelee Island ON
  [41.68, -82.4],
  [42.2, -81.25],
  [42.55, -79.75],
  [42.82, -78.95],
  [42.905, -78.905], // Buffalo NY / Fort Erie ON
  [42.95, -78.93], // Niagara River, west of Grand Island NY
  [43.06, -79.02],
  [43.09, -79.067], // Niagara Falls
  [43.16, -79.047],
  [43.26, -79.063], // Niagara-on-the-Lake ON / Youngstown NY
  [43.45, -79.2], // Lake Ontario
  [43.63, -78.69],
  [43.63, -76.8],
  [44.1, -76.44], // Wolfe Island ON / Cape Vincent NY
  [44.2, -76.31],
  [44.345, -75.97], // Thousand Islands
  [44.583, -75.665], // Brockville ON / Morristown NY
  [44.703, -75.5], // Prescott ON / Ogdensburg NY
  [44.88, -75.19],
  [45.0, -74.75], // Cornwall ON / Massena NY
  [45.0, -74.6],
  [45.2, -74.32], // Quebec from here north
  [45.57, -74.38],
  [45.63, -74.6], // Ottawa River, Hawkesbury ON
  [45.52, -75.4],
  [45.4265, -75.707], // Ottawa ON / Gatineau QC
  [45.38, -75.85],
  [45.52, -76.2],
  [45.5, -76.45],
  [45.75, -76.75],
  [45.85, -77.12], // Pembroke ON
  [46.2, -77.7],
  [46.32, -78.7], // Mattawa ON
  [46.9, -79.1],
  [47.55, -79.5], // Lake Timiskaming
  [49.0, -79.52],
];

/** Even-odd rule: inside when a line due west crosses the outline an odd number of times. */
function inOutline(lat: number, lon: number, outline: Array<[number, number]>): boolean {
  let inside = false;
  let [lat2, lon2] = outline[outline.length - 1];
  for (const [lat1, lon1] of outline) {
    if (lat1 > lat !== lat2 > lat && lon > lon1 + ((lat - lat1) / (lat2 - lat1)) * (lon2 - lon1)) inside = !inside;
    [lat2, lon2] = [lat1, lon1];
  }
  return inside;
}

export function regionFor(lat: number, lon: number): Region {
  if (!Number.isFinite(lat) || !Number.isFinite(lon)) return 'none';
  for (const { code, box } of BOXES) {
    if (!inBox(lat, lon, box)) continue;
    if (code === 'US-IA' && inBox(lat, lon, BOXES[1].box) && lon > mississippiLon(lat)) continue; // east of the river: Illinois
    return code;
  }
  return inOutline(lat, lon, SOUTHERN_ONTARIO) ? 'CA-ON' : 'none';
}

/** One decimal, about 10 km: what the app sends for nearby questions. */
export function roundCoordinate(x: number): number {
  return Math.round(x * 10) / 10;
}

/** Words that make a question about sightings around the asker. */
const NEARBY = /\b(near(by| me| here| us)?|around here|close (by|to (me|here|us))|in my area|my area|local(ly)?|this county|my county|my (state|province)|around me)\b/i;

export function isNearbyQuestion(question: string): boolean {
  return NEARBY.test(question);
}

export interface AskRequest {
  species: string;
  question: string;
  region: Region;
  near?: { lat: number; lon: number };
}

/**
 * Exactly what the Ask box sends: species, question, the region code (or
 * "none") and, only for a nearby question with a known position, the position
 * rounded to one decimal. Never the raw position.
 */
export function shapeAskRequest(species: string, question: string, location: { lat: number; lon: number } | null): AskRequest {
  const region = location ? regionFor(location.lat, location.lon) : 'none';
  const req: AskRequest = { species, question, region };
  if (location && isNearbyQuestion(question)) req.near = { lat: roundCoordinate(location.lat), lon: roundCoordinate(location.lon) };
  return req;
}

/** "Iowa (US-IA)" or "none (outside Iowa, Illinois, Washington, Alberta and Ontario)" for the note under the box. */
export function describeRegion(region: Region): string {
  return region === 'none' ? 'none (outside Iowa, Illinois, Washington, Alberta and Ontario)' : `${REGION_NAMES[region]} (${region})`;
}
