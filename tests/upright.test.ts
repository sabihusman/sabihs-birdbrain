import { describe, expect, it } from 'vitest';
import { isPhoneSized, screenAngle, uprightTurn } from '../src/ui/upright';

/** Staying upright while listening (DECISIONS.md #142). */
describe('upright while listening', () => {
  it('undoes a sideways screen, and adds Flip’s 180°', () => {
    // The screen turned 90° clockwise from the phone's portrait: turn the app 270° (90° back) to read upright.
    expect(uprightTurn(90, false)).toBe(270);
    expect(uprightTurn(270, false)).toBe(90);
    // Held upside down with ⇅ Flip on: the other way round.
    expect(uprightTurn(90, true)).toBe(90);
    expect(uprightTurn(270, true)).toBe(270);
  });

  it('leaves an upright or upside-down screen to Flip alone, and does nothing when the angle is unknown', () => {
    for (const flipped of [false, true]) {
      expect(uprightTurn(0, flipped)).toBeNull();
      expect(uprightTurn(180, flipped)).toBeNull();
      expect(uprightTurn(null, flipped)).toBeNull();
    }
  });

  it('reads the angle from the Screen Orientation API, else the older window.orientation', () => {
    const screenWith = (angle?: unknown) => ({ orientation: angle === undefined ? undefined : { angle } }) as unknown as Screen;
    expect(screenAngle({ screen: screenWith(90) })).toBe(90);
    expect(screenAngle({ screen: screenWith(270) })).toBe(270);
    expect(screenAngle({ screen: screenWith(), orientation: -90 })).toBe(270);
    expect(screenAngle({ screen: screenWith(), orientation: 90 })).toBe(90);
    expect(screenAngle({ screen: screenWith(), orientation: 0 })).toBe(0);
    expect(screenAngle({ screen: screenWith() })).toBeNull();
    expect(screenAngle({ screen: screenWith('x') })).toBeNull();
  });

  it('is for phones, not tablets or computers', () => {
    expect(isPhoneSized(844, 390)).toBe(true);
    expect(isPhoneSized(390, 844)).toBe(true);
    expect(isPhoneSized(1180, 820)).toBe(false);
    expect(isPhoneSized(1440, 900)).toBe(false);
  });
});
