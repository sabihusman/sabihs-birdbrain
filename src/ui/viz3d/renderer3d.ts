import { VERTEX_FLOATS, type Frame3D, type Mat4, type VertexList } from './scene3d';

/**
 * Draws a scene3d frame with WebGL (DECISIONS.md #213), the iPhone app's `Renderer3D.swift` in GLSL: every line is a
 * soft glowing strip facing the camera (a bright core in a wider halo), every point a soft round light, all blended
 * additively on black so that crowded strands glow. WebGL 1, so it runs wherever the model's own WebGL does.
 */
const RIBBON_VS = `
attribute vec3 a; attribute vec3 b; attribute vec4 color; attribute vec4 params;
uniform mat4 vp; uniform vec2 viewport; uniform float scale;
varying vec4 vColor; varying vec2 vUv;
void main() {
  vec4 ca = vp * vec4(a, 1.0);
  vec4 cb = vp * vec4(b, 1.0);
  vec2 dir = (cb.xy / cb.w - ca.xy / ca.w) * viewport;
  float len = length(dir);
  dir = len > 1e-5 ? dir / len : vec2(1.0, 0.0);
  vec2 normal = vec2(-dir.y, dir.x);
  vec4 c = params.y < 0.5 ? ca : cb;
  // The strip is drawn three times its core's width: the rest is halo.
  float halfWidth = params.z * scale * 3.0;
  c.xy += normal * params.x * halfWidth / viewport * 2.0 * c.w;
  gl_Position = c;
  vColor = color;
  vUv = vec2(params.x, 0.0);
}`;
const RIBBON_FS = `
precision mediump float;
varying vec4 vColor; varying vec2 vUv;
void main() {
  float d = abs(vUv.x);
  float core = exp(-d * d * 28.0);
  float halo = exp(-d * d * 4.0) * (1.0 - d * d);
  gl_FragColor = vec4(vColor.rgb, vColor.a * (core + 0.16 * halo));
}`;
const SPRITE_VS = `
attribute vec3 a; attribute vec4 color; attribute vec4 params;
uniform mat4 vp; uniform vec2 viewport; uniform float scale;
varying vec4 vColor; varying vec2 vUv;
void main() {
  vec4 c = vp * vec4(a, 1.0);
  // Nearer lights look a little larger; the quad is three times the light's radius, for its halo.
  float radius = params.z * scale * 3.0 * clamp(5.6 / max(c.w, 0.5), 0.6, 1.8);
  c.xy += params.xy * radius / viewport * 2.0 * c.w;
  gl_Position = c;
  vColor = color;
  vUv = params.xy;
}`;
const SPRITE_FS = `
precision mediump float;
varying vec4 vColor; varying vec2 vUv;
void main() {
  float d2 = dot(vUv, vUv);
  float core = exp(-d2 * 30.0);
  float halo = exp(-d2 * 4.0) * clamp(1.0 - d2, 0.0, 1.0);
  gl_FragColor = vec4(vColor.rgb, vColor.a * (core + 0.22 * halo));
}`;

interface Program {
  program: WebGLProgram;
  vp: WebGLUniformLocation | null;
  viewport: WebGLUniformLocation | null;
  scale: WebGLUniformLocation | null;
  attributes: number[];
}

const ATTRIBUTES: ReadonlyArray<readonly [string, number]> = [['a', 3], ['b', 3], ['color', 4], ['params', 4]];

export class Renderer3D {
  private readonly ribbons: Program;
  private readonly sprites: Program;
  private readonly buffers: [WebGLBuffer, WebGLBuffer];
  private readonly sizes: [number, number] = [0, 0];

  private constructor(private readonly gl: WebGLRenderingContext) {
    this.ribbons = this.link(RIBBON_VS, RIBBON_FS);
    this.sprites = this.link(SPRITE_VS, SPRITE_FS);
    this.buffers = [gl.createBuffer()!, gl.createBuffer()!];
    gl.disable(gl.DEPTH_TEST);
    gl.enable(gl.BLEND);
    // Additive: overlaps add up to a glow.
    gl.blendFunc(gl.SRC_ALPHA, gl.ONE);
    gl.clearColor(0, 0, 0, 1);
  }

  /** null where the browser gives no WebGL (or the shaders do not compile): the caller keeps the line chart. */
  static create(canvas: HTMLCanvasElement): Renderer3D | null {
    try {
      const options: WebGLContextAttributes = { antialias: true, alpha: false, depth: false, stencil: false, powerPreference: 'low-power', preserveDrawingBuffer: false };
      const gl = (canvas.getContext('webgl', options) ?? canvas.getContext('experimental-webgl', options)) as WebGLRenderingContext | null;
      return gl ? new Renderer3D(gl) : null;
    } catch {
      return null;
    }
  }

  private link(vs: string, fs: string): Program {
    const gl = this.gl;
    const compile = (type: number, source: string) => {
      const shader = gl.createShader(type)!;
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(shader) ?? 'shader');
      return shader;
    };
    const program = gl.createProgram()!;
    gl.attachShader(program, compile(gl.VERTEX_SHADER, vs));
    gl.attachShader(program, compile(gl.FRAGMENT_SHADER, fs));
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(program) ?? 'program');
    return {
      program,
      vp: gl.getUniformLocation(program, 'vp'),
      viewport: gl.getUniformLocation(program, 'viewport'),
      scale: gl.getUniformLocation(program, 'scale'),
      attributes: ATTRIBUTES.map(([name]) => gl.getAttribLocation(program, name)),
    };
  }

  get lost(): boolean {
    return this.gl.isContextLost();
  }

  /** `width`, `height`: the canvas in device pixels; `scale`: device pixels per CSS pixel. */
  draw(frame: Frame3D, viewProjection: Mat4, width: number, height: number, scale: number): void {
    const gl = this.gl;
    gl.viewport(0, 0, width, height);
    gl.clear(gl.COLOR_BUFFER_BIT);
    this.pass(this.ribbons, frame.ribbons, 0, viewProjection, width, height, scale);
    this.pass(this.sprites, frame.sprites, 1, viewProjection, width, height, scale);
  }

  private pass(p: Program, list: VertexList, slot: 0 | 1, vp: Mat4, width: number, height: number, scale: number): void {
    if (list.length === 0) return;
    const gl = this.gl;
    gl.useProgram(p.program);
    gl.uniformMatrix4fv(p.vp, false, vp);
    gl.uniform2f(p.viewport, width, height);
    gl.uniform1f(p.scale, scale);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.buffers[slot]);
    const used = list.data.subarray(0, list.length);
    // The buffer is kept and refilled; it only grows.
    if (this.sizes[slot] < list.length) {
      gl.bufferData(gl.ARRAY_BUFFER, list.data, gl.DYNAMIC_DRAW);
      this.sizes[slot] = list.data.length;
    } else gl.bufferSubData(gl.ARRAY_BUFFER, 0, used);
    const stride = VERTEX_FLOATS * 4;
    let offset = 0;
    ATTRIBUTES.forEach(([, size], i) => {
      const at = p.attributes[i];
      if (at >= 0) {
        gl.enableVertexAttribArray(at);
        gl.vertexAttribPointer(at, size, gl.FLOAT, false, stride, offset);
      }
      offset += size * 4;
    });
    gl.drawArrays(gl.TRIANGLES, 0, list.count);
  }

  /** Gives the GPU's memory back at once (the view is leaving the page). */
  dispose(): void {
    this.gl.getExtension('WEBGL_lose_context')?.loseContext();
  }
}
