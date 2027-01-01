import * as fs from 'node:fs';
import { devices, expect, test, type Page } from '@playwright/test';

/**
 * A bird at the fake microphone (playwright.config.ts plays BirdNET's sample redpoll on a loop): start listening in
 * whatever layout is showing, wait for the first result card, then stop. Replaces the removed "Try the sample clip"
 * (DECISIONS.md #117).
 */
async function hearBird(page: Page): Promise<void> {
  const big = page.getByTestId('start-stop');
  // Focus after its introduction has its Start in the bar above the tabs.
  const start = (await big.isVisible()) ? big : page.getByTestId('dock-start');
  await start.click();
  await expect(page.getByTestId('model-status')).toContainText('Listening', { timeout: 200_000 });
  await expect(page.getByTestId('result-card').first()).toBeAttached({ timeout: 120_000 });
  await page.getByTestId('stop').click();
  await expect(page.getByTestId('model-status')).not.toContainText('Listening');
}

/**
 * Most tests below were written for the Consolidated layout. The app now opens in
 * Focus on first run (DECISIONS.md #63), so pages from the default fixture start in
 * Consolidated unless the test stored its own settings; the first-run test below
 * uses a fresh context to check the real default.
 */
test.beforeEach(async ({ page }) => {
  await page.addInitScript(returningVisitor);
});

/** Tap the light / dark switch and wait for its eclipse to finish (about 1.8 s; DECISIONS.md #143). */
async function switchTheme(page: Page): Promise<void> {
  const before = await page.evaluate(() => document.documentElement.getAttribute('data-theme'));
  await page.getByTestId('theme-toggle').click();
  await expect(page.locator('html')).not.toHaveAttribute('data-theme', before ?? '');
  await expect(page.locator('html')).not.toHaveAttribute('data-eclipse', /.*/);
}

/**
 * A phone that has used Birdbrain before: stored settings and the "model wanted" flag. Without
 * them a fresh context is a first visit and Listen shows the welcome layer instead of the model
 * (DECISIONS.md #68). Tests that open their own context and need the usual Listen screen add this.
 */
function returningVisitor(): void {
  if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated' }));
  localStorage.setItem('birdbrain.model.v1', 'wanted');
  localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
  // What's new pop-ups off (DECISIONS.md #112), so other tests see Listen as before; the What's new tests start clean.
  if (!localStorage.getItem('birdbrain.whatsnew.v1')) localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
}

/**
 * A stand-in for the account bird list (DECISIONS.md #139): `/v1/me/birds`, `/birds/sync`, device forget and
 * `/v1/me/sharing`, kept in memory. `sets` holds each device's birds; route it after any catch-all abort.
 */
async function birdServer(page: Page, start: { sharing?: boolean | null; sets?: Record<string, Array<{ sci: string; lastSeen: string }>>; labels?: Record<string, string> } = {}) {
  const state = { sharing: start.sharing ?? null, sets: new Map(Object.entries(start.sets ?? {})), labels: new Map(Object.entries(start.labels ?? {})), syncs: [] as Array<Record<string, unknown>>, forgot: [] as string[] };
  const view = () => {
    const best = new Map<string, string>();
    for (const set of state.sets.values()) for (const b of set) if (!best.has(b.sci) || b.lastSeen > best.get(b.sci)!) best.set(b.sci, b.lastSeen);
    return { sharing: state.sharing, species: [...best].map(([sci, lastSeen]) => ({ sci, lastSeen })), devices: [...state.sets].map(([id, set]) => ({ id, label: state.labels.get(id) ?? 'Device', count: set.length, syncedAt: Date.UTC(2026, 10, 20) })) };
  };
  const reply = (route: import('@playwright/test').Route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(view()) });
  await page.route(/\/v1\/me\/birds$/, reply);
  await page.route(/\/v1\/me\/birds\/sync$/, (route) => {
    const body = JSON.parse(route.request().postData() ?? '{}');
    state.syncs.push(body);
    state.sets.set(body.deviceId, body.species);
    state.labels.set(body.deviceId, body.label);
    return reply(route);
  });
  await page.route(/\/v1\/me\/birds\/devices\/[^/]+\/forget$/, (route) => {
    const id = decodeURIComponent(/devices\/([^/]+)\/forget$/.exec(route.request().url())![1]);
    state.forgot.push(id);
    state.sets.delete(id);
    return reply(route);
  });
  await page.route(/\/v1\/me\/sharing$/, (route) => {
    state.sharing = JSON.parse(route.request().postData() ?? '{}').on;
    return reply(route);
  });
  return state;
}

/** Requests for model files (any host): the welcome layer must not cause any. `labels.json` is the species list, bundled with the app and loaded at startup by design. */
const MODEL_FILE = /\/models\/birdnet-v2\.4\/(?!labels\.json).*\.(bin|json)(\?|$)/;

test('first visit: the welcome layer shows before any download, the tabs work behind it, and a choice is remembered', async ({ browser }) => {
  // No service worker here: requests it handles never reach page.route(), and the model is fetched inside the Web Worker.
  const context = await browser.newContext({ ...devices['iPhone 13'], serviceWorkers: 'block' });
  const page = await context.newPage();
  let modelRequests = 0;
  await page.route(MODEL_FILE, (route) => {
    modelRequests++;
    return route.continue();
  });
  // Every text the Listen panel shows under its progress bar, in order (the download is quick from localhost).
  await page.addInitScript(() => {
    const seen: string[] = [];
    const values: number[] = [];
    (window as unknown as { __modelTexts: string[] }).__modelTexts = seen;
    (window as unknown as { __modelValues: number[] }).__modelValues = values;
    const record = () => {
      const t = document.querySelector('[data-testid="model-text"]')?.textContent ?? '';
      if (t && seen[seen.length - 1] !== t) seen.push(t);
      const v = Number(document.querySelector('[data-testid="model-progress"]')?.getAttribute('aria-valuenow') ?? 'NaN');
      if (!Number.isNaN(v) && values[values.length - 1] !== v) values.push(v);
    };
    document.addEventListener('DOMContentLoaded', () => new MutationObserver(record).observe(document.body, { subtree: true, childList: true, characterData: true }));
  });
  await page.goto('./');
  const welcome = page.getByTestId('welcome');
  await expect(welcome).toBeVisible();
  // The welcome from the mockup (DECISIONS.md #94): photo with its credit, title, pitch, three lines, two account buttons.
  await expect(welcome.getByRole('heading', { name: 'Who’s singing out there?' })).toBeVisible();
  await expect(welcome.getByRole('img', { name: 'A song thrush standing on a mossy stump' })).toBeVisible();
  await expect.poll(() => welcome.getByRole('img').evaluate((i: HTMLImageElement) => i.complete && i.naturalWidth > 0), { message: 'the bundled photo loads' }).toBe(true);
  // The credit is plain text, so a tap near the photo stays in the app (DECISIONS.md #233); its link is in How it works.
  await expect(welcome.locator('figcaption')).toHaveText('Song thrush: Dion Art, CC BY-SA 4.0');
  await expect(welcome.locator('figure a')).toHaveCount(0);
  await expect(welcome).toContainText('Birdbrain listens and tells you which birds are singing.');
  await expect(welcome).toContainText('once the 78 MB bird model is downloaded.');
  await expect(welcome).toContainText('An account is optional.');
  await expect(welcome).toContainText('ready as soon as you confirm your email');
  await expect(page.getByTestId('welcome-start')).toHaveText('Start identifying');
  await expect(page.getByTestId('welcome-signin')).toHaveText('Sign in');
  await expect(page.getByTestId('welcome-signup')).toHaveText('Create account');
  // No "Ready to work offline." on a first visit: the model is not on the phone yet.
  await expect(page.getByText('Ready to work offline.')).toHaveCount(0);
  await expect(page.getByTestId('start-stop')).toHaveCount(0); // the layer stands in for the whole screen
  await expect(page.getByTestId('model-status')).toHaveText('Not loaded');
  // The one filled button is Start identifying; the welcome fits the phone width.
  const box = await page.getByTestId('welcome-start').boundingBox();
  expect(box!.height).toBeGreaterThanOrEqual(44);
  const scroll = await page.evaluate(() => ({ sw: Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0), iw: window.innerWidth }));
  expect(scroll.sw).toBeLessThanOrEqual(scroll.iw);
  // The tabs keep working behind the layer, and the species list loads without the model.
  // Species is the second view of the Sightings tab (DECISIONS.md #209).
  await page.locator('nav.tabs').getByRole('link', { name: 'Sightings' }).click();
  await page.getByTestId('sightings-switch-species').click();
  await page.getByRole('searchbox', { name: 'Search species' }).fill('redpoll');
  await expect(page.getByTestId('species-list')).toContainText('Lesser Redpoll');
  await page.getByRole('link', { name: 'Listen' }).click();
  await expect(welcome).toBeVisible();
  // Sign in and Create account each open their own page, still with no download.
  await page.getByTestId('welcome-signin').click();
  await expect(page).toHaveURL(/#\/signin$/);
  await expect(page.getByTestId('signin-email')).toBeVisible();
  await page.goto('./#/listen');
  await page.getByTestId('welcome-signup').click();
  await expect(page).toHaveURL(/#\/signup$/);
  await expect(page.getByTestId('signup-email')).toBeVisible();
  expect(modelRequests, 'nothing downloaded before Start identifying').toBe(0);
  // Back on Listen the layer is still up (no settings were changed), and Start identifying takes it down.
  await page.goto('./#/listen');
  await expect(welcome).toBeVisible();
  await page.getByTestId('welcome-start').click();
  await expect(welcome).toHaveCount(0);
  await expect(page.locator('.listen')).toHaveAttribute('data-status', /loading|ready/);
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  expect(modelRequests).toBeGreaterThan(0);
  expect(await page.evaluate(() => localStorage.getItem('birdbrain.model.v1'))).toBe('wanted');
  // The panel showed the download in MB and the plain-words preparing step, on a real progress bar (DECISIONS.md #70).
  const texts = await page.evaluate(() => (window as unknown as { __modelTexts: string[] }).__modelTexts);
  expect(texts.some((t) => /^Downloading \d+ MB of 78 MB$/.test(t)), texts.join(' | ')).toBe(true);
  expect(texts, texts.join(' | ')).toContain('Preparing the model on this phone…');
  expect(texts.every((t) => !/BirdNET \(|backend|Warming up/.test(t)), 'no worker jargon on the panel').toBe(true);
  // The bar only moves forward, also when the location model starts (DECISIONS.md #71).
  const values = await page.evaluate(() => (window as unknown as { __modelValues: number[] }).__modelValues);
  expect(values.every((v, i) => i === 0 || v >= values[i - 1]), values.join(',')).toBe(true);
  const bar = page.getByTestId('model-progress');
  await expect(bar).toHaveAttribute('role', 'progressbar');
  await expect(bar).toHaveAttribute('aria-valuenow', '100');
  await expect(bar).toBeHidden(); // nothing left to show once the model is ready
  // A returning visitor never sees the layer again.
  await page.reload();
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await expect(page.getByTestId('welcome')).toHaveCount(0);
  await context.close();
});

test('the model loads only when needed: every tab and Account work with model requests aborted, and Start listening starts the load', async ({ browser }) => {
  const context = await browser.newContext({ ...devices['iPhone 13'], serviceWorkers: 'block' });
  const page = await context.newPage();
  // Settings stored, no flag, no cache: a returning visitor who never identified a bird (DECISIONS.md #69).
  // A manual position, so the Species tab's note is about the model and not about the missing GPS.
  await page.addInitScript(() => localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated', locationMode: 'manual', manualLat: 47.36559, manualLon: 8.524997 })));
  let modelRequests = 0;
  let allowModel = false;
  await page.route(MODEL_FILE, (route) => {
    modelRequests++;
    return allowModel ? route.continue() : route.abort();
  });
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/auth\/login$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ challenge: 'c1', expiresInSeconds: 600 }) }));

  // Settings › Account › Sign in: the sign-in page is reachable and usable.
  await page.goto('./#/settings');
  await expect(page.getByTestId('model-status')).toHaveText('Not loaded');
  await page.getByTestId('account').getByRole('link', { name: 'Sign in' }).click();
  const signin = page.getByTestId('signin-page');
  await signin.getByLabel('Email').fill('new@example.com');
  await signin.getByLabel('Password').fill('correct horse battery staple');
  await signin.getByRole('button', { name: 'Sign in' }).click();
  await expect(signin).toContainText('Enter the 6-digit code sent to new@example.com');
  // Species (bundled list), Map and Recordings all render without the model.
  await page.goto('./#/species');
  await expect(page.getByTestId('local-note')).toContainText('All species until your first identification loads the model.');
  await page.getByRole('searchbox', { name: 'Search species' }).fill('redpoll');
  await expect(page.getByTestId('species-list')).toContainText('Lesser Redpoll');
  await page.goto('./#/map');
  await expect(page.getByTestId('map')).toBeVisible();
  await page.goto('./#/recordings');
  await expect(page.getByText('Import audio file')).toBeVisible();
  // Listen: no welcome (settings are stored), the controls are there, and still nothing was requested.
  await page.goto('./#/listen');
  await expect(page.getByTestId('welcome')).toHaveCount(0);
  await expect(page.locator('.listen')).toHaveAttribute('data-status', 'idle');
  await expect(page.getByTestId('model-status')).toHaveText('Not loaded');
  await expect(page.getByTestId('start-stop')).toBeEnabled();
  await expect(page.getByTestId('demo')).toHaveCount(0); // no sample clip (DECISIONS.md #117)
  expect(modelRequests, 'no model request before an identifying action').toBe(0);

  // Start listening is an identifying action: it loads the model, then listens. (The manual position is Zürich, where
  // the location filter holds the sample redpoll back as "not usual here", so this checks the load, not a bird.)
  allowModel = true;
  await page.getByTestId('start-stop').click();
  await expect(page.getByTestId('model-status')).toContainText('Listening', { timeout: 200_000 });
  expect(modelRequests).toBeGreaterThan(0);
  await page.getByTestId('stop').click();
  await expect(page.getByTestId('model-status')).toContainText('Model ready');
  expect(await page.evaluate(() => localStorage.getItem('birdbrain.model.v1'))).toBe('wanted');
  // Next visit: the flag makes the model load at startup, so the phone is "Model ready" without a tap.
  await page.reload();
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await context.close();
});

test('first run opens Listen in Focus, and a chosen layout is kept after a reload', async ({ browser }) => {
  const context = await browser.newContext({ ...devices['iPhone 13'] });
  const page = await context.newPage();
  await page.goto('./#/listen');
  await expect(page.locator('.listen')).toHaveAttribute('data-layout', 'focus');
  await page.goto('./#/settings');
  await page.getByTestId('listen-layout-consolidated').click();
  await page.goto('./#/listen');
  await page.reload();
  await expect(page.locator('.listen')).toHaveAttribute('data-layout', 'consolidated');
  await context.close();
});

/**
 * Loads the built app, waits for the BirdNET models to load inside the Web
 * Worker, then runs inference on the sample clip that ships with the official
 * BirdNET-Analyzer TF.js export (a redpoll) and checks the result.
 */
test('loads the model and identifies the bundled BirdNET sample clip played as the microphone', async ({ page, context }) => {
  const logs: string[] = [];
  page.on('console', (m) => logs.push(`[${m.type()}] ${m.text()}`));
  page.on('pageerror', (e) => logs.push(`[pageerror] ${e.message}`));

  await page.goto('./');
  await expect(page.getByRole('heading', { name: 'Sabih’s Birdbrain' })).toBeVisible();
  await expect(page.locator('nav.tabs').getByRole('link', { name: 'Sightings' })).toBeVisible();

  const status = page.getByTestId('model-status');
  await expect(status, logs.join('\n')).toContainText('Model ready', { timeout: 200_000 });

  await hearBird(page);
  await expect(page.getByTestId('results'), logs.join('\n')).toContainText('Redpoll');

  // Offline species browser works from the bundled label list.
  // Species is the second view of the Sightings tab (DECISIONS.md #209).
  await page.locator('nav.tabs').getByRole('link', { name: 'Sightings' }).click();
  await page.getByTestId('sightings-switch-species').click();
  await page.getByRole('searchbox', { name: 'Search species' }).fill('redpoll');
  await expect(page.getByTestId('species-list')).toContainText('Lesser Redpoll');

  // The worker stores model files in the Cache API on first download.
  await page.waitForFunction(
    async () => {
      const c = await caches.open('birdnet-models-v2.4');
      return (await c.keys()).length >= 23;
    },
    null,
    { timeout: 60_000 },
  );
  // Service worker active and controlling the page after one online reload.
  await page.evaluate(() => navigator.serviceWorker.ready);
  await page.reload();
  await page.waitForFunction(() => navigator.serviceWorker.controller != null, null, { timeout: 60_000 });
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 120_000 });

  // Fully offline: shell and model come from the caches.
  await context.setOffline(true);
  await page.goto('./#/listen');
  await page.reload();
  await expect(page.getByRole('heading', { name: 'Sabih’s Birdbrain' })).toBeVisible();
  // Offline: the model still loads from the cache; the pill says so (DESIGN_GUIDE.md §7).
  await expect(page.getByTestId('model-status')).toContainText(/Offline|Model ready/, { timeout: 120_000 });
  await hearBird(page);
  await expect(page.getByTestId('results')).toContainText('Redpoll');
  await page.goto('./#/species');
  await page.getByRole('searchbox', { name: 'Search species' }).fill('chickadee');
  await expect(page.getByTestId('species-list')).toContainText('Black-capped Chickadee');
  await context.setOffline(false);
});

test('tabs, settings and map render', async ({ page }) => {
  await page.goto('./#/settings');
  // The location card is gone (DECISIONS.md #144).
  await expect(page.getByText('Location & season filter')).toHaveCount(0);
  await expect(page.getByText('Species range threshold')).toHaveCount(0);
  await expect(page.getByTestId('voice-processing')).toContainText('Voice processing: unknown');
  await expect(page.getByLabel('Low-cut filter (150 Hz)')).toBeChecked();
  await expect(page.getByTestId('threshold-help')).toContainText('Lower catches faint or distant birds but adds false IDs.');
  await page.goto('./#/listen');
  await expect(page.getByTestId('pipeline')).not.toHaveAttribute('open', /.*/);
  await expect(page.getByTestId('listen-status-line')).toContainText('Only matches 60% or more');
  await page.goto('./#/map');
  await expect(page.getByTestId('map')).toBeVisible();
  await expect(page.locator('.leaflet-control-attribution')).toContainText('OpenStreetMap');
  // Tile images must be able to send a Referer (OSM tile policy): no referrerpolicy attribute from Leaflet.
  const tile = page.locator('img.leaflet-tile').first();
  await expect(tile).toBeAttached();
  await expect(tile).not.toHaveAttribute('referrerpolicy', /./);
  await page.goto('./#/recordings');
  await expect(page.getByText('Import audio file')).toBeVisible();
});

/** Located sightings written straight into the app's IndexedDB (DECISIONS.md #72, #73 tests). */
const MAP_SIGHTINGS = (now: number) => [
  { id: 'm1', scientific: 'Poecile atricapillus', common: 'Black-capped Chickadee', lat: 41.7001, lon: -93.7002, t: now - 3_600_000 },
  { id: 'm2', scientific: 'Euphagus carolinus', common: 'Rusty Blackbird', lat: 41.7012, lon: -93.6991, t: now - 2 * 3_600_000 },
  { id: 'm3', scientific: 'Poecile atricapillus', common: 'Black-capped Chickadee', lat: 41.7203, lon: -93.7198, t: now - 3 * 3_600_000 },
  { id: 'm4', scientific: 'Dryobates villosus', common: 'Hairy Woodpecker', lat: 41.8, lon: -93.6, t: now - 4 * 86_400_000 },
];

/** With `withRecording`, the newest chickadee (m1) also has a saved recording, `rec-m1` (DECISIONS.md #75). */
async function seedSightings(page: import('@playwright/test').Page, withRecording = false): Promise<void> {
  // The app creates the database on start; wait for it, then add rows without changing its version.
  await expect.poll(() => page.evaluate(async () => (await indexedDB.databases()).some((d) => d.name === 'sabihs-birdbrain'))).toBe(true);
  const rows = MAP_SIGHTINGS(Date.now()).map((s) => ({ id: s.id, label: `${s.scientific}_${s.common}`, scientific: s.scientific, common: s.common, firstTime: s.t, lastTime: s.t, peakConfidence: 0.8, hits: 2, lat: s.lat, lon: s.lon, accuracy: 10, fixTime: s.t, recordingId: withRecording && s.id === 'm1' ? 'rec-m1' : null, offsetSec: withRecording && s.id === 'm1' ? 0 : null, source: 'live', sessionId: 'e2e', peakDetectionId: `d-${s.id}` }));
  const m1 = MAP_SIGHTINGS(Date.now())[0];
  await page.evaluate(
    ([rs, rec]) =>
      new Promise<void>((resolve, reject) => {
        const req = indexedDB.open('sabihs-birdbrain');
        req.onsuccess = () => {
          const tx = req.result.transaction(rec ? ['sightings', 'recordings'] : ['sightings'], 'readwrite');
          for (const r of rs) tx.objectStore('sightings').put(r);
          if (rec) tx.objectStore('recordings').put({ ...rec, blob: new Blob([new Uint8Array(44)], { type: 'audio/wav' }) });
          tx.oncomplete = () => {
            req.result.close();
            resolve();
          };
          tx.onerror = () => reject(tx.error);
        };
        req.onerror = () => reject(req.error);
      }),
    [rows, withRecording ? { id: 'rec-m1', createdAt: m1.t, name: 'E2E clip', durationSec: 3, sampleRate: 48000, bytes: 44, source: 'mic', lat: m1.lat, lon: m1.lon, accuracy: 10, fixTime: m1.t, summary: [], analyzedAt: null } : null] as const,
  );
}

const NOMINATIM = /^https:\/\/nominatim\.openstreetmap\.org\/reverse\?/;

/**
 * Stub for Nominatim reverse (DECISIONS.md #73), in the jsonv2 shape seen live. The seeded sightings
 * make three areas, centred (oldest sighting first) on 41.800,-93.600, 41.720,-93.720 and
 * 41.701,-93.699 (m1 is 150 m from m2, so they share one): a park, a road, and nothing.
 */
function nominatimFixture(url: string): unknown {
  const q = new URL(url).searchParams;
  const at = `${q.get('lat')},${q.get('lon')}`;
  if (at === '41.701,-93.699') return { category: 'leisure', type: 'park', name: 'Prairie Test Park', display_name: 'Prairie Test Park, Johnston, Polk County, Iowa, United States', address: { leisure: 'Prairie Test Park', town: 'Johnston', county: 'Polk County', state: 'Iowa', country: 'United States' } };
  if (at === '41.720,-93.720') return { category: 'highway', type: 'residential', name: 'Creek Test Road', address: { road: 'Creek Test Road', town: 'Johnston', state: 'Iowa' } };
  return { error: 'Unable to geocode' };
}

test('Map tab: no filter card; Birds and Places (1 km areas) cards under the map, tap zooms and fades, Show all, Nominatim only for Places, 320 px in both themes', async ({ browser }) => {
  const context = await browser.newContext({ ...devices['iPhone 13'], serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  // No real network for photos or places in this test.
  await page.route(/wikipedia\.org|wikimedia\.org/, (route) => route.abort());
  const geocodeCalls: Array<{ url: string; at: number }> = [];
  await page.route(NOMINATIM, async (route) => {
    const req = route.request();
    geocodeCalls.push({ url: req.url(), at: Date.now() });
    expect(req.method()).toBe('GET');
    await route.fulfill({ status: 200, contentType: 'application/json', headers: { 'Access-Control-Allow-Origin': '*' }, body: JSON.stringify(nominatimFixture(req.url())) });
  });
  await page.goto('./#/settings');
  await seedSightings(page);
  await page.goto('./#/map');
  await expect(page.getByTestId('map')).toBeVisible();
  // The old Species / From / To filter card is gone.
  await expect(page.getByLabel('Filter by species')).toHaveCount(0);
  await expect(page.getByLabel('From date')).toHaveCount(0);
  await expect(page.getByText(/located sightings shown/)).toHaveCount(0);

  // Birds view (the default): one card per species, newest first.
  const tabs = page.getByRole('tablist', { name: 'Cards under the map' });
  await expect(tabs.getByRole('tab', { name: 'Birds' })).toHaveAttribute('aria-selected', 'true');
  const birdCards = page.getByTestId('map-bird-card');
  await expect(birdCards).toHaveCount(3);
  expect(await birdCards.evaluateAll((els) => els.map((e) => e.getAttribute('data-species')))).toEqual(['Poecile atricapillus', 'Euphagus carolinus', 'Dryobates villosus']);
  await expect(birdCards.first()).toContainText('Black-capped Chickadee');
  await expect(birdCards.first()).toContainText(/2 sightings · last /);
  await expect(birdCards.nth(1)).toContainText(/1 sighting · /);
  await expect(page.getByTestId('map-count')).toHaveText('3 species · 4 sightings with a location');
  for (const box of await Promise.all((await birdCards.all()).map((c) => c.boundingBox()))) expect(box!.height).toBeGreaterThanOrEqual(44);
  expect(geocodeCalls, 'nothing goes to Nominatim from the Birds view').toHaveLength(0);

  // Tap a bird: map zooms to its sightings, the others fade, its sightings become photo pins, nothing opens (#75).
  await page.getByTestId('map-bird-card').filter({ hasText: 'Black-capped Chickadee' }).click();
  await expect(page.getByTestId('map')).toHaveAttribute('data-focus', 'bird:Poecile atricapillus');
  await expect(page.getByTestId('map-bird-pin')).toHaveCount(2);
  await expect(page.locator('.leaflet-popup')).toHaveCount(0);
  await expect(page.getByTestId('map-count')).toContainText('Showing Black-capped Chickadee · Show all');
  await expect(page.getByTestId('map-bird-card').first()).toHaveAttribute('aria-pressed', 'true');
  // Show all resets.
  await page.getByTestId('map-show-all').click();
  await expect(page.getByTestId('map')).not.toHaveAttribute('data-focus', /./);
  await expect(page.getByTestId('map-bird-pin')).toHaveCount(0);
  await expect(page.getByTestId('map-count')).toHaveText('3 species · 4 sightings with a location');
  // Tap twice: the species page.
  const rusty = page.getByTestId('map-bird-card').filter({ hasText: 'Rusty Blackbird' });
  await rusty.click();
  await expect(page.getByTestId('map')).toHaveAttribute('data-focus', 'bird:Euphagus carolinus');
  await page.getByTestId('map-bird-card').filter({ hasText: 'Rusty Blackbird' }).click();
  await expect(page).toHaveURL(/#\/species\/Euphagus%20carolinus$/);
  expect(geocodeCalls).toHaveLength(0);

  // Places view: three areas at once (coordinates first), then a name per area, one request at a time.
  await page.goto('./#/map');
  await page.getByRole('tab', { name: 'Places' }).click();
  const placeCards = page.getByTestId('map-place-card');
  await expect(placeCards).toHaveCount(3);
  expect(await placeCards.evaluateAll((els) => els.map((e) => e.getAttribute('data-place')))).toEqual(['41.701,-93.699', '41.720,-93.720', '41.800,-93.600']);
  await expect(page.getByTestId('map-count')).toHaveText('3 areas · each about 1 km across');
  await expect(placeCards.nth(0)).toContainText('Prairie Test Park', { timeout: 15_000 });
  await expect(placeCards.nth(1)).toContainText('Creek Test Road', { timeout: 15_000 });
  await expect(placeCards.nth(2)).toHaveAttribute('data-named', 'false');
  await expect(page.getByTestId('map-place-looking')).toHaveCount(0, { timeout: 15_000 });
  await expect(placeCards.nth(0)).toContainText('Johnston, Iowa');
  await expect(placeCards.nth(0)).toContainText('2 sightings · 2 species');
  await expect(placeCards.nth(0).locator('.map-pill')).toHaveCount(2);
  await expect(placeCards.nth(1)).toContainText('1 sighting · 1 species');
  // Nominatim had no name: the area still lists, with its coordinates.
  await expect(placeCards.nth(2)).toContainText('Near 41.800, −93.600');
  await expect(page.getByText('Other spots')).toHaveCount(0);
  await expect(page.getByTestId('map-places-status')).toBeHidden();
  await expect(page.getByTestId('places-credit')).toContainText('Place names: © OpenStreetMap contributors');
  // Only the rounded centres, 1.1 s apart.
  expect(geocodeCalls).toHaveLength(3);
  for (const c of geocodeCalls) expect(c.url).toMatch(/^https:\/\/nominatim\.openstreetmap\.org\/reverse\?format=jsonv2&lat=-?\d+\.\d{3}&lon=-?\d+\.\d{3}&zoom=17&addressdetails=1$/);
  for (let i = 1; i < geocodeCalls.length; i++) expect(geocodeCalls[i].at - geocodeCalls[i - 1].at).toBeGreaterThanOrEqual(1000);
  // Tap an area: the map fits it, the dashed 1 km circle, the others faded.
  await placeCards.nth(0).click();
  await expect(page.getByTestId('map')).toHaveAttribute('data-focus', 'place:41.701,-93.699');
  await expect(page.locator('.map-marker-selected')).toHaveCount(2);
  await expect(page.locator('path.place-outline')).toHaveCount(1);
  await expect(page.locator('path.place-outline')).toHaveAttribute('stroke-dasharray', '6 5');
  await expect(page.getByTestId('map-count')).toContainText('Showing Prairie Test Park · Show all');
  // The choice is remembered, and a second visit uses the cache (no new request).
  await page.goto('./#/listen');
  await page.goto('./#/map');
  await expect(page.getByRole('tab', { name: 'Places' })).toHaveAttribute('aria-selected', 'true');
  await expect(page.getByTestId('map-place-card').first()).toContainText('Prairie Test Park');
  await expect(page.getByTestId('map-place-card')).toHaveCount(3);
  expect(geocodeCalls).toHaveLength(3);
  await context.close();

  // Busy server while online: the areas still list with their coordinates, a plain line and a Retry.
  const busyCtx = await browser.newContext({ ...devices['iPhone 13'], serviceWorkers: 'block' });
  const busy = await busyCtx.newPage();
  await busy.addInitScript(returningVisitor);
  await busy.route(/wikipedia\.org|wikimedia\.org/, (route) => route.abort());
  let busyCalls = 0;
  await busy.route(NOMINATIM, (route) => {
    busyCalls++;
    return route.fulfill({ status: 503, headers: { 'Access-Control-Allow-Origin': '*' }, body: '' });
  });
  await busy.goto('./#/settings');
  await seedSightings(busy);
  await busy.goto('./#/map');
  await busy.getByRole('tab', { name: 'Places' }).click();
  await expect(busy.getByTestId('map-places-status')).toContainText('Place names are busy, try again later.');
  await expect(busy.getByTestId('map-places-status')).not.toContainText('need a connection');
  await expect(busy.getByTestId('map-places-retry')).toBeVisible();
  await expect(busy.getByTestId('map-place-card')).toHaveCount(3);
  await expect(busy.getByTestId('map-place-card').first()).toContainText('Near 41.701, −93.699');
  expect(busyCalls, 'the queue stops at the first failure').toBe(1);
  await busyCtx.setOffline(true);
  await busy.getByRole('tab', { name: 'Birds' }).click();
  await expect(busy.getByTestId('map-bird-card')).toHaveCount(3);
  await busyCtx.close();

  // Offline (navigator.onLine false): the connection line, nothing sent, the areas still listed.
  const offCtx = await browser.newContext({ ...devices['iPhone 13'], serviceWorkers: 'block' });
  const off = await offCtx.newPage();
  await off.addInitScript(returningVisitor);
  await off.route(/wikipedia\.org|wikimedia\.org|tile\.openstreetmap\.org/, (route) => route.abort());
  let offCalls = 0;
  await off.route(NOMINATIM, (route) => {
    offCalls++;
    return route.abort();
  });
  await off.goto('./#/settings');
  await seedSightings(off);
  await offCtx.setOffline(true);
  await off.goto('./#/map');
  await off.getByRole('tab', { name: 'Places' }).click();
  await expect(off.getByTestId('map-places-status')).toContainText('Place names need a connection; Birds still works.');
  await expect(off.getByTestId('map-place-card')).toHaveCount(3);
  expect(offCalls).toBe(0);
  await offCtx.close();

  // 320 px, both themes: nothing wider than the screen in either view.
  const narrow = await browser.newContext({ viewport: { width: 320, height: 740 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, serviceWorkers: 'block' });
  const np = await narrow.newPage();
  await np.addInitScript(returningVisitor);
  await np.route(/wikipedia\.org|wikimedia\.org/, (route) => route.abort());
  await np.route(NOMINATIM, (route) => route.fulfill({ status: 200, contentType: 'application/json', headers: { 'Access-Control-Allow-Origin': '*' }, body: JSON.stringify(nominatimFixture(route.request().url())) }));
  await np.goto('./#/settings');
  await seedSightings(np);
  for (const theme of ['dark', 'light']) {
    if (theme === 'light') await switchTheme(np);
    expect(await np.evaluate(() => document.documentElement.getAttribute('data-theme'))).toBe(theme);
    await np.goto('./#/map');
    for (const v of ['Birds', 'Places']) {
      await np.getByRole('tab', { name: v }).click();
      await expect(np.getByTestId(v === 'Birds' ? 'map-bird-card' : 'map-place-card').first()).toBeVisible();
      if (v === 'Places') await expect(np.getByTestId('map-place-card').first()).toContainText('Prairie Test Park', { timeout: 15_000 });
      const widths = await np.evaluate(() => ({
        view: document.querySelector('main.view')!.scrollWidth,
        right: Math.max(...[...document.querySelectorAll('[data-testid="map-bird-card"], [data-testid="map-place-card"], [data-testid="map-cards-switch"]')].map((c) => c.getBoundingClientRect().right)),
      }));
      expect(widths.view, `${theme} ${v} view at 320px`).toBeLessThanOrEqual(320);
      expect(widths.right, `${theme} ${v} cards at 320px`).toBeLessThanOrEqual(320);
    }
    await np.goto('./#/settings');
  }
  await narrow.close();
});

/**
 * Height of the old details popup (bird card tap → the newest sighting's full popup) on the Map tab
 * at 375 × 812, measured on main at 3a4e07e before #75 with these seeded sightings (dark theme):
 * 303 px, already capped by its maxHeight (map height − 90). The compact card must stay ≤ 55 % of it.
 */
const OLD_MAP_POPUP_PX = 303;

/** Leaflet auto-pans (animated) to bring an opened card inside the map; wait until it is fully inside. */
async function waitForCardInsideMap(page: import('@playwright/test').Page): Promise<void> {
  await expect
    .poll(
      async () => {
        const m = (await page.getByTestId('map').boundingBox())!;
        const c = await page.locator('.leaflet-popup.compact-popup').boundingBox();
        return !!c && c.x >= m.x && c.y >= m.y && c.x + c.width <= m.x + m.width;
      },
      { timeout: 5_000 },
    )
    .toBe(true);
}

test('Map tab photo pins: a bird card shows round photo pins and no popup; a pin opens the compact card; Details, Show all, dot tap, 320 px in both themes (DECISIONS.md #75)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 812 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  await page.route(/wikipedia\.org|wikimedia\.org|tile\.openstreetmap\.org|nominatim\.openstreetmap\.org/, (route) => route.abort());
  await page.goto('./#/settings');
  await seedSightings(page, true);
  await page.goto('./#/map');
  await expect(page.getByTestId('map-bird-card')).toHaveCount(3);
  // Show all: plain dots only.
  await expect(page.getByTestId('map-bird-pin')).toHaveCount(0);

  // Card tap: one photo pin per located sighting of that bird, the newest larger, no popup, the hint for 4 s.
  await page.getByTestId('map-bird-card').filter({ hasText: 'Black-capped Chickadee' }).click();
  const pins = page.getByTestId('map-bird-pin');
  await expect(pins).toHaveCount(2);
  await expect(page.locator('.leaflet-popup')).toHaveCount(0);
  await expect(page.getByTestId('map-hint')).toHaveText('Tap the bird for details');
  await expect(page.getByTestId('map-hint')).toHaveAttribute('aria-live', 'polite');
  const newest = page.locator('[data-testid="map-bird-pin"][data-newest="true"]');
  await expect(newest).toHaveCount(1);
  await expect(newest).toHaveAttribute('data-sighting', 'm1');
  await expect(newest).toHaveAttribute('role', 'button');
  await expect(newest).toHaveAttribute('tabindex', '0');
  await expect(newest).toHaveAttribute('aria-label', /^Black-capped Chickadee, .+\. Show details$/);
  const sizes = await pins.evaluateAll((els) => els.map((e) => ({ id: (e as HTMLElement).dataset.sighting, w: e.querySelector('.bird-pin')!.getBoundingClientRect().width })));
  expect(sizes.find((p) => p.id === 'm1')!.w).toBeCloseTo(52, 1);
  expect(sizes.find((p) => p.id === 'm3')!.w).toBeCloseTo(40, 1);
  // The ring is the species colour, set through the CSSOM (no style attribute is allowed by the CSP).
  const ring = await newest.evaluate((e) => ({ border: getComputedStyle(e.querySelector('.bird-pin')!).borderTopColor, styleAttr: e.querySelector('.bird-pin')!.getAttribute('style') }));
  expect(ring.border).toMatch(/^rgb\(/);
  expect(ring.styleAttr ?? '').toContain('--ring');
  // The photo slot shows the bird outline while Wikipedia is unreachable.
  await expect(newest.locator('.bird-pin-photo.placeholder')).toHaveCount(1);
  await expect(page.getByTestId('map-hint')).toHaveText('', { timeout: 6_000 });

  // Pin tap: the compact card, at most 55 % of the old popup's height.
  await newest.click();
  const card = page.getByTestId('compact-card');
  await expect(card).toBeVisible();
  await expect(card).toContainText('Black-capped Chickadee');
  await expect(card).toContainText(/ · \d{1,2}:\d{2}\s?[AP]M · 80%/);
  await expect(card).toContainText('41.70010, −93.70020 · ±10 m');
  for (const id of ['compact-copy', 'compact-maps', 'compact-details']) {
    const box = await page.getByTestId(id).boundingBox();
    // 44 px, less sub-pixel rounding from the map pane's transform.
    expect(box!.height, id).toBeGreaterThanOrEqual(43.5);
  }
  await expect(page.getByTestId('compact-maps')).toHaveAttribute('href', /^https:\/\/www\.google\.com\/maps\/search\/\?api=1&query=41\.700100%2C-93\.700200$/);
  await expect(page.getByTestId('compact-details')).toHaveAttribute('href', '#/recordings/rec-m1');
  const mapBox = (await page.getByTestId('map').boundingBox())!;
  await waitForCardInsideMap(page);
  const popupBox = (await page.locator('.leaflet-popup.compact-popup').boundingBox())!;
  console.log(`compact card ${popupBox.height.toFixed(1)} px vs old popup ${OLD_MAP_POPUP_PX} px (${((popupBox.height / OLD_MAP_POPUP_PX) * 100).toFixed(0)} %)`);
  expect(popupBox.height).toBeLessThanOrEqual(OLD_MAP_POPUP_PX * 0.55);
  expect(popupBox.y).toBeGreaterThanOrEqual(mapBox.y);
  expect(popupBox.x + popupBox.width).toBeLessThanOrEqual(mapBox.x + mapBox.width);
  // × closes it; the pin stays.
  await page.locator('.compact-popup .leaflet-popup-close-button').click();
  await expect(page.locator('.leaflet-popup')).toHaveCount(0);
  await expect(pins).toHaveCount(2);
  // Keyboard: Enter on a focused pin opens the card.
  await newest.focus();
  await page.keyboard.press('Enter');
  await expect(card).toBeVisible();
  await page.locator('.compact-popup .leaflet-popup-close-button').click();
  await expect(page.locator('.leaflet-popup')).toHaveCount(0);
  // The older sighting has no recording: Details falls back to the species page.
  await page.locator('[data-testid="map-bird-pin"][data-sighting="m3"]').click();
  await expect(page.getByTestId('compact-card')).toHaveAttribute('data-sighting', 'm3');
  await expect(page.getByTestId('compact-details')).toHaveAttribute('href', '#/species/Poecile%20atricapillus');

  // Show all: plain dots again, no card.
  await page.getByTestId('map-show-all').click();
  await expect(pins).toHaveCount(0);
  await expect(page.locator('.leaflet-popup')).toHaveCount(0);

  // A plain dot tapped: that bird is chosen (photo pins, others faded) and the tapped sighting's card opens.
  // After Show all, the unclustered sightings are plain SVG dots (clusters are div icons).
  const dot = page.locator('path.leaflet-interactive').first();
  await expect(dot).toBeAttached();
  // "Show all" sits under the map, so reaching it scrolled the page. Bring the map back and wait until the dot is
  // really the thing under its own middle (the scroll has settled) before tapping it.
  await page.getByTestId('map').scrollIntoViewIfNeeded();
  await expect
    .poll(() =>
      dot.evaluate((d) => {
        const r = d.getBoundingClientRect();
        return document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2) === d;
      }),
    )
    .toBe(true);
  await dot.click();
  await expect(page.getByTestId('map')).toHaveAttribute('data-focus', /^bird:/);
  const chosen = (await page.getByTestId('map').getAttribute('data-focus'))!.slice(5);
  await expect(page.getByTestId('compact-card')).toBeVisible();
  await expect(page.getByTestId('map-bird-card').first()).toHaveAttribute('data-species', chosen);
  await expect(page.getByTestId('map-bird-card').first()).toHaveAttribute('aria-pressed', 'true');
  expect(await pins.count()).toBeGreaterThan(0);
  await context.close();

  // Details on a sighting with a recording opens its sighting card in Recordings.
  const ctx2 = await browser.newContext({ viewport: { width: 375, height: 812 }, isMobile: true, hasTouch: true, serviceWorkers: 'block' });
  const p2 = await ctx2.newPage();
  await p2.addInitScript(returningVisitor);
  await p2.route(/wikipedia\.org|wikimedia\.org|tile\.openstreetmap\.org/, (route) => route.abort());
  await p2.goto('./#/settings');
  await seedSightings(p2, true);
  await p2.goto('./#/map');
  await p2.getByTestId('map-bird-card').filter({ hasText: 'Black-capped Chickadee' }).click();
  await p2.locator('[data-testid="map-bird-pin"][data-newest="true"]').click();
  await p2.getByTestId('compact-details').click();
  await expect(p2).toHaveURL(/#\/recordings\/rec-m1$/);
  await expect(p2.getByText('E2E clip', { exact: false })).toBeVisible();
  await ctx2.close();

  // 320 px, both themes: the pins and the card fit inside the map, the actions keep 44 px.
  const narrow = await browser.newContext({ viewport: { width: 320, height: 740 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, serviceWorkers: 'block' });
  const np = await narrow.newPage();
  await np.addInitScript(returningVisitor);
  await np.route(/wikipedia\.org|wikimedia\.org|tile\.openstreetmap\.org/, (route) => route.abort());
  await np.goto('./#/settings');
  await seedSightings(np, true);
  for (const theme of ['dark', 'light']) {
    if (theme === 'light') await switchTheme(np);
    expect(await np.evaluate(() => document.documentElement.getAttribute('data-theme'))).toBe(theme);
    await np.goto('./#/map');
    await np.getByTestId('map-bird-card').filter({ hasText: 'Black-capped Chickadee' }).click();
    await expect(np.getByTestId('map-bird-pin')).toHaveCount(2);
    await np.locator('[data-testid="map-bird-pin"][data-newest="true"]').click();
    await expect(np.getByTestId('compact-card')).toBeVisible();
    const m = (await np.getByTestId('map').boundingBox())!;
    await waitForCardInsideMap(np);
    const c = (await np.locator('.leaflet-popup.compact-popup').boundingBox())!;
    expect(c.x, `${theme} card left`).toBeGreaterThanOrEqual(m.x);
    expect(c.x + c.width, `${theme} card right`).toBeLessThanOrEqual(m.x + m.width);
    expect(c.y, `${theme} card top`).toBeGreaterThanOrEqual(m.y);
    for (const id of ['compact-copy', 'compact-maps', 'compact-details']) expect((await np.getByTestId(id).boundingBox())!.height, `${theme} ${id}`).toBeGreaterThanOrEqual(43.5);
    const colors = await np.getByTestId('compact-card').evaluate((e) => ({ bg: getComputedStyle(e.closest('.leaflet-popup-content-wrapper')!).backgroundColor, text: getComputedStyle(e).color }));
    expect(colors.bg, `${theme} card background follows the theme`).not.toBe(colors.text);
    expect(await np.evaluate(() => document.querySelector('main.view')!.scrollWidth), `${theme} no horizontal scroll`).toBeLessThanOrEqual(320);
    await np.goto('./#/settings');
  }
  await narrow.close();
});

/** A plain SVG photo of the given size, served in place of a Wikipedia image. */
function svgPhoto(width: number, height: number, fill: string): string {
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}"><rect width="100%" height="100%" fill="${fill}"/></svg>`;
}

test('a tap on a bird’s picture makes it larger and never leaves the app; its credit is plain text (DECISIONS.md #233)', async ({ page }) => {
  await page.addInitScript(returningVisitor);
  const thumb = (w: number) => `https://thumb.wikimedia.org/wikipedia/commons/thumb/a/ab/Redpoll.jpg/${w}px-Redpoll.jpg`;
  await page.route(/thumb\.wikimedia\.org/, (route) => route.fulfill({ contentType: 'image/svg+xml', body: route.request().url().includes('1280px') ? svgPhoto(1280, 860, '#4a7') : svgPhoto(330, 221, '#a74') }));
  await page.route(/en\.wikipedia\.org/, (route) =>
    /page\/summary/.test(route.request().url())
      ? route.fulfill({ contentType: 'application/json', body: JSON.stringify({ type: 'standard', title: 'Redpoll', extract: 'A finch.', thumbnail: { source: thumb(330), width: 330, height: 221 } }) })
      : route.abort(),
  );
  const info = { Artist: { value: 'Ann' }, LicenseShortName: { value: 'CC BY-SA 4.0' }, LicenseUrl: { value: 'https://creativecommons.org/licenses/by-sa/4.0' } };
  await page.route(/w\/api\.php\?.*imageinfo/, (route) => route.fulfill({ contentType: 'application/json', body: JSON.stringify({ query: { pages: [{ imageinfo: [{ extmetadata: info }] }] } }) }));
  await page.goto('./#/species/Acanthis%20cabaret');
  const about = page.getByTestId('about-bird');
  await expect(about.getByTestId('photo-credit')).toHaveText('Image: Ann, CC BY-SA 4.0 · Wikimedia Commons');
  await expect(about.locator('a[href*="creativecommons"], a[href*="commons.wikimedia"]')).toHaveCount(0);
  const open = about.getByRole('button', { name: /^Enlarge the picture of / });
  await open.click();
  const viewer = page.getByTestId('photo-viewer');
  await expect(viewer).toContainText('creativecommons.org/licenses/by-sa/4.0');
  await expect(viewer.locator('a')).toHaveCount(0);
  await expect(viewer.locator('img')).toHaveAttribute('src', thumb(1280));
  await viewer.getByRole('button', { name: 'Close' }).click();
  await expect(viewer).toHaveCount(0);
  await expect(open).toBeFocused();
  await open.click();
  await page.keyboard.press('Escape');
  await expect(viewer).toHaveCount(0);
  expect(page.context().pages()).toHaveLength(1);
});

test('Map tab photo pins: a wide or tall Wikipedia photo fills the round pin exactly (DECISIONS.md #76)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 812 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  await page.route(/tile\.openstreetmap\.org|nominatim\.openstreetmap\.org|commons\.wikimedia\.org/, (route) => route.abort());
  // Summaries point the chickadee at a wide photo and every other bird at a tall one.
  await page.route(/en\.wikipedia\.org\/api\/rest_v1\/page\/summary\//, (route) => {
    const wide = /Poecile|Chickadee/.test(decodeURIComponent(route.request().url()));
    const source = `https://upload.wikimedia.org/e2e/${wide ? 'wide' : 'tall'}.svg`;
    return route.fulfill({ contentType: 'application/json', body: JSON.stringify({ type: 'standard', title: 'Bird', extract: 'A bird.', thumbnail: { source, width: wide ? 300 : 100, height: wide ? 100 : 300 } }) });
  });
  await page.route(/upload\.wikimedia\.org\/e2e\//, (route) => {
    const wide = route.request().url().includes('wide');
    return route.fulfill({ contentType: 'image/svg+xml', body: wide ? svgPhoto(300, 100, '#c44') : svgPhoto(100, 300, '#44c') });
  });
  await page.goto('./#/settings');
  await seedSightings(page);
  await page.goto('./#/map');

  for (const [bird, count] of [['Black-capped Chickadee', 2], ['Rusty Blackbird', 1]] as const) {
    await page.getByTestId('map-bird-card').filter({ hasText: bird }).click();
    const photos = page.locator('[data-testid="map-bird-pin"] img.bird-pin-photo');
    await expect(photos).toHaveCount(count);
    await expect.poll(() => photos.evaluateAll((els) => els.every((e) => (e as HTMLImageElement).complete && (e as HTMLImageElement).naturalWidth > 0))).toBe(true);
    const fits = await photos.evaluateAll((els) =>
      els.map((e) => {
        const ring = e.parentElement!;
        const r = ring.getBoundingClientRect();
        const b = parseFloat(getComputedStyle(ring).borderTopWidth);
        const p = e.getBoundingClientRect();
        return { dx: Math.abs(p.left - (r.left + b)), dy: Math.abs(p.top - (r.top + b)), dw: Math.abs(p.width - (r.width - 2 * b)), dh: Math.abs(p.height - (r.height - 2 * b)), fit: getComputedStyle(e).objectFit };
      }),
    );
    for (const f of fits) {
      expect(f, `${bird}: the photo covers the inside of the ring, no more and no less`).toEqual({ dx: expect.closeTo(0, 0), dy: expect.closeTo(0, 0), dw: expect.closeTo(0, 0), dh: expect.closeTo(0, 0), fit: 'cover' });
    }
    await page.getByTestId('map-count').getByText('Show all').click();
  }
  await context.close();
});

test('WebAssembly backend fallback loads the model and runs inference', async ({ page }) => {
  await page.addInitScript(() => {
    localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ backend: 'wasm', listenLayout: 'consolidated' }));
  });
  await page.goto('./');
  const status = page.getByTestId('model-status');
  await expect(status).toContainText('Model ready · wasm', { timeout: 240_000 });
  await hearBird(page);
  await expect(page.getByTestId('results')).toContainText('Redpoll');
  // "Why this ID" on this backend: Coarse by default, with an estimate and the chosen level as a choice (DECISIONS.md #85).
  await page.goto('./#/recordings');
  await page.locator('#import-file').setInputFiles('public/samples/birdnet-sample.wav');
  await page.waitForURL(/#\/recordings\/.+/, { timeout: 60_000 });
  await expect(page.getByText(/Analysed \d+ windows/)).toBeVisible({ timeout: 180_000 });
  const note = page.getByTestId('why-note');
  await expect(note).toContainText(/^Coarse detail, 25 model passes, (a few seconds|about \d+ (s|min))\. Less detail on this phone \(no graphics acceleration\)/);
  await expect(page.getByTestId('why-use-chosen')).toHaveText(/^Run at Medium \(49 passes(, (a few seconds|about \d+ (s|min)))?\)$/);
  await page.getByRole('button', { name: /^Why Lesser Redpoll\?$/ }).click();
  await expect(page.getByText(/Model pass \d+ of 25…/)).toBeVisible({ timeout: 60_000 });
  await page.getByRole('button', { name: 'Cancel' }).click();
});

test('imports a recording, analyses it and explains an identification', async ({ page }) => {
  // A manual position so the sighting card has a location (headless Chromium has no GPS).
  await page.addInitScript(() => {
    const raw = localStorage.getItem('birdbrain.settings.v1');
    const s = raw ? JSON.parse(raw) : {};
    Object.assign(s, { locationMode: 'manual', manualLat: 47.36559, manualLon: 8.524997 });
    localStorage.setItem('birdbrain.settings.v1', JSON.stringify(s));
  });
  await page.goto('./#/recordings');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await page.locator('#import-file').setInputFiles('public/samples/birdnet-sample.wav');
  await page.waitForURL(/#\/recordings\/.+/, { timeout: 60_000 });
  await expect(page.getByText(/Analysed \d+ windows/)).toBeVisible({ timeout: 120_000 });
  // Every species row starts with a small bird photo (placeholder until Wikipedia answers).
  await expect(page.locator('.chip .chip-thumb').first()).toBeVisible();
  await expect(page.getByTestId('recording-detections')).toContainText('Redpoll');
  // At 320 px the names (with the "1 window · best at" line under them) end before the confidence bar starts;
  // the subtitle used to be a fifth item in the row and squeezed the name over the bar.
  await page.setViewportSize({ width: 320, height: 664 });
  const chipBoxes = await page.getByTestId('recording-detections').locator('.chip').evaluateAll((chips) =>
    chips.map((c) => {
      const r = (sel: string) => c.querySelector(sel)?.getBoundingClientRect() ?? null;
      const common = c.querySelector('.chip-common') as HTMLElement;
      return { names: r('.chip-names'), conf: r('.chip-conf'), sub: r('.chip-names .chip-sub'), commonFits: common.scrollWidth <= common.clientWidth };
    }),
  );
  expect(chipBoxes.length).toBeGreaterThan(0);
  for (const b of chipBoxes) {
    expect(b.sub, 'subtitle under the names').not.toBeNull();
    expect(b.names!.right).toBeLessThanOrEqual(b.conf!.left);
    expect(b.commonFits, 'the name does not spill out of its column').toBe(true);
  }
  await page.setViewportSize({ width: 390, height: 664 });

  // Sighting card: the bird's names as the title, confidence as text, map preview above the coordinates,
  // Plus Code folded away, About this bird, and "Sign in to ask" for a free user.
  await expect(page.getByTestId('recording-title')).toHaveText('Lesser Redpoll');
  await expect(page.getByTestId('recording-sci')).toHaveText('Acanthis cabaret');
  await expect(page.getByTestId('confidence-line')).toHaveText(/^Confidence \d+% · your minimum 60%$/);
  await expect(page.locator('canvas.timeline')).toHaveCount(0);
  const location = page.getByTestId('sighting-location');
  await expect(location.getByTestId('map-preview')).toBeVisible();
  await expect(location.getByRole('button', { name: /Tap to explore/ })).toBeVisible();
  await expect(location.locator('.leaflet-control-attribution')).toContainText('OpenStreetMap');
  await expect(location.locator('code').first()).toHaveText('47.36559, 8.52500');
  await expect(location.getByRole('link', { name: 'Open in Google Maps' })).toBeVisible();
  const more = location.getByTestId('location-more');
  await expect(more).not.toHaveAttribute('open', /.*/);
  await expect(more).not.toContainText('8FVC9G8F+6X', { useInnerText: true });
  await more.locator('summary').click();
  await expect(more).toContainText('8FVC9G8F+6X');
  await expect(more).toContainText("Google's short code for this spot; works in Google Maps.");
  await location.getByRole('button', { name: /Tap to explore/ }).click();
  await expect(location.locator('.leaflet-control-zoom')).toBeVisible();
  await expect(page.getByTestId('about-bird')).toContainText('About this bird');
  await expect(page.getByTestId('ask-box').getByTestId('ask-locked')).toContainText('Sign in to ask');

  const why = page.getByRole('button', { name: /^Why Lesser Redpoll/ });
  await why.click();
  // The result sits in the Spectrogram card and explains what the shading means (DECISIONS.md #62).
  await expect(page.getByTestId('spectrogram-card').getByTestId('why-explanation')).toContainText('Outlined: what the ID relied on most', { timeout: 240_000 });
  // Drawn as darkening plus an outline in the bird's colour (DECISIONS.md #89): the overlay holds fully opaque
  // pixels of the species colour (the old fill never went above 85%) and see-through near-black (the darkening).
  const swatch = await page.getByTestId('recording-detections').locator('.chip').filter({ hasText: 'Lesser Redpoll' }).locator('.swatch').evaluate((e) => getComputedStyle(e).backgroundColor);
  const overlayPixels = await page.getByTestId('spectrogram-card').locator('canvas.overlay').evaluate((c: HTMLCanvasElement, css: string) => {
    const [r, g, b] = (css.match(/\d+/g) ?? []).map(Number);
    const d = c.getContext('2d')!.getImageData(0, 0, c.width, c.height).data;
    let outline = 0;
    let veil = 0;
    for (let i = 0; i < d.length; i += 4) {
      if (d[i + 3] === 255 && Math.abs(d[i] - r) <= 3 && Math.abs(d[i + 1] - g) <= 3 && Math.abs(d[i + 2] - b) <= 3) outline++;
      else if (d[i + 3] > 20 && d[i + 3] < 200 && d[i] + d[i + 1] + d[i + 2] < 30) veil++;
    }
    return { outline, veil };
  }, swatch);
  expect(overlayPixels.outline, 'outline in the species colour').toBeGreaterThan(100);
  expect(overlayPixels.veil, 'darkened parts').toBeGreaterThan(1000);

  // Free user: the member-only ID card is replaced by a sign-in note.
  await page.goto('./#/species/Acanthis%20cabaret');
  await expect(page.getByTestId('species-id-card-gate')).toContainText('Sign in to unlock the species ID card.');

  // Species tab: the spotted species carries a tick; "Spotted by me" narrows the list to it; the tick says "Sign in to unlock" (DECISIONS.md #41).
  await page.goto('./#/species');
  // The manual position set above narrows the list to local species; show all so the search can find the redpoll.
  // The switch says in plain words what the local list holds (any time of year, passing migrants too).
  await expect(page.getByTestId('show-all-hint').locator('summary')).toHaveText('On: every species, worldwide›');
  await expect(page.getByTestId('show-all-hint')).toContainText('Off: only birds found near you at any time of year.');
  await page.getByTestId('show-all-species').check();
  await page.getByRole('searchbox', { name: 'Search species' }).fill('redpoll');
  const redpollRow = page.getByTestId('spotted-row').filter({ hasText: 'Lesser Redpoll' });
  await expect(redpollRow).toBeVisible();
  await page.getByRole('searchbox', { name: 'Search species' }).fill('');
  const spottedFilter = page.getByTestId('spotted-filter');
  await spottedFilter.click();
  await expect(spottedFilter).toHaveAttribute('aria-pressed', 'true');
  await expect(page.getByTestId('local-count')).toContainText(/\d+ species spotted by you/);
  await expect(page.getByTestId('species-list')).toContainText('Lesser Redpoll');
  await expect(page.getByTestId('species-list').locator('.chip')).toHaveCount(await page.getByTestId('spotted-tick').count());
  await redpollRow.getByTestId('spotted-tick').click();
  await expect(redpollRow).toContainText('Sign in to unlock the species ID card.');
  await expect(page).toHaveURL(/#\/species$/);

  // The recording shows up in the list with its species summary, and on the species page.
  await page.goto('./#/recordings');
  await expect(page.getByTestId('recordings-list')).toContainText('birdnet-sample');
  await expect(page.getByTestId('recordings-list')).toContainText('Lesser Redpoll');
  await page.goto('./#/species/Acanthis%20cabaret');
  await expect(page.locator('.kv')).toContainText('Sightings', { timeout: 30_000 });
  await expect(page.getByRole('heading', { name: 'Recordings' })).toBeVisible();

  // Sightings (DECISIONS.md #209). The tab opens on the view used last, here Species; the switch goes to Sightings.
  const tab = page.locator('nav.tabs').getByRole('link', { name: 'Sightings' });
  await expect(tab).toHaveClass(/active/); // a species page sits under the Sightings tab
  await tab.click();
  await expect(page).toHaveURL(/#\/species$/);
  await expect(page.getByTestId('sightings-switch-species')).toHaveAttribute('aria-current', 'page');
  await page.getByTestId('sightings-switch-sightings').click();
  await expect(page).toHaveURL(/#\/sightings$/);
  await expect(page.getByTestId('page-title')).toHaveText('Sightings');
  // By day: one heading with its delete button, the bird's row with its time and confidence.
  await expect(page.getByTestId('day-heading')).toHaveCount(1);
  // The sample clip gives two sightings (Lesser and Common Redpoll), most confident first here as both began together.
  const row = page.getByTestId('sighting-row').filter({ hasText: 'Lesser Redpoll' });
  await expect(row).toHaveCount(1);
  await expect(page.getByTestId('sightings-day')).toHaveCount(1);
  await expect(row).toContainText(/\d+%/);
  // Now the tab remembers Sightings.
  await page.goto('./#/listen');
  await tab.click();
  await expect(page).toHaveURL(/#\/sightings$/);
  // The sighting's page: names, numbers, its sound, where, and the way to the bird's page.
  await row.click();
  await expect(page).toHaveURL(/#\/sightings\/.+/);
  await expect(page.getByTestId('sighting-title')).toHaveText('Lesser Redpoll');
  await expect(page.getByTestId('sighting-card')).toContainText('Confidence');
  await expect(page.getByTestId('sighting-card')).toContainText('Heard');
  await expect(page.getByTestId('sighting-play')).toBeVisible();
  await expect(page.getByTestId('sighting-location').getByTestId('map-preview')).toBeVisible();
  await expect(tab).toHaveClass(/active/);
  await expect(page.getByTestId('sighting-about')).toHaveAttribute('href', '#/species/Acanthis%20cabaret');
  expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - window.innerWidth)).toBeLessThanOrEqual(0);
  // Delete the whole day: the question counts what goes; Cancel keeps it; then the day, its sighting and recording go.
  await page.goto('./#/sightings');
  await page.getByTestId('day-delete').click();
  const sheet = page.getByTestId('delete-day-sheet');
  await expect(sheet).toContainText(/^Delete everything from \w+, \w+ \d+\?/);
  await expect(sheet).toContainText(/\d+ sightings? and 1 recording will be deleted from this phone\. This can’t be undone\./);
  await sheet.getByTestId('choice-cancel').click();
  await expect(row).toHaveCount(1);
  await page.getByTestId('day-delete').click();
  await page.getByTestId('delete-day-sheet').getByTestId('choice-delete').click();
  await expect(page.getByTestId('sightings-empty')).toContainText('No sightings yet');
  await page.goto('./#/recordings');
  await expect(page.getByTestId('recordings-list')).toContainText('No recordings yet');
});

test('approved member (cached session, API unreachable) gets the ID card, a clip and the sighting history', async ({ page }) => {
  // Gating is decided from the cached session alone; the API is blocked so this also proves it works offline.
  await page.route(/\/v1\//, (route) => route.abort());
  await page.addInitScript(() => {
    // Re-runs on every navigation; the flag lets the test simulate a sign-out.
    if (sessionStorage.getItem('e2e-signed-out')) return;
    localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'member@example.com', name: 'member', status: 'approved', role: 'member' } }));
    localStorage.setItem('birdbrain.ask-consent.v2:u1', JSON.stringify(['Anthropic Claude', 'Google Gemini']));
    // This test is about member features with V2.4's names; V3.0 has its own test (DECISIONS.md #136).
    localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ ...JSON.parse(localStorage.getItem('birdbrain.settings.v1') ?? '{}'), version: 7, birdnetModel: 'v2.4' }));
  });
  await page.goto('./#/recordings');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await page.locator('#import-file').setInputFiles('public/samples/birdnet-sample.wav');
  await page.waitForURL(/#\/recordings\/.+/, { timeout: 60_000 });
  await expect(page.getByText(/Analysed \d+ windows/)).toBeVisible({ timeout: 120_000 });
  // Members get the Ask box on the sighting card itself.
  await expect(page.getByTestId('recording-title')).toHaveText('Lesser Redpoll');
  await expect(page.getByTestId('ask-box').getByLabel('Your question')).toBeVisible();
  await expect(page.getByTestId('ask-box').getByTestId('ask-locked')).toHaveCount(0);
  await expect(page.getByTestId('sighting-location')).toHaveCount(0); // no position in this test

  // The tick on the Species tab opens this species' ID card for a member (DECISIONS.md #41).
  await page.goto('./#/species');
  await page.getByTestId('spotted-filter').click();
  await page.getByTestId('spotted-row').filter({ hasText: 'Lesser Redpoll' }).getByTestId('spotted-tick').click();
  await page.waitForURL(/#\/species\/Acanthis%20cabaret$/);
  const card = page.getByTestId('species-id-card');
  await expect(card).toBeVisible();
  await expect(card).toBeFocused();
  await expect(card.getByTestId('clip-play')).toBeVisible({ timeout: 30_000 });
  await expect(card.getByTestId('clip-meta')).toContainText(/\d+% confidence · imported file/);
  await expect(card).toContainText('none with a position yet');

  // ID clip: spectrogram drawn from the stored audio, the identifying window listed with its confidence, the wording, and tap-to-run "Why this ID".
  await expect(card.getByTestId('clip-spectrogram')).toBeVisible();
  await expect(card.getByTestId('clip-windows')).toContainText(/Identified in 1 window of 3 s: 0:00–0:03 \(\d+%\)/);
  await expect(card.getByTestId('clip-meaning')).toContainText('Other birds may be audible too: BirdNET can’t tell overlapping sounds apart.');
  await expect(card.getByTestId('clip-why-result')).toHaveCount(0); // nothing ran on its own
  // Tapping the spectrogram seeks; it must not open the history (the card is a link).
  await card.locator('.viz canvas.overlay').click({ position: { x: 40, y: 40 } });
  await expect(page).toHaveURL(/#\/species\/Acanthis%20cabaret$/);
  await card.getByTestId('clip-why-run').click();
  await expect(card.getByTestId('clip-why-result')).toContainText(/^\d+% on \d:\d\d–\d:\d\d\. Muting the outlined part drops it by \d+%/, { timeout: 240_000 });

  // Tap the card's own text (the spectrogram at the card's centre seeks instead; the header row sits under the sticky app header after the tick's scroll).
  await card.getByText('none with a position yet').click();
  await page.waitForURL(/#\/species\/Acanthis%20cabaret\/history/);
  await expect(page.getByTestId('history-summary')).toContainText(/1 sighting \(1 analysed window\), 0 with a position/);
  await expect(page.getByTestId('history-list')).toContainText('No position recorded');
  await expect(page.getByTestId('history-map')).toBeHidden();

  // Settings › Account for a member: who is signed in, the way to My account, Sign out (DECISIONS.md #79).
  await page.goto('./#/settings');
  await expect(page.getByTestId('account-name')).toHaveText('member');
  await expect(page.getByTestId('account-email')).toHaveText('member@example.com');
  await expect(page.getByTestId('account-role')).toHaveText('Member');
  await expect(page.getByTestId('share-species')).toHaveCount(0); // sharing lives on My account now
  // "What we store" is the last thing on Settings, closed, with every fact inside.
  const wws = page.getByTestId('what-we-store');
  await expect(wws).not.toHaveAttribute('open', /.*/);
  await expect(wws).toContainText('Sightings stay on your phone');
  await wws.getByText('What we store').click();
  await expect(wws).toContainText('Only on this phone');
  await expect(wws).toContainText('Bird photos load from Wikimedia'); // Wikimedia's own cookies (DECISIONS.md #125)
  await expect(wws).toContainText('and from nightly backups within 14 days.');
  // My account: grouped rows, sharing and friends open (not folded), deleting on its own screen (DECISIONS.md #43, #57, #79).
  await page.getByTestId('my-account-link').click();
  await expect(page).toHaveURL(/#\/account$/);
  const mine = page.getByTestId('my-account');
  await expect(mine.getByRole('heading', { name: 'My account' })).toBeVisible();
  await expect(page.getByTestId('share-species')).not.toBeChecked();
  await expect(page.getByTestId('share-status')).toContainText('Sharing is off');
  await expect(page.getByTestId('share-consent')).toContainText('which birds you’ve spotted on any of your devices and the date you last spotted each one');
  await expect(page.getByTestId('invite-send')).toBeVisible();
  // Delete: the row opens its own screen, and the button stays disabled until the password and the
  // word are typed; a wrong word does nothing.
  await expect(page.getByTestId('delete-password')).toHaveCount(0);
  await page.getByTestId('delete-row').click();
  await expect(page.getByTestId('delete-screen')).toBeVisible();
  await expect(page.getByTestId('delete-account')).toBeDisabled();
  await page.getByTestId('delete-password').fill('correct horse battery staple');
  await expect(page.getByTestId('delete-account')).toBeDisabled();
  await page.getByTestId('delete-word').fill('delete');
  await expect(page.getByTestId('delete-account')).toBeEnabled();
  await page.getByTestId('delete-account').click();
  await expect(mine).toContainText('Type DELETE in capitals to confirm. Your account was not deleted.');
  await expect(page.getByTestId('account-deleted')).toHaveCount(0);
  await page.getByTestId('delete-cancel').click();
  await expect(page.getByTestId('account-name')).toHaveText('member');
  // The species page shows the "Spotted by" card with the member's own row (friends unreachable: only "You").
  await page.goto('./#/species/Acanthis%20cabaret');
  await expect(page.getByTestId('spotted-by-me')).toContainText(/You · /);
  await expect(page.getByTestId('spotted-by-friend')).toHaveCount(0);
  await expect(page.getByTestId('friends-filter')).toBeHidden(); // not on the species page
  await page.goto('./#/species');
  await expect(page.getByTestId('friends-filter')).toBeVisible();
  await page.goto('./#/species/Acanthis%20cabaret/history');
  await expect(page.getByTestId('history-summary')).toBeVisible();

  // Sign-out hides the features but keeps the data.
  await page.evaluate(() => {
    sessionStorage.setItem('e2e-signed-out', '1');
    localStorage.removeItem('birdbrain.auth.v1');
  });
  await page.reload();
  await expect(page.getByTestId('history-gate')).toContainText('Sign in to unlock Sighting history.');
  await page.goto('./#/species');
  await expect(page.getByTestId('friends-filter')).toBeHidden();
  await page.goto('./#/species/Acanthis%20cabaret');
  await expect(page.getByTestId('wiki')).toBeVisible();
  await expect(page.getByText('Your sightings')).toBeVisible();
  await expect(page.locator('dl.kv dd').first()).toHaveText('1 (1 analysed window)'); // the sighting is still there

  // Deletion with the API stubbed: the right password and word show the confirmation screen, signed out,
  // with "Also clear sightings saved on this phone" unchecked; Done keeps the sighting.
  let deleteBody: unknown = null;
  await page.route(/\/v1\/me\/delete$/, async (route) => {
    deleteBody = route.request().postDataJSON();
    await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true }) });
  });
  await page.evaluate(() => {
    localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'member@example.com', name: 'member', status: 'approved', role: 'member' } }));
  });
  await page.goto('./#/account');
  await page.reload();
  await expect(page.getByTestId('account-name')).toHaveText('member');
  await page.getByTestId('delete-row').click();
  await page.getByTestId('delete-password').fill('correct horse battery staple');
  await page.getByTestId('delete-word').fill('DELETE');
  await page.getByTestId('delete-account').click();
  await expect(page.getByTestId('account-deleted')).toBeVisible();
  await expect(page.getByTestId('account-deleted')).toContainText('Your account was deleted.');
  expect(deleteBody).toEqual({ password: 'correct horse battery staple', confirm: 'DELETE' });
  await expect(page.getByTestId('wipe-phone')).not.toBeChecked();
  expect(await page.evaluate(() => localStorage.getItem('birdbrain.auth.v1'))).toBeNull();
  await page.getByTestId('deleted-done').click();
  await expect(page.getByTestId('account-deleted')).toHaveCount(0);
  await expect(page.getByTestId('my-account').getByRole('link', { name: 'Sign in' })).toBeVisible();
  await page.goto('./#/species/Acanthis%20cabaret');
  await expect(page.locator('dl.kv dd').first()).toHaveText('1 (1 analysed window)'); // kept: the box was unchecked
});

test('theme: follows the phone until a choice is made, the choice persists and wins, no wrong-theme flash (DECISIONS.md #145)', async ({ browser }) => {
  const atStart = () => (window as unknown as { __themeAtStart?: string | null }).__themeAtStart;
  for (const phone of ['light', 'dark'] as const) {
    const context = await browser.newContext({ ...devices['iPhone 13'], colorScheme: phone });
    const page = await context.newPage();
    // Capture the attribute as early as possible: the inline head script must have run before any paint.
    await page.addInitScript(() => {
      (window as unknown as { __themeAtStart?: string | null }).__themeAtStart = null;
      document.addEventListener('DOMContentLoaded', () => {
        (window as unknown as { __themeAtStart?: string | null }).__themeAtStart = document.documentElement.getAttribute('data-theme');
      });
    });
    await page.goto('./#/settings');
    expect(await page.evaluate(() => document.documentElement.getAttribute('data-theme')), phone).toBe(phone);
    expect(await page.evaluate(atStart), phone).toBe(phone);
    const toggle = page.getByTestId('theme-toggle');
    // A switch named "Dark mode", on when dark (the eclipse switch, DECISIONS.md #143).
    await expect(toggle).toHaveAttribute('role', 'switch');
    await expect(toggle).toHaveAttribute('aria-label', 'Dark mode');
    await expect(toggle).toHaveAttribute('aria-checked', String(phone === 'dark'));
    const box = await toggle.boundingBox();
    expect(box!.width).toBeGreaterThanOrEqual(44);
    expect(box!.height).toBeGreaterThanOrEqual(44);
    if (phone === 'dark') {
      // No choice yet: the phone turning light turns the app light too, with the eclipse, and stores nothing.
      await page.emulateMedia({ colorScheme: 'light' });
      await expect(page.locator('html')).toHaveAttribute('data-theme', 'light');
      await expect(toggle).toHaveAttribute('aria-checked', 'false');
      await expect(page.locator('html')).not.toHaveAttribute('data-eclipse', /.*/);
      expect(await page.evaluate(() => localStorage.getItem('birdbrain.theme.v1'))).toBeNull();
      await page.emulateMedia({ colorScheme: 'dark' });
      await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
      await expect(page.locator('html')).not.toHaveAttribute('data-eclipse', /.*/);
    }
    // A choice: it is stored, it wins over the phone from then on, and it shows from the first paint.
    const chosen = phone === 'light' ? 'dark' : 'light';
    await switchTheme(page);
    expect(await page.evaluate(() => document.documentElement.getAttribute('data-theme'))).toBe(chosen);
    expect(await page.evaluate(() => localStorage.getItem('birdbrain.theme.v1'))).toBe(chosen);
    await page.emulateMedia({ colorScheme: phone });
    await page.reload();
    expect(await page.evaluate(atStart)).toBe(chosen);
    if (chosen === 'light') expect(await page.evaluate(() => getComputedStyle(document.body).backgroundColor)).toBe('rgb(244, 236, 218)');
    await page.emulateMedia({ colorScheme: chosen === 'light' ? 'dark' : 'light' });
    await expect(page.locator('html')).toHaveAttribute('data-theme', chosen);
    await context.close();
  }
});

test('no horizontal scrolling and the primary control visible at 320, 375, 390 and 430 px', async ({ browser }) => {
  for (const width of [320, 375, 390, 430]) {
    const context = await browser.newContext({ viewport: { width, height: 740 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
    const page = await context.newPage();
    // First the welcome layer (a first visit), then the usual Listen screen: neither may overflow.
    await page.goto('./#/listen');
    await expect(page.getByTestId('welcome')).toBeVisible();
    const w = await page.evaluate(() => ({ sw: Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0), iw: window.innerWidth }));
    expect(w.sw, `welcome at ${width}px`).toBeLessThanOrEqual(w.iw);
    for (const id of ['welcome-start', 'welcome-signin', 'welcome-signup']) {
      const b = await page.getByTestId(id).boundingBox();
      expect(b!.x + b!.width, `${id} inside ${width}px`).toBeLessThanOrEqual(width);
      expect(b!.height, `${id} is a 44 px target`).toBeGreaterThanOrEqual(44);
    }
    // Then as a returning visitor (the later gotos only change the hash, so write the keys and reload).
    await page.evaluate(returningVisitor);
    await page.reload();
    for (const route of ['#/listen', '#/species', '#/settings']) {
      await page.goto(`./${route}`);
      await page.waitForTimeout(300);
      const scroll = await page.evaluate(() => ({ sw: Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0), iw: window.innerWidth }));
      expect(scroll.sw, `${route} at ${width}px`).toBeLessThanOrEqual(scroll.iw);
    }
    await page.goto('./#/listen');
    const start = page.getByTestId('start-stop');
    await expect(start).toBeVisible();
    const b = await start.boundingBox();
    expect(b!.x + b!.width, `start button inside ${width}px`).toBeLessThanOrEqual(width);
    await context.close();
  }
});

/**
 * Height of the previous Settings → "Listen layout" card (h2 + dropdown + two-line helper text),
 * measured with getBoundingClientRect() at a 375 px viewport on main (commit efc0a2a) before the
 * preview-tile picker replaced it. The picker's card must stay within 1.5× of it (DECISIONS.md #44).
 */
const BASELINE_DROPDOWN_CARD_HEIGHT_PX = 210.59;

test('Listen layout picker: tiles select and persist, arrow keys move, height budget, no overflow at 320 px', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 740 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  const page = await context.newPage();
  await page.goto('./#/settings');
  const group = page.getByTestId('listen-layout');
  await expect(group).toHaveAttribute('role', 'radiogroup');
  await expect(page.locator('select[aria-label="Listen layout"]')).toHaveCount(0);
  const tiles = group.getByRole('radio');
  // Two for everyone (Bottom dock is gone, DECISIONS.md #130); BirdAmp joins them for approved members.
  await expect(tiles).toHaveCount(2);
  await expect(page.getByTestId('listen-layout-dock')).toHaveCount(0);
  // Visible names (the first may carry a soft hyphen for 320 px) and clean accessible names.
  await expect(tiles).toHaveText([/^Consoli\u00AD?dated$/, 'Focus']);
  for (const name of [/^Consolidated: /, /^Focus: /]) await expect(group.getByRole('radio', { name })).toHaveAttribute('aria-checked', /true|false/);
  // Default selection and roving tabindex: the checked tile is the only one in the tab order.
  // First run opens in Focus (DECISIONS.md #63).
  await expect(page.getByTestId('listen-layout-focus')).toHaveAttribute('aria-checked', 'true');
  await expect(page.getByTestId('listen-layout-focus')).toHaveAttribute('tabindex', '0');
  await expect(page.getByTestId('listen-layout-consolidated')).toHaveAttribute('tabindex', '-1');
  // Height budget: the whole card is no taller than 1.5× the old dropdown card at 375 px.
  const card = group.locator('xpath=ancestor::section[contains(@class, "card")][1]');
  const cardBox = await card.boundingBox();
  expect(cardBox!.height).toBeLessThanOrEqual(1.5 * BASELINE_DROPDOWN_CARD_HEIGHT_PX);
  // Every tile is a 44 px target and fits inside the viewport in one row.
  const firstTile = await page.getByTestId('listen-layout-consolidated').boundingBox();
  for (const l of ['consolidated', 'focus']) {
    const b = await page.getByTestId(`listen-layout-${l}`).boundingBox();
    expect(b!.width, `${l} width`).toBeGreaterThanOrEqual(44);
    expect(b!.height, `${l} height`).toBeGreaterThanOrEqual(44);
    expect(b!.x + b!.width, `${l} inside 375px`).toBeLessThanOrEqual(375);
    expect(b!.y, `${l} in one row`).toBeCloseTo(firstTile!.y, 0);
  }
  // Tap switches at once, is written to the store and survives a reload; the Listen view uses it.
  await page.getByTestId('listen-layout-consolidated').click();
  await expect(page.getByTestId('listen-layout-consolidated')).toHaveAttribute('aria-checked', 'true');
  await expect(page.getByTestId('listen-layout-focus')).toHaveAttribute('aria-checked', 'false');
  expect(await page.evaluate(() => JSON.parse(localStorage.getItem('birdbrain.settings.v1') ?? '{}').listenLayout)).toBe('consolidated');
  await page.reload();
  await expect(page.getByTestId('listen-layout-consolidated')).toHaveAttribute('aria-checked', 'true');
  await expect(page.getByTestId('listen-layout-consolidated')).toHaveAttribute('tabindex', '0');
  // Keyboard: arrows move focus and selection with wrap-around; Space/Enter select the focused tile.
  await page.getByTestId('listen-layout-consolidated').focus();
  await page.keyboard.press('ArrowRight');
  await expect(page.getByTestId('listen-layout-focus')).toBeFocused();
  await expect(page.getByTestId('listen-layout-focus')).toHaveAttribute('aria-checked', 'true');
  await page.keyboard.press('ArrowRight');
  await expect(page.getByTestId('listen-layout-consolidated')).toBeFocused();
  await expect(page.getByTestId('listen-layout-consolidated')).toHaveAttribute('aria-checked', 'true');
  await page.keyboard.press('ArrowUp');
  await expect(page.getByTestId('listen-layout-focus')).toHaveAttribute('aria-checked', 'true');
  expect(await page.evaluate(() => JSON.parse(localStorage.getItem('birdbrain.settings.v1') ?? '{}').listenLayout)).toBe('focus');
  await page.goto('./#/listen');
  await expect(page.locator('.listen')).toHaveAttribute('data-layout', 'focus');
  await context.close();

  // No horizontal overflow at 320 px with the Settings tab open: the Settings content and every tile
  // stay inside the viewport. (The document width is measured on the view, not on the root, because the
  // sticky header's status pill alone exceeds 320 px by a few px once it reads "Model ready · wasm",
  // a pre-existing header issue that this picker neither causes nor can fix.)
  const narrow = await browser.newContext({ viewport: { width: 320, height: 740 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  const np = await narrow.newPage();
  await np.goto('./#/settings');
  await expect(np.getByTestId('listen-layout')).toBeVisible();
  const widths = await np.evaluate(() => {
    const view = document.querySelector('main.view')!;
    return { view: view.scrollWidth, cards: Math.max(...[...document.querySelectorAll('main.view .card')].map((c) => c.getBoundingClientRect().right)) };
  });
  expect(widths.view, 'settings view scrollWidth at 320px').toBeLessThanOrEqual(320);
  expect(widths.cards, 'cards inside 320px').toBeLessThanOrEqual(320);
  for (const l of ['consolidated', 'focus']) {
    const b = await np.getByTestId(`listen-layout-${l}`).boundingBox();
    expect(b!.x + b!.width, `${l} inside 320px`).toBeLessThanOrEqual(320);
    expect(b!.width, `${l} width at 320px`).toBeGreaterThanOrEqual(44);
  }
  await narrow.close();
});

for (const layout of ['consolidated', 'focus'] as const) {
  test(`Listen layout ${layout}: ready, listening with the fake microphone, result cards, stop`, async ({ page }) => {
    await page.addInitScript((l) => {
      const raw = localStorage.getItem('birdbrain.settings.v1');
      const s = raw ? JSON.parse(raw) : {};
      s.listenLayout = l;
      localStorage.setItem('birdbrain.settings.v1', JSON.stringify(s));
    }, layout);
    await page.goto('./#/listen');
    await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
    await expect(page.locator('.listen')).toHaveAttribute('data-layout', layout);
    // One main action in the Ready state; nothing else is a filled button.
    const start = page.getByTestId('start-stop');
    await expect(start).toBeVisible();
    expect((await start.boundingBox())!.width).toBeGreaterThanOrEqual(120);
    // "How BirdNET decides" is the one row on Listen and starts closed, with its chip strip.
    // Focus shows no such row (DECISIONS.md #59).
    if (layout === 'focus') await expect(page.getByTestId('pipeline')).toHaveCount(0);
    else await expect(page.getByTestId('pipeline')).not.toHaveAttribute('open', /.*/);
    // No sample clip in any layout (DECISIONS.md #117).
    await expect(page.getByTestId('demo')).toHaveCount(0);
    // Listening with the fake microphone: panel or focus card, status text, conditions line, timer.
    await start.click();
    await expect(page.getByTestId('model-status')).toContainText('Listening', { timeout: 30_000 });
    await expect(page.getByTestId('listen-panel')).toBeVisible();
    await expect(page.getByTestId('conditions')).toContainText('Conditions:', { timeout: 15_000 });
    await expect(page.getByTestId('stop')).toBeVisible();
    // Result cards from the bird at the mic: thumbnail tile, dot + name, scientific name, confidence.
    const card = page.getByTestId('result-card').first();
    await expect(card).toBeAttached({ timeout: 120_000 });
    if (layout === 'focus') {
      await expect(page.getByTestId('focus-latest')).toBeVisible();
      await expect(page.getByTestId('results-empty')).toBeHidden();
    } else {
      await expect(page.getByTestId('results')).toContainText('Lesser Redpoll');
      await expect(card).toContainText(/Redpoll/);
      await expect(card).toContainText(/Acanthis/);
      await expect(card).toContainText(/\d+%/);
      await expect(card.locator('.result-thumb').first()).toBeAttached();
    }
    await page.waitForTimeout(1500);
    if (layout === 'consolidated') {
      // Live pipeline chips (DECISIONS.md #57): the stages light in order while the mic is on.
      await page.getByTestId('pipeline').getByText('See the sound').click();
      // The header says Listening; the title row has only the title, ⓘ and Hide, and they never overlap (#109).
      await expect(page.getByTestId('model-status')).toContainText('Listening');
      await expect(page.getByTestId('pipeline').locator('summary')).not.toContainText('Listening');
      const clash = await page.evaluate(() => {
        const r = (sel: string) => document.querySelector(sel)!.getBoundingClientRect();
        const info = r('[data-testid="see-info"]');
        const range = document.createRange();
        range.selectNodeContents(document.querySelector('.pipeline-fold .fold-title')!);
        const title = range.getBoundingClientRect();
        return title.right > info.left && title.left < info.right && title.bottom > info.top && title.top < info.bottom;
      });
      expect(clash, 'ⓘ clear of the title').toBe(false);
      const chips = page.getByTestId('pipeline-chips');
      await expect(chips.locator('.pchip.active, .pchip.done')).not.toHaveCount(0, { timeout: 15_000 });
      // Mic runs before Result, so it is lit (active or done) before Result ever is.
      await expect(chips.locator('.pchip[data-stage="mic"]')).toHaveClass(/active|done/, { timeout: 15_000 });
    }
    await page.getByTestId('stop').click();
    await expect(page.getByTestId('model-status')).toContainText('Model ready');
    await expect(page.getByTestId('listen-status')).toContainText('Stopped.');
    if (layout === 'consolidated') {
      // Stopped: every chip plain again.
      const chips = page.getByTestId('pipeline-chips');
      await expect(chips.locator('.pchip.active, .pchip.done')).toHaveCount(0);
      // Reduce motion: no stepping, only a finished window lights Result.
      await page.emulateMedia({ reducedMotion: 'reduce' });
      await start.click();
      await expect(page.getByTestId('model-status')).toContainText('Listening', { timeout: 30_000 });
      await page.waitForTimeout(4000);
      for (const stage of ['mic', 'resample', 'window', 'spectrogram', 'network', 'filter']) {
        await expect(chips.locator(`.pchip[data-stage="${stage}"]`), `${stage} stays plain with reduce motion`).not.toHaveClass(/active|done/);
      }
      await page.getByTestId('stop').click();
      await page.emulateMedia({ reducedMotion: 'no-preference' });
    }
  });
}

test('Settings rows: the admin delete row is disabled, and the folds fit 320 px closed and open', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 320, height: 740 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  const page = await context.newPage();
  // A cached admin session: the delete row must be greyed out, with the reason on the row.
  await page.addInitScript(() => {
    localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e-admin', expiresAt: null, user: { id: 'a1', email: 'admin@example.com', name: 'Sabih', status: 'approved', role: 'admin' } }));
    // The Listen folds checked below belong to the Consolidated layout (Focus is the first-run default).
    if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated' }));
  });
  await page.route(/\/v1\//, (route) => route.abort());
  // My account (DECISIONS.md #79) holds the delete row.
  await page.goto('./#/account');
  await expect(page.getByTestId('account-role')).toHaveText('Admin');
  await expect(page.getByTestId('account-name')).toHaveText('Sabih');
  const del = page.getByTestId('delete-row');
  await expect(del).toBeDisabled();
  await expect(del).toContainText('Not available for the admin account');
  // Dispatch straight at the row: a coordinate click at 320 px would land on the fixed tab bar.
  await del.dispatchEvent('click');
  await expect(page.getByTestId('delete-screen')).toHaveCount(0);
  // No horizontal scrolling with every section open either.
  const noScroll = async (label: string) => {
    const m = await page.evaluate(() => ({ sw: Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0), iw: window.innerWidth }));
    expect(m.sw, label).toBeLessThanOrEqual(m.iw);
  };
  await noScroll('my account at 320px');
  await page.goto('./#/settings');
  await expect(page.getByTestId('account-role')).toHaveText('Admin');
  await noScroll('settings closed at 320px');
  const fold = page.getByTestId('what-we-store');
  await fold.scrollIntoViewIfNeeded();
  const foldBox = await fold.locator('summary').boundingBox();
  const barTop = await page.evaluate(() => {
    const bar = document.querySelector('nav.tabs, .tabs');
    return bar ? bar.getBoundingClientRect().top : Number.POSITIVE_INFINITY;
  });
  expect(foldBox!.y + foldBox!.height, 'the last row on Settings clears the tab bar').toBeLessThanOrEqual(barTop + 1);
  await fold.getByText('What we store').click();
  await expect(page.getByText('Only on this phone')).toBeVisible();
  await noScroll('what we store open at 320px');
  await page.goto('./#/listen');
  // "See the sound" (DECISIONS.md #109): the views without their captions; ⓘ opens them; the 1–7 steps are on the help page.
  await page.getByTestId('pipeline').getByText('See the sound').click();
  await expect(page.getByTestId('see-captions')).toBeHidden();
  await page.getByTestId('see-info').click();
  await expect(page.getByTestId('see-captions')).toBeVisible();
  await expect(page.getByTestId('pipeline')).toHaveAttribute('open', '');
  await expect(page.getByTestId('see-captions')).toContainText('Dashed box: the 3 s being analysed.');
  await noScroll('pipeline open at 320px');
  await page.getByTestId('listen-help-link').click();
  await expect(page.getByTestId('help-steps')).toContainText('A neural network scores every class it knows');
  await expect(page.getByTestId('help-steps')).toContainText('It can’t separate overlapping calls or count birds.');
  await page.goto('./#/listen');
  // The summary is a real tap target and keeps the focus ring.
  const box = await page.getByTestId('pipeline').locator('summary').boundingBox();
  expect(box!.height).toBeGreaterThanOrEqual(44);
  await context.close();
});

test('Listen layouts: the picker switches at once, each Ready state differs, and the mic keeps running', async ({ browser }) => {
  const context = await browser.newContext({ ...devices['iPhone 13'], permissions: ['microphone'] });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor); // the usual Listen screen, not the first-visit welcome
  // Count getUserMedia calls, so switching layout while listening can be shown not to restart the mic.
  await page.addInitScript(() => {
    const w = window as unknown as { __mic: number };
    w.__mic = 0;
    const real = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
    navigator.mediaDevices.getUserMedia = (c?: MediaStreamConstraints) => {
      w.__mic += 1;
      return real(c ?? {});
    };
  });
  const micCalls = () => page.evaluate(() => (window as unknown as { __mic: number }).__mic);

  const pick = async (layout: 'consolidated' | 'focus') => {
    await page.goto('./#/settings');
    await page.getByTestId(`listen-layout-${layout}`).click();
    await page.goto('./#/listen');
  };
  const listen = page.locator('.listen');

  // 1. Ready, without pressing Start: each layout has its own signature.
  await pick('consolidated');
  await expect(listen).toHaveAttribute('data-layout', 'consolidated');
  await expect(page.getByTestId('start-stop')).toBeVisible();
  await expect(page.getByTestId('dock')).toBeHidden();

  await pick('focus');
  await expect(listen).toHaveAttribute('data-layout', 'focus');
  await expect(page.getByTestId('start-stop')).toHaveClass(/big/);
  await expect(page.getByTestId('dock')).toBeHidden();
  await expect(page.getByTestId('pipeline')).toHaveCount(0);
  // Focus has the same status line as the other layouts (DECISIONS.md #108); no sample clip (#117).
  await expect(page.getByTestId('listen-status-line')).toBeVisible();
  await expect(page.getByTestId('demo')).toHaveCount(0);

  // 2. The choice survives a reload and is right on the first paint, with no flash.
  await page.reload();
  await expect(listen).toHaveAttribute('data-layout', 'focus');
  const early = await page.evaluate(() => document.querySelector('.listen')?.getAttribute('data-layout'));
  expect(early).toBe('focus');

  // 3. Switching while listening only rearranges: no mic restart, detection keeps running.
  await pick('consolidated');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 240_000 });
  await page.getByTestId('start-stop').click();
  await expect(page.getByTestId('model-status')).toContainText('Listening', { timeout: 30_000 });
  const callsWhileListening = await micCalls();
  expect(callsWhileListening).toBeGreaterThan(0);
  await expect(page.getByTestId('listen-panel')).toBeVisible(); // Consolidated: panel at the top

  for (const layout of ['focus', 'consolidated'] as const) {
    await page.goto('./#/settings');
    await page.getByTestId(`listen-layout-${layout}`).click();
    await page.goto('./#/listen');
    await expect(listen).toHaveAttribute('data-layout', layout);
    await expect(page.getByTestId('model-status')).toContainText('Listening');
    if (layout === 'focus') {
      await expect(page.getByTestId('focus-latest')).toBeVisible();
      // "Earlier birds (N)" shows only when there are earlier birds (DECISIONS.md #83); none have been heard here.
      await expect(page.getByTestId('more-birds')).toBeAttached();
      await expect(page.getByTestId('listen-panel')).toBeVisible();
    }
    if (layout === 'consolidated') await expect(page.getByTestId('listen-panel')).toBeVisible();
  }
  // Still the same microphone: no second getUserMedia for any of those switches.
  expect(await micCalls()).toBe(callsWhileListening);
  await page.getByTestId('stop').click();
  await expect(page.getByTestId('model-status')).toContainText('Model ready');
  await context.close();
});

test('mic blocked state explains the iPhone steps and offers Try again and import', async ({ browser }) => {
  const context = await browser.newContext({ ...devices['iPhone 13'], permissions: [] });
  const page = await context.newPage();
  // The fake-media flags auto-grant the microphone; make getUserMedia refuse like a denied permission instead.
  await page.addInitScript(() => {
    navigator.mediaDevices.getUserMedia = () => Promise.reject(Object.assign(new Error('Permission denied'), { name: 'NotAllowedError' }));
  });
  await page.addInitScript(returningVisitor);
  await page.goto('./#/listen');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await page.getByTestId('start-stop').click();
  await expect(page.locator('.listen')).toHaveAttribute('data-status', 'mic-blocked', { timeout: 30_000 });
  await expect(page.getByTestId('try-again')).toBeVisible();
  await expect(page.getByTestId('model-status')).toContainText('Mic blocked');
  await expect(page.getByTestId('mic-steps')).toContainText('Tap “aA” in the address bar › Website Settings › Microphone.');
  await expect(page.getByTestId('mic-steps')).toContainText('import a recording');
  await context.close();
});


for (const layout of ['consolidated', 'focus'] as const) {
  test(`Heard birds (${layout}): best + Heard once on the card; Consolidated has no extra dropdown, Focus says it in words (DECISIONS.md #109)`, async ({ page }) => {
    await page.addInitScript((l) => {
      const raw = localStorage.getItem('birdbrain.settings.v1');
      const s = raw ? JSON.parse(raw) : {};
      s.listenLayout = l;
      localStorage.setItem('birdbrain.settings.v1', JSON.stringify(s));
    }, layout);
    await page.goto('./#/listen');
    await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
    // Consolidated's result cards are the list; Focus shows the latest bird (DECISIONS.md #59, #109).
    await hearBird(page);
    // The live results list shows the best confidence labelled "best" and the count.
    if (layout === 'focus') {
      await expect(page.getByTestId('focus-latest')).toContainText('Heard once');
      // The big card says it in words too: 90%+ Very likely, 70–89% Likely, else Possible.
      await expect(page.getByTestId('focus-latest').getByTestId('result-words')).toHaveText(/^(Very likely|Likely|Possible) · $/);
      await expect(page.getByTestId('more-birds')).toBeAttached();
      return;
    }
    const result = page.getByTestId('result-card').first();
    await expect(result).toContainText(/best\s*\d+%/);
    await expect(result).toContainText('Heard once');
    // Nothing on the screen overflows the phone width.
    const overflow = await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - document.documentElement.clientWidth);
    expect(overflow).toBeLessThanOrEqual(0);
  });
}

test('User management: admin-only button in Settings, confirmations, plain results, fits 320 px in both themes', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 320, height: 740 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  const page = await context.newPage();
  await page.addInitScript(() => {
    localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e-admin', expiresAt: null, user: { id: 'a1', email: 'admin@example.com', name: 'Sabih', status: 'approved', role: 'admin' } }));
  });
  const users = [
    { id: 'a1', email: 'admin@example.com', name: 'Sabih', status: 'approved', role: 'admin', emailVerified: true, createdAt: '2026-10-01T10:00:00Z' },
    { id: 'u2', email: 'a.really.long.address.for.a.new.member@example-birding-club.org', name: 'Robin', status: 'pending', role: 'member', emailVerified: true, createdAt: '2026-10-20T10:00:00Z' },
  ];
  const posted: string[] = [];
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/admin\/users$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ users }) }));
  await page.route(/\/v1\/admin\/users\/u2\/(reset-password|delete)$/, (route) => {
    posted.push(`${new URL(route.request().url()).pathname} ${route.request().postData()}`);
    const reset = route.request().url().endsWith('reset-password');
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, emailed: !reset }) });
  });
  await page.goto('./#/settings');
  const manage = page.getByTestId('manage-users');
  await expect(manage).toContainText('Manage users');
  await manage.dispatchEvent('click');
  await expect(page).toHaveURL(/#\/admin\/users$/);
  await expect(page.getByRole('heading', { name: 'User management' })).toBeVisible();
  const rows = page.getByTestId('admin-user');
  await expect(rows).toHaveCount(2);
  await expect(rows.nth(0)).toContainText('(you)');
  await expect(rows.nth(0).getByRole('button')).toHaveCount(0);
  const robin = rows.nth(1);
  await expect(robin).toContainText('Robin');
  await expect(robin.getByTestId('admin-user-status')).toContainText('Waiting for approval');
  for (const name of ['Approve', 'Reject', 'Send reset link', 'Delete']) {
    const box = await robin.getByRole('button', { name, exact: true }).boundingBox();
    expect(box!.height, `${name} is a 44 px target`).toBeGreaterThanOrEqual(44);
  }
  const noScroll = async (label: string) => {
    const m = await page.evaluate(() => ({ sw: Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0), iw: window.innerWidth }));
    expect(m.sw, label).toBeLessThanOrEqual(m.iw);
  };
  await noScroll('user list at 320px, dark');

  // Reset asks first; a failed mail is said plainly.
  await robin.getByTestId('user-reset').dispatchEvent('click');
  await expect(robin.getByTestId('confirm-panel')).toContainText('a reset link?');
  await robin.getByTestId('confirm-reset').dispatchEvent('click');
  await expect(page.getByTestId('admin-result')).toHaveText('The reset link could not be emailed. Nothing was changed. Try again.');

  // Delete stays disabled until the address is typed.
  await rows.nth(1).getByTestId('user-delete').dispatchEvent('click');
  const go = rows.nth(1).getByTestId('confirm-delete');
  await expect(go).toBeDisabled();
  await rows.nth(1).getByTestId('delete-email').fill('someone@else.org');
  await expect(go).toBeDisabled();
  await rows.nth(1).getByTestId('delete-email').fill(users[1].email);
  await expect(go).toBeEnabled();
  await noScroll('delete confirmation at 320px, dark');
  await switchTheme(page);
  expect(await page.evaluate(() => document.documentElement.getAttribute('data-theme'))).toBe('light');
  await noScroll('delete confirmation at 320px, light');
  await go.dispatchEvent('click');
  await expect(page.getByTestId('admin-result')).toContainText('was deleted');
  expect(posted).toEqual(['/v1/admin/users/u2/reset-password {}', `/v1/admin/users/u2/delete ${JSON.stringify({ confirm: users[1].email })}`]);
  await expect(page.getByTestId('admin-costs-link')).toHaveAttribute('href', '#/admin');
  await context.close();

  // A member sees no button, and the page itself refuses.
  const member = await browser.newContext({ viewport: { width: 375, height: 740 } });
  const mp = await member.newPage();
  await mp.addInitScript(() => {
    localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e-member', expiresAt: null, user: { id: 'm1', email: 'm@example.com', name: 'Mo', status: 'approved', role: 'member' } }));
  });
  await mp.route(/\/v1\//, (route) => route.abort());
  await mp.goto('./#/settings');
  await expect(mp.getByTestId('account-role')).toHaveText('Member');
  await expect(mp.getByTestId('manage-users')).toHaveCount(0);
  await mp.goto('./#/admin/users');
  await expect(mp.getByTestId('admin-only')).toContainText('Only the admin can open this page.');
  await member.close();
});

test('Listen credits BirdNET, inside the viewport and clear of the tab bar, in Consolidated and Focus at 320 px, with no eBird text', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 320, height: 740 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  const page = await context.newPage();
  for (const layout of ['consolidated', 'focus'] as const) {
    await page.addInitScript((l) => {
      const raw = localStorage.getItem('birdbrain.settings.v1');
      const s = raw ? JSON.parse(raw) : {};
      s.listenLayout = l;
      localStorage.setItem('birdbrain.settings.v1', JSON.stringify(s));
    }, layout);
    await page.goto('./#/listen');
    await page.reload();
    await expect(page.locator('.listen')).toHaveAttribute('data-layout', layout);
    const credit = page.getByTestId('birdnet-credit');
    await expect(credit, layout).toHaveText('Bird ID: BirdNET, Cornell Lab of Ornithology and Chemnitz University of Technology · CC BY-NC-SA 4.0');
    await expect(credit.getByRole('link', { name: 'BirdNET' })).toHaveAttribute('href', 'https://birdnet.cornell.edu');
    await expect(credit.getByRole('link', { name: 'CC BY-NC-SA 4.0' })).toHaveAttribute('href', 'https://creativecommons.org/licenses/by-nc-sa/4.0/');
    await expect(credit).toHaveClass(/source-credit/);
    // Small and muted, never larger than body text.
    const size = await credit.evaluate((e) => parseFloat(getComputedStyle(e).fontSize));
    expect(size, `${layout} credit size`).toBeLessThanOrEqual(12);
    // Inside the viewport, above the tab bar, no horizontal overflow.
    await credit.evaluate((e) => e.scrollIntoView({ block: 'center' }));
    await expect(credit).toBeVisible();
    const box = (await credit.boundingBox())!;
    const bars = await page.evaluate(() => {
      const top = (sel: string) => {
        const n = document.querySelector<HTMLElement>(sel);
        return n && n.offsetParent !== null && getComputedStyle(n).display !== 'none' ? n.getBoundingClientRect().top : Number.POSITIVE_INFINITY;
      };
      return { tabs: top('.tabs'), innerHeight: window.innerHeight, scrollWidth: Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) };
    });
    expect(box.x, `${layout} left edge`).toBeGreaterThanOrEqual(0);
    expect(box.x + box.width, `${layout} right edge`).toBeLessThanOrEqual(320);
    expect(box.y, `${layout} top edge`).toBeGreaterThanOrEqual(0);
    expect(box.y + box.height, `${layout} above the tab bar`).toBeLessThanOrEqual(Math.min(bars.tabs, bars.innerHeight) + 1);
    expect(bars.scrollWidth, `${layout} no horizontal scroll`).toBeLessThanOrEqual(320);
    // Listen shows no eBird data, so it carries no eBird credit or mention.
    expect(await page.locator('.listen').innerText()).not.toMatch(/ebird/i);
  }
  await context.close();
});

test('an answer credits eBird and NatureServe only when its sources include them', async ({ page }) => {
  await page.addInitScript(() => {
    localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'member@example.com', name: 'member', status: 'approved', role: 'member' } }));
    localStorage.setItem('birdbrain.ask-consent.v2:u1', JSON.stringify(['Anthropic Claude', 'Google Gemini']));
    localStorage.setItem('birdbrain.birds.v1:u1', JSON.stringify({ sharing: false, species: [{ sci: 'Acanthis cabaret', lastSeen: '2026-12-01' }], devices: [] }));
  });
  await page.route(/\/v1\//, (route) => route.abort());
  const wiki = { name: 'Wikipedia', url: 'https://en.wikipedia.org/wiki/Lesser_redpoll' };
  const ebird = { name: 'eBird', url: 'https://ebird.org/region/US-IA' };
  const ns = { name: 'NatureServe Explorer', url: 'https://explorer.natureserve.org/Taxon/ELEMENT_GLOBAL.2.1' };
  const answers = [
    { answer: 'Reported twice in Iowa this month [eBird – Recent sightings].', sources: [wiki, ebird, ns] },
    { answer: 'Globally secure [NatureServe Explorer – Status].', sources: [wiki, ns] },
    { answer: 'It eats seeds [Wikipedia – Diet].', sources: [wiki] },
  ];
  let n = 0;
  await page.route(/\/v1\/ask$/, (route) => {
    const a = answers[Math.min(n++, answers.length - 1)];
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ...a, source: { title: 'Lesser redpoll', url: wiki.url }, citations: [], context: 'article', region: 'US-IA' }) });
  });
  await page.goto('./#/species/Acanthis%20cabaret');
  // The bird's page opens with About this bird; "Ask" sits on its picture and opens the chat sheet (DECISIONS.md #208).
  // Wikipedia is not reachable from every test machine, so the picture may be missing: then a plain button asks.
  await expect(page.getByTestId('about-bird')).toBeVisible({ timeout: 60_000 });
  expect(await page.locator('.app-scroll section.card').first().getAttribute('data-testid')).toBe('about-bird');
  await expect(page.getByTestId('ask-box')).toHaveCount(0);
  const opener = page.getByTestId('about-bird').locator('[data-testid="ask-pill"], [data-testid="ask-open"]:not([hidden])');
  await expect(opener).toBeVisible({ timeout: 60_000 });
  await opener.click();
  const box = page.getByTestId('ask-sheet');
  await expect(box).toBeVisible();
  await expect(box.getByRole('heading', { name: /^Ask about the (Lesser )?Redpoll$/ })).toBeVisible(); // V3.0, a member's model, says Redpoll (#136)
  await expect(box.getByTestId('ask-suggestion')).toHaveText(['What does its song sound like?', 'Is it common near me this time of year?', 'How do I tell it apart from similar birds?', 'What does it eat?']);
  await expect(box.getByTestId('ask-sent-note')).toContainText('Sends: species, question, region');
  const question = box.getByLabel('Your question');
  const askOnce = async (q: string) => {
    const turns = await box.getByTestId('ask-turn').count();
    await question.fill(q);
    await box.getByRole('button', { name: 'Ask', exact: true }).click();
    await expect(box.getByTestId('ask-turn')).toHaveCount(turns + 1);
    await expect(box.getByTestId('ask-turn').last().getByTestId('ask-sources')).toBeVisible();
  };

  // 1. eBird and NatureServe used: both credited, in that order, with the right links.
  await askOnce('Seen in my state recently?');
  await expect(box.getByTestId('ask-intro')).toHaveCount(0); // the questions to tap go once one is asked
  const credits = box.getByTestId('ask-turn').last().getByTestId('answer-credits');
  await expect(credits).toHaveText('Local sightings in answers: eBird.org · Conservation status: NatureServe Explorer');
  await expect(credits.getByRole('link', { name: 'eBird.org' })).toHaveAttribute('href', 'https://ebird.org');
  await expect(credits.getByRole('link', { name: 'NatureServe Explorer' })).toHaveAttribute('href', 'https://explorer.natureserve.org');
  await expect(credits).toHaveClass(/answer-credit/);
  // 75% of the answer paragraph's text size, muted.
  const sizes = await box.getByTestId('ask-answer').last().evaluate((e) => ({ answer: parseFloat(getComputedStyle(e.querySelector('p')!).fontSize), credit: parseFloat(getComputedStyle(e.querySelector('.answer-credit')!).fontSize) }));
  expect(sizes.credit).toBeCloseTo(sizes.answer * 0.75, 1);

  // 2. NatureServe only: no eBird text anywhere in the answer.
  await askOnce('Is it threatened?');
  await expect(credits).toHaveText('Conservation status: NatureServe Explorer');
  expect(await box.getByTestId('ask-answer').last().innerText()).not.toMatch(/ebird/i);

  // 3. Wikipedia only: no credit element at all. The thread keeps all three questions.
  await askOnce('What does it eat?');
  await expect(box.getByTestId('ask-turn').last().getByTestId('ask-sources')).toContainText('Wikipedia');
  await expect(box.getByTestId('ask-turn').last().getByTestId('answer-credits')).toHaveCount(0);
  await expect(box.locator('.ask-question')).toHaveText(['Seen in my state recently?', 'Is it threatened?', 'What does it eat?']);
  // Inside the screen at phone width, and Escape closes it, back on the bird's page.
  const size = await box.evaluate((e) => ({ right: e.getBoundingClientRect().right, bottom: e.getBoundingClientRect().bottom, w: window.innerWidth, h: window.innerHeight }));
  expect(size.right).toBeLessThanOrEqual(size.w);
  expect(size.bottom).toBeLessThanOrEqual(size.h);
  await page.keyboard.press('Escape');
  await expect(box).toHaveCount(0);
  await expect(page).toHaveURL(/#\/species\/Acanthis%20cabaret$/);
});

test('Ask needs a bird you have found and your permission; nothing is sent before it, and Settings takes it back (DECISIONS.md #229)', async ({ page }) => {
  await page.addInitScript(() => {
    localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'member@example.com', name: 'member', status: 'approved', role: 'member' } }));
    localStorage.setItem('birdbrain.birds.v1:u1', JSON.stringify({ sharing: false, species: [{ sci: 'Acanthis cabaret', lastSeen: '2026-12-01' }], devices: [] }));
  });
  const asked: string[] = [];
  const json = (body: unknown) => ({ status: 200, contentType: 'application/json', body: JSON.stringify(body) });
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/ai-services$/, (route) => route.fulfill(json({ services: ['Anthropic Claude', 'Google Gemini'] })));
  await page.route(/\/v1\/ask$/, (route) => {
    asked.push(route.request().postData() ?? '');
    return route.fulfill(json({ answer: 'It eats seeds.', source: { title: 'Redpoll', url: 'https://en.wikipedia.org/wiki/Redpoll' }, citations: [], left: 2 }));
  });
  const open = async (species: string) => {
    await page.goto(`./#/species/${encodeURIComponent(species)}`);
    const opener = page.getByTestId('about-bird').locator('[data-testid="ask-pill"], [data-testid="ask-open"]:not([hidden])');
    await expect(opener).toBeVisible({ timeout: 60_000 });
    await opener.click();
  };
  const sheet = page.getByTestId('ask-sheet');
  // Not on the list: told so, and there is nothing to type in.
  await open('Turdus merula');
  await expect(sheet.getByTestId('ask-not-found')).toContainText('You can ask about birds you’ve found.');
  await expect(sheet.getByLabel('Your question')).toHaveCount(0);
  await page.keyboard.press('Escape');
  // On the list: permission first, naming the companies. "Not now" closes the sheet and is not a yes.
  await open('Acanthis cabaret');
  await expect(sheet.getByTestId('ask-consent')).toContainText('Anthropic Claude, or Google Gemini as backup');
  await expect(sheet.getByLabel('Your question')).toHaveCount(0);
  await page.screenshot({ path: 'test-results/ask-consent.png' });
  await sheet.getByTestId('ask-consent-refuse').click();
  await expect(sheet).toHaveCount(0);
  await open('Acanthis cabaret');
  await sheet.getByTestId('ask-consent-allow').click();
  await expect(sheet.getByTestId('ask-limit')).toHaveText('You can ask 3 questions a day, about birds you’ve found.');
  expect(asked).toHaveLength(0);
  await sheet.getByTestId('ask-suggestion').last().click();
  await expect(sheet.getByTestId('ask-left')).toHaveText('2 questions left today.');
  expect(asked).toHaveLength(1);
  await page.keyboard.press('Escape');
  // Settings › Privacy shows the yes and takes it back.
  await page.goto('./#/settings');
  const consent = page.getByTestId('ask-consent-switch');
  await expect(consent).toBeChecked();
  await consent.uncheck();
  // Turning it on again shows the same notice first; only "Allow" turns it on.
  const notice = page.getByTestId('ask-consent-sheet');
  await consent.click();
  await expect(notice).toContainText('Your question is answered by an AI company');
  await expect(notice).toContainText('They don’t get your name, email, recordings or exact position.');
  await expect(notice).toContainText('Asking is for people 18 and over.');
  await notice.getByRole('button', { name: 'Not now' }).click();
  await expect(consent).not.toBeChecked();
  await consent.click();
  await notice.getByRole('button', { name: 'I’m 18 or over. Allow' }).click();
  await expect(consent).toBeChecked();
  await consent.uncheck();
  await open('Acanthis cabaret');
  await expect(sheet.getByTestId('ask-consent')).toBeVisible();
});

test('signed out, Ask on a bird’s page says it is for members and offers the way in', async ({ page }) => {
  await page.route(/\/v1\//, (route) => route.abort());
  await page.goto('./#/species/Acanthis%20cabaret');
  const opener = page.getByTestId('about-bird').locator('[data-testid="ask-pill"], [data-testid="ask-open"]:not([hidden])');
  await expect(opener).toBeVisible({ timeout: 60_000 });
  await opener.click();
  const sheet = page.getByTestId('ask-sheet');
  await expect(sheet.getByTestId('ask-locked')).toHaveText('Asking is for members. Sign in or create an account.');
  await expect(sheet.getByLabel('Your question')).toHaveCount(0);
  await sheet.getByRole('link', { name: 'Sign in or create an account.' }).click();
  await expect(page).toHaveURL(/#\/signin$/);
  await expect(sheet).toHaveCount(0);
});

test('a browser without WebAssembly is told which browsers work, and no model byte is requested', async ({ browser }) => {
  const context = await browser.newContext({ ...devices['iPhone 13'] });
  const page = await context.newPage();
  await page.addInitScript(() => {
    localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated' }));
    Object.defineProperty(window, 'WebAssembly', { value: undefined, configurable: true, writable: true });
  });
  // Every request for a model file (labels.json is the offline species list and stays allowed).
  const modelRequests: string[] = [];
  await page.route(/\/models\/birdnet-v2\.4\//, (route) => {
    if (!/labels\.json$/.test(route.request().url())) modelRequests.push(route.request().url());
    void route.continue();
  });
  await page.goto('./#/listen');
  const listen = page.locator('.listen');
  await expect(listen).toHaveAttribute('data-status', 'unsupported', { timeout: 60_000 });
  const block = page.getByTestId('ready-block');
  await expect(block).toContainText("This browser can't run the bird model.");
  await expect(block).toContainText('It works in current Safari, Chrome, Firefox and Edge.');
  await expect(page.getByTestId('model-status')).toContainText('Browser not supported');
  await expect(page.getByTestId('try-again')).toBeHidden();
  await expect(page.getByTestId('start-stop')).toBeHidden();
  await expect(page.getByTestId('demo')).toHaveCount(0);
  // Give a stray download a moment to show up, then check that none did.
  await page.waitForTimeout(2000);
  expect(modelRequests).toEqual([]);
  // The rest of the app still works, and the text fits at 320 px in both themes.
  // Species is the second view of the Sightings tab (DECISIONS.md #209).
  await page.locator('nav.tabs').getByRole('link', { name: 'Sightings' }).click();
  await page.getByTestId('sightings-switch-species').click();
  await page.getByRole('searchbox', { name: 'Search species' }).fill('redpoll');
  await expect(page.getByTestId('species-list')).toContainText('Lesser Redpoll');
  await page.setViewportSize({ width: 320, height: 640 });
  await page.goto('./#/listen');
  await expect(listen).toHaveAttribute('data-status', 'unsupported');
  for (const theme of ['dark', 'light']) {
    await page.evaluate((t) => document.documentElement.setAttribute('data-theme', t), theme);
    expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) <= window.innerWidth)).toBe(true);
    const box = await block.boundingBox();
    expect(box, theme).not.toBeNull();
    expect(box!.x).toBeGreaterThanOrEqual(0);
    expect(box!.x + box!.width).toBeLessThanOrEqual(320);
    await expect(block).toContainText('It works in current Safari, Chrome, Firefox and Edge.');
  }
  await context.close();
});

test('maps stay under the header and the tab bar while scrolling (DECISIONS.md #74, #118)', async ({ browser }) => {
  // A short screen so the map reaches under the tab bar at first, and under the header after a scroll.
  const context = await browser.newContext({ viewport: { width: 390, height: 360 }, isMobile: true, hasTouch: true });
  const page = await context.newPage();
  await page.addInitScript(() => {
    localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated' }));
    localStorage.setItem('birdbrain.model.v1', 'wanted');
    localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
  });
  await page.goto('./#/map');
  const map = page.getByTestId('map');
  await expect(map.locator('.leaflet-pane').first()).toBeAttached();
  const topmost = (x: number, y: number) =>
    page.evaluate(([px, py]) => {
      const el = document.elementFromPoint(px, py);
      return el?.closest('.app-header') ? 'header' : el?.closest('.tabs') ? 'tabs' : el?.closest('.leaflet-container, .map') ? 'map' : (el?.tagName ?? 'none');
    }, [x, y] as const);
  const tabBox = (await page.locator('.tabs').boundingBox())!;
  const mapBox = (await map.boundingBox())!;
  expect(mapBox.y + mapBox.height, 'the map reaches under the tab bar on this short screen').toBeGreaterThan(tabBox.y);
  expect(await topmost(195, tabBox.y + tabBox.height / 2)).toBe('tabs');
  // Scroll so the map passes under the header (the in-app scroll area scrolls, not the page: DECISIONS.md #118).
  const headerBox = (await page.locator('.app-header').boundingBox())!;
  await page.evaluate((dy) => document.querySelector('.app-scroll')!.scrollBy(0, dy), mapBox.y - headerBox.y);
  await page.waitForTimeout(200);
  const mapAfter = (await map.boundingBox())!;
  expect(mapAfter.y, 'the map now starts under the header').toBeLessThan(headerBox.y + headerBox.height);
  expect(await topmost(195, headerBox.y + headerBox.height / 2)).toBe('header');
  await context.close();
});

test('Sign in and Create account are separate pages; Create account ends on "Waiting for approval"; 320 px in both themes (DECISIONS.md #77)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 812 }, isMobile: true, hasTouch: true, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  const posted: string[] = [];
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/auth\/signup$/, (route) => {
    posted.push(`signup ${route.request().postData()}`);
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ challenge: 'c'.repeat(32), expiresInSeconds: 600 }) });
  });
  await page.route(/\/v1\/auth\/verify$/, (route) => {
    const { code } = JSON.parse(route.request().postData() ?? '{}') as { code: string };
    posted.push(`verify ${code}`);
    if (code !== '246810') return route.fulfill({ status: 401, contentType: 'application/json', body: JSON.stringify({ error: 'invalid_code' }) });
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ token: 't1', expiresAt: null, user: { id: 'u9', email: 'robin@example.com', name: 'Robin', status: 'pending', role: 'member' } }) });
  });

  // Settings › Account offers both, as links to their own pages.
  await page.goto('./#/settings');
  const account = page.getByTestId('account');
  await expect(account.getByRole('link', { name: 'Sign in' })).toHaveAttribute('href', '#/signin');
  await account.getByRole('link', { name: 'Create account' }).click();
  await expect(page).toHaveURL(/#\/signup$/);
  const signup = page.getByTestId('signup-page');
  await expect(signup.getByRole('heading', { name: 'Create account' })).toBeVisible();
  await expect(signup).toContainText('It’s ready as soon as you confirm your email.');
  // The two pages link to each other.
  await signup.getByRole('link', { name: 'Sign in' }).click();
  await expect(page).toHaveURL(/#\/signin$/);
  await expect(page.getByTestId('signin-page').getByRole('heading', { name: 'Sign in' })).toBeVisible();
  await page.getByTestId('to-signup').click();
  await expect(page).toHaveURL(/#\/signup$/);

  // Different passwords: nothing is sent.
  await signup.getByLabel('Your name (what friends see; optional)').fill('Robin');
  await signup.getByLabel('Email').fill('robin@example.com');
  await signup.getByLabel('Password (8 or more characters)').fill('correct horse battery');
  await signup.getByLabel('Password again').fill('correct horse batterx');
  await signup.getByRole('button', { name: 'Create account' }).click();
  expect(await signup.getByLabel('Password again').evaluate((e) => (e as HTMLInputElement).validationMessage)).toBe('The two passwords are different.');
  expect(posted).toEqual([]);

  // Same passwords: the code step, a wrong code stays there, the right one ends on "Waiting for approval".
  await signup.getByLabel('Password again').fill('correct horse battery');
  await signup.getByRole('button', { name: 'Create account' }).click();
  await expect(signup.getByTestId('code-sent')).toHaveText('Enter the 6-digit code sent to robin@example.com to finish. It expires in 10 min.');
  expect(JSON.parse(posted[0].slice('signup '.length))).toEqual({ email: 'robin@example.com', password: 'correct horse battery', name: 'Robin' });
  await signup.getByLabel('6-digit code').fill('000000');
  await signup.getByRole('button', { name: 'Verify' }).click();
  await expect(signup.getByTestId('code-message')).toHaveText('Wrong or expired code. Go back for a new one.');
  await signup.getByLabel('6-digit code').fill('246810');
  await signup.getByRole('button', { name: 'Verify' }).click();
  const pending = signup.getByTestId('signup-pending');
  await expect(pending.getByRole('heading', { name: 'Waiting for approval' })).toBeVisible();
  await expect(pending).toContainText('Account created. You’ll get an email when Sabih approves it.');
  await expect(pending).toContainText('Everything else works meanwhile.');
  expect(posted).toEqual([posted[0], 'verify 000000', 'verify 246810']);

  // Signed in now: both pages say so instead of showing a form, and the Account card shows the wait too.
  await page.goto('./#/signin');
  await expect(page.getByTestId('auth-signed-in')).toContainText('You are signed in as robin@example.com.');
  await page.goto('./#/settings');
  await expect(page.getByTestId('account-status')).toContainText('Waiting for Sabih’s approval');

  // 320 px, both themes: neither page is wider than the screen.
  await page.evaluate(() => localStorage.removeItem('birdbrain.auth.v1'));
  await page.reload(); // a hash change alone keeps the session in memory
  await page.setViewportSize({ width: 320, height: 640 });
  for (const theme of ['dark', 'light']) {
    await page.goto('./#/settings');
    if ((await page.evaluate(() => document.documentElement.getAttribute('data-theme'))) !== theme) await switchTheme(page);
    expect(await page.evaluate(() => document.documentElement.getAttribute('data-theme'))).toBe(theme);
    for (const hash of ['#/signup', '#/signin']) {
      await page.goto(`./${hash}`);
      await expect(page.locator('form').first()).toBeVisible();
      expect(await page.evaluate(() => document.querySelector('main.view')!.scrollWidth), `${theme} ${hash} at 320 px`).toBeLessThanOrEqual(320);
    }
  }
  await context.close();
});

test('Forgot password and the reset page: an emailed link, the new password typed twice, the token kept out of the address bar (DECISIONS.md #78)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 812 }, isMobile: true, hasTouch: true, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  const posted: string[] = [];
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/auth\/forgot-password$/, (route) => {
    posted.push(`forgot ${route.request().postData()}`);
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true }) });
  });
  await page.route(/\/v1\/auth\/reset-password$/, (route) => {
    const body = JSON.parse(route.request().postData() ?? '{}') as { token: string; newPassword: string };
    posted.push(`reset ${body.token} ${body.newPassword}`);
    if (body.token !== 'tok_live_0123456789abcdef') return route.fulfill({ status: 400, contentType: 'application/json', body: JSON.stringify({ error: 'invalid_token' }) });
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true }) });
  });

  // Sign in › Forgot password? › the same answer for any address.
  await page.goto('./#/signin');
  await page.getByRole('link', { name: 'Forgot password?' }).click();
  await expect(page).toHaveURL(/#\/forgot-password$/);
  const forgot = page.getByTestId('forgot-page');
  await forgot.getByLabel('Email').fill('sam@example.com');
  await forgot.getByRole('button', { name: 'Email me a reset link' }).click();
  await expect(forgot.getByTestId('forgot-sent')).toContainText('If that address has an account, a reset link is on its way');
  expect(posted).toEqual(['forgot {"email":"sam@example.com"}']);

  // The emailed link: the token leaves the address bar at once.
  await page.goto('./#/reset-password?token=tok_live_0123456789abcdef');
  const reset = page.getByTestId('reset-page');
  await expect(reset.getByRole('heading', { name: 'Choose a new password' })).toBeVisible();
  await expect(page).toHaveURL(/#\/reset-password$/);
  // Different passwords: nothing is sent.
  await reset.getByLabel('New password (8 or more characters)').fill('a brand new password');
  await reset.getByLabel('New password again').fill('a brand new passwork');
  await reset.getByRole('button', { name: 'Save new password' }).click();
  expect(await reset.getByLabel('New password again').evaluate((e) => (e as HTMLInputElement).validationMessage)).toBe('The two passwords are different.');
  expect(posted).toHaveLength(1);
  await reset.getByLabel('New password again').fill('a brand new password');
  await reset.getByRole('button', { name: 'Save new password' }).click();
  await expect(reset.getByTestId('reset-done')).toContainText('Password changed and you’re signed out everywhere.');
  expect(posted[1]).toBe('reset tok_live_0123456789abcdef a brand new password');
  await reset.getByRole('link', { name: 'Sign in' }).click();
  await expect(page).toHaveURL(/#\/signin$/);

  // A used or expired link says so and offers a new one.
  await page.goto('./#/reset-password?token=tok_used_0123456789abcdef');
  await page.getByLabel('New password (8 or more characters)').fill('another new password');
  await page.getByLabel('New password again').fill('another new password');
  await page.getByRole('button', { name: 'Save new password' }).click();
  await expect(page.getByTestId('auth-message')).toHaveText('Link expired or already used. Ask for a new one.');
  await expect(page.getByRole('link', { name: 'Ask for a new link' })).toHaveAttribute('href', '#/forgot-password');

  // No token at all.
  await page.goto('./#/reset-password');
  await page.reload();
  await expect(page.getByTestId('reset-no-token')).toContainText('Incomplete link.');

  // 320 px, both themes.
  await page.setViewportSize({ width: 320, height: 640 });
  for (const theme of ['dark', 'light']) {
    await page.goto('./#/settings');
    if ((await page.evaluate(() => document.documentElement.getAttribute('data-theme'))) !== theme) await switchTheme(page);
    for (const hash of ['#/forgot-password', '#/reset-password?token=tok_live_0123456789abcdef']) {
      await page.goto(`./${hash}`);
      await expect(page.locator('form').first()).toBeVisible();
      expect(await page.evaluate(() => document.querySelector('main.view')!.scrollWidth), `${theme} ${hash} at 320 px`).toBeLessThanOrEqual(320);
    }
  }
  await context.close();
});

test('My account: friends open with a "Share with" switch each and Remove; Settings links to it; 320 px in both themes (DECISIONS.md #79)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 812 }, isMobile: true, hasTouch: true, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  await page.addInitScript(() => localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'member@example.com', name: 'Sam', status: 'approved', role: 'member' } })));
  const now = Date.now();
  const friends = [
    { id: 'f1', name: 'Robin', since: now - 86_400_000 * 10, sharing: true },
    { id: 'f2', name: 'Alexandria Montgomery-Featherstonehaugh', since: now - 86_400_000 * 3, sharing: false },
  ];
  const posted: string[] = [];
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/friends$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ friends, invites: [] }) }));
  await page.route(/\/v1\/friends\/f\d\/(share|remove)$/, (route) => {
    const url = route.request().url();
    posted.push(`${url.slice(url.indexOf('/v1/'))} ${route.request().postData()}`);
    if (url.includes('/f2/share')) return route.fulfill({ status: 500, contentType: 'application/json', body: JSON.stringify({ error: 'internal_error' }) });
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, sharing: false }) });
  });

  // Settings › Account is a summary with the way in.
  await page.goto('./#/settings');
  await expect(page.getByTestId('my-account-link')).toContainText('Password, friends and sharing');
  await expect(page.getByTestId('friend')).toHaveCount(0);
  await page.getByTestId('my-account-link').click();
  await expect(page).toHaveURL(/#\/account$/);

  // Friends are open, each with its own switch.
  const rows = page.getByTestId('friend');
  await expect(rows).toHaveCount(2);
  const robin = rows.filter({ hasText: 'Robin' });
  const alex = rows.filter({ hasText: 'Alexandria' });
  await expect(robin.getByRole('checkbox', { name: 'Share my species list with Robin' })).toBeChecked();
  await expect(alex.getByTestId('friend-share')).not.toBeChecked();
  await expect(robin).toContainText('Share with Robin');

  // Turning it off for Robin: one request, a plain notice.
  await robin.getByTestId('friend-share').uncheck();
  await expect(page.getByText('Robin no longer sees your list (you still see theirs).')).toBeVisible();
  expect(posted).toEqual(['/v1/friends/f1/share {"on":false}']);
  await expect(robin.getByTestId('friend-share')).not.toBeChecked();
  // A failed change puts the switch back and says so.
  await alex.getByTestId('friend-share').click(); // not check(): the switch snaps back as soon as the server refuses
  await expect(page.locator('.notice.error')).toBeVisible();
  await expect(alex.getByTestId('friend-share')).not.toBeChecked();
  // Block or report (DECISIONS.md #230): says what it does, and Cancel sends nothing.
  await page.route(/\/v1\/blocks$/, (route) => {
    posted.push(`/v1/blocks ${route.request().postData()}`);
    return route.fulfill({ status: 200, contentType: 'application/json', body: '{"ok":true}' });
  });
  const before = posted.length;
  await alex.getByTestId('friend-block').click();
  await expect(page.getByTestId('block-sheet')).toContainText('They aren’t told.');
  await page.getByTestId('choice-cancel').click();
  expect(posted).toHaveLength(before);
  await alex.getByTestId('friend-block').click();
  await page.getByTestId('choice-unwanted').click();
  await expect(page.getByText('Alexandria Montgomery-Featherstonehaugh is blocked, and your report was sent.')).toBeVisible();
  expect(posted.at(-1)).toBe('/v1/blocks {"kind":"friend","id":"f2","report":"unwanted"}');
  // Remove is separate and still there.
  await robin.getByTestId('friend-remove').click();
  await expect.poll(() => posted.at(-1)).toBe('/v1/friends/f1/remove {}');

  // 320 px, both themes: nothing wider than the screen, and the switch is a full-size tap target.
  await page.setViewportSize({ width: 320, height: 700 });
  for (const theme of ['dark', 'light']) {
    await page.goto('./#/settings');
    if ((await page.evaluate(() => document.documentElement.getAttribute('data-theme'))) !== theme) await switchTheme(page);
    await page.goto('./#/account');
    await expect(page.getByTestId('friend')).toHaveCount(2);
    expect(await page.evaluate(() => document.querySelector('main.view')!.scrollWidth), `${theme} My account at 320 px`).toBeLessThanOrEqual(320);
    const share = await page.getByTestId('friend').first().locator('.friend-share').boundingBox();
    expect(share!.height, `${theme} switch row height`).toBeGreaterThanOrEqual(44);
  }
  await context.close();
});

test('Invite links: Create account says who invited them, asks before sharing back, and the sender is told the address is new (DECISIONS.md #80)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 812 }, isMobile: true, hasTouch: true, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  const signups: Array<Record<string, unknown>> = [];
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/auth\/invite-info$/, (route) => {
    const { token } = JSON.parse(route.request().postData() ?? '{}') as { token: string };
    if (token !== 'inv_live_0123456789abcdef') return route.fulfill({ status: 404, contentType: 'application/json', body: JSON.stringify({ error: 'not_found' }) });
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ fromName: 'Alex', expiresAt: Date.now() + 86_400_000 }) });
  });
  await page.route(/\/v1\/auth\/signup$/, (route) => {
    signups.push(JSON.parse(route.request().postData() ?? '{}') as Record<string, unknown>);
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ challenge: 'c'.repeat(32), expiresInSeconds: 600 }) });
  });
  await page.route(/\/v1\/auth\/verify$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ token: 't1', expiresAt: null, user: { id: 'u9', email: 'robin@example.com', name: 'Robin', status: 'pending', role: 'member' } }) }));

  // A live link: who invited them, the box unticked, the token out of the address bar.
  await page.goto('./#/signup?invite=inv_live_0123456789abcdef');
  const signup = page.getByTestId('signup-page');
  await expect(signup.getByTestId('signup-invite')).toContainText('Alex invited you.');
  await expect(signup.getByTestId('signup-invite-more')).toContainText('Once you confirm your email, you’ll be friends and see Alex’s birds.');
  await expect(page).toHaveURL(/#\/signup$/);
  const box = signup.getByRole('checkbox', { name: 'Share my birds with Alex' });
  await expect(box).not.toBeChecked();
  await box.check();
  await signup.getByLabel('Email').fill('robin@example.com');
  await signup.getByLabel('Password (8 or more characters)').fill('correct horse battery');
  await signup.getByLabel('Password again').fill('correct horse battery');
  await signup.getByRole('button', { name: 'Create account' }).click();
  await signup.getByLabel('6-digit code').fill('123456');
  await signup.getByRole('button', { name: 'Verify' }).click();
  await expect(signup.getByTestId('signup-pending')).toBeVisible();
  expect(signups[0]).toEqual({ email: 'robin@example.com', password: 'correct horse battery', invite: 'inv_live_0123456789abcdef', shareWithInviter: true });
  // The tick is this person's "Share my species list" consent on this phone.
  expect(await page.evaluate(() => localStorage.getItem('birdbrain.share.v1:u9'))).toBe('on');

  // A used or expired link: a plain note, and the account is created without it.
  await page.evaluate(() => localStorage.removeItem('birdbrain.auth.v1'));
  await page.reload(); // sign out in memory first; the link is then opened like any other
  await page.goto('./#/signup?invite=inv_used_0123456789abcdef');
  await expect(page.getByTestId('signup-invite-expired')).toContainText('This invite has expired or was used. You can still sign up and ask for a new one.');
  await expect(page.getByTestId('signup-share-back')).toHaveCount(0);

  // The sender: an address without an account is said so plainly, and the note says what sharing does.
  await page.evaluate(() => localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'alex@example.com', name: 'Alex', status: 'approved', role: 'member' } })));
  await page.route(/\/v1\/friends$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ friends: [], invites: [] }) }));
  await page.route(/\/v1\/friends\/invite$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ ok: true, message: 'They don’t have an account yet, so we emailed them a link to create one. You become friends once they confirm their email.', newAccount: true }) }));
  await page.goto('./#/account');
  await page.reload();
  await expect(page.getByTestId('invite-share-note')).toHaveText('Your list isn’t shared. Turn on sharing above for friends to see it.');
  await page.getByTestId('invite-email').fill('kim@example.com');
  await page.getByTestId('invite-send').click();
  await expect(page.getByText('They don’t have an account yet, so we emailed them a link to create one.')).toBeVisible();
  await context.close();
});

test('signed in means returning: no welcome at startup or after signing in, Listen in Focus, and still no download (DECISIONS.md #81)', async ({ browser }) => {
  // 1. A stored session and nothing else (no settings, no model flag, nothing cached).
  const context = await browser.newContext({ viewport: { width: 375, height: 812 }, isMobile: true, hasTouch: true, serviceWorkers: 'block' });
  const page = await context.newPage();
  let modelRequests = 0;
  await page.route(MODEL_FILE, (route) => {
    modelRequests++;
    return route.abort();
  });
  await page.route(/\/v1\//, (route) => route.abort());
  await page.addInitScript(() => {
    if (!sessionStorage.getItem('seeded')) {
      localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'sam@example.com', name: 'Sam', status: 'approved', role: 'admin' } }));
      sessionStorage.setItem('seeded', '1');
    }
  });
  await page.goto('./#/listen');
  await expect(page.locator('.listen')).toHaveClass(/listen-focus-layout/);
  await expect(page.getByTestId('welcome')).toHaveCount(0);
  await expect(page.getByTestId('model-status')).toHaveText('Not loaded');
  expect(modelRequests).toBe(0);
  await context.close();

  // 2. A true first visit: the welcome, then signing in from it takes the welcome away.
  const fresh = await browser.newContext({ viewport: { width: 375, height: 812 }, isMobile: true, hasTouch: true, serviceWorkers: 'block' });
  const p2 = await fresh.newPage();
  let p2Model = 0;
  await p2.route(MODEL_FILE, (route) => {
    p2Model++;
    return route.abort();
  });
  await p2.route(/\/v1\//, (route) => route.abort());
  await p2.route(/\/v1\/auth\/login$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ challenge: 'c'.repeat(32), expiresInSeconds: 600 }) }));
  await p2.route(/\/v1\/auth\/verify$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ token: 't', expiresAt: null, user: { id: 'u2', email: 'kim@example.com', name: 'Kim', status: 'approved', role: 'member' } }) }));
  await p2.goto('./#/listen');
  await expect(p2.getByTestId('welcome')).toBeVisible();
  await p2.goto('./#/signin');
  await p2.getByLabel('Email').fill('kim@example.com');
  await p2.getByLabel('Password').fill('correct horse battery');
  await p2.getByRole('button', { name: 'Sign in' }).click();
  await p2.getByLabel('6-digit code').fill('123456');
  await p2.getByRole('button', { name: 'Verify' }).click();
  await expect(p2).toHaveURL(/#\/account$/);
  await p2.getByRole('link', { name: 'Listen' }).click();
  await expect(p2.getByTestId('welcome')).toHaveCount(0);
  await expect(p2.locator('.listen')).toHaveClass(/listen-focus-layout/);
  expect(p2Model).toBe(0);
  await fresh.close();
});

test('a browser that refuses to store Blobs (Safari private tab) still saves an imported recording as bytes, and it plays and re-analyses (DECISIONS.md #82)', async ({ page }) => {
  // Make IndexedDB behave like Safari in a private tab: any put of a value holding a Blob fails.
  await page.addInitScript(() => {
    const realPut = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (value: unknown, key?: IDBValidKey) {
      if (value && typeof value === 'object' && (value as { blob?: unknown }).blob instanceof Blob) {
        throw new DOMException('Error preparing Blob/File data to be stored in object store', 'UnknownError');
      }
      return key === undefined ? realPut.call(this, value) : realPut.call(this, value, key);
    };
  });
  const errors: string[] = [];
  page.on('pageerror', (e) => errors.push(e.message));
  await page.goto('./#/recordings');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await page.locator('#import-file').setInputFiles('public/samples/birdnet-sample.wav');
  await page.waitForURL(/#\/recordings\/.+/, { timeout: 60_000 });
  await expect(page.getByText(/Analysed \d+ windows/)).toBeVisible({ timeout: 120_000 });
  await expect(page.getByTestId('recording-detections')).toContainText('Redpoll');
  await expect(page.getByText('Error preparing Blob/File data')).toHaveCount(0);
  // Stored without a Blob, as bytes...
  const stored = await page.evaluate(
    () =>
      new Promise<{ hasBlob: boolean; bytes: number; type: string }>((resolve, reject) => {
        const open = indexedDB.open('sabihs-birdbrain');
        open.onerror = () => reject(open.error);
        open.onsuccess = () => {
          // Audio lives in its own store since DECISIONS.md #87.
          const req = open.result.transaction('audio').objectStore('audio').getAll();
          req.onsuccess = () => {
            const r = req.result[0] as { blob?: Blob; audioBytes?: ArrayBuffer; audioType?: string };
            resolve({ hasBlob: r.blob instanceof Blob, bytes: r.audioBytes?.byteLength ?? 0, type: r.audioType ?? '' });
          };
        };
      }),
  );
  expect(stored.hasBlob).toBe(false);
  expect(stored.bytes).toBeGreaterThan(100_000);
  expect(stored.type).toBe('audio/wav');
  // ...and after a reload it still opens with its audio and can be analysed again.
  await page.reload();
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await expect(page.locator('audio')).toHaveAttribute('src', /^blob:/);
  expect(await page.locator('audio').evaluate((a) => new Promise<number>((res) => ((a as HTMLAudioElement).readyState >= 1 ? res((a as HTMLAudioElement).duration) : a.addEventListener('loadedmetadata', () => res((a as HTMLAudioElement).duration)))))).toBeGreaterThan(2.5);
  await page.getByTestId('reanalyze').click();
  await expect(page.getByText(/Analysed \d+ windows/)).toBeVisible({ timeout: 120_000 });
  expect(errors).toEqual([]);
});

test('Focus: the big Start page once per session and day; Stop/Record and Start pinned above the tab bar; earlier birds by tap; Stop keeps the birds (DECISIONS.md #83)', async ({ browser }) => {
  const shots = process.env.FOCUS_SHOTS;
  const context = await browser.newContext({ ...devices['iPhone 13'], permissions: ['microphone'] });
  const page = await context.newPage();
  await page.addInitScript(() => {
    if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'focus' }));
    localStorage.setItem('birdbrain.model.v1', 'wanted');
    localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
  });
  await page.goto('./#/listen');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  const listen = page.locator('.listen');
  // First time in this session: the introduction with the big button.
  await expect(listen).toHaveClass(/focus-intro/);
  await expect(page.getByTestId('start-stop')).toBeVisible();
  await expect(page.getByTestId('dock')).toBeHidden();

  const tabsTop = async () => (await page.locator('nav.tabs, .tabs').first().boundingBox())!.y;
  await page.getByTestId('start-stop').click();
  await expect(page.getByTestId('model-status')).toContainText('Listening', { timeout: 30_000 });
  await expect(listen).not.toHaveClass(/focus-intro/);
  // Stop and Record sit just above the tab bar.
  const panel = page.getByTestId('listen-panel');
  await expect(panel).toBeVisible();
  const pb = (await panel.boundingBox())!;
  expect(Math.abs(pb.y + pb.height - (await tabsTop()))).toBeLessThanOrEqual(2);
  await expect(page.getByTestId('focus-latest').getByTestId('result-card')).toBeVisible();
  // The latest bird is not hidden behind the bar.
  const card = (await page.getByTestId('focus-latest').boundingBox())!;
  expect(card.y).toBeLessThan(pb.y);
  if (shots) await page.screenshot({ path: `${shots}/focus-listening.png` });

  // Earlier birds: a button right under the highlighted bird; no sheet, no swipe.
  await expect(page.getByTestId('more-sheet')).toHaveCount(0);
  const more = page.getByTestId('more-birds');
  if (await more.isVisible()) {
    await expect(more).toHaveText(/^Earlier birds \(\d+\)$/);
    await expect(more).toHaveAttribute('aria-expanded', 'false');
    await more.click();
    await expect(page.getByTestId('focus-more')).toBeVisible();
    await expect(more).toHaveText('Hide earlier birds');
    await more.click();
    await expect(page.getByTestId('focus-more')).toBeHidden();
  }

  // Stop: the birds stay, the big page does not come back, Start sits above the tab bar.
  await page.getByTestId('stop').click();
  await expect(page.getByTestId('model-status')).toContainText('Model ready');
  await expect(page.getByTestId('focus-latest').getByTestId('result-card')).toBeVisible();
  await expect(page.getByTestId('start-stop')).toBeHidden();
  const dockStart = page.getByTestId('dock-start');
  await expect(dockStart).toBeVisible();
  const db = (await page.getByTestId('dock').boundingBox())!;
  expect(Math.abs(db.y + db.height - (await tabsTop()))).toBeLessThanOrEqual(2);
  expect((await dockStart.boundingBox())!.height).toBeGreaterThanOrEqual(48);
  if (shots) await page.screenshot({ path: `${shots}/focus-stopped.png` });

  // Same session after a reload: still no introduction.
  await page.reload();
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await expect(listen).not.toHaveClass(/focus-intro/);
  await expect(page.getByTestId('focus-latest')).toContainText('No birds yet. Tap Start listening below.');
  await expect(dockStart).toBeVisible();
  // A new day in the same session: the introduction again.
  await page.evaluate(() => sessionStorage.setItem('birdbrain.focus-intro.v1', '2000-01-01'));
  await page.reload();
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await expect(listen).toHaveClass(/focus-intro/);
  await expect(page.getByTestId('start-stop')).toBeVisible();

  // 320 px, both themes, after the introduction: nothing wider than the screen.
  await page.evaluate(() => sessionStorage.removeItem('birdbrain.focus-intro.v1'));
  await page.setViewportSize({ width: 320, height: 640 });
  await page.getByTestId('start-stop').click();
  await expect(page.getByTestId('model-status')).toContainText('Listening', { timeout: 30_000 });
  for (const theme of ['dark', 'light']) {
    if ((await page.evaluate(() => document.documentElement.getAttribute('data-theme'))) !== theme) await switchTheme(page);
    expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0)), `${theme} at 320 px`).toBeLessThanOrEqual(320);
    if (shots) await page.screenshot({ path: `${shots}/focus-320-${theme}.png` });
  }
  await page.getByTestId('stop').click();
  await context.close();
});

test('after the first model download the app asks once to keep storage, says why, and Settings explains it (DECISIONS.md #84)', async ({ browser }) => {
  const context = await browser.newContext({ ...devices['iPhone 13'], serviceWorkers: 'block' });
  const page = await context.newPage();
  // Count the requests and let the test decide the answer; the browser's own choice is not under test.
  await page.addInitScript(() => {
    const w = window as unknown as { persistCalls: number };
    w.persistCalls = 0;
    Object.defineProperty(navigator.storage, 'persisted', { value: async () => false });
    Object.defineProperty(navigator.storage, 'persist', { value: async () => ((w.persistCalls += 1), true) });
  });
  await page.goto('./#/listen');
  await page.getByTestId('welcome-start').click();
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await expect(page.getByText('Asking your browser to keep the model and sightings, so low space can’t delete them.')).toBeVisible();
  await expect.poll(() => page.evaluate(() => (window as unknown as { persistCalls: number }).persistCalls)).toBe(1);
  expect(await page.evaluate(() => localStorage.getItem('birdbrain.persist-asked.v1'))).not.toBeNull();
  // A later load does not ask again.
  await page.reload();
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  expect(await page.evaluate(() => (window as unknown as { persistCalls: number }).persistCalls)).toBe(0);
  // Settings says why it matters.
  await page.goto('./#/settings');
  await expect(page.getByTestId('persist-explained')).toContainText('the browser may delete them when space is low');
  await context.close();
});

test('a reset or invite link survives a second drawing of its page (two quick address changes) (DECISIONS.md #86)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 812 }, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/auth\/invite-info$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ fromName: 'Alex', expiresAt: Date.now() + 86_400_000 }) }));
  await page.goto('./#/listen');
  await expect(page.locator('.listen')).toBeVisible();
  // Both changes in one go queue two hashchange events; the second drawing reads the cleaned address.
  await page.evaluate(() => {
    location.hash = '#/signin';
    location.hash = '#/reset-password?token=tok_twice_0123456789abcdef';
  });
  await expect(page.getByTestId('reset-page')).toBeVisible();
  await expect(page.getByLabel('New password (8 or more characters)')).toBeVisible();
  await expect(page.getByTestId('reset-no-token')).toHaveCount(0);
  await expect(page).toHaveURL(/#\/reset-password$/);
  await page.evaluate(() => {
    location.hash = '#/signin';
    location.hash = '#/signup?invite=inv_twice_0123456789abcdef';
  });
  await expect(page.getByTestId('signup-invite')).toContainText('Alex invited you.');
  await expect(page).toHaveURL(/#\/signup$/);
  await context.close();
});

test('the AI services are named from the server, asked only when shown, and kept for offline (DECISIONS.md #90)', async ({ page }) => {
  const asked: string[] = [];
  let reachable = true;
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/ai-services$/, (route) => {
    asked.push(route.request().url());
    return reachable ? route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ services: ['Anthropic Claude', 'Google Gemini'] }) }) : route.abort();
  });
  await page.goto('./#/settings');
  const wws = page.getByTestId('what-we-store');
  await expect(wws).toBeVisible();
  // Nothing is asked until the section is opened; before that the line says "an AI service".
  expect(asked).toHaveLength(0);
  await wws.getByText('What we store').click();
  await expect(wws.getByTestId('wws-ai')).toHaveText('The question and those sources go to Anthropic Claude, or Google Gemini as backup; none of them sees your name, email or exact location.');
  expect(asked).toHaveLength(1);
  await page.goto('./#/help');
  await expect(page.getByTestId('help-ai-services')).toHaveText('Anthropic Claude, or Google Gemini as backup');
  // Offline after a reload: the stored names are used.
  reachable = false;
  await page.reload();
  await expect(page.getByTestId('help-ai-services')).toHaveText('Anthropic Claude, or Google Gemini as backup');
});

test('a bird matched by sound but not usual here is counted, can be kept, is marked "sound only", and its clip is in Recordings (DECISIONS.md #93, #102)', async ({ playwright }) => {
  // The sample redpoll recording plays as the microphone; the location is Sydney, where redpolls do not occur,
  // so the location filter hides the match instead of showing it.
  const browser = await playwright.chromium.launch({
    args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', `--use-file-for-fake-audio-capture=${process.cwd()}/public/samples/birdnet-sample.wav`],
  });
  const context = await browser.newContext({ ...devices['iPhone 13'], permissions: ['microphone'], baseURL: test.info().project.use.baseURL });
  await context.addInitScript(() => {
    localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated', locationMode: 'manual', manualLat: -33.87, manualLon: 151.21, useWeek: true }));
    localStorage.setItem('birdbrain.model.v1', 'wanted');
    localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
  });
  const page = await context.newPage();
  await page.goto('./#/listen');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await page.getByTestId('start-stop').click();
  // While listening the banner carries the count (DECISIONS.md #103); the old line is hidden.
  const banner = page.getByTestId('location-banner');
  const toggle = page.getByTestId('location-banner-count');
  await expect(toggle).toHaveText(/^\d+ · show$/, { timeout: 90_000 });
  await expect(banner).toContainText('Not usual here:');
  await expect(page.getByTestId('not-usual-toggle')).toBeHidden();
  // Not shown as a detection: no card for it in the results.
  await expect(page.getByTestId('results').getByTestId('result-card')).toHaveCount(0);
  await toggle.click();
  await expect(toggle).toHaveText(/^\d+ · hide$/);
  const row = page.getByTestId('not-usual-row').first();
  await expect(row).toContainText('Not usual here (location filter)');
  await expect(row).toContainText(/\d+%/);
  const kept = (await row.getAttribute('data-species'))!;
  // Its link tells the species page it came from here (DECISIONS.md #140).
  expect(await row.locator('a.chip').getAttribute('href')).toBe(`#/species/${encodeURIComponent(kept)}?from=not-usual`);
  await row.getByTestId('keep-sighting').click();
  await expect(page.getByText(/kept\. Verified by sound only, not location: this bird isn’t usually here\./)).toBeVisible();
  // Now a sighting like any other, with the note.
  const card = page.getByTestId('results').getByTestId('result-card').first();
  await expect(card).toBeVisible();
  await expect(card.getByTestId('sound-only-note')).toHaveText('Verified by sound only, not location: this bird isn’t usually here.');
  await page.getByTestId('stop').click();
  await expect(banner).toBeHidden();
  // Saved: the Species tab ticks it as spotted.
  await page.goto('./#/species');
  await page.getByTestId('spotted-filter').click();
  await expect(page.getByTestId('species-list').locator(`[href*="${encodeURIComponent(kept)}"]`).first()).toBeVisible();
  // And its 3 s window is in Recordings, like any auto-saved detection (DECISIONS.md #102).
  await page.goto('./#/recordings');
  await expect(page.locator(`[data-testid="recording-row"][data-species="${kept}"]`).first()).toBeVisible();
  // Its species page, opened from "Not usual here", says so and where it lives in Wikipedia's words (DECISIONS.md #140).
  await context.route(/wikipedia\.org\/w\/api\.php.*prop=extracts/, (route) =>
    route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ query: { pages: [{ title: 'Lesser redpoll', extract: 'The lesser redpoll is a finch.\n\n== Distribution and habitat ==\nIt breeds in Britain and central Europe, and winters further south.\n\nA second paragraph.' }] } }) }),
  );
  await page.goto(`./#/species/${encodeURIComponent(kept)}?from=not-usual`);
  const notUsual = page.getByTestId('not-usual-card');
  await expect(notUsual).toContainText('Not usual where you are');
  await expect(notUsual).toContainText('which is why Listen said “Not usual here”');
  await expect(page.getByTestId('not-usual-where')).toContainText('It breeds in Britain and central Europe, and winters further south.');
  await expect(page.getByTestId('not-usual-where')).not.toContainText('A second paragraph.');
  await expect(page.getByTestId('not-usual-where')).toContainText('From Wikipedia, “Distribution and habitat”. Read more');
  // The same page opened any other way has no such card, and the decluttered lines are gone.
  await page.goto(`./#/species/${encodeURIComponent(kept)}`);
  await expect(page.getByRole('heading', { level: 2 }).first()).toBeVisible();
  await expect(page.getByTestId('not-usual-card')).toHaveCount(0);
  await expect(page.getByText('Its colour throughout the app.')).toHaveCount(0);
  await expect(page.getByText('Tap for history and map. On this phone only.')).toHaveCount(0);
  await browser.close();
});

test('the header title never sits under the account button, at 320 and 375 px, signed out and with a long name (DECISIONS.md #128)', async ({ browser }) => {
  for (const width of [320, 375]) {
    for (const user of [null, { id: 'm1', email: 'm@example.com', name: 'Maximilianagrace', status: 'approved', role: 'member' }, { id: 'p1', email: 'p@example.com', name: 'Pat', status: 'pending', role: 'member' }]) {
      const context = await browser.newContext({ viewport: { width, height: 700 }, serviceWorkers: 'block' });
      const page = await context.newPage();
      await page.addInitScript(returningVisitor);
      await page.addInitScript((u) => {
        if (u) localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 't', expiresAt: null, user: u }));
      }, user);
      await page.route(/\/v1\/|\/models\/birdnet-v2\.4\/(?!labels\.json)/, (route) => route.abort());
      await page.goto('./#/species');
      await expect(page.getByTestId('account-button')).toBeVisible();
      const m = await page.evaluate(() => {
        const btn = document.querySelector('[data-testid="account-button"]') as HTMLElement;
        const h1 = document.querySelector('.app-header h1') as HTMLElement;
        return { titleRight: h1.getBoundingClientRect().right, btnLeft: btn.getBoundingClientRect().left, titleFits: h1.scrollWidth <= h1.clientWidth + 1, sw: Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) };
      });
      const label = `${user?.name ?? 'signed out'} at ${width}px`;
      expect(m.titleRight, label).toBeLessThanOrEqual(m.btnLeft + 0.5);
      expect(m.titleFits, label).toBe(true);
      expect(m.sw, label).toBeLessThanOrEqual(width);
      await context.close();
    }
  }
});

test('Recordings by day: a card per recording, "keep the birds" when deleting, delete a day (DECISIONS.md #210)', async ({ page }) => {
  await page.goto('./#/recordings');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  for (let i = 0; i < 2; i++) {
    await page.goto('./#/recordings');
    await page.locator('#import-file').setInputFiles('public/samples/birdnet-sample.wav');
    await page.waitForURL(/#\/recordings\/.+/, { timeout: 60_000 });
    await expect(page.getByText(/Analysed \d+ windows/)).toBeVisible({ timeout: 120_000 });
  }
  await page.goto('./#/recordings');
  // One day, its heading with the delete button, a card per recording: top bird, the facts, its birds with their bars.
  await expect(page.getByTestId('recordings-day')).toHaveCount(1);
  await expect(page.getByTestId('recordings-day').getByTestId('day-heading')).toHaveCount(1);
  const cards = page.getByTestId('recording-row');
  await expect(cards).toHaveCount(2);
  await expect(cards.first().locator('.title')).toHaveText('Lesser Redpoll');
  await expect(cards.first()).toContainText(/birdnet-sample · .* · 0:03 · .* · import · \d+%/);
  await expect(cards.first().locator('.chip')).toHaveCount(2);
  await expect(cards.first()).toContainText('Common Redpoll');
  expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - window.innerWidth)).toBeLessThanOrEqual(0);

  // A card opens that recording. A tap on its picture plays from there.
  await cards.first().click();
  await expect(page).toHaveURL(/#\/recordings\/.+/);
  await expect(page.getByText('Tap to play from there.')).toBeVisible();

  // Delete the sound, keep the birds: the recording goes, its sightings stay without a sound.
  await page.getByRole('button', { name: 'Delete', exact: true }).click();
  const sheet = page.getByTestId('delete-recording-sheet');
  await expect(sheet).toContainText('Keep the birds: they stay in Sightings without this sound. Or remove them with it.');
  await expect(sheet.getByTestId('choice-one')).toHaveText('Delete the sound and its birds');
  await sheet.getByTestId('choice-keep').click();
  await expect(page).toHaveURL(/#\/recordings$/);
  await expect(cards).toHaveCount(1);
  await page.goto('./#/sightings');
  await expect(page.getByTestId('sighting-row')).toHaveCount(4);
  // Delete the sound and its birds: the other recording's two sightings go with it.
  await page.goto('./#/recordings');
  await cards.first().click();
  await page.getByRole('button', { name: 'Delete', exact: true }).click();
  await page.getByTestId('delete-recording-sheet').getByTestId('choice-one').click();
  await expect(page.getByTestId('recordings-list')).toContainText('No recordings yet');
  await page.goto('./#/sightings');
  await expect(page.getByTestId('sighting-row')).toHaveCount(2);

  // Delete a day from Recordings: the same question as on Sightings, and everything from that day goes.
  await page.goto('./#/recordings');
  await page.locator('#import-file').setInputFiles('public/samples/birdnet-sample.wav');
  await page.waitForURL(/#\/recordings\/.+/, { timeout: 60_000 });
  await expect(page.getByText(/Analysed \d+ windows/)).toBeVisible({ timeout: 120_000 });
  await page.goto('./#/recordings');
  await page.getByTestId('day-delete').click();
  await expect(page.getByTestId('delete-day-sheet')).toContainText('4 sightings and 1 recording will be deleted from this phone.');
  await page.getByTestId('delete-day-sheet').getByTestId('choice-delete').click();
  await expect(page.getByTestId('recordings-list')).toContainText('No recordings yet');
  await page.goto('./#/sightings');
  await expect(page.getByTestId('sightings-empty')).toBeVisible();
});

test('the Species tab has the "Share my species list" switch for members, the same setting as My account (DECISIONS.md #98)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 812 }, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  await page.route(/\/v1\//, (route) => route.abort());
  const server = await birdServer(page);
  // Signed out: no switch.
  await page.goto('./#/species');
  await expect(page.getByRole('searchbox', { name: 'Search species' })).toBeVisible();
  await expect(page.getByTestId('species-share')).toBeHidden();
  // An approved member: the switch is on the Species tab, off until they turn it on.
  await page.evaluate(() => localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'member@example.com', name: 'Sam', status: 'approved', role: 'member' } })));
  await page.reload();
  const share = page.getByTestId('species-share');
  await expect(share).toBeVisible();
  await expect(share).toContainText('Share my species list');
  await expect(share).toContainText('Friends see species and dates only');
  const sw = share.getByTestId('share-species');
  await expect(sw).not.toBeChecked();
  await sw.check();
  await expect(page.getByText('Sharing is on. Friends see your bird list.')).toBeVisible();
  expect(server.sharing).toBe(true);
  // This device's set went to the account list: an id, its name and the birds (none yet), nothing else (DECISIONS.md #139).
  await expect.poll(() => server.syncs.length).toBeGreaterThan(0);
  expect(Object.keys(server.syncs[0]).sort()).toEqual(['deviceId', 'label', 'species']);
  // Same setting on My account.
  await page.goto('./#/account');
  await expect(page.getByTestId('share-species')).toBeChecked();
  await context.close();
});

test('live listening updates the result cards in place, so they do not flicker (DECISIONS.md #99, #109)', async ({ playwright }) => {
  // The sample redpoll recording loops as the microphone with no location filter, so the same bird is matched window after window.
  const browser = await playwright.chromium.launch({
    args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', `--use-file-for-fake-audio-capture=${process.cwd()}/public/samples/birdnet-sample.wav`],
  });
  const context = await browser.newContext({ ...devices['iPhone 13'], permissions: ['microphone'], baseURL: test.info().project.use.baseURL });
  await context.addInitScript(() => {
    localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated', locationMode: 'off' }));
    localStorage.setItem('birdbrain.model.v1', 'wanted');
    localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
    // The bird-found chime (DECISIONS.md #212): every note it starts, with its pitch.
    const w = window as unknown as { chimeNotes: number[] };
    w.chimeNotes = [];
    const start = OscillatorNode.prototype.start;
    OscillatorNode.prototype.start = function (this: OscillatorNode, when?: number) {
      w.chimeNotes.push(Math.round(this.frequency.value));
      return start.call(this, when);
    };
  });
  const page = await context.newPage();
  await page.goto('./#/listen');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  // The visuals open, as on the iPhone (DECISIONS.md #212): the spectrogram first, no waveform.
  await page.getByTestId('pipeline').getByText('See the sound').click();
  await expect(page.locator('.see-views canvas.waveform')).toHaveCount(0);
  await expect(page.locator('.see-views canvas').first()).toHaveAttribute('aria-label', 'Live spectrogram');
  // The 3D view in the confidence chart's place (DECISIONS.md #213), the chart's legend and "Your minimum" under it.
  await expect(page.getByTestId('field3d')).toBeVisible();
  await expect(page.getByTestId('field3d').locator('canvas')).toHaveAttribute('aria-label', '3D view of the live sound and BirdNET’s top birds');
  await expect(page.locator('.see-views canvas.timeline')).toBeHidden();
  await expect(page.getByTestId('field3d-min')).toHaveText('Your minimum: 60%');
  await page.getByTestId('start-stop').click();
  await expect(page.getByTestId('stop')).toBeVisible({ timeout: 30_000 });
  // Bring the visuals on screen before the first bird; its card arrives above them. Every frame notes where the
  // visuals are, so the frame before the first card can be set against the frame it appeared in.
  await page.evaluate(() => {
    const w = window as unknown as { held: { before: { top: number; scrolled: number } | null; after: { top: number; scrolled: number } | null } };
    w.held = { before: null, after: null };
    const visuals = document.querySelector('[data-testid="pipeline"]')!;
    const scroller = document.querySelector('.app-scroll')!;
    visuals.scrollIntoView({ block: 'center' });
    const frame = () => {
      const now = { top: visuals.getBoundingClientRect().top, scrolled: scroller.scrollTop };
      if (document.querySelector('[data-testid="results"] [data-testid="result-card"]')) {
        w.held.after = now;
        return;
      }
      w.held.before = now;
      requestAnimationFrame(frame);
    };
    requestAnimationFrame(frame);
  });
  const card = page.getByTestId('results').getByTestId('result-card').first();
  await expect(card).toBeVisible({ timeout: 90_000 });
  // The page scrolled by what the card added, so the visuals held still.
  await expect.poll(() => page.evaluate(() => (window as unknown as { held: { after: unknown } }).held.after !== null)).toBe(true);
  const held = await page.evaluate(() => (window as unknown as { held: { before: { top: number; scrolled: number }; after: { top: number; scrolled: number } } }).held);
  expect(Math.abs(held.after.top - held.before.top), `visuals moved from ${held.before.top} to ${held.after.top}`).toBeLessThanOrEqual(2);
  expect(held.after.scrolled - held.before.scrolled, 'the page scrolled with the new card').toBeGreaterThan(40);
  // The 3D view names the bird over its box, or, on a machine too slow to draw it, the chart is back and says why.
  await expect(page.locator('.field3d-label, [data-testid="field3d-slow"]:not([hidden])').first()).toBeVisible({ timeout: 30_000 });
  if (!(await page.getByTestId('field3d-slow').isVisible())) await expect(page.locator('.field3d-label').first()).toHaveText(/Redpoll \d\.\d\d/);
  if (await page.getByTestId('field3d-slow').isVisible()) await expect(page.locator('.see-views canvas.timeline')).toBeVisible();
  // And the chime played once: E6 then A6.
  expect(await page.evaluate(() => (window as unknown as { chimeNotes: number[] }).chimeNotes)).toEqual([1319, 1760]);
  // Mark today's card and count every card the page throws away from now on, and every window that reaches
  // the Result step (its chip lights up once per window).
  await page.evaluate(() => {
    const w = window as unknown as { removedCards: number; marked: Element[]; results: number };
    w.removedCards = 0;
    w.results = 0;
    w.marked = [document.querySelector('[data-testid="results"] .result-wrap')!];
    new MutationObserver((records) => {
      for (const r of records) for (const n of r.removedNodes) if (n instanceof Element && (n.matches('.result-wrap') || n.querySelector('.result-wrap'))) w.removedCards++;
    }).observe(document.body, { childList: true, subtree: true });
    const chip = document.querySelector('.pchip[data-stage="result"]')!;
    new MutationObserver(() => {
      if (chip.classList.contains('active')) w.results++;
    }).observe(chip, { attributes: true, attributeFilter: ['class'] });
  });
  // Several more windows arrive and update the same card.
  await expect.poll(() => page.evaluate(() => (window as unknown as { results: number }).results), { timeout: 60_000 }).toBeGreaterThanOrEqual(3);
  const state = await page.evaluate(() => {
    const w = window as unknown as { removedCards: number; marked: Element[] };
    return { removed: w.removedCards, connected: w.marked.map((m) => m.isConnected) };
  });
  expect(state.removed, 'no card is rebuilt between windows').toBe(0);
  expect(state.connected).toEqual([true]);
  await expect(card).toBeVisible();
  await expect(card.getByTestId('sound-only-note')).toBeHidden();
  await page.getByTestId('stop').click();
  await browser.close();
});

test('extra text folds under one line: tapping the line opens it and never flips the tick box; 320 px in both themes (DECISIONS.md #100)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 320, height: 700 }, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  await page.route(/\/v1\//, (route) => route.abort());
  await birdServer(page);
  await page.addInitScript(() => localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'member@example.com', name: 'Sam', status: 'approved', role: 'member' } })));
  for (const theme of ['dark', 'light'] as const) {
    await page.addInitScript((t) => localStorage.setItem('birdbrain.theme.v1', t), theme);
    // Species: the share switch, Show all species and the count line each keep one line, closed.
    await page.goto('./#/species');
    const shareFold = page.getByTestId('share-fold');
    await expect(shareFold.locator('summary')).toHaveText('Friends see species and dates only›');
    await expect(page.getByTestId('share-status')).toBeHidden();
    const sw = page.getByTestId('share-species');
    await expect(sw).not.toBeChecked();
    await shareFold.locator('summary').click();
    await expect(page.getByTestId('share-status')).toHaveText('Sharing is off. Friends don’t see your list. Birdbrain keeps a copy for your account.');
    await expect(sw, 'tapping the explanation does not flip the switch').not.toBeChecked();
    // "Show all species" only shows with a local list (DECISIONS.md #105); its fold is checked in the #105 test.
    const about = page.getByTestId('species-about');
    await expect(about.getByText(/Works offline/)).toBeHidden();
    await about.locator('summary').click();
    await expect(about.getByText(/Works offline/)).toBeVisible();
    expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
    // Settings: the long hints are closed; status lines stay in view.
    await page.goto('./#/settings');
    await expect(page.getByText('Lower: more birds, more mistakes')).toBeVisible();
    await expect(page.getByText('Lower catches faint or distant birds but adds false IDs.')).toBeHidden();
    await expect(page.getByText(/Saves a detection’s 3 s to Recordings/)).toBeHidden();
    const autoSave = page.getByText('From your confidence threshold, 3 s each');
    await autoSave.click();
    await expect(page.getByText(/Saves a detection’s 3 s to Recordings/)).toBeVisible();
    await expect(page.getByTestId('voice-processing')).toBeVisible();
    await expect(page.getByTestId('persist-explained')).toBeHidden();
    // Every fold's line is a 44 px tap target and nothing overflows.
    const heights = await page.locator('.fold-hint > summary').evaluateAll((els) => els.filter((e) => (e as HTMLElement).offsetParent).map((e) => e.getBoundingClientRect().height));
    expect(heights.length).toBeGreaterThan(5);
    for (const h of heights) expect(h).toBeGreaterThanOrEqual(44);
    expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
  }
  await context.close();
});

test('Listen layout button: labelled, bottom right, opens a sheet with ✕ and Done, switches at once, never shown while listening; 320 px in both themes (DECISIONS.md #101, #131)', async ({ playwright }) => {
  const browser = await playwright.chromium.launch({
    args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', `--use-file-for-fake-audio-capture=${process.cwd()}/public/samples/birdnet-sample.wav`],
  });
  const context = await browser.newContext({ viewport: { width: 320, height: 640 }, hasTouch: true, permissions: ['microphone'], baseURL: test.info().project.use.baseURL });
  await context.addInitScript(() => {
    if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated', locationMode: 'off' }));
    localStorage.setItem('birdbrain.model.v1', 'wanted');
    localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
  });
  const page = await context.newPage();
  await page.goto('./#/listen');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  for (const theme of ['dark', 'light']) {
    if (theme === 'light') await switchTheme(page);
    const bubble = page.getByTestId('layout-bubble');
    await expect(bubble).toBeVisible();
    await expect(bubble).toHaveAttribute('aria-label', /^Listen layout: (Consolidated|Focus)\. Change$/);
    // It says what it is in words, not only as a picture (DECISIONS.md #131).
    await expect(bubble).toHaveText(/^Layout: (Consolidated|Focus)$/);
    const box = (await bubble.boundingBox())!;
    expect(box.width).toBeGreaterThanOrEqual(44);
    expect(box.height).toBeGreaterThanOrEqual(44);
    const tabsTop = (await page.locator('.tabs').boundingBox())!.y;
    expect(box.y + box.height, 'above the tab bar').toBeLessThanOrEqual(tabsTop);
    // Open: the layouts (no Bottom dock, DECISIONS.md #130), the current one ticked; Escape closes and gives focus back.
    await bubble.click();
    await expect(bubble).toHaveAttribute('aria-expanded', 'true');
    // A sheet from the bottom over a dimmed page: a dialog with a title, one plain line, ✕ and Done.
    const sheet = page.getByTestId('layout-sheet');
    await expect(sheet).toBeVisible();
    await expect(sheet).toHaveAttribute('role', 'dialog');
    await expect(sheet).toHaveAttribute('aria-modal', 'true');
    await expect(sheet.getByRole('heading', { name: 'Listen layout' })).toBeVisible();
    await expect(sheet).toContainText('How the Listen screen is arranged. Change it any time.');
    // It slides up over 200 ms, so wait for it to settle on the bottom edge before measuring.
    await expect.poll(async () => Math.abs((await sheet.boundingBox())!.y + (await sheet.boundingBox())!.height - 640), { message: 'the sheet sits on the bottom edge' }).toBeLessThanOrEqual(1);
    const sb = (await sheet.boundingBox())!;
    expect(sb.x).toBeGreaterThanOrEqual(0);
    expect(sb.x + sb.width).toBeLessThanOrEqual(320);
    for (const id of ['layout-sheet-close', 'layout-sheet-done']) expect((await page.getByTestId(id).boundingBox())!.height, id).toBeGreaterThanOrEqual(44);
    // The dimmed page covers the header and the tab bar.
    const dim = (await page.getByTestId('layout-sheet-backdrop').boundingBox())!;
    expect([dim.x, dim.y, dim.width, dim.height]).toEqual([0, 0, 320, 640]);
    await expect(page.getByRole('radio', { checked: true })).toHaveCount(1);
    await expect(page.getByTestId('layout-bubble-dock')).toHaveCount(0);
    await expect(page.getByTestId('layout-bubble-birdamp')).toBeHidden(); // members only
    await page.keyboard.press('Escape');
    await expect(sheet).toHaveCount(0);
    await expect(bubble).toHaveAttribute('aria-expanded', 'false');
    await expect(bubble).toBeFocused();
    // Pick Focus: the page behind switches at once, the sheet stays with the tick moved, Done closes it.
    await bubble.click();
    await page.getByTestId('layout-bubble-focus').click();
    await expect(page.locator('main .listen')).toHaveAttribute('data-layout', 'focus');
    await expect(page.getByTestId('layout-bubble-focus')).toHaveAttribute('aria-checked', 'true');
    await expect(sheet).toBeVisible();
    await page.getByTestId('layout-sheet-done').click();
    await expect(sheet).toHaveCount(0);
    await expect(bubble).toBeFocused();
    await expect(bubble).toHaveAttribute('aria-label', 'Listen layout: Focus. Change');
    await expect(bubble).toHaveText('Layout: Focus');
    await expect.poll(async () => (await bubble.boundingBox())!.y + (await bubble.boundingBox())!.height, { message: 'above the tab bar' }).toBeLessThanOrEqual(tabsTop);
    // ✕ closes it; so does a tap on the dimmed page.
    await bubble.click();
    await page.getByTestId('layout-sheet-close').click();
    await expect(sheet).toHaveCount(0);
    await bubble.click();
    await page.mouse.click(20, 120);
    await expect(sheet).toHaveCount(0);
    await expect(bubble).toHaveAttribute('aria-expanded', 'false');
    // Back to Consolidated for the next theme; nothing wider than the screen.
    await bubble.click();
    await page.getByTestId('layout-bubble-consolidated').click();
    await page.getByTestId('layout-sheet-done').click();
    await expect(page.locator('main .listen')).toHaveAttribute('data-layout', 'consolidated');
    expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
  }
  // Settings shows the choice made here.
  await page.goto('./#/settings');
  await expect(page.getByTestId('listen-layout-consolidated')).toHaveAttribute('aria-checked', 'true');
  // Listening: no bubble. Stopped: back.
  await page.goto('./#/listen');
  await page.getByTestId('start-stop').click();
  await expect(page.getByTestId('layout-bubble')).toBeHidden({ timeout: 30_000 });
  await page.getByTestId('stop').click();
  await expect(page.getByTestId('layout-bubble')).toBeVisible();
  await browser.close();
});

test('a one-line location banner while listening, in each layout, grey with no location; hidden when stopped; 320 px (DECISIONS.md #103)', async ({ playwright }) => {
  const browser = await playwright.chromium.launch({
    args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', `--use-file-for-fake-audio-capture=${process.cwd()}/public/samples/birdnet-sample.wav`],
  });
  for (const [layout, where] of [['consolidated', 'listen-panel'], ['focus', 'focus-latest']] as const) {
    for (const mode of ['off', 'manual'] as const) {
      const context = await browser.newContext({ viewport: { width: 320, height: 640 }, permissions: ['microphone'], baseURL: test.info().project.use.baseURL });
      await context.addInitScript(
        ([l, m]) => {
          localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: l, locationMode: m, manualLat: 42.44, manualLon: -76.5 }));
          localStorage.setItem('birdbrain.model.v1', 'wanted');
          localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
        },
        [layout, mode],
      );
      const page = await context.newPage();
      await page.goto('./#/listen');
      await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
      const banner = page.getByTestId('location-banner');
      await expect(banner).toBeHidden();
      const start = page.getByTestId(layout === 'consolidated' ? 'start-stop' : 'dock-start');
      if (await start.isVisible()) await start.click();
      else await page.getByTestId('start-stop').click();
      await expect(banner).toBeVisible({ timeout: 30_000 });
      if (mode === 'off') {
        await expect(banner).toHaveText('No location: every species can show');
        await expect(banner).toHaveAttribute('data-kind', 'none');
      } else {
        await expect(banner).toHaveText(/^(Birds not usual here are held back|Not usual here:\d+ · show)$/);
      }
      // One line, in the place each layout reads first.
      expect((await banner.boundingBox())!.height).toBeLessThanOrEqual(48);
      // Read in one go from the page's order, so cards arriving or the page moving between two measurements can't flake it.
      const placed = await page.evaluate((id) => {
        const b = document.querySelector('[data-testid="location-banner"]')!;
        const anchor = document.querySelector(`[data-testid="${id}"]`)!;
        return id === 'listen-panel' ? anchor.contains(b) : !!(b.compareDocumentPosition(anchor) & Node.DOCUMENT_POSITION_FOLLOWING) && b.parentElement === anchor.parentElement;
      }, where);
      expect(placed, `banner placed for ${layout}`).toBe(true);
      expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
      await page.getByTestId('stop').click();
      await expect(banner).toBeHidden();
      await context.close();
    }
  }
  await browser.close();
});

/** A mono 16-bit WAV of quiet noise: something to analyse that holds no bird. */
function noiseWav(seconds: number, rate = 48000): Buffer {
  const n = seconds * rate;
  const buf = Buffer.alloc(44 + n * 2);
  buf.write('RIFF', 0);
  buf.writeUInt32LE(36 + n * 2, 4);
  buf.write('WAVEfmt ', 8);
  buf.writeUInt32LE(16, 16);
  buf.writeUInt16LE(1, 20);
  buf.writeUInt16LE(1, 22);
  buf.writeUInt32LE(rate, 24);
  buf.writeUInt32LE(rate * 2, 28);
  buf.writeUInt16LE(2, 32);
  buf.writeUInt16LE(16, 34);
  buf.write('data', 36);
  buf.writeUInt32LE(n * 2, 40);
  let seed = 7;
  for (let i = 0; i < n; i++) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    buf.writeInt16LE(Math.round(((seed / 0x7fffffff) * 2 - 1) * 300), 44 + i * 2);
  }
  return buf;
}

test('a recording with no confident match says so, gives one next step, and stays analysed when reopened (DECISIONS.md #104)', async ({ page }) => {
  await page.goto('./#/recordings');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await page.locator('#import-file').setInputFiles({ name: 'quiet-noise.wav', mimeType: 'audio/wav', buffer: noiseWav(6) });
  await page.waitForURL(/#\/recordings\/.+/, { timeout: 60_000 });
  await expect(page.getByText(/Analysed \d+ windows/)).toBeVisible({ timeout: 120_000 });
  const check = async () => {
    const noMatch = page.getByTestId('no-match');
    await expect(noMatch).toContainText('No confident match');
    await expect(noMatch).toContainText(/minimum of \d+%/);
    await expect(noMatch).toContainText('What helps: move closer and record for longer, 20 to 30 seconds.');
    await expect(page.getByTestId('no-match-cta')).toHaveAttribute('href', '#/listen');
    await expect(page.getByText('Nothing to explain: no bird matched confidently.')).toBeVisible();
    await expect(page.getByTestId('about-empty')).toHaveText('No bird matched confidently, so there’s nothing to look up.');
    await expect(page.getByText('Not analysed yet.')).toHaveCount(0);
    await expect(page.getByText('Analyse the recording first.')).toHaveCount(0);
  };
  await check();
  // Opened again later: the same saved result, not "Not analysed yet".
  await page.reload();
  await expect(page.getByTestId('reanalyze')).toHaveText('Re-analyse');
  await check();
});

test('Species with no location: one banner, Use my location, Pick a place by name (search on Search only), 320 px (DECISIONS.md #105)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 320, height: 700 }, serviceWorkers: 'block', baseURL: test.info().project.use.baseURL });
  const page = await context.newPage();
  await page.addInitScript(() => localStorage.setItem('birdbrain.model.v1', 'wanted'));
  await page.addInitScript(returningVisitor);
  const searches: string[] = [];
  await page.route(/nominatim\.openstreetmap\.org\/search/, (route) => {
    searches.push(route.request().url());
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify([{ name: 'Ithaca', lat: '42.4396', lon: '-76.4970', address: { city: 'Ithaca', state: 'New York', country: 'United States' } }]) });
  });
  await page.goto('./#/species');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  // Location is refused in this browser: one banner, no coordinates, no greyed-out switch.
  const banner = page.getByTestId('species-location');
  // One line first (DECISIONS.md #131); "Fix" opens the steps and the two ways out.
  await expect(banner).toHaveText('Location is blocked, so this shows every species in the world.Fix');
  expect((await banner.boundingBox())!.height).toBeLessThanOrEqual(96);
  await expect(page.getByTestId('pick-a-place')).toHaveCount(0);
  await page.getByTestId('location-fix').click();
  await expect(banner).toContainText('Your phone is blocking location for this site.');
  await expect(banner).toContainText('Safari: tap “aA” in the address bar');
  await expect(page.getByTestId('use-my-location')).toBeFocused();
  await expect(page.getByTestId('local-note')).toBeHidden();
  await expect(page.getByTestId('show-all-species')).toBeHidden();
  // Pick a place: typing alone sends nothing; Search does.
  await page.getByTestId('pick-a-place').click();
  await page.getByTestId('place-query').fill('Ithaca');
  await page.waitForTimeout(500);
  expect(searches).toHaveLength(0);
  await expect(page.getByText('The name you type goes to OpenStreetMap to find the place.')).toBeVisible();
  await page.getByTestId('place-search').click();
  await page.getByTestId('place-result').first().click();
  await expect(page.getByTestId('species-place')).toContainText('📍 Ithaca, New York');
  await expect(page.getByTestId('local-count')).toContainText(/local species/, { timeout: 30_000 });
  await expect(page.getByTestId('show-all-species')).toBeVisible();
  // Its fold opens on tap and never flips the switch (DECISIONS.md #100).
  const showAll = page.getByTestId('show-all-hint');
  await expect(showAll).not.toHaveAttribute('open', /.*/);
  await showAll.locator('summary').click();
  await expect(showAll.getByText('Off: only birds found near you at any time of year.')).toBeVisible();
  await expect(page.getByTestId('show-all-species')).not.toBeChecked();
  expect(searches).toHaveLength(1);
  expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
  // Allowing location and tapping Use my location switches back to the phone's position.
  await page.getByTestId('place-change').click();
  await page.getByText('Cancel').click();
  await context.grantPermissions(['geolocation']);
  await context.setGeolocation({ latitude: 42.44, longitude: -76.5 });
  await page.evaluate(() => {
    const raw = localStorage.getItem('birdbrain.settings.v1');
    const s = raw ? JSON.parse(raw) : {};
    localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ ...s, locationMode: 'off', manualPlace: null }));
  });
  await page.reload();
  await expect(page.getByTestId('species-location')).toContainText('Showing every species in the world.');
  await page.getByTestId('use-my-location').click();
  await expect(page.getByTestId('species-location')).toBeHidden({ timeout: 15_000 });
  await expect(page.getByTestId('local-count')).toContainText(/local species/, { timeout: 30_000 });
  await context.close();
});

test('small fixes from the UI/UX audit: Back returns where you came from, What we store once, the empty map says so on the map (DECISIONS.md #106)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 760 }, serviceWorkers: 'block', baseURL: test.info().project.use.baseURL });
  const page = await context.newPage();
  await page.route(/bird-brain\.duckdns\.org\/models/, (route) => route.abort());
  await page.route(/tile\.openstreetmap\.org/, (route) => route.abort());
  // Finding 8: from the welcome layer to Sign in, "‹ Back" returns to it, not to Settings.
  await page.goto('./');
  await page.getByTestId('welcome-signin').click();
  await page.waitForURL(/#\/signin$/);
  await expect(page.getByTestId('auth-back')).toHaveText('‹ Back');
  await page.getByTestId('auth-back').click();
  await expect(page).not.toHaveURL(/#\/(signin|settings)/);
  // Opened straight on Sign in (no earlier page in the app): Back goes to the account card in Settings.
  const direct = await context.newPage();
  await direct.goto('./#/signin');
  await direct.getByTestId('auth-back').click();
  await direct.waitForURL(/#\/settings\/account$/);
  // Finding 10: signed out, "What we store" appears once in Settings, and the Account card keeps its one line.
  await expect(direct.getByTestId('what-we-store')).toHaveCount(1);
  await expect(direct.getByTestId('what-we-store-signup')).toHaveCount(0);
  await expect(direct.getByTestId('signup-privacy')).toBeVisible();
  // Finding 6: the map says it is loading instead of a blank box, and an empty map says so on itself with one next step.
  await direct.goto('./#/map');
  await expect(direct.getByTestId('map-loading')).toBeVisible();
  const empty = direct.getByTestId('map-empty');
  await expect(empty).toBeVisible();
  await expect(empty).toContainText('No sightings with a location yet');
  await expect(empty.getByRole('link', { name: 'Listen now' })).toHaveAttribute('href', '#/listen');
  await context.close();
});

test('the birds heard this session are still on Listen after visiting another tab or changing layout in Settings (DECISIONS.md #107)', async ({ playwright }) => {
  const browser = await playwright.chromium.launch({
    args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', `--use-file-for-fake-audio-capture=${process.cwd()}/public/samples/birdnet-sample.wav`],
  });
  const context = await browser.newContext({ viewport: { width: 390, height: 844 }, permissions: ['microphone'], baseURL: test.info().project.use.baseURL });
  await context.addInitScript(() => {
    if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated', locationMode: 'off' }));
    localStorage.setItem('birdbrain.model.v1', 'wanted');
    localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
  });
  const page = await context.newPage();
  await page.goto('./#/listen');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await page.getByTestId('start-stop').click();
  const cards = page.getByTestId('results').getByTestId('result-card');
  await expect(cards.first()).toBeVisible({ timeout: 60_000 });
  const species = await cards.first().locator('.result-common').textContent();
  // Stopped first, so no new window can put a bird back: what shows must be what was kept.
  await page.getByTestId('stop').click();
  // Another tab and back: the same bird.
  await page.goto('./#/species');
  await page.goto('./#/listen');
  await expect(page.getByTestId('results').getByTestId('result-card').first()).toContainText(species!, { timeout: 2_000 });
  // A layout change in Settings and back: still there.
  await page.goto('./#/settings');
  await page.getByTestId('listen-layout-focus').click();
  await page.goto('./#/listen');
  await expect(page.getByTestId('focus-latest')).toContainText(species!, { timeout: 2_000 });
  await browser.close();
});

test('Listen: one plain status line with the town, in every layout (DECISIONS.md #108)', async ({ browser }) => {
  const month = new Date().toLocaleString('en-US', { month: 'long' });
  for (const layout of ['consolidated', 'focus'] as const) {
    const context = await browser.newContext({ viewport: { width: 320, height: 700 }, serviceWorkers: 'block', baseURL: test.info().project.use.baseURL });
    await context.route(/bird-brain\.duckdns\.org\/models/, (route) => route.abort());
    const reverse: string[] = [];
    await context.route(/nominatim\.openstreetmap\.org\/reverse/, (route) => {
      reverse.push(route.request().url());
      return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ name: 'Merle Hay Road', address: { road: 'Merle Hay Road', town: 'Johnston', state: 'Iowa' } }) });
    });
    await context.addInitScript((l) => {
      if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: l, locationMode: 'off' }));
    }, layout);
    const page = await context.newPage();
    await page.goto('./#/listen');
    const line = page.getByTestId('listen-status-line');
    // No location: words, not codes, and a real link to fix it.
    await expect(line).toContainText('No location · All year · Only matches 60% or more');
    await expect(page.getByTestId('listen-status-link')).toHaveText('Turn on location to filter for your area ›');
    await expect(page.getByTestId('demo')).toHaveCount(0); // no sample clip (DECISIONS.md #117)
    // It turns location on right here: Settings has no location card any more (DECISIONS.md #144).
    await page.getByTestId('listen-status-link').click();
    await expect.poll(() => page.evaluate(() => JSON.parse(localStorage.getItem('birdbrain.settings.v1') ?? '{}').locationMode)).toBe('auto');
    await expect(page).toHaveURL(/#\/listen$/);
    // With a position: the nearest town, asked once with a position rounded to ~1 km.
    await context.grantPermissions(['geolocation']);
    await context.setGeolocation({ latitude: 41.67349, longitude: -93.69812 });
    await page.evaluate(() => {
      const s = JSON.parse(localStorage.getItem('birdbrain.settings.v1')!);
      localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ ...s, locationMode: 'auto' }));
    });
    await page.reload();
    await expect(line).toHaveText(`Near Johnston · ${month} birds · Only matches 60% or more`, { timeout: 15_000 });
    await expect(page.getByTestId('listen-status-link')).toBeHidden();
    expect(reverse.length).toBeGreaterThanOrEqual(1);
    expect(reverse[0]).toContain('lat=41.670&lon=-93.700');
    await expect(page.getByText('86H8M7PV+QW')).toHaveCount(0);
    expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
    await context.close();
  }
});

test('BirdAmp: members only; the player listens, pauses (clock held, same birds) and carries on; windows windowshade, close, restore and move; Winamp look; skin on Listen only; 320 px (DECISIONS.md #110, #111)', async ({ playwright }) => {
  const browser = await playwright.chromium.launch({
    args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', `--use-file-for-fake-audio-capture=${process.cwd()}/public/samples/birdnet-sample.wav`],
  });
  const context = await browser.newContext({ viewport: { width: 320, height: 700 }, isMobile: true, hasTouch: true, permissions: ['microphone'], serviceWorkers: 'block', baseURL: test.info().project.use.baseURL });
  await context.addInitScript(() => {
    if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'birdamp', locationMode: 'off' }));
    localStorage.setItem('birdbrain.model.v1', 'wanted');
    localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
  });
  const page = await context.newPage();
  // Signed out: a saved BirdAmp choice shows Focus, with no skin, and Settings has no BirdAmp tile.
  await page.goto('./#/listen');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await expect(page.locator('.listen')).toHaveAttribute('data-layout', 'focus');
  await expect(page.getByTestId('birdamp')).toHaveCount(0);
  expect(await page.evaluate(() => document.documentElement.dataset.skin ?? null)).toBeNull();
  await page.goto('./#/settings');
  await expect(page.getByTestId('listen-layout-birdamp')).toBeHidden();
  // An approved member: the fourth tile, and BirdAmp on Listen.
  await page.evaluate(() => localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'member@example.com', name: 'Sam', status: 'approved', role: 'member' } })));
  await page.reload();
  await expect(page.getByTestId('listen-layout-birdamp')).toBeVisible();
  await expect(page.getByTestId('listen-layout-birdamp')).toHaveAttribute('aria-checked', 'true');
  await page.goto('./#/listen');
  const amp = page.getByTestId('birdamp');
  await expect(amp).toBeVisible();
  expect(await page.evaluate(() => document.documentElement.dataset.skin)).toBe('birdamp');
  await expect(page.getByTestId('model-status')).toHaveText('Ready', { timeout: 200_000 });
  await expect(page.getByTestId('ba-clock')).toHaveText('00:00');
  await expect(page.getByTestId('ba-pause')).toBeDisabled();
  await expect(page.getByTestId('ba-area')).toContainText('No location');
  // ● REC needs the mic on (DECISIONS.md #119), and so does ⇅ Flip (#126).
  await expect(page.getByTestId('ba-rec')).toBeDisabled();
  await expect(page.getByTestId('ba-flip')).toBeDisabled();
  // Listen: the clock runs, the marquee and the Library get the bird.
  await page.getByTestId('ba-listen').click();
  await expect(page.getByTestId('model-status')).toHaveText('Live');
  const rows = page.getByTestId('ba-row');
  await expect(rows.first()).toBeVisible({ timeout: 90_000 });
  // "Lesser Redpoll" with V2.4, "Redpoll" with V3.0 (a member's default, DECISIONS.md #136).
  await expect(rows.first()).toContainText(/^1\. (.+ )?Redpoll/);
  await expect(rows.first()).toContainText(/best \d+% · Heard (once|\d+ times) · \d/);
  // Winamp's playlist: the bird in the marquee is the current row (white on navy); the total box sits in the foot.
  await expect(rows.first()).toHaveClass(/current/);
  await expect(page.getByTestId('ba-libcount')).toHaveText(/^\d+ birds? · \d+ det$/);
  // Winamp's info boxes and ridged title bars.
  await expect(page.getByTestId('ba-info')).toContainText('48');
  await expect(page.getByTestId('ba-info')).toContainText('Mono');
  await expect(page.getByTestId('ba-win-player').locator('.ba-ridges')).toHaveCount(2);
  await expect(page.getByTestId('ba-marquee')).toContainText(/ — Acanthis .+ — \d+% — (Very likely|Likely|Possible)/);
  // ● REC records what the mic hears, its key shows the time, and a second tap saves it to Recordings.
  const rec = page.getByTestId('ba-rec');
  await expect(rec).toBeEnabled();
  await rec.click();
  await expect(rec).toHaveAttribute('aria-pressed', 'true');
  await expect(rec).toHaveClass(/recording/);
  await expect(rec).toHaveAttribute('aria-label', /^Stop recording \(00:0[1-9]\)$/, { timeout: 10_000 });
  await rec.click();
  await expect(page.getByText(/^Saved “.+” \(\d+:\d{2}\)\. Find it under Recordings\.$/)).toBeVisible();
  await expect(rec).toHaveAttribute('aria-pressed', 'false');
  // ⇅ Flip beside ● REC turns the whole app; it stays turned through Pause and turns back on Stop (below).
  const flipKey = page.getByTestId('ba-flip');
  await expect(flipKey).toBeEnabled();
  await flipKey.click();
  await expect(page.locator('html')).toHaveAttribute('data-flipped', 'true');
  await expect(flipKey).toHaveAttribute('aria-pressed', 'true');
  // Pause: the mic is released, the clock holds, the birds stay.
  await page.getByTestId('ba-pause').click();
  await expect(page.locator('html')).toHaveAttribute('data-flipped', 'true');
  await expect(page.getByTestId('model-status')).toHaveText('Paused');
  await expect(page.getByTestId('ba-state')).toContainText('Paused');
  await expect(page.getByTestId('ba-marquee')).toContainText('Paused · ▶ to go on · Last:');
  const held = await page.getByTestId('ba-clock').textContent();
  await page.waitForTimeout(2500);
  await expect(page.getByTestId('ba-clock')).toHaveText(held!);
  const birdsBefore = await rows.count();
  await expect(page.getByTestId('layout-bubble')).toBeHidden();
  // Carry on: same session, the clock resumes from where it stopped.
  await expect(page.getByTestId('ba-listen')).toHaveAttribute('aria-label', 'Carry on listening');
  await page.getByTestId('ba-listen').click();
  await expect(page.getByTestId('model-status')).toHaveText('Live');
  await expect.poll(async () => (await page.getByTestId('ba-clock').textContent()) ?? '', { timeout: 10_000 }).not.toBe(held);
  const [m, s] = held!.split(':').map(Number);
  const [m2, s2] = ((await page.getByTestId('ba-clock').textContent()) ?? '').split(':').map(Number);
  expect(m2 * 60 + s2).toBeGreaterThan(m * 60 + s);
  expect(m2 * 60 + s2).toBeLessThan(m * 60 + s + 8);
  expect(await rows.count()).toBeGreaterThanOrEqual(birdsBefore);
  // Minimise the player: the windowshade mini-player keeps the clock, the bird and pause/stop.
  await page.getByTestId('ba-min-player').click();
  await expect(page.getByTestId('ba-shade')).toBeVisible();
  await expect(page.getByTestId('ba-shade-bird')).toContainText('%');
  await page.getByTestId('ba-shade-stop').click();
  await expect(page.getByTestId('model-status')).toHaveText('Ready');
  await expect(page.locator('html')).not.toHaveAttribute('data-flipped', /.*/);
  await expect(page.getByTestId('ba-win-player').locator('.ba-titlebar')).toBeHidden();
  await page.getByTestId('ba-unshade-player').click();
  await expect(page.getByTestId('ba-shade')).toBeHidden();
  await expect(page.getByTestId('ba-clock')).toBeVisible();
  // EQ hides the Confidence window; it comes back from the "hidden" bar.
  await page.getByTestId('ba-eq').click();
  await expect(page.getByTestId('ba-win-confidence')).toHaveCount(0);
  await expect(page.getByTestId('ba-hidden-bar')).toContainText('Confidence');
  await page.getByTestId('ba-restore-confidence').click();
  await expect(page.getByTestId('ba-win-confidence')).toBeVisible();
  // The grip moves a window from the keyboard; the order is kept after a reload.
  await page.getByTestId('ba-grip-library').focus();
  await page.keyboard.press('ArrowUp');
  await page.keyboard.press('ArrowUp');
  const order = () => page.locator('.ba-win').evaluateAll((els) => els.map((e) => e.getAttribute('data-win')));
  expect(await order()).toEqual(['library', 'player', 'confidence']);
  // NEAR YOU with location off says so instead of a list.
  await page.getByTestId('ba-tab-near').click();
  await expect(page.getByTestId('ba-libnote')).toContainText('location filter off');
  expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
  await page.reload();
  await expect(amp).toBeVisible();
  expect(await order()).toEqual(['library', 'player', 'confidence']);
  // Other tabs keep the normal look.
  await page.goto('./#/species');
  expect(await page.evaluate(() => document.documentElement.dataset.skin ?? null)).toBeNull();
  await expect(page.getByTestId('model-status')).not.toHaveText('Ready');
  await browser.close();
});

const MEMBER = { token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'member@example.com', name: 'Sam', status: 'approved', role: 'member' } };

test('What’s new: a brand-new visitor gets the strip right after the welcome, three cards once, then only Settings › What’s new; 320 px (DECISIONS.md #112)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 320, height: 700 }, serviceWorkers: 'block' });
  const page = await context.newPage();
  // Pinned inside the announcement's month, so the test does not depend on today's date.
  await page.clock.setFixedTime(new Date('2026-11-15T12:00:00'));
  await page.goto('./#/listen');
  await expect(page.getByTestId('welcome')).toBeVisible();
  await expect(page.getByTestId('whats-new-strip')).toHaveCount(0);
  // After the welcome (Sabih's option 2): the quiet strip, no pop-up.
  await page.getByTestId('welcome-start').click();
  const strip = page.getByTestId('whats-new-strip');
  await expect(strip).toBeVisible();
  await expect(strip).toContainText('New: BirdAmp, a Winamp-style Listen screen');
  await expect(page.getByTestId('whats-new-cards')).toHaveCount(0);
  // Seen the moment it appears.
  expect(await page.evaluate(() => JSON.parse(localStorage.getItem('birdbrain.whatsnew.v1') ?? '{}').seen)).toEqual(['2026-11-birdamp']);
  await page.getByTestId('whats-new-see').click();
  const cards = page.getByTestId('whats-new-cards');
  await expect(cards).toBeVisible();
  await expect(strip).toHaveCount(0);
  await expect(page.getByTestId('whats-new-card')).toHaveCount(3);
  await expect(cards).toContainText('1 of 3');
  await expect(cards.locator('img.wn-shot')).toBeVisible();
  await expect(page.getByTestId('whats-new-signup')).toBeHidden();
  await page.getByTestId('whats-new-next').click();
  await expect(cards).toContainText('2 of 3');
  await page.getByTestId('whats-new-next').click();
  await expect(cards).toContainText('3 of 3');
  await expect(page.getByTestId('whats-new-next')).toBeHidden();
  await expect(page.getByTestId('whats-new-signup')).toHaveText('Create free account');
  await expect(page.getByTestId('whats-new-signin')).toHaveText('Sign in');
  await expect(cards).toContainText('An account is ready as soon as you confirm your email');
  await expect(page.getByTestId('whats-new-mute')).toHaveText('Don’t show me this again');
  expect(await page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - document.documentElement.clientWidth)).toBeLessThanOrEqual(0);
  await page.getByTestId('whats-new-cards-close').click();
  await expect(cards).toHaveCount(0);
  // Once: not again on the next visit.
  await page.reload();
  await expect(page.getByTestId('model-status')).toBeVisible();
  await page.waitForTimeout(1000);
  await expect(page.getByTestId('whats-new-strip')).toHaveCount(0);
  // Settings › What's new: a dot until opened; the cards can be opened again while it runs.
  await page.goto('./#/settings');
  await expect(page.getByTestId('whats-new-dot')).toBeVisible();
  await page.getByTestId('whats-new-link').click();
  await expect(page.getByTestId('whats-new-new')).toContainText('BirdAmp');
  await expect(page.getByTestId('whats-new-fixed')).toContainText('See the sound fits on the screen');
  await expect(page.getByTestId('whats-new-popups')).toBeChecked();
  await page.getByTestId('whats-new-open').click();
  await expect(page.getByTestId('whats-new-card')).toHaveCount(3);
  await page.keyboard.press('Escape');
  await expect(page.getByTestId('whats-new-cards')).toHaveCount(0);
  await page.goto('./#/settings');
  await expect(page.getByTestId('whats-new-link')).toBeVisible();
  await expect(page.getByTestId('whats-new-dot')).toHaveCount(0);
  await context.close();
});

test('What’s new: “Don’t show me this again” turns pop-ups off until the switch; wording per audience; members on BirdAmp skip it; the account’s copy counts; not after November (DECISIONS.md #112)', async ({ browser }) => {
  const open = async (opts: { user?: object | null; layout?: string; whatsNew?: object | null; time?: string; remote?: { seen: string[]; muted: boolean } } = {}) => {
    const context = await browser.newContext({ viewport: { width: 375, height: 760 }, serviceWorkers: 'block' });
    const posts: unknown[] = [];
    await context.route('**/v1/me/whats-new', async (route) => {
      if (route.request().method() === 'POST') posts.push(route.request().postDataJSON());
      await route.fulfill({ status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*' }, body: JSON.stringify(opts.remote ?? { seen: [], muted: false }) });
    });
    await context.addInitScript((o) => {
      localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: o.layout ?? 'focus', locationMode: 'off' }));
      localStorage.setItem('birdbrain.model.v1', 'wanted');
      if (o.user) localStorage.setItem('birdbrain.auth.v1', JSON.stringify(o.user));
      if (o.whatsNew) localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify(o.whatsNew));
    }, opts);
    const page = await context.newPage();
    await page.clock.setFixedTime(new Date(opts.time ?? '2026-11-15T12:00:00'));
    await page.goto('./#/listen');
    await expect(page.getByTestId('model-status')).toBeVisible();
    return { context, page, posts };
  };
  // Waiting for approval: the strip, one card, OK; "Don't show me this again" turns pop-ups off.
  {
    const { context, page } = await open({ user: { ...MEMBER, user: { ...MEMBER.user, status: 'pending' } } });
    await expect(page.getByTestId('whats-new-strip')).toContainText('New: BirdAmp, a Winamp-style Listen screen');
    await page.getByTestId('whats-new-see').click();
    await expect(page.getByTestId('whats-new-card')).toHaveCount(1);
    await expect(page.getByTestId('whats-new-cards')).toContainText('BirdAmp is on its way');
    await expect(page.getByTestId('whats-new-ok')).toBeVisible();
    await page.getByTestId('whats-new-mute').click();
    await expect(page.getByTestId('whats-new-cards')).toHaveCount(0);
    expect(await page.evaluate(() => JSON.parse(localStorage.getItem('birdbrain.whatsnew.v1') ?? '{}').muted)).toBe(true);
    await page.goto('./#/whats-new');
    const sw = page.getByTestId('whats-new-popups');
    await expect(sw).not.toBeChecked();
    await sw.check();
    expect(await page.evaluate(() => JSON.parse(localStorage.getItem('birdbrain.whatsnew.v1') ?? '{}').muted)).toBe(false);
    await context.close();
  }
  // A member on Focus: "BirdAmp is here", and Try BirdAmp switches the layout; the account is told what was seen.
  {
    const { context, page, posts } = await open({ user: MEMBER });
    await expect(page.getByTestId('whats-new-strip')).toContainText('New: BirdAmp is here');
    await expect.poll(() => posts).toContainEqual({ seen: ['2026-11-birdamp'] });
    await page.getByTestId('whats-new-see').click();
    await expect(page.getByTestId('whats-new-cards')).toContainText('BirdAmp is here');
    await page.getByTestId('whats-new-try').click();
    await expect(page.getByTestId('birdamp')).toBeVisible();
    await context.close();
  }
  // Already on BirdAmp, seen on another phone, or after November: no strip.
  for (const opts of [{ user: MEMBER, layout: 'birdamp' }, { user: MEMBER, remote: { seen: ['2026-11-birdamp'], muted: false } }, { time: '2026-12-01T12:00:00' }]) {
    const { context, page } = await open(opts);
    await page.waitForTimeout(2000);
    await expect(page.getByTestId('whats-new-strip'), JSON.stringify(opts)).toHaveCount(0);
    await context.close();
  }
});

test('Listen: every link and button before listening is at least 44 px tall, at 390 and 840 px (DESIGN_GUIDE.md tap targets, DECISIONS.md #113)', async ({ browser }) => {
  for (const width of [390, 840]) {
    const context = await browser.newContext({ viewport: { width, height: 900 }, serviceWorkers: 'block' });
    await context.addInitScript(returningVisitor);
    const page = await context.newPage();
    await page.goto('./#/listen');
    await expect(page.getByTestId('listen-help-link')).toBeVisible();
    const short = await page.evaluate(() =>
      [...document.querySelectorAll('main a, main button')]
        .filter((e) => e.getBoundingClientRect().width > 0)
        .map((e) => ({ name: (e.getAttribute('aria-label') ?? e.textContent ?? '').trim(), h: Math.round(e.getBoundingClientRect().height) }))
        .filter((t) => t.h < 44),
    );
    expect(short, `${width} px`).toEqual([]);
    await context.close();
  }
});

test('Help lights no tab: opened from Listen or from Settings › About (DECISIONS.md #114)', async ({ page }) => {
  await page.goto('./#/listen');
  await page.getByTestId('listen-help-link').click();
  await expect(page.getByTestId('help-steps')).toBeVisible();
  await expect(page.locator('.tabs a.active')).toHaveCount(0);
  await page.goto('./#/settings');
  await expect(page.locator('.tabs a.active')).toHaveText('Settings');
  await page.getByRole('link', { name: 'How it works' }).click();
  await expect(page).toHaveURL(/#\/help$/);
  await expect(page.locator('.tabs a.active')).toHaveCount(0);
  // Every other page keeps its tab.
  await page.goto('./#/whats-new');
  await expect(page.locator('.tabs a.active')).toHaveText('Settings');
  // Sign in and Create account open from the header on any page, so they light no tab either (DECISIONS.md #131).
  for (const hash of ['signin', 'signup', 'forgot-password']) {
    await page.goto(`./#/${hash}`);
    await expect(page.locator('main .card').first()).toBeVisible();
    await expect(page.locator('.tabs a.active'), hash).toHaveCount(0);
  }
});


test('no sample clip anywhere: not on Listen in any layout, not on BirdAmp’s player (DECISIONS.md #117)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 390, height: 800 }, serviceWorkers: 'block' });
  await context.addInitScript(() => {
    localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'm@e.com', name: 'Sam', status: 'approved', role: 'member' } }));
    // Only the first load: the loop below changes the layout and reloads.
    if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated' }));
    localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
  });
  const page = await context.newPage();
  await page.goto('./#/listen');
  for (const layout of ['consolidated', 'focus', 'birdamp'] as const) {
    await page.evaluate((l) => {
      const s = JSON.parse(localStorage.getItem('birdbrain.settings.v1') ?? '{}');
      localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ ...s, listenLayout: l }));
    }, layout);
    await page.reload();
    await expect(page.locator('.listen')).toHaveAttribute('data-layout', layout);
    await expect(page.getByTestId('demo'), layout).toHaveCount(0);
    await expect(page.getByTestId('demo-note'), layout).toHaveCount(0);
    await expect(page.getByTestId('ba-sample'), layout).toHaveCount(0);
    await expect(page.getByText(/sample clip/i), layout).toHaveCount(0);
  }
  await context.close();
});

test('the page itself never scrolls; the area between the header and the tab bar does, and ends at its content (DECISIONS.md #118)', async ({ page }) => {
  for (const route of ['./#/listen', './#/species', './#/settings', './#/recordings']) {
    await page.goto(route);
    await page.waitForTimeout(500);
    const m = await page.evaluate(() => {
      const doc = document.documentElement;
      const sc = document.querySelector('.app-scroll') as HTMLElement;
      const tabs = document.querySelector('.tabs')!.getBoundingClientRect();
      const header = document.querySelector('.app-header')!.getBoundingClientRect();
      window.scrollTo(0, 10_000);
      const docScrolled = window.scrollY;
      sc.scrollTop = 1e6;
      const last = document.querySelector('main.view')!.lastElementChild!.getBoundingClientRect();
      return { scrolls: sc.scrollHeight > sc.clientHeight + 1, docH: doc.scrollHeight, inner: innerHeight, docScrolled, headerTop: header.top, tabsBottom: tabs.bottom, scTop: sc.getBoundingClientRect().top, headerBottom: header.bottom, lastBottom: last.bottom, tabsTop: tabs.top };
    });
    expect(m.docScrolled, route).toBe(0); // the document cannot scroll
    expect(m.docH, route).toBeLessThanOrEqual(m.inner + 1);
    expect(m.headerTop, route).toBe(0);
    expect(Math.round(m.tabsBottom), route).toBe(m.inner);
    expect(Math.round(m.scTop), route).toBe(Math.round(m.headerBottom));
    // Scrolled to the end, the last thing on the page sits above the tab bar, not under it or past blank space.
    expect(m.lastBottom, route).toBeLessThanOrEqual(m.tabsTop + 1);
    if (m.scrolls) expect(m.tabsTop - m.lastBottom, route).toBeLessThan(60);
  }
});


test('usage counts: anonymous, route names only, nothing kept on the phone, off with the Settings › Privacy switch (DECISIONS.md #120)', async ({ browser }) => {
  // CI builds with a stand-in key and a local host (ci.yml); a build without a key sends nothing, which the unit tests cover.
  const context = await browser.newContext({ ...devices['iPhone 13'], serviceWorkers: 'block', permissions: ['microphone'] });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  // Playwright sets navigator.webdriver, and automated browsers are not counted (DECISIONS.md #120); this test plays a person.
  await page.addInitScript(() => Object.defineProperty(navigator, 'webdriver', { configurable: true, get: () => false }));
  const sent: Array<{ distinct_id: string; event: string; properties: Record<string, unknown> }> = [];
  await page.route('**/i/v0/e/', async (route) => {
    sent.push(JSON.parse(route.request().postData() ?? '{}'));
    await route.fulfill({ status: 200, contentType: 'application/json', body: '{"status":"Ok"}' });
  });
  await page.goto('./#/settings');
  const privacy = page.getByTestId('privacy');
  await expect(privacy).toBeVisible();
  await expect(page.getByTestId('usage-never-sent')).toHaveText('Never sent: audio, GPS position, bird names, your email or what members ask.');
  const sw = page.getByTestId('usage-switch');
  test.skip(await sw.isDisabled(), 'this build has no VITE_POSTHOG_KEY');
  await expect(sw).toBeChecked();
  await page.getByTestId('usage-whats-sent').locator('summary').click();
  await expect(page.getByTestId('usage-whats-sent')).toContainText('PostHog');

  await page.goto('./#/listen');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await hearBird(page);
  await page.goto('./#/species');
  await expect.poll(() => sent.map((s) => s.event)).toEqual(expect.arrayContaining(['$pageview', 'listen_started', 'listen_stopped', 'model_loaded']));
  const stopped = sent.find((s) => s.event === 'listen_stopped')!;
  expect(stopped.properties.birds).toBeGreaterThanOrEqual(1);
  for (const s of sent) {
    expect(s.distinct_id).toBe('$posthog_cookieless');
    expect(s.properties.$cookieless_mode).toBe(true);
    expect(String(s.properties.$current_url)).toMatch(/\/#\/[a-z-]+$/);
  }
  // A bird was heard, but no bird name, position or species path left the page.
  const text = JSON.stringify(sent);
  expect(text).not.toMatch(/Redpoll|Acanthis|latitude|"lat"|"lon"/);
  // Nothing written to the phone for the counts: no cookie for the app or PostHog (bird photos from Wikimedia set
  // Wikimedia's own cookies when CI has network; those are not the counts'), no PostHog storage.
  expect(await context.cookies(page.url())).toEqual([]);
  expect((await context.cookies()).filter((c) => /posthog/i.test(c.domain))).toEqual([]);
  expect(await page.evaluate(() => Object.keys(localStorage).filter((k) => /posthog|ph_/i.test(k)))).toEqual([]);

  // Off: not one more event.
  await page.goto('./#/settings');
  await page.getByTestId('usage-switch').uncheck();
  const before = sent.length;
  await page.goto('./#/map');
  await page.goto('./#/listen');
  await page.waitForTimeout(500);
  expect(sent.length).toBe(before);
  await context.close();
});

function usageFixture(range: string) {
  const days = Array.from({ length: 30 }, (_, i) => {
    const d = new Date(Date.UTC(2026, 9, 12 + i));
    return { day: d.toISOString().slice(0, 10), visitors: 20 + (i % 7) * 3, listens: 3 + (i % 5) * 3 };
  });
  return {
    configured: true,
    range,
    updatedAt: new Date(Date.now() - 12 * 60_000).toISOString(),
    stale: false,
    tiles: { visitorsPerDay: range === 'today' ? 50 : 41, listens: range === 'today' ? 18 : 84, foundShare: 0.62, medianListenSec: 250 },
    days,
    screens: [{ value: 'listen', count: 212 }, { value: 'recordings', count: 40 }, { value: 'recording', count: 21 }, { value: 'species-detail', count: 58 }, { value: 'map', count: 37 }, { value: 'settings', count: 29 }, { value: 'help', count: 11 }],
    layouts: [{ value: 'focus', count: 38 }, { value: 'consolidated', count: 27 }, { value: 'dock', count: 12 }, { value: 'birdamp', count: 7 }],
    backends: [{ value: 'webgl', count: 71 }, { value: 'wasm', count: 12 }, { value: 'cpu', count: 1 }],
    devices: [{ value: 'iOS|Safari|Mobile', count: 96 }, { value: 'Android|Chrome|Mobile', count: 44 }, { value: 'Windows|Edge|Desktop', count: 20 }, { value: 'macOS|Safari|Desktop', count: 16 }],
    timeZones: [{ value: 'America/Chicago', count: 88 }, { value: 'America/New_York', count: 61 }, { value: 'America/Toronto', count: 19 }, { value: 'Europe/Zurich', count: 4 }],
    micProblems: [{ value: 'denied', count: 6 }],
    modelFailures: { unsupported: 2, other: 3 },
    load: { firstDownloadSec: 9.8, cachedSec: 1.6 },
    failed: [],
  };
}

test('Admin › Usage: reached from User management, numbers from the server, Today / 7 / 30 days, fits 320 px in both themes and three across at 1280 px (DECISIONS.md #121)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 320, height: 740 }, isMobile: true, hasTouch: true, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(() => {
    localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e-admin', expiresAt: null, user: { id: 'a1', email: 'admin@example.com', name: 'Sabih', status: 'approved', role: 'admin' } }));
    localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
  });
  const ranges: string[] = [];
  let notSetUp = false;
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/admin\/users$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ users: [] }) }));
  await page.route(/\/v1\/admin\/usage\?/, (route) => {
    const range = new URL(route.request().url()).searchParams.get('range') ?? '';
    ranges.push(range);
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(notSetUp ? { configured: false } : usageFixture(range)) });
  });
  // Nothing on this page talks to PostHog itself.
  const posthog: string[] = [];
  page.on('request', (r) => {
    if (/posthog/.test(r.url())) posthog.push(r.url());
  });

  await page.goto('./#/admin/users');
  await page.getByTestId('admin-usage-link').click();
  await expect(page).toHaveURL(/#\/admin\/usage$/);
  await expect(page.getByRole('heading', { name: 'Usage' })).toBeVisible();
  await expect(page.getByTestId('usage-status')).toContainText('Updated 12 min ago (every 15 min).');
  await expect(page.getByTestId('usage-visitors')).toContainText('41');
  await expect(page.getByTestId('usage-listens')).toContainText('84');
  await expect(page.getByTestId('usage-found')).toContainText('62%');
  await expect(page.getByTestId('usage-median')).toContainText('4m 10s');
  // Routes grouped like the tabs: recordings + recording = 61.
  await expect(page.getByTestId('usage-screens')).toContainText('Recordings');
  await expect(page.getByTestId('usage-screens')).toContainText('61');
  await expect(page.getByTestId('usage-devices')).toContainText('iPhone Safari');
  await expect(page.getByTestId('usage-devices')).toContainText('Desktop');
  await expect(page.getByTestId('usage-zones')).toContainText('US Central');
  await expect(page.getByTestId('usage-zones')).toContainText('Canada Eastern');
  await expect(page.getByTestId('usage-model')).toContainText('9.8 s');
  await expect(page.getByTestId('usage-errors')).toContainText('Microphone blocked');
  await expect(page.locator('[data-testid="usage-days"] svg polyline')).toHaveCount(1);
  expect(ranges).toEqual(['7d']);

  await page.getByRole('button', { name: 'Today' }).click();
  await expect(page.getByTestId('usage-visitors')).toContainText('visitors today');
  await expect(page.getByRole('button', { name: 'Today' })).toHaveAttribute('aria-pressed', 'true');
  expect(ranges).toEqual(['7d', 'today']);
  for (const b of await page.locator('.usage-chip').all()) expect((await b.boundingBox())!.height).toBeGreaterThanOrEqual(44);

  const noScroll = async (label: string) => {
    const m = await page.evaluate(() => ({ sw: Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0), iw: window.innerWidth }));
    expect(m.sw, label).toBeLessThanOrEqual(m.iw);
  };
  await noScroll('320 px');
  await switchTheme(page);
  await noScroll('320 px, other theme');

  await page.setViewportSize({ width: 1280, height: 900 });
  const xs = await page.evaluate(() => ['usage-screens', 'usage-layouts', 'usage-model', 'usage-devices'].map((id) => Math.round(document.querySelector(`[data-testid="${id}"]`)!.getBoundingClientRect().left)));
  // Listens per day spans two columns beside Screens; then three cards across.
  expect(new Set(xs.slice(1)).size).toBe(3);
  await noScroll('1280 px');

  notSetUp = true;
  await page.reload();
  await expect(page.getByTestId('usage-not-set-up')).toContainText('POSTHOG_PERSONAL_API_KEY');
  expect(posthog).toEqual([]);
  await context.close();
});

test('Admin › Usage is admin-only on the page too', async ({ page }) => {
  await page.addInitScript(() => {
    localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e-member', expiresAt: null, user: { id: 'm1', email: 'm@example.com', name: 'Robin', status: 'approved', role: 'member' } }));
  });
  let asked = false;
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/admin\/usage/, (route) => {
    asked = true;
    return route.abort();
  });
  await page.goto('./#/admin/usage');
  await expect(page.getByTestId('admin-only')).toBeVisible();
  expect(asked).toBe(false);
});

test('usage counts: a browser run by automation sends nothing (DECISIONS.md #120)', async ({ browser }) => {
  const context = await browser.newContext({ ...devices['iPhone 13'], serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  let sent = 0;
  await page.route('**/i/v0/e/', (route) => {
    sent++;
    return route.fulfill({ status: 200, body: '{}' });
  });
  await page.goto('./#/settings');
  await expect(page.getByTestId('privacy')).toBeVisible();
  expect(await page.evaluate(() => navigator.webdriver)).toBe(true);
  await page.goto('./#/map');
  await page.waitForTimeout(500);
  expect(sent).toBe(0);
  await context.close();
});

test('desktop: tabs in the header, two columns on Listen (Consolidated), Focus one column, phone unchanged (DECISIONS.md #122)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 1280, height: 800 }, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  await page.route(/wikipedia\.org|wikimedia\.org|nominatim/, (route) => route.abort());
  await page.goto('./#/listen');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  const noScroll = async (label: string) => {
    const m = await page.evaluate(() => ({ sw: Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0), iw: window.innerWidth }));
    expect(m.sw, label).toBeLessThanOrEqual(m.iw);
  };

  for (const w of [1024, 1280, 1440]) {
    await page.setViewportSize({ width: w, height: 800 });
    // The tabs are in the header, in one row, between the title and the status pill; 44 px targets.
    const header = await page.locator('.app-header').boundingBox();
    const tabs = page.locator('nav.tabs');
    await expect(tabs).toHaveClass(/tabs-top/);
    expect(await tabs.evaluate((n) => n.parentElement?.classList.contains('app-header'))).toBe(true);
    for (const a of await tabs.locator('a').all()) {
      const b = (await a.boundingBox())!;
      expect(b.height, `tab at ${w}`).toBeGreaterThanOrEqual(44);
      expect(b.y).toBeGreaterThanOrEqual(header!.y);
      expect(b.y + b.height).toBeLessThanOrEqual(header!.y + header!.height + 1);
    }
    const title = (await page.locator('.app-header h1').boundingBox())!;
    // The account button (DECISIONS.md #128) comes after the tabs.
    const pill = (await page.getByTestId('account-button').boundingBox())!;
    const first = (await tabs.locator('a').first().boundingBox())!;
    const last = (await tabs.locator('a').last().boundingBox())!;
    expect(first.x).toBeGreaterThan(title.x + title.width);
    expect(last.x + last.width).toBeLessThanOrEqual(pill.x);
    // Consolidated: the result column sits right of the Ready block.
    const ready = (await page.getByTestId('ready-block').boundingBox())!;
    const side = (await page.getByTestId('listen-side').boundingBox())!;
    expect(side.x, `two columns at ${w}`).toBeGreaterThan(ready.x + ready.width);
    await noScroll(`Consolidated at ${w}`);
  }

  // A long right column leaves the left blocks where they were.
  const gapBefore = await page.evaluate(() => {
    const r = document.querySelector('[data-testid="ready-block"]')!.getBoundingClientRect();
    const n = document.querySelector('.listen > .listen-help-link')!.getBoundingClientRect();
    return n.top - r.bottom;
  });
  await page.evaluate(() => {
    const side = document.querySelector('[data-testid="listen-side"]')!;
    const filler = document.createElement('div');
    filler.style.cssText = 'height:2400px';
    filler.id = 'e2e-filler';
    side.appendChild(filler);
  });
  const gapAfter = await page.evaluate(() => {
    const r = document.querySelector('[data-testid="ready-block"]')!.getBoundingClientRect();
    const n = document.querySelector('.listen > .listen-help-link')!.getBoundingClientRect();
    return n.top - r.bottom;
  });
  expect(Math.abs(gapAfter - gapBefore)).toBeLessThan(2);
  await page.evaluate(() => document.getElementById('e2e-filler')?.remove());

  // Focus stays one column.
  await page.evaluate(() => localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'focus' })));
  await page.reload();
  await expect(page.locator('.listen')).not.toHaveClass(/listen-two/);
  await expect(page.locator('nav.tabs')).toHaveClass(/tabs-top/);

  // Narrow again: the tab bar goes back to the bottom, and Listen is one column.
  await page.evaluate(() => localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated' })));
  await page.reload();
  await page.setViewportSize({ width: 390, height: 800 });
  await expect(page.locator('nav.tabs')).not.toHaveClass(/tabs-top/);
  const bar = (await page.locator('nav.tabs').boundingBox())!;
  expect(bar.y + bar.height).toBeGreaterThan(799);
  const ready = (await page.getByTestId('ready-block').boundingBox())!;
  const side = (await page.getByTestId('listen-side').boundingBox())!;
  expect(side.y).toBeGreaterThanOrEqual(ready.y + ready.height - 1);
  await noScroll('Consolidated at 390');
  await context.close();
});

test('⇅ Flip: the bubble for 3 s after Start, the whole app turns and still works, back when listening stops; on every phone layout, never on a computer (DECISIONS.md #126)', async ({ browser }) => {
  const context = await browser.newContext({ ...devices['iPhone 13'], viewport: { width: 320, height: 700 }, serviceWorkers: 'block', permissions: ['microphone'] });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  await page.route(/wikipedia\.org|wikimedia\.org|nominatim/, (route) => route.abort());
  await page.goto('./#/listen');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  const html = page.locator('html');
  const noScroll = async (label: string) => {
    const m = await page.evaluate(() => ({ sw: Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0), iw: window.innerWidth }));
    expect(m.sw, label).toBeLessThanOrEqual(m.iw);
  };

  // Consolidated at 320 px: the bubble points at ⇅ Flip, then leaves on its own.
  await page.getByTestId('start-stop').click();
  const hint = page.getByTestId('flip-hint');
  await expect(hint).toBeVisible({ timeout: 10_000 });
  await expect(hint).toHaveText('Pointing the bottom at a bird? Tap ⇅ Flip to turn the screen.');
  await expect(hint).toHaveAttribute('role', 'status');
  await expect(hint).toBeHidden({ timeout: 4_500 });
  const flip = page.getByTestId('flip');
  await expect(flip).toHaveText('⇅ Flip');
  await expect(flip).toHaveAttribute('aria-pressed', 'false');
  expect((await flip.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  await noScroll('panel with Flip at 320 px');

  // One tap turns the whole app; buttons still work through the turn.
  await flip.click();
  await expect(html).toHaveAttribute('data-flipped', 'true');
  expect(await page.evaluate(() => getComputedStyle(document.querySelector('.app')!).transform)).toBe('matrix(-1, 0, 0, -1, 0, 0)');
  await expect(flip).toHaveText('⇅ Flipped');
  await expect(flip).toHaveAttribute('aria-pressed', 'true');
  await noScroll('turned at 320 px');
  // The header is now at the bottom of the glass (the end pointed at the bird), the tabs at the top.
  const header = (await page.locator('.app-header').boundingBox())!;
  const tabs = (await page.locator('nav.tabs').boundingBox())!;
  expect(header.y).toBeGreaterThan(tabs.y);
  // Tap again: back; tap once more, then Stop (a tap through the turned screen) turns it back too.
  await flip.click();
  await expect(html).not.toHaveAttribute('data-flipped', /.*/);
  await flip.click();
  await expect(html).toHaveAttribute('data-flipped', 'true');
  await page.getByTestId('stop').click();
  await expect(page.getByTestId('model-status')).not.toContainText('Listening');
  await expect(html).not.toHaveAttribute('data-flipped', /.*/);

  // A tap anywhere dismisses the bubble early.
  await page.getByTestId('start-stop').click();
  await expect(hint).toBeVisible({ timeout: 10_000 });
  await page.mouse.click(10, 300);
  await expect(hint).toBeHidden({ timeout: 1_000 });
  await page.getByTestId('stop').click();

  // A computer: no Flip and no bubble.
  await page.setViewportSize({ width: 1280, height: 800 });
  await page.evaluate(() => localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated' })));
  await page.reload();
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await page.getByTestId('start-stop').click();
  await expect(page.getByTestId('listen-panel')).toBeVisible();
  await expect(page.getByTestId('flip')).toBeHidden();
  await page.waitForTimeout(1000);
  await expect(hint).toHaveCount(0);
  await page.getByTestId('stop').click();
  await context.close();
});

test('header: "Sign up / Sign in" signed out, name when signed in; model status in the Start card; share banner on Species for signed-out only (DECISIONS.md #128)', async ({ browser }) => {
  const context = await browser.newContext({ ...devices['iPhone 13'], viewport: { width: 320, height: 700 }, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  await page.route(/\/v1\/|wikipedia\.org|wikimedia\.org|nominatim/, (route) => route.abort());
  await page.goto('./#/listen');
  const btn = page.getByTestId('account-button');
  await expect(btn).toHaveText('Sign up / Sign in');
  await expect(btn).toHaveAttribute('href', '#/signup');
  expect((await btn.boundingBox())!.height).toBeGreaterThanOrEqual(44);
  // The model status now reads in the Start card; the header copy is for screen readers only.
  await expect(page.getByTestId('card-model-status')).toContainText('Model ready', { timeout: 200_000 });
  expect((await page.getByTestId('model-status').boundingBox())!.width).toBeLessThanOrEqual(1);
  const noScroll = async (label: string) => {
    const m = await page.evaluate(() => ({ sw: Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0), iw: window.innerWidth }));
    expect(m.sw, label).toBeLessThanOrEqual(m.iw);
  };
  await noScroll('header at 320 px');

  // Species: the banner, its two ways in, and × for good.
  await page.goto('./#/species');
  const banner = page.getByTestId('share-banner');
  await expect(banner).toContainText('Share your birds with friends');
  // Two lines of text under the heading on a phone (Sabih, Nov 18); 320 px here, so at most three.
  const lines = await banner.locator('p').evaluate((p) => Math.round(p.getBoundingClientRect().height / parseFloat(getComputedStyle(p).lineHeight)));
  expect(lines).toBeLessThanOrEqual(3);
  await expect(page.getByTestId('share-banner-signup')).toHaveAttribute('href', '#/signup');
  await expect(page.getByTestId('share-banner-signin')).toHaveAttribute('href', '#/signin');
  await noScroll('banner at 320 px');
  await page.getByTestId('share-banner-close').click();
  await expect(banner).toHaveCount(0);
  await page.reload();
  await expect(page.getByTestId('species-list')).toBeVisible();
  await expect(banner).toHaveCount(0);

  // Signed in: the name, no banner even with it never closed.
  await page.evaluate(() => {
    localStorage.removeItem('birdbrain.sharebanner.v1');
    localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 't', expiresAt: null, user: { id: 'm1', email: 'm@example.com', name: 'Robin', status: 'approved', role: 'member' } }));
  });
  await page.reload();
  await expect(btn).toHaveText('RRobin');
  await expect(btn).toHaveAttribute('href', '#/account');
  await expect(page.getByTestId('species-list')).toBeVisible();
  await expect(banner).toHaveCount(0);
  // Waiting for approval: "Waiting", still no banner.
  await page.evaluate(() => localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 't', expiresAt: null, user: { id: 'p1', email: 'p@example.com', name: 'Pat', status: 'pending', role: 'member' } })));
  await page.reload();
  await expect(btn).toContainText('Waiting');
  await expect(banner).toHaveCount(0);
  await context.close();
});

test('Sign in: a member goes straight to My account; the admin (or an unproven address) still gets the code step (DECISIONS.md #129)', async ({ page }) => {
  let answer: unknown = { token: 'tok', expiresAt: '2999-01-01T00:00:00Z', user: { id: 'm1', email: 'robin@example.com', name: 'Robin', status: 'approved', role: 'member' } };
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/auth\/login$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(answer) }));
  await page.goto('./#/signin');
  await expect(page.getByTestId('signin-page')).not.toContainText('6-digit code each time');
  await page.getByTestId('signin-email').fill('robin@example.com');
  await page.getByTestId('signin-password').fill('correct horse battery staple');
  await page.getByTestId('signin-submit').click();
  await expect(page).toHaveURL(/#\/account$/);
  await expect(page.getByTestId('code-step')).toHaveCount(0);
  await expect(page.getByTestId('account-button')).toContainText('Robin');
  // Signed out again, the admin's answer is a challenge: the code step appears.
  await page.evaluate(() => localStorage.removeItem('birdbrain.auth.v1'));
  answer = { challenge: 'c'.repeat(32), expiresInSeconds: 600 };
  await page.goto('./#/signin');
  await page.reload();
  await page.getByTestId('signin-email').fill('admin@example.com');
  await page.getByTestId('signin-password').fill('correct horse battery staple');
  await page.getByTestId('signin-submit').click();
  await expect(page.getByTestId('code-step')).toBeVisible();
  await expect(page.getByTestId('code-sent')).toContainText('admin@example.com');
});

test('Continue with Google: shown only when the server offers it; back from Google signs in, waits for approval, or says what went wrong (DECISIONS.md #227)', async ({ page }) => {
  let google = false;
  let finish: unknown = { token: 'tok', expiresAt: null, user: { id: 'g1', email: 'sam@gmail.com', name: 'Sam', status: 'pending', role: 'member' } };
  const finished: Array<{ code: string; verifier: string }> = [];
  // Stands in for our server and Google: the browser is sent straight back, as the real trip ends.
  let back = `code=${'c'.repeat(43)}`;
  const fromGoogle: string[] = [];
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/auth\/options$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ google }) }));
  await page.route(/\/v1\/auth\/google\/start/, (route) => {
    fromGoogle.push(route.request().url());
    return route.fulfill({ status: 302, headers: { location: `${new URL(page.url()).origin}/#/google?${back}` } });
  });
  await page.route(/\/v1\/auth\/google\/finish$/, (route) => {
    finished.push(route.request().postDataJSON());
    return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(finish) });
  });
  await page.goto('./#/signin');
  await expect(page.getByTestId('signin-submit')).toBeVisible();
  await expect(page.getByTestId('google-button')).toBeHidden();
  google = true;
  await page.reload();
  await expect(page.getByTestId('google-button')).toHaveText('Continue with Google');
  await page.getByTestId('google-button').click();
  await expect(page.getByTestId('signup-pending')).toContainText('Waiting for approval');
  await expect(page).toHaveURL(/#\/google$/); // the code left the address bar
  expect(fromGoogle[0]).toMatch(/start\?app=web&challenge=[\w-]{43}$/);
  expect(finished).toHaveLength(1);
  expect(finished[0].verifier).toMatch(/^[\w-]{43}$/);

  // A code this device never asked for is not used.
  await page.evaluate(() => localStorage.removeItem('birdbrain.auth.v1'));
  await page.reload();
  await page.goto(`./#/google?code=${'x'.repeat(43)}`);
  await expect(page.getByTestId('google-page')).toContainText('That Google sign-in expired. Try again.');
  expect(finished).toHaveLength(1);

  // The admin gets the emailed code; cancelling at Google says so.
  finish = { challenge: 'c'.repeat(32), expiresInSeconds: 600, email: 'boss@gmail.com' };
  await page.getByTestId('google-back').click();
  await page.getByTestId('google-button').click();
  await expect(page.getByTestId('code-sent')).toContainText('boss@gmail.com');
  back = 'error=google_cancelled';
  await page.goto('./#/signin');
  await page.getByTestId('google-button').click();
  await expect(page.getByTestId('google-page')).toContainText('Google sign-in was cancelled.');
});

test('My account without a password: set one by email, and delete with Google (DECISIONS.md #227)', async ({ page }) => {
  await page.route(/\/v1\//, (route) => route.abort());
  await page.route(/\/v1\/me\/sign-in$/, (route) => route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ password: false, google: true }) }));
  await page.route(/\/v1\/auth\/google\/start/, (route) => route.fulfill({ status: 302, headers: { location: `${new URL(page.url()).origin}/#/google?code=${'c'.repeat(43)}` } }));
  let deleted: { google?: { code: string }; confirm?: string } | null = null;
  await page.route(/\/v1\/me\/delete$/, (route) => {
    deleted = route.request().postDataJSON();
    return route.fulfill({ status: 200, contentType: 'application/json', body: '{"ok":true}' });
  });
  await page.goto('./#/listen');
  await page.evaluate(() => localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 't', expiresAt: null, user: { id: 'g1', email: 'sam@gmail.com', name: 'Sam', status: 'pending', role: 'member' } })));
  await page.goto('./#/account');
  await page.reload();
  await expect(page.getByTestId('set-password')).toHaveAttribute('href', '#/forgot-password');
  await expect(page.getByTestId('change-password')).toHaveCount(0);
  await page.getByTestId('delete-row').click();
  await expect(page.getByTestId('delete-password')).toHaveCount(0);
  await expect(page.getByTestId('google-button')).toBeDisabled();
  await page.getByTestId('delete-word').fill('DELETE');
  await page.getByTestId('google-button').click();
  await expect(page.getByTestId('google-deleted')).toContainText('Your account was deleted.');
  expect(deleted).toMatchObject({ google: { code: 'c'.repeat(43) }, confirm: 'DELETE' });
  expect(await page.evaluate(() => localStorage.getItem('birdbrain.auth.v1'))).toBeNull();
});

test('privacy policy and support pages: linked from Settings and sign-up, readable at 320 px in both themes (DECISIONS.md #228)', async ({ browser }) => {
  const ctx = await browser.newContext({ viewport: { width: 320, height: 700 }, colorScheme: 'light', serviceWorkers: 'block' });
  const page = await ctx.newPage();
  await page.addInitScript(returningVisitor);
  await page.goto('./#/settings');
  for (const [link, title] of [['privacy-link', 'Privacy policy'], ['support-link', 'Support']] as const) {
    const [opened] = await Promise.all([ctx.waitForEvent('page'), page.getByTestId(link).click()]);
    await expect(opened.getByRole('heading', { level: 1 })).toHaveText(title);
    for (const theme of ['light', 'dark']) {
      await opened.evaluate((t) => localStorage.setItem('birdbrain.theme.v1', t), theme);
      await opened.reload();
      await expect(opened.locator('html')).toHaveAttribute('data-theme', theme);
      expect(await opened.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBeLessThanOrEqual(0);
    }
    await opened.evaluate(() => localStorage.removeItem('birdbrain.theme.v1'));
    await opened.close();
  }
  await page.goto('./#/signup');
  await expect(page.getByTestId('signup-privacy-link')).toHaveAttribute('href', './privacy.html');
  await ctx.close();
});

test('UX-audit tidy-up: page headings, the status said once, Settings jump buttons, the Species header; 320 px in both themes (DECISIONS.md #131)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 320, height: 700 }, serviceWorkers: 'block', reducedMotion: 'reduce', baseURL: test.info().project.use.baseURL });
  // Nothing asks for the model here, so Listen stays at "Model not loaded".
  await context.route(/bird-brain\.duckdns\.org\/models/, (route) => route.abort());
  await context.addInitScript(() => {
    if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ locationMode: 'off' }));
    localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
  });
  const page = await context.newPage();
  const overflow = () => page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - document.documentElement.clientWidth);
  const title = page.locator('main').getByTestId('page-title');
  await page.goto('./#/listen');
  for (const theme of ['dark', 'light']) {
    if (theme === 'light') await switchTheme(page);
    // Listen: its state title is the heading, and the status is said once (no "Not loaded" pill under it).
    await page.goto('./#/listen');
    await expect(page.locator('.state-title')).toHaveText('Model not loaded');
    await expect(page.getByTestId('card-model-status')).toBeHidden();
    await expect(title).toHaveCount(0);
    // The four other main pages each open with their name.
    for (const [hash, name] of [['recordings', 'Recordings'], ['sightings', 'Sightings'], ['species', 'Species'], ['map', 'Map'], ['settings', 'Settings']] as const) {
      await page.goto(`./#/${hash}`);
      await expect(title, `${theme} ${hash}`).toHaveText(name);
      expect(await title.evaluate((e) => e.tagName)).toBe('H1');
      expect(await overflow(), `${theme} ${hash} overflow`).toBeLessThanOrEqual(0);
    }
  }

  // Species: the count once, beside the heading; a search has its own count; one true line about the squares.
  await page.goto('./#/species');
  await expect(page.getByTestId('species-list').locator('.chip').first()).toBeVisible({ timeout: 30_000 });
  await expect(page.getByTestId('local-count')).toHaveText(/^[\d,]+ species$/);
  await expect(page.getByTestId('species-showing')).toHaveText('· showing 60');
  await expect(page.locator('.page-head').getByTestId('species-about')).toBeVisible();
  await expect(page.getByText(/species, showing/)).toHaveCount(0);
  await expect(page.getByRole('button', { name: /Spotted by Me/ })).toBeVisible();
  await expect(page.getByTestId('spotted-filter')).toHaveText(/^✓\s*Spotted by\s*Me/);
  await expect(page.getByTestId('colour-note')).toHaveText('The square is each bird’s own colour, the same on the map.');
  await page.getByRole('searchbox').fill('warbler');
  await expect(page.getByTestId('species-showing')).toHaveText('');
  await expect(page.getByText(/^\d+ species, showing 60$/)).toBeVisible();
  await page.getByRole('searchbox').fill('');
  await expect(page.getByTestId('species-showing')).toHaveText('· showing 60');

  // Settings: a jump button per card; a tap brings that card to the top and moves focus to its heading.
  await page.goto('./#/settings');
  const jumps = page.getByTestId('jump-row').getByRole('button');
  await expect(jumps).toHaveText(['Account', 'Layout', 'Detection', 'Microphone', 'Recording', 'Analysis', 'Storage', 'Export', 'Data', 'Privacy', 'About']);
  const missing = await page.evaluate(() => {
    const headings = [...document.querySelectorAll('main h2')].map((h) => h.textContent?.trim() ?? '');
    return [...document.querySelectorAll<HTMLElement>('[data-jump]')].map((b) => b.dataset.jump ?? '').filter((j) => !headings.includes(j));
  });
  expect(missing, 'every jump button has its card').toEqual([]);
  expect((await jumps.first().boundingBox())!.height).toBeGreaterThanOrEqual(44);
  const exportTitle = page.locator('main h2', { hasText: /^Export$/ });
  await expect(exportTitle).not.toBeInViewport();
  await page.locator('[data-jump="Export"]').click();
  await expect(exportTitle).toBeInViewport();
  await expect(exportTitle).toBeFocused();
  const headerBottom = await page.evaluate(() => document.querySelector('.app-header')!.getBoundingClientRect().bottom);
  expect((await exportTitle.boundingBox())!.y - headerBottom, 'the card is at the top of the page').toBeLessThan(80);
  expect(await overflow(), 'the jump row scrolls inside itself').toBeLessThanOrEqual(0);
  // The one short text link in the app has a 44 px tap area now.
  expect((await page.getByRole('link', { name: 'How it works' }).boundingBox())!.height).toBeGreaterThanOrEqual(44);
  // On/off boxes look like switches and still work as tick boxes.
  const lowCut = page.locator('.row-switch input[type="checkbox"], .switch input[type="checkbox"]').first();
  expect((await lowCut.boundingBox())!.width).toBeGreaterThanOrEqual(44);
  const was = await lowCut.isChecked();
  await lowCut.click();
  expect(await lowCut.isChecked()).toBe(!was);
  await lowCut.click();
  await context.close();

  // A 390 px phone: "Spotted by" and its button share one row.
  const wider = await browser.newContext({ viewport: { width: 390, height: 844 }, serviceWorkers: 'block', baseURL: test.info().project.use.baseURL });
  await wider.addInitScript(() => localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ locationMode: 'off' })));
  const wp = await wider.newPage();
  await wp.goto('./#/species');
  const chip = (await wp.getByTestId('spotted-filter').boundingBox())!;
  const label = (await wp.locator('.spotted-chips > span').first().boundingBox())!;
  expect(label.y + label.height / 2, 'label beside the button').toBeGreaterThan(chip.y);
  expect(label.y + label.height / 2).toBeLessThan(chip.y + chip.height);
  await wider.close();
});

test('BirdNET+ V3.0 for registered accounts: signed out keeps V2.4; a member or waiting account loads V3.0, the test clip is a Redpoll, and the smaller V2.4 is one tap away (DECISIONS.md #133, #136)', async ({ browser }) => {
  // Needs the weights in models/birdnet-v3.0/ (not in git): run scripts/fetch-model-v3.sh first; CI does.
  expect(fs.existsSync('models/birdnet-v3.0/audio.onnx'), 'run scripts/fetch-model-v3.sh').toBe(true);
  const as = (status: 'approved' | 'pending' | null) =>
    browser.newContext({ serviceWorkers: 'block' }).then(async (context) => {
      await context.route(/\/v1\//, (route) => route.abort());
      await context.addInitScript((st) => {
        if (st) localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'x@example.com', name: 'Sabih', status: st, role: 'member' } }));
        // A phone that saved settings before V3.0 became the default (version 6, V2.4 stored): it moves to V3.0 once.
        if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ version: 6, listenLayout: 'consolidated', locationMode: 'off', birdnetModel: 'v2.4' }));
        localStorage.setItem('birdbrain.model.v1', 'wanted');
        localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
      }, status);
      return context;
    });

  // Signed out: no choice, V2.4 (78 MB), its credit, and nothing of V3.0's model is fetched.
  const guest = await as(null);
  const gp = await guest.newPage();
  const guestV3: string[] = [];
  gp.on('request', (r) => {
    if (/birdnet-v3\.0\/(audio|geo)\.onnx|labels\.json/.test(r.url()) && r.url().includes('v3.0')) guestV3.push(r.url());
  });
  await gp.goto('./#/settings');
  await expect(gp.getByTestId('model-choice')).toBeHidden();
  await gp.goto('./#/listen');
  await expect(gp.getByTestId('card-model-status')).toContainText('Model ready', { timeout: 200_000 });
  await expect(gp.getByTestId('card-model-status')).not.toContainText('V3.0');
  await expect(gp.getByTestId('birdnet-credit')).toContainText('CC BY-NC-SA 4.0');
  expect(guestV3, 'a signed-out phone fetches nothing of V3.0').toEqual([]);
  await guest.close();

  // Waiting for approval: V3.0 too, and the choice is there.
  const pending = await as('pending');
  const pp = await pending.newPage();
  await pp.goto('./#/listen');
  await expect(pp.getByTestId('card-model-status')).toHaveText('Model ready · V3.0', { timeout: 200_000 });
  await pp.goto('./#/settings');
  await expect(pp.getByTestId('model-v3.0')).toBeChecked();
  await pending.close();

  // An approved member: V3.0 at start-up, the sample is a Redpoll, credit Apache 2.0.
  const member = await as('approved');
  const page = await member.newPage();
  await page.goto('./#/listen');
  await expect(page.getByTestId('card-model-status')).toHaveText('Model ready · V3.0', { timeout: 200_000 });
  await expect(page.getByTestId('birdnet-credit')).toContainText('BirdNET+ V3.0');
  await expect(page.getByTestId('birdnet-credit')).toContainText('Apache 2.0');
  await page.getByTestId('start-stop').click();
  await expect(page.getByTestId('results').getByTestId('result-card').first()).toContainText('Acanthis flammea', { timeout: 120_000 });
  // Switching while listening waits for Stop.
  await page.goto('./#/settings');
  await expect(page.getByTestId('model-choice')).toBeVisible();
  await expect(page.getByTestId('model-v3.0')).toBeChecked();
  await expect(page.getByTestId('model-note')).toContainText('Birds saved with either model show under one name');
  await page.getByTestId('model-v2.4').check();
  await expect(page.getByTestId('model-note')).toContainText('Switches when you stop listening.');
  await page.goto('./#/listen');
  await page.getByTestId('stop').click();
  // The smaller V2.4: its model loads (from the phone), its credit returns, and the choice is kept after a reload.
  await expect(page.getByTestId('card-model-status')).toContainText('Model ready', { timeout: 200_000 });
  await expect(page.getByTestId('card-model-status')).not.toContainText('V3.0');
  await expect(page.getByTestId('birdnet-credit')).toContainText('CC BY-NC-SA 4.0');
  await page.reload();
  await expect(page.getByTestId('card-model-status')).toContainText('Model ready', { timeout: 200_000 });
  await expect(page.getByTestId('card-model-status')).not.toContainText('V3.0');
  // The Redpoll saved by V3.0 shows under V2.4's name on its page (Acanthis flammea is "Common Redpoll" in V2.4).
  await page.goto('./#/species/Acanthis%20flammea');
  await expect(page.locator('main')).toContainText('Common Redpoll');
  expect(await overflowOf(page)).toBeLessThanOrEqual(0);
  await member.close();
});

test('the new bird model is announced once to registered accounts, with "Use the smaller model"; never to signed-out visitors (DECISIONS.md #136)', async ({ browser }) => {
  for (const status of ['approved', 'pending', null] as const) {
    const context = await browser.newContext({ viewport: { width: 375, height: 740 }, serviceWorkers: 'block' });
    await context.route(/\/v1\//, (route) => route.abort());
    await context.route(/\/models\/birdnet-v3\.0\/.*\.(onnx|wasm)$/, (route) => route.abort()); // the strip does not need the model
    await context.addInitScript((st) => {
      if (st) localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'x@example.com', name: 'Sabih', status: st, role: 'member' } }));
      if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated', locationMode: 'off' }));
    }, status);
    const page = await context.newPage();
    await page.clock.setFixedTime(new Date('2026-11-25T12:00:00'));
    await page.goto('./#/listen');
    const strip = page.getByTestId('whats-new-strip');
    if (status === null) {
      // Signed out: the strip that runs for them is BirdAmp's, never the bird model's.
      await expect(strip).toContainText('BirdAmp', { timeout: 30_000 });
      await expect(strip).not.toContainText('bird model');
      await context.close();
      continue;
    }
    await expect(strip).toHaveText(/New: a more accurate bird model/, { timeout: 30_000 });
    await page.getByTestId('whats-new-see').click();
    const cards = page.getByTestId('whats-new-cards');
    await expect(cards).toContainText('A new, more accurate bird model');
    await expect(cards).toContainText('9,800 birds');
    await page.getByTestId('whats-new-next').click();
    await expect(cards).toContainText('Prefer the smaller one?');
    await expect(cards).toContainText('187 MB');
    await expect(page.getByTestId('whats-new-ok')).toHaveText('Got it');
    await page.getByTestId('whats-new-smaller').click();
    await expect(cards).toHaveCount(0);
    expect(await page.evaluate(() => JSON.parse(localStorage.getItem('birdbrain.settings.v1') ?? '{}').birdnetModel)).toBe('v2.4');
    // Once: the next visit shows the next announcement instead (BirdAmp's), not this one again.
    await page.reload();
    await expect(strip).toContainText('BirdAmp', { timeout: 30_000 });
    await expect(strip).not.toContainText('bird model');
    await context.close();
  }
});

async function overflowOf(page: Page): Promise<number> {
  return page.evaluate(() => Math.max(document.documentElement.scrollWidth, document.querySelector('.app-scroll')?.scrollWidth ?? 0) - document.documentElement.clientWidth);
}

test('a bird is found: one flash in its colour and one buzz, not every window; off in Settings means neither (DECISIONS.md #134)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 740 }, permissions: ['microphone'], serviceWorkers: 'block' });
  await context.addInitScript(() => {
    if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated', locationMode: 'off' }));
    localStorage.setItem('birdbrain.model.v1', 'wanted');
    localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
    // Count buzzes and flashes (Chromium offers navigator.vibrate, like Android browsers).
    const w = window as unknown as { buzzes: number[]; flashes: string[] };
    w.buzzes = [];
    w.flashes = [];
    Object.defineProperty(navigator, 'vibrate', { configurable: true, value: (p: number) => (w.buzzes.push(p), true) });
    new MutationObserver((records) => {
      for (const r of records) for (const n of r.addedNodes) if (n instanceof HTMLElement && n.classList.contains('bird-flash')) w.flashes.push(n.dataset.color ?? '');
    }).observe(document, { childList: true, subtree: true });
  });
  const page = await context.newPage();
  const counts = () => page.evaluate(() => ({ buzzes: (window as unknown as { buzzes: number[] }).buzzes.length, flashes: (window as unknown as { flashes: string[] }).flashes }));
  await page.goto('./#/settings');
  await expect(page.getByText('Flash when a bird is found')).toBeVisible();
  await expect(page.getByText('And a short buzz on this phone')).toBeVisible();
  // "Show me": the flash right now, a tint and a thick edge set as plain styles (DECISIONS.md #137), gone after 1 s.
  await expect(page.getByText('Play a sound when a bird is found')).toBeVisible();
  await page.getByTestId('flash-preview').click();
  const preview = page.getByTestId('bird-flash');
  await expect(preview).toBeAttached();
  const look = await preview.evaluate((e) => ({ bg: getComputedStyle(e).backgroundColor, shadow: getComputedStyle(e).boxShadow, events: getComputedStyle(e).pointerEvents, z: getComputedStyle(e).zIndex }));
  expect(look.bg).toMatch(/^rgba\(\d+, \d+, \d+, 0\.16\)$/);
  expect(look.shadow).toContain('10px');
  expect(look.events).toBe('none');
  await expect(preview).toHaveCount(0, { timeout: 3000 });
  await page.evaluate(() => {
    const w = window as unknown as { buzzes: number[]; flashes: string[] };
    w.buzzes.length = 0;
    w.flashes.length = 0;
  });
  await page.goto('./#/listen');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  await page.getByTestId('start-stop').click();
  await expect(page.getByTestId('result-card').first()).toBeAttached({ timeout: 120_000 });
  await expect.poll(async () => (await counts()).buzzes).toBe(1);
  // The flash is the bird's colour, covers the screen and never takes a tap.
  const first = await counts();
  expect(first.flashes).toHaveLength(1);
  expect(first.flashes[0]).toMatch(/^rgb\(/);
  // The fake microphone keeps playing the same bird: several more windows, no more alerts for it. (A second species
  // crossing the minimum in a later window would rightly alert once; every alert is one flash and one buzz.)
  await page.waitForTimeout(6000);
  const later = await counts();
  expect(later.flashes.filter((c) => c === first.flashes[0])).toHaveLength(1);
  expect(later.buzzes).toBe(later.flashes.length);
  await expect(page.getByTestId('bird-flash')).toHaveCount(0);
  await page.getByTestId('stop').click();
  // Switched off: a new session finds the bird again but neither flashes nor buzzes.
  await page.goto('./#/settings');
  await page.getByText('Flash when a bird is found').click();
  expect(await page.evaluate(() => JSON.parse(localStorage.getItem('birdbrain.settings.v1') ?? '{}').birdAlert)).toBe(false);
  await page.goto('./#/listen');
  await page.getByTestId('start-stop').click();
  await expect(page.getByTestId('result-card').first()).toBeAttached({ timeout: 120_000 });
  await page.waitForTimeout(4000);
  expect(await counts()).toEqual(later);
  await page.getByTestId('stop').click();
  await context.close();
});

test('a model file the server did not have: the admin sees why, a member does not, and the next try asks the server again (DECISIONS.md #135)', async ({ browser }) => {
  for (const role of ['admin', 'member'] as const) {
    const context = await browser.newContext({ serviceWorkers: 'block' });
    await context.route(/\/v1\//, (route) => route.abort());
    let missing = true;
    const asked: Array<Record<string, string>> = [];
    await context.route(/\/models\/birdnet-v2\.4\/model\.json$/, async (route) => {
      asked.push(route.request().headers());
      // What the live server answered before the fix: a 404 marked as good for a year.
      if (missing) return route.fulfill({ status: 404, contentType: 'text/html', headers: { 'Cache-Control': 'public, max-age=31536000, immutable' }, body: 'not found' });
      return route.continue();
    });
    await context.addInitScript((r) => {
      localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e', expiresAt: null, user: { id: 'u', email: 'u@example.com', name: 'U', status: 'approved', role: r } }));
      // V2.4's model.json is the file this test removes, so both accounts run V2.4 (DECISIONS.md #136).
      localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ version: 7, birdnetModel: 'v2.4', listenLayout: 'consolidated', locationMode: 'off' }));
      localStorage.setItem('birdbrain.model.v1', 'wanted');
      localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
    }, role);
    const page = await context.newPage();
    await page.goto('./#/listen');
    const hint = page.locator('.state-hint');
    await expect(page.locator('.state-title')).toHaveText('Something went wrong', { timeout: 60_000 });
    if (role === 'admin') await expect(hint).toContainText(/Details: .*404/);
    else await expect(hint).not.toContainText('Details');
    // "Try again" asks the server again and loads once the file is there. (Whether the browser's own cache is
    // bypassed cannot be seen from here: routed requests skip that cache; the worker fetches with cache: 'no-cache'.)
    const before = asked.length;
    missing = false;
    await page.getByRole('button', { name: 'Try again' }).click();
    // "Try again" loads the model and carries on to listening.
    await expect(page.getByTestId('model-status')).toContainText(/Model ready|Listening/, { timeout: 200_000 });
    expect(asked.length).toBeGreaterThan(before);
    await context.close();
  }
});

test('deleting a recording can take its birds out of that listen; "Remove from my birds" takes a bird off this phone (DECISIONS.md #138)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 740 }, permissions: ['microphone'], serviceWorkers: 'block' });
  await context.addInitScript(() => {
    if (!localStorage.getItem('birdbrain.settings.v1')) localStorage.setItem('birdbrain.settings.v1', JSON.stringify({ listenLayout: 'consolidated', locationMode: 'off' }));
    localStorage.setItem('birdbrain.model.v1', 'wanted');
    localStorage.setItem('birdbrain.whatsnew.v1', JSON.stringify({ seen: [], muted: true, opened: null }));
  });
  const page = await context.newPage();
  const listen = async () => {
    await page.goto('./#/listen');
    await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
    await page.getByTestId('start-stop').click();
    await expect(page.getByTestId('result-card').first()).toBeAttached({ timeout: 120_000 });
    // A few more windows of the same bird, without a clip each (one auto-saved clip per bird, then only better ones).
    await page.waitForTimeout(6000);
    await page.getByTestId('stop').click();
  };
  const notSpotted = async () => {
    await page.goto('./#/species/Acanthis%20cabaret');
    await expect(page.getByText('You haven’t spotted it yet.')).toBeVisible();
  };

  // 1. Delete the auto-saved clip and, when asked, the rest of that listen's redpolls.
  await listen();
  await page.goto('./#/recordings');
  await page.locator('[data-testid="recording-row"][data-species="Acanthis cabaret"]').first().click();
  await expect(page).toHaveURL(/#\/recordings\/.+/);
  await page.getByRole('button', { name: 'Delete', exact: true }).click();
  const sheet = page.getByTestId('delete-recording-sheet');
  await expect(sheet).toBeVisible();
  await expect(sheet).toContainText('Delete this recording?');
  await expect(sheet).toContainText(/The same listen heard the .*Lesser Redpoll.* \d+ more times?/);
  await expect(sheet.getByTestId('choice-one')).toHaveText('Delete the sound and its birds');
  await expect(sheet.getByTestId('choice-keep')).toHaveText('Delete the sound, keep the birds');
  // Cancel first: nothing goes.
  await sheet.getByTestId('choice-cancel').click();
  await expect(sheet).toHaveCount(0);
  await expect(page).toHaveURL(/#\/recordings\/.+/);
  await page.getByRole('button', { name: 'Delete', exact: true }).click();
  await page.getByTestId('choice-listen').click();
  await expect(page).toHaveURL(/#\/recordings$/);
  await notSpotted();

  // 2. Listen again, then remove the bird from its own page.
  await listen();
  await page.goto('./#/species/Acanthis%20cabaret');
  await page.getByTestId('remove-species').click();
  const ask = page.getByTestId('remove-species-sheet');
  await expect(ask).toContainText('Remove the Lesser Redpoll from your birds?');
  // Its auto-saved clip also holds a Common Redpoll, so it stays (a recording goes only when no bird is left in it).
  await expect(ask).toContainText(/Takes away 1 sighting (and 1 auto-saved clip )?on this phone/);
  await ask.getByTestId('choice-remove').click();
  await expect(page.getByText('You haven’t spotted it yet.')).toBeVisible();
  await page.goto('./#/recordings');
  await expect(page.locator('[data-testid="recording-row"][data-species="Acanthis cabaret"]')).toHaveCount(0);
  await context.close();
});

test('one bird list across a member’s devices: ticks from another device, and "Forget" on My account (DECISIONS.md #139)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 812 }, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  await page.addInitScript(() => localStorage.setItem('birdbrain.auth.v1', JSON.stringify({ token: 'e2e', expiresAt: null, user: { id: 'u1', email: 'member@example.com', name: 'Sam', status: 'approved', role: 'member' } })));
  await page.route(/\/v1\//, (route) => route.abort());
  // The member's laptop spotted a Northern Cardinal (the same name in both bird models); this phone has spotted nothing.
  const server = await birdServer(page, { sharing: false, sets: { 'laptop-0000-1111': [{ sci: 'Cardinalis cardinalis', lastSeen: '2026-11-20' }] }, labels: { 'laptop-0000-1111': 'Mac · Chrome' } });
  await page.goto('./#/species');
  await page.getByTestId('spotted-filter').click();
  const row = page.getByTestId('spotted-row').filter({ hasText: 'Northern Cardinal' });
  await expect(row).toBeVisible();
  // Its page says where it was spotted; the sightings stay on that device.
  await page.goto('./#/species/Cardinalis%20cardinalis');
  await expect(page.getByTestId('spotted-elsewhere')).toContainText('You spotted it on another of your devices, last on Nov 20, 2026.');
  // My account: this device, and the laptop with "Forget".
  await page.goto('./#/account');
  const deviceBox = page.getByTestId('devices');
  await expect(deviceBox).toContainText('Your devices');
  await expect.poll(() => server.syncs.length).toBeGreaterThan(0);
  await expect(deviceBox.getByTestId('device-row')).toContainText('this device');
  const forget = deviceBox.getByTestId('device-forget');
  await expect(forget).toContainText('Forget Mac · Chrome');
  await expect(forget).toContainText('1 bird');
  await forget.click();
  const sheet = page.getByTestId('forget-device-sheet');
  await expect(sheet).toContainText('Forget “Mac · Chrome”?');
  await expect(sheet).toContainText('Its 1 bird leaves your list, unless another device has it too.');
  await sheet.getByTestId('choice-forget').click();
  await expect(deviceBox.getByTestId('device-forget')).toHaveCount(0);
  expect(server.forgot).toEqual(['laptop-0000-1111']);
  // The tick goes with it.
  await page.goto('./#/species/Cardinalis%20cardinalis');
  await expect(page.getByTestId('spotted-elsewhere')).toHaveText('You haven’t spotted it yet.');
  await context.close();
});

test('a phone that iOS turned sideways while listening turns the app back upright, or upside down with ⇅ Flip (DECISIONS.md #142)', async ({ browser }) => {
  const context = await browser.newContext({ ...devices['iPhone 13'], serviceWorkers: 'block', permissions: ['microphone'] });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  // The screen's angle as iOS would report it, set by the test (Chromium's emulation does not turn the screen).
  await page.addInitScript(() => {
    const w = window as unknown as { __angle: number };
    w.__angle = 0;
    const fake = new EventTarget() as EventTarget & { angle: number; type: string };
    Object.defineProperty(fake, 'angle', { get: () => w.__angle });
    Object.defineProperty(fake, 'type', { get: () => (w.__angle % 180 ? 'landscape-primary' : 'portrait-primary') });
    Object.defineProperty(screen, 'orientation', { configurable: true, get: () => fake });
  });
  await page.route(/wikipedia\.org|wikimedia\.org|nominatim/, (route) => route.abort());
  await page.goto('./#/listen');
  await expect(page.getByTestId('model-status')).toContainText('Model ready', { timeout: 200_000 });
  const html = page.locator('html');
  const turnTo = async (angle: number, width: number, height: number) => {
    await page.setViewportSize({ width, height });
    // A real phone says so with a "change" event, even when the window keeps its size (90° to 270°).
    await page.evaluate((a) => {
      (window as unknown as { __angle: number }).__angle = a;
      screen.orientation.dispatchEvent(new Event('change'));
    }, angle);
  };

  // Not listening: sideways stays sideways.
  await turnTo(90, 844, 390);
  await expect(html).not.toHaveAttribute('data-upright', /.*/);
  await turnTo(0, 390, 844);
  await page.getByTestId('start-stop').click();
  await expect(page.getByTestId('stop')).toBeVisible();
  await expect(html).not.toHaveAttribute('data-upright', /.*/);

  // Listening, and iOS turns the screen sideways: the app turns 90° back and fills the screen.
  await turnTo(90, 844, 390);
  await expect(html).toHaveAttribute('data-upright', '270');
  const box = (await page.locator('.app').boundingBox())!;
  expect(Math.round(box.width)).toBe(844);
  expect(Math.round(box.height)).toBe(390);
  // Its top (the header) is now at the left of the glass, the tabs at the right: upright for a phone held upright.
  const header = (await page.locator('.app-header').boundingBox())!;
  const tabs = (await page.locator('nav.tabs').boundingBox())!;
  expect(header.x).toBeLessThan(tabs.x);
  // ⇅ Flip turns it the other way; the other sideways turns it back again.
  await page.getByTestId('flip').click();
  await expect(html).toHaveAttribute('data-upright', '90');
  await page.getByTestId('flip').click();
  await expect(html).toHaveAttribute('data-upright', '270');
  await turnTo(270, 844, 390);
  await expect(html).toHaveAttribute('data-upright', '90');
  // Upright again: nothing to undo.
  await turnTo(0, 390, 844);
  await expect(html).not.toHaveAttribute('data-upright', /.*/);
  // Stop, tapped through the turned screen, ends it.
  await turnTo(90, 844, 390);
  await expect(html).toHaveAttribute('data-upright', '270');
  await page.getByTestId('stop').click();
  await expect(html).not.toHaveAttribute('data-upright', /.*/);
  await context.close();
});

test('the eclipse switch: a tap glides for about 1.8 s and swaps the theme under a veil, a drag scrubs it, keys work, reduced motion is instant (DECISIONS.md #143)', async ({ browser }) => {
  const context = await browser.newContext({ viewport: { width: 375, height: 740 }, serviceWorkers: 'block' });
  const page = await context.newPage();
  await page.addInitScript(returningVisitor);
  await page.route(/\/v1\//, (route) => route.abort());
  await page.goto('./#/settings');
  const html = page.locator('html');
  const sw = page.getByTestId('theme-toggle');
  const veil = page.getByTestId('eclipse-veil');
  const pos = () => sw.evaluate((e) => Number((e as HTMLElement).style.getPropertyValue('--p')));
  await expect(html).toHaveAttribute('data-theme', 'dark');
  expect(await pos()).toBe(1);
  await expect(veil).toBeHidden();

  // A tap: the choice is announced and saved at once; the theme itself changes half-way, when the page is veiled.
  const t0 = Date.now();
  await sw.click();
  await expect(sw).toHaveAttribute('aria-checked', 'false');
  expect(await page.evaluate(() => localStorage.getItem('birdbrain.theme.v1'))).toBe('light');
  await expect(html).toHaveAttribute('data-eclipse', '');
  await expect(html).toHaveAttribute('data-theme', 'dark'); // not yet
  await expect(veil).toBeVisible();
  await expect(html).toHaveAttribute('data-theme', 'light');
  expect(Date.now() - t0).toBeGreaterThan(600);
  await expect(html).not.toHaveAttribute('data-eclipse', /.*/);
  const took = Date.now() - t0;
  expect(took).toBeGreaterThan(1500);
  expect(took).toBeLessThan(3500);
  expect(await pos()).toBe(0);
  await expect(veil).toBeHidden();

  // A drag follows the pointer: half-way holds totality with the page veiled; back a little uncovers the sun again.
  const box = (await sw.boundingBox())!;
  const y = box.y + box.height / 2;
  const x0 = box.x + box.width * 0.28;
  const travel = box.width * 0.43;
  await page.mouse.move(x0, y);
  await page.mouse.down();
  await page.mouse.move(x0 + 5, y);
  await page.mouse.move(x0 + 5 + travel / 2, y, { steps: 5 });
  expect(await pos()).toBeGreaterThan(0.45);
  expect(await pos()).toBeLessThan(0.55);
  expect(Number(await veil.evaluate((e) => getComputedStyle(e).opacity))).toBeGreaterThan(0.9);
  // Held: thirty frames later it has not moved on its own.
  const held = await pos();
  await page.evaluate(() => new Promise<void>((done) => {
    let n = 0;
    const tick = () => (++n >= 30 ? done() : requestAnimationFrame(tick));
    requestAnimationFrame(tick);
  }));
  expect(await pos(), 'held, not moving on its own').toBe(held);
  await page.mouse.move(x0 + 5 + travel * 0.2, y, { steps: 3 });
  expect(await pos()).toBeLessThan(0.3);
  await expect(html).toHaveAttribute('data-theme', 'light');
  // Let go past half-way: it settles on dark.
  await page.mouse.move(x0 + 5 + travel * 0.7, y, { steps: 3 });
  await page.mouse.up();
  await expect(sw).toHaveAttribute('aria-checked', 'true');
  await expect(html).not.toHaveAttribute('data-eclipse', /.*/);
  await expect(html).toHaveAttribute('data-theme', 'dark');
  expect(await pos()).toBe(1);

  // Keys: arrows choose a side (and do nothing when already there), Space and Enter flip.
  await sw.focus();
  await page.keyboard.press('ArrowRight');
  await expect(html).not.toHaveAttribute('data-eclipse', /.*/);
  await expect(html).toHaveAttribute('data-theme', 'dark');
  await page.keyboard.press('ArrowLeft');
  await expect(sw).toHaveAttribute('aria-checked', 'false');
  await expect(html).toHaveAttribute('data-theme', 'light');
  await expect(html).not.toHaveAttribute('data-eclipse', /.*/);
  await page.keyboard.press('Space');
  await expect(sw).toHaveAttribute('aria-checked', 'true');
  await expect(html).toHaveAttribute('data-theme', 'dark');
  await expect(html).not.toHaveAttribute('data-eclipse', /.*/);

  // Reduced motion: at once, with no eclipse.
  await page.emulateMedia({ reducedMotion: 'reduce' });
  await page.keyboard.press('Enter');
  expect(await page.evaluate(() => document.documentElement.getAttribute('data-theme'))).toBe('light');
  expect(await pos()).toBe(0);
  await expect(veil).toBeHidden();
  await context.close();
});
