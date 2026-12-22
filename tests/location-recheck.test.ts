import { describe, expect, it } from 'vitest';
import { LocationManager, needsRefilter, RECHECK_MAX_AGE_MS, RECHECK_MS, REFILTER_KM } from '../src/app/location';
import type { GeoLocation } from '../src/model/geo';
import { SettingsStore } from '../src/app/settings';

const memory = () => {
  const m = new Map<string, string>();
  return { getItem: (k: string) => m.get(k) ?? null, setItem: (k: string, v: string) => void m.set(k, v), removeItem: (k: string) => void m.delete(k) };
};
const fix = (lat: number, lon: number): GeoLocation => ({ lat, lon, accuracy: 20, source: 'gps' });
const HOME = fix(41.6721, -93.6983);
/** About 0.5 km and 1.5 km north of HOME (a degree of latitude is about 111 km). */
const NEAR = fix(41.6766, -93.6983);
const FAR = fix(41.6856, -93.6983);

function setup(mode: 'auto' | 'manual' | 'off' = 'auto') {
  const settings = new SettingsStore(memory() as never);
  settings.update({ locationMode: mode, useWeek: true, ...(mode === 'manual' ? { manualLat: HOME.lat, manualLon: HOME.lon } : {}) });
  const world = { at: HOME as GeoLocation | null, day: new Date(2026, 11, 22), asked: [] as Array<number | undefined> };
  const loc = new LocationManager(
    settings,
    (_timeout, maxAge) => {
      world.asked.push(maxAge);
      return world.at ? Promise.resolve(world.at) : Promise.reject(Object.assign(new Error('no fix'), { code: 2 }));
    },
    () => world.day,
  );
  let changes = 0;
  loc.on('change', () => changes++);
  return { loc, world, settings, changes: () => changes };
}

describe('the location filter during a long listen (DECISIONS.md #212)', () => {
  it('uses the iPhone app’s numbers', () => {
    expect([RECHECK_MS, REFILTER_KM, RECHECK_MAX_AGE_MS]).toEqual([5 * 60 * 1000, 1, 60 * 1000]);
    expect(needsRefilter(null, 47, HOME, 47)).toBe(true);
    expect(needsRefilter(HOME, 47, NEAR, 47)).toBe(false);
    expect(needsRefilter(HOME, 47, FAR, 47)).toBe(true);
    expect(needsRefilter(HOME, 47, HOME, 48)).toBe(true);
  });

  it('leaves the filter alone under 1 km in the same week, and says nothing', async () => {
    const { loc, world, changes } = setup();
    await loc.refresh();
    const before = changes();
    world.at = NEAR;
    expect(await loc.recheck()).toBe(false);
    expect(loc.get().location).toEqual(HOME);
    expect(changes()).toBe(before);
    // A check wants a fix no older than a minute; the first one may be five minutes old.
    expect(world.asked).toEqual([undefined, RECHECK_MAX_AGE_MS]);
  });

  it('moves the filter after 1 km', async () => {
    const { loc, world, changes } = setup();
    await loc.refresh();
    const before = changes();
    world.at = FAR;
    expect(await loc.recheck()).toBe(true);
    expect(loc.get()).toMatchObject({ location: FAR, status: 'ok', message: 'GPS ±20 m' });
    expect(changes()).toBe(before + 1);
  });

  it('follows a new BirdNET week in the same place, and with no fix at all', async () => {
    const { loc, world } = setup();
    await loc.refresh();
    const week = loc.get().week;
    world.day = new Date(2026, 11, 24); // weeks begin on the 1st, 8th, 16th and 24th
    world.at = null;
    expect(await loc.recheck()).toBe(true);
    expect(loc.get().week).toBe(week + 1);
    expect(loc.get()).toMatchObject({ location: HOME, status: 'ok' });
    // Nothing new, no fix: nothing changes.
    expect(await loc.recheck()).toBe(false);
  });

  it('never replaces a typed place with the phone’s; only its week changes', async () => {
    const { loc, world } = setup('manual');
    world.at = FAR;
    expect(await loc.recheck()).toBe(false);
    expect(world.asked).toEqual([]);
    world.day = new Date(2026, 11, 24);
    expect(await loc.recheck()).toBe(true);
    expect(loc.get().location).toMatchObject({ lat: HOME.lat, lon: HOME.lon, source: 'manual' });
  });

  it('does nothing with the filter off, and asks properly when there is no place yet', async () => {
    const off = setup('off');
    expect(await off.loc.recheck()).toBe(false);
    expect(off.world.asked).toEqual([]);
    const fresh = setup();
    expect(fresh.loc.get().location).toBeNull();
    expect(await fresh.loc.recheck()).toBe(true);
    expect(fresh.loc.get().location).toEqual(HOME);
  });
});
