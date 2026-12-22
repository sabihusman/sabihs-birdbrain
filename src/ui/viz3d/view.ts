import { el } from '../dom';
import { Renderer3D } from './renderer3d';
import { BANDS, bandEnergies, build, ease, FrameMeter, keepInside, MAX_BIRDS, newFrame, project, punch, respond, unclutter, viewProjection, type Bird3D } from './scene3d';

/** What the 3D view reads each frame. */
export interface Field3DSource {
  /** The spectrogram's newest column in dB (row 0 the highest frequency), or null before any sound. */
  columnDb(): ArrayLike<number> | null;
  /** The top of the spectrogram's colour window, in dBFS. */
  topDb(): number;
  /** The newest window's birds, most confident first: name, scientific name, confidence 0…1, colour 0…1. */
  birds(): Bird3D[];
}

export const FIELD3D_LABEL = '3D view of the live sound and BirdNET’s top birds';
/** A phone found too slow is not tried again this visit. */
export const FIELD3D_SLOW_KEY = 'birdbrain.viz3d.slow';

/**
 * The 3D view on Listen (DECISIONS.md #213), the iPhone app's `BirdField3DView`: in the confidence chart's place
 * under the spectrogram, with each bird's name and confidence above its box. Drag sideways to turn it, up and down
 * to tilt. `onSlow` is called once if this phone cannot draw it smoothly, and the caller puts the chart back.
 */
export class BirdField3D {
  readonly el: HTMLElement;
  private readonly canvas: HTMLCanvasElement;
  private readonly labelLayer: HTMLElement;
  private readonly renderer: Renderer3D | null;
  private readonly frame = newFrame();
  private readonly energies = new Float32Array(BANDS);
  private readonly target = new Float32Array(BANDS);
  private readonly shown = new Map<string, number>();
  private readonly labels = new Map<string, HTMLElement>();
  private readonly meter = new FrameMeter();
  private readonly still: boolean;
  private yaw = 0;
  private pitch = 0;
  private time = 0;
  private last: number | null = null;
  private drag: { id: number; x: number; y: number } | null = null;

  constructor(
    private readonly source: Field3DSource,
    private readonly onSlow: () => void,
  ) {
    this.canvas = el('canvas', { class: 'field3d-canvas', role: 'img', 'aria-label': FIELD3D_LABEL });
    this.labelLayer = el('div', { class: 'field3d-labels', 'aria-hidden': 'true' });
    this.el = el('div', { class: 'viz field3d', 'data-testid': 'field3d' }, this.canvas, this.labelLayer);
    this.renderer = Renderer3D.create(this.canvas);
    // "Reduce motion": the sound still moves the picture, the camera does not drift.
    this.still = typeof matchMedia === 'function' && matchMedia('(prefers-reduced-motion: reduce)').matches;
    this.el.addEventListener('pointerdown', (e) => {
      this.drag = { id: e.pointerId, x: e.clientX, y: e.clientY };
      this.el.setPointerCapture?.(e.pointerId);
    });
    this.el.addEventListener('pointermove', (e) => {
      if (!this.drag || e.pointerId !== this.drag.id) return;
      this.yaw += (e.clientX - this.drag.x) * 0.01;
      this.pitch = Math.max(-0.3, Math.min(0.9, this.pitch - (e.clientY - this.drag.y) * 0.005));
      this.drag = { id: e.pointerId, x: e.clientX, y: e.clientY };
    });
    for (const type of ['pointerup', 'pointercancel'] as const) this.el.addEventListener(type, () => (this.drag = null));
  }

  /** False where there is no WebGL: the caller keeps the chart. */
  get available(): boolean {
    return this.renderer !== null;
  }

  /** A new listen: the birds start again. */
  reset(): void {
    this.shown.clear();
    this.energies.fill(0);
  }

  /** One frame. `nowMs`: a steady clock (requestAnimationFrame's). `live`: sound is arriving, so speed is judged. */
  draw(nowMs: number, live: boolean): void {
    const r = this.renderer;
    if (!r || r.lost) return;
    const gap = this.last == null ? 0 : (nowMs - this.last) / 1000;
    this.last = nowMs;
    const dt = Math.min(0.1, gap);
    if (!this.still) this.time += dt;
    if (live && this.meter.frame(gap) === 'slow') {
      this.onSlow();
      return;
    }

    // The spectrum, following the sound closely: each note of a call flicks the points and lines.
    const column = this.source.columnDb();
    if (column) bandEnergies(column, this.source.topDb(), this.target);
    else this.target.fill(0);
    for (let i = 0; i < BANDS; i++) this.energies[i] = respond(this.energies[i], punch(this.target[i]), dt);

    // The birds: the newest window's top candidates, confidences gliding between windows.
    const birds: Bird3D[] = [];
    const keep = new Set<string>();
    for (const b of this.source.birds().slice(0, MAX_BIRDS)) {
      const before = this.shown.get(b.scientific) ?? 0;
      if (!(b.confidence >= 0.03 || before > 0.03)) continue;
      const confidence = ease(before, b.confidence, dt);
      this.shown.set(b.scientific, confidence);
      keep.add(b.scientific);
      birds.push({ ...b, confidence });
    }
    for (const key of [...this.shown.keys()]) if (!keep.has(key)) this.shown.delete(key);

    const width = this.canvas.clientWidth;
    const height = this.canvas.clientHeight;
    if (width === 0 || height === 0) return;
    const scale = Math.min(3, window.devicePixelRatio || 1);
    const pw = Math.round(width * scale);
    const ph = Math.round(height * scale);
    if (this.canvas.width !== pw || this.canvas.height !== ph) {
      this.canvas.width = pw;
      this.canvas.height = ph;
    }
    build(this.energies, birds, this.time, this.frame);
    const vp = viewProjection(width / height, this.time, this.yaw, this.pitch);
    r.draw(this.frame, vp, pw, ph, scale);
    this.placeLabels(vp, width, height);
  }

  /** "Redpoll 0.93" above each box, in the bird's colour, following it as the camera moves. */
  private placeLabels(vp: Float32Array, width: number, height: number): void {
    const used = new Set<string>();
    const wanted: Array<{ node: HTMLElement; x: number; y: number; width: number; height: number }> = [];
    for (const a of this.frame.anchors) {
      used.add(a.name);
      let node = this.labels.get(a.name);
      if (!node) {
        node = el('span', { class: 'field3d-label' });
        this.labelLayer.appendChild(node);
        this.labels.set(a.name, node);
      }
      const text = `${a.name} ${a.confidence.toFixed(2)}`;
      if (node.textContent !== text) node.textContent = text;
      // Lifted towards white so a dark species colour still reads on black.
      node.style.color = `rgb(${a.rgb.map((c) => Math.round((0.35 + 0.65 * c) * 255)).join(', ')})`;
      const p = project(a.position, vp);
      node.hidden = p === null;
      if (p) wanted.push({ node, x: p.x * width, y: p.y * height - 10, width: node.offsetWidth, height: node.offsetHeight });
    }
    // No label on top of another (birds come most confident first), none outside the picture.
    const inside = wanted.map((w) => ({ ...keepInside(w, w, { width, height }), width: w.width, height: w.height }));
    unclutter(inside).forEach((c, i) => {
      wanted[i].node.style.transform = `translate(${Math.round(c.x - wanted[i].width / 2)}px, ${Math.round(c.y - wanted[i].height / 2)}px)`;
    });
    for (const [name, node] of this.labels) {
      if (used.has(name)) continue;
      node.remove();
      this.labels.delete(name);
    }
  }

  dispose(): void {
    this.renderer?.dispose();
    this.el.remove();
  }
}
