import { isFlipped, onFlip } from './flip';

/**
 * Stay upright while listening (DECISIONS.md #142, Sabih's option 3). A web page cannot lock the screen's orientation
 * on an iPhone, and tipping the phone over to point its bottom at a bird (⇅ Flip, #126) passes it through sideways, so
 * iOS can switch to landscape and stay there. While listening on a phone, the app then turns its own picture 90° back,
 * so it reads upright for a phone held upright, or upside down when ⇅ Flip is on. It is the user's held position the
 * app assumes: while listening, a phone is held up and down, never sideways.
 *
 * `html[data-upright="90"|"270"]` carries the turn (styles.css); it replaces Flip's 180° while set. Elements appended
 * to <body> (dialogs, the bird flash, the Flip bubble) do not turn, as with Flip.
 */

/** The screen's turn from the phone's natural (portrait) position, in degrees: 0, 90, 180 or 270; null if unknown. */
export function screenAngle(win: Pick<Window, 'screen'> & { orientation?: unknown } = window): number | null {
  const fromApi = (win.screen as Screen & { orientation?: { angle?: unknown } }).orientation?.angle;
  // Older iPhone browsers have only `window.orientation` (90 or -90 for landscape).
  let raw: number | null = null;
  if (typeof fromApi === 'number') raw = fromApi;
  else if (typeof win.orientation === 'number') raw = win.orientation;
  if (raw === null || !Number.isFinite(raw)) return null;
  return ((Math.round(raw / 90) * 90) % 360 + 360) % 360;
}

/**
 * How far to turn the app (clockwise, CSS) so it reads upright for a phone held upright, or upside down when flipped:
 * the screen's own turn undone, then Flip's 180°. Only a sideways screen (90 or 270) needs it; otherwise null and Flip
 * alone applies.
 */
export function uprightTurn(angle: number | null, flipped: boolean): 90 | 270 | null {
  if (angle !== 90 && angle !== 270) return null;
  const turn = (360 - angle + (flipped ? 180 : 0)) % 360;
  return turn === 90 ? 90 : 270;
}

/** A phone, not a tablet or a computer: the shorter side of the window under 600 px. */
export function isPhoneSized(width: number, height: number): boolean {
  return Math.min(width, height) < 600;
}

/** How far the app is turned on the glass right now, in degrees: staying upright's 90 or 270, else Flip's 180, else 0. */
export function appTurn(): number {
  const html = document.documentElement;
  if (html.dataset.upright === '90') return 90;
  if (html.dataset.upright === '270') return 270;
  return html.dataset.flipped === 'true' ? 180 : 0;
}

export function setUpright(turn: 90 | 270 | null): void {
  const html = document.documentElement;
  if (turn === null) delete html.dataset.upright;
  else html.dataset.upright = String(turn);
}

/**
 * Keep `data-upright` in step while `active()` (listening, or paused in BirdAmp) is true. Returns `update` (call it
 * when listening starts or stops) and a function that stops watching.
 */
export function watchUpright(active: () => boolean): { update: () => void; dispose: () => void } {
  const update = () => {
    const on = active() && isPhoneSized(window.innerWidth, window.innerHeight);
    setUpright(on ? uprightTurn(screenAngle(), isFlipped()) : null);
  };
  const orientation = (screen as Screen & { orientation?: EventTarget }).orientation;
  orientation?.addEventListener?.('change', update);
  window.addEventListener('orientationchange', update);
  window.addEventListener('resize', update);
  const offFlip = onFlip(update);
  update();
  return {
    update,
    dispose: () => {
      orientation?.removeEventListener?.('change', update);
      window.removeEventListener('orientationchange', update);
      window.removeEventListener('resize', update);
      offFlip();
      setUpright(null);
    },
  };
}
