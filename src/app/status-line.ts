import type { Cell } from '../geo/areas';
import type { PlaceLabel } from '../geo/geocode';

/**
 * Listen's one status line before listening (DECISIONS.md #108), replacing the three pills (a plus code, "Week 41
 * birds", "Min. 60%"): plain words, nothing that looks tappable, the same in every layout.
 *   "Near Johnston · October birds · Only birds it’s fairly sure of"
 *   "No location · All year · Only birds it’s fairly sure of" + "Turn on location to filter for your area ›"
 * No number: testers did not know what "60% or more" meant. It is in Settings › Detection (DECISIONS.md #251).
 */
export interface StatusLine {
  text: string;
  /** Shown as a button that asks for the phone's position when there is no location; null otherwise. */
  link: string | null;
}

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
export const NO_LOCATION_LINK = 'Turn on location to filter for your area ›';
const SURE_ENOUGH = 'Only birds it’s fairly sure of';

export function statusLine(opts: { hasLocation: boolean; place: string | null; useWeek: boolean; now: Date }): StatusLine {
  if (!opts.hasLocation) return { text: `No location · All year · ${SURE_ENOUGH}`, link: NO_LOCATION_LINK };
  // The filter uses BirdNET's 48 weeks; the month is only the word for it.
  const season = opts.useWeek ? `${MONTHS[opts.now.getMonth()]} birds` : 'All-year birds';
  return { text: `${opts.place ? `Near ${opts.place}` : 'Your area'} · ${season} · ${SURE_ENOUGH}`, link: null };
}

/**
 * The town for "Near …": from a reverse-geocoded label, the locality on its second line ("Johnston, Iowa" →
 * "Johnston"), else the name itself; from a place picked by name, its first part ("Ithaca, New York" → "Ithaca").
 */
export function nearName(label: PlaceLabel | null): string | null {
  if (!label) return null;
  return label.line2.split(',')[0]?.trim() || label.name || null;
}
export function pickedName(manualPlace: string | null): string | null {
  return manualPlace?.split(',')[0]?.trim() || null;
}

/**
 * The position sent to name the town, rounded to 2 decimals (about 1 km), so the answer is cached per square
 * kilometre and the request never carries a precise position.
 */
export function nearCell(lat: number, lon: number): Cell {
  const r = (v: number) => Math.round(v * 100) / 100;
  return { key: `near:${r(lat).toFixed(2)},${r(lon).toFixed(2)}`, lat: r(lat), lon: r(lon) };
}
