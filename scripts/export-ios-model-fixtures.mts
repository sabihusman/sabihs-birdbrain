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
 */
import * as fs from 'node:fs';
import * as path from 'node:path';
import { fileURLToPath } from 'node:url';
import * as tf from '@tensorflow/tfjs';
import { MelSpecLayerSimple, registerMelSpecLayer } from '../src/model/melspec-layer';
import { decodeWav, toMono } from '../src/audio/wav';
import { WINDOW_SAMPLES, SAMPLE_RATE } from '../src/model/constants';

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
    load: async () => {
      const dir = path.dirname(modelJsonPath);
      const json = JSON.parse(fs.readFileSync(modelJsonPath, 'utf8'));
      const manifest = json.weightsManifest as Array<{ paths: string[]; weights: tf.io.WeightsManifestEntry[] }>;
      const all = Buffer.concat(manifest.flatMap((g) => g.paths.map((p) => fs.readFileSync(path.join(dir, p)))));
      return {
        modelTopology: json.modelTopology,
        weightSpecs: manifest.flatMap((g) => g.weights),
        weightData: all.buffer.slice(all.byteOffset, all.byteOffset + all.byteLength),
        format: json.format,
        generatedBy: json.generatedBy,
        convertedBy: json.convertedBy,
        signature: json.signature,
      };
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

const top = Array.from(scores, (p, i) => [p, i] as const).sort((a, b) => b[0] - a[0]).slice(0, 3);
console.log(`sample: ${top.map(([p, i]) => `${i}=${p.toFixed(3)}`).join(', ')}; geo: ${GEO_PLACES.length} places`);
