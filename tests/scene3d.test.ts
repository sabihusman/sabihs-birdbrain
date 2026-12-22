import { describe, expect, it } from 'vitest';
import { BANDS, bandEnergies, bandPosition, birdPosition, boxHalf, build, ease, FrameMeter, keepInside, project, punch, respond, unclutter, VERTEX_FLOATS, viewProjection, type Bird3D } from '../src/ui/viz3d/scene3d';
import { speciesColor } from '../src/species/colors';

/** The 3D view's scene (DECISIONS.md #213), the iPhone app's Scene3DTests in TypeScript. */
const birds: Bird3D[] = (
  [
    ['Redpoll', 'Acanthis flammea', 0.93],
    ['Clay-colored Sparrow', 'Spizella pallida', 0.36],
    ['Hoary Redpoll', 'Acanthis hornemanni', 0.15],
  ] as const
).map(([name, scientific, confidence]) => {
  const [r, g, b] = speciesColor(scientific).rgb;
  return { name, scientific, confidence, rgb: [r / 255, g / 255, b / 255] as const };
});
/** A spectrum with a call around 4 to 6 kHz: 256 rows, row 0 the highest frequency, in dB. */
const column = Float32Array.from({ length: 256 }, (_, row) => (row > 150 && row < 190 ? -30 : -95));
const energies = bandEnergies(column, -25);

describe('the 3D scene', () => {
  it('turns the spectrogram’s newest column into 64 bands, low notes first', () => {
    expect(energies).toHaveLength(BANDS);
    expect([...energies].every((e) => e >= 0 && e <= 1)).toBe(true);
    // Rows 151 to 189 from the top are bands 16 to 26 from the bottom (4 rows a band).
    expect(Math.max(...energies)).toBeCloseTo((-30 - -85) / 60, 5);
    expect(energies[20]).toBeGreaterThan(0.9);
    expect(energies[0]).toBe(0);
    expect(energies[63]).toBe(0);
    expect([...bandEnergies([], -70)]).toEqual(new Array(BANDS).fill(0));
  });

  it('has the birds, their boxes and their lines', () => {
    const f = build(energies, birds, 3);
    expect(f.anchors.map((a) => a.name)).toEqual(['Redpoll', 'Clay-colored Sparrow', 'Hoary Redpoll']);
    // Strips and lights are two triangles each: a light per band and one per bird.
    expect(f.ribbons.count % 6).toBe(0);
    expect(f.sprites.count).toBe((64 + 3) * 6);
    expect(f.ribbons.length).toBe(f.ribbons.count * VERTEX_FLOATS);
    // Lines to the birds add to the web.
    expect(f.ribbons.count).toBeGreaterThan(build(energies, [], 3).ribbons.count + 3 * 12 * 6);
    // At most five birds; a frame is reused without growing.
    const many = Array.from({ length: 8 }, (_, i) => ({ ...birds[0], scientific: `Bird ${i}`, name: `Bird ${i}` }));
    expect(build(energies, many, 3, f).anchors).toHaveLength(5);
    expect(build(energies, [], 3, f).sprites.count).toBe(64 * 6);
    // A bird keeps its place (from its name), and a more confident one floats higher.
    const a = birdPosition('Acanthis flammea', 0.9, 0);
    expect(a).toEqual(birdPosition('Acanthis flammea', 0.9, 0));
    expect(a[1]).toBeGreaterThan(birdPosition('Acanthis flammea', 0.2, 0)[1]);
    // A louder band stands further out; low notes sit below high ones.
    const quiet = bandPosition(10, 0, 0);
    const loud = bandPosition(10, 1, 0);
    expect(Math.hypot(loud[0], loud[2])).toBeGreaterThan(Math.hypot(quiet[0], quiet[2]));
    expect(quiet[1]).toBe(loud[1]);
    expect(bandPosition(0, 0, 0)[1]).toBeLessThan(bandPosition(63, 0, 0)[1]);
  });

  it('sits where the iPhone app puts things (the same numbers from the same formulas)', () => {
    // Scene3D.swift: bandPosition(10, energy: 1, time: 0) and birdPosition("Acanthis flammea", 0.9, 0), by hand.
    const angle = 10 * 2.399963;
    const radius = 0.3 + 0.65 + 0.08 * Math.sin(7);
    const p = bandPosition(10, 1, 0);
    expect(p[0]).toBeCloseTo(radius * Math.cos(angle), 6);
    expect(p[1]).toBeCloseTo(-1 + 20 / 63, 6);
    expect(Math.hypot(...birdPosition('Acanthis flammea', 0.9, 0).filter((_, i) => i !== 1))).toBeCloseTo(1.5, 6);
    expect(birdPosition('Acanthis flammea', 0.9, 0)[1]).toBeCloseTo(-0.4 + 1.2 * 0.9, 6);
    expect(boxHalf(1)).toBeCloseTo(0.18, 6);
  });

  it('moves quickly with the sound, and smoothly, the same at 60 or 120 frames a second', () => {
    let up = 0;
    for (let i = 0; i < 3; i++) up = respond(up, 1, 1 / 60);
    expect(up).toBeGreaterThan(0.85);
    expect(up).toBeLessThan(1);
    let down = 1;
    for (let i = 0; i < 3; i++) down = respond(down, 0, 1 / 60);
    expect(down).toBeGreaterThan(0.55);
    expect(down).toBeLessThan(0.7);
    let fast = 0;
    for (let i = 0; i < 6; i++) fast = respond(fast, 1, 1 / 120);
    expect(Math.abs(fast - up)).toBeLessThan(1e-4);
    expect([punch(0), punch(1)]).toEqual([0, 1]);
    expect(punch(0.3)).toBeLessThan(0.3);
    expect(punch(0.8)).toBeGreaterThan(0.8);
    expect(ease(0, 1, 0.175)).toBeCloseTo(0.5, 6);
  });

  it('keeps every bird’s box in view from every side, on a wide view and a narrow one', () => {
    for (const aspect of [341 / 320, 0.6]) {
      for (let step = 0; step < 24; step++) {
        const vp = viewProjection(aspect, 0, (step / 24) * 2 * Math.PI, 0);
        for (const conf of [0.05, 1]) {
          const at = birdPosition('Acanthis flammea', conf, 0);
          const r = boxHalf(conf);
          for (const [x, y, z] of [[r, r, r], [-r, -r, -r], [-r, r, r], [r, -r, -r]]) {
            const p = project([at[0] + x, at[1] + y, at[2] + z], vp);
            expect(p, `aspect ${aspect} step ${step} conf ${conf}`).not.toBeNull();
            expect(p!.x >= 0 && p!.x <= 1 && p!.y >= 0 && p!.y <= 1, `aspect ${aspect} step ${step} conf ${conf}`).toBe(true);
          }
        }
      }
    }
    // The middle of the scene is the middle of the picture; nothing behind the camera is placed.
    const vp = viewProjection(1, 0, 0, 0);
    expect(project([0, 0.1, 0], vp)!.x).toBeCloseTo(0.5, 5);
    expect(project([0, 0.1, 0], vp)!.y).toBeCloseTo(0.5, 5);
    expect(project([100, 30, 0], vp)).toBeNull();
    expect(keepInside({ x: 330, y: -5 }, { width: 100, height: 14 }, { width: 341, height: 320 })).toEqual({ x: 287, y: 11 });
  });

  it('never puts one label on another', () => {
    const c = unclutter([{ x: 100, y: 50, width: 120, height: 14 }, { x: 130, y: 52, width: 120, height: 14 }]);
    expect(c[0]).toEqual({ x: 100, y: 50 });
    expect(c[1].y - 7).toBeGreaterThanOrEqual(c[0].y + 7);
  });
});

describe('the speed check', () => {
  const run = (dt: number, frames = 200) => {
    const meter = new FrameMeter();
    let verdict: string | null = null;
    for (let i = 0; i < frames; i++) verdict = meter.frame(dt);
    return verdict;
  };

  it('keeps the 3D view on a phone that draws it smoothly, and gives it up on one that does not', () => {
    expect(run(1 / 60)).toBe('ok');
    expect(run(1 / 30)).toBe('ok');
    expect(run(1 / 20)).toBe('slow');
    expect(run(1 / 12)).toBe('slow');
  });

  it('waits for a warm-up and a full sample, ignores pauses and a few slow frames, and decides once', () => {
    expect(run(1 / 12, 100)).toBeNull();
    const meter = new FrameMeter();
    for (let i = 0; i < 500; i++) expect(meter.frame(2)).toBeNull(); // the tab was hidden: not frames
    for (let i = 0; i < 30; i++) meter.frame(1 / 60);
    for (let i = 0; i < 89; i++) meter.frame(i % 5 === 0 ? 1 / 10 : 1 / 60); // one frame in five stutters
    expect(meter.frame(1 / 60)).toBe('ok');
    for (let i = 0; i < 200; i++) expect(meter.frame(1 / 5)).toBe('ok');
  });
});
