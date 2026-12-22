/**
 * The web app's BirdNET V2.4 scores, for the iPhone app's model tests (DECISIONS.md #149): the TF.js models in
 * models/birdnet-v2.4 with the web app's own MelSpecLayerSimple, run in Node on the CPU backend as
 * scripts/validate-model.ts does.
 *
 *   npx tsx scripts/export-ios-model-fixtures.mts
 *
 * Writes into ios/Birdbrain/BirdbrainTests/Fixtures/:
 *   birdnet-sample.wav        the web app's 3 s sample clip (public/samples), the audio the iPhone test feeds in
 *   web-sample-scores.tsv     index and confidence of all 6,522 classes for that clip
 *   web-geo-scores.tsv        lat, lon, week and the location model's 6,522 confidences, one line per place
 * and for BirdNET+ V3.0 (DECISIONS.md #151; needs scripts/fetch-model-v3.sh first), through the web app's own V3Runner:
 *   web-v3-resampled.f32      the clip after resample48to32: 96,000 float32 samples, little-endian
 *   web-v3-sample-scores.tsv  index and confidence of all 11,725 classes for that clip
 *   web-v3-geo-scores.tsv     the same places, the location model's confidences in the audio model's class order
 *   web-v3-local.json         the Species tab's local list for the first place: the location model's best week per
 *                             class (48 weeks) at the 0.03 threshold (handleLocalSpecies, localIndices; #186)
 * and for the live visuals (src/ui/viz/, DECISIONS.md #164):
 *   viz.json                  the Inferno table, three spectrogram columns of the clip (dB per row), and the
 *                             adaptive range and waveform gain on a sequence of inputs
 * and for "Why this ID" (src/model/occlusion.ts, src/ui/viz/why-overlay.ts, DECISIONS.md #11, #89, #178):
 *   occlusion.json            mel band edges, the Coarse grid's regions, one masked window, and V3.0's whole
 *                             Coarse occlusion map of the clip for its top bird, with the shares and the outline
 */
import * as fs from 'node:fs';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';
import * as tf from '@tensorflow/tfjs';
import { MelSpecLayerSimple, registerMelSpecLayer } from '../src/model/melspec-layer';
import { decodeWav, toMono } from '../src/audio/wav';
import { WINDOW_SAMPLES, SAMPLE_RATE } from '../src/model/constants';
import { parseV3Labels } from '../src/model/labels';
import { V3Runner } from '../src/model/v3-runner';
import { resample48to32 } from '../src/audio/resample-32k';
import { localIndices, maxOverWeeks } from '../src/species/local';
import { GEO_FILTER_THRESHOLD } from '../src/model/constants';
import { FFT, hannWindow } from '../src/audio/fft';
import { INFERNO } from '../src/ui/viz/colormap';
import { SPEC_FFT, SPEC_MAG_SCALE, SPEC_MAX_BIN } from '../src/ui/viz/static-spectrogram';
import { AdaptiveDbRange, columnDb, gainForPeak, PeakFollower } from '../src/ui/viz/autoscale';
import { analysisStft, melBandEdges, occludeAudio, OCCLUSION_GRIDS, regionFor } from '../src/model/occlusion';
import { whyOutlineEdges, whyShares, whyVeilAlpha } from '../src/ui/viz/why-overlay';
import { whyExplanationText } from '../src/ui/why-text';
import { estimateText } from '../src/ui/why-plan';

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const modelDir = path.join(root, 'models/birdnet-v2.4');
const out = path.join(root, 'ios/Birdbrain/BirdbrainTests/Fixtures');
const samplePath = path.join(root, 'public/samples/birdnet-sample.wav');

/** The places the iPhone test asks the location model about (Ithaca in May and all year, Berlin in October). */
export const GEO_PLACES: Array<[number, number, number]> = [
  [42.44, -76.5, 20],
  [42.44, -76.5, -1],
  [52.5, 13.4, 42],
];

function fileHandler(modelJsonPath: string): tf.io.IOHandler {
  return {
    load: () => {
      const dir = path.dirname(modelJsonPath);
      const json = JSON.parse(fs.readFileSync(modelJsonPath, 'utf8'));
      const manifest = json.weightsManifest as Array<{ paths: string[]; weights: tf.io.WeightsManifestEntry[] }>;
      const all = Buffer.concat(manifest.flatMap((g) => g.paths.map((p) => fs.readFileSync(path.join(dir, p)))));
      return Promise.resolve({
        modelTopology: json.modelTopology,
        weightSpecs: manifest.flatMap((g) => g.weights),
        weightData: all.buffer.slice(all.byteOffset, all.byteOffset + all.byteLength),
        format: json.format,
        generatedBy: json.generatedBy,
        convertedBy: json.convertedBy,
        signature: json.signature,
      });
    },
  };
}

await tf.setBackend('cpu');
await tf.ready();
MelSpecLayerSimple.spectrumMode = 'real';
registerMelSpecLayer();
fs.mkdirSync(out, { recursive: true });

const wav = decodeWav(fs.readFileSync(samplePath).buffer as ArrayBuffer);
if (wav.sampleRate !== SAMPLE_RATE) throw new Error(`sample clip is ${wav.sampleRate} Hz, expected ${SAMPLE_RATE}`);
const mono = toMono(wav.channels).subarray(0, WINDOW_SAMPLES);
const audioModel = await tf.loadLayersModel(fileHandler(path.join(modelDir, 'model.json')));
const scores = (await (audioModel.predict(tf.tensor2d(mono, [1, WINDOW_SAMPLES])) as tf.Tensor).data()) as Float32Array;
fs.copyFileSync(samplePath, path.join(out, 'birdnet-sample.wav'));
fs.writeFileSync(
  path.join(out, 'web-sample-scores.tsv'),
  ['# index\tconfidence (web app, TF.js CPU, birdnet-sample.wav)', ...Array.from(scores, (p, i) => `${i}\t${p}`)].join('\n') + '\n',
);

const geoModel = await tf.loadGraphModel(fileHandler(path.join(modelDir, 'mdata', 'model.json')));
const geoLines = ['# lat\tlon\tweek\tconfidences (6,522, comma-separated)'];
for (const [lat, lon, week] of GEO_PLACES) {
  const p = (await (geoModel.predict(tf.tensor2d([[lat, lon, week]])) as tf.Tensor).data()) as Float32Array;
  geoLines.push(`${lat}\t${lon}\t${week}\t${Array.from(p, (v) => Number(v.toPrecision(6))).join(',')}`);
}
fs.writeFileSync(path.join(out, 'web-geo-scores.tsv'), geoLines.join('\n') + '\n');

// BirdNET+ V3.0, as the web app's worker runs it (V3Runner: ONNX Runtime Web on WebAssembly).
const v3Dir = path.join(root, 'models/birdnet-v3.0');
const ortWasm = fs.readdirSync(v3Dir).find((f) => f.startsWith('ort-wasm-simd-threaded-') && f.endsWith('.wasm'));
if (!ortWasm) throw new Error('models/birdnet-v3.0 has no ONNX Runtime engine: run scripts/fetch-model-v3.sh');
const bytes = (f: string) => {
  const b = fs.readFileSync(path.join(v3Dir, f));
  return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) as ArrayBuffer;
};
const v3Labels = parseV3Labels(JSON.parse(fs.readFileSync(path.join(root, 'public/models/birdnet-v3.0/labels.json'), 'utf8')));
const v3 = await V3Runner.create({ wasm: bytes(ortWasm), audioModel: bytes('audio.onnx'), geoModel: bytes('geo.onnx') }, v3Labels);
const resampled = resample48to32(mono);
fs.writeFileSync(path.join(out, 'web-v3-resampled.f32'), Buffer.from(resampled.buffer, resampled.byteOffset, resampled.byteLength));
const v3Scores = await v3.acoustic(mono);
fs.writeFileSync(
  path.join(out, 'web-v3-sample-scores.tsv'),
  ['# index\tconfidence (web app, BirdNET+ V3.0, ONNX Runtime Web, birdnet-sample.wav)', ...Array.from(v3Scores, (p, i) => `${i}\t${p}`)].join('\n') + '\n',
);
const v3Geo = await v3.geoRows(GEO_PLACES);
fs.writeFileSync(
  path.join(out, 'web-v3-geo-scores.tsv'),
  ['# lat\tlon\tweek\tconfidences in the audio model\'s order (11,725, comma-separated)',
    ...GEO_PLACES.map(([lat, lon, week], i) => `${lat}\t${lon}\t${week}\t${Array.from(v3Geo[i], (v) => Number(v.toPrecision(6))).join(',')}`)].join('\n') + '\n',
);
{
  const [lat, lon] = GEO_PLACES[0];
  const weeks = Array.from({ length: 48 }, (_, w) => [lat, lon, w + 1] as const);
  const perWeek = await v3.geoRows(weeks);
  const flat = new Float32Array(perWeek.length * v3Labels.species.length);
  perWeek.forEach((p, i) => flat.set(p, i * v3Labels.species.length));
  const max = maxOverWeeks(flat, 48, v3Labels.species.length);
  const local = [...localIndices(max, GEO_FILTER_THRESHOLD)].sort((a, b) => a - b);
  fs.writeFileSync(path.join(out, 'web-v3-local.json'), JSON.stringify({ lat, lon, threshold: GEO_FILTER_THRESHOLD, local }) + '\n');
  console.log(`V3.0 local list at ${lat}, ${lon}: ${local.length} classes`);
}
const v3Top = Array.from(v3Scores, (p, i) => [p, i] as const).sort((a, b) => b[0] - a[0]).slice(0, 3);
const v3TopText = v3Top.map(([p, i]) => v3Labels.species[i].common + '=' + p.toFixed(3)).join(', ');
console.log(`V3.0 sample: ${v3TopText}`);

// The live visuals' maths on the same clip.
const fft = new FFT(SPEC_FFT);
const hann = hannWindow(SPEC_FFT);
const columns = [0, 960, 48_000].map((offset) => {
  const re = new Float64Array(SPEC_FFT);
  const im = new Float64Array(SPEC_FFT);
  for (let i = 0; i < SPEC_FFT; i++) re[i] = mono[offset + i] * hann[i];
  fft.forward(re, im);
  return { offset, db: Array.from(columnDb(re, im, 256, SPEC_MAX_BIN, SPEC_MAG_SCALE)) };
});
const range = new AdaptiveDbRange();
const rangeSteps = [-90, -40, -45, -20, -60, -60, -60].map((d) => ({ input: d, top: range.update(d), index: range.index(-50) }));
const follower = new PeakFollower(0.92);
const gainSteps = [0.02, 0.01, 0.004, 0.5, 0, 0.0001].map((p) => ({ input: p, peak: follower.update(p), gain: gainForPeak(follower.current) }));
fs.writeFileSync(path.join(out, 'viz.json'), JSON.stringify({ maxBin: SPEC_MAX_BIN, inferno: Array.from(INFERNO), columns, rangeSteps, gainSteps }) + '\n');

// "Why this ID": the worker's handleOcclusion, step by step, on the same clip with V3.0 (Coarse grid).
{
  const { timeSteps, freqBands } = OCCLUSION_GRIDS.coarse;
  const s = analysisStft(mono);
  const bandEdges = melBandEdges(freqBands, 15000);
  const regions = [];
  for (let t = 0; t < timeSteps; t++) for (let f = 0; f < freqBands; f++) regions.push(regionFor(s, SAMPLE_RATE, t, timeSteps, bandEdges, f));
  const probe = [0, 1, 100, 1000, 30_000, 70_000, 100_000, 143_871, 143_872, 143_999];
  const maskedCell = { t: 2, f: 1 };
  const masked = occludeAudio(mono, s, regionFor(s, SAMPLE_RATE, maskedCell.t, timeSteps, bandEdges, maskedCell.f));
  const untouched = occludeAudio(mono, s, { frameLo: 0, frameHi: 0, binLo: 0, binHi: 0 });
  const rms = (x: Float32Array) => Math.sqrt(x.reduce((a, v) => a + v * v, 0) / x.length);
  const target = v3Top[0][1];
  const baseline = v3Scores[target];
  const map: number[] = [];
  for (let t = 0; t < timeSteps; t++) {
    for (let f = 0; f < freqBands; f++) {
      const p = (await v3.acoustic(occludeAudio(mono, s, regionFor(s, SAMPLE_RATE, t, timeSteps, bandEdges, f))))[target];
      map.push(baseline - p);
    }
  }
  const shares = whyShares(map);
  const maxDrop = Math.max(...map);
  fs.writeFileSync(
    path.join(out, 'occlusion.json'),
    JSON.stringify({
      frames: s.frames,
      bins: s.bins,
      bandEdges: { 4: melBandEdges(4, 15000), 6: melBandEdges(6, 15000), 8: melBandEdges(8, 15000) },
      timeSteps,
      freqBands,
      regions,
      maskedCell,
      probe,
      masked: probe.map((i) => masked[i]),
      maskedRms: rms(masked),
      untouched: probe.map((i) => untouched[i]),
      target,
      common: v3Labels.species[target].common,
      baseline,
      map,
      shares: Array.from(shares),
      veil: Array.from(shares, (x) => whyVeilAlpha(x)),
      edges: whyOutlineEdges(shares, timeSteps, freqBands),
      explanation: whyExplanationText(v3Labels.species[target].common, baseline, maxDrop, 75.5, timeSteps, freqBands),
      estimates: [[25, null], [25, 100], [49, 1500], [97, 1500], [25, 4000]].map(([n, ms]) => ({ passes: n, perPassMs: ms, text: estimateText(n as number, ms) })),
    }) + '\n',
  );
  console.log(`occlusion: ${v3Labels.species[target].common} ${baseline.toFixed(3)}, biggest drop ${maxDrop.toFixed(3)}`);
}

const top = Array.from(scores, (p, i) => [p, i] as const).sort((a, b) => b[0] - a[0]).slice(0, 3);
const topText = top.map(([p, i]) => i + '=' + p.toFixed(3)).join(', ');
console.log(`sample: ${topText}; geo: ${GEO_PLACES.length} places`);
