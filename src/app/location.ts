import { Emitter } from '../shared/emitter';
import { type GeoLocation, isValidLatLon, NO_WEEK, weekOfYear48 } from '../model/geo';
import type { LocationMode, Settings, SettingsStore } from './settings';
import { haversineKm } from '../species/local';

/**
 * Keeping the location filter right during a long listen (DECISIONS.md #212, the iPhone app's #199): while listening
 * the position is read again every RECHECK_MS and when the page comes back on screen, and the filter is worked out
 * again only when the phone is REFILTER_KM or more from where it was worked out, or a new BirdNET week has begun.
 */
export const RECHECK_MS = 5 * 60 * 1000;
export const REFILTER_KM = 1;
/** A fix older than this is not fresh enough for a check. */
export const RECHECK_MAX_AGE_MS = 60 * 1000;

/** Whether a filter worked out at `then` in week `weekThen` is out of date at `now` in week `weekNow`. */
export function needsRefilter(then: Pick<GeoLocation, 'lat' | 'lon'> | null, weekThen: number, now: Pick<GeoLocation, 'lat' | 'lon'>, weekNow: number): boolean {
  if (!then) return true;
  return weekNow !== weekThen || haversineKm(then.lat, then.lon, now.lat, now.lon) >= REFILTER_KM;
}

/** Wrap the Geolocation API in a promise with a timeout. */
export function getCurrentPosition(timeoutMs = 15000, maximumAgeMs = 5 * 60 * 1000): Promise<GeoLocation> {
  return new Promise((resolve, reject) => {
    if (typeof navigator === 'undefined' || !navigator.geolocation) {
      reject(new Error('Geolocation is not supported on this device'));
      return;
    }
    navigator.geolocation.getCurrentPosition(
      (pos) =>
        resolve({
          lat: pos.coords.latitude,
          lon: pos.coords.longitude,
          accuracy: Number.isFinite(pos.coords.accuracy) ? pos.coords.accuracy : null,
          source: 'gps',
        }),
      (err) => reject(err),
      { enableHighAccuracy: false, timeout: timeoutMs, maximumAge: maximumAgeMs },
    );
  });
}

export type LocationStatus = 'off' | 'idle' | 'locating' | 'ok' | 'denied' | 'unavailable' | 'manual-missing';

export interface LocationState {
  mode: LocationMode;
  location: GeoLocation | null;
  /** BirdNET week 1-48, or -1 when seasonal filtering is off. */
  week: number;
  status: LocationStatus;
  message: string;
}

/**
 * Resolves the position used for the location/season filter from the
 * settings: GPS (auto), manual coordinates, or off.
 */
export class LocationManager extends Emitter<{ change: LocationState }> {
  private state: LocationState;
  private inflight: Promise<void> | null = null;

  constructor(
    private settings: SettingsStore,
    private readonly position: (timeoutMs?: number, maximumAgeMs?: number) => Promise<GeoLocation> = getCurrentPosition,
    private readonly now: () => Date = () => new Date(),
  ) {
    super();
    this.state = this.derive(settings.get(), null, 'idle', '');
    settings.on('change', (s) => this.applySettings(s));
  }

  get(): LocationState {
    return this.state;
  }

  private derive(s: Settings, gps: GeoLocation | null, status: LocationStatus, message: string): LocationState {
    const week = s.useWeek ? weekOfYear48(this.now()) : NO_WEEK;
    if (s.locationMode === 'off') return { mode: 'off', location: null, week, status: 'off', message: 'Location filter off' };
    if (s.locationMode === 'manual') {
      if (s.manualLat != null && s.manualLon != null && isValidLatLon(s.manualLat, s.manualLon)) {
        return {
          mode: 'manual',
          location: { lat: s.manualLat, lon: s.manualLon, accuracy: null, source: 'manual' },
          week,
          status: 'ok',
          message: s.manualPlace ? `Place: ${s.manualPlace}` : `Manual location ${s.manualLat.toFixed(3)}, ${s.manualLon.toFixed(3)}`,
        };
      }
      return { mode: 'manual', location: null, week, status: 'manual-missing', message: 'Enter latitude and longitude in Settings' };
    }
    return { mode: 'auto', location: gps, week, status, message };
  }

  private set(next: LocationState): void {
    this.state = next;
    this.emit('change', next);
  }

  private applySettings(s: Settings): void {
    const keepGps = s.locationMode === 'auto' && this.state.mode === 'auto' ? this.state.location : null;
    const status: LocationStatus = keepGps ? 'ok' : this.state.mode === 'auto' && s.locationMode === 'auto' ? this.state.status : 'idle';
    this.set(this.derive(s, keepGps, status, keepGps ? this.state.message : ''));
    if (s.locationMode === 'auto' && !keepGps) void this.refresh();
  }

  /**
   * A quiet check during a listen: the position is read again (auto mode), and the state changes, so the filter is
   * worked out again, only when the phone has moved REFILTER_KM or a new week has begun. No fix: the place stays and
   * only a new week changes it. A typed or picked place is never replaced; only its week changes. Resolves true when
   * the filter's place or week changed.
   */
  async recheck(): Promise<boolean> {
    const s = this.settings.get();
    if (s.locationMode === 'off') return false;
    if (s.locationMode === 'auto' && !this.state.location) {
      await this.refresh();
      return this.state.location !== null;
    }
    let fix: GeoLocation | null = null;
    if (s.locationMode === 'auto') fix = await this.position(15000, RECHECK_MAX_AGE_MS).catch(() => null);
    // Settings may have changed while the fix was awaited: then they have set the state themselves.
    const after = this.settings.get();
    if (after.locationMode !== s.locationMode) return false;
    const before = this.state;
    const week = after.useWeek ? weekOfYear48(this.now()) : NO_WEEK;
    const moved = fix !== null && needsRefilter(before.location, before.week, fix, before.week);
    if (!moved && week === before.week) return false;
    const place = moved ? fix : before.location;
    this.set(after.locationMode === 'auto' ? this.derive(after, place, 'ok', moved && fix ? `GPS ±${fix.accuracy ? Math.round(fix.accuracy) : '?'} m` : before.message) : this.derive(after, null, 'ok', ''));
    return true;
  }

  /** Ask the device for its position (auto mode only). Safe to call repeatedly. */
  refresh(): Promise<void> {
    if (this.settings.get().locationMode !== 'auto') return Promise.resolve();
    if (this.inflight) return this.inflight;
    this.set({ ...this.state, status: 'locating', message: 'Finding your location…' });
    this.inflight = this.position()
      .then((loc) => {
        this.set(this.derive(this.settings.get(), loc, 'ok', `GPS ±${loc.accuracy ? Math.round(loc.accuracy) : '?'} m`));
      })
      .catch((err: unknown) => {
        const code = typeof err === 'object' && err && 'code' in err ? (err as { code: number }).code : 0;
        const denied = code === 1;
        this.set(
          this.derive(
            this.settings.get(),
            null,
            denied ? 'denied' : 'unavailable',
            denied ? 'Location denied. Enter coordinates manually in Settings or turn the filter off.' : 'Location unavailable. Enter coordinates manually in Settings or turn the filter off.',
          ),
        );
      })
      .finally(() => {
        this.inflight = null;
      });
    return this.inflight;
  }
}
