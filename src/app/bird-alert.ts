import { LUMP_GAP_SECONDS } from '../species/recent';

/**
 * "A bird is found" alert (DECISIONS.md #134): a short coloured flash at the screen's edge on every phone, a short
 * buzz where the browser allows websites to vibrate (Android), and a quiet two-note chime with its own switch (#212). iPhones do not: Safari has no vibration for websites,
 * and the switch-tick workaround stopped working without a real tap in iOS 26.5.
 *
 * A bird counts as found the first time it is heard in a listening session, and again after 30 s without it (the same
 * gap that makes "Heard 3 times" on its card), so a bird singing steadily alerts once, not every window.
 */
export const ALERT_GAP_MS = LUMP_GAP_SECONDS * 1000;
/** One short buzz, in milliseconds. */
export const VIBRATE_MS = 120;

export class NewBirdTracker {
  private lastHeard = new Map<string, number>();

  constructor(private readonly gapMs = ALERT_GAP_MS) {}

  /** A new listening session: every bird is new again. */
  reset(): void {
    this.lastHeard.clear();
  }

  /** The birds in this window that count as found now, in the order given. Remembers all of them as heard. */
  check(keys: readonly string[], time: number): string[] {
    const found: string[] = [];
    for (const key of new Set(keys)) {
      const last = this.lastHeard.get(key);
      if (last === undefined || time - last > this.gapMs) found.push(key);
      this.lastHeard.set(key, time);
    }
    return found;
  }
}

/** The part of `navigator` this needs (structural, so tests can pass a stand-in). */
export interface Vibrator {
  vibrate?: (pattern: number) => boolean;
}

const defaultNavigator = (): Vibrator | undefined => (typeof navigator === 'undefined' ? undefined : (navigator as unknown as Vibrator));

/** Whether this browser offers vibration to websites at all (Android browsers do, iPhone browsers do not). */
export function canVibrate(nav: Vibrator | undefined = defaultNavigator()): boolean {
  return typeof nav?.vibrate === 'function';
}

/** One short buzz; false when the browser has no vibration or refused (it needs a tap on the page first). */
export function buzz(nav: Vibrator | undefined = defaultNavigator()): boolean {
  if (!nav?.vibrate) return false;
  try {
    return nav.vibrate(VIBRATE_MS);
  } catch {
    return false;
  }
}

/**
 * The chime (DECISIONS.md #212, the iPhone app's #153): two notes, E6 then A6, 90 ms each with soft edges, at a quarter
 * of full scale. Short and quiet because the microphone hears it too.
 */
export const CHIME = { notesHz: [1318.51, 1760], noteSec: 0.09, edgeSec: 0.012, gain: 0.25 } as const;

/** The parts of an AudioContext the chime needs (structural, so tests can pass a stand-in). */
export interface ChimeContext {
  readonly currentTime: number;
  readonly destination: unknown;
  readonly state?: string;
  resume?: () => Promise<void>;
  createOscillator(): { type: string; frequency: { value: number }; connect(to: unknown): unknown; start(at: number): void; stop(at: number): void };
  createGain(): { gain: { setValueAtTime(v: number, at: number): unknown; linearRampToValueAtTime(v: number, at: number): unknown }; connect(to: unknown): unknown };
}

/** Schedules the notes on `ctx`, one after the other, each fading in and out so there is no click. */
export function scheduleChime(ctx: ChimeContext, startAt = ctx.currentTime + 0.02): void {
  CHIME.notesHz.forEach((hz, i) => {
    const from = startAt + i * CHIME.noteSec;
    const to = from + CHIME.noteSec;
    const osc = ctx.createOscillator();
    const gain = ctx.createGain();
    osc.type = 'sine';
    osc.frequency.value = hz;
    gain.gain.setValueAtTime(0, from);
    gain.gain.linearRampToValueAtTime(CHIME.gain, from + CHIME.edgeSec);
    gain.gain.setValueAtTime(CHIME.gain, to - CHIME.edgeSec);
    gain.gain.linearRampToValueAtTime(0, to);
    osc.connect(gain);
    gain.connect(ctx.destination);
    osc.start(from);
    osc.stop(to + 0.01);
  });
}

let own: ChimeContext | null = null;

/**
 * Plays the chime: on the context given (the one listening already runs, so no tap is needed), else on one of its
 * own (Settings' "Show me", after a tap). False when the browser has no Web Audio or refused.
 */
export function chime(ctx?: ChimeContext | null): boolean {
  try {
    let target = ctx ?? own;
    if (!target) {
      const AC = typeof window === 'undefined' ? undefined : (window.AudioContext ?? (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext);
      if (!AC) return false;
      target = own = new AC() as unknown as ChimeContext;
    }
    if (target.state === 'suspended') void target.resume?.().catch(() => undefined);
    scheduleChime(target);
    return true;
  } catch {
    return false;
  }
}
