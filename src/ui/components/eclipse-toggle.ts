import type { Theme } from '../../theme/tokens';
import { el } from '../dom';

/**
 * The header's light / dark switch (DECISIONS.md #143, from Sabih's mockup): a glass pill whose sun is covered by a
 * dark disc, shows a corona at the half-way point, and comes out as a crescent moon.
 *
 * Everything drawn is a function of one number, `p`: 0 is light, 0.5 is totality, 1 is dark. A tap glides `p` at a
 * steady speed (no pause in the middle); a drag sets it straight from the finger; letting go settles on the nearer
 * side. The app's colours are fixed per theme, so the page does not cross-fade: two veils dim it to black by
 * totality, the theme is swapped underneath at `p = 0.5`, and the veils lift again.
 */

/** A full tap, in milliseconds. */
export const ECLIPSE_MS = 1800;
/** How far the thumb moves, as a share of the track's width (styles.css: 1 - 2 × 0.035 - 0.5). */
export const ECLIPSE_TRAVEL = 0.43;
/** The share of a tap spent easing in, and again easing out; between them the speed is constant. */
const RAMP = 0.2;

type Rgb = readonly [number, number, number];
const SUN: Rgb = [58, 42, 23];
const AMBER: Rgb = [255, 179, 71];
const MOON: Rgb = [248, 234, 208];

const clamp01 = (x: number) => Math.min(1, Math.max(0, x));
function sstep(a: number, b: number, x: number): number {
  const t = clamp01((x - a) / (b - a));
  return t * t * (3 - 2 * t);
}
function mix(a: Rgb, b: Rgb, t: number): string {
  return `rgb(${Math.round(a[0] + (b[0] - a[0]) * t)}, ${Math.round(a[1] + (b[1] - a[1]) * t)}, ${Math.round(a[2] + (b[2] - a[2]) * t)})`;
}

export interface EclipseLook {
  p: number;
  /** Track and thumb: 0 champagne, 1 charcoal bronze; `lo` is the light skin's own opacity. */
  d: number;
  lo: number;
  /** Totality, wide (the glow behind the switch) and narrow (the corona). */
  t: number;
  tc: number;
  rays: number;
  /** The dark disc's opacity, and where it is in the icon's units (the sun is 15 units in radius). */
  occ: number;
  ox: number;
  oy: number;
  /** The moon's glow, and the ghost moon and ghost sun on the empty side of the track. */
  mg: number;
  gm: number;
  gs: number;
  body: string;
  ray: string;
  /** How dark the veils over the page are: 1 at totality, where the theme is swapped unseen. */
  veil: number;
}

export function eclipseLook(position: number): EclipseLook {
  const p = clamp01(position);
  const off = Math.abs(p - 0.5);
  const d = sstep(0.08, 0.62, p);
  const heat = sstep(0.2, 0.44, p); // the sun's last sliver glows amber as it is covered
  let ox: number;
  let oy: number;
  if (p <= 0.5) {
    // The disc comes in from the lower right, from behind the rim of the glass...
    const s = p / 0.5;
    ox = 84 * (1 - s);
    oy = 36 * (1 - s);
  } else {
    // ...covers the sun, then moves on a little and leaves a crescent.
    const s = (p - 0.5) / 0.5;
    const e = 1 - (1 - s) * (1 - s);
    ox = -8.5 * e;
    oy = -3.7 * e;
  }
  return {
    p,
    d,
    lo: 1 - d * d,
    t: 1 - sstep(0, 0.34, off),
    tc: 1 - sstep(0.02, 0.13, off),
    rays: 1 - sstep(0.26, 0.46, p),
    occ: sstep(0, 0.08, p) * (1 - sstep(0.58, 0.88, p)),
    ox,
    oy,
    mg: sstep(0.62, 1, p),
    gm: 1 - sstep(0, 0.4, p),
    gs: sstep(0.6, 1, p),
    body: p <= 0.5 ? mix(SUN, AMBER, heat) : mix(AMBER, MOON, sstep(0.5, 0.7, p)),
    ray: mix(SUN, AMBER, heat),
    veil: p <= 0.5 ? sstep(0, 0.5, p) : 1 - sstep(0.5, 0.9, p),
  };
}

/**
 * Timing of a tap (Sabih, Dec 16: no pausing in the middle): it eases in over the first fifth, moves at a constant
 * speed through the eclipse, and eases out over the last fifth. Never overshoots.
 */
export function eclipseEase(u: number): number {
  const x = clamp01(u);
  const vmax = 1 / (1 - RAMP);
  if (x < RAMP) return (vmax * x * x) / (2 * RAMP);
  if (x > 1 - RAMP) return 1 - (vmax * (1 - x) * (1 - x)) / (2 * RAMP);
  return vmax * (x - RAMP / 2);
}

/** After a drag is let go, or a tap part-way through: decelerate onto the side. */
function settleEase(u: number): number {
  const a = 1 - u;
  return 1 - a * a * a;
}

/**
 * A finger's movement along the track when the app is turned on the glass (⇅ Flip is 180°, staying upright is 90° or
 * 270°; DECISIONS.md #126, #142): the track's own x axis points along (cos, sin) of the turn.
 */
export function alongTrack(dx: number, dy: number, turnDeg: number): number {
  const a = (turnDeg * Math.PI) / 180;
  return dx * Math.cos(a) + dy * Math.sin(a);
}

const GHOST_SUN =
  '<svg class="eclipse-ghost eclipse-ghost-sun" viewBox="0 0 24 24" aria-hidden="true" focusable="false"><circle cx="12" cy="12" r="4.3" fill="currentColor"/><g stroke="currentColor" stroke-width="1.9" stroke-linecap="round"><path d="M12 2.6v2.2M12 19.2v2.2M2.6 12h2.2M19.2 12h2.2M5.35 5.35l1.56 1.56M17.09 17.09l1.56 1.56M5.35 18.65l1.56-1.56M17.09 6.91l1.56-1.56"/></g></svg>';
const GHOST_MOON =
  '<svg class="eclipse-ghost eclipse-ghost-moon" viewBox="0 0 24 24" aria-hidden="true" focusable="false"><path fill="currentColor" d="M20.6 14.3A8.7 8.7 0 0 1 9.7 3.4 8.7 8.7 0 1 0 20.6 14.3Z"/></svg>';

function iconMarkup(): string {
  let rays = '';
  for (let i = 0; i < 8; i++) {
    const a = (i * Math.PI) / 4;
    const c = Math.cos(a);
    const s = Math.sin(a);
    rays += `<line x1="${(c * 21.5).toFixed(2)}" y1="${(s * 21.5).toFixed(2)}" x2="${(c * 28).toFixed(2)}" y2="${(s * 28).toFixed(2)}"/>`;
  }
  return (
    '<svg class="eclipse-icon" viewBox="-50 -50 100 100" aria-hidden="true" focusable="false"><defs>' +
    '<mask id="eclipse-bite" maskUnits="userSpaceOnUse" x="-50" y="-50" width="100" height="100"><rect x="-50" y="-50" width="100" height="100" fill="#fff"/><circle class="eclipse-bite" r="16.5" fill="#000"/></mask>' +
    '<filter id="eclipse-blur" x="-80%" y="-80%" width="260%" height="260%"><feGaussianBlur stdDeviation="2.4"/></filter></defs>' +
    `<g class="eclipse-rays" fill="none" stroke-width="4.6" stroke-linecap="round">${rays}</g>` +
    '<circle class="eclipse-body" r="15" mask="url(#eclipse-bite)"/>' +
    '<g class="eclipse-corona" fill="none"><circle r="18" stroke="#ff9a2e" stroke-width="5" filter="url(#eclipse-blur)"/><circle r="17.3" stroke="#ffc266" stroke-width="1.5"/><circle r="17.1" stroke="#fff1d0" stroke-width="0.55"/></g>' +
    '<circle class="eclipse-occ" r="16.5"/></svg>'
  );
}

export interface EclipseToggleOptions {
  theme: Theme;
  /** The theme to show now: called as the switch passes half-way, under the veil. */
  onTheme: (theme: Theme) => void;
  /** The person's choice, to remember. */
  onChoose: (theme: Theme) => void;
  /** How far the app is turned on the glass, in degrees (0 unless ⇅ Flip or staying upright applies). */
  turn?: () => number;
}

export interface EclipseToggle {
  el: HTMLButtonElement;
  /** Show a theme without it being the person's choice (the phone's setting changed; DECISIONS.md #145). */
  follow: (theme: Theme) => void;
  /** Covers everything under the header; goes last inside `.app`. */
  pageVeil: HTMLElement;
  /** Covers the header itself, under the switch; goes first inside the header. */
  headerVeil: HTMLElement;
  dispose: () => void;
}

export function eclipseToggle(opts: EclipseToggleOptions): EclipseToggle {
  const button = el('button', { class: 'eclipse', type: 'button', role: 'switch', 'aria-label': 'Dark mode', 'aria-checked': String(opts.theme === 'dark'), 'data-testid': 'theme-toggle' }) as HTMLButtonElement;
  const pill = el('span', { class: 'eclipse-pill' });
  pill.innerHTML =
    `<span class="eclipse-track"><span class="eclipse-skin eclipse-l"></span><span class="eclipse-skin eclipse-d"></span>${GHOST_SUN}${GHOST_MOON}</span>` +
    `<span class="eclipse-thumb"><span class="eclipse-skin eclipse-l"></span><span class="eclipse-skin eclipse-d"></span><span class="eclipse-lens"><span class="eclipse-halo"></span>${iconMarkup()}</span></span>`;
  button.appendChild(pill);
  const bite = pill.querySelector('.eclipse-bite');
  const occ = pill.querySelector('.eclipse-occ');
  const pageVeil = el('div', { class: 'eclipse-veil eclipse-veil-page', 'aria-hidden': 'true', hidden: true, 'data-testid': 'eclipse-veil' });
  const headerVeil = el('div', { class: 'eclipse-veil eclipse-veil-header', 'aria-hidden': 'true', hidden: true });

  const reduced = typeof matchMedia === 'function' ? matchMedia('(prefers-reduced-motion: reduce)') : null;
  let p = opts.theme === 'dark' ? 1 : 0;
  let target = p;
  let shownDark = p === 1;
  let raf = 0;
  let ignoreClickUntil = 0;

  const render = (next: number) => {
    p = clamp01(next);
    const L = eclipseLook(p);
    const st = button.style;
    st.setProperty('--p', L.p.toFixed(4));
    st.setProperty('--d', L.d.toFixed(4));
    st.setProperty('--lo', L.lo.toFixed(4));
    st.setProperty('--t', L.t.toFixed(4));
    st.setProperty('--tc', L.tc.toFixed(4));
    st.setProperty('--rays', L.rays.toFixed(4));
    st.setProperty('--occ', L.occ.toFixed(4));
    st.setProperty('--mg', L.mg.toFixed(4));
    st.setProperty('--gm', L.gm.toFixed(4));
    st.setProperty('--gs', L.gs.toFixed(4));
    st.setProperty('--icon-body', L.body);
    st.setProperty('--icon-ray', L.ray);
    for (const c of [bite, occ]) {
      c?.setAttribute('cx', L.ox.toFixed(2));
      c?.setAttribute('cy', L.oy.toFixed(2));
    }
    for (const veil of [pageVeil, headerVeil]) {
      veil.hidden = L.veil <= 0;
      veil.style.opacity = L.veil.toFixed(3);
    }
    // The header rises over the page's veil while the switch is between its ends (styles.css).
    document.documentElement.toggleAttribute('data-eclipse', p > 0 && p < 1);
    const dark = p >= 0.5;
    if (dark !== shownDark) {
      shownDark = dark;
      opts.onTheme(dark ? 'dark' : 'light');
    }
  };

  const animateTo = (to: number) => {
    cancelAnimationFrame(raf);
    const from = p;
    const dist = Math.abs(to - from);
    if (reduced?.matches || dist < 0.002) {
      render(to);
      return;
    }
    const full = dist > 0.97;
    const dur = full ? ECLIPSE_MS : Math.max(320, ECLIPSE_MS * 0.8 * dist);
    const ease = full ? eclipseEase : settleEase;
    let t0: number | null = null;
    const frame = (now: number) => {
      t0 ??= now;
      const u = Math.min(1, (now - t0) / dur);
      render(from + (to - from) * ease(u));
      if (u < 1) raf = requestAnimationFrame(frame);
    };
    raf = requestAnimationFrame(frame);
  };

  const choose = (dark: boolean) => {
    target = dark ? 1 : 0;
    button.setAttribute('aria-checked', String(dark));
    opts.onChoose(dark ? 'dark' : 'light');
    animateTo(target);
  };
  const toggle = () => choose(target !== 1);

  let drag: { id: number; x: number; y: number; p0: number; moved: boolean; along: number; travel: number } | null = null;
  const onDown = (ev: PointerEvent) => {
    if (ev.button) return;
    drag = { id: ev.pointerId, x: ev.clientX, y: ev.clientY, p0: p, moved: false, along: 0, travel: pill.offsetWidth * ECLIPSE_TRAVEL };
    try {
      button.setPointerCapture(ev.pointerId);
    } catch {
      /* a browser without pointer capture still gets the moves while the finger is on the switch */
    }
  };
  const onMove = (ev: PointerEvent) => {
    if (drag?.id !== ev.pointerId) return;
    let along = alongTrack(ev.clientX - drag.x, ev.clientY - drag.y, opts.turn?.() ?? 0);
    if (!drag.moved) {
      if (Math.abs(along) < 4) return;
      // From here it is a drag: start measuring from this point, from wherever the thumb is now.
      drag.moved = true;
      drag.x = ev.clientX;
      drag.y = ev.clientY;
      drag.p0 = p;
      along = 0;
      cancelAnimationFrame(raf);
      button.classList.add('dragging');
    }
    drag.along = along;
    if (!reduced?.matches && drag.travel > 0) render(drag.p0 + along / drag.travel);
  };
  const onEnd = (ev: PointerEvent) => {
    if (drag?.id !== ev.pointerId) return;
    const was = drag;
    drag = null;
    button.classList.remove('dragging');
    ignoreClickUntil = performance.now() + 500;
    if (!was.moved) {
      if (ev.type === 'pointerup') toggle();
      return;
    }
    // Let go: settle on the nearer side (with reduced motion nothing was scrubbed, so go the way it was pushed).
    choose(reduced?.matches ? was.along > 0 : p >= 0.5);
  };
  // Space and Enter arrive as a click on a button, and so do screen-reader activations.
  const onClick = () => {
    if (performance.now() >= ignoreClickUntil) toggle();
  };
  const onKey = (ev: KeyboardEvent) => {
    const dark = ev.key === 'ArrowRight' || ev.key === 'ArrowUp';
    const light = ev.key === 'ArrowLeft' || ev.key === 'ArrowDown';
    if (!dark && !light) return;
    ev.preventDefault();
    if ((dark ? 1 : 0) !== target) choose(dark);
  };
  button.addEventListener('pointerdown', onDown);
  button.addEventListener('pointermove', onMove);
  button.addEventListener('pointerup', onEnd);
  button.addEventListener('pointercancel', onEnd);
  button.addEventListener('click', onClick);
  button.addEventListener('keydown', onKey);
  render(p);

  return {
    el: button,
    follow: (theme: Theme) => {
      const dark = theme === 'dark';
      if ((dark ? 1 : 0) === target) return;
      target = dark ? 1 : 0;
      button.setAttribute('aria-checked', String(dark));
      animateTo(target);
    },
    pageVeil,
    headerVeil,
    dispose: () => {
      cancelAnimationFrame(raf);
      delete document.documentElement.dataset.eclipse;
    },
  };
}
