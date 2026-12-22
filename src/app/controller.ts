import { AudioEngine, describeMicError, type EngineState, type StartError } from '../audio/engine';
import { Recorder } from '../audio/recorder';
import { ConditionsMeter, type ConditionsAssessment } from '../audio/conditions';
import { renderLowCut } from '../audio/highpass';
import type { VoiceProcessingReport } from '../audio/mic-constraints';
import { SampleRing } from '../audio/ring-buffer';
import { CLIP_MAX_SECONDS, clipRange, saveClipIfBetter, shouldReplaceClip, windowsInClip, type ClipCandidate, type TimedWindow } from '../species/clips';
import { decodeWav, encodeWav, toMono } from '../audio/wav';
import { resampleLinear } from '../audio/resample';
import { ACOUSTIC_MODEL_FILE, LABELS_JSON, MODEL_CACHE_NAME, MODEL_TOTAL_BYTES, SAMPLE_RATE, WINDOW_SAMPLES, WINDOW_SECONDS } from '../model/constants';
import { MODEL_BASE_URL, MODEL_DOWNLOAD_ERROR } from '../model/model-source';
import { BrowserUnsupportedError, checkBrowserSupport, describeModelFailure } from './browser-support';
import { lookupOnly, parseLabels, parseV3Labels, type Species } from '../model/labels';
import { V3_AUDIO_FILE, V3_BASE_URL, V3_CACHE_NAME, V3_LABELS_JSON, V3_NAMES_JSON, V3_TOTAL_BYTES, type ModelId } from '../model/v3';
import { buildNameView, canonicalName, IDENTITY_VIEW, setCommonNames, setNameView } from '../species/names';
import { selectDetections, type Score } from '../model/postprocess';
import { InferenceClient, type ModelStatus } from '../model/worker-client';
import { Emitter } from '../shared/emitter';
import { getClipMeta, newId, putRecording, recordDetections } from '../storage/db';
import type { ClipRecord, DetectionRecord, RecordingRecord, SpeciesSummary } from '../storage/types';
import { LocationManager, RECHECK_MS, type LocationState } from './location';
import { PositionWatch, positionStamp, type PositionStamp } from './position-watch';
import { shouldAutoSaveClip, type LastAutoClip } from './autoclip';
import { SettingsStore, type Settings } from './settings';
import { localIndices, LocalSpeciesCache } from '../species/local';
import type { KeyedHit } from '../species/recent';
import { isModelCached, markModelWanted, readStoredSignals, safeLocalStorage } from './first-visit';
import { askToKeepStorageOnce, PERSIST_REASON, persistOutcomeText } from '../storage/quota';

export interface WindowResult {
  windowId: number;
  /** Epoch ms at the start of the window. */
  time: number;
  /** Seconds since the session started, at the start of the window. */
  offsetSec: number;
  scores: Score[];
  detections: Score[];
  inferMs: number;
  geoApplied: boolean;
  /** Indices in `detections` that are there only because the user kept the bird against the location filter (DECISIONS.md #93). */
  soundOnly?: number[];
}

/**
 * A bird the sound model matched above the minimum this session but the location filter hid (DECISIONS.md #93):
 * its best window, where the phone was then, and whether the user kept it.
 */
export interface NotUsualBird {
  index: number;
  scientific: string;
  prob: number;
  time: number;
  where: PositionStamp;
  kept: boolean;
}

export interface SessionStats {
  listening: boolean;
  /** BirdAmp's pause (DECISIONS.md #110): the mic is released, the session and its clock are kept. */
  paused: boolean;
  startedAt: number | null;
  elapsedSec: number;
  windows: number;
  dropped: number;
  lastInferMs: number;
  contextSampleRate: number | null;
}

export interface RecordingState {
  recording: boolean;
  seconds: number;
}

export type WakeLockState = 'unsupported' | 'inactive' | 'active' | 'failed';
export type PipelineStage = 'mic' | 'resample' | 'window' | 'spectrogram' | 'network' | 'filter' | 'result';

export interface Notice {
  kind: 'info' | 'warn' | 'error';
  text: string;
}

interface ControllerEvents extends Record<string, unknown> {
  model: ModelStatus;
  engine: EngineState;
  chunk: Float32Array;
  level: number;
  'window-result': WindowResult;
  stats: SessionStats;
  recording: RecordingState;
  'recording-saved': RecordingRecord;
  wakelock: WakeLockState;
  location: LocationState;
  'geo-count': number;
  /** The local species list changed (position moved, model ready, or the range threshold changed). */
  'local-species': LocalSpeciesState;
  notice: Notice;
  stage: PipelineStage;
  'species-loaded': Species[];
  'detections-changed': undefined;
  /** Listening conditions from the raw microphone audio, about once a second. */
  conditions: ConditionsAssessment;
  /** Voice-processing settings the browser applied to the microphone track. */
  mic: VoiceProcessingReport;
  /** A species clip was saved or replaced. */
  'clip-saved': ClipRecord;
  /** The first-visit welcome layer is shown (true) or was dismissed (false). */
  welcome: boolean;
  /** Birds hidden by the location filter this session changed (one more seen, or one kept). */
  'not-usual': NotUsualBird[];
}

/** Seconds of raw live audio kept so a species clip can be centred on its detection window. */
const LIVE_RING_SECONDS = 24;

interface PendingLiveClip {
  candidate: ClipCandidate;
  /** Detection window start, in session samples. */
  offsetSamples: number;
}

/** How a saved detection window is named in Recordings (the auto-save setting, not the species ID clip). */
export const AUTO_SAVE_RECORDING_PREFIX = 'Detection window';

export interface ModelFailure {
  /** The browser cannot run the model at all (no download was started; "Try again" cannot help). */
  unsupported: boolean;
  /** Plain words for the Listen panel and the toast (src/app/browser-support.ts). */
  text: string;
  /** The technical reason, for the admin only (DECISIONS.md #135); never shown to members. */
  detail?: string;
}

export interface LocalSpeciesState {
  /** Species indices the geo model scores at or above the range threshold in any week; null when no position is known. */
  indices: Set<number> | null;
  /** Why the list is unavailable, when it is. */
  note: string | null;
}

/** The technical reason a model load failed, short: "RangeError: Out of memory", "…/audio.onnx 404". */
export function failureDetail(e: unknown): string {
  const text = e instanceof Error ? `${e.name}: ${e.message}` : String(e);
  return text.length > 200 ? `${text.slice(0, 199)}…` : text;
}

/** Orchestrates microphone capture, inference, persistence and device APIs. */
export class AppController extends Emitter<ControllerEvents> {
  readonly settings = new SettingsStore();
  readonly location: LocationManager;
  readonly inference = new InferenceClient();
  readonly engine: AudioEngine;
  species: Species[] = [];
  private speciesByName = new Map<string, Species>();
  /** The model that runs (DECISIONS.md #133): V2.4, or V3.0 for the admin. Set by main.ts from the setting and the account. */
  private model: ModelId = 'v2.4';
  /** A switch asked for while listening waits until listening stops. */
  private pendingModel: ModelId | null = null;
  /** V3.0's maps for the worker, from its labels.json. */
  private v3Maps: { geoIndex: Int32Array; soundClass: Uint8Array } | null = null;
  private labelsLoaded = false;
  private knowsBothModels = false;
  /** Counts switches, so a load the switch cut short is not reported as a failed download. */
  private modelSwitches = 0;
  private sessionId = newId();
  private sessionStartedAt: number | null = null;
  private windowCounter = 0;
  /** Listening time before the current stretch, so a paused session's clock carries on where it stopped. */
  private elapsedBefore = 0;
  /** When the current stretch of listening began; window times are counted from here (the engine restarts at 0). */
  private segmentStartedAt: number | null = null;
  private held = false;
  private stats: SessionStats = { listening: false, paused: false, startedAt: null, elapsedSec: 0, windows: 0, dropped: 0, lastInferMs: 0, contextSampleRate: null };
  private timer: number | null = null;
  private recorder: Recorder | null = null;
  private wakeLock: WakeLockSentinel | null = null;
  /** Each bird's last auto-saved clip this session: a new one only when more confident (DECISIONS.md #96). */
  private lastAutoClip = new Map<string, LastAutoClip>();
  private geoCount = 0;
  private modelReady = false;
  private modelFailure: ModelFailure | null = null;
  /** True while loading a model that is already saved on the phone: the Listen panel says so instead of "Downloading". */
  modelFromCache = false;
  private localCache = new LocalSpeciesCache();
  private locationTimer: ReturnType<typeof setInterval> | null = null;
  private micError: StartError | null = null;
  private localComputing: Promise<void> | null = null;
  /** Live position watch, running only while listening. */
  readonly positions: PositionWatch;
  private conditions = new ConditionsMeter(SAMPLE_RATE, (a) => this.emit('conditions', a));
  /** Raw (unfiltered) live audio for species clips; member feature, see setClipsEnabled. */
  private liveRing = new SampleRing(SAMPLE_RATE * LIVE_RING_SECONDS);
  private pendingClips = new Map<string, PendingLiveClip>();
  /** Per species, the live windows (session seconds) that detected it, for the clip's identifying-window list. */
  private liveWindows = new Map<string, TimedWindow[]>();
  private clipsEnabled = false;
  /** First visit: the Listen view shows the welcome layer and nothing downloads until "Start identifying" (DECISIONS.md #68). */
  private welcome = false;
  /** The in-flight model load, shared so a second caller never starts a second worker init. */
  private modelLoading: Promise<boolean> | null = null;
  /** Load the model in init(): only when this phone asked for it before (DECISIONS.md #69). */
  private autoLoadModel = false;

  constructor(readonly baseUrl: string) {
    super();
    this.location = new LocationManager(this.settings);
    // Two separate uses of location (DECISIONS.md #58): `location` is the coarse fix the
    // species filter needs, `positions` is the live watch a sighting is stamped from.
    this.positions = new PositionWatch();
    this.engine = new AudioEngine(`${baseUrl}worklet/capture-processor.js`, this.settings.get().overlapSeconds, this.settings.get().lowCut);
    this.inference.on('status', (s) => {
      this.modelReady = s.state === 'ready';
      this.emit('model', s);
    });
    this.inference.on('stage', (s) => this.emit('stage', s));
    this.engine.on('state', (s) => this.emit('engine', s));
    this.engine.on('chunk', (c) => this.onChunk(c));
    this.engine.on('level', (l) => this.emit('level', l));
    this.engine.on('window', (w) => void this.onWindow(w.audio, w.raw, w.offsetSamples));
    this.engine.on('mic', (r) => this.emit('mic', r));
    this.engine.on('error', (text) => this.emit('notice', { kind: 'error', text }));
    this.location.on('change', (l) => {
      this.emit('location', l);
      void this.pushGeo();
      void this.refreshLocalSpecies();
    });
    this.settings.on('change', (s) => this.onSettings(s));
    if (typeof document !== 'undefined') {
      document.addEventListener('visibilitychange', () => void this.onVisibility());
    }
  }

  getStats(): SessionStats {
    return this.stats;
  }

  getGeoCount(): number {
    return this.geoCount;
  }

  getRecordingState(): RecordingState {
    return { recording: this.recorder !== null, seconds: this.recorder?.seconds ?? 0 };
  }

  speciesByIndex(i: number): Species | undefined {
    return this.species[i];
  }

  /** The species for a stored name, under the running model's name when the bird was renamed (DECISIONS.md #136). */
  speciesByScientific(name: string): Species | undefined {
    return this.speciesByName.get(canonicalName(name)) ?? this.speciesByName.get(name);
  }

  /**
   * Signed-in phones can hold birds saved with either model, so they also load the other model's names (about
   * 200 KB). Set by main.ts from the account, like setModel().
   */
  setKnowsBothModels(on: boolean): void {
    if (on === this.knowsBothModels) return;
    this.knowsBothModels = on;
    if (this.labelsLoaded) void this.loadLabels();
  }

  /** Whether the welcome layer is up (first visit, nothing chosen yet). */
  get welcomePending(): boolean {
    return this.welcome;
  }

  /** Decided by main.ts before the first paint, from the stored and cached signals (src/app/first-visit.ts). */
  setWelcomePending(on: boolean): void {
    if (this.welcome === on) return;
    this.welcome = on;
    this.emit('welcome', on);
  }

  /** Decided by main.ts from the same signals: cached or flagged phones get the model at startup. */
  setAutoLoadModel(on: boolean): void {
    this.autoLoadModel = on;
  }

  /** "Start identifying" on the welcome layer: remember the choice, take the layer down and start the download. */
  startIdentifying(): void {
    this.setWelcomePending(false);
    void this.ensureModel();
  }

  /**
   * The model, loaded on demand (DECISIONS.md #69): every identifying action (Listen's
   * start, an import, "Start identifying") goes through here, so the
   * first one downloads and the flag makes the next visit load at startup. Resolves true
   * when inference is ready, false when the download failed (a notice was shown).
   */
  async ensureModel(): Promise<boolean> {
    markModelWanted(safeLocalStorage());
    return this.modelReady ? true : this.loadModel();
  }

  /** The model that runs now (or will at the next load). */
  get modelId(): ModelId {
    return this.model;
  }

  /** Size of this model's one-time download, in whole MB (the Listen panel's "One-time 78 MB download"). */
  get modelDownloadMb(): number {
    return Math.round((this.model === 'v3.0' ? V3_TOTAL_BYTES : MODEL_TOTAL_BYTES) / 1048576);
  }

  /** `{ model: 'v3.0' }` on a detection V3.0 made (DECISIONS.md #133), nothing for V2.4. */
  modelTag(): { model?: 'v3.0' } {
    return this.model === 'v3.0' ? { model: 'v3.0' } : {};
  }

  /** A switch is waiting for listening to stop. */
  get modelSwitchPending(): ModelId | null {
    return this.pendingModel;
  }

  /**
   * Choose the model (DECISIONS.md #133). Before init() this only records it. Later it throws the loaded model away
   * with its worker, loads the other species list and, when this phone has asked for a model before, loads the new
   * one. While listening, the switch waits until listening stops.
   */
  async setModel(id: ModelId): Promise<void> {
    if (id === this.model && this.pendingModel === null) return;
    if (!this.labelsLoaded) {
      this.model = id;
      return;
    }
    if (this.listening || this.held) {
      this.pendingModel = id === this.model ? null : id;
      return;
    }
    this.pendingModel = null;
    if (id === this.model) return;
    this.model = id;
    this.modelSwitches++;
    this.modelLoading = null;
    this.inference.restart();
    this.modelReady = false;
    this.modelFailure = null;
    this.localCache.clear();
    this.geoCount = 0;
    await this.loadLabels();
    this.emit('model', this.inference.getStatus());
    this.emit('local-species', this.getLocalSpecies());
    if (readStoredSignals(safeLocalStorage()).modelWanted) void this.loadModel();
  }

  private async fetchJson<T>(path: string): Promise<T> {
    const res = await fetch(`${this.baseUrl}${path}`);
    if (!res.ok) throw new Error(`${path} ${res.status}`);
    return (await res.json()) as T;
  }

  /** The current model's species list; with V3.0, V2.4's names it lacks are kept for looking up saved birds. */
  private async loadLabels(): Promise<void> {
    try {
      const v24 = parseLabels(await this.fetchJson<string[]>(LABELS_JSON));
      const v3on = this.model === 'v3.0';
      // The other model's names are needed when this phone can hold birds saved with it (DECISIONS.md #136).
      const both = v3on || this.knowsBothModels;
      const [v3, names] = both
        ? await Promise.all([this.fetchJson<{ classes: Array<[string, string, string, number]> }>(V3_LABELS_JSON).then(parseV3Labels), this.fetchJson<Record<string, string>>(V3_NAMES_JSON)])
        : [null, null];
      const species = v3on && v3 ? v3.species : v24;
      this.v3Maps = v3on && v3 ? { geoIndex: v3.geoIndex, soundClass: v3.soundClass } : null;
      const current = new Map(species.map((s) => [s.scientific, s]));
      const other = v3on ? v24 : (v3?.species ?? []);
      this.species = species;
      this.speciesByName = new Map([...lookupOnly(other, current), ...species].map((s) => [s.scientific, s]));
      setNameView(names ? buildNameView(names, v3on) : IDENTITY_VIEW);
      setCommonNames((s) => this.speciesByName.get(s)?.common);
      this.emit('species-loaded', this.species);
    } catch (e) {
      this.emit('notice', { kind: 'error', text: `Could not load the species list: ${(e as Error).message}` });
    } finally {
      this.labelsLoaded = true;
    }
  }

  /** Load the species list, and the model when this phone asked for it before. Safe to call once at startup. */
  async init(): Promise<void> {
    await this.loadLabels();
    // A browser that cannot run the model is told so at once, before any tap (DECISIONS.md #65): the
    // check costs nothing and downloads nothing, and "Start identifying" would only fail later.
    const support = checkBrowserSupport();
    if (!support.ok) {
      this.modelFailure = { unsupported: true, text: describeModelFailure(new BrowserUnsupportedError(support.reason)) };
      this.emit('model', this.inference.getStatus());
    }
    // Nothing downloads on its own: only a phone that asked for the model before loads it here.
    else if (this.autoLoadModel && !this.welcome) await this.loadModel();
    if (this.settings.get().locationMode === 'auto') void this.location.refresh();
  }

  /**
   * Download and warm up the models from MODEL_BASE_URL (the API host in production).
   * Called by init() for returning phones, by ensureModel() on the first identifying
   * action, and again by the Listen screen's "Try again" after a failed download,
   * which is the common case on a flaky phone connection.
   */
  async loadModel(): Promise<boolean> {
    if (this.modelReady) return true;
    if (this.modelLoading) return this.modelLoading;
    const switches = this.modelSwitches;
    let loading: Promise<boolean> | null = null;
    loading = (async () => {
      try {
        // Before any byte is requested: a browser without WebAssembly cannot run the model,
        // so there is nothing to download (DECISIONS.md #65).
        const support = checkBrowserSupport();
        if (!support.ok) throw new BrowserUnsupportedError(support.reason);
        this.modelFailure = null;
        const v3 = this.model === 'v3.0';
        if (v3 && !this.v3Maps) throw new Error('The BirdNET+ V3.0 species list did not load');
        const base = v3 ? V3_BASE_URL : MODEL_BASE_URL;
        const cacheStore = typeof caches === 'undefined' ? undefined : caches;
        this.modelFromCache = v3 ? await isModelCached(cacheStore, base, V3_CACHE_NAME, V3_AUDIO_FILE) : await isModelCached(cacheStore, base, MODEL_CACHE_NAME, ACOUSTIC_MODEL_FILE);
        await this.inference.init(base, this.settings.get().backend, undefined, this.model, this.v3Maps ?? undefined);
        await this.pushGeo();
        void this.refreshLocalSpecies();
        // Right after the first download: ask the browser to keep the model and the sightings (DECISIONS.md #84).
        // The outcome is said too, so this never claims it is handled while Settings says it is off (UI/UX audit finding 11).
        if (!this.modelFromCache)
          void askToKeepStorageOnce(safeLocalStorage(), undefined, () => this.emit('notice', { kind: 'info', text: PERSIST_REASON })).then((outcome) => {
            const text = persistOutcomeText(outcome);
            if (text) this.emit('notice', { kind: outcome === 'denied' ? 'warn' : 'info', text });
          });
        return true;
      } catch (e) {
        // The model was switched while this one loaded: not a failure, the new model's load takes over.
        if (switches !== this.modelSwitches) return false;
        // The technical reason stays in the console; the member reads what to do about it.
        console.warn('[model] load failed', e);
        this.modelFailure = { unsupported: e instanceof BrowserUnsupportedError, text: describeModelFailure(e), detail: failureDetail(e) };
        // Listen redraws with the reason (the worker's own "error" status came before it was known).
        this.emit('model', this.inference.getStatus());
        // No toast when the browser cannot run the model: the Listen panel says it, and "Try again" cannot help.
        if (!this.modelFailure.unsupported) this.emit('notice', { kind: 'error', text: this.modelFailure.text });
        return false;
      } finally {
        if (this.modelLoading === loading) this.modelLoading = null;
      }
    })();
    this.modelLoading = loading;
    return loading;
  }

  /** Why the last model load failed, in plain words; null when it has not failed. */
  getModelFailure(): ModelFailure | null {
    return this.modelFailure;
  }

  private onSettings(s: Settings): void {
    this.engine.setOverlap(s.overlapSeconds);
    this.engine.setLowCut(s.lowCut);
    void this.pushGeo();
    this.emit('local-species', this.getLocalSpecies()); // the range threshold may have changed
  }

  // Local species (Species tab) ---------------------------------------------

  /** Local list at the current range threshold, from the cached year-round geo scores. */
  getLocalSpecies(): LocalSpeciesState {
    const loc = this.location.get();
    if (!loc.location) return { indices: null, note: loc.mode === 'off' ? 'All species: location filter off (Settings › Location).' : `All species: no location (${loc.message || loc.status}).` };
    // An entry saved under the other model has the other model's class count (DECISIONS.md #133): recompute it.
    const entry = this.localCache.current?.maxProbs.length === this.species.length ? this.localCache.current : null;
    if (!entry || this.localCache.needsRecompute(loc.location.lat, loc.location.lon)) {
      const model = this.inference.getStatus().state;
      const note = model === 'ready' ? 'All species until your local list is ready…' : model === 'idle' ? 'All species until your first identification loads the model.' : 'All species until the model loads.';
      return { indices: null, note };
    }
    return { indices: localIndices(entry.maxProbs, this.settings.get().geoThreshold), note: null };
  }

  /** Recompute the cached year-round scores when the position moved more than 25 km (or nothing is cached). */
  private async refreshLocalSpecies(): Promise<void> {
    const loc = this.location.get().location;
    if (!loc || !this.modelReady) {
      this.emit('local-species', this.getLocalSpecies());
      return;
    }
    if (!this.localCache.needsRecompute(loc.lat, loc.lon) && this.localCache.current?.maxProbs.length === this.species.length) {
      this.emit('local-species', this.getLocalSpecies());
      return;
    }
    if (this.localComputing) return;
    this.localComputing = (async () => {
      try {
        const maxProbs = await this.inference.localSpecies(loc.lat, loc.lon);
        this.localCache.set({ lat: loc.lat, lon: loc.lon, maxProbs, computedAt: Date.now() });
      } catch (e) {
        this.emit('notice', { kind: 'warn', text: `Local species list failed: ${(e as Error).message}` });
      } finally {
        this.localComputing = null;
        this.emit('local-species', this.getLocalSpecies());
      }
    })();
    await this.localComputing;
  }

  /** Last known microphone voice-processing report ('unknown' until a session has started). */
  getMicReport(): VoiceProcessingReport {
    return this.engine.getMicReport();
  }

  /** Latest conditions assessment of the current session, if any. */
  getConditions(): ConditionsAssessment | null {
    return this.conditions.current;
  }

  /**
   * Apply the same low-cut the live path uses to a clip that is about to be
   * analysed (import, re-analyse, demo, "Why this ID"). Returns the input
   * untouched when the setting is off. Never used for audio that gets saved.
   */
  async prepareForAnalysis(audio: Float32Array): Promise<Float32Array> {
    return this.settings.get().lowCut ? renderLowCut(audio, SAMPLE_RATE) : audio;
  }

  private async pushGeo(): Promise<void> {
    if (!this.modelReady) return;
    const loc = this.location.get();
    const s = this.settings.get();
    try {
      this.geoCount = await this.inference.setGeo(loc.location ? { lat: loc.location.lat, lon: loc.location.lon, week: loc.week } : null, s.geoThreshold);
      this.emit('geo-count', this.geoCount);
    } catch (e) {
      this.emit('notice', { kind: 'warn', text: `Location filter failed: ${(e as Error).message}` });
    }
  }

  // Listening -------------------------------------------------------------

  async startListening(): Promise<void> {
    if (this.engine.getState() !== 'stopped') return;
    // The first start on a phone downloads the model first; the Listen view shows the progress meanwhile.
    if (!(await this.ensureModel())) throw new Error(this.modelFailure?.text ?? MODEL_DOWNLOAD_ERROR);
    if (this.settings.get().locationMode === 'auto' && !this.location.get().location) void this.location.refresh();
    // Follow the walk: each sighting is stamped with the newest fix, not with one from
    // page load. Off again in stopListening(), so the GPS is not left running.
    if (this.settings.get().locationMode !== 'off') this.positions.start();
    this.micError = null;
    try {
      await this.engine.start();
    } catch (err) {
      const e = describeMicError(err);
      this.micError = e;
      this.positions.stop();
      this.emit('notice', { kind: 'error', text: e.message });
      throw err;
    }
    const now = Date.now();
    // After BirdAmp's pause the same session carries on: same birds, same session id, the clock resumes.
    const resuming = this.held;
    this.held = false;
    if (!resuming) {
      this.sessionId = newId();
      this.saveWarned.clear();
      this.notUsual.clear();
      this.keptAgainstFilter.clear();
      this.notUsualAudio.clear();
      this.lastAutoClip.clear();
      this.emit('not-usual', []);
      this.sessionStartedAt = now;
      this.elapsedBefore = 0;
      this.windowCounter = 0;
    }
    this.segmentStartedAt = now;
    // A long listen keeps its location filter right (DECISIONS.md #212): checked every 5 minutes, back on screen, and on a Start after a pause.
    if (this.locationTimer == null) this.locationTimer = setInterval(() => void this.location.recheck(), RECHECK_MS);
    if (resuming) void this.location.recheck();
    this.conditions.reset();
    // The engine starts its sample count again at 0, so the clip ring and its window list start afresh too.
    this.liveRing.reset();
    this.pendingClips.clear();
    this.liveWindows.clear();
    this.stats = resuming
      ? { ...this.stats, listening: true, paused: false, contextSampleRate: this.engine.contextSampleRate }
      : { listening: true, paused: false, startedAt: this.sessionStartedAt, elapsedSec: 0, windows: 0, dropped: 0, lastInferMs: 0, contextSampleRate: this.engine.contextSampleRate };
    this.emit('stats', this.stats);
    this.timer = window.setInterval(() => {
      this.stats = { ...this.stats, elapsedSec: this.elapsedNow() };
      this.emit('stats', this.stats);
      if (this.recorder) this.emit('recording', this.getRecordingState());
    }, 1000);
    await this.requestWakeLock();
  }

  private elapsedNow(): number {
    return this.elapsedBefore + (this.segmentStartedAt == null ? 0 : (Date.now() - this.segmentStartedAt) / 1000);
  }

  /**
   * BirdAmp's pause (Sabih's 1A, DECISIONS.md #110): the microphone is released and nothing is analysed, but the
   * session stays open. The clock stops; startListening() carries on in the same session, stopListening() ends it.
   * A recording in progress is saved, as Stop does.
   */
  async pauseListening(): Promise<void> {
    if (!this.listening) return;
    const elapsed = this.elapsedNow();
    await this.endStretch();
    this.elapsedBefore = elapsed;
    this.segmentStartedAt = null;
    this.held = true;
    this.stats = { ...this.stats, listening: false, paused: true, elapsedSec: elapsed };
    this.emit('stats', this.stats);
  }

  /** True between pauseListening() and the next start or stop. */
  get paused(): boolean {
    return this.held;
  }

  async stopListening(): Promise<void> {
    const elapsed = this.listening ? this.elapsedNow() : this.stats.elapsedSec;
    await this.endStretch();
    this.held = false;
    this.segmentStartedAt = null;
    this.stats = { ...this.stats, listening: false, paused: false, elapsedSec: elapsed };
    this.emit('stats', this.stats);
    // A model switch asked for while listening happens now (DECISIONS.md #133).
    if (this.pendingModel) await this.setModel(this.pendingModel);
  }

  /** Release the mic, the GPS and the wake lock, and save what the stretch left pending. */
  private async endStretch(): Promise<void> {
    this.positions.stop();
    if (this.locationTimer != null) {
      clearInterval(this.locationTimer);
      this.locationTimer = null;
    }
    await this.engine.stop();
    await this.flushPendingClips(true);
    if (this.timer != null) {
      clearInterval(this.timer);
      this.timer = null;
    }
    if (this.recorder) await this.stopRecording();
    await this.releaseWakeLock();
  }

  get listening(): boolean {
    return this.engine.getState() !== 'stopped';
  }

  /** Why the last start failed (denied, no mic, …), or null. */
  getMicError(): StartError | null {
    return this.micError;
  }

  /** The audio context was suspended (app in the background); resume it from a tap. */
  async resumeListening(): Promise<void> {
    if (!this.listening) return;
    await this.engine.resume();
    if (!this.wakeLock) await this.requestWakeLock();
  }

  private onChunk(chunk: Float32Array): void {
    this.emit('stage', 'mic');
    if (this.engine.contextSampleRate !== SAMPLE_RATE) this.emit('stage', 'resample');
    this.emit('chunk', chunk);
    this.conditions.push(chunk);
    if (this.clipsEnabled) {
      this.liveRing.push(chunk);
      if (this.pendingClips.size) void this.flushPendingClips(false);
    }
    this.recorder?.push(chunk);
    if (this.recorder?.full) {
      this.emit('notice', { kind: 'warn', text: 'Recording reached the 10 minute limit and was saved.' });
      void this.stopRecording();
    }
  }

  private async onWindow(audio: Float32Array, raw: Float32Array | null, offsetSamples: number): Promise<void> {
    this.emit('stage', 'window');
    if (!this.modelReady || this.inference.busy) {
      this.stats = { ...this.stats, dropped: this.stats.dropped + 1 };
      return;
    }
    const s = this.settings.get();
    // Auto-save clips keep the raw (unfiltered) audio so they can be re-analysed later.
    const copy = s.autoSaveClips ? raw : null;
    const windowId = ++this.windowCounter;
    const offsetSec = offsetSamples / SAMPLE_RATE;
    const time = (this.segmentStartedAt ?? this.sessionStartedAt ?? Date.now()) + offsetSec * 1000;
    let result: WindowResult;
    try {
      const res = await this.inference.analyze(audio);
      const filtered = selectDetections(res.scores, this.species, { threshold: s.threshold, applyGeo: res.geoApplied, includeNonBird: s.includeNonBird });
      // Matched by sound but hidden by the location filter: counted on Listen instead of vanishing; a bird the
      // user kept this session counts as a sighting from then on, marked sound-only (DECISIONS.md #93).
      const hidden = res.geoApplied ? selectDetections(res.scores, this.species, { threshold: s.threshold, applyGeo: false, includeNonBird: s.includeNonBird }).filter((d) => !d.inRange) : [];
      const kept = hidden.filter((d) => this.keptAgainstFilter.has(this.species[d.index]?.scientific ?? ''));
      const detections = kept.length ? [...filtered, ...kept].sort((a, b) => b.prob - a.prob) : filtered;
      this.noteNotUsual(hidden.filter((d) => !kept.includes(d)), time, copy);
      this.stats = { ...this.stats, windows: this.stats.windows + 1, lastInferMs: res.inferMs };
      this.emit('stage', 'result');
      result = { windowId, time, offsetSec, scores: res.scores, detections, inferMs: res.inferMs, geoApplied: res.geoApplied, soundOnly: kept.map((d) => d.index) };
      this.publish(result);
    } catch (e) {
      this.emit('notice', { kind: 'error', text: `Analysis failed: ${(e as Error).message}` });
      return;
    }
    // Saving is not analysis: the result is already on screen, so a storage failure says so
    // in its own words, once per session (DECISIONS.md #82).
    if (result.detections.length === 0) return;
    try {
      await this.persistDetections(result, copy);
    } catch (e) {
      this.warnSaveFailed('sighting', e);
    }
  }

  /**
   * The birds Listen shows, kept here rather than in the view so they are still there after another tab or a
   * layout change in Settings (DECISIONS.md #107). Kept for the page's life, as the view did; capped.
   */
  private sessionHits: KeyedHit<Species>[] = [];
  private lastWindow: WindowResult | null = null;
  static readonly MAX_SESSION_HITS = 400;

  getSessionHits(): readonly KeyedHit<Species>[] {
    return this.sessionHits;
  }
  getLastWindow(): WindowResult | null {
    return this.lastWindow;
  }

  /** Record a window's birds, then tell the views. */
  private publish(result: WindowResult): void {
    this.lastWindow = result;
    for (const d of result.detections) {
      const sp = this.species[d.index];
      if (!sp) continue;
      this.sessionHits.push({ key: sp.scientific, species: sp, time: result.time, confidence: d.prob, ...(result.soundOnly?.includes(d.index) ? { soundOnly: true } : {}) });
    }
    if (this.sessionHits.length > AppController.MAX_SESSION_HITS) this.sessionHits.splice(0, this.sessionHits.length - AppController.MAX_SESSION_HITS);
    this.emit('window-result', result);
  }

  /** Birds hidden by the location filter this session, best window each, by scientific name (DECISIONS.md #93). */
  private notUsual = new Map<string, NotUsualBird>();
  /** Species the user kept this session: later windows count as sightings, marked sound-only. */
  private keptAgainstFilter = new Set<string>();
  /**
   * The raw 3 s behind each hidden bird's best window (only with auto-save on), so "Keep this sighting" can
   * save it to Recordings like any detection (DECISIONS.md #102). One window per species, this session only.
   */
  private notUsualAudio = new Map<string, { audio: Float32Array; scores: Score[] }>();

  private noteNotUsual(hidden: Score[], time: number, raw: Float32Array | null): void {
    if (hidden.length === 0) return;
    const where = positionStamp(this.positions.current());
    for (const d of hidden) {
      const sp = this.species[d.index];
      if (!sp) continue;
      const seen = this.notUsual.get(sp.scientific);
      if (!seen || d.prob > seen.prob) {
        this.notUsual.set(sp.scientific, { index: d.index, scientific: sp.scientific, prob: d.prob, time, where, kept: false });
        if (raw) this.notUsualAudio.set(sp.scientific, { audio: raw.slice(), scores: [d] });
      }
    }
    this.emit('not-usual', this.getNotUsual());
  }

  /** This session's birds hidden by the location filter, newest first; kept ones included, marked. */
  getNotUsual(): NotUsualBird[] {
    return Array.from(this.notUsual.values()).sort((a, b) => b.time - a.time);
  }

  /**
   * "Keep this sighting": save the bird's best window as a normal sighting, marked as verified by sound only,
   * and treat it as a sighting for the rest of the session. False when there is nothing to keep or the phone
   * refused the save (which says so once, as for any sighting).
   */
  async keepNotUsual(scientific: string): Promise<boolean> {
    const bird = this.notUsual.get(scientific);
    const sp = bird ? this.species[bird.index] : undefined;
    if (!bird || !sp || bird.kept) return false;
    // Its best window goes to Recordings as for any auto-saved detection; a clip that can't be stored never costs the sighting.
    let recordingId: string | null = null;
    const clip = this.notUsualAudio.get(scientific);
    if (clip && this.settings.get().autoSaveClips) {
      try {
        recordingId = (await this.saveRecording(clip.audio, `${AUTO_SAVE_RECORDING_PREFIX}: ${sp.common}`, 'autoclip', clip.scores)).id;
        this.lastAutoClip.set(sp.scientific, { time: Date.now(), confidence: bird.prob });
      } catch (e) {
        this.warnSaveFailed('clip', e);
      }
    }
    this.notUsualAudio.delete(scientific);
    const record: DetectionRecord = {
      id: newId(),
      time: bird.time,
      label: sp.label,
      scientific: sp.scientific,
      common: sp.common,
      confidence: bird.prob,
      lat: bird.where.lat,
      lon: bird.where.lon,
      accuracy: bird.where.accuracy,
      fixTime: bird.where.fixTime,
      recordingId,
      offsetSec: recordingId ? 0 : null,
      source: 'live',
      sessionId: this.sessionId,
      soundOnly: true,
      ...this.modelTag(),
    };
    try {
      await recordDetections([record]);
    } catch (e) {
      this.warnSaveFailed('sighting', e);
      return false;
    }
    bird.kept = true;
    this.keptAgainstFilter.add(scientific);
    this.sessionHits.push({ key: sp.scientific, species: sp, time: bird.time, confidence: bird.prob, soundOnly: true });
    this.emit('detections-changed', undefined);
    this.emit('not-usual', this.getNotUsual());
    return true;
  }

  private saveWarned = new Set<string>();
  /** One plain warning per kind and session when this phone's storage refuses a save. */
  private warnSaveFailed(what: 'sighting' | 'clip', e: unknown): void {
    if (this.saveWarned.has(what)) return;
    this.saveWarned.add(what);
    const text = what === 'sighting' ? 'Couldn’t save sightings' : 'Couldn’t save the audio clip';
    this.emit('notice', { kind: 'warn', text: `${text} (${(e as Error).message}). Identifying still works; a private tab can cause this.` });
  }

  private async persistDetections(result: WindowResult, windowAudio: Float32Array | null): Promise<void> {
    // The newest fix as of this window. No fix means no position: never an old one.
    const where = positionStamp(this.positions.current());
    const s = this.settings.get();
    let recordingId: string | null = null;
    if (s.autoSaveClips && windowAudio) {
      const best = result.detections[0];
      const sp = this.species[best.index];
      if (shouldAutoSaveClip(this.lastAutoClip.get(sp.scientific), best.prob, s.autoSaveMinConfidence, Date.now())) {
        this.lastAutoClip.set(sp.scientific, { time: Date.now(), confidence: best.prob });
        // A clip that cannot be stored must not cost the sighting itself (DECISIONS.md #82).
        try {
          const rec = await this.saveRecording(windowAudio, `${AUTO_SAVE_RECORDING_PREFIX}: ${sp.common}`, 'autoclip', result.detections);
          recordingId = rec.id;
        } catch (e) {
          this.warnSaveFailed('clip', e);
        }
      }
    }
    const records: DetectionRecord[] = result.detections.map((d) => {
      const sp = this.species[d.index];
      return {
        id: newId(),
        time: result.time,
        label: sp.label,
        scientific: sp.scientific,
        common: sp.common,
        confidence: d.prob,
        lat: where.lat,
        lon: where.lon,
        accuracy: where.accuracy,
        fixTime: where.fixTime,
        recordingId,
        offsetSec: recordingId ? 0 : null,
        source: 'live',
        sessionId: this.sessionId,
        ...(result.soundOnly?.includes(d.index) ? { soundOnly: true } : {}),
        ...this.modelTag(),
      };
    });
    await recordDetections(records);
    this.emit('detections-changed', undefined);
    if (this.clipsEnabled) {
      const offsetSamples = Math.round(result.offsetSec * SAMPLE_RATE);
      for (const r of records) {
        this.rememberLiveWindow(r.scientific, { startSec: result.offsetSec, confidence: r.confidence });
        await this.queueLiveClip(r, offsetSamples);
      }
    }
  }

  // Species clips (member feature) ------------------------------------------

  /** Clips are only collected while an approved member is signed in. Existing clips are never deleted here. */
  setClipsEnabled(on: boolean): void {
    this.clipsEnabled = on;
    if (!on) {
      this.pendingClips.clear();
      this.liveWindows.clear();
    }
  }

  /** Keep the species' recent detection windows (those still inside the raw ring) so the clip can list all that fall in it. */
  private rememberLiveWindow(scientific: string, w: TimedWindow): void {
    const oldest = this.liveRing.start / SAMPLE_RATE;
    const kept = (this.liveWindows.get(scientific) ?? []).filter((x) => x.startSec + WINDOW_SECONDS > oldest);
    kept.push(w);
    this.liveWindows.set(scientific, kept);
  }

  get clipsCollected(): boolean {
    return this.clipsEnabled;
  }

  /**
   * Remember a live detection whose clip should be cut once the audio after
   * the window has arrived. A later, more confident detection of the same
   * species replaces the pending one.
   */
  private async queueLiveClip(det: DetectionRecord, offsetSamples: number): Promise<void> {
    const candidate: ClipCandidate = { scientific: det.scientific, common: det.common, confidence: det.confidence, time: det.time, lat: det.lat, lon: det.lon, accuracy: det.accuracy, fixTime: det.fixTime ?? null, source: 'live', recordingId: null, windows: [] };
    const pending = this.pendingClips.get(det.scientific);
    if (pending && !shouldReplaceClip(pending.candidate, candidate)) return;
    if (!pending) {
      const existing = await getClipMeta(det.scientific).catch(() => undefined);
      if (!shouldReplaceClip(existing, candidate)) return;
    }
    this.pendingClips.set(det.scientific, { candidate, offsetSamples });
  }

  /** Cut and save pending clips whose tail has arrived (or everything, when the session ends). */
  private async flushPendingClips(final: boolean): Promise<void> {
    const padSamples = Math.round(((CLIP_MAX_SECONDS - WINDOW_SECONDS) / 2) * SAMPLE_RATE);
    for (const [scientific, p] of Array.from(this.pendingClips.entries())) {
      const windowEnd = p.offsetSamples + WINDOW_SAMPLES;
      if (!final && windowEnd + padSamples > this.liveRing.end) continue;
      this.pendingClips.delete(scientific);
      const available = { start: this.liveRing.start / SAMPLE_RATE, end: this.liveRing.end / SAMPLE_RATE };
      const range = clipRange({ start: p.offsetSamples / SAMPLE_RATE, end: windowEnd / SAMPLE_RATE }, available);
      const startSamples = Math.round(range.start * SAMPLE_RATE);
      const length = Math.round((range.end - range.start) * SAMPLE_RATE);
      const audio = this.liveRing.slice(startSamples, length);
      if (!audio) continue;
      // Every window of the species that falls inside the clip, the triggering one included.
      const windows = windowsInClip([...(this.liveWindows.get(scientific) ?? []), { startSec: p.offsetSamples / SAMPLE_RATE, confidence: p.candidate.confidence }], range);
      try {
        const saved = await saveClipIfBetter({ ...p.candidate, windows }, audio);
        if (saved) this.emit('clip-saved', saved);
      } catch (e) {
        this.warnSaveFailed('clip', e);
      }
    }
  }

  /**
   * Offer a clip cut from a recording or import (raw audio, already sliced to
   * at most 10 s). Saved only when clips are enabled and the confidence beats
   * the stored clip. Returns the saved record or null.
   */
  async offerClip(candidate: ClipCandidate, audio: Float32Array): Promise<ClipRecord | null> {
    if (!this.clipsEnabled) return null;
    const saved = await saveClipIfBetter(candidate, audio);
    if (saved) this.emit('clip-saved', saved);
    return saved;
  }

  // Recording -------------------------------------------------------------

  startRecording(): void {
    if (this.recorder) return;
    this.recorder = new Recorder(SAMPLE_RATE);
    this.emit('recording', this.getRecordingState());
  }

  /** Stop recording and save it. Returns the saved record. */
  async stopRecording(): Promise<RecordingRecord | null> {
    const r = this.recorder;
    if (!r) return null;
    this.recorder = null;
    this.emit('recording', { recording: false, seconds: 0 });
    if (r.seconds < 0.5) {
      this.emit('notice', { kind: 'warn', text: 'Recording was too short to save.' });
      return null;
    }
    const rec = await this.saveRecording(r.toFloat32(), `Recording ${new Date(r.startedAt).toLocaleString()}`, 'mic', []);
    return rec;
  }

  async saveRecording(audio: Float32Array, name: string, source: RecordingRecord['source'], detections: Score[] = []): Promise<RecordingRecord> {
    // While listening the watch is the truth; otherwise fall back to the filter's coarse
    // fix, which is all an imported file can have.
    const live = this.positions.current();
    const loc = live ?? this.location.get().location;
    const fixTime = live ? live.time : null;
    const blob = new Blob([encodeWav(audio, SAMPLE_RATE)], { type: 'audio/wav' });
    const rec: RecordingRecord = {
      id: newId(),
      createdAt: Date.now(),
      name,
      durationSec: audio.length / SAMPLE_RATE,
      sampleRate: SAMPLE_RATE,
      bytes: blob.size,
      blob,
      source,
      lat: loc?.lat ?? null,
      lon: loc?.lon ?? null,
      accuracy: loc?.accuracy ?? null,
      fixTime,
      summary: this.summarize(detections.map((d) => ({ index: d.index, prob: d.prob }))),
      analyzedAt: detections.length ? Date.now() : null,
    };
    await putRecording(rec);
    this.emit('recording-saved', rec);
    return rec;
  }

  summarize(entries: Array<{ index: number; prob: number }>): SpeciesSummary[] {
    const map = new Map<string, SpeciesSummary>();
    for (const e of entries) {
      const sp = this.species[e.index];
      if (!sp) continue;
      const cur = map.get(sp.scientific);
      if (cur) {
        cur.count++;
        cur.maxConfidence = Math.max(cur.maxConfidence, e.prob);
      } else map.set(sp.scientific, { label: sp.label, scientific: sp.scientific, common: sp.common, maxConfidence: e.prob, count: 1 });
    }
    return Array.from(map.values()).sort((a, b) => b.maxConfidence - a.maxConfidence);
  }

  /** Decode any audio file the browser understands into mono 48 kHz. */
  async decodeAudioFile(buffer: ArrayBuffer): Promise<Float32Array> {
    try {
      const OAC = window.OfflineAudioContext || (window as unknown as { webkitOfflineAudioContext: typeof OfflineAudioContext }).webkitOfflineAudioContext;
      const octx = new OAC(1, 1, SAMPLE_RATE);
      const decoded = await octx.decodeAudioData(buffer.slice(0));
      const chans: Float32Array[] = [];
      for (let c = 0; c < decoded.numberOfChannels; c++) chans.push(decoded.getChannelData(c));
      const mono = toMono(chans);
      return decoded.sampleRate === SAMPLE_RATE ? mono : resampleLinear(mono, decoded.sampleRate, SAMPLE_RATE);
    } catch {
      const wav = decodeWav(buffer);
      const mono = toMono(wav.channels);
      return wav.sampleRate === SAMPLE_RATE ? mono : resampleLinear(mono, wav.sampleRate, SAMPLE_RATE);
    }
  }

  // Device APIs -----------------------------------------------------------

  private async requestWakeLock(): Promise<void> {
    if (!('wakeLock' in navigator)) {
      this.emit('wakelock', 'unsupported');
      return;
    }
    try {
      this.wakeLock = await navigator.wakeLock.request('screen');
      this.wakeLock.addEventListener('release', () => {
        this.wakeLock = null;
        if (this.listening) this.emit('wakelock', 'inactive');
      });
      this.emit('wakelock', 'active');
    } catch {
      this.emit('wakelock', 'failed');
    }
  }

  private async releaseWakeLock(): Promise<void> {
    try {
      await this.wakeLock?.release();
    } catch {
      /* ignore */
    }
    this.wakeLock = null;
    this.emit('wakelock', 'inactive');
  }

  private async onVisibility(): Promise<void> {
    if (document.visibilityState !== 'visible') return;
    if (this.listening) {
      await this.engine.resume();
      if (!this.wakeLock) await this.requestWakeLock();
      void this.location.recheck();
    }
  }
}

export const WINDOW_LENGTH_SEC = WINDOW_SECONDS;
