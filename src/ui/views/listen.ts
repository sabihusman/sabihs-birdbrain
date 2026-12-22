import { KEEP_SIGHTING, KEPT_SIGHTING, locationBanner, NOT_USUAL_SUBTITLE, notUsualToggleText, SOUND_ONLY_NOTE } from '../../species/sound-only';
import { BROWSER_UNSUPPORTED_HINT, BROWSER_UNSUPPORTED_TITLE } from '../../app/browser-support';
import type { WindowResult } from '../../app/controller';
import type { ListenLayout } from '../../app/settings';
import { WINDOW_SECONDS } from '../../model/constants';
import { selectDetections } from '../../model/postprocess';
import { speciesColor } from '../../species/colors';
import { groupRecent } from '../../species/recent';
import { geocoder } from '../../geo/geocode';
import { nearCell, nearName, pickedName, statusLine } from '../../app/status-line';
import type { View, ViewContext } from '../app';
import { resultCard, type ResultCardHandle } from '../components/result-card';
import { keyedPool, syncChildren } from '../keyed';
import { layoutBubble } from '../components/layout-bubble';
import { birdnetCredit, setBirdnetCredit } from '../components/source-credit';
import { speciesChip } from '../components/species-chip';
import { MODEL_SIZE_MB, welcomeCard } from '../components/welcome';
import { focusIntroDone, markFocusIntroDone } from '../focus-intro';
import { el, fmtDuration } from '../dom';
import { hrefFor } from '../router';
import { describeModelProgress } from '../model-progress';
import { listenStatus, pillRepeatsTitle, type ListenStatus } from '../status';
import { micHelp } from '../mic-help';
import { PipelineView } from '../viz/pipeline';
import { SpectrogramView } from '../viz/spectrogram';
import { TimelineView, type TimelinePoint } from '../viz/timeline';
import { WaveformView } from '../viz/waveform';
import { BirdField3D, FIELD3D_SLOW_KEY } from '../viz3d/view';
import type { Bird3D } from '../viz3d/scene3d';
import { canManageUsers, effectiveLayout, isMember } from '../../app/access';
import { birdAmpView, type BirdAmpView } from '../birdamp/view';
import { setShellSkin } from '../skin';
import { flipButton, showFlipHint } from '../flip';
import { audienceOf } from '../../app/whats-new';
import { openWhatsNewCards, whatsNewStrip } from '../components/whats-new';

/** "How BirdNET decides" stays open for the session once opened (DESIGN_GUIDE.md §5, §6). */
let howItWorksOpen = false;
/** Candidates at or above this but below the threshold count as "more sounds below your minimum". */
const LOW_FLOOR = 0.1;

export const STATE_TEXT: Record<ListenStatus, { title: string; hint: string }> = {
  idle: { title: 'Model not loaded', hint: `One-time ${MODEL_SIZE_MB} MB download on first start. Wi-Fi best.` },
  loading: { title: 'Loading the model', hint: `One-time ${MODEL_SIZE_MB} MB download.` },
  ready: { title: 'Ready', hint: 'Point the bottom of your phone toward the sound.' },
  listening: { title: 'Listening', hint: 'Results appear below as birds are heard.' },
  paused: { title: 'Paused', hint: 'Paused in the background. Tap to resume.' },
  'mic-blocked': { title: 'Mic blocked', hint: 'The browser is not allowing the microphone.' },
  error: { title: 'Something went wrong', hint: 'Try again.' },
  offline: { title: 'Offline', hint: 'Listening works. No AI questions or map.' },
  unsupported: { title: BROWSER_UNSUPPORTED_TITLE, hint: BROWSER_UNSUPPORTED_HINT },
};


export function listenView(ctx: ViewContext): View {
  const { controller } = ctx;
  const settings = controller.settings;
  const subs: Array<() => void> = [];
  /** The What's new strip while it is up (DECISIONS.md #112); kept across layout changes. */
  let wnStrip: HTMLElement | null = null;
  // BirdAmp is for approved members; for anyone else a saved BirdAmp choice shows Focus (DECISIONS.md #110).
  const chosenLayout = () => effectiveLayout(settings.get().listenLayout, ctx.api.user);
  let layout: ListenLayout = chosenLayout();

  // ---- shared pieces -------------------------------------------------------
  const MIC = '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/></svg>';
  const startBtn = el('button', { class: 'mic-button', type: 'button', 'data-testid': 'start-stop', 'aria-label': 'Start listening' });
  startBtn.innerHTML = `${MIC}<span>Start listening</span>`;
  const stopBtn = el('button', { class: 'btn big stop', type: 'button', 'data-testid': 'stop' }, 'Stop listening');
  const dockStartBtn = el('button', { class: 'btn primary', type: 'button', 'data-testid': 'dock-start' }, 'Start listening');
  const recordBtn = el('button', { class: 'btn small', type: 'button', 'data-testid': 'record' }, '● Record');
  // ⇅ Flip (DECISIONS.md #126): turns the whole app for pointing the phone's bottom at a bird; on the panel.
  const countFlip = () => ctx.usage.track({ event: 'screen_flipped', layout });
  const panelFlip = flipButton('flip', countFlip);
  const tryAgainBtn = el('button', { class: 'btn', type: 'button', 'data-testid': 'try-again' }, 'Try again');
  const resumeBtn = el('button', { class: 'btn primary', type: 'button', 'data-testid': 'resume' }, 'Resume listening');

  /** Focus shows one line about the previous bird instead of any list. */
  const lastBirdLine = el('p', { class: 'small muted last-bird', 'data-testid': 'last-bird', hidden: true }, '');
  const stateIcon = el('span', { class: 'state-icon', 'aria-hidden': 'true' }, '');
  const stateTitle = el('h2', { class: 'state-title' }, '');
  const stateHint = el('p', { class: 'muted state-hint' }, '');
  const status = el('div', { class: 'small muted', 'data-testid': 'listen-status', role: 'status', 'aria-live': 'polite' }, '');
  // Download progress on the panel itself, not only in the header pill (DECISIONS.md #70).
  const modelBar = el('div', { class: 'progress', 'data-testid': 'model-progress', role: 'progressbar', 'aria-label': 'Model download', 'aria-valuemin': '0', 'aria-valuemax': '100', 'aria-valuenow': '0' }, el('span', { style: 'width:0%' }));
  const modelText = el('div', { class: 'small muted', 'data-testid': 'model-text' }, '');
  const renderModelProgress = (s: ReturnType<typeof controller.inference.getStatus>) => {
    const p = describeModelProgress(s, controller.modelFromCache);
    modelText.textContent = p.text;
    const percent = Math.round(p.fraction * 100);
    (modelBar.firstElementChild as HTMLElement).style.width = `${percent}%`;
    modelBar.setAttribute('aria-valuenow', String(percent));
    modelBar.setAttribute('aria-valuetext', p.text || `${percent}%`);
  };
  // Steps for the browser in use (Chrome, Firefox and Edge on iPhone keep the switch under Settings › Apps).
  const help = micHelp(typeof navigator === 'undefined' ? '' : navigator.userAgent);
  const micSteps = el(
    'div',
    { class: 'stack mic-steps', 'data-testid': 'mic-steps', 'data-browser': help.browser },
    el('p', null, 'Needed to hear birds. Audio is kept only if you save it, and never uploaded.'),
    ...help.steps.map((s) => el('p', null, s)),
    el('p', { class: 'small muted' }, 'You can still ', el('a', { href: '#/recordings' }, 'import a recording'), '.'),
  );

  const timer = el('span', { class: 'panel-timer tabular', 'data-testid': 'timer' }, '0:00');
  const wakeLine = el('span', { class: 'small', 'data-testid': 'wake-line' }, '');
  const level = el('div', { class: 'level', 'aria-hidden': 'true' }, el('span'));
  const conditionsTitle = el('strong', { 'data-testid': 'conditions' }, 'Conditions: –');
  const conditionsAdvice = el('span', { class: 'small' }, 'measuring…');
  const conditionsLine = el('div', { class: 'panel-conditions', role: 'status', 'aria-live': 'polite' }, conditionsTitle, el('span', { class: 'small' }, ' · guidance only · '), conditionsAdvice);
  const renderConditions = (a: ReturnType<typeof controller.getConditions>) => {
    conditionsLine.dataset.label = a?.label ?? '';
    conditionsTitle.textContent = `Conditions: ${a ? a.title : '–'}`;
    conditionsAdvice.textContent = a ? a.advice : 'measuring…';
  };
  const panel = el('section', { class: 'listen-panel', 'data-testid': 'listen-panel' }, el('div', { class: 'row between' }, el('span', null, el('span', { class: 'live-dot', 'aria-hidden': 'true' }), ' Listening · ', timer), wakeLine), level, conditionsLine, el('div', { class: 'row' }, stopBtn, recordBtn, panelFlip.el));

  // One plain status line before listening, in every layout, instead of the three pills (DECISIONS.md #108).
  const statusText = el('span', null, '');
  // "Turn on location ›" asks for the position here: Settings has no location card any more (DECISIONS.md #144).
  const statusLink = el('button', { class: 'listen-status-action', type: 'button', 'data-testid': 'listen-status-link' }, '');
  statusLink.addEventListener('click', () => {
    if (settings.get().locationMode !== 'auto') settings.update({ locationMode: 'auto' });
    else void controller.location.refresh();
  });
  const statusLineEl = el('p', { class: 'small muted listen-status-line', 'data-testid': 'listen-status-line' }, statusText, ' ', statusLink);
  /** "Near …": the town for the current position (rounded, looked up once and cached) or the place picked by name. */
  let nearPlace: string | null = null;
  let nearKey = '';
  let disposed = false;
  const renderStatusLine = () => {
    const l = controller.location.get();
    const s = settings.get();
    const line = statusLine({ hasLocation: !!l.location, place: nearPlace, useWeek: s.useWeek, threshold: s.threshold, now: new Date() });
    statusText.textContent = line.text;
    statusLink.textContent = line.link ?? '';
    statusLink.hidden = !line.link;
    amp?.render(); // BirdAmp's area line is this line
  };
  const resolvePlace = () => {
    const l = controller.location.get();
    const s = settings.get();
    if (!l.location) {
      nearPlace = null;
      nearKey = '';
    } else if (s.locationMode === 'manual' && s.manualPlace) {
      nearPlace = pickedName(s.manualPlace);
      nearKey = '';
    } else {
      const cell = nearCell(l.location.lat, l.location.lon);
      if (cell.key !== nearKey) {
        nearKey = cell.key;
        nearPlace = null;
        // Rounded to ~1 km and cached for 180 days; only while Listen is open (src/geo/geocode.ts).
        void geocoder.lookup(cell, () => !disposed && nearKey === cell.key).then((r) => {
          if (disposed || nearKey !== cell.key || r.status !== 'ok') return;
          nearPlace = nearName(r.label);
          renderStatusLine();
        });
      }
    }
    renderStatusLine();
  };
  /** The status line, in the Ready block (or under the bird in Focus after its first page). The sample clip is gone (DECISIONS.md #117). */
  const readyExtras = el('div', { class: 'ready-extras' }, statusLineEl);

  // Results
  const resultsList = el('div', { class: 'result-list', 'data-testid': 'results' });
  const lowLine = el('button', { class: 'btn small text', type: 'button', 'data-testid': 'low-toggle', style: 'display:none' }, '');
  // Birds matched by sound but hidden by the location filter: counted here, one tap away, each with a Keep button (DECISIONS.md #93).
  const notUsualLine = el('button', { class: 'btn small text', type: 'button', 'data-testid': 'not-usual-toggle', style: 'display:none' }, '');
  const notUsualList = el('div', { class: 'not-usual-list', 'data-testid': 'not-usual-list', style: 'display:none' });
  let showNotUsual = false;
  /** Placed per layout: under the results elsewhere, under the earlier birds in Focus. */
  const notUsualBox = el('div', { class: 'stack not-usual' }, notUsualLine, notUsualList);
  // While listening, one line says what the location filter does and carries the held-back count (DECISIONS.md #103);
  // the separate "N birds not usual here · show" line takes over again once listening stops.
  const PIN = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 21s-7-6.2-7-11a7 7 0 0 1 14 0c0 4.8-7 11-7 11z"/><circle cx="12" cy="10" r="2.5"/></svg>';
  const bannerIcon = el('span', { class: 'loc-banner-icon' });
  bannerIcon.innerHTML = PIN;
  const bannerText = el('span', null, '');
  const bannerCount = el('button', { class: 'loc-banner-count', type: 'button', 'data-testid': 'location-banner-count' }, '');
  const banner = el('div', { class: 'loc-banner', 'data-testid': 'location-banner', role: 'status' }, el('span', { class: 'loc-banner-text' }, bannerIcon, bannerText), bannerCount);
  const renderBanner = () => {
    const l = controller.location.get();
    const held = controller.getNotUsual().filter((b) => !b.kept).length;
    const b = locationBanner(!!l.location, l.status, held, showNotUsual);
    banner.dataset.kind = b.kind;
    bannerText.textContent = b.text;
    bannerCount.textContent = b.count ?? '';
    bannerCount.hidden = !b.count;
  };
  bannerCount.addEventListener('click', () => {
    showNotUsual = !showNotUsual;
    renderNotUsual();
    // The list sits with the results, which can be further down than the banner.
    if (showNotUsual) notUsualList.scrollIntoView?.({ block: 'nearest', behavior: 'smooth' });
  });
  const resultsEmpty = el('p', { class: 'muted', 'data-testid': 'results-empty' }, 'Nothing above your minimum yet. Dawn is best.');
  // Visualisations inside "How it works"
  const waveCanvas = el('canvas', { class: 'waveform', 'aria-label': 'Live waveform' });
  const specCanvas = el('canvas', { style: 'height:180px', 'aria-label': 'Live spectrogram' });
  const specOverlay = el('canvas', { class: 'overlay' });
  const specBox = el('div', { class: 'viz' }, specCanvas, specOverlay);
  const timelineCanvas = el('canvas', { class: 'timeline', 'aria-label': 'Per-species confidence over time' });
  const legend = el('div', { class: 'legend' });
  const waveform = new WaveformView(waveCanvas);
  const spectrogram = new SpectrogramView(specCanvas, specOverlay, 10);
  const timeline = new TimelineView(timelineCanvas, legend, () => controller.species);
  timeline.setThreshold(settings.get().threshold);
  // The live views stack without their captions, so all of them fit on a phone; the captions open from
  // the ⓘ on the title row (DECISIONS.md #109).
  // The 3D view takes the confidence chart's place, as on the iPhone (DECISIONS.md #213); the chart's legend stays
  // under it with "Your minimum". Built the first time the visuals open; a phone with no WebGL, or one that draws it
  // too slowly, keeps the chart.
  const captionChart = el('p', null, el('strong', null, 'Confidence'), ': per bird over time. Dashed line: your minimum.');
  const caption3d = el('p', { hidden: true, 'data-testid': 'field3d-caption' }, el('strong', null, '3D view'), ': each point is a band of the live sound, low notes at the bottom. Each box is a bird BirdNET is weighing, larger and higher the surer it is. Drag to turn it.');
  const minLine = el('p', { class: 'small muted field3d-min', hidden: true, 'data-testid': 'field3d-min' }, '');
  const slowNote = el('p', { class: 'small muted', hidden: true, 'data-testid': 'field3d-slow' }, 'Showing the chart: this phone drew the 3D view too slowly.');
  const sessionStore = (() => {
    try {
      return typeof sessionStorage === 'undefined' ? null : sessionStorage;
    } catch {
      return null;
    }
  })();
  let field: BirdField3D | null = null;
  let fieldOff = sessionStore?.getItem(FIELD3D_SLOW_KEY) === '1';
  let latestBirds: Bird3D[] = [];
  const show3d = (on: boolean) => {
    // The chart still draws while hidden: it keeps the legend the 3D view shares.
    timelineCanvas.hidden = on && layout !== 'birdamp';
    caption3d.hidden = !on;
    captionChart.hidden = on;
    minLine.hidden = !on;
    minLine.textContent = `Your minimum: ${Math.round(settings.get().threshold * 100)}%`;
  };
  const ensureField = () => {
    if (field || fieldOff) return;
    const made = new BirdField3D(
      { columnDb: () => (controller.listening ? spectrogram.latestColumnDb : null), topDb: () => spectrogram.dbRange.topDb, birds: () => latestBirds },
      () => {
        // Too slow here: back to the chart, and not tried again this visit.
        field?.dispose();
        field = null;
        fieldOff = true;
        sessionStore?.setItem(FIELD3D_SLOW_KEY, '1');
        show3d(false);
        slowNote.hidden = false;
      },
    );
    if (!made.available) {
      made.dispose();
      fieldOff = true;
      return;
    }
    field = made;
    liveViews.insertBefore(made.el, timelineCanvas);
    show3d(true);
  };
  const captions = el(
    'div',
    { class: 'see-captions small muted', id: 'see-captions', hidden: true, 'data-testid': 'see-captions' },
    el('p', null, el('strong', null, 'Steps'), ': where the sound is now, from the mic to the result.'),
    el('p', null, el('strong', null, 'Spectrogram'), ': auto-scaled, close to what BirdNET sees. Dashed box: the 3 s being analysed.'),
    captionChart,
    caption3d,
    el('a', { href: '#/help', 'data-testid': 'see-help-link' }, 'How BirdNET decides ›'),
  );
  const infoBtn = el('button', { class: 'see-info', type: 'button', 'aria-label': 'What am I seeing?', 'aria-expanded': 'false', 'aria-controls': 'see-captions', 'data-testid': 'see-info' }, 'ⓘ');
  infoBtn.addEventListener('click', () => {
    captions.hidden = !captions.hidden;
    infoBtn.setAttribute('aria-expanded', String(!captions.hidden));
  });
  // No waveform on Listen, as on the iPhone (DECISIONS.md #212): the spectrogram comes first. BirdAmp keeps it as its oscilloscope.
  const liveViews: HTMLElement = el('div', { class: 'stack see-views' }, specBox, timelineCanvas, legend, minLine, slowNote, captions);
  // One row on the Listen screen, as in the layout spec: the chips in its summary, the live
  // views and the steps inside. The old separate "How it works" row is gone.
  const pipeline = new PipelineView({ open: howItWorksOpen, onToggle: (open) => (howItWorksOpen = open), lead: liveViews, info: infoBtn });
  const how = pipeline.el;
  // The 1–7 steps moved to the help page (DECISIONS.md #109); Listen keeps one quiet link to them.
  const helpLink = el('p', { class: 'small listen-help-link' }, el('a', { href: '#/help', 'data-testid': 'listen-help-link' }, 'How BirdNET decides ›'));
  how.addEventListener('toggle', () => {
    if (how.open) howItWorksOpen = true;
    dirty = true;
  });

  // ---- layout ----------------------------------------------------------------
  const stateRow = el('div', { class: 'state-row' }, stateIcon, stateTitle);
  // The model status, moved here from the header (DECISIONS.md #128); the header keeps a screen-reader copy.
  const cardPillText = el('span', null, '');
  const cardPill = el('span', { class: 'model-pill card-model-pill', 'data-testid': 'card-model-status', 'aria-hidden': 'true' }, cardPillText);
  const readyBlock = el('div', { class: 'ready-block', 'data-testid': 'ready-block' }, stateRow, cardPill, stateHint, modelBar, modelText, micSteps, el('div', { class: 'mic-wrap' }, startBtn), el('div', { class: 'row' }, tryAgainBtn, resumeBtn), readyExtras, lastBirdLine, status);
  const resultsBlock = el('section', { class: 'results-block' }, resultsList, lowLine, notUsualBox, resultsEmpty);
  const dock = el('div', { class: 'listen-dock', 'data-testid': 'dock' }, el('span', { class: 'dock-text' }, el('span', { class: 'live-dot', 'aria-hidden': 'true' }), ' ', el('span', { 'data-testid': 'dock-state' }, 'Ready')), dockStartBtn);
  const focusLatest = el('div', { class: 'focus-latest', 'data-testid': 'focus-latest' });
  // Earlier birds open right under the highlighted one with a tap (DECISIONS.md #83; the swipe-up sheet is gone).
  const moreList = el('div', { class: 'focus-more', id: 'focus-more', 'data-testid': 'focus-more', hidden: true });
  const moreBtn = el('button', { class: 'btn block more-birds', type: 'button', 'data-testid': 'more-birds', 'aria-expanded': 'false', 'aria-controls': 'focus-more' }, '');
  // In Focus mode the result list lives under the button; elsewhere it stays in the results block (a node has one parent).
  const focusBlock = el('div', { class: 'focus-block' }, focusLatest, moreBtn, moreList);
  /** BirdNET is credited where it identifies (DECISIONS.md #66): the last line in flow in every layout. */
  const credit = birdnetCredit(controller.modelId);
  // The result cards' column on a wide screen (DECISIONS.md #122); on a phone it is an ordinary block in the flow.
  const side = el('div', { class: 'listen-side', 'data-testid': 'listen-side' });
  const root = el('div', { class: 'listen' });
  // First visit: the welcome layer stands in for the whole Listen screen until the visitor chooses
  // (DECISIONS.md #68). The tabs behind it keep working; nothing downloads on its own.
  const welcome = welcomeCard({
    onStart: () => controller.startIdentifying(),
    onSignIn: () => {
      location.hash = hrefFor({ name: 'signin' });
    },
    onSignUp: () => {
      location.hash = hrefFor({ name: 'signup' });
    },
  });

  /**
   * Put the blocks where this layout wants them (DECISIONS.md #59). Only the arrangement
   * changes: every node is moved, never rebuilt, so the microphone, the audio pipeline and
   * the canvases are untouched. The three layouts differ in the Ready state as well as
   * while listening, which is the whole point of the setting.
   */
  // The layout button (DECISIONS.md #101, #131): switch layouts from here, only while not listening.
  const bubble = layoutBubble(layout, (listenLayout) => settings.update({ listenLayout }), isMember(ctx.api.user));
  /** BirdAmp's windows, built the first time it is the layout (DECISIONS.md #110). */
  let amp: BirdAmpView | null = null;
  /** Where the confidence chart's and the spectrogram marks' clock stood when this stretch of listening began (BirdAmp's pause restarts the engine's count). */
  let segmentBase = 0;
  const getAmp = (): BirdAmpView =>
    (amp ??= birdAmpView({
      controller,
      waveCanvas,
      specBox,
      timelineCanvas,
      legend,
      notUsualBox,
      waveform,
      spectrogram,
      status: () => listenStatus(controller).status,
      areaText: () => statusText.textContent ?? '',
      place: () => nearPlace,
      start: () => void start(),
      pause: () => void controller.pauseListening().then(renderState),
      stop: () => void stop(),
      record: () => void toggleRecording(),
      onFlipOn: countFlip,
    }));
  const applyLayout = (next: ListenLayout) => {
    layout = next;
    bubble.sync(next);
    root.className = `listen${next === 'focus' ? ' listen-focus-layout' : next === 'birdamp' ? ' listen-birdamp-layout' : ''}${next === 'consolidated' && !controller.welcomePending ? ' listen-two' : ''}`;
    root.dataset.layout = next;
    if (controller.welcomePending) {
      setShellSkin(null);
      root.replaceChildren(welcome);
      return;
    }
    // The header and tab bar wear BirdAmp's skin only while it is the layout here (DECISIONS.md #110).
    setShellSkin(next === 'birdamp' ? 'birdamp' : null);
    // The live views go back into "See the sound" when BirdAmp had them.
    if (next !== 'birdamp' && specBox.parentElement !== liveViews) {
      liveViews.prepend(specBox, timelineCanvas, legend);
      if (field) liveViews.insertBefore(field.el, timelineCanvas);
      waveCanvas.remove();
    }
    // BirdAmp borrows the chart for its Confidence window; elsewhere the 3D view stands in for it.
    timelineCanvas.hidden = field !== null && next !== 'birdamp';
    // These nodes live in a different parent per layout; a node has one parent, so
    // detach them first and let each branch place them.
    panel.remove();
    resultsList.remove();
    dock.remove();
    notUsualBox.remove();
    banner.remove();
    // Focus may have moved the status line under the bird; every other layout keeps it in the Ready block.
    if (readyExtras.parentElement !== readyBlock) readyBlock.insertBefore(readyExtras, lastBirdLine);
    // Focus moves the conditions note out of the panel; every other layout keeps it above Stop and Record.
    if (conditionsLine.parentElement !== panel) panel.insertBefore(conditionsLine, panel.lastElementChild);
    if (next === 'birdamp') {
      const a = getAmp();
      a.mount();
      // The Ready block stays for the states that need words (download, mic blocked, an error); the player does the rest.
      root.replaceChildren(readyBlock, a.el, credit, bubble.el);
    } else if (next === 'focus') {
      // The conditions note reads above the bird; the panel with Stop and Record is pinned above the tab bar.
      focusBlock.prepend(conditionsLine);
      focusBlock.prepend(banner);
      moreList.appendChild(resultsList);
      focusBlock.appendChild(notUsualBox);
      root.replaceChildren(readyBlock, focusBlock, helpLink, credit, panel, dock, bubble.el);
    } else {
      resultsBlock.prepend(resultsList);
      panel.insertBefore(banner, panel.lastElementChild);
      lowLine.after(notUsualBox);
      // The result cards under the panel are the list (DECISIONS.md #109).
      side.replaceChildren(resultsBlock);
      root.replaceChildren(readyBlock, panel, side, how, helpLink, credit, bubble.el);
    }
    if (wnStrip) root.prepend(wnStrip);
  };
  applyLayout(layout);

  // ---- state -----------------------------------------------------------------
  // This session's birds live in the controller, so they survive leaving Listen (DECISIONS.md #107).
  let lastResult: WindowResult | null = controller.getLastWindow();
  // Cards are kept per species and updated in place, so each window doesn't rebuild them (no flicker).
  const resultCards = keyedPool<ResultCardHandle>();
  let showLow = false;
  let raf = 0;
  let dirty = true;
  let conditionsText: string | null = null;
  let wasPaused = controller.paused;

  const setHidden = (node: HTMLElement, hidden: boolean) => {
    node.style.display = hidden ? 'none' : '';
  };

  /** How many earlier birds sit under the highlighted one, and whether that list is open. */
  let earlierCount = 0;
  let earlierOpen = false;
  const renderMoreBtn = () => {
    moreBtn.textContent = earlierOpen ? 'Hide earlier birds' : `Earlier birds (${earlierCount})`;
    moreBtn.setAttribute('aria-expanded', String(earlierOpen));
    setHidden(moreBtn, earlierCount === 0);
    moreList.hidden = !earlierOpen || earlierCount === 0;
  };
  /** The highlighted spot before any bird: what to do next, in plain words. */
  const renderFocusLatestEmpty = (listening: boolean) => {
    if (controller.getSessionHits().length > 0) return;
    const text = listening ? 'Listening… the latest bird appears here.' : 'No birds yet. Tap Start listening below.';
    if (focusLatest.textContent !== text) focusLatest.replaceChildren(el('p', { class: 'muted focus-empty' }, text));
  };

  const renderState = () => {
    const st = listenStatus(controller);
    const text = STATE_TEXT[st.status];
    const backend = controller.inference.getStatus().backend;
    // BirdNET+ V3.0 says so on the card (DECISIONS.md #133, #136), so it is clear which model is listening.
    const v3 = controller.modelId === 'v3.0';
    const engine = v3 ? 'V3.0' : backend;
    cardPillText.textContent = st.status === 'ready' && backend ? `${st.pill} · ${engine}` : st.pill;
    if (credit.dataset.model !== controller.modelId) {
      credit.dataset.model = controller.modelId;
      setBirdnetCredit(credit, controller.modelId);
    }
    cardPill.className = `model-pill card-model-pill ${st.status} tone-${st.tone}`;
    // Said once: no "Not loaded" pill under a heading that already says "Model not loaded" (DECISIONS.md #131).
    setHidden(cardPill, pillRepeatsTitle(cardPillText.textContent ?? '', text.title));
    stateIcon.textContent = st.icon;
    stateTitle.textContent = text.title;
    stateHint.textContent = st.hint ?? (st.status === 'idle' || st.status === 'loading' ? text.hint.replace(`${MODEL_SIZE_MB} MB`, `${controller.modelDownloadMb} MB`) : text.hint);
    // The admin also sees why a load failed, to test models on a phone with no developer tools (DECISIONS.md #135).
    const detail = st.status === 'error' && canManageUsers(ctx.api.user) ? controller.getModelFailure()?.detail : undefined;
    if (detail) stateHint.textContent += ` (Details: ${detail})`;
    readyBlock.dataset.status = st.status;
    root.dataset.status = st.status;
    const listening = st.status === 'listening' || st.status === 'paused';
    if (listening) removeStrip();
    setHidden(banner, !listening);
    renderBanner();
    setHidden(notUsualLine, listening || controller.getNotUsual().every((b) => b.kept));
    // Never next to Stop: the bubble shows before and after listening only (and not while BirdAmp is paused).
    const bubbleOff = listening || controller.paused;
    setHidden(bubble.el, bubbleOff);
    root.classList.toggle('has-layout-bubble', !bubbleOff);
    if (bubbleOff) bubble.close();
    // The pipeline chips only animate while the mic is on (DESIGN_GUIDE.md §7).
    pipeline.setListening(st.status === 'listening');
    setHidden(modelBar, st.status !== 'loading');
    setHidden(modelText, st.status !== 'loading');
    setHidden(micSteps, st.status !== 'mic-blocked');
    setHidden(tryAgainBtn, !(st.status === 'mic-blocked' || st.status === 'error'));
    setHidden(resumeBtn, st.status !== 'paused');
    // Ready differs per layout: Consolidated keeps the round mic button, Focus shows one giant button.
    const plainReady = st.status === 'ready' || st.status === 'offline';
    // Idle (model not loaded yet, DECISIONS.md #69) shows the same controls as Ready: the first tap loads the model.
    const canStart = st.status === 'ready' || st.status === 'offline' || st.status === 'idle';
    const noModel = st.status === 'unsupported';
    setHidden(startBtn, listening || st.status === 'loading' || st.status === 'mic-blocked' || st.status === 'error' || noModel);
    setHidden(readyExtras, listening || noModel);
    setHidden(readyBlock, listening);
    setHidden(stateRow, false);
    setHidden(stateHint, false);
    startBtn.classList.toggle('big', layout === 'focus');
    setHidden(panel, !listening);
    // The bar above the tabs is Focus's Start bar (shown below); no other layout has one.
    setHidden(dock, true);
    setHidden(focusBlock, layout !== 'focus' || !listening);
    if (layout === 'focus') {
      // The big Start page is an introduction, once per session and day (DECISIONS.md #83). After
      // it, the bird stays on screen and the controls sit above the tab bar, listening or not.
      const intro = !listening && !focusIntroDone();
      // The status line sits on the big Start page, or under the bird after it (DECISIONS.md #108).
      const home = intro ? readyBlock : focusBlock;
      if (readyExtras.parentElement !== home) {
        if (intro) readyBlock.insertBefore(readyExtras, lastBirdLine);
        else focusBlock.appendChild(readyExtras);
      }
      root.classList.toggle('focus-intro', intro);
      // States that need words (loading, mic blocked, an error) still show the state block.
      setHidden(readyBlock, listening || (!intro && (canStart || plainReady)));
      setHidden(startBtn, !intro || listening || !canStart);
      setHidden(focusBlock, intro);
      setHidden(lastBirdLine, !intro || lastBirdLine.textContent === '');
      setHidden(dock, intro || listening);
      setHidden(dockStartBtn, listening || !canStart);
      (dock.querySelector('[data-testid="dock-state"]') as HTMLElement).textContent = st.status === 'idle' ? 'Ready' : st.pill;
      dock.dataset.status = st.status;
      if (!intro) renderFocusLatestEmpty(listening);
    }
    if (layout === 'birdamp') {
      // The player has Listen; the block only speaks when there is something to say.
      const words = st.status === 'loading' || st.status === 'mic-blocked' || st.status === 'error' || st.status === 'unsupported' || st.status === 'paused';
      setHidden(readyBlock, !words);
      setHidden(startBtn, true);
      setHidden(readyExtras, true);
      setHidden(panel, true);
      setHidden(dock, true);
      setHidden(focusBlock, true);
      amp?.render();
    }
    startBtn.disabled = !canStart;
    const rec = controller.getRecordingState();
    recordBtn.textContent = rec.recording ? `■ Stop (${fmtDuration(rec.seconds)})` : '● Record';
    recordBtn.classList.toggle('recording', rec.recording);
  };

  const renderResults = () => {
    const s = settings.get();
    let low = 0;
    const listNodes: Node[] = [];
    if (lastResult) {
      const dets = selectDetections(lastResult.scores, controller.species, { threshold: s.threshold, applyGeo: lastResult.geoApplied, includeNonBird: s.includeNonBird });
      const shown = new Set(dets.map((d) => d.index));
      low = lastResult.scores.filter((x) => x.prob < s.threshold && x.prob >= LOW_FLOOR && x.inRange && (controller.species[x.index]?.isBird || s.includeNonBird)).length;
      // One card per species, newest first; a new hit moves its species to the top (src/species/recent.ts).
      const items = groupRecent(controller.getSessionHits());
      const cardFor = (g: (typeof items)[number], large = false) => {
        const opts = { confidence: g.best, time: g.lastHeard, heardTimes: g.detections.length, large, conditions: large ? conditionsText : undefined, soundOnly: g.soundOnly };
        const card = resultCards.take(g.key, () => resultCard(ctx, g.species, opts));
        card.update(opts);
        return card.el;
      };
      let latestNode: Node | null = null;
      for (const g of layout === 'focus' ? items.slice(1) : items) listNodes.push(cardFor(g));
      if (layout === 'focus') {
        const latest = items[0];
        if (latest) latestNode = cardFor(latest, true);
        earlierCount = Math.max(0, items.length - 1);
        renderMoreBtn();
      }
      if (showLow) {
        for (const x of lastResult.scores) {
          if (x.prob >= s.threshold || x.prob < LOW_FLOOR || shown.has(x.index)) continue;
          const sp = controller.species[x.index];
          if (sp && (sp.isBird || s.includeNonBird)) listNodes.push(speciesChip(sp, { confidence: x.prob, outOfRange: !x.inRange, notUsual: !x.inRange, subtitle: x.inRange ? 'below your minimum' : 'not expected here (location filter)' }));
        }
      }
      resultCards.sweep();
      if (layout === 'focus') {
        if (latestNode) syncChildren(focusLatest, [latestNode]);
        else renderFocusLatestEmpty(controller.listening);
      }
    } else resultCards.sweep();
    syncChildren(resultsList, listNodes);
    lowLine.textContent = showLow ? 'Hide sounds below your minimum' : `${low} more sound${low === 1 ? '' : 's'} below your minimum · show`;
    setHidden(lowLine, low === 0);
    setHidden(resultsEmpty, controller.getSessionHits().length > 0 || showLow);
    timeline.setThreshold(s.threshold);
    minLine.textContent = `Your minimum: ${Math.round(s.threshold * 100)}%`;
    dirty = true;
  };

  const renderNotUsual = () => {
    const birds = controller.getNotUsual().filter((b) => !b.kept);
    notUsualLine.textContent = notUsualToggleText(birds.length, showNotUsual);
    // While listening the banner carries the count; the line is for after Stop.
    setHidden(notUsualLine, birds.length === 0 || controller.listening);
    renderBanner();
    setHidden(notUsualList, !showNotUsual || birds.length === 0);
    if (!showNotUsual) return;
    notUsualList.replaceChildren(
      ...birds.flatMap((b) => {
        const sp = controller.species[b.index];
        if (!sp) return [];
        const keep = el('button', { class: 'btn small', type: 'button', 'data-testid': 'keep-sighting' }, KEEP_SIGHTING);
        keep.addEventListener('click', async () => {
          keep.disabled = true;
          keep.textContent = KEPT_SIGHTING;
          if (!(await controller.keepNotUsual(b.scientific))) {
            keep.disabled = false;
            keep.textContent = KEEP_SIGHTING;
            return;
          }
          ctx.notify({ kind: 'info', text: `${sp.common} kept. ${SOUND_ONLY_NOTE}` });
          renderResults();
          renderLastBird();
        });
        return [el('div', { class: 'not-usual-row', 'data-testid': 'not-usual-row', 'data-species': sp.scientific }, speciesChip(sp, { confidence: b.prob, subtitle: NOT_USUAL_SUBTITLE, notUsual: true }), keep)];
      }),
    );
  };

  /** Focus has no list on its Start page, so it says what the last bird was instead. */
  const renderLastBird = () => {
    const newest = groupRecent(controller.getSessionHits())[0];
    lastBirdLine.textContent = newest ? `Last bird: ${newest.species.common} · ${new Date(newest.lastHeard).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })}` : '';
    if (layout === 'focus') setHidden(lastBirdLine, controller.listening || !newest);
  };

  const onResult = (r: WindowResult) => {
    lastResult = r;
    const point: TimelinePoint = { sec: segmentBase + r.offsetSec, probs: new Map(r.scores.slice(0, 20).map((s) => [s.index, s.prob])) };
    timeline.push(point);
    // The 3D view's birds: this window's top candidates, birds only, most confident first.
    latestBirds = r.scores
      .map((s) => ({ s, sp: controller.species[s.index] }))
      .filter((x) => x.sp?.isBird)
      .sort((a, b) => b.s.prob - a.s.prob)
      .slice(0, 5)
      .map(({ s, sp }) => {
        const [red, green, blue] = speciesColor(sp.scientific).rgb;
        return { name: sp.common, scientific: sp.scientific, confidence: s.prob, rgb: [red / 255, green / 255, blue / 255] as const };
      });
    const colors = r.detections.map((d) => speciesColor(controller.species[d.index]?.scientific ?? ''));
    const names = r.detections.map((d) => controller.species[d.index]?.common ?? '');
    spectrogram.addMark({ startSec: segmentBase + r.offsetSec, endSec: segmentBase + r.offsetSec + WINDOW_SECONDS, colors, labels: names });
    holdingStill(() => {
      renderResults();
      renderLastBird();
    });
    if (layout === 'birdamp') amp?.onResult();
  };

  /**
   * While the visuals are open and on screen, the page scrolls by exactly what a change adds above them, so they
   * hold still when a new bird card arrives (DECISIONS.md #212, the iPhone app's #169). Closed, or off screen, or
   * beside the cards on a wide screen (nothing moves them there), a change shows as before.
   */
  const holdingStill = (change: () => void) => {
    const scroller = root.closest<HTMLElement>('.app-scroll');
    if (!scroller || !how.open || !how.isConnected || layout === 'birdamp') return change();
    const before = how.getBoundingClientRect();
    const view = scroller.getBoundingClientRect();
    if (before.bottom <= view.top || before.top >= view.bottom) return change();
    // The browser's own scroll anchoring (not in every Safari) would correct a second time: off for this change.
    const anchoring = scroller.style.overflowAnchor;
    scroller.style.overflowAnchor = 'none';
    change();
    const moved = how.getBoundingClientRect().top - before.top;
    if (moved !== 0) scroller.scrollTop += moved;
    scroller.style.overflowAnchor = anchoring;
  };

  const loop = () => {
    const now = spectrogram.currentTime;
    if (controller.listening) spectrogram.setLiveWindow(Math.max(0, now - WINDOW_SECONDS), now);
    // BirdAmp always shows the pictures; elsewhere they draw only while "See the sound" is open.
    if ((how.open || layout === 'birdamp') && (dirty || controller.listening)) {
      if (layout === 'birdamp') waveform.draw();
      else ensureField();
      spectrogram.draw();
      timeline.draw();
      dirty = false;
    }
    // The 3D view moves on its own (the camera drifts), so it draws every frame while it is open and on the page.
    if (field && how.open && layout !== 'birdamp') {
      if (!controller.listening && latestBirds.length && !controller.paused) latestBirds = [];
      field.draw(performance.now(), controller.listening);
    }
    if (layout === 'birdamp') amp?.tick();
    raf = requestAnimationFrame(loop);
  };
  raf = requestAnimationFrame(loop);

  // ---- actions ---------------------------------------------------------------
  let hideHint: () => void = () => undefined;
  /** The bubble after Start (Sabih's approved mockup, Nov 15): 3 s, pointing at the ⇅ Flip that this layout shows. */
  const offerFlipHint = () => {
    hideHint();
    const target: [HTMLElement | null, HTMLElement | null] =
      layout === 'birdamp' ? [root.querySelector<HTMLElement>('[data-testid="ba-flip"]'), null] : [panelFlip.el, panel];
    if (target[0]) hideHint = showFlipHint(target[0], target[1]);
  };
  const start = async () => {
    const fresh = !controller.paused;
    startBtn.disabled = true;
    dockStartBtn.disabled = true;
    try {
      // After BirdAmp's pause the session carries on, so the pictures keep their history (DECISIONS.md #110).
      if (controller.paused) segmentBase = spectrogram.currentTime;
      else {
        segmentBase = 0;
        waveform.reset();
        latestBirds = [];
        field?.reset();
        spectrogram.reset();
        timeline.reset();
      }
      status.textContent = controller.inference.getStatus().state === 'ready' ? 'Starting microphone…' : 'Loading the model, then the mic…';
      markFocusIntroDone(); // the Focus introduction has done its job for this session (DECISIONS.md #83)
      await controller.startListening();
      renderConditions(null);
      status.textContent = `Listening at ${controller.engine.contextSampleRate ?? '?'} Hz${controller.engine.contextSampleRate !== 48000 ? ' (resampling to 48 kHz)' : ''}`;
      pipeline.setResampling(controller.engine.contextSampleRate !== 48000);
      // Once per listen, not on BirdAmp's carry-on after Pause; after the panel has been laid out.
      if (fresh && !disposed) requestAnimationFrame(() => requestAnimationFrame(() => !disposed && controller.listening && offerFlipHint()));
    } catch {
      // The state block (title, hint, steps) and the toast already say why; a third copy on the status line would repeat it.
      status.textContent = '';
    } finally {
      dockStartBtn.disabled = false;
      renderState();
    }
  };
  const stop = async () => {
    await controller.stopListening();
    status.textContent = 'Stopped.';
    renderState();
  };
  startBtn.addEventListener('click', () => void start());
  dockStartBtn.addEventListener('click', () => void start());
  tryAgainBtn.addEventListener('click', () => {
    // After a failed model download there is nothing to start: fetch the model again first.
    if (controller.inference.getStatus().state === 'error') {
      void controller.loadModel().then((ok) => {
        renderState();
        if (ok) void start();
      });
      return;
    }
    void start();
  });
  stopBtn.addEventListener('click', () => void stop());
  resumeBtn.addEventListener('click', () => void controller.resumeListening().then(renderState));
  /** ● Record on the panel and BirdAmp's ● REC key (DECISIONS.md #119): the same recording, saved to Recordings. */
  const toggleRecording = async () => {
    if (controller.getRecordingState().recording) {
      const rec = await controller.stopRecording();
      if (rec) ctx.notify({ kind: 'info', text: `Saved “${rec.name}” (${fmtDuration(rec.durationSec)}). Find it under Recordings.` });
    } else controller.startRecording();
    renderState();
  };
  recordBtn.addEventListener('click', () => void toggleRecording());
  notUsualLine.addEventListener('click', () => {
    showNotUsual = !showNotUsual;
    renderNotUsual();
  });
  lowLine.addEventListener('click', () => {
    showLow = !showLow;
    renderResults();
  });
  moreBtn.addEventListener('click', () => {
    earlierOpen = !earlierOpen;
    renderMoreBtn();
  });

  // ---- What's new (DECISIONS.md #112) -------------------------------------------
  // One quiet strip at the top of Listen, once per announcement and visit; never over the welcome or while listening.
  const offerWhatsNew = () => {
    if (wnStrip || disposed || controller.welcomePending || controller.listening || controller.paused) return;
    void ctx.whatsNew.ready().then(() => {
      if (wnStrip || disposed || controller.welcomePending || controller.listening || controller.paused) return;
      const audience = audienceOf(ctx.api.user);
      const entry = ctx.whatsNew.pick(audience, layout);
      const text = entry && audience ? entry.strip?.[audience] : undefined;
      if (!entry || !audience || !text) return;
      ctx.whatsNew.markSeen(entry.id); // seen the moment it appears
      wnStrip = whatsNewStrip(
        text,
        () => {
          openWhatsNewCards(entry, audience, {
            onMute: () => ctx.whatsNew.setMuted(true),
            onSignUp: () => (location.hash = hrefFor({ name: 'signup' })),
            onSignIn: () => (location.hash = hrefFor({ name: 'signin' })),
            onTryBirdAmp: () => settings.update({ listenLayout: 'birdamp' }),
            onUseSmallerModel: () => settings.update({ birdnetModel: 'v2.4' }),
          });
          removeStrip();
        },
        () => (wnStrip = null),
        entry.icon,
      );
      root.prepend(wnStrip);
    });
  };
  const removeStrip = () => {
    wnStrip?.remove();
    wnStrip = null;
  };

  // ---- subscriptions ---------------------------------------------------------
  subs.push(
    controller.on('chunk', (c) => {
      waveform.push(c);
      spectrogram.push(c);
      dirty = true;
    }),
    controller.on('level', (l) => {
      (level.firstElementChild as HTMLElement).style.width = `${Math.min(100, Math.round(Math.sqrt(l) * 140))}%`;
      if (layout === 'birdamp') amp?.setLevel(l);
    }),
    controller.on('window-result', onResult),
    controller.on('not-usual', () => holdingStill(renderNotUsual)),
    controller.on('conditions', (a) => {
      conditionsText = a ? a.title : null;
      renderConditions(a);
    }),
    controller.on('stage', (s) => pipeline.pulse(s)),
    controller.on('model', (s) => {
      renderModelProgress(s);
      renderState();
    }),
    controller.on('stats', (st) => {
      timer.textContent = fmtDuration(st.elapsedSec);
      amp?.setClock(st.elapsedSec);
      if (st.paused !== wasPaused) {
        wasPaused = st.paused;
        renderState();
      }
      if (controller.getRecordingState().recording) renderState();
    }),
    controller.on('recording', renderState),
    controller.on('engine', renderState),
    controller.on('welcome', () => {
      // "Start identifying" took the layer down: put the layout back and show the loading state.
      applyLayout(layout);
      offerWhatsNew(); // a brand-new visitor sees the strip right after the welcome (Sabih's option 2)
      renderLastBird();
      renderResults();
      renderState();
    }),
    controller.on('wakelock', (w) => {
      wakeLine.textContent = w === 'active' ? 'Screen stays on' : w === 'unsupported' ? 'Keep the screen on yourself' : w === 'failed' ? 'Could not keep the screen on' : '';
    }),
    controller.on('location', () => {
      resolvePlace();
      renderBanner();
      renderState(); // the no-location note depends on the location and on the layout
    }),
    settings.on('change', () => {
      // Switching layout rearranges the same nodes; the mic and the analysis keep running.
      if (chosenLayout() !== layout) {
        applyLayout(chosenLayout());
        renderLastBird();
      }
      resolvePlace();
      renderResults();
      renderState();
    }),
  );
  // Signing in or out (or being approved) shows or hides BirdAmp (DECISIONS.md #110).
  subs.push(
    ctx.api.on('change', (u) => {
      bubble.setMember(isMember(u));
      if (chosenLayout() !== layout) {
        applyLayout(chosenLayout());
        renderLastBird();
        renderResults();
      }
      renderState();
    }),
  );
  if (typeof window !== 'undefined') {
    const onlineHandler = () => renderState();
    window.addEventListener('online', onlineHandler);
    window.addEventListener('offline', onlineHandler);
    subs.push(() => {
      window.removeEventListener('online', onlineHandler);
      window.removeEventListener('offline', onlineHandler);
    });
  }

  // Focus pins the panel or the start bar above the tab bar; keep that much room at the end of the page.
  const updateBarSpace = () => {
    root.style.setProperty('--focus-bar-h', `${Math.max(panel.offsetHeight, dock.offsetHeight)}px`);
    // The bubble floats just above the dock or Start bar when one is showing, else just above the tab bar.
    root.style.setProperty('--bubble-lift', `${dock.offsetHeight}px`);
  };
  const barObserver = typeof ResizeObserver === 'undefined' ? null : new ResizeObserver(updateBarSpace);
  barObserver?.observe(panel);
  barObserver?.observe(dock);
  subs.push(() => barObserver?.disconnect());

  // Initial state
  {
    renderMoreBtn();
    renderModelProgress(controller.inference.getStatus());
    resolvePlace();
    renderConditions(controller.getConditions());
    if (controller.listening) status.textContent = 'Listening…';
    renderState();
    renderResults();
    renderLastBird();
    renderNotUsual();
    offerWhatsNew();
  }

  return {
    el: root,
    dispose() {
      disposed = true;
      cancelAnimationFrame(raf);
      for (const u of subs) u();
      resultCards.clear();
      pipeline.dispose();
      bubble.dispose();
      amp?.dispose();
      field?.dispose();
      hideHint();
      panelFlip.dispose();
      setShellSkin(null);
    },
  };
}
