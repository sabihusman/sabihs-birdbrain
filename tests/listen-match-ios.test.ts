import { describe, expect, it } from 'vitest';
import { DisplayClock } from '../src/ui/viz/display-clock';
import { CHIME, chime, scheduleChime, type ChimeContext } from '../src/app/bird-alert';
import { DEFAULT_SETTINGS, sanitize } from '../src/app/settings';

describe('the live spectrogram’s own clock (DECISIONS.md #212)', () => {
  it('moves on every frame without jumping, and never passes the sound', () => {
    const clock = new DisplayClock();
    let nowSec = 0;
    let t = 100;
    // Sound arrives in uneven batches (80 to 140 ms apart); the screen refreshes 60 times a second.
    const gaps = [0.1, 0.08, 0.14, 0.1, 0.12, 0.09, 0.13, 0.1, 0.11, 0.1, 0.14, 0.08, 0.1, 0.1, 0.12, 0.1, 0.09, 0.11, 0.1, 0.1];
    let nextPush = t;
    let g = 0;
    let last: number | null = null;
    for (let frame = 0; frame < 110; frame++) {
      while (t >= nextPush) {
        nowSec += gaps[g % gaps.length];
        clock.pushed(nextPush);
        nextPush += gaps[g++ % gaps.length];
      }
      const shown = clock.now(nowSec, t);
      expect(shown).toBeLessThanOrEqual(nowSec);
      if (last != null && frame > 30) {
        expect(shown, `frame ${frame} did not move`).toBeGreaterThan(last);
        expect(shown - last, `frame ${frame} jumped`).toBeLessThan(0.03);
      }
      last = shown;
      t += 1 / 60;
    }
    // It trails the newest sound by about two deliveries, never by a second.
    expect(nowSec - last!).toBeGreaterThan(0.05);
    expect(nowSec - last!).toBeLessThan(0.5);
  });

  it('comes to rest at the newest sound when no more arrives, and starts again after a reset', () => {
    const clock = new DisplayClock();
    clock.pushed(0);
    clock.now(1, 0);
    let shown = 0;
    for (let i = 1; i <= 60; i++) shown = clock.now(1, i / 60);
    // It settles just behind the last sound (about 10 ms) and never passes it.
    expect(shown).toBeLessThanOrEqual(1);
    expect(shown).toBeGreaterThan(0.97);
    clock.reset();
    expect(clock.now(0, 2)).toBe(0);
  });
});

describe('the bird-found chime (DECISIONS.md #212)', () => {
  const fake = () => {
    const log: string[] = [];
    const ctx: ChimeContext = {
      currentTime: 10,
      destination: 'out',
      createOscillator: () => {
        const osc = { type: '', frequency: { value: 0 }, connect: (to: unknown) => to, start: (at: number) => void log.push(`start ${osc.frequency.value} ${osc.type} ${at.toFixed(3)}`), stop: (at: number) => void log.push(`stop ${at.toFixed(3)}`) };
        return osc;
      },
      createGain: () => ({ gain: { setValueAtTime: (v: number, at: number) => void log.push(`set ${v} ${at.toFixed(3)}`), linearRampToValueAtTime: (v: number, at: number) => void log.push(`ramp ${v} ${at.toFixed(3)}`) }, connect: (to: unknown) => void log.push(`to ${String(to)}`) }),
    };
    return { ctx, log };
  };

  it('is the iPhone app’s two notes: E6 then A6, 90 ms each, a quarter of full scale, soft edges', () => {
    expect(CHIME).toMatchObject({ notesHz: [1318.51, 1760], noteSec: 0.09, gain: 0.25 });
    const { ctx, log } = fake();
    scheduleChime(ctx, 10);
    expect(log.filter((l) => l.startsWith('start'))).toEqual(['start 1318.51 sine 10.000', 'start 1760 sine 10.090']);
    // Each note starts and ends at silence, so there is no click.
    expect(log.filter((l) => l.startsWith('set 0 ') || l.startsWith('ramp 0 '))).toEqual(['set 0 10.000', 'ramp 0 10.090', 'set 0 10.090', 'ramp 0 10.180']);
    expect(log.filter((l) => l === 'to out')).toHaveLength(2);
  });

  it('plays on the context it is given and says no where there is no Web Audio', () => {
    const { ctx, log } = fake();
    expect(chime(ctx)).toBe(true);
    expect(log.length).toBeGreaterThan(0);
    expect(chime()).toBe(false); // node: no window
  });

  it('has its own switch, on unless turned off', () => {
    expect(DEFAULT_SETTINGS.birdSound).toBe(true);
    expect(sanitize({ ...DEFAULT_SETTINGS, birdSound: false }).birdSound).toBe(false);
    expect(sanitize({ ...DEFAULT_SETTINGS, birdSound: undefined as never }).birdSound).toBe(true);
  });
});
