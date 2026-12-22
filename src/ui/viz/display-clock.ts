/**
 * The live spectrogram's own clock (DECISIONS.md #212, the iPhone app's #191). Sound arrives in batches about ten
 * times a second, so a picture drawn only then moves in steps. This clock runs at real speed on every screen
 * refresh, is nudged gently toward two deliveries behind the newest sound, and never passes it: the picture never
 * runs out, and a late or uneven delivery makes it neither stall nor jump.
 */
export class DisplayClock {
  /** Seconds between deliveries, smoothed. */
  private pushInterval = 0.1;
  private lastPushAt: number | null = null;
  private shown: { sec: number; at: number } | null = null;

  reset(): void {
    this.pushInterval = 0.1;
    this.lastPushAt = null;
    this.shown = null;
  }

  /** A delivery of sound arrived at `at` (seconds, any steady clock). */
  pushed(at: number): void {
    if (this.lastPushAt != null) {
      const gap = at - this.lastPushAt;
      if (gap > 0 && gap < 1) this.pushInterval = Math.min(0.3, Math.max(0.01, this.pushInterval * 0.9 + gap * 0.1));
    }
    this.lastPushAt = at;
  }

  /** The stream time to show at the picture's right edge at `at`, given the newest sound's time `nowSec`. */
  now(nowSec: number, at: number): number {
    const target = nowSec - 2 * this.pushInterval;
    const d = this.shown;
    if (!d || at <= d.at || at - d.at >= 0.5 || Math.abs(target - d.sec) >= 1) {
      const sec = Math.min(Math.max(0, target), nowSec);
      this.shown = { sec, at };
      return sec;
    }
    let sec = d.sec + (at - d.at);
    sec += (target - sec) * 0.08;
    sec = Math.min(sec, nowSec);
    this.shown = { sec, at };
    return sec;
  }
}
