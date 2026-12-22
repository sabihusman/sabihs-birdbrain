import { hashString } from '../../species/colors';

/**
 * The 3D view's scene (DECISIONS.md #213), a port of the iPhone app's `Viz3D/Scene3D.swift` (#165, #170), built fresh
 * every frame from live data: part truth, part art.
 *
 * Truth: each box is one of BirdNET's top candidates in its own colour, sized and lit by its confidence (smoothed
 * between windows), labelled with its name and confidence; every point is one band of the live spectrum (64 bands,
 * 0 Hz at the bottom to 15 kHz at the top), pushed outwards and brightened by its energy.
 * Art: where the bands sit (a golden-angle spiral), the web between them, the lines fanning from bands to birds, the
 * grid, the glow, and the slow drift of the camera.
 */
export const BANDS = 64;
export const MAX_BIRDS = 5;
/** Floats per vertex: a (3), b (3), colour (4), params (4). The layout is the shader's. */
export const VERTEX_FLOATS = 14;
const VERTS = 6;

export type Vec3 = readonly [number, number, number];
export type Rgba = readonly [number, number, number, number];
/** A 4×4 matrix, column-major (WebGL's order). */
export type Mat4 = Float32Array;

export interface Bird3D {
  name: string;
  scientific: string;
  confidence: number;
  rgb: Vec3;
}

export interface Anchor3D {
  name: string;
  confidence: number;
  /** Where the label goes: just above the box. */
  position: Vec3;
  rgb: Vec3;
}

/** Vertices that grow as needed and are reused frame after frame. */
export class VertexList {
  data = new Float32Array(VERTEX_FLOATS * VERTS * 256);
  /** Floats in use. */
  length = 0;

  get count(): number {
    return this.length / VERTEX_FLOATS;
  }

  clear(): void {
    this.length = 0;
  }

  push(a: Vec3, b: Vec3, c: Rgba, p0: number, p1: number, p2: number, p3: number): void {
    if (this.length + VERTEX_FLOATS > this.data.length) {
      const grown = new Float32Array(this.data.length * 2);
      grown.set(this.data);
      this.data = grown;
    }
    const d = this.data;
    let o = this.length;
    d[o++] = a[0];
    d[o++] = a[1];
    d[o++] = a[2];
    d[o++] = b[0];
    d[o++] = b[1];
    d[o++] = b[2];
    d[o++] = c[0];
    d[o++] = c[1];
    d[o++] = c[2];
    d[o++] = c[3];
    d[o++] = p0;
    d[o++] = p1;
    d[o++] = p2;
    d[o++] = p3;
    this.length = o;
  }
}

export interface Frame3D {
  ribbons: VertexList;
  sprites: VertexList;
  anchors: Anchor3D[];
}

export function newFrame(): Frame3D {
  return { ribbons: new VertexList(), sprites: new VertexList(), anchors: [] };
}

// Truth -----------------------------------------------------------------------

/**
 * Spectrogram rows (row 0 the highest frequency, in dB) → 64 band energies 0…1, low frequencies first, against the
 * same 60 dB window the spectrogram shows.
 */
export function bandEnergies(columnDb: ArrayLike<number>, topDb: number, out: Float32Array = new Float32Array(BANDS)): Float32Array {
  if (columnDb.length < BANDS) return out.fill(0);
  const per = Math.floor(columnDb.length / BANDS);
  for (let b = 0; b < BANDS; b++) {
    let db = -200;
    for (let r = columnDb.length - (b + 1) * per; r < columnDb.length - b * per; r++) if (columnDb[r] > db) db = columnDb[r];
    out[b] = Math.max(0, Math.min(1, (db - (topDb - 60)) / 60));
  }
  return out;
}

/** Smooths confidences towards each window's values, so boxes glide instead of jumping every window. */
export function ease(current: number, target: number, dt: number, seconds = 0.35): number {
  return current + (target - current) * Math.min(1, dt / seconds);
}

/** Makes calls stand out from the background: quiet bands sink, loud ones stay loud. */
export function punch(e: number): number {
  return e * e * (3 - 2 * e);
}

/** A band following the sound: up within about 25 ms, down within about 110 ms, the same at any frame rate. */
export function respond(current: number, target: number, dt: number): number {
  const seconds = target > current ? 0.025 : 0.11;
  return current + (target - current) * (1 - Math.exp(-dt / seconds));
}

// Shape -----------------------------------------------------------------------

/** Where band `i` sits: a spiral up the frequency axis, pushed out by its energy. */
export function bandPosition(i: number, energy: number, time: number): Vec3 {
  const golden = 2.399963;
  const t = i / (BANDS - 1);
  const angle = i * golden + time * 0.05;
  const radius = 0.3 + 0.65 * energy + 0.08 * Math.sin(i * 0.7 + time * 0.3);
  return [radius * Math.cos(angle), -1 + 2 * t, radius * Math.sin(angle)];
}

/** Where a bird's box sits: its own direction from a hash of its name, on a ring outside the cloud; surer birds float higher. */
export function birdPosition(scientific: string, confidence: number, time: number): Vec3 {
  const angle = ((hashString(scientific) % 3600) / 3600) * 2 * Math.PI + time * 0.02;
  const radius = 1.5;
  return [radius * Math.cos(angle), -0.4 + 1.2 * confidence, radius * Math.sin(angle)];
}

/** Half the side of a bird's box. */
export function boxHalf(confidence: number): number {
  return 0.05 + 0.13 * confidence;
}

// Drawing ---------------------------------------------------------------------

const RIBBON_CORNERS: ReadonlyArray<readonly [number, number]> = [[-1, 0], [1, 0], [-1, 1], [1, 0], [1, 1], [-1, 1]];
const SPRITE_CORNERS: ReadonlyArray<readonly [number, number]> = [[-1, -1], [1, -1], [-1, 1], [1, -1], [1, 1], [-1, 1]];
const BOX_EDGES: ReadonlyArray<readonly [number, number]> = [[0, 1], [2, 3], [4, 5], [6, 7], [0, 2], [1, 3], [4, 6], [5, 7], [0, 4], [1, 5], [2, 6], [3, 7]];

/** A glowing strip from `a` to `b` (`params`: side ±1, end 0/1, half-width in CSS pixels). */
export function ribbon(out: VertexList, a: Vec3, b: Vec3, c0: Rgba, c1: Rgba, width: number): void {
  for (const [side, end] of RIBBON_CORNERS) out.push(a, b, end === 0 ? c0 : c1, side, end, width, -1);
}

/** A soft round light at `p` (`params`: corner x, y ±1, radius in CSS pixels). */
export function sprite(out: VertexList, p: Vec3, color: Rgba, radius: number): void {
  for (const [x, y] of SPRITE_CORNERS) out.push(p, p, color, x, y, radius, 0);
}

export function build(energies: ArrayLike<number>, birds: readonly Bird3D[], time: number, f: Frame3D = newFrame()): Frame3D {
  f.ribbons.clear();
  f.sprites.clear();
  f.anchors = [];
  // The faint 3D grid: a floor and a back wall.
  const g: Rgba = [1, 1, 1, 0.05];
  for (let k = -4; k <= 4; k++) {
    const x = k * 0.5;
    ribbon(f.ribbons, [x, -1.2, -2], [x, -1.2, 2], g, g, 0.6);
    ribbon(f.ribbons, [-2, -1.2, x], [2, -1.2, x], g, g, 0.6);
    ribbon(f.ribbons, [x, -1.2, -2], [x, 1.6, -2], g, g, 0.6);
  }
  const positions: Vec3[] = [];
  for (let i = 0; i < BANDS; i++) positions.push(bandPosition(i, energies[i], time));
  for (let i = 0; i < BANDS; i++) {
    const e = energies[i];
    // Loud bands glow warm, bright and large; quiet ones are faint and cool.
    sprite(f.sprites, positions[i], [0.75 + 0.25 * e, 0.55 + 0.3 * e, 0.85, 0.25 + 0.75 * e], 1.4 + 2.6 * e);
  }
  // The spectrum's own web: each band joined to its neighbour and to three fixed others, lit by their energy.
  for (let i = 0; i < BANDS; i++) {
    for (const j of [i + 1, (i * 7 + 3) % BANDS, (i * 13 + 5) % BANDS, (i * 29 + 11) % BANDS]) {
      if (j >= BANDS || j === i) continue;
      const e = Math.min(energies[i], energies[j]);
      const c: Rgba = [0.95, 0.3, 0.5, 0.05 + 0.5 * e];
      ribbon(f.ribbons, positions[i], positions[j], c, c, 0.5 + 0.5 * e);
    }
  }
  for (const b of birds.slice(0, MAX_BIRDS)) {
    const at = birdPosition(b.scientific, b.confidence, time);
    const h = boxHalf(b.confidence);
    f.anchors.push({ name: b.name, confidence: b.confidence, position: [at[0], at[1] + h, at[2]], rgb: b.rgb });
    // Lines from every band with some energy to the bird: pink-red at the band end, the bird's colour at its end.
    for (let i = 0; i < BANDS; i++) {
      if (!(energies[i] > 0.1)) continue;
      const a = Math.min(1, energies[i] * b.confidence * 1.6);
      ribbon(f.ribbons, positions[i], at, [1, 0.2, 0.4, a * 0.8], [b.rgb[0], b.rgb[1], b.rgb[2], a], 0.5 + 0.7 * a);
    }
    // The box: a wireframe cube sized by confidence, a small light at its heart.
    const c: Rgba = [b.rgb[0], b.rgb[1], b.rgb[2], 0.5 + 0.5 * b.confidence];
    const corners: Vec3[] = [];
    for (let k = 0; k < 8; k++) corners.push([at[0] + (k & 1 ? h : -h), at[1] + (k & 2 ? h : -h), at[2] + (k & 4 ? h : -h)]);
    for (const [a, z] of BOX_EDGES) ribbon(f.ribbons, corners[a], corners[z], c, c, 0.9);
    sprite(f.sprites, at, [b.rgb[0], b.rgb[1], b.rgb[2], 0.4 + 0.5 * b.confidence], 2 + 3 * b.confidence);
  }
  return f;
}

// Camera ----------------------------------------------------------------------

/** Depth −1…1 (WebGL's clip space; the iPhone's Metal uses 0…1, which changes only the depth row). */
export function perspective(fovY: number, aspect: number, near: number, far: number): Mat4 {
  const y = 1 / Math.tan(fovY / 2);
  const x = y / aspect;
  const m = new Float32Array(16);
  m[0] = x;
  m[5] = y;
  m[10] = (far + near) / (near - far);
  m[11] = -1;
  m[14] = (2 * far * near) / (near - far);
  return m;
}

export function lookAt(eye: Vec3, center: Vec3, up: Vec3): Mat4 {
  const norm = (v: number[]) => {
    const l = Math.hypot(v[0], v[1], v[2]) || 1;
    return [v[0] / l, v[1] / l, v[2] / l];
  };
  const cross = (a: number[], b: readonly number[]) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
  const dot = (a: readonly number[], b: readonly number[]) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  const f = norm([center[0] - eye[0], center[1] - eye[1], center[2] - eye[2]]);
  const s = norm(cross(f, up));
  const u = cross(s, f);
  return new Float32Array([s[0], u[0], -f[0], 0, s[1], u[1], -f[1], 0, s[2], u[2], -f[2], 0, -dot(s, eye), -dot(u, eye), dot(f, eye), 1]);
}

export function multiply(a: Mat4, b: Mat4): Mat4 {
  const out = new Float32Array(16);
  for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) out[c * 4 + r] = a[r] * b[c * 4] + a[4 + r] * b[c * 4 + 1] + a[8 + r] * b[c * 4 + 2] + a[12 + r] * b[c * 4 + 3];
  return out;
}

/**
 * The camera drifting round the scene (`yaw` adds the finger's turn), as one matrix: far enough back that every
 * bird's box stays in view from every side (a narrow view moves it further back).
 */
export function viewProjection(aspect: number, time: number, yaw: number, pitch: number): Mat4 {
  const angle = time * 0.12 + yaw;
  const elevation = 0.35 + pitch;
  const distance = 5.4 * Math.max(1, 1 / aspect);
  const eye: Vec3 = [distance * Math.cos(angle) * Math.cos(elevation), distance * Math.sin(elevation), distance * Math.sin(angle) * Math.cos(elevation)];
  return multiply(perspective(0.75, aspect, 0.1, 40), lookAt(eye, [0, 0.1, 0], [0, 1, 0]));
}

/** A point in the scene → view coordinates (0…1, top-left origin), or null behind the camera: for the labels. */
export function project(p: Vec3, vp: Mat4): { x: number; y: number } | null {
  const x = vp[0] * p[0] + vp[4] * p[1] + vp[8] * p[2] + vp[12];
  const y = vp[1] * p[0] + vp[5] * p[1] + vp[9] * p[2] + vp[13];
  const w = vp[3] * p[0] + vp[7] * p[1] + vp[11] * p[2] + vp[15];
  if (!(w > 0.01)) return null;
  return { x: (x / w + 1) / 2, y: (1 - y / w) / 2 };
}

// Labels ----------------------------------------------------------------------

export interface LabelBox {
  x: number;
  y: number;
  width: number;
  height: number;
}

/** Label boxes (centre, size) nudged down past any earlier one they would overlap, most confident first. Returns centres. */
export function unclutter(labels: readonly LabelBox[]): Array<{ x: number; y: number }> {
  const placed: Array<{ left: number; top: number; right: number; bottom: number }> = [];
  return labels.map((l) => {
    const r = { left: l.x - l.width / 2, top: l.y - l.height / 2, right: l.x + l.width / 2, bottom: l.y + l.height / 2 };
    for (;;) {
      const hit = placed.find((p) => p.left - 2 < r.right && p.right + 2 > r.left && p.top - 1 < r.bottom && p.bottom + 1 > r.top);
      if (!hit) break;
      r.top = hit.bottom + 2;
      r.bottom = r.top + l.height;
    }
    placed.push(r);
    return { x: (r.left + r.right) / 2, y: (r.top + r.bottom) / 2 };
  });
}

/** A label's centre moved the least that keeps the whole label inside the view. */
export function keepInside(center: { x: number; y: number }, size: { width: number; height: number }, view: { width: number; height: number }, margin = 4): { x: number; y: number } {
  const lowX = size.width / 2 + margin;
  const lowY = size.height / 2 + margin;
  return {
    x: Math.min(Math.max(center.x, lowX), Math.max(lowX, view.width - size.width / 2 - margin)),
    y: Math.min(Math.max(center.y, lowY), Math.max(lowY, view.height - size.height / 2 - margin)),
  };
}

// Speed -----------------------------------------------------------------------

/**
 * The speed check (DECISIONS.md #213): the 3D view is extra, and a phone that cannot draw it smoothly is better off
 * with the line chart. After a warm-up, the middle frame time of the next `sample` frames decides, once.
 */
export class FrameMeter {
  private seen = 0;
  private times: number[] = [];
  /** null until decided. */
  verdict: 'ok' | 'slow' | null = null;

  constructor(
    private readonly warmUp = 30,
    private readonly sample = 90,
    /** Slower than this many frames a second in the middle of the sample is "slow". */
    private readonly minFps = 24,
  ) {}

  /** `dt`: seconds since the last frame. A gap of a quarter second or more is a pause (tab hidden), not a frame. */
  frame(dt: number): 'ok' | 'slow' | null {
    if (this.verdict || !(dt > 0) || dt >= 0.25) return this.verdict;
    if (this.seen++ < this.warmUp) return null;
    this.times.push(dt);
    if (this.times.length < this.sample) return null;
    const middle = this.times.slice().sort((a, b) => a - b)[Math.floor(this.times.length / 2)];
    this.verdict = middle > 1 / this.minFps ? 'slow' : 'ok';
    return this.verdict;
  }
}
