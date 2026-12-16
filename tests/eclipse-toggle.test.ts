import { describe, expect, it } from 'vitest';
import { alongTrack, eclipseEase, eclipseLook, ECLIPSE_TRAVEL } from '../src/ui/components/eclipse-toggle';

/** The eclipse switch for light and dark (DECISIONS.md #143). */
describe('eclipse switch', () => {
  it('rests as a plain sun when light and a clean crescent when dark, with the page unveiled', () => {
    const light = eclipseLook(0);
    expect(light).toMatchObject({ d: 0, lo: 1, rays: 1, occ: 0, tc: 0, t: 0, mg: 0, gm: 1, gs: 0, veil: 0, body: 'rgb(58, 42, 23)' });
    const dark = eclipseLook(1);
    expect(dark).toMatchObject({ d: 1, lo: 0, rays: 0, occ: 0, tc: 0, t: 0, mg: 1, gm: 0, gs: 1, veil: 0, body: 'rgb(248, 234, 208)' });
    // The crescent: the disc ends a little up and to the left of the moon, not on it.
    expect(dark.ox).toBeCloseTo(-8.5);
    expect(dark.oy).toBeCloseTo(-3.7);
  });

  it('is total half-way: the disc sits on the sun, the corona is lit, and the page is fully veiled for the theme swap', () => {
    const mid = eclipseLook(0.5);
    expect(mid.ox).toBeCloseTo(0);
    expect(mid.oy).toBeCloseTo(0);
    expect(mid).toMatchObject({ occ: 1, tc: 1, t: 1, veil: 1 });
    // A half-way drag is the same picture: the look depends on the position only.
    expect(eclipseLook(0.5)).toEqual(mid);
    // Out of range positions are held at the ends.
    expect(eclipseLook(-0.3)).toEqual(eclipseLook(0));
    expect(eclipseLook(1.4)).toEqual(eclipseLook(1));
  });

  it('a tap glides without pausing in the middle or overshooting (Sabih, Dec 16)', () => {
    expect(eclipseEase(0)).toBe(0);
    expect(eclipseEase(1)).toBe(1);
    expect(eclipseEase(0.5)).toBeCloseTo(0.5);
    let prev = 0;
    let slowestMiddle = Infinity;
    for (let i = 1; i <= 200; i++) {
      const u = i / 200;
      const v = eclipseEase(u);
      expect(v).toBeGreaterThanOrEqual(prev);
      expect(v).toBeLessThanOrEqual(1);
      if (u > 0.25 && u <= 0.75) slowestMiddle = Math.min(slowestMiddle, (v - prev) * 200);
      prev = v;
    }
    // Through the eclipse the speed is constant and above the average, never near a standstill.
    expect(slowestMiddle).toBeCloseTo(1.25, 2);
  });

  it('follows a finger along the track however the app is turned on the glass', () => {
    expect(alongTrack(10, 0, 0)).toBeCloseTo(10);
    expect(alongTrack(10, 0, 180)).toBeCloseTo(-10); // ⇅ Flip
    expect(alongTrack(0, 10, 90)).toBeCloseTo(10); // staying upright
    expect(alongTrack(0, 10, 270)).toBeCloseTo(-10);
    expect(ECLIPSE_TRAVEL).toBeCloseTo(1 - 2 * 0.035 - 0.5);
  });
});
