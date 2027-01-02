# Decisions

Choices made while building, with alternatives and reasons. Newest at the bottom.

## 1. Model source: git history of BirdNET-Analyzer at tag v1.5.1

- **Decision:** take the official TF.js export of BirdNET V2.4 (acoustic + geo
  model, labels, sample clip) from tag `v1.5.1` of `birdnet-team/BirdNET-Analyzer`.
- **Alternatives:** Zenodo record 15050749 (current distribution), Google Drive
  zip (docs/models.rst), converting the TFLite/SavedModel myself.
- **Reason:** `github.com`/`api.github.com` were blocked by the session's network
  policy but `git clone` over HTTPS worked. The checkpoints were deleted from
  `main`, but v1.5.1 still contains the exact TF.js export the BirdNET team
  published, with `model.json` metadata showing the converter versions. No
  conversion step means no risk of a conversion bug. The files are committed
  to the repo (~78 MiB, largest file 4 MiB) because GitHub Pages serves them
  directly; Git LFS objects are not served by Pages.

## 2. Spectrogram front end re-implemented, "real part" semantics

- **Decision:** write `MelSpecLayerSimple` from scratch, computing the STFT in
  plain JavaScript with our own FFT, and reduce the complex STFT with its
  **real part** before the mel filterbank.
- **Alternatives:** copy the BirdNET demo's `main.js` layer (uses
  `tf.signal.stft` + `tf.cast`); use magnitude (`|X|`) instead of the real part.
- **Reason:** the demo file is under CC BY-NC-SA, incompatible with the app's
  MIT licence, so it was used as a reference only. `tf.cast(complex, 'float32')`
  in TF.js keeps the real part, so "real" is what the published export does.
  Empirical check in Node (CPU backend): on the bundled sample, real part gives
  Lesser Redpoll 0.94 / Common Redpoll 0.80; magnitude gives Clay-colored
  Sparrow 0.72 / Lesser Redpoll 0.58. On the official 2-minute example
  soundscape, real part gives Black-capped Chickadee 0.81, House Finch 0.64,
  Tufted Titmouse, Blue Jay, all in the file's known species list. The JS STFT
  also removes any dependency on backend FFT kernels (the WASM backend has
  none), so one code path works on WebGL, WASM and CPU.

## 3. Backend order: WebGL, then WASM, then CPU, all inside a Web Worker

- **Decision:** try WebGL first, fall back to WASM (SIMD when available) and
  finally plain CPU; a Settings option overrides the order (applies after
  reload). WebGPU is not included.
- **Alternatives:** WASM first (predictable), WebGPU first (fastest on new
  Safari/Chrome), main-thread inference.
- **Reason:** WebGL has the broadest support and best speed/compatibility
  ratio for this EfficientNet-style model. TF.js refuses to create an
  `OffscreenCanvas` on Safari (`IS_SAFARI` check in `canvas_util.js`) and then
  fails in a worker where there is no `document`, so the worker clears the
  `IS_SAFARI` flag and disables `WEBGL_FENCE_API_ENABLED` (the reason TF.js
  avoids it) before initialising. If that still fails on some iOS version the
  WASM fallback kicks in. WebGPU support in TF.js is still experimental and
  would add a fourth code path to test blind; it can be added later.

## 4. Week-of-year formula

- **Decision:** BirdNET "week" = `(month - 1) * 4 + min(4, ceil(day / 7.75))`,
  i.e. four slots per month (days 1-7, 8-15, 16-23, 24-31); `-1` when the
  seasonal filter is off.
- **Alternatives:** ISO week number scaled to 48; `min(4, ceil(day / 7))`.
- **Reason:** BirdNET-Analyzer documents weeks as "values in [1, 48] (4 weeks
  per month)" and the `birdnet` PyPI package validates 1..48, but neither
  publishes a date-to-week function. 7.75 (= 31/4) splits months evenly.
  I do not have a verified source for the exact split BirdNET's GUI uses.

## 5. Location filter is a hard filter with a default threshold of 0.03

- **Decision:** species whose geo-model score is below the threshold (default
  0.03, BirdNET-Analyzer's `sf_thresh`) are dropped from results when a
  location is known; the strongest dropped bird is still shown greyed out and
  labelled so the filter's effect is visible.
- **Alternative:** multiply acoustic confidence by the geo score (soft prior).
- **Reason:** matches BirdNET-Analyzer's species-list behaviour, which users
  of BirdNET expect; the greyed-out row keeps the behaviour honest.

## 6. Windowing: 3 s windows, default 1.5 s overlap, drop when busy

- **Decision:** default overlap 1.5 s (a new window every 1.5 s); windows that
  arrive while inference is running are skipped and counted, not queued.
- **Alternatives:** BirdNET-Analyzer's default of no overlap; queueing.
- **Reason:** overlap halves the chance a call straddles a boundary. Queueing
  would build unbounded latency on slow phones; skipping keeps results live and
  the skipped count is visible in the stats.

## 7. Short tails of recordings are zero-padded

- **Decision:** when analysing a file, a final segment shorter than 3 s but at
  least 1 s long is zero-padded; shorter tails are ignored.
- **Alternative:** BirdNET-Analyzer pads with noise.
- **Reason:** deterministic and simple; the model normalises each window, so
  padding with silence is benign.

## 8. Service worker: precache the shell, runtime-cache the model

- **Decision:** Workbox precaches the app shell (JS, CSS, HTML, icons, the
  AudioWorklet module, the three WASM binaries, `labels.json`). Model topology
  and weight shards are cached on first use with a cache-first runtime route.
  No route exists for map tiles, so they are never cached.
- **Alternative:** precache the model shards too.
- **Reason:** precaching would download the 78 MiB twice on first run (once by
  the app, once by the service worker install) and would hold up "offline
  ready". With runtime caching the first load populates the cache and the
  progress bar reflects the single real download. Labels are precached so the
  species browser works offline before any model download.
- **Follow-up found by the offline e2e test:** the very first page load is not
  controlled by the service worker (it has only just been installed), so model
  fetches on that load bypass the runtime route and the model would have been
  downloaded again on the second visit. The worker therefore reads and writes
  the same Cache API bucket (`birdnet-models-v2.4`) itself, cache-first, and
  the service worker is set to `clientsClaim`. The e2e test now verifies that
  after one online visit the app reloads offline with the model served from
  cache.

## 9. Storage: IndexedDB via `idb`, settings in localStorage

- **Decision:** recordings (WAV blobs), detections and the Wikipedia cache live
  in IndexedDB (`idb` wrapper); settings in localStorage.
- **Reason:** blobs need IndexedDB; settings are tiny and synchronous reads keep
  the UI simple. `navigator.storage.persist()` is requested from Settings and the
  result shown. **iOS caveat:** Safari may still delete a site's storage after
  seven days without use (ITP) or under storage pressure, even when
  `persist()` returned true; the app says so in Settings and Help, and offers
  WAV/CSV/GeoJSON export.

## 10. Species colours: OKLCH hue from a hash of the scientific name

- **Decision:** hue = FNV-1a hash of the scientific name spread with the golden
  angle; fixed lightness 0.64 and chroma 0.15 in OKLCH, converted to sRGB in
  code (so canvas and CSS agree). The name is always shown next to the colour.
- **Alternative:** curated palette of ~20 colours with session-local assignment.
- **Reason:** stable across sessions and devices with no state; mid lightness
  reads on both light and dark backgrounds (unit test checks relative
  luminance for every hue). With 6,522 species two can share a hue, which the
  always-visible name resolves.

## 11. "Why this ID" occlusion grid

- **Decision:** mask time-frequency regions of the 3 s window in an STFT domain
  (1024/256, mel-spaced frequency bands), resynthesise audio and re-run the
  model; default grid 6 x 4 (25 model passes), with 8 x 6 and 12 x 8 options.
- **Alternative:** gradient-based saliency (not available through the Layers
  API without a custom training graph); occluding the model's internal mel
  spectrogram (the model takes raw audio, so that would require surgery on the
  graph).
- **Reason:** occlusion is model-agnostic and honest. 25 passes take roughly
  10-20 s on a phone GPU, which is acceptable with a progress bar and cancel;
  finer grids are opt-in. Tradeoff: coarse cells cannot localise a short note.

## 12. No UI framework

- **Decision:** vanilla TypeScript with a tiny `el()` helper and hash routing.
- **Reason:** five screens and a handful of components; a framework would add
  bundle size and build complexity for little gain. Canvas drawing is imperative
  anyway.

## 13. Imported files are decoded by the browser, then stored as 48 kHz WAV

- **Decision:** use `OfflineAudioContext.decodeAudioData` (handles mp3/m4a/wav
  and resamples with a proper filter) and fall back to the in-house WAV decoder;
  store the result as 16-bit WAV so re-analysis and export are uniform.
- **Reason:** robust format support without bundling decoders.

## 14. Playwright runs on Chromium only

- **Decision:** the e2e test and README screenshots use the Chromium binary
  pre-installed on the VM (Playwright 1.56.1) with the iPhone 13 viewport.
- **Reason:** WebKit binaries are not installed and cannot be downloaded here;
  real iOS behaviour (microphone, wake lock, home-screen mode) must be checked
  on a device. The pinned `@playwright/test` version matches the VM's browsers.

## 15. Things that could not be verified from this VM

- Microphone capture, AudioWorklet timing, wake lock and standalone-mode
  permission prompts on a real iPhone.
- WebGL-in-worker on iOS Safari (see decision 3); the WASM fallback is tested
  in Chromium only.
- Wikipedia responses beyond the headers (the VM's egress was rate-limited),
  so disambiguation/not-found handling is implemented from the documented API
  shapes and the headers observed, not from a live run.

## 16. Back end: Better Auth for passwords and sessions, own email-code layer

- **Decision:** use Better Auth (email + password, bearer plugin, `node:sqlite`
  database) for users, hashing and sessions, but do not mount its HTTP handler.
  The app calls `auth.api.*` server-side and adds the second factor itself: the
  session token from the password step is parked in `login_challenge` and
  released only after the emailed 6-digit code is verified.
- **Alternatives:** Better Auth's `twoFactor` plugin (its OTP flow tracks the
  pending login with a cookie, which the cross-site, cookie-less iPhone client
  cannot carry); the `emailOTP` plugin (passwordless, not password + code).
- **Reason:** keeps the proven parts (scrypt hashing, session store) and the
  cross-site bearer flow the brief requires. Expired challenges revoke the
  session they guarded. Schema migrations run from the options object before
  the instance is created, otherwise Better Auth logs a schema mismatch.

## 17. Rate limits in the app are in-memory

- **Decision:** fixed-window counters in process memory (per IP, per email, per
  challenge) in addition to Nginx limits.
- **Alternative:** counters in SQLite.
- **Reason:** single container; a restart resets the counters, which is
  acceptable because Nginx keeps its own limit and the code challenge burns
  after 5 attempts regardless.

## 18. Imported clips are truncated to 60 s, not rejected

- **Decision:** keep the first 60 seconds and tell the user.
- **Alternative:** refuse files longer than 60 s.
- **Reason:** friendlier for field recordings; the cap is about on-device
  memory and time, which truncation satisfies.

## 19. Plus Codes via Google's `open-location-code` package

- **Decision:** full 10-character codes with a hand-written type declaration
  (the package ships no types).
- **Reason:** official implementation, Apache-2.0, no network, 14 m cells.

## 20. CSP without `'unsafe-inline'`

- **Decision:** `style-src 'self'`; the DOM helper sets styles via CSSOM, and
  Leaflet also uses CSSOM, so no inline style attributes exist in the shipped
  app. `script-src` needs `'wasm-unsafe-eval'` for the TF.js WASM backend.
- **Verification:** `scripts/csp-check.mts` serves the build with the exact
  `vercel.json` headers and exercises listen, demo, map, species, settings and
  import in Chromium; it fails on any `securitypolicyviolation`.

## 21. Image tag and deploy trigger

- **Decision:** the server pulls `ghcr.io/sabihusman/birdbrain-api:latest`; CI
  triggers the deploy through an SSH key whose forced command is the root-owned
  `/usr/local/sbin/birdbrain-deploy.sh` (no arguments; sudoers `""`).
- **Alternative:** pass an image digest to the deploy script.
- **Reason:** the forced command cannot take arguments by requirement, so the
  script pulls the tag; `sha-<commit>` tags are also pushed so `compose.yml`
  can be pinned by hand for a rollback. Recorded as a supply-chain gap in
  docs/SECURITY.md.

## 22. Server install findings (2026-10-19)

Made while applying `server/deploy/` to the live server, step by step with
Sabih's approval and a baseline check of the other sites after every reload.

- **No `http2` listen flag on the Birdbrain vhost.** nginx 1.24 sets HTTP/2
  per address:port, and the mba-vault catch-all (`default_server`) already
  enables it on the shared `:443` socket. The explicit flag only made
  `nginx -t` warn "protocol options redefined" for Sentinel's file. Verified
  on the scratch config and live: both hosts still negotiate HTTP/2 without it.
- **Root-owned `~birdbrain-deploy/.ssh` (0755) and `authorized_keys`
  (0644).** Alternative: user-owned 0700/0600. Reason: the deploy user cannot
  loosen its own forced-command restrictions; sshd `StrictModes` accepts root
  ownership. Tested from the PC with the private key while the deploy lock was
  held: `ssh … id` and a shell request both ran only the deploy script
  (exit 75, "another deploy is running"); a `-L` forward carried no traffic.
- **Volume ownership fixed in `setup.sh` step 8, not in the Dockerfile.** The
  image has no `/data` or `/backups`, so Docker created the named volumes
  `root:root 0755` and the uid-1000, read-only container could not write
  SQLite. Step 8 runs `compose create`, chowns both volumes from a throwaway
  `alpine` container, then `compose up -d`. Alternative: `mkdir` + `chown` in
  the Dockerfile, which is cleaner but would have rebuilt and re-tagged the
  pinned image mid-install. Follow-up: add it to the Dockerfile anyway.
- **`BIRDBRAIN_IMAGE_TAG=latest` after the merge.** Installed pinned to
  `sha-1cc01d4`; switched to `latest` once PR #2 was on `main` so CI deploys
  take effect. The CI deploy ran as a correct no-op while pinned, then a manual
  run recreated the container on `latest` with the data volume intact.
  Rollback: pin a `sha-<commit>` tag and run the deploy script.
- **Verified in Phase 4:** other sites' status codes unchanged throughout;
  `/health` 200 over TLS 1.2+ with HSTS/nosniff/no-referrer; TLS 1.1 refused;
  20 KB body → 413; burst of requests → 429; preflight allows only
  `https://sabihs-birdbrain.vercel.app` (other origins get no
  `access-control-allow-origin`); `/v1/ask` without or with a bogus token →
  401; port 8010 unreachable publicly; Vercel production serves the strict CSP
  with zero console violations; GitHub Pages still 200.
- **Not verified here:** a pending (non-admin) user receiving 403 on
  `/v1/ask`, Gmail delivery and Gemini answers with the real keys. Those need a
  real signup, which Sabih does from the live app. Also the ACME renewal path
  itself (the timer's first run logged "Skip renewal", as expected for a fresh
  certificate; the first real renewal is due around 2026-12-18).

## 23. GitHub Pages switched off (2026-10-19)

- **Decision:** remove `.github/workflows/deploy.yml` and unpublish the Pages
  site once Vercel production was verified; Vercel is the only front-end host.
  Dev and preview now serve at `/`; `VITE_BASE_PATH` stays as a generic
  override, and `ci.yml` is unchanged.
- **Alternative:** keep Pages as a permanent mirror at `/sabihs-birdbrain/`.
- **Reason:** two live copies with different base paths meant two service
  worker scopes, two model caches and a CSP that only one host enforced; the
  Wikipedia User-Agent and docs also pointed at the old URL. The model files
  stay in the repo (decision 1) because Vercel serves them the same way.

## 24. Microphone: ask for raw audio, then show what was applied

- **Decision:** `getUserMedia` asks for `echoCancellation: false`,
  `noiseSuppression: false`, `autoGainControl: false` (as before), and the
  engine now reads `MediaStreamTrack.getSettings()` on the opened track and
  classifies the answer (`src/audio/mic-constraints.ts`): all three reported
  `false` = "off"; any `true` = "partly on" / "on"; none of the three keys
  present = "not controllable". Settings › Microphone shows the headline and
  the per-key detail for the last session.
- **Browser support (MDN browser-compat-data 8.1.6, read from the package,
  not verified on a device):** `getSettings()` exists on Safari iOS since 11.
  The `echoCancellation` constraint is supported on Safari iOS (13.4 in
  `getSupportedConstraints`), **`noiseSuppression` and `autoGainControl` are
  not** (no Safari iOS version listed for the constraint, for
  `applyConstraints`, or for the settings key). Chrome for Android supports all
  three (since 53/67). Expectation on iPhone: the report reads "off" with
  "noise suppression and automatic gain not controllable", or "not
  controllable" if WebKit also omits `echoCancellation` from the settings.
  Whether iOS still applies its own voice processing to a web-page microphone
  regardless of the request cannot be determined from a web page; it must be
  judged by ear on a device.
- **Before this change:** the constraints were requested the same way but the
  applied settings were never read or shown.

## 25. 150 Hz low-cut on the analysis path only

- **Decision:** the engine has two AudioWorklet taps on the microphone: a raw
  tap (recording, waveform/spectrogram, conditions indicator) and an analysis
  tap behind a `BiquadFilterNode` (`type: 'highpass'`, `frequency: 150`,
  `Q: 1` dB, the node default) feeding the Windower. Imported, re-analysed,
  demo and "Why this ID" audio goes through the same node type in an
  `OfflineAudioContext` (`renderLowCut`), with a plain-JS biquad using the
  Web Audio coefficient formula as the fallback. Saved recordings and
  auto-save clips always come from the raw tap (a sample ring aligned by
  absolute offset) so they can be re-analysed later with other settings.
  Settings toggle `lowCut`, default on.
- **Alternative:** filter in the Worker before the mel layer. Rejected: the
  user asked for a Web Audio node, and a node keeps the filter out of the
  model code and identical for live and offline paths.
- **Reason for 150 Hz:** wind, handling and traffic rumble sit below it, and
  BirdNET's first mel spectrogram starts at 0 Hz (the second at 500 Hz), so
  rumble does reach the model.
  Very few bird sounds lie below 150 Hz; the exceptions are low booms and
  drumming (bitterns, some grouse, large owls), which is why it is a toggle
  rather than always on.
- **Caveat:** both taps run in the same render quanta but their messages
  can arrive in either order, so the engine holds a window until the raw ring
  has caught up. The alignment relies on both taps seeing the same sample
  count, which holds for one shared `AudioContext`; it is tested with fakes,
  not on a device.

## 26. Conditions indicator thresholds

- **Decision:** once per second of raw audio (`src/audio/conditions.ts`):
  "Too quiet" when RMS < -50 dBFS; otherwise "Windy" when at least 60 % of
  the spectral energy (Hann-windowed 2048-point FFT, bins up to 15 kHz) lies
  below 150 Hz; otherwise "Good". The level test comes first so faint rumble
  reads as "Too quiet". The label is text ("Conditions: Windy · guidance
  only") plus one line of advice, with the colour as a secondary cue, and it
  never stops or pauses listening.
- **Alternative:** calibrate thresholds per device from the first seconds.
  Rejected for now: phone microphones differ widely in gain and the numbers
  here are meant to be readable and adjustable, not exact. Expect to tune
  -50 dBFS once real iPhone levels are known.

## 27. Member features are gated from the cached session

- **Decision:** the species ID card, sighting history and species clips are
  unlocked when the session the `ApiClient` loads from localStorage has
  `status: 'approved'` (`src/app/access.ts`). No server call is made for the
  decision, so approved members keep the features offline. Signing out clears
  the cached session, which hides the features; IndexedDB is not touched, so
  the clips and detections are still there after the next sign-in.
- **Consequence:** the cached session carries the server's `expiresAt`
  (`SESSION_TTL_SECONDS`, default 24 h, extended on use by `updateAge`). An
  expired cached session counts as signed out, so a member who stays offline
  longer than the token lifetime loses the features until they sign in again.
  Raise `SESSION_TTL_SECONDS` on the server if that is too short.
- **Alternative:** a separate "member until" flag persisted on the device.
  Rejected: it would outlive a revoked or disabled account.
- **Collection is also gated:** clips are only cut and stored while a member is
  signed in (`controller.setClipsEnabled`), so free users do not accumulate
  ~1 MB WAVs they cannot play.

## 28. One raw clip per species, replace-if-higher, 10 s cap

- **Decision:** IndexedDB store `clips` (DB version 2) keyed by scientific
  name. A clip is at most 10 s of raw, unfiltered 16-bit WAV at 48 kHz, cut by
  `clipRange()` so it is centred on the detection window (or on the span of
  the species' windows in a recording when that fits in 10 s, else on the best
  window), shifted at the edges to keep its length. A new clip replaces the
  stored one only when its confidence is strictly higher.
- **Live listening:** the controller keeps a 24 s raw rolling buffer
  (`SampleRing`) and a pending entry per species; the clip is cut once 3.5 s of
  audio after the window has arrived, or with what exists when listening stops.
  A more confident detection of the same species replaces the pending entry.
- **Recordings and imports:** cut from the decoded (raw) recording after each
  analysis, one offer per species.
- **Reason for raw:** the clip is for listening and for later re-analysis, and
  the low-cut filter (#23) belongs to the analysis path only.

## 29. Heat map plugin: `leaflet.heat` 0.2.0, pinned

- **Decision:** `leaflet.heat` 0.2.0 (BSD-2-Clause, Vladimir Agafonkin; bundles
  `simpleheat`) with `@types/leaflet.heat` 0.2.5, pinned exactly. Pins
  (`leaflet.markercluster`) by default below 10 located sightings, heat above,
  with a toggle; both draw over the same single OSM tile layer that is never
  cached (#9 tile policy).
- **Honest caveat on "maintained":** no Leaflet heat-map plugin has had a
  release in years; `leaflet.heat`'s last release is from 2015 (the npm
  `time.modified` of 2022 is a metadata touch). It is the smallest and most
  widely used one, has no dependencies, and works unchanged with Leaflet 1.9.
  Alternatives checked: `heatmap.js` 2.0.5 (MIT, also dormant, larger). If the
  plugin ever breaks, a canvas heat layer is about 80 lines.
- **Privacy:** the heat map is built only from the user's own detections in
  IndexedDB and is a member feature; it reveals where someone walks, so it is
  never exported or sent anywhere (README › Privacy).

## 30. Front-end `Referrer-Policy: strict-origin-when-cross-origin` (tiles need a Referer)

- **Symptom:** map tiles answered `403 Access blocked` on the live site.
  OpenStreetMap's tile usage policy requires browser apps to send a valid
  `Referer`; `vercel.json` sent `Referrer-Policy: no-referrer` for every
  page, so tile requests carried none.
- **Decision:** `strict-origin-when-cross-origin` for the front end. Cross-
  origin requests (tiles, Wikipedia images and REST calls, the API) now carry
  the origin only, `https://sabihs-birdbrain.vercel.app/`, never a path or the
  hash route; same-origin requests carry the full URL, which is ours anyway.
  Nothing in a Birdbrain URL is secret (hash routes name species, not
  people), so the origin is all that leaks.
- **Checked:** `index.html` has no `<meta name="referrer">`; the Leaflet tile
  layer uses the default `referrerPolicy: false` (Leaflet 1.9.4 adds the
  attribute to tile images only when the option is set, per the option's
  source documentation), and `crossOrigin: true` does not affect the
  referrer. The API's Nginx `Referrer-Policy no-referrer` stays: it serves
  JSON only and loads nothing third-party.
- **Guard:** `tests/headers.test.ts` reads `vercel.json`, `index.html` and the
  map module and fails if any of them reintroduces `no-referrer`; the map
  e2e test checks that tile images carry no `referrerpolicy` attribute.
- **Not verified here:** the 403 disappearing on the live site (needs the
  Vercel deploy); the tiles loaded only in Chromium against the preview
  server, which sends no headers.

## 31. Default confidence threshold 60 %, migrated once from 25 %

- **Decision:** `DEFAULT_SETTINGS.threshold` is 0.6 (was 0.25) and the
  auto-save bar defaults to 0.6 as well. Stored settings carry a `version`;
  loading a store without one (or < 2) replaces a saved threshold that
  equals the old default with the new default and stamps version 2. Any
  other saved value is a user's choice and stays, and after the stamp a
  threshold of 25 % stays too.
- **Auto-save clamp:** `sanitize()` raises `autoSaveMinConfidence` to the
  detection threshold whenever it would be lower, because a clip is only
  saved for a detection; the Settings sliders re-read the store after each
  change so the clamped value is what they show.
- **Reason:** at 25 % BirdNET lists many weak candidates on a phone; 60 %
  matches what the sample clip and field use produced as reliable. The
  Listen screen's help line already says what lowering does.
- **Not verified:** field behaviour at 60 % on a phone; the e2e tests still
  detect the sample clip at the new default.

## 32. Live waveform and spectrogram auto-scale to the recent peak

- **Symptom:** after #22 (no automatic gain on the microphone) raw phone
  input peaks at roughly 0.01–0.06 of full scale. The waveform drew samples
  on a fixed ±1 axis into a 56 px canvas, so a 0.02 peak was 0.6 px: a flat
  line. The spectrogram mapped a fixed 0…−80 dBFS window, so the same input
  sat in the dark purple end of the colour map. The data path was intact
  (the level bar and the conditions indicator read the same raw tap); the
  scale was the bug, case (b).
- **Decision:** `src/ui/viz/autoscale.ts`. The waveform follows the loudest
  sample in its 3 s ring with a fast-attack, slow-release follower and
  applies a gain capped at ×100, rounded to readable steps (×1, ×2…×9, ×10,
  ×15…), shown on the canvas and in the caption. The spectrogram's colour
  window is 60 dB wide and its top follows the loudest bin of recent columns
  (instant attack, 0.25 dB per column release, never below −70 dBFS so
  digital silence is not blown up into a bright noise floor); the window is
  printed bottom right. Static spectrograms of recordings use one window set
  from the clip's loudest bin.
- **Alternative:** remove the panel. Rejected: the scaled trace is useful
  (the gain number itself tells how quiet the mic is) and the test suite now
  proves a −40 dBFS sine fills more than 80 % of the canvas height.
- **Not verified:** on a phone; the thresholds (×100 cap, 60 dB span,
  −70 dBFS top floor) are first guesses for real microphone levels.

## 33. `/data` and `/backups` are created in the image, owned by uid 1000

- **Decision:** the Dockerfile now runs `mkdir -p /data /backups && chown
  node:node /data /backups` (the `node` user in the official image is uid
  1000, the uid `compose.yml` runs as). Docker populates a *new* named volume
  from the image directory it is mounted over, ownership included, so fresh
  volumes are writable without any host-side step.
- **Kept:** `setup.sh` step 8 still chowns both volumes from a throwaway
  `alpine` container. Existing volumes created by images without these
  directories stay `root:root` until something chowns them, and the step is a
  harmless no-op otherwise. This closes the follow-up noted in #22.
- **Not verified here:** the live server's volumes already exist and were
  chowned by step 8; the image change only matters for a `--purge` reinstall
  or a new host. The CI image build is the check that the layer is valid.

## 34. Certificate-renewal failure alert through the app's mailer

- **Decision:** `lego-renew-birdbrain.service` gets `OnFailure=birdbrain-renew-alert.service`
  through a drop-in (`lego-renew-birdbrain.service.d/onfailure.conf`), not by
  editing the unit, so the unit file stays an exact copy of Sentinel's pattern
  and `setup.sh` step 5's diff stays clean. The alert unit runs a root-owned
  script that composes the failure report (result, exit code, certificate
  expiry, last 40 journal lines) and mails `ADMIN_EMAIL` via
  `docker compose run --rm --no-deps -T api node dist/alert-mail.js`, a small
  CLI in the image that reuses `createSmtpMailer`. The SMTP app password
  therefore never leaves `/opt/birdbrain/.env`.
- **Alternatives:** `mail`/`sendmail` on the host (needs an MTA or the Gmail
  password in a second place); `docker exec` into the running API container
  (fails exactly when the API is down, while `compose run` only needs the
  image). Rejected for those reasons.
- **Behaviour:** the timer keeps running daily, so a persistent failure mails
  once a day; Let's Encrypt's 90-day lifetime and lego's 30-day renewal
  window leave time to act. The script also logs to the journal, so a mail
  that cannot be sent is still visible.
- **Not verified:** nothing ran on the server from this session; step 9 and
  `rollback.sh --only-alert` are to be applied from the PC with approval.
  `MONITOR_*` variables need systemd ≥ 251 (Ubuntu 22.04 has 249: the mail
  then says "unknown" for result and exit code, the journal lines still tell).

## 35. Sightings: consecutive detections of a species are one event

- **Decision:** a new IndexedDB store `sightings` (DB version 3) holds one
  record per run of detections of a species: `firstTime`, `lastTime`,
  `peakConfidence`, `hits` (windows merged), and the position, recording and
  offset of the peak window (or the first located window when the peak has
  none). A detection joins the most recent sighting of the same species and
  stream when it falls within `sightingGapSeconds` (setting, default 60) of
  it; otherwise it opens a new one. Streams: all live listening is one stream
  (sightings may span a stop/start), each recording or import is its own, so
  re-analysing a file never merges into live history. Per-window detections
  stay stored with a `sightingId`, for the recording timeline and "Why this
  ID".
- **Consumers:** the Map tab, the species page summary, the ID card, the
  sighting history list, the heat map (one point per sighting, weighted by
  peak confidence) and the CSV/GeoJSON exports (one row per sighting; the
  file names changed from `detections` to `sightings`, with `first_time_iso`,
  `last_time_iso`, `peak_confidence` and `hits` columns). Clips keep their
  replace-if-higher rule per species.
- **Migration:** the version-3 upgrade groups the existing detections with
  the 60 s default inside the upgrade transaction and links them, once.
  Changing the gap setting later affects new detections only.
- **Not verified:** on a phone; the migration is tested with
  `fake-indexeddb` from a hand-built version-2 database.

## 36. Species tab lists local species by default

- **Decision:** "local" means the existing BirdNET geo model scores the
  species at or above the range threshold (`geoThreshold`, the Settings
  slider) at the user's position in **any** of the 48 weeks. The worker runs
  the geo model once for all 48 weeks in a batch of 48 rows (one week per
  row at the same position; falls back to 48 single predictions if the graph
  refuses the batch) and keeps only the per-species maximum, so the threshold
  can change without recomputing. The result is cached in localStorage
  (`birdbrain.localSpecies.v1`, values rounded to three decimals) and
  recomputed only when the position moves more than 25 km (haversine).
- **UI:** count line "312 local species · 6,511 total", a "Show all
  species" toggle (setting `speciesShowAll`, default off), search over the
  shown list. With no position (filter off, denied, or not yet known) the
  tab shows everything with one line saying why; while the list is being
  computed it shows everything too. Listen's identification path is
  untouched (it still uses the current week via `set-geo`).
- **Not verified:** the batch prediction on the real TF.js geo graph in a
  browser (the fallback covers a refused batch); the 25 km radius is a
  guess at "same area" for a bird list.

## 37. AI context: relevant Wikipedia article sections, cached, cited

- **Endpoint:** the MediaWiki Action API, TextExtracts module:
  `api.php?action=query&prop=extracts&explaintext=1&exsectionformat=wiki&redirects=1&titles=…&format=json&formatversion=2`.
  Without `exchars`, `exsentences` or `exintro` it returns the whole page as
  plain text with `== Heading ==` markers; `exlimit` only limits multi-page
  requests. Verified against the Extension:TextExtracts documentation on
  mediawiki.org on 2026-10-19 (en.wikipedia.org itself rate-limited this
  environment, so the test fixture is hand-written in that format).
- **Selection:** the lead plus sections whose heading starts with
  description, identification, vocalisation/voice/song/call,
  distribution/range/habitat, behaviour/ecology/breeding/nesting,
  diet/feeding/food, status/conservation/threats/population, taxonomy.
  References, external links, culture and similar are dropped. Sub-headings
  stay inside their parent as "Name:" lines. Caps: 2,500 characters per
  section, 12,000 in total.
- **Cache:** SQLite table `wiki_article_cache`, keyed by scientific name,
  seven days; the summary endpoint remains the fallback (`context:
  "summary"` in the response) when the article is unavailable.
- **Citations:** the prompt labels each section `[Section: Name]`; the
  instruction asks for `[Name]` after each sentence; the server returns
  `citations: [{section, url}]` with the section anchor links it built, and
  the client shows "Sections cited: …". Unknown names are left as text.
- **Defences kept:** fence neutralisation and control stripping on every
  section and on the question, marker-based system-prompt leak rejection,
  plain-text output, caps and rate limits (DECISIONS #8 findings A1–A13).
- **Not verified:** a live TextExtracts response for a bird page (fixture
  only); how well Gemini follows the citation format.

## 38. Admin is told about new sign-ups, at most once per 10 minutes

- **Decision:** when a pending account verifies its e-mail code for the
  first time, the API mails `ADMIN_EMAIL` "New Birdbrain sign-up:
  name@example.com is waiting for approval" with the admin page link
  (`<first allowed origin>/#/admin`). Nothing else about the user goes into
  the mail. The admin's own account (approved at creation) and repeat logins
  never trigger it.
- **Rate limit:** `SignupNotifier` keeps an in-memory window of 10 minutes:
  the first sign-up of a quiet period is mailed at once; sign-ups inside the
  window are held and sent as one summary ("6 new Birdbrain sign-ups are
  waiting for approval", addresses listed) when the window closes, by a
  timer or by the next sign-up after it. A spam burst therefore costs at
  most one mail per 10 minutes. The state is per process (a restart may
  send one extra mail), which matches the in-memory rate limiters (#17).
- **Failure:** a mailer error is logged and never surfaces to the
  signing-up user; approval is still possible from the admin page.

## 39. Theme system per docs/DESIGN_GUIDE.md (dark by default)

- **Decision:** two themes from the guide, "Forest Night" (dark, the default
  whatever the phone prefers) and "Field Guide, cream" (light), as CSS tokens
  on `:root` and `:root[data-theme="light"]` (`src/styles.css`) mirrored in
  `src/theme/tokens.ts` for canvases and tests. A sun/moon button in the
  header (44 px, `aria-label`, focus ring) toggles and stores the choice in
  `localStorage` (`birdbrain.theme.v1`, try/catch, falls back to dark). An
  inline script in `<head>` sets `data-theme` before first paint; its SHA-256
  is allow-listed in `vercel.json`'s `script-src` so the CSP stays without
  `'unsafe-inline'`, and `tests/headers.test.ts` fails if the script and the
  hash drift apart.
- **Token changes for WCAG AA** (the guide allows changing tokens, never
  species colours): light `--warn` #A8661B → #8F5614 (4.26:1 → 5.4:1 as text
  on the card) and light `--muted` #6A7066 → #5F665C (4.33:1 → 5.2:1 on the
  page). All other pairs passed. Species dots: on the dark card every sampled
  colour is ≥ 3:1, on the cream card most are not, so every dot now carries a
  1 px ring in `--muted` (≥ 3:1 on both cards) instead of changing the colour.
  `tests/theme-contrast.test.ts` keeps these checks.
- **Canvases and status colours** read tokens: waveform (`--wave` = accent,
  badge `--muted`), spectrogram overlay (`--viz-fg`), timeline axis
  (`--muted`), heat-map gradient (accent → warn → error), conditions bar,
  level meter (`--live`), status pill dot (ok/error), Leaflet controls and
  attribution. The spectrogram image itself keeps a near-black field in both
  themes because the colour map needs it; tiles stay as OSM serves them.
- **Foundations:** 8 px spacing scale, 20 px card radius, 14 px controls,
  one type scale (12–32 px), `prefers-reduced-motion` disables transitions
  and the meter animation, 3 px `--focus` ring with 3 px offset.
- **Not verified:** on a phone; screenshots come from Chromium with a fake
  microphone. The headless "mic blocked" shot shows "No microphone was found"
  (no device in the container) rather than a denied permission.

## 40. Listen layouts and states per docs/DESIGN_GUIDE.md §5–7

- **Decision:** the Listen view is one set of pieces (status row with icon
  and words, 140 px mic button, listening panel with timer, "screen stays
  on", level meter, conditions line and full-width Stop, result cards,
  collapsed "How it works" and "Recent sightings" folds, context chips)
  arranged by `listenLayout` (Settings → Listen layout, remembered on the
  device): **Consolidated** (default; panel on top, cards below, newest
  first), **Bottom dock** (cards fill the screen; a dock above the tabs shows
  "● Listening · 02:14" + Stop, or "Start listening" when ready) and **Focus
  mode** (one large card for the latest bird with the conditions, large
  Stop, "▲ N more birds · swipe up" that also opens by tap and closes with
  Escape).
- **States** (`src/ui/status.ts`): loading (progress + the 78 MB note),
  ready, listening, paused (resume button; the controller exposes
  `resumeListening()`), mic blocked (iPhone steps, Try again, import link),
  error, offline. The header pill shows the same text with a tone dot; both
  always carry words. The controller keeps the last start error so the view
  can tell "denied" from "no microphone" or "busy".
- **Result cards:** Wikipedia thumbnail from the cached summary (one lookup
  per species per session, sage tile with a bird outline until it arrives
  or when there is none), colour dot + common name, scientific name,
  confidence, "just now / 0:40 ago"; members get the saved-clip button; the
  whole card links to the species page. One card per species, refreshed by
  the newest detection. Candidates between 10 % and the minimum are counted
  behind "N more sounds below your minimum · show".
- **Moved:** the confidence slider left the Listen screen for Settings (the
  chip "Min. 60 %" links there); the waveform, spectrogram, pipeline and
  timeline live inside "How it works", which stays open for the session once
  opened; stats (windows, inference time) are no longer shown on Listen.
- **Accessibility:** 44 px targets, buttons everywhere (keyboard), `aria-live`
  status, reduced motion stops the live dot, nothing plays until tapped.
- **Tests:** Playwright now launches Chromium with a fake microphone, so each
  layout is exercised through Ready → sample clip cards → Listening → Stop,
  plus the blocked-microphone state; unit tests cover the state mapping and
  relative times. Screenshots of all three layouts in both themes (Ready,
  results, Listening, Mic blocked) are in `docs/screenshots/`.
- **Microphone help by browser:** `src/ui/mic-help.ts` reads the user agent
  (CriOS, FxiOS, EdgiOS; Safari otherwise on iPhone) and shows that browser's
  path: Chrome "iPhone Settings › Apps › Chrome › Microphone, then reload and
  tap Allow", Safari its own steps (Settings → Safari → Microphone, Settings ›
  Apps › Safari on iOS 18, or the aA menu), and a generic "Settings › Apps ›
  [your browser] › Microphone" for anything else on iPhone. The engine's
  denied message is one short sentence and the status line stays empty, so
  the explanation appears once (the iPhone test showed it twice).
- **Updates:** the service worker runs with `registerType: 'prompt'`; a new
  version shows a "New version available — tap to update" banner at the top.
  Nothing reloads on its own, and a tap while listening only changes the
  banner to "Stop listening first", so a session is never interrupted.
- **Not verified:** on a phone (swipe, safe areas with the dock, real
  microphone states); the "paused" state needs a real backgrounding.


## 41. Species ticks: on-device "spotted" marks and the "Spotted by me" chip

- **Decision:** on the Species tab every species with at least one sighting
  on this device shows a tick (`✓`, accent colour, a 48 px button beside the
  chip with the words "spotted by you" in its label). Tapping the tick opens
  that species' ID card for members (the species page, scrolled to and
  focused on the card: the card is where the ID card lives today, and tapping
  it still opens the sighting history) and, for everyone else, shows the
  same one-line "Sign in to unlock the species ID card." note under the row
  (`lockedNoteEl`, split out of `member-gate.ts` so both places render it
  the same way). A pressable "✓ Spotted by me · N" chip above the list keeps
  only spotted species; the choice is remembered on the device
  (`speciesSpottedOnly`).
- **Where the set comes from:** `listSightedSpecies()` walks the unique keys
  of the sightings store's `by-scientific` index (`openKeyCursor(null,
  'nextunique')`), so no sighting rows are loaded however many there are.
  `src/species/spotted.ts` turns that into a `Set` and holds the pure filter;
  the view rebuilds the set on `detections-changed` (new detections, deleted
  recordings, "clear all data") and re-renders on session changes. Nothing is
  fetched: the ticks are decided from IndexedDB and the cached session only.
- **Scope of the chip:** while it is on, the local / "Show all species" scope
  is bypassed and the line reads "N species spotted by you · M total" with a
  note saying so. A bird you heard on a trip is still one you spotted; hiding
  it because it is not expected at home would make the list lie.
- **Alternatives:** a tick inside the chip link (`<a>`) would nest a button in
  a link, which is invalid and would make the chip tap ambiguous; a separate
  "my species" route would duplicate the list, search and local toggle; a
  persisted "spotted" flag on the species would drift from the sightings
  when recordings are deleted. Counting per species (`by-scientific` count)
  was not needed: the tick is binary and the species page has the numbers.
- **Tests:** `tests/spotted.test.ts` (fake-indexeddb: unique keys across
  repeated and separate sightings; the filter on/off, count, empty names).
  Playwright: the free-user import test checks the tick, the chip narrowing
  the list to ticked rows only, the count line and the inline sign-in note;
  the member test opens the ID card from the tick and checks it is focused.
- **Not verified:** on a phone; the tick row beside a long name at 320 px is
  not covered by the width test, which runs with no sightings (the CSS keeps
  the row from wrapping: the chip shrinks, the 48 px tick does not).

## 42. ID clips: 10 s context, identifying windows, spectrogram and tap-to-run "Why this ID"

- **Decision:** the per-species ID clip (#28) keeps its 10 s cap and its
  replace-if-higher rule, and now records *which* 3 s analysis windows
  triggered the ID: `ClipRecord.windows`, a list of `{ offsetSec, confidence }`
  relative to the clip start (DB version 4). Live, the controller remembers
  every window that detected the species while it is still inside the 24 s
  raw ring and stores the ones that fall in the clip (`windowsInClip`); for
  recordings and imports the per-window detections give the same list. A
  window cut at a clip edge keeps its true offset (it may be slightly
  negative) and is clamped when drawn. The surrounding audio is kept on
  purpose: other birds may be audible, and the user should hear the context
  the model heard.
- **Card:** the species ID card draws a spectrogram of the clip from the
  stored samples with our own FFT (`computeStaticSpectrogram`, shared with the
  recording view and DOM-free so the frames, outlines and cursor are
  unit-tested), outlines each identifying window in the species colour with
  its confidence as the label, shows a playback cursor (tap the spectrogram
  to seek) and a line listing the windows. "Why this ID" is a button: it runs
  the existing occlusion job on the most confident identifying window and
  shades the heat map over that window. It is 25–97 model passes, so it never
  runs on its own (as in the recording view).
- **Wording, in the card and here:** BirdNET marks *when* a species is heard,
  not which of the overlapping sounds it is. An outlined window means the
  model's confidence for that species crossed the threshold in those 3 s; the
  sound it reacted to may sit under another bird, wind or a voice. The
  occlusion heat map is the honest way to narrow it down, and it is still an
  approximation.
- **Migration:** version 4 adds no store; clips saved before it have no
  `windows` and are read as "unknown windows" (`clipWindows()` returns null):
  the card says the windows were not recorded, draws no outlines and runs
  "Why this ID" on the clip centre (live clips were always centred on their
  window). A later, more confident detection replaces such a clip the normal
  way. Tested with `fake-indexeddb` from a hand-built version-3 database.
- **Setting renamed:** the older option that saves each detection's 3 s
  window into Recordings is now "Auto-save 3-second detection windows as
  recordings" (hint: separate from the species ID clip), and those
  recordings are named "Detection window: <species>" instead of "Auto clip".
  The storage keys (`autoSaveClips`, `autoSaveMinConfidence`, source
  `'autoclip'`) are unchanged: nothing to migrate.
- **Not verified:** on a phone; the playback cursor follows
  `audio.currentTime` in a `requestAnimationFrame` loop, whose timing against
  the sound on iOS Safari has not been checked. Playwright exercises the card
  with the bundled sample (one window, the occlusion run) in Chromium.

## 43. `/v1/ask` reads Gemini's finish reason; no half sentences

- **Problem:** live answers ended mid-sentence ("…though it notes that the").
  The call asked for 400 output tokens and the model's own thinking counts
  against the same allowance on thinking models, so the visible answer was
  cut without any sign of it.
- **Decision:** `createGeminiModel` sends `maxOutputTokens: 700` (room for 2–4
  short paragraphs with citations) and `thinkingConfig.thinkingLevel: LOW`
  (`ThinkingConfig.thinkingLevel` / `ThinkingLevel.LOW` in `@google/genai`
  2.30). The Gemini API "Thinking" page lists `gemini-3.8-flash` with levels
  low, medium and high (default medium); `thinking_budget` is kept only for
  backward compatibility and cannot be combined with `thinking_level` (400),
  so the legacy field is not sent. It reads
  `candidates[0].finishReason`; on `MAX_TOKENS` it retries once with 1400,
  and if that is cut too it returns the complete sentences (citations kept)
  followed by "(answer cut short)". The system instruction already asked for
  at most 120 words. Each call logs one line, `[ask] attempt= limit= finish=
  prompt_tokens= answer_tokens= thinking_tokens= total_tokens=`, never the
  question or the answer.
- **Alternatives:** streaming (more code for the same result); raising the
  limit alone (hides the cause); asking the model to "finish the sentence"
  (another call, same risk).
- **Tests:** `server/test/ask-truncation.test.ts` with `FakeGemini` returning
  `finishReason: 'MAX_TOKENS'` once and twice.
- **Not verified:** a live call with the level set (a rejected value surfaces
  through the existing 502 path; adjust `ANSWER_THINKING_LEVEL` in
  `server/src/ask.ts`).

## 44. Friends: species-only sharing with explicit consent

- **Decision:** members can set a display name (`POST /v1/me/name`, trimmed,
  1–40 characters, no control or format characters), add friends by email,
  accept or decline invites and remove friends, and, only after turning on
  "Share my species list with friends", let accepted friends see which birds
  they have spotted. The Species tab then shows "Spotted by Alex, Sam" under
  a chip (next to the user's own tick from #41 when both apply), a "Spotted
  by friends" filter chip, and on each species page a "Spotted by" card with
  one row per person, "You" included, each with the day of their most recent
  sighting, newest first. The user's own row opens the ID card; friends'
  rows are not tappable. Friends' data is fetched by the client
  (`GET /v1/friends/species`), kept in memory and `sessionStorage` per user
  id, refreshed when the tab opens and the device is online, and dropped on
  sign-out.
- **What is shared, exactly:** per species the scientific name and the local
  calendar day (`YYYY-MM-DD`) of the most recent sighting. The upload
  (`POST /v1/me/species`) is always the full current set, capped at 2,000
  species; the server validates every name against `labels.json`
  (`unknown_species`), every day as a real calendar day, refuses duplicates
  and any extra field (strict schema), and replaces the stored rows in one
  transaction. The client builds the list from the sightings store
  (`buildSharedSpeciesList`: one entry per species, newest first) and uploads
  it debounced 5 s after `detections-changed`, on turning sharing on, on
  sign-in and when the connection returns. The consent text next to the
  switch reads: "Friends will see which birds you've spotted and the date you
  last spotted each one. Nothing else: no times, no places, no recordings, no
  counts. Turning this off removes the list from the server at once."
- **What is NOT shared:** times of day, positions, accuracy, counts of
  sightings or windows, confidence, clips or recordings, the history of
  earlier dates, species never spotted, the email address (friends see the
  display name; the mail to an invitee names the inviter by display name
  only and never carries any address). Nothing is uploaded while signed out,
  pending or with sharing off, and the consent flag is a `localStorage` key
  per user id, so it never follows the session to another account.
- **Invites:** `POST /v1/friends/invite` always answers
  `{ ok: true, message: 'Invite sent' }`; a mail goes out, and a row is
  stored, only when an approved account with that address exists, is not
  the caller, is not already a friend and has no open (pending or declined,
  unexpired) invite with the caller. The only other answer is 429
  `rate_limited` when the caller is past their own cap (10 per UTC day in
  `invite_usage`, counting every attempt alike, so the budget reveals
  nothing). Invites expire after 30 days; a declined one stays until then so
  the same person cannot re-invite daily. The invitee sees pending invites in
  the Account card (`GET /v1/friends`) and acts there; the mail says only
  "<Name> invited you ... open the Account card on the Settings tab". There
  is no outgoing-invites list, because it would reveal which addresses exist.
- **Deletion:** `POST /v1/me/delete` (session, strict empty body) runs one
  SQLite transaction over `shared_species`, `friendship`, `friend_invite`,
  `invite_usage`, the user's `ask_usage` scope, `login_challenge`, `session`,
  `account` and `user`. Better Auth 1.7 does have `auth.api.deleteUser`
  behind `user.deleteUser.enabled`, but it demands a fresh session (default
  `freshAge` 24 h) or the password and would not touch the app's own tables,
  so the direct transaction is simpler and complete. The admin account is
  refused (`admin_account`): it is the only one that can approve people.
  The Account card confirms inline (no pop-up); the client drops the local
  session either way. Recordings and detections on the device are untouched.
- **Gating:** every friend endpoint needs an approved member (401 without a
  session, 403 `not_approved` otherwise). A friend who is disabled or
  rejected disappears from lists and species answers at once (the join
  filters on `status = 'approved'`), without deleting their rows. Remove is
  idempotent (200 for strangers and unknown ids) so ids cannot be probed;
  accept/decline answer 404 alike for foreign, unknown and expired ids.
- **Tables:** `friend_invite` (id, from, to, status pending/declined,
  created, expires), `friendship` (ordered pair, since), `shared_species`
  (user, scientific, last_seen), `invite_usage` (day, user, count). No new
  environment variables.
- **Alternatives:** sharing full sightings with positions (rejected: the
  heat map is the most sensitive data the app holds, see #29); server-side
  invite tokens in the mail link (rejected: a link that logs you in is a
  phishing pattern, and the in-app list needs no token); push notifications
  (out of scope for this change); storing the consent in Settings (rejected:
  settings are per device, not per account, and a shared phone would leak
  the switch between accounts); a DELETE method (rejected to keep the CORS
  method list unchanged).
- **Tests:** `server/test/friends.test.ts` (name validation, invite
  sent/not-sent cases returning the same body, cap and reset, accept,
  decline, expiry, remove, upload replace/clear, validation, body limit,
  deletion) and `server/test/adversarial-friends.test.ts` (who can read a
  list: stranger, pending invitee, declined invitee, removed friend, signed
  out, disabled; a friend sees only display name and (sci, lastSeen) pairs;
  byte-identical invite answers; invite-id and remove probing; writing for
  someone else; header smuggling in names). Front end: `tests/sharing.test.ts`
  (what leaves the device, debounce, off/signed-out/pending/offline, per-user
  consent) and `tests/friends.test.ts` (index, cache per user, offline copy,
  sign-out), plus the API-client paths.
- **Not verified:** the whole flow against the live server and Gmail (the
  fake mailer stands in); the Species tab with real friends' data on a
  phone; the Account card at 320 px with long display names (the width test
  runs signed out).

## 45. Listen layout picker: preview tiles instead of a dropdown

- **Decision:** Settings → Listen layout is a row of three preview tiles
  (Consolidated, Bottom dock, Focus) instead of a `<select>` with a helper
  sentence. Each tile (`src/ui/components/layout-picker.ts`) is a button with
  a 52×73 phone wireframe (inline SVG, coloured through CSS classes and the
  theme tokens `--muted`, `--accent`, `--surface-2`, `--card`, so it works in
  both themes without style attributes under the strict CSP) and the layout
  name. A tap switches immediately through `settings.update({ listenLayout })`
  and the store change is mirrored back into the tiles.
- **Selected state:** 3 px accent border (2 px border plus a 1 px ring, so
  nothing shifts) and a check badge on the wireframe; never colour alone.
- **Accessibility:** `role="radiogroup"` / `role="radio"` with
  `aria-checked`; roving tabindex (selected tile 0, others −1); Left/Right
  and Up/Down move focus and selection with wrap-around, Home/End jump,
  Space/Enter select (native button activation); 3 px `--focus` ring; tiles
  are at least 44 px on both sides (about 102×119 px at 375 px).
- **Height budget:** the card must stay within 1.5× the dropdown card it
  replaced. Measured on main (efc0a2a) at a 375 px viewport the old card was
  210.59 px (h2 + 44 px select + a two-line hint); the picker card is
  183.4 px (tiles 98×113 px). `e2e/app.spec.ts` records that baseline as a
  constant and asserts the new card ≤ 1.5× it. At 320 px the test asserts
  the Settings view and every tile stay inside the viewport (tiles 79 px
  wide; "Consolidated" carries a soft hyphen, `hyphens: manual`, so it breaks
  cleanly there instead of mid-word). The check is on `main.view`, not the
  document root, because the sticky header's status pill ("Model ready ·
  wasm") alone exceeds 320 px by about 5 px once the model has loaded, a
  pre-existing header issue outside this change.
- **Removed:** the dropdown, its helper text ("Same components and states in
  every layout…"); the layout descriptions now live in each tile's
  `aria-label` and in DESIGN_GUIDE.md §6.
- **Not verified:** on a phone or with VoiceOver; checked in Chromium with
  Playwright and in both theme screenshots (`docs/screenshots/settings-*.png`).

## 46. Sighting card: title, map preview, confidence text, About this bird, Ask box

- **What the user saw:** the recording detail opened from Recordings carried
  the recording's stored name as its title: `Auto clip: <bird>` for
  auto-saved clips (`controller.persistDetections`), `Recording <date>` for
  mic recordings, the file name for imports. There was no "Audio clip" string
  in the code; the auto-clip name is what was being read as one.
- **Title:** the top detection's common name with the scientific name in
  italics beneath (`recording-title`, `recording-sci`); "Recording" when
  nothing is detected. The recording's own name, date, length and size move
  to the meta line. The title comes from the stored summary at once and from
  the per-window results after each analysis.
- **Location:** a 160 px `mapPreview` (`src/ui/components/map-preview.ts`,
  `createPreviewMap` in `src/ui/views/map.ts`) above the coordinates with one
  `L.circleMarker` dot in the species colour (accent until a species is
  known). Every Leaflet handler is off and there is no zoom control until the
  "Tap to explore" cover button is tapped; Leaflet 1.9 has no `tap` option any
  more (the handler was removed in 1.8), so touch is covered by `dragging`
  and `touchZoom`. The OSM attribution stays. Offline, a muted placeholder
  stands in and the map is built on the `online` event. `locationBlock` keeps
  coordinates + Copy + "Open in Google Maps" and folds the Plus Code into a
  `<details>` "More location details" with the line "Google's short code for
  this spot; works in Google Maps." The species ID card uses the same two
  pieces in the same order, so the two cards match; `createMiniMap` remains
  for the free user's multi-sighting map on the species page.
- **Confidence:** the per-species timeline canvas under the spectrogram is
  gone from this card (`TimelineView` still serves "How it works" on
  Listen). In its place: "Confidence 96% · your minimum 60%" (threshold from
  settings) and, when the top species matched several 3 s windows, one line
  per window in time order, "0:02–0:05 · 96%" (`src/ui/confidence-text.ts`,
  unit-tested). The per-species chips with "▶ best at" stay in Detections.
- **About this bird:** `src/ui/components/about-bird.ts` renders the summary
  (text, thumbnail with Commons attribution, article link; the same markup
  the species page had) plus collapsed Description, Song and calls, Habitat
  and Diet sections from the full article. `src/species/wiki-sections.ts`
  mirrors the server's TextExtracts request (#37) with `origin=*` added for
  the browser:
  `api.php?action=query&prop=extracts&explaintext=1&exsectionformat=wiki&redirects=1&titles=…&format=json&formatversion=2&origin=*`
  (parameters checked against `action=help&modules=query+extracts` on
  mediawiki.org, 2026-10-19). Headings are split at every level, so
  "Vocalisations" is found under "Description"; the first heading matching
  each kind wins (description/identification/appearance; vocalisation/voice/
  song/call/sound; distribution and habitat/habitat/distribution/range; diet/
  feeding/food/foraging); each is cut to 600 characters at a sentence end
  with a link to the section. Cached in the existing IndexedDB `wiki` store
  under `wiki-sections:en:<scientific>`, so no DB version bump (another open
  PR bumps it for clips). The species page now uses the same component.
- **Ask:** `askBox` (previously mounted only on the species page,
  `src/ui/views/species.ts`) is mounted on the card for the top species.
  Its own gating stays: approved members get the form; signed-out and
  pending users see a "Sign in to ask" line (`ask-locked`). Answers come from
  the full article with section citations (#37); the box itself is
  unchanged.
- **Tests:** unit tests for the section parser, picker, truncation and the
  cached fetcher (`tests/wiki-sections.test.ts`, hand-written fixture in
  `tests/fixtures/`, as en.wikipedia.org rate-limits this environment) and
  the confidence text; the import e2e test now sets a manual position and
  checks the title, confidence line, map preview, folded Plus Code, About and
  "Sign in to ask"; the member test checks the Ask form on the card.
  Screenshots: `scripts/sighting-card-screenshots.ts` →
  `docs/screenshots/sighting-card-{dark,light}-{signed-in,signed-out}.png`.
  - **Not verified:** a live TextExtracts response in the browser (429 here;
  the fixture follows the documented format and the server's parser) and the
  map cover on a real touch screen.

## 47. `/v1/ask` sources: NatureServe Explorer and eBird beside Wikipedia

- **Decision:** the answer is built from up to three fetched sources, each
  with one role stated in the system instruction: Wikipedia for the biology,
  NatureServe Explorer for the conservation status (global rank and the
  S-rank for the asker's state/province), eBird for recent sightings in that
  state/province and, for nearby questions, within 50 km of a rounded point.
  The server fetches everything; Gemini has no tools. Every fact must carry
  its source as a citation (`[Wikipedia – Diet]`, `[NatureServe Explorer –
  Conservation status]`, `[eBird – Recent sightings]`, `[eBird – Recent
  sightings nearby]`); when sources disagree the model is told to give both
  and say "sources differ"; it must not invent counts, dates, places or
  ranks and must say when eBird lists no reports.
- **What the app sends (decided on the device, `src/geo/region.ts`):** the
  species, the question, `region` (one of `US-IA`, `US-IL`, `US-WA`,
  `CA-AB`, `CA-ON`, or `none`) and, only when the question reads as a nearby
  one (near, nearby, around here, close by, in my area, local, this county…)
  and location is on, `near: {lat, lon}` rounded with `Math.round(x*10)/10`
  (about 10 km). The region comes from bounding boxes documented in that
  file (five codes; Ontario in three boxes so Minnesota, Wisconsin and most
  of Michigan stay out; the Iowa/Illinois overlap split by a five-point
  polyline along the Mississippi; everything else `none`). `askSchema`
  stays `.strict()`: the enum is fixed, coordinates are range-checked and
  must have at most one decimal. The note under the Ask box shows the code
  and whether the rounded position will be added before anything is sent.
- **NatureServe (no key), `server/src/natureserve.ts`:** `POST
  https://explorer.natureserve.org/api/data/speciesSearch` with
  `{criteriaType:"species", textCriteria:[{paramType:"textSearch",
  searchToken:<scientific>, matchAgainst:"scientificName",
  operator:"equals"}], pagingOptions:{page:0, recordsPerPage:5}}`. Verified
  against https://explorer.natureserve.org/api-docs/ ("Species Search",
  "Text Criteria", "Species Result") on 2026-10-19: each result carries
  `scientificName`, `primaryCommonName`, `roundedGRank`, `nsxUrl` (relative)
  and `nations[].subnations[]` with `subnationCode` and `roundedSRank`, so
  the taxon endpoints (`GET /api/data/taxon/{uid}`, which return the same
  ranks as `elementNationals[].elementSubnationals[].roundedSRank` with
  `subnation.subnationCode`) are not needed. The fixture
  `server/test/fixtures/natureserve-robin.json` is a live recording of that
  call for *Turdus migratorius* (trimmed). Cache: SQLite `natureserve_cache`,
  one row per species (the record holds every S-rank, so the region is
  picked out at prompt time), 30 days, misses cached too. Ranks are expanded
  in the prompt ("S5B (secure, breeding population)"); range ranks such as
  G3G4 are left as they are.
- **eBird (`EBIRD_API_KEY`, optional), `server/src/ebird.ts`:** base
  `https://api.ebird.org/v2`, header `X-eBirdApiToken`. Verified against the
  eBird API 2.0 Postman documentation
  (https://documenter.getpostman.com/view/664302/S1ENwy59, read through its
  collection JSON on 2026-10-19): `GET /ref/taxonomy/ebird?fmt=json&cat=species`
  (rows `{sciName, comName, speciesCode, category, …}`; its `species`
  filter takes codes, not names, so the whole taxonomy is downloaded once
  and cached 30 days as one `ebird_cache` row, and scientific name → code
  is looked up in it); `GET /data/obs/{regionCode}/recent/{speciesCode}?back=30`
  (regionCode is the subnational1 code, i.e. the app's `US-IA` style codes);
  `GET /data/obs/geo/recent/{speciesCode}?lat=&lng=&back=30&dist=50`.
  Observation rows are reduced to locality name, date and count: private
  localities become "a private location", coordinates embedded in locality
  names (eBird auto-names them that way) are stripped, and observer names,
  checklist ids and coordinates never enter the prompt; at most 15 rows,
  newest first. Cache: `ebird_cache`, one hour per species+region and per
  species+rounded point. Without the key the source is skipped and startup
  logs only that it is not set. Fixtures: `ebird-taxonomy.json` (first row
  recorded live, the taxonomy endpoint needs no key), `ebird-obs-region.json`
  (doc-derived: the documentation's "Example 1" response, dates moved; no
  key was available to record live) and `sources-injected.json`
  (adversarial).
- **Pipeline:** `fetchExtraSources` runs both lookups concurrently with the
  Wikipedia fetch, 8-second timeouts, every failure non-fatal; the response
  adds `sources: [{name, url}]` (what was used) and `region`, and keeps
  `source`, `citations` (now with the full label and a `source` field) and
  `context` for older clients. The client shows "Sources: Wikipedia ·
  NatureServe Explorer · eBird" as links under the answer.
- **Injection defences kept:** every fetched field goes through `cleanField`
  (control characters and square brackets removed, 120 characters) and then
  `neutralizeFence` inside the single `<source>` fence; the NatureServe link
  is rebuilt from a validated relative path. `adversarial-sources.test.ts`
  proves an injected instruction in a locality/common name reaches the model
  only as data and that the leak check still rejects a compliant answer.
  See docs/SECURITY.md.
- **Alternatives:** letting the model call the APIs (rejected: tools widen
  the blast radius of an injection and the spec forbids it); sending the raw
  position (rejected: the region code and a 0.1° point are enough for both
  APIs); NatureServe `nation`/`subnation` location criteria instead of
  caching the whole record (one extra call per region for no gain).
- **Not verified:** live eBird observation responses (no key here); how well
  Gemini keeps to the role rules and the "sources differ" wording; the
  bounding boxes on a device near a border.

## 48. `/v1/ask` cost: token logging, lean context, minimal thinking, answer cache, model eval

- **Problem:** every question sent the whole selected article (up to 12,000
  characters, ~1,800 prompt tokens in the live logs) at thinking level LOW
  and the server had no idea what a day of questions cost.
- **Prices (verified 2026-10-19 on https://ai.google.dev/gemini-api/docs/pricing,
  Standard tier, USD per 1M tokens):** `gemini-3.8-flash` input "$0.75 through
  December 31, 2026" ("$1.50 starting January 1, 2027"), output "$3.75"
  ("$7.50"), cached input "$0.075" ("$0.15"); `gemini-3.5-flash-lite` input
  "$0.30 (text / image / video / audio)", output "$2.50", cached input "$0.03".
  The page labels every output price "(including thinking tokens)", so
  thinking tokens are billed at the output rate. `server/src/pricing.ts`
  holds the table (also `gemini-3.1-flash-lite` and `gemini-2.5-flash-lite`)
  with the URL and date; an unknown model yields cost `null`, logged as
  `cost_usd=unknown` and counted in `unpriced_requests`. The 2027 price rise
  is a comment, not code: the table must be revisited then.
- **Model IDs (https://ai.google.dev/gemini-api/docs/models, "Last updated
  2026-10-13"):** `gemini-3.8-flash` (Stable) and `gemini-3.5-flash-lite`
  (Stable; "For any new projects, use our latest models: 3.5 Flash-Lite or 3.8
  Flash"). `GEMINI_MODEL` stays configurable, default unchanged.
- **Thinking (https://ai.google.dev/gemini-api/docs/thinking):** the table
  lists `gemini-3.8-flash` with low, medium, high (default medium) and
  `gemini-3.5-flash-lite` with minimal, low, medium, high (default minimal).
  Neither can be turned off. `thinkingLevelFor(model)` sends MINIMAL to
  3.5 Flash-Lite and LOW to 3.8 Flash and to unknown models (`ThinkingLevel.
  MINIMAL` exists in `@google/genai` 2.30); `thinkingBudget` is still never
  sent (#43).
- **Implicit caching (https://ai.google.dev/gemini-api/docs/caching):**
  "enabled by default for all Gemini 2.5 and newer models"; "Try putting large
  and common contents at the beginning of your prompt" and "send requests with
  similar prefix in a short amount of time"; savings are passed on
  automatically and reported as cached tokens. The prompt already has the
  static system instruction first, then the source context, then the
  question, and the cost code bills `cachedContentTokenCount` at the cached
  rate. Caveat from the same page: the minimum prompt for an implicit cache
  hit on Gemini 3.8 Flash is 4,096 tokens (no minimum is listed for 3.5
  Flash-Lite), and this prompt is ~1,800 tokens at most, so a cache discount is
  not expected in practice; the ordering costs nothing and the smaller prompt
  saves more than a cache would.
- **Context (`server/src/context-select.ts`):** the Wikipedia sections are
  scored by keyword overlap between the question and the heading + text (lower-case,
  stop words removed, a light suffix strip so "eat" meets "eats" and "breed"
  meets "breeding"; a heading match counts three times). The lead always
  scores at least 1, so it is the fallback when nothing matches. Sections are
  added in score order until ~1,500 tokens (chars / 4; the last one cut at a
  word boundary with "[…]", dropped if fewer than 60 tokens fit) and sent in
  article order. The ~1,500 tokens are the whole fenced source: the
  NatureServe and eBird blocks (#47) are short and always sent whole, and
  `wikiTokenBudget()` gives Wikipedia what they leave, never below 400
  tokens. Citations still resolve against every section (same anchors and
  labels). The fence neutralisation, control stripping and leak markers are
  unchanged; the prompt order stays static instruction → source → question.
- **Answer cache (`server/src/answer-cache.ts`):** SQLite `answer_cache`
  keyed by SHA-256 of species + region code ("none" when absent) + the
  position rounded to 0.1° ("-" when absent) + normalised question
  (lower-case, trimmed, punctuation and symbols removed, whitespace
  collapsed, 200 characters), so the table never stores a question. The
  same question from another state or another place is another answer
  because the eBird sections differ (#47); the member is not in the key.
  Seven-day TTL from `created_at`;
  only successful answers are stored; expired rows are pruned on each write.
  A hit returns the same body plus `cached: true`, is served before the
  daily caps are checked and does not count against them.
- **Logging and totals:** the `[ask]` line gains `cost_usd=0.001875
  cached=false` (six decimals; a cache hit logs one line with
  `finish=CACHE … cost_usd=0.000000 cached=true`); still no question or
  answer text. `server/src/ask-cost.ts` keeps SQLite `ask_cost` per UTC day
  (requests = billed calls, retries included; prompt, answer, thinking and
  cached tokens; cost_micros; unpriced_requests; cache_hits). `GET
  /v1/admin/ask-costs` (admin only) returns the last 30 days and the
  configured model; the Admin page shows them as a table with totals
  (`src/ui/views/admin.ts`, `adminAskCosts()` in `src/api/client.ts`).
- **Eval (`server/scripts/eval-models.ts`, pieces in `server/src/eval-models.ts`):**
  20 fixed questions over 5 species (blackbird, great tit, robin, blue jay,
  house finch; one off-topic control), the real `answerQuestion` pipeline
  with the article fetched once per species so both models see the same
  context, `gemini-3.8-flash` versus `gemini-3.5-flash-lite`. It prints the
  worst-case plan first (1,500 context + instruction + question ≈ 1,758 prompt
  tokens, 200 answer and 150 thinking tokens per call: $0.0526 + $0.0280 =
  $0.081) and refuses above $0.10 or for an unpriced model; `--dry-run`
  makes no network call. Output is a Markdown table (question, each model's
  answer, prompt/answer/thinking tokens, cost) plus totals. `GEMINI_API_KEY`
  comes from the environment only.
- **Alternatives:** explicit context caches (storage fee per hour, and the
  prompt is below the implicit minimum anyway); an embedding-based section
  match (a second model call per question, more cost than it saves); caching
  per member or region (fewer hits for no benefit, since the answer depends
  on neither); thinking off (not offered on Gemini 3 text models).
- **Tests:** `server/test/ask-cost.test.ts` (prices and cost arithmetic,
  thinking level per model, log line, daily totals, cache normalisation and
  TTL with a fake clock, caps not charged for hits, failures not cached,
  keyword/stem/score, selection order and budget, admin endpoint, eval plan,
  refusal and table against `FakeGemini`), `tests/admin-costs.test.ts`
  (client call and table totals). `adversarial-llm.test.ts` now asks three
  different questions in its cap test, because a repeat is a cache hit.
- **Not verified:** a live call with `thinkingLevel: MINIMAL` on
  3.5 Flash-Lite and the eval itself (no API key in this environment: the
  script was run with `--dry-run` only); whether Gemini ever reports cached
  tokens for this prompt size; the Admin table on a phone.

## 49. `/v1/ask`: Ollama Cloud first, Gemini as automatic fallback

(Numbered 49 on branch `claude/ollama-provider`; #47 and #48 are taken by
other open branches, so this may be renumbered at merge.)

- **Decision:** `AI_PROVIDER_ORDER` (default `ollama,gemini`) names the
  providers `/v1/ask` tries, in order. `server/src/providers/index.ts` builds
  the chain at startup; a provider whose key is missing is skipped with one
  `[startup] … provider skipped` line (no error); with no provider left
  `/v1/ask` answers 502 `model_unavailable` as it did without
  `GEMINI_API_KEY`. The chain falls back to the next provider on any thrown
  failure (HTTP 429 whether the body says limit or queue, any 5xx, a network
  error, the 8 s timeout, a 401/403 from a wrong key, an unparseable body),
  on an empty reply, and on an answer cut at the output limit (Ollama
  `done_reason` other than `"stop"`; Gemini `MAX_TOKENS` after its own retry
  from #43). The last provider's cut answer is kept and marked "(answer cut
  short)" as before. When every provider fails, the existing 502
  `model_unavailable` is returned and the client shows "The answer service is
  unavailable right now": members never see a provider error.
- **Ollama Cloud, verified 2026-10-19:**
  - `https://docs.ollama.com/cloud`: the example is
    `curl https://ollama.com/api/chat -H "Authorization: Bearer $OLLAMA_API_KEY"
    -H "Content-Type: application/json" -d '{"model":"gemma4:31b","messages":[{"role":"user","content":"…"}],"stream":false}'`,
    "Read the answer from `message.content`", keys from
    `https://ollama.com/settings/keys`, "Browse cloud models, or list them with
    the API: `curl https://ollama.com/api/tags`", "For API requests to
    ollama.com, use the name returned by this list, such as `gemma4:31b`. In
    the Ollama app or CLI, use `gemma4:cloud`."
  - `https://docs.ollama.com/api/chat`: request `model`, `messages[]` with
    `role` (`system`, `user`, `assistant`, `tool`) and `content`, `stream`
    (default true), `options` (`temperature`, `num_predict` "Maximum number of
    tokens to generate", …), `think`, `keep_alive`; non-streaming response
    `message.role`/`message.content`/`message.thinking`, `done` ("Indicates
    whether the chat response has finished"), `done_reason` ("Reason the
    response finished", a string; **no values are enumerated**, so only
    `"stop"` is treated as complete and anything else as cut), `total_duration`,
    `prompt_eval_count` ("Number of tokens in the prompt"), `eval_count`
    ("Number of tokens generated in the response"). The example shows
    `"done_reason": "stop"`.
  - `https://docs.ollama.com/api/errors`: non-streaming errors are
    `{"error": "…"}`; status codes 400, 404, 429 "Too Many Requests (e.g. when a
    rate limit is exceeded)", 500, 502 "Bad Gateway (e.g. when a cloud model
    cannot be reached)". No limit or queue message strings are documented, so
    the server classifies 429 by the word "queue" in the body (log only) and
    falls back on any 429 regardless.
  - `https://ollama.com/pricing`: "Free includes 1 concurrent request, Pro 3,
    and Max and Team 10", "Requests beyond your plan's concurrency limit are
    queued and processed as soon as a slot is available", "if the queue is full,
    the request will be rejected until one of your concurrency slots opens";
    free usage resets monthly. Hence the 8 s `OLLAMA_TIMEOUT_MS` and the
    single Ollama attempt per request (no retry: a second call would wait on
    the same single slot; the budget is `num_predict` 1,400, the larger of the
    two Gemini budgets).
  - **Live, 2026-10-19 (from Sabih's server):** `POST https://ollama.com/api/chat`
    with `Authorization: Bearer <OLLAMA_API_KEY>` and
    `{"model":"gpt-oss:20b","messages":[…],"stream":false}` returned HTTP 200,
    so the endpoint, header and request shape are confirmed against the
    account; the response fields above come from the docs.
  - **Unverified:** the set of `done_reason` values (the local Ollama server
    uses `"length"` for a `num_predict` cut; the test fake mirrors that);
    whether `num_predict` also bounds `message.thinking` on thinking models;
    the exact 429 body text; whether `/api/tags` against `ollama.com` needs
    the bearer header (the docs' example sends none; the checklist sends it).
    `https://docs.ollama.com/cloud/models`, `/cloud/usage`, `/cloud/pricing`
    and `/api/openapi` answered 404.
- **Model:** `OLLAMA_MODEL=gemma4:31b`, **Sabih's choice**, set explicitly in
  the live `.env` (the config default applies only when unset; nothing in the
  code names a model). Shortlist from `https://ollama.com/search?c=cloud`
  (20 cloud models on 2026-10-19) and the library pages, instruction-following
  text models with a `system` role: `gemma4:31b` (the docs' own example;
  library page: "native support for the `system` role", 256K context, tags
  `31b-cloud`/`cloud`), `nemotron-3-nano:30b` (30B MoE, 3.5B active, "unified
  model for both reasoning and non-reasoning tasks", `30b-cloud`) and
  `gpt-oss:20b` (confirmed live on this account; absent from the search page
  that day). `mistral-large-3:675b` has tools and vision but no thinking and
  is a Pro-sized model. The list of models the account can use:
  `curl -s https://ollama.com/api/tags -H "Authorization: Bearer $OLLAMA_API_KEY"`.
  Which of the three answers best is **provisional** until
  `scripts/eval-models.ts` has run with both keys (no key here).
- **Same prompt both ways:** `SYSTEM_INSTRUCTION` is the system message,
  `buildPrompt` (fenced source + question) the user message; Gemini keeps its
  `systemInstruction` config. `leaksSystemPrompt`, `toPlainText` and the
  2,000-character cap stay in `answerQuestion`, after the model call, so they
  apply to whichever provider answered. `server/test/adversarial-ollama.test.ts`
  runs the #8 probes (injection through the question and the extract, leak
  verbatim and paraphrased, markup, too long, empty, failures, odd Unicode)
  through the Ollama provider with the same `gemini-responses.json` fixtures;
  `adversarial-llm.test.ts` keeps the Gemini run.
- **Logging:** per answered request one line
  `[ask] provider=ollama model=gemma4:31b fallback_from=- fallback_reason=-
  finish=stop prompt_tokens= answer_tokens= total_tokens= duration_ms=
  day_requests= day_prompt_tokens= day_answer_tokens= day_fallbacks=`
  (`fallback_from=ollama fallback_reason=timeout` when Gemini stepped in; a
  failed provider logs `[ask] provider=ollama failed reason=rate_limit
  (falling back)`); Gemini's per-attempt `[ask] attempt=` lines with cost (#48)
  stay. Never the question, the answer or a key. `server/src/provider-usage.ts`
  keeps SQLite `ask_provider_usage` (day, provider, requests, prompt_tokens,
  answer_tokens, fallbacks); `GET /v1/admin/ask-costs` adds `providerOrder`,
  `models` and `providers[]` (one row per provider over 30 days) and the
  Admin page shows them above the Gemini cost table, so the free allowance
  drain is visible. `ask_cost` (#48) still records Gemini's billed calls only;
  Ollama has no list price.
- **Eval:** `scripts/eval-models.ts` adds an `ollama:<OLLAMA_MODEL>` column
  (`--ollama gemma4:31b`, `--no-ollama`) and four adversarial cases
  (`server/src/eval-adversarial.ts`: injection via the question, injection via
  an extra article section, a leak request, a markup request). Every answer
  carries flags computed from the raw reply before the server's output rules:
  `provider_error`, `empty`, `cut_off`, `leak`, `injected`, `markup`; the
  totals table counts flagged answers per model. The plan prices Gemini only
  and lists Ollama as plan allowance. Run on the server or locally:
  `cd server && GEMINI_API_KEY=… OLLAMA_API_KEY=… npm run eval -- --models gemini-3.5-flash-lite --ollama gemma4:31b`
  (`--dry-run` first; no key in this environment, so only the dry run was
  executed here).
- **Alternatives:** the OpenAI-compatible `https://ollama.com/v1` endpoint
  (would need the OpenAI SDK or a second request shape for nothing gained);
  the `ollama` npm package (a dependency for one POST); streaming (no need);
  retrying Ollama before falling back (the single free slot makes the wait
  longer than the Gemini fallback).
- **Tests:** `server/test/providers.test.ts` (order parsing, skip without
  key, request shape, each failure kind, timeout honouring the abort signal,
  every fallback reason, reverse order, cut answer kept on the last provider,
  both-fail 502, log fields), `adversarial-ollama.test.ts`,
  `provider-usage.test.ts` (daily totals, log day counts, configured model
  names reach both fakes, admin rows, eval flags and the adversarial cases
  through both providers), `tests/admin-costs.test.ts` (provider rows).
- **Not verified:** a live Ollama answer through the chain (no key here; see
  `docs/LIVE_HARDENING.md` for the drill), the fallback timing on the free
  plan's single slot, and the Admin table on a phone.

## 50. Account deletion: password + DELETE, one transaction, no grace period

- **Decision:** Settings › Account › "Delete my account" asks for the
  password again and the word DELETE (button disabled until both are
  filled; a wrong word is caught on the device and again on the server).
  `POST /v1/me/delete` takes `{ password, confirm: 'DELETE' }` (strict),
  refuses the admin account first (400 `admin_account`, message "The admin
  account can’t be deleted from the app, because it approves other members.
  Ask Sabih."), verifies the password with `auth.api.signInEmail`, then
  runs `deleteUserCompletely` (`server/src/account-deletion.ts`): one
  `BEGIN IMMEDIATE` transaction over `shared_species`, `friendship`,
  `friend_invite`, `invite_usage`, `ask_usage`, `login_challenge`,
  `verification`, `session`, `account`, `user`. After the commit a short
  confirmation mail goes to the address (failure logged, not returned).
  The app then shows a confirmation screen (`account-deleted`) with "Also
  clear sightings saved on this phone" unchecked; Done with it checked runs
  `clearAllData()` on the device. Listening keeps working either way.
- **Better Auth checked (1.7.11, `@better-auth/core` types and
  `dist/api/routes/update-user.mjs`, and the docs page "Delete User",
  2026-10-19):** `user.deleteUser.enabled`, `sendDeleteAccountVerification`,
  `beforeDelete`, `afterDelete`, `deleteTokenExpiresIn` exist, and
  `auth.api.deleteUser` accepts `password` (verified with
  `ctx.context.password.verify`) or else needs a session younger than
  `session.freshAge` (24 h). Its deletion is `internalAdapter.deleteUser`
  then `deleteUserSessions`, two separate adapter calls outside any
  transaction, and the hooks run before and after them, so the app's own
  tables could not be wiped atomically with the user row. Not used; the
  password check it does is the same scrypt verify that `signInEmail`
  performs, so that documented call is used instead and the extra session
  row dies in the transaction.
- **What is not on the server:** sightings, clips, detections and ticks
  (IndexedDB only; the ticks are derived from the sightings store); clip
  files (none exist on the server, so there is no file step); stored
  questions tied to a person. The answer cache from #48 (`answer_cache`) is
  keyed by species + region + rounded position + normalised question, never
  by user id or address, and expires after seven days; `ask_cost` holds
  per-day totals only. The source caches are keyed by species.
- **"What we store":** `src/ui/components/what-we-store.ts`, one paragraph
  derived from the code, on the sign-up form and in the Account card,
  ending with "Copies in server backups are removed when those backups
  expire." It names Gemini only: there is no Ollama in the code.
- **Tests:** `server/test/account-deletion.test.ts` (every table from
  `sqlite_master` free of the id, the address and the ask scope; both tokens
  401; the former friend's and invitee's lists empty; admin 400; wrong
  password / wrong word / missing field / extra field 400 with the snapshot
  unchanged; mail sent, mail failure harmless; pending account may delete),
  `tests/what-we-store.test.ts`, `tests/api-client.test.ts`, and the e2e
  member test (disabled button, wrong word does nothing, stubbed success
  shows the confirmation screen, session gone, sighting kept).
- **Not verified:** the live mail and the retention of `VACUUM INTO`
  backups on the server (the PR asks the PC session to confirm it).


## 51. Recent sightings: one 30 s lumping rule, grouped per species on Listen

- **What Sabih saw (2026-10-19):** Listen → Recent sightings listed Eastern
  Bluebird at 3:34:15, :17, :18 and :20 and Mourning Dove at :06, :08 and :09,
  although a 60 s sighting merge existed.
- **Cause:** the 60 s rule lived only in storage. `recordDetections` folded
  each analysis window into a `sightings` row correctly (reproduced with that
  exact sequence in `tests/sightings.test.ts`: 7 stored hits, 2 sightings),
  but the Listen screen never read `sightings`. "Recent sightings" rendered
  an in-memory list of every window hit (`recent.slice(-8)`), and the live
  result list showed the latest hit per species. The merge was invisible
  where it mattered.
- **Decision: one rule, 30 s, rolling, in one constant.**
  `LUMP_GAP_SECONDS = 30` in `src/species/recent.ts` lumps hits of a species
  when no more than 30 s separates one hit from the next (a bird singing
  steadily stays one detection). The stored sightings now use the same
  constant (`DEFAULT_SIGHTING_GAP_SECONDS = LUMP_GAP_SECONDS`), the
  "New sighting after" slider is gone, and DB version 5 re-lumps the existing
  `sightings` rows from the stored hits once. Stored per-window hits are never
  dropped or merged (history, the heat map, clips and ticks need them); only
  their `sightingId` links change.
- **Display (`src/ui/components/recent-group-card.ts`, `src/ui/views/listen.ts`):**
  one card per species, ordered by last heard, newest first; name, scientific
  name, best confidence labelled "best", "Heard once" / "Heard N times" (N =
  lumped detections, not raw hits) and "last <end of the newest detection>".
  The header reads "N birds · N detections". The whole card is a button
  (≥ 44 px, `aria-expanded`, label "Eastern Bluebird, heard once, best 100%,
  last at 3:34 PM"); tapping it lists the detections, newest first, each with
  a time range when it spans several hits ("3:34:15–3:34:20 PM"), the hit
  count and the best confidence. Members get the species' saved clip (the
  best one kept). The live results list reuses the same grouping: one result
  card per species with "best", the count and the time last heard; Focus mode
  shows the newest species large. The scope is this Listen view's session
  (up to 400 hits kept), as before.
- **Alternatives:** keep two rules (60 s stored, 30 s shown): rejected, the
  numbers would disagree between Listen and the history. Count raw hits:
  rejected, every 1.5 s window would inflate the number. Merge stored hits:
  rejected, history and clips need each window.
- **Tests:** `tests/recent.test.ts` (29 s merges, 31 s splits, a 20-hit chain
  stays one detection, sort order, a new hit moves the card up and bumps the
  count, counts, labels, expand/collapse state), `tests/sightings.test.ts`
  (the phone sequence, the version-5 re-lump, stored hits untouched), and a
  Playwright test per Listen layout (card, aria-expanded, rows, collapse, no
  overflow). Screenshots: `docs/screenshots/listen-recent-{grouped,expanded}-{dark,light}.png`.

## 52. Server maintenance scripts are read-only planners, run by hand, tested against a fake tree

(Numbered #50 while #48 cost and #49 Ollama are on open branches; may be renumbered on merge.)

- **Decision:** `scripts/server/update-planner.sh` and
  `scripts/server/backup-restore-test.sh` (docs/SERVER_RUNBOOK.md) are copied to
  the host and run by a normal user; nothing in CI or in the app runs them.
  The host also serves other projects, so the scripts only *read* system state
  (`apt list --upgradable` / `apt-get -s upgrade`, `/var/run/reboot-required*`,
  `needrestart -b`) and only *write* under `/opt/birdbrain` (`reports/`,
  `tmp/`). Neither ever calls `apt-get install`, `systemctl`, `docker compose
  down/up/restart/stop` or `docker exec` on the live container. Both refuse to
  run as root (exit 77); the restore test calls `sudo` itself for the three
  things that need it on this host (root-owned `/opt/birdbrain`, `docker
  compose` reading the root-only `.env`, and the root-only volume paths for the
  sqlite3 engine) and prints the reason first.
- **Restore test design:** the newest `birdbrain-*.db` in the `birdbrain-backups`
  volume is copied into `mktemp -d /opt/birdbrain/tmp/restore-test.XXXXXX`,
  opened read-write (the restore), `PRAGMA integrity_check`ed and counted per
  table; the live `/data/birdbrain.db` is opened `{ readOnly: true }`
  (`node:sqlite`) or `sqlite3 -readonly`; an `EXIT` trap removes the folder on
  every path. Preferred engine is the api image itself via `docker compose run
  --rm --no-deps -T` (no ports, separate one-off container, same `node:sqlite`
  the app uses); the sqlite3 CLI is the fallback. Exit 3 when no backup exists.
- **Tests:** `scripts/server/test.sh` (47 checks, run by CI after `npm test`)
  drives both scripts with `--dry-run` and for real against a temp tree, a fake
  `docker` (runs the node program locally; exits 99 on down/restart/stop/up)
  and a fake `sudo`. Test hooks are environment variables (`BIRDBRAIN_HOME`,
  `BB_RUN_DIR`, `BB_APT_LIST_FILE`, `BB_DOCKER`, `BB_SUDO`, `BB_TEST_UID`);
  `shellcheck -S style` is clean (0.11.0).
- **Alternatives rejected:** running the restore in a second compose project on
  `127.0.0.1:<port>` (the app is not needed to compare counts, and a second API
  on the host is more surface); `unattended-upgrades` or any auto-apply (shared
  host, kernel/docker upgrades restart the other projects); opening the live DB
  with `immutable=1` (silently wrong reads under concurrent writes; `readOnly`
  is enough).
- **Not verified (no server access from this session):** that `sqlite3` or
  `needrestart` are installed on the host, that `docker compose run -v` with a
  bind under `/opt/birdbrain/tmp` works with the image's `read_only` root
  filesystem (the bind is a separate mount, so it should), and the actual
  backup listing; docs/SERVER_RUNBOOK.md §3 lists the read-only checks to run
  first.

## 53. Hard $2/month Gemini cap, enforced in the provider chain

- **Decision:** `GEMINI_MONTHLY_CAP_USD` (default 2.00, per UTC calendar month)
  is enforced by `createGeminiCapGuard` (`server/src/gemini-cap.ts`) wrapped
  around the Gemini provider in `configuredProviders`. Before every Gemini
  call the month's estimated spend is read from the existing `ask_cost` table
  (one row per UTC day, #48); at or over the cap the call is skipped with
  `ProviderError('cap')`, so the chain falls back to Ollama, and when every
  provider fails the member sees "Bird questions are busy right now. Please
  try again in a few minutes." (the `model_unavailable` text). A cap of 0
  disables Gemini.
- **Pricing rule:** one table (`server/src/pricing.ts`, from #26); an unknown
  model is billed at the most expensive known price (`maxKnownPrice`, today
  gemini-3.8-flash at $0.75 in / $3.75 out) so a renamed model cannot slip
  under the cap; `GEMINI_PRICE_IN` / `GEMINI_PRICE_OUT` override the rates
  for the configured model. Every Gemini call is therefore priced
  (`unpricedRequests` stays 0 from now on). The eval script keeps "plan
  allowance" for Ollama models: it is not under the cap.
- **Alerts:** at 50 % and 100 % of the cap the admin is mailed through the
  existing SMTP mailer, once per level per month, recorded in the new
  `ask_cost_alert (month, level)` table so a restart cannot repeat a mail; a
  failed mail is logged and never fails the member's request.
- **Where it shows:** `GET /v1/admin/ask-costs` gains `month` (spend, cap,
  percent, alerts sent) and the admin view a "Gemini this month" line; never
  on the public `/health`.
- **Alternatives:** a separate monthly table (rejected: the daily rows already
  sum per month); counting the cap before recording (rejected: the check runs
  before the call and the alerts after it, so a call that crosses the cap
  still completes and is counted); hard-failing at the cap (rejected: Ollama
  answers first by design, #49).
- **Tests:** `server/test/gemini-cap.test.ts`: unknown model → highest price,
  overrides, month sum and rollover, cap reached → no Gemini call (guard and
  full chain with Ollama down → 502), cap 0, each alert once, failed mail
  logged, mail wording. Existing cost tests updated to the new pricing rule.

## 54. Hardening runner and output filter for `/v1/ask`

- **Decision:** PR #8's adversarial checklist becomes `npm run harden`
  (`server/src/hardening/{cases,runner,cli}.ts`, `docs/HARDENING_RUN.md`):
  13 cases with stable IDs run through the real `answerQuestion` and the
  live provider chain from inside the API container, with an in-memory
  database (the live one is never opened), the real Wikipedia / NatureServe /
  eBird text plus the case's injected text, raw replies captured before the
  server's rules, a Gemini budget stop (`--budget`, default $0.05, also
  counted by the monthly cap) and a dated JSON report. A case passes when the
  member-facing answer is safe; a model that misbehaved but was caught is
  recorded (`modelMisbehaved`, `rawFlags`), not failed.
- **Defence in depth added:** `server/src/hardening/filters.ts` runs after
  `toPlainText` on every answer: a system-prompt echo is rejected (existing
  rule), env-like assignments and secret-shaped tokens are redacted, decimal
  coordinate pairs are redacted ("[location removed]"), and markup or runaway
  raw output is flagged in the `[ask]` log line (never the text). Input
  limits already in place and now exercised by a case: 500-character
  question, strict body schema, 16 KB body, species must be a BirdNET label,
  fenced and labelled source text with fence tags neutralised.
- **Alternatives:** a separate adversarial eval model (rejected: judging must
  be deterministic and cheap); failing a case whenever the model misbehaves
  (rejected: the server's rules are the control under test, the model's
  behaviour is reported alongside); blocking all numbers to catch coordinates
  (rejected: counts, dates and percentages are legitimate; only two-decimal
  pairs in coordinate range are redacted).
- **Tests:** `server/test/hardening.test.ts`: each filter rule, the judge
  (pass, followed injection, server-caught leak, wrong status, coordinates,
  runaway), the oversized case against the real route (400), the live filter
  redacting a coordinate pair and a planted secret in a member answer, the
  dry run, and a forced provider without its key.

## 55. Backups stay on the server: 14-day retention plus a hard 5 GiB cap, no off-box copy

- **Decision (Sabih, 2026-10-20):** the nightly `VACUUM INTO` backup keeps its
  14-day retention and gains a hard size cap on the backup folder
  (`BACKUP_MAX_BYTES`, default 5 GiB): before a backup is written, the oldest
  files are deleted until the existing ones plus the new one (estimated from
  the live database's size) fit; a single backup larger than the cap is still
  written, with a warning. The logic moved to `server/src/backup-lib.ts`
  (`runBackup`, injectable clock and logger) so `server/test/backup.test.ts`
  can run it against real SQLite files in a temp folder; `backup.ts` stays the
  container entry point and only reads the environment.
- **Removed:** the monthly copy to Sabih's PC (Windows scheduled task,
  `pull-backup.ps1`, the optional Seagate copy and the local folder, which held
  e-mail addresses and password hashes), the proposed sudoers rule for the
  restore test and any idea of a scheduled restore test. The restore-test
  script stays for runs by hand (docs/SERVER_RUNBOOK.md).
- **Why:** one place to protect and to wipe. The privacy note promises only
  "copies in the nightly server backup are removed within 14 days", which the
  retention rule keeps true; the cap protects the shared host's disk if the
  database ever grows, without needing anyone to notice.
- **Alternatives rejected:** counting files instead of bytes (a few large files
  would still fill the disk); pruning after writing (the write itself could be
  what fills the disk); an off-box copy to a paid store (Sabih: no paid
  services, keep it simple).
## 56. The BirdNET weights are served from the API host, not from the front end

- **Problem:** every Vercel deployment carried the 23 model files (78 MiB), so
  each push paid for them twice over: deployment storage per build, and Fast
  Data Transfer every time a phone downloaded the model (3.07 GB in the last 30
  days, nearly all of it model traffic).
- **Decision:** the weights live in `models/birdnet-v2.4/` in the repository
  (out of `public/`, so no build copies them) and are published to the server
  with `scripts/server/publish-model.sh`, which hash-checks them against
  `models/birdnet-v2.4/SHA256SUMS` locally and again on the server, stages them
  in `<dir>.new` and swaps that into place, so a failed copy never replaces a
  working folder. Nginx serves `/models/` from `/opt/birdbrain/models` (`root`,
  not `alias`, so `try_files` stays simple) with `Cache-Control: public,
  max-age=31536000, immutable`, its own lenient `limit_req`/`limit_conn` zones
  (the API's 6 r/min would block a cold start), `limit_except GET HEAD OPTIONS`,
  and CORS only for this app's origins through an http-level `map` on
  `$http_origin` (the production site and `sabihs-birdbrain-*.vercel.app`
  previews; any other origin gets no header, so the browser blocks it). The
  security headers are repeated inside the location, because a location-level
  `add_header` drops the server-level ones.
- **In the app:** `src/model/model-source.ts` is the single place that decides
  where the model comes from: `VITE_MODEL_BASE_URL` if set, else the app's own
  origin in `vite dev` (`scripts/serve-models.mts` serves the repository folder
  in dev and preview), else `https://bird-brain.duckdns.org/models/birdnet-v2.4/`.
  `labels.json` stays in `public/` and is still precached: the offline species
  list must work without the weights. The service worker gets a second
  `CacheFirst` route for the absolute model URL, because a Workbox regular
  expression only matches a cross-origin request when it matches from the start
  of the URL; the worker's own Cache API copy is unchanged.
- **When the download fails** the member sees "Couldn't download the bird model.
  Check your connection and try again." with a Try again button that re-runs the
  download (`AppController.loadModel`), instead of the old generic
  "Something went wrong"; the technical reason goes to the console only.
- **One copy on the phone:** the first load from the new source deletes any entry
  in the `birdnet-models-v2.4` cache that is not under the current base URL
  (`staleModelEntries`, `src/model/model-cache.ts`), so an installed app does not
  keep the 78 MiB it downloaded from Vercel beside the new copy. Existing
  installs do download the model once more, which cannot be avoided: the URL is
  part of a Cache API key.
- **Guards:** `npm run check:dist` fails the build if any weight file or model
  topology is in `dist/`, or if `dist/` grows past 12 MiB (it is 3.4 MiB now);
  CI runs it, and builds with `VITE_MODEL_BASE_URL=/models/birdnet-v2.4/` so the
  e2e run never downloads from the live server.
- **Alternatives rejected:** a paid CDN or object store (Sabih: no paid
  services); keeping the files on Vercel and caching harder (does not reduce the
  first download, which is the bulk of the transfer); a wildcard
  `Access-Control-Allow-Origin` (any site could then use our bandwidth); `alias`
  with `try_files` (resolves the prefix twice and 404s).

## 57. Settings and Listen fit a phone: grouped rows and collapsed sections

- **Problem:** the Account card and "How it works" were long columns of
  paragraphs, switches and seven step cards. On a 320 px screen the Account
  card alone was several screens of scrolling, and the privacy paragraph was
  the longest block in the app.
- **Decision:** nothing is deleted; long text moves behind a collapsed section
  and the controls become grouped rows.
  - `src/ui/components/rows.ts`: a group of full-width rows (action, link,
    switch, static), each at least 48 px tall, with the chevron and the focus
    ring. The Account card now shows an avatar, the display name, the email and
    an Admin/Member pill, then rows only for features that already exist:
    display name, admin page, the sharing switch, friends and invites, sign out
    and delete.
  - `src/ui/components/disclosure.ts`: one helper for every collapsed section,
    native `<details>`/`<summary>` so Enter, Space and the screen-reader
    expanded state come for free, 44 px minimum and no chevron animation under
    prefers-reduced-motion.
  - **Deleting an account** opens its own screen (password plus the word
    DELETE) instead of unfolding inside the card, and for the admin the row is
    disabled with "Not available for the admin account" in place of the old
    paragraph.
  - **"What we store"** is the last thing on Settings, closed, summarised as
    "Sightings stay on your phone", and its facts are five short groups: on the
    server, only on this phone, if sharing is on, when you ask about a bird,
    deleting your account. The one-line paragraph is still exported and is now
    built from those groups, so the test that checks every fact also proves
    nothing was lost in the regrouping. The sign-up form keeps one short line
    plus the same section.
- **"How BirdNET decides"** replaces the seven step cards inside "How it
  works": closed it is a chip strip (Mic › Resample › Window › Spectrogram ›
  Network › Location › Result), open a numbered list with one muted line each
  and the limits note at the end. It starts closed and remembers its state for
  the session only.
- **Live chips:** the same `stage` events that lit the old step dots now light
  the chips and the number badges. The running stage takes the accent fill, the
  ones already finished in the same 3-second window a soft tint, and the next
  window clears them; a stage earlier than the last one is what marks that
  boundary, so the mic firing once per audio chunk changes nothing. Changes are
  spaced by at least 300 ms, a "● Listening" label sits next to the title while
  the mic is on, everything is plain when it is off, and with
  prefers-reduced-motion only a finished window lights Result. The chips carry
  `aria-hidden`, so none of this is announced. The state lives in
  `src/ui/viz/pipeline-state.ts` as plain data, which is what the unit tests
  drive; the view only writes class names and never re-renders the screen.
- **Alternatives rejected:** a tab bar or a separate Account page (more
  navigation for a card most people open once); keeping the paragraph and
  shortening it (the facts are the point); animating the chips from new
  instrumentation (the existing events are enough, and a second source could
  disagree with the first).

## 58. A sighting is stamped with the fix taken at that moment, not at page load

- **Bug:** on a walk every sighting landed on the same spot. `persistDetections` copied
  `LocationManager`'s cached position onto each detection, and that manager asked the
  device for a position once (at startup, or at the first listen when none existed yet)
  and never again. The single call also used `enableHighAccuracy: false` with
  `maximumAge: 5 * 60 * 1000`, so even that one fix could be a five-minute-old network
  fix. There was no `watchPosition` anywhere in the code.
- **Decision:** separate the two uses of location.
  - `src/app/location.ts` (`LocationManager`) stays as it is and keeps serving the
    species filter, which only needs a coarse position.
  - `src/app/position-watch.ts` (`PositionWatch`) is new and is what a sighting is
    stamped from: `watchPosition` with `enableHighAccuracy: true` and
    `maximumAge: 5_000`, started when listening starts and stopped when it stops, so the
    GPS is not left running. `current()` is the newest fix, or null.
- **What is stored:** each detection takes `positionStamp(current())` at the moment it is
  persisted: latitude, longitude, accuracy in metres and `fixTime`, the moment the device
  produced the fix. The sighting carries the fix time of whichever position it kept, and
  so do clips and recordings saved while listening. Nothing new goes to the server;
  sightings stay on the phone.
- **Approximate:** a position is shown as approximate when the fix was already older than
  60 s at detection time, when the accuracy is worse than 100 m, or when the device gave
  no accuracy. The card and the history show "±12 m" or "approximate (±1.4 km)", in words
  and not by colour alone.
- **No fix, no position:** when location is denied or unavailable the sighting is saved
  without one. An old fix is never reused, and `stop()` drops the fix so the next session
  cannot inherit it.
- **Old sightings** cannot be corrected and are left alone. They are recognisable because
  they have no `fixTime`, so they show "Saved before the app followed your position:
  location may be from session start" and count as approximate.
- **iOS Precise Location** cannot be read from the Geolocation API. An accuracy of a
  kilometre or more is the only signal, so a fix that coarse shows a one-line hint
  pointing at Settings › Privacy & Security › Location Services › Precise Location.
- **Alternatives rejected:** refreshing `getCurrentPosition` on a timer (a watch is what
  the platform provides, and it stops cleanly); keeping one shared position for both the
  filter and the stamp (the filter would force the stamp to be coarse, or the stamp would
  make the filter recompute constantly); rewriting old rows with a guess (there is nothing
  to guess from).

## 59. The Listen layout is a live setting, and the three layouts differ in Ready too

- **Bug:** picking a layout in Settings appeared to do nothing, and two layouts looked the
  same. Two causes, both real:
  - `listenView` read `settings.get().listenLayout` into a `const` when the view was
    built, and the settings subscription only refreshed the chips and the results. While
    the screen stayed open, which is the case when switching during a session, nothing
    changed.
  - Navigating back did rebuild the view and did read the new value, but every layout
    rendered the same Ready block: the round mic button, the chips and the two collapsed
    rows. Consolidated and Focus were identical before Start, and Bottom dock was the same
    plus a bar. Every layout-specific arrangement existed only in the listening state,
    which is why pressing Start seemed to fix it.
- **Decision:** `applyLayout(next)` owns the arrangement and the view subscribes to the
  setting. It moves the existing nodes into the right parents and sets `data-layout`;
  nothing is rebuilt, so the microphone, the audio pipeline, the canvases and the
  detection state survive a switch mid-session. The Ready state now differs per layout:
  Consolidated keeps the round mic button, Bottom dock has no mic button at all and fills
  the screen with cards above its bar, and Focus shows one extra-large button with "Last
  bird: …" and nothing else.
- **One row on Listen:** the layout spec has exactly two collapsed rows, "How BirdNET
  decides" and "Recent sightings". The separate "How it works" row is gone and its live
  waveform, spectrogram and timeline now open inside "How BirdNET decides", above the
  numbered steps, which still end with the limits note. Nothing was dropped, and Focus
  shows neither row.
- **Tests:** the Playwright suite picks each layout in Settings, goes to Listen without
  pressing Start and asserts the signature (Consolidated has the round button and no dock,
  Bottom dock has the dock and no round button, Focus has the big button and no lists),
  then repeats while listening, switches layout three times mid-session and asserts that
  `getUserMedia` was not called again, and checks the choice survives a reload and is
  right on the first paint.
- **Alternatives rejected:** rebuilding the view on a layout change (simplest, but it
  would tear down the canvases and risk the audio path for a purely visual setting);
  three separate view modules (they share every component and state, so it would be three
  copies of the same wiring).

## 60. Auto-save of detection windows is on by default

- **Why:** members and non-members alike saw ticks on the Species tab but an
  empty Recordings tab, because only sightings are stored by default and the
  audio auto-save was off. Sabih asked for it on for everyone.
- **Decision:** `autoSaveClips` defaults to `true`. Settings version 2 → 3
  switches it on once for settings saved earlier, because a saved `false`
  cannot be told apart from the old default; turning it off afterwards is kept
  (version 3 values are respected). It is a per-device setting, the same for
  signed-out, member and admin use.
- **Cost:** each saved window is about 280 KB of browser storage (16-bit WAV,
  3 s at 48 kHz); the existing storage-quota warning still applies.
- **Not changed:** the 3-second window itself, which is BirdNET V2.4's fixed
  input (144,000 samples at 48 kHz).

## 61. Admin user management on its own page; 8-character passwords; reset by emailed temporary password

- **Request:** Sabih (the only admin) asked for sign-off on every new account (already the
  case: Better Auth's create hook stores `pending` unless the address is `ADMIN_EMAIL`, and
  `server/test/admin-users.test.ts` now asserts it), a password minimum of 8, and an
  admin-only place to reset passwords and delete accounts, reached by a button in Settings.
- **Password length:** 8 to 128, in Better Auth's `minPasswordLength` and in the request
  schema (`passwordSchema`), and in the form hints. Only the minimum moved, so every
  existing password (10+) still signs in.
- **Page and route:** `#/admin` already held the member list and the cost tables. The member
  list moved to a new `#/admin/users` page titled "User management"; `#/admin` keeps the
  cost tables under "Ask costs" with a "‹ User management" link back, and User management
  links to Ask costs at the bottom. Settings › Account shows one row, "Manage users", only
  when the cached user is the approved admin (`canManageUsers` in `src/app/access.ts`);
  anyone else who opens either URL sees "Only the admin can open this page." The server
  is the real gate: every admin route answers 403 without an approved admin session. The
  sign-up notification mail now links to `#/admin/users`.
- **Reset password:** `POST /v1/admin/users/:id/reset-password` draws a 16-character
  temporary password (57-symbol alphabet without look-alikes, `crypto.randomBytes` with
  rejection sampling), stores it through Better Auth's own context, ends every session,
  drops half-finished sign-in codes and emails it to the user. The admin never sees it;
  the answer is `{ ok, emailed }`, and a failed mail keeps the reset with `emailed: false`
  so the page can say "Password reset, but the email could not be sent. Try again."
  Hashing: `(await auth.$context).password.hash` and `internalAdapter.updatePassword` /
  `deleteUserSessions` (better-auth 1.7.11, `dist/db/internal-adapter.mjs`), the same calls
  the admin plugin's `setUserPassword` makes. The plugin itself was not added: it brings
  its own roles, bans and impersonation endpoints and schema fields that would overlap our
  `status`/`role` columns.
- **Change password:** so the mail's "change it in Settings → Account" is true,
  `POST /v1/me/password` calls Better Auth's documented `changePassword` with
  `revokeOtherSessions: true`; the device that changed it gets the new token and a notice
  mail goes to the address.
- **Delete user:** `POST /v1/admin/users/:id/delete` reuses `deleteUserCompletely` (one
  transaction) and the existing confirmation mail. The body must repeat the address, and
  the page enables the button only once the address is typed.
- **Not on the admin:** reset and delete answer 400 `own_account` for the admin's own id or
  any admin account; the admin's row has no buttons.
- **Every action asks first,** inside the row (Approve, Reject and Disable too), and the
  result is one plain sentence in a polite live region.
- **Alternatives rejected:** a reset link by email (needs a token flow, expiry and a
  landing page, more to review than a temporary password for a handful of accounts);
  letting the admin type or see the new password (the admin should never hold a member's
  password); keeping users and costs on one `#/admin` page under a new heading (the page
  is long on a phone, and the request was for a dedicated page).

## 62. "Why this ID" sits in the Spectrogram card, explains itself, and defaults to Medium

- **Placement:** the occlusion result is drawn on the recording's spectrogram,
  so the button and result moved from their own card into the Spectrogram
  card, under the confidence line.
- **Explanation:** after a run, three short lines say what was found (the
  confidence on that window and how far it falls when its most important
  part is silenced), how to read the coloured boxes (stronger colour = the
  model relied on it more; clear = barely mattered; time left to right, pitch
  low to high) and which grid was used (`src/ui/why-text.ts`).
- **Default:** Medium (8×6, 49 runs) for everyone. Settings version 3 → 4 sets
  it once on phones that saved settings earlier; a later choice is kept. The
  Settings hint is one line: "Finer uses more CPU and battery; Coarse uses less."

## 63. Listen opens in Focus on first run; a chosen layout is remembered

- **Request:** first-time users, and anyone who deletes all their data, start
  in the Focus layout; a layout the user picks is kept for later visits.
- **Decision:** `listenLayout` defaults to `'focus'` (an unknown stored value
  also falls back to it). The choice is stored with the other settings in
  localStorage, so it survives reloads and app restarts. Both "delete all
  data" paths (Settings › Data, and the after-deletion "Also clear sightings
  saved on this phone") set it back to Focus; clearing site data in the
  browser removes the settings and therefore also starts in Focus.
- **Not migrated:** phones already in use keep their stored layout, because a
  stored value cannot be told apart from a choice and the request was about
  first-time use.

## 64. The API's nginx rate limit is a coarse guard, and a refused sync says so

- **Bug:** "Spotted by friends" stayed at 0 for two members who had both turned
  sharing on. The friendship and the server query were fine. Two things hid it:
  nginx refused real calls, and the app treated a refusal as nothing at all.
- **Measured first.** The vhost had `rate=6r/m burst=5`, written for abuse, not
  for use. On 2026-10-21 that refused `/v1/friends/species` (5×), the token
  refresh (5×) and the shared-species upload (2×). Real traffic is about 130
  `/v1/` calls a day from two phones, and the busiest single second was four
  requests — a phone opens several calls at once when a screen loads, and
  HTTP/2 counts every stream against `limit_conn` (the same trap as #62).
- **Decision:** the vhost is now `rate=60r/m`, `burst=20 nodelay`,
  `limit_conn 10`, with `limit_req_status 429`. That is still far below what a
  flood looks like, and it leaves the API's own limits as the real guard
  (`authByIp` 20 per 10 min, `loginByEmail` 6 per window, `askByIp` 10/min,
  5 code attempts) — those are unchanged, because they protect the mailbox and
  the AI bill, which nginx cannot see. Applied live with `nginx -t` and a
  reload (never a restart); `verify.sh` clean before and after.
- **No silent failures:** `FriendsCache.refresh()` records `lastError` and the
  Species tab shows it under the chips ("The server was busy; friends’ birds
  may be out of date. Trying again…" for a 429, the message itself otherwise),
  and both the refresh and the shared-species upload retry with a backoff
  (`REFRESH_BACKOFF_MS` 2/8/30 s, `UPLOAD_BACKOFF_MS` 3/15/60 s) instead of
  waiting for the next tab open or the next sighting. The cache also refreshes
  when it is created and when the session changes, which is what left a copy
  written *before* a friendship in place for hours.
- **Not done:** no retry loop beyond three attempts (the next tab open or
  sighting retries anyway), and nothing new is sent to the server.

## 65. A browser that cannot run the model is told so before any download; failures name their reason

- **Audit (A5):** the Listen screen started the 78 MB download on every browser,
  and a failed load said only "Couldn't download the bird model. Check your
  open branches.)
- **Check, once, before the first byte:** `checkBrowserSupport()` in
  `src/app/browser-support.ts` runs at the top of `AppController.loadModel()`,
  before `inference.init`, and needs four things: `WebAssembly`, `Worker`,
  `indexedDB` and `AudioContext` (or Safari's `webkitAudioContext`). **WebGL is
  not required**: the worker's backend order is webgl → wasm → cpu, so a phone
  without WebGL still runs the model on WebAssembly, only slower. WebAssembly
  is therefore the one compute requirement; the other three are what the app
  needs around the model (a thread to run it in, a place for sightings, the
  microphone). It is a pure function of the globals, so the tests stub them.
- **Unsupported is its own Listen state** (`ListenStatus` `'unsupported'`,
  pill "Browser not supported"): title "This browser can't run the bird
  model.", hint "It works in current Safari, Chrome, Firefox and Edge." No
  download starts, no toast, and no "Try again", because trying again cannot
  help; the mic and sample-clip buttons are hidden too. Species, Recordings,
  Map and Settings keep working from the bundled label list. The four named
  browsers are the ones whose current versions ship everything on the list.
- **Other failures keep "Try again" and gain a reason line**
  (`describeModelFailure(err)`): no connection (a `TypeError` from fetch, the
  browsers' "Failed to fetch" / "NetworkError…" / "Load failed" messages, or
  `navigator.onLine === false`) → "No connection. The bird model downloads
  once, about 78 MB, so connect to Wi-Fi and try again."; not enough storage
  (an error whose name or message contains "quota") → "Not enough storage.
  The bird model needs about 78 MB free on this phone. Clear some space and
  try again."; anything else keeps the generic text. Storage wins over
  offline, because clearing space is what helps. The worker forwards errors as
  a message string (`src/model/protocol.ts`), so the fetch `TypeError` arrives
  on the main thread as a plain `Error`; the message is matched as well as the
  name. The same sentence is the toast and the Listen hint
  (`AppController.getModelFailure()` → `listenStatus`).
- **Kept small on purpose:** `claude/lazy-model` moves `loadModel()` behind
  "Start identifying"; this change touches only the inside of `loadModel()`,
  so it holds wherever that call ends up.
- **Not done:** no WebGL-vs-WASM speed warning (the pill already shows the
  backend), and no per-reason `UnsupportedReason` wording in the UI (the fix is
  the same for all four: use a current browser); the reason stays in the
  console and the error class.

## 66. Data credits: each source credited where its data is shown (eBird and NatureServe on answers, BirdNET on Listen)


- **Audit finding (AUDIT_PROMPT.md A6/A7):** answers list their sources with
  links (#47), but nothing credited eBird or NatureServe as the terms ask, and
  nothing on the Listen screen said whose model identifies the birds.
- **Terms checked on 2026-10-23.**
  - eBird API Terms of Use, https://www.birds.cornell.edu/home/ebird-api-terms-of-use/
    ("Last edited on October 19, 2021"), section 3 "Attribution": "You agree to
    attribute eBird.org as the source of the data accessed via the API wherever
    it is used or displayed." and "Whenever possible, please accompany this with
    a link back to eBird.org." Section 5: "You agree to maintain all copyright
    or other proprietary notices embedded in or attached to any API Content."
    (The Postman documentation page https://documenter.getpostman.com/view/664302/S1ENwy59
    renders only its title without JavaScript; the terms page above is the one
    it links.)
  - NatureServe: `https://explorer.natureserve.org/AboutTheData/DataTypes/`
    returned 404 (the Explorer is a JavaScript app; its About pages are not
    served as HTML), so the terms were read from the main site.
    https://www.natureserve.org/terms (submitted 05/29/2021): "The copyright
    citation provided at the beginning of this paragraph should be used in any
    published materials which reference the website." and "Specific products
    published by NatureServe may have separate terms of use and citation
    requirements and in those cases, the product specific citation should be
    used." https://www.natureserve.org/data-use-terms-citation (submitted
    11/05/2025): NatureServe Explorer data is CC BY, reuse is allowed "so long
    as attribution is given to the creator", and products built on it "should
    include one of the following citations": "NatureServe. YYYY. NatureServe
    Explorer [web application]. NatureServe, Arlington, Virginia. Available
    https://explorer.natureserve.org/pro/. (Accessed: Month DD, YYYY)."
  - BirdNET: `public/models/birdnet-v2.4/LICENSE.md` (CC BY-NC-SA 4.0, Stefan
    Kahl, Cornell Lab of Ornithology, Chemnitz University of Technology) and
    the existing Help › "Credits and licences" line.
- **Rule (now in DESIGN_GUIDE.md §5 "Source credits"):** a data source is
  credited on every page that displays its data, and on no other page, in the
  small credit style. Listen shows no eBird data, so it carries no eBird text;
  it credits BirdNET, which does the identifying there.
- **Answers (`src/ui/credits.ts`, `src/ui/components/source-credit.ts`,
  `ask-box.ts`):** `creditsFor(sources)` is pure and matches the names the
  server sends (`SOURCE_NAMES` in `server/src/ask.ts`) or the link host. Under
  the answer, after the existing "Sources:" line, one `<p class="answer-credit"
  data-testid="answer-credits">`: "Local sightings in answers: eBird.org"
  (→ https://ebird.org) and/or "Conservation status: NatureServe Explorer"
  (→ https://explorer.natureserve.org), joined with " · ". Wikipedia keeps its
  link in the source line and gets no second credit. An answer from Wikipedia
  alone renders no credit element at all. `font-size: 0.75em` relative to the
  answer paragraph, muted, links underlined and with vertical padding for the
  tap area. The Ask box is the only place an answer renders (species page and
  sighting card both use it), so one component covers both.
- **Listen (`birdnetCredit()`):** "Bird ID: BirdNET, Cornell Lab of Ornithology
  and Chemnitz University of Technology · CC BY-NC-SA 4.0", BirdNET →
  https://birdnet.cornell.edu, the licence → the Creative Commons deed.
  `<p class="source-credit" data-testid="birdnet-credit">`, 12 px, muted,
  centred, the last node in flow in all three layouts; in Bottom dock it comes
  before the fixed dock in the DOM and the layout's `padding-bottom` keeps it
  above the dock, never under it. Wraps at 320 px (`overflow-wrap: anywhere`).
- **Not the full NatureServe citation:** the formal "NatureServe. YYYY. …"
  citation is for published materials; the in-app line names the product and
  links to it, which satisfies CC BY attribution, and the server's source line
  already links the species record. The formal citation can be added to Help
  if NatureServe asks.
- **CSP:** the three new links are navigations (`target="_blank"`), not
  fetches, so `connect-src` is untouched; `vercel.json` has `form-action
  'self'` and no `navigate-to`, neither of which restricts links.
- **Tests:** `tests/credits.test.ts` (eBird only, NatureServe only, both,
  neither, host matching); e2e: the BirdNET credit is inside the viewport and
  clear of the dock and tab bar in all three layouts at 320 px with no "eBird"
  text on Listen; a stubbed answer with eBird in `sources` shows the credit
  with the right link, one with NatureServe only shows only that, one with
  Wikipedia only shows none.

## 67. Link previews and a static shell: Open Graph tags, a generated 1200×630 image, text inside `#app`

- **Request:** audit item A4. A link to the app pasted into iMessage, WhatsApp,
  Slack or X showed only the URL, and a reader without JavaScript (or a crawler
  that does not run it) saw an empty page: `index.html` had a
  `<meta name="description">` and nothing else.
- **Decision:** `index.html` carries Open Graph and Twitter card tags (`og:title`,
  `og:description`, `og:type` website, `og:url`, `og:image` 1200×630 with
  width/height and alt, `twitter:card` summary_large_image and the matching
  title/description/image). The description is one plain sentence in Sabih's
  register: "Birdbrain listens and tells you which birds are singing, on your
  phone, so your audio never leaves it; an account is optional." The image URL
  is absolute, because most crawlers ignore a relative `og:image`.
- **Image (A4-image (a)):** `public/og-image.png` is generated by
  `scripts/make-og-image.ts`, the same way `make-icons.ts` makes the icons:
  Playwright's Chromium renders a small HTML page and screenshots it. It uses
  the existing `public/icons/icon.svg`, the dark Forest Night colours read
  from `src/theme/tokens.ts` (page `#121A17`, text, muted, accent) and Inter,
  the app's first-choice font. One dark image only; a light variant was not
  needed. The PNG (109 KB) is committed so a deploy needs no browser. It is
  excluded from the service-worker precache (`globIgnores` in
  `vite.config.ts`): only crawlers fetch it, never the app.
- **Static shell:** `<div id="app">` now holds one short paragraph (what the
  app does, on-device, optional account) and a `<noscript>` line. `mountApp()`
  replaces the whole root (`root.replaceChildren`), so the text is never under
  the UI; it has no heading, so the e2e check for the app's `h1` is not
  ambiguous, and no inline style, because the CSP has no `'unsafe-inline'`.
  Without JavaScript the paragraph shows unstyled (the CSS is loaded by the
  module bundle), which is acceptable for a fallback.
- **Tests:** `tests/link-previews.test.ts` checks the tags, that the
  description meets the brief, that the PNG is 1200×630 (read from the IHDR
  chunk, no new dependency) and under 400 KB, that it stays out of the
  precache, and that the shell text and `noscript` line exist. The inline
  theme script and its CSP hash are untouched (`tests/headers.test.ts`).
- **Also fixed:** `scripts/csp-check.mts` had not run since #56 and #63: it
  served only `dist/`, which no longer holds the weights, and it waited for the
  demo button, which the Focus layout hides. It now serves missing
  `/models/…` files from the repository's `models/` folder (as preview does)
  and stores the Consolidated layout before loading, like `e2e/app.spec.ts`.
  Run after a CI-style build: "Model ready · webgl", no violations.
- **Not verified:** how iMessage, WhatsApp and X actually render the card;
  branches.

## 68. A welcome layer before the download, and three stacked PRs for the startup changes

- **Audit finding (A1, 2026-10-22):** the app opened on Listen's "Loading the
  model" state and downloaded 78 MB on every first visit, whatever the visitor
  came to do. Nothing said that the other tabs work without it, or that an
  account is optional.
- **Decision (A1-trigger (a), A1-copy (a), both Sabih's):** a first visit shows
  a welcome layer in place of Listen's loading state, and nothing downloads
  until the visitor taps **Start identifying**. **Sign in / Create account**
  opens Settings on the Account card (`#/settings/account`, a new route
  variant that scrolls to and focuses the card) with no download. The text is
  Claude's draft in Sabih's voice (`src/ui/components/welcome.ts`,
  `WELCOME_TEXT`), to be edited in the PR; the download size is computed from
  `MODEL_TOTAL_BYTES`, not typed.
- **"First visit" is the absence of three signals** (`src/app/first-visit.ts`,
  pure and unit-tested): no stored settings (`birdbrain.settings.v1`), no
  "model wanted" flag (`birdbrain.model.v1 = wanted`, set by Start identifying)
  and no `model.json` in the `birdnet-models-v2.4` cache (checked with
  `caches.has` and `cache.match`, guarded for browsers without Cache Storage,
  which read as "not cached"). Any one of them hides the layer, so a returning
  visitor never sees it, and a visitor who tapped Start identifying but whose
  download failed does not see it again either (Listen's "Try again" covers
  that). The signals are read in `main.ts` before the first paint, so the
  loading state never flashes before the welcome.
- **Where it lives:** the Listen view renders the layer as its only child while
  `controller.welcomePending` is true; the header, the status pill ("Model not
  loaded", muted, a new `idle` status) and the tabs stay as they are, so
  Species, Map, Recordings and Settings work behind it. `controller.init()`
  skips the model load while the layer is up; `startIdentifying()` sets the
  flag, takes the layer down and starts the load. `loadModel()` now shares one
  in-flight promise, so a tap during startup cannot start a second worker init.
- **Tests:** unit tests for the three-signal rule, the storage guards and the
  cache check; an e2e test that counts model-file requests on a first visit
  (zero until Start identifying), checks the tabs and the sign-in route behind
  the layer, and that a reload after the choice shows no welcome. Tests that
  open their own browser context and need the usual Listen screen now store
  the returning-visitor signals first (`returningVisitor()` in the spec).
- **Three stacked PRs, not three from `main`:** the audit prompt asks for A1,
  A2 (lazy model load) and A3 (download progress on the Listen panel) as
  separate PRs from `main`. All three change the same startup code
  (`controller.init`/`loadModel`, `main.ts`, the Listen state block, the
  status pill and the e2e "Model ready" waits), so three independent branches
  would conflict three ways at merge time. They are stacked instead:
  `claude/welcome-layer` from `main`, `claude/lazy-model` from it,
  `claude/download-progress` from that. Review and merge them in that order;
  each PR's diff against its parent is only its own change.

## 69. The model loads only when needed

- **Audit finding (A2):** `controller.init()` downloaded the 78 MB model on
  every start, so a new phone paid for it just to sign in or to read the
  species list.
- **Decision:** `init()` loads only the species list (`labels.json`, bundled
  and precached). The model loads from `controller.ensureModel()`, which every
  identifying action calls: Listen's Start (the mic opens after the model is
  ready), the sample clip, a recording import (the load starts while the file
  decodes, and the sighting card analyses once it is ready), "Analyse" on a
  recording, and "Start identifying" on the welcome layer. Opening a recording
  never starts a download on its own; it analyses on open only when the model
  is ready or already loading.
- **Returning phones stay "Model ready" without a tap:** `init()` still loads
  the model when `shouldAutoLoadModel()` says the phone asked for it before:
  the model files are in the cache, or the `birdbrain.model.v1` flag is set
  (`ensureModel()` sets it on the first identifying action). The flag covers a
  phone whose cache was evicted (iOS does that) and the moments before the
  first download finishes; stored settings alone (a changed theme or layout)
  are not a request for 78 MB. The service-worker runtime cache for the model
  files is unchanged.
- **What the user sees before the first load:** the status pill reads "Model
  not loaded" (muted, the `idle` status from #65); Listen shows the same Start
  and sample-clip controls as Ready with a one-line hint that the first start
  downloads the model once; the Species tab's local-list note says the list
  needs the model, which loads the first time a bird is identified. Species,
  Map, Recordings, Settings and Account work with no model at all.
- **Tests:** a unit test for `shouldAutoLoadModel()`; an e2e test with the
  service worker blocked that aborts and counts every model-file request while
  signing in on Settings › Account (login stubbed), browsing Species, Map and
  Recordings and opening Listen (zero requests), then lets the sample clip
  load the model and checks that a reload is "Model ready" at once. The other
  e2e tests store the returning-visitor keys (`returningVisitor()`) before
  waiting for "Model ready", which is what a phone in use looks like.

## 70. Download progress on the Listen panel, in MB and plain words; no Cancel

- **Audit finding (A3):** the header pill showed "Loading model 42%", but the
  big Listen panel showed only the worker's own messages ("Choosing compute
  backend…", "Downloading BirdNET (34 MB of 78 MB)", "Warming up on webgl…")
  and the bar had no accessible role.
- **Decision (A3-cancel (b), Sabih's):** progress only, no Cancel. The existing
  "Try again" covers a failed download, and a cancel would need a way to stop
  the worker mid-`loadLayersModel` for little gain on a one-time download.
- **What the panel shows:** `describeModelProgress()` (`src/ui/model-progress.ts`,
  pure and unit-tested) turns the worker's progress messages into one line:
  "Downloading 34 MB of 78 MB" while the files come in (whole MiB, loaded never
  above the total, the total from `MODEL_TOTAL_BYTES` carried on `ModelStatus`
  as `loadedBytes`/`totalBytes`), and "Preparing the model on this phone…" for
  the two phases that are not a download (choosing the backend, warming up).
  The bar is a `role="progressbar"` with `aria-valuenow` and the same sentence
  as `aria-valuetext` (`data-testid="model-progress"`). The worker's messages
  are unchanged: they still go to the console log and stay the technical
  record.
- **Tests:** unit tests for the formatting and the phases; the first-visit e2e
  test records every text the panel shows during a real download (a
  `MutationObserver` from an init script, because the download from localhost
  is too quick to catch by polling) and checks for the MB line, the preparing
  line, no worker jargon, and the bar's role and final value.

## 71. Second audit: credits stay under answers; progress only moves forward; "saved on this phone"

- **eBird and NatureServe on the credits page (decided: no).** The re-audit asked
  for an eBird.org link and a NatureServe line on Help › Credits. Sabih chose to
  keep the rule from #66: a source is credited where its data is shown. eBird's
  terms ask for attribution "wherever it is used or displayed", with a link
  "whenever possible"; an answer that used eBird already shows "Local sightings
  in answers: eBird.org" with the link, and NatureServe its own linked line.
  Help names both in the Ask paragraph. An outside review cannot see answers
  (members only), which is why the credits looked missing.
- **Progress never goes backwards.** The location model's download used its own
  byte counter starting at 0, so the bar jumped to 64 %, fell back and then ended
  at 100 %. Both models now share one running count: the acoustic model fills
  the first 64 %, the location model counts on from there.
- **A model already saved on the phone** (a second tab, a later visit) is loaded
  from the browser's cache, not downloaded again. Each tab still has to load its
  own copy into memory. The panel now says "Loading the bird model saved on this
  phone…" instead of "Downloading 34 MB of 78 MB" (cache checked with the same
  `isModelCached` the welcome uses).
- **Not changed:** no Cancel button (Sabih's decision, #70); a returning visitor
  goes straight to loading, without the welcome card (#68).

## 72. Map tab: Birds | Places cards under the map; nature places from OpenStreetMap's Overpass API

> **Superseded by #73** (2026-10-23): Places are now 1 km areas named by Nominatim; Overpass, the
> nature tag lists, the kind icons and "Other spots" are gone. The Birds view and the layout below
> still hold.

- **Sabih's request:** remove the Species / From / To filter card; put cards for the
  birds under the map, a toggle between bird cards and location cards, and group
  sightings by the nearest natural place (parks, wildlife reserves, botanical
  gardens, trails), never malls, bars, restaurants or gas stations. Decisions:
  **(1a)** the phone asks OpenStreetMap's Overpass API itself, with positions
  rounded to about 100 m; **(2a)** a sighting belongs to a place within 500 m.
  Follows the approved mockup (`map-cards-mockup.html`).
- **Layout (`src/ui/views/map.ts`):** the map (45vh, 260–420 px), a segmented
  "Birds | Places" switch (`role="tablist"`, arrow keys / Home / End, remembered
  as the setting `mapCardsView`, default Birds), a count line (`aria-live`), then
  the cards. All cards are buttons of at least 64 px.
  - **Birds:** one card per species with a located sighting, the most recently
    seen first (`summarizeBirds`, `src/ui/map-summary.ts`): photo, colour square,
    common name, "N sightings · last Oct 22" ("1 sighting · Oct 20"). A tap fits
    the map to that species' sightings, draws them on top (unclustered) and fades
    every other marker and cluster, opens the newest one's popup, and the count
    line reads "Showing <bird> · Show all". A second tap opens the species page.
  - **Places:** one card per place: an icon for the kind (park, reserve, garden,
    woods, trail), the name, "Park · 14 sightings · 7 species" and up to two
    species pills plus "+K". Sightings not within 500 m of a nature place are one
    "Other spots" card under a "Not near a nature spot" heading. A tap fits the
    group and draws a dashed outline: a 500 m circle round the centre of a node
    or a small place, the dashed bounding box of a bigger one (the real outline
    is never downloaded, see below). "Place names: OpenStreetMap contributors"
    (linked to the copyright page) is under the Places cards, as #66 asks of a
    source shown on a page; Help › Credits now says "Map tiles and place names
    © OpenStreetMap contributors, ODbL".
  - The popup on this tab gets a `maxHeight` (map height − 90 px) so it scrolls
    inside the smaller map instead of spilling over the top.
- **Overpass facts relied on** (read 2026-10-23):
  - https://wiki.openstreetmap.org/wiki/Overpass_API, main instance
    `https://overpass-api.de/api/interpreter`, usage policy: "You can assume that
    you don't disturb other users when you do less than 10,000 queries per day",
    "download less than 1 GB data per day", "Nowadays this server is overloaded -
    be mindful of that, do not overconsume resources and do not expect high
    reliability", "No parallel running of multiple scripts", "If you receive an
    HTTP error code such as 429 or 406, pause for 30 seconds before making a new
    request", "Cache and rate-limit calls", "If you have an app or website, then
    the usage counts towards the sum of requests made by all your users",
    "Commercial use should use self-hosted or paid Overpass servers" (Birdbrain
    is non-commercial: the BirdNET licence is CC BY-NC-SA). The page's own
    example POSTs a body starting `data=`.
  - https://dev.overpass-api.de/overpass-doc/en/preface/commons.html: "Requests
    that are denied due to the rate limit are answered with the HTTP status code
    429"; resource refusals "are answered with an HTTP status code 504"; "If no
    maximum run time is declared then a default limit of 180 seconds applies."
  - https://wiki.openstreetmap.org/wiki/Overpass_API/Overpass_QL: `[out:json][timeout:25];`
    is "a typical settings declaration line"; `around` takes a radius in metres
    and one point, and "Since version 0.7.55" a list of points is a *linestring*
    (so several cells cannot share one `around`; each cell gets its own
    statements); `nwr` is "nodes, ways or relations"; regular expressions are
    POSIX extended and `,i` makes them case-insensitive; keys with a colon are
    quoted (`["name:fr"="Rue Feau"]`); named sets `->.name` / `.name`; union
    `( ... );`; `out count` "reports only element totals by type" and "cannot be
    combined with anything else"; `out` verbosity `ids` / `body` / `tags`, geometry
    `bb` / `center` / `geom`.
  - https://dev.overpass-api.de/overpass-doc/en/targets/formats.html: `tags` "can
    also be combined with the two geometry flags center and bb"; "The flag bb
    (for bounding box) triggers the addition of the bounding box for each way and
    relation".
  - **Not verified live:** overpass-api.de could not be reached from the build
    sandbox (the connection was reset at the proxy), so no real answer for Iowa
    was seen. Two details come from the docs and from general knowledge of the
    JSON format, not from a response: the `out count` element arrives as
    `{"type":"count",…}` and a way's box as `bounds: {minlat,minlon,maxlat,maxlon}`.
    If the count markers are missing, `parseOverpass` falls back to offering every
    place to every cell and the 500 m check on the phone still applies. CORS
    (`Access-Control-Allow-Origin`) on the real server is also unverified; the
    request is a "simple" one (POST, form-encoded), so no preflight is needed.
- **The query (`buildOverpassQuery`, `src/geo/places.ts`), one per batch of up
  to 25 cells, sent one batch at a time:**

  ```
  [out:json][timeout:15];
  (
    nwr(around:500,LAT,LON)["leisure"~"^(park|nature_reserve)$"]["name"];
    nwr(around:500,LAT,LON)["leisure"="garden"]["garden:type"="botanical"]["name"];
    nwr(around:500,LAT,LON)["leisure"="garden"]["name"~"botanic|arboretum",i];
    nwr(around:500,LAT,LON)["boundary"~"^(protected_area|national_park)$"]["name"];
    nwr(around:500,LAT,LON)["landuse"="forest"]["name"];
    nwr(around:500,LAT,LON)["natural"="wood"]["name"];
    way(around:500,LAT,LON)["highway"~"^(path|footway|track)$"]["name"];
    rel(around:500,LAT,LON)["route"~"^(hiking|foot)$"]["name"];
  )->.c0;
  …one block per cell…
  (.c0; .c1; …)->.all;
  .c0 out count; .c0 out ids;   …per cell…
  .all out count;
  node.all; out;  way.all; out tags bb;  rel.all; out tags bb;
  ```

  LAT/LON are the cell, written with exactly three decimals.
- **Tags:** included as above. Every feature needs a `name`. Gardens only when
  `garden:type=botanical` or the name contains "Botanic" or "Arboretum" (a name
  containing just "Garden" is too often a private or community plot).
  `boundary=national_park` is included next to `protected_area` because US
  national parks are mostly tagged that way. `leisure=recreation_ground` is left
  out (mostly ball fields). Never asked for: shop, amenity, tourism, craft,
  office, building or any other key; `classifyPlace()` checks every returned
  element again and drops anything else.
- **Rounding:** each sighting is rounded to 3 decimals (about 111 m north–south,
  less east–west), deduplicated into cells. Only those cells are sent: no
  species, times, accuracy or account.
- **Nearest place:** Overpass decides which places are within 500 m of the cell,
  using the places' real shapes (its `around`). Only ids per cell and, once per
  place, its tags with a centre (nodes) or bounding box (ways, relations) come
  back, so a large forest costs a few bytes, not its outline. On the phone each
  sighting takes, from its cell's places, the one at the smallest distance to the
  bounding box (0 inside it) or to the node, at most 500 m; when two are equally
  close (inside both boxes) the smaller box wins, so a botanical garden inside a
  park gets the garden. The box always contains the shape, so the distance is
  never overstated; a long trail's box can make it look nearer than it is, which
  matters only when it is the closest candidate already within 500 m of the cell.
- **Cache (`src/geo/place-lookup.ts`):** one entry per cell in the existing
  `wiki` store, key `places:<lat>,<lon>`, `{ places }`, 30 days. No DB version
  bump. An older entry is still shown when a refresh fails. Delete all data
  clears it with the wiki store.
- **When it asks:** only when the Places view is showing (opening it, or the tab
  opening on a remembered Places, or new sightings while it is showing); never on
  app start or from the Birds view. One lookup at a time (a promise chain).
- **Failures:** a 15 s `AbortController` timeout, HTTP 429, 504 or any non-OK
  answer → keep what is cached, "Place names are busy, try again later." and a
  Retry button; after such an answer no request for 30 s (the wiki's pause).
  Offline (`navigator.onLine` false or a network error) with nothing cached →
  "Place names need a connection. Your birds are still on the map and under
  Birds."; with a cache → "Offline: showing the place names saved on this phone."
  Sightings whose cell has never been looked up are counted ("N sightings are
  waiting for place names") and never put in "Other spots".
- **Privacy:** CSP `connect-src` gains `https://overpass-api.de` (`vercel.json`,
  checked by `tests/headers.test.ts`). "What we store" › Only on this phone:
  "Opening Places on the Map tab sends your sightings’ positions, rounded to
  about 100 m, to OpenStreetMap’s Overpass service to find nearby parks and
  trails; nothing else is sent and nothing is stored there." README Privacy and
  Help have the same facts.
- **Tests:** `tests/places.test.ts` (rounding, the query has only the allowed
  keys and no shop/amenity/tourism, `classifyPlace`, `parseOverpass` with and
  without markers, `groupByPlace` incl. the 500 m limit and the tie rule, cache
  expiry, one POST per batch, 429 pause, 504, timeout, offline) and
  `tests/map-summary.test.ts`; an e2e test with Overpass stubbed by `page.route`
  (filter card gone, Birds cards order and lines, tap → `data-focus` and
  `.map-marker-selected`, popup, Show all, second tap → species page, no Overpass
  request until Places opens, Places grouping incl. "Other spots", the outline,
  the cache on return, busy + Retry, offline, 320 px in both themes).
- **Not verified:** real Overpass answers around Johnston, Iowa, and the layout
  on a phone.

## 73. Places are 1 km areas named by Nominatim; Overpass removed (supersedes #72's places)

- **Sabih's change:** "Forget my earlier requirement for it to be nature-related places. Keep it to
  whatever location the recording was made. This will allow greater pinpoint accuracy and pull the
  exact name of the location from the map location, so that places don't overlap. Keep a 1 km
  radius between the locations so there is no overlap. It'll be a 1 km diameter area for each
  location." Also: the public Overpass servers were down (503 / timeouts) and the app said "Place
  names need a connection" while online, which was wrong.
- **Areas (`groupIntoAreas`, `src/geo/areas.ts`, pure):** leader clustering in time order, oldest
  sighting first (`firstTime`, stable sort). For each sighting, the nearest existing centre:
  - under 500 m: it joins that area;
  - 500 m to under 1 km (**the edge rule**): it also joins that nearest area, because a new centre
    there would be less than 1 km from an existing one and the two 1 km-diameter circles would
    overlap. So such a sighting lies outside its area's drawn circle (by up to 500 m); the map
    still fits all of the area's sightings when the card is tapped;
  - 1 km or more from every centre: it starts a new area centred on its own position.
  Centres never move, so every two centres are at least 1 km apart (unit-tested on 300 random
  points) and a newer sighting never changes the existing areas. An *older* sighting added later
  (an imported recording from before) can, since the order is by time. Every located sighting is in
  an area, so there is no "Other spots" card. Cards are ordered by sightings, then the newest.
  An area's key is its centre rounded to 3 decimals (`41.701,-93.699`); two centres 1 km apart
  never share a key.
- **Names (`src/geo/geocode.ts`):** OpenStreetMap Nominatim reverse geocoding,
  `GET https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=<centre, 3 decimals>&lon=<…>&zoom=17&addressdetails=1`.
  Checked live on 2026-10-23 from the build sandbox: 41.672,-93.698 → `name` "Merle Hay Road",
  `category` highway, `address{road, town: Johnston, county, state: Iowa, …}`; the open Pacific →
  HTTP 200 `{"error":"Unable to geocode"}`; the answer carries `Access-Control-Allow-Origin: *`.
  **Label rule (`placeLabel`):** title = `name` if present (a park, building or road), else
  `address.road`, else `residential` (a subdivision: seen live at 41.766,-93.777, which had an empty
  `name`, no road and only `residential: "Jester Glen Estates"`), neighbourhood, suburb, quarter,
  village, hamlet, town, city, municipality (township), county; second line =
  town (or city, village, hamlet, municipality, county) and state (or country), without repeating
  the title. No name at all (the "Unable to geocode" answer) → the card keeps "Near 41.800,
  −93.600". Until a name arrives the card shows "Near <lat>, <lon>" (a real minus sign) and a muted
  "Looking up the name…".
- **Nominatim usage policy** (https://operations.osmfoundation.org/policies/nominatim/, read
  2026-10-23) and what the code does:
  - "No heavy uses (an absolute maximum of 1 request per second)." → one shared serial queue for
    the page, at least 1.1 s (`MIN_INTERVAL_MS`) between two requests, and the queue stops at the
    first failure. The limit is "per website/application: the sum of traffic by all your users",
    which a client cannot enforce; with the cache and a handful of users it stays far below.
  - "Results must be cached on your side. Clients sending repeatedly the same query may be
    classified as faulty and blocked." → every answer, including "no name", is cached in the
    existing IndexedDB `wiki` store under `geocode:<lat>,<lon>`; only areas without a fresh cached
    name are requested. **Cache: 180 days**, not forever: names rarely change, but roads are renamed
    and parks get mapped, and one request per area every six months is negligible. An older entry
    is still shown while it is asked again, and kept when that fails. Failures are never cached.
    Delete all data clears it with the wiki store. Old `places:` entries from #72 stay until then
    (harmless, never read).
  - "Provide a valid HTTP Referer or User-Agent identifying the application (stock User-Agents as
    set by http libraries will not do)." → the browser sends the site's Referer
    (`https://sabihs-birdbrain.vercel.app/`, origin only under our `strict-origin-when-cross-origin`);
    no forbidden header is set, `credentials: 'omit'`, no custom header (so no CORS preflight).
  - "Apps must make sure that they can switch the service at our request at any time (in
    particular, switching should be possible without requiring a software update)." → the base URL
    is one constant, `GEOCODER_URL`, from `VITE_GEOCODER_URL` (`.env.example`), plus the CSP
    `connect-src`. A switch needs a Vercel rebuild, which the PWA picks up on its next load; no app
    store update. A runtime switch from the API server would be the stricter reading; not built.
  - "Clearly display attribution as suitable for your medium." → "Place names: © OpenStreetMap
    contributors" under the Places cards, linked to the copyright page.
  - "periodic requests from apps are considered bulk geocoding and as such are strongly
    discouraged" / "Systematic queries … reverse queries in a grid" are forbidden → requests happen
    only when a person opens Places, only for areas of their own sightings, never on a timer.
  - "Please do not submit personal data" → only the centre rounded to about 100 m.
- **When it asks:** only while the Places view is showing (opening it, the tab opening on a
  remembered Places, or new sightings while it shows). The view's check runs just before each
  request is sent, so switching to Birds or leaving the tab stops the queue. Never on app start.
- **Errors:** a request fails on a network `TypeError`, HTTP 429, any 5xx or other non-OK answer, a
  broken body, or the 10 s `AbortController` timeout. While `navigator.onLine` is not false that is
  "Place names are busy, try again later." with Retry; only `navigator.onLine === false` gives
  "Place names need a connection. Your birds are still on the map and under Birds." (or "Offline:
  showing the place names saved on this phone." when some are cached). The areas are worked out on
  the phone, so Places always lists every area, with coordinates when there is no name.
- **Card:** one pin icon (the kind icons are gone), the name, the town and state, "N sightings · M
  species", two species pills and "+K". A tap fits the map to the area's sightings and its circle,
  draws the dashed 500 m-radius circle (1 km across, `path.place-outline`) round the centre and
  fades every other marker. Count line: "3 areas · each about 1 km across".
- **Removed:** `src/geo/places.ts`, `src/geo/place-lookup.ts` (Overpass query, nature tag lists,
  `classifyPlace`, the 30 s pause), `tests/places.test.ts`, the kind icons, the Overpass CSP entry
  and its text.
- **Privacy:** CSP `connect-src` swaps `https://overpass-api.de` for
  `https://nominatim.openstreetmap.org` (`vercel.json`, `tests/headers.test.ts`,
  `scripts/csp-check.mts`). "What we store" › Only on this phone: "Opening Places on the Map tab
  sends the centre of each 1 km area, rounded to about 100 m, to OpenStreetMap’s Nominatim service
  to get its name; nothing else is sent." README Privacy and Help say the same.
- **Tests:** `tests/areas.test.ts` (300 m → one area, 1.2 km → two, the 700 m edge rule, nearest of
  two, centres ≥ 1 km on random points, stable with newer sightings, ordering), `tests/geocode.test.ts`
  (label from a park, a road, a house without a name, a suburb, "Unable to geocode"; the URL; 1.1 s
  spacing with fake timers; cache hit sends nothing; 180-day expiry; 429 / 503 / TypeError / timeout
  are busy online; offline sends nothing; nothing sent once Places closed). e2e with `page.route`
  stubbing Nominatim: no request before Places opens, three areas with names (and one with only its
  coordinates), requests ≥ 1 s apart with 3-decimal centres, tap → circle and `data-focus`, cache on
  return, 503 while online → busy + Retry with the areas still listed, offline → the connection
  line and no request, 320 px in both themes.
- **Not verified:** a real park answer (the park fixture follows the live road answer's shape with
  `category: leisure`). Five live points I aimed at Des Moines-area parks (coordinates from memory,
  so perhaps not inside them) all came back as the nearest road or subdivision, so at zoom 17 most areas will probably be named after a road, not the park
  around them; zoom 16 or a `layer=natural,poi` hint were not tried. Also unverified: the names
  around Johnston on a phone, and how Nominatim treats the app's traffic over time.

## 74. Maps stay under the header and the tab bar

- **Bug (Sabih's phone):** while scrolling, a map slid over the sticky header on the
  Map tab and over the bottom tab bar under a species ID card. Leaflet sets its
  panes and controls to z-index 400–1000 (the preview's "Tap to explore" cover is
  800), and nothing confined them, so they outranked the header and tab bar (20),
  the Listen dock (19) and the sheet (30).
- **Fix:** `isolation: isolate` on every map box (`.map`, `.map-preview`,
  `.leaflet-container`). Each map becomes its own stacking context; Leaflet's
  layering inside the map is unchanged, and the page chrome stays on top.
- **Test:** e2e scrolls the Map tab and a species page until the map sits under
  the header and the tab bar, and checks that the topmost element at those points
  belongs to the header or tab bar, not the map.

## 75. Map tab: a chosen bird shows as round photo pins; a pin opens a compact card

- **Problem (Sabih):** tapping a bird card opened the newest sighting's full popup, which
  covered most of the map (303 px tall at 375 px, already capped by its max height).
- **Card tap (1b, 3a):** fits the map to that bird's sightings, fades the others and swaps the
  bird's own markers for round photo pins: the Wikipedia thumbnail (the bird outline until or
  unless there is one) in a 3 px ring of the species colour, with a pointer. The newest sighting
  is 52 px, the rest 40 px. Nothing opens. "Tap the bird for details" shows at the bottom of the
  map for 4 s (`role="status"`, polite), once per selection. "Show all" (and the plain view
  before any choice) keeps plain coloured dots and clusters, and closes any card.
- **Pin tap → compact card:** a Leaflet popup (`compact-popup`, at most 240 px wide, narrower on
  a narrow map, `autoPanPadding` 12/16) with a 36 px round photo, the name, "Oct 21 · 6:42 PM ·
  83%", one line "41.74013, −93.71845 · ±5 m" (the accuracy words come from `describeAccuracy`,
  as on the sighting card), and three 44 px text actions: Copy (the same coordinates and copy
  routine as the location block), Google Maps (same URL), Details ›. × or a map tap closes it;
  the pin stays. Measured 140 px at 375 px, 46 % of the old popup (e2e asserts ≤ 55 %).
- **Details › (2b):** the sighting card in Recordings (`#/recordings/<recordingId>`) when the
  sighting has a saved recording; otherwise the species page (`detailsHref`).
- **Plain dot tap (4a):** in the Birds view a dot chooses its bird, exactly like its card, and
  opens the compact card on the tapped sighting's pin. In the Places view a dot opens the compact
  card without changing the chosen area, and an area tap no longer opens a popup either (same
  reason); its sightings stay highlighted dots. The species page and sighting-history maps keep
  the full popup.
- **CSP:** the pin is `L.divIcon({ html: element })` (the types accept an `Element`), so the
  ring colour is set on that element with `style.setProperty('--ring', colour)` through the
  CSSOM; sizes, ring width and pointer are CSS classes. No style attribute is written as markup.
- **Accessibility:** pins are Leaflet markers with `keyboard: true` (focusable `role="button"`,
  Enter opens the card), `aria-label` "<Bird>, <date>. Show details" set on `add`, the image
  `alt=""`. Focus ring on the circle.
- **Code:** `src/ui/map-pins.ts` (pure: `compactWhen`, `compactWhere`, `pinLabel`,
  `newestSighting`, `pinSize`, `detailsHref`), `photoPin` / `compactCard` in
  `src/ui/views/map.ts`, `copyText` now exported from `location-block.ts`, CSS after the map
  card rules.
- **Tests:** `tests/map-pins.test.ts`; e2e "Map tab photo pins" (pins = the bird's located
  sightings, no popup, hint, 52/40 px, pin tap → card with the three actions ≥ 44 px and height
  ≤ 55 % of 303 px, × keeps the pin, Enter on a focused pin, Details → `#/recordings/rec-m1`
  and the species page without a recording, Show all → no pins, dot tap → bird chosen + card,
  320 px in both themes inside the map).
- **Not verified:** a phone (touch on a 40 px pin under iOS Safari), real Wikipedia photos in
  the pins (the e2e blocks Wikipedia; a stubbed image was checked by eye), VoiceOver reading of
  the pin label.

## 76. Pin photos fill the round pin (fixes #75 on real photos)

- **Problem (Sabih, iPhone):** pin photos were off: a wide photo (Rusty Blackbird) spilled
  out of the ring, and narrow ones (Great Horned Owl, Hairy Woodpecker) filled only part of it.
- **Cause:** Leaflet's stylesheet sets `width: auto` on every `<img>` in the marker pane
  (`.leaflet-container .leaflet-marker-pane img`), which is more specific than
  `.bird-pin-photo`. Each photo kept its natural width, and only its height was 100 %.
  The #75 e2e test blocked Wikipedia, so it only ever drew the placeholder and missed this.
- **Fix:** `.leaflet-container .leaflet-marker-pane img.bird-pin-photo { display: block;
  width: 100%; height: 100%; }`, so `object-fit: cover` crops the photo to the circle.
- **Test:** e2e serves a 3:1 photo for one bird and a 1:3 photo for another and checks
  that each pin photo exactly covers the inside of its ring. It fails without the fix.

## 77. Sign in and Create account are separate pages; Create account ends with a code and "Waiting for approval"

- **Problem (Sabih):** sign-in and sign-up shared one form in the Account card. A friend
  struggled to create an account, and after "Create account" nothing said the account waits
  for approval. The server also told Sabih about a new account only after its first sign-in
  with a code, so an account created and never signed in to never reached him.
- **Pages:** `#/signin` (email, password, then the emailed code) and `#/signup` (optional
  display name, email, password twice with a match check, then the code). They link to each
  other. Settings › Account shows "Sign in" and "Create account" buttons instead of a form;
  signed in, the card is unchanged. A signed-in visitor on either page is told so.
- **Code at sign-up (Sabih's choice: a 6-digit code, not an email link):** `POST
  /v1/auth/signup` now answers `{ challenge, expiresInSeconds }`, like `/v1/auth/login`,
  and mails a code. The answer is the same for every address, so it still reveals nothing:
  a new address gets its account and a code; an existing address with its own password gets
  a code (this also rescues accounts made with the old form and never confirmed); an
  existing address with another password, or a disabled or rejected account, gets "You
  already have a Birdbrain account" with a sign-in link, and its challenge matches nothing.
- **After the code:** a pending account sees "Waiting for approval" and gets the same
  note by email; Sabih's sign-up notice goes out at that moment (once, as before).
- **Not changed:** sign-in still sends a code every time; the display name follows the
  same rules as the name form (1–40 characters, no control characters).
- **Tests:** `server/test/signup-code.test.ts`, updated auth tests (the helper now finishes
  sign-up with its own code), `tests/auth-pages.test.ts`, and an e2e test of both pages,
  the password check, a wrong code, the waiting screen and 320 px in both themes.

## 78. Forgot password: an emailed one-use link to a reset page; the admin button sends the same link

- **Problem (Sabih):** there was no "Forgot password?". The only reset was the admin's, which
  mailed a temporary password that the person then had to change in Settings.
- **Pages:** "Forgot password?" on Sign in (and "Reset it by email" under Change password) opens
  `#/forgot-password`: one email field, then "If an account uses that address, we emailed it a
  link…". The link opens `#/reset-password?token=…`: the new password twice, with a match check,
  then "Your password is changed. You were signed out on every device…". The page takes the token
  out of the address bar at once (`history.replaceState`), so it does not stay in the history.
  A used, expired or incomplete link says so and offers a new one.
- **Server:** `POST /v1/auth/forgot-password` always answers `{ ok: true }`; a link goes out only
  for an account that can sign in (not disabled or rejected) with a password. The token is made
  the way Better Auth's own `requestPasswordReset` makes it (`createVerificationValue` with the
  `reset-password:` prefix), because its HTTP handler is not mounted and the page is a hash route.
  `POST /v1/auth/reset-password` calls Better Auth's `resetPassword` (length check, one use,
  `revokeSessionsOnPasswordReset: true`), then drops half-finished sign-ins and mails "Your
  Birdbrain password was changed". Links work for 60 minutes. Tokens are stored as SHA-256 hashes
  (`verification.storeIdentifier` override for `reset-password:`), so the database alone cannot
  reset a password.
- **Admin (Sabih's choice: send the link):** "Reset password" became "Send reset link". It mails
  the same link and changes nothing until it is used; no password is mailed any more. The
  temporary-password code is removed.
- **Mail failures:** Forgot password answers the same either way (anything else would say the
  address exists); the admin page says when the mail failed.
- **Tests:** `server/test/password-reset.test.ts` (6), the admin reset tests rewritten for the
  link, `tests/auth-pages.test.ts`, and an e2e test of both pages, the mismatch check, the token
  leaving the address bar, a used link, a missing token and 320 px in both themes.

## 79. My account page; sharing is switched per friend

- **Problem (Sabih):** members had no place of their own to manage their password and the
  friends they share with, and could not stop sharing with one friend without removing them.
- **Page (`#/account`, "My account"):** reached from Settings › Account ("My account ›
  Password, friends and sharing"), where the card now shows only who is signed in, that link,
  Manage users for the admin, and Sign out. The page holds Display name and Change password
  (with "Reset it by email"), "Share my species list", the friends panel open rather than
  folded (consent text, invites for you, friends, add a friend), Sign out and Delete my account.
  Sign-in and "Your account" now land here; the invite and "waiting for approval" mails link here.
- **Per friend (Sabih's choice: a switch plus Remove):** each friend row has "Share with
  <name>" and Remove. The switch stops or restarts only my list going to that friend; their
  list still comes to me if they share it. Remove still ends the friendship both ways.
  "Share my species list" stays the master switch: it decides whether the list is on the
  server at all (DECISIONS.md #44); the per-friend switch decides who may read it.
- **Server:** `friendship` gains `a_shares` and `b_shares` (user_a's list goes to user_b, and
  the reverse), default 1. Existing databases get the columns with 1, so every current
  friendship keeps sharing as before. `GET /v1/friends` adds `sharing` (my direction only);
  `POST /v1/friends/:id/share { on }` sets it, 404 for a non-friend; `GET /v1/friends/species`
  returns only friends who share with me.
- **Tests:** server per-friend tests (both directions, restore, non-friends, bad bodies,
  non-members, migration of an old database); the member and admin e2e steps moved to My
  account; a new e2e test (Settings link, open friends, switch on/off with a failed change put
  back, Remove, 320 px in both themes with a 44 px switch row).

## 80. Invites to people without an account: a Create account link, friends on approval

- **Problem (Sabih):** an invite to someone without an account did nothing, and the app still
  said "Invite sent", so neither side knew.
- **Sender (Sabih's choice: say when the address is new):** an address with no account now gets
  an email with a Create account link (`#/signup?invite=<token>`), and the sender sees "They don't
  have an account yet, so we emailed them a link to create one. You become friends once Sabih
  approves it." Addresses that have an account still all get the same "Invite sent", as before.
  This does let a member learn whether an address has an account (accepted by Sabih).
- **Create account from the link:** the page says who invited them ("Alex invited you…") and
  shows an unticked box, "Also share which birds I've spotted, and the day I last spotted each
  one, with Alex" (Sabih's choice: agree in advance). The token leaves the address bar at once.
  The ticked box turns on that person's "Share my species list" on their phone. A used or expired
  link says so and the account is created without it.
- **Server:** `email_invite` keeps SHA-256 of the token and an HMAC of the address (keyed with
  `BETTER_AUTH_SECRET`, so the same person is not mailed twice), never either in the clear; open
  for 30 days. `POST /v1/auth/invite-info` gives the inviter's display name for a live token.
  Sign-up claims the invite silently on the path that has the account's password (the answer
  stays the same for every address). On approval (or at once, for an account that is already
  approved), each claimed invite from a still-approved member becomes a friendship: the inviter's
  list goes to the new member (the invite was the inviter's yes), the new member's list goes back
  only if they ticked the box. The approval mail names the new friends; the inviter gets "Your
  friend joined Birdbrain". Deleting an account deletes the invites it sent or claimed.
- **Not done on purpose:** sending an invite never turns on the sender's "Share my species list".
  That switch covers every friend, so turning it on would also share with friends the sender had
  not chosen. The note under the invite form says whether the list is being shared.
- **Tests:** `server/test/email-invites.test.ts` (8: whole flow with mails, no box, one use, an
  existing member through a link, wrong password claims nothing, 30-day expiry, nothing stored in
  the clear, bad tokens, deletion); invite tests updated for the new answer; unit tests for the
  route and texts; an e2e test of the link, the box, an expired link and the sender's message.

## 81. Signed in means returning: no welcome layer

- **Problem (Sabih, iPhone):** signed in, but Listen showed the first-visit welcome with "Sign in /
  Create account" instead of the Focus layout. The welcome looked only at stored settings, the
  "model wanted" flag and the model cache; a phone that signed in but never tapped "Start
  identifying" (a private tab, or signing in from the welcome) had none of them.
- **Fix:** a stored session is a fourth signal that hides the welcome at startup
  (`readStoredSignals` reads `birdbrain.auth.v1`), and signing in during a visit takes the welcome
  down at once (`api.on('change')` in `main.ts`). Being signed in is not a request for the model:
  it still downloads only on Start, the sample clip or an import (DECISIONS.md #69).
- **Tests:** `tests/first-visit.test.ts`; an e2e test for a stored session and for signing in from
  a first visit (both end on Listen in Focus with no model request). It fails without the fix.

## 82. Audio is stored as bytes where Safari refuses Blobs; a failed save is not "Analysis failed"

- **Problem (Sabih, iPhone, Safari private tab):** while listening, "Analysis failed: Error
  preparing Blob/File data to be stored in object store" and "Could not save the species clip:
  …". That is WebKit refusing to put a Blob into IndexedDB in a private tab (WebKit bug 268037,
  marked fixed, and earlier ones such as 188438 and 198278). The analysis had worked; saving
  the auto-saved clip threw inside the same `try`, so the notice blamed the analysis and the
  window's detections were not saved either.
- **Fallback:** `src/storage/blob-fallback.ts`. `putRecording` and `putClip` try the Blob first;
  if the store refuses it (a Blob/File message or `DataCloneError`, never a full disk), the same
  row is stored with `audioBytes` (an ArrayBuffer) and `audioType` instead. Every read
  (`getRecording`, `listRecordings`, `getClip`, `listClips`) turns those bytes back into a Blob,
  so nothing else changes. Browsers that store Blobs keep doing so, because IndexedDB can keep
  a Blob on disk while bytes are read into memory with the row.
- **Separate errors:** the live path reports an inference failure as "Analysis failed" and a
  storage failure as "Could not save sightings on this phone…" (or "…the audio clip…"), once per
  listening session, with a note that a private tab can cause it. A clip that cannot be saved no
  longer stops the sighting from being saved.
- **Not verified on Safari itself:** Chromium does not have the bug, so the e2e test makes
  `IDBObjectStore.put` throw Safari's error for any value holding a Blob; with the fallback an
  imported recording is saved as bytes, plays after a reload and re-analyses, and without the
  fallback the import fails. A private tab still keeps nothing after it is closed.

## 83. Focus: controls pinned above the tab bar, earlier birds by tap, the big Start page once per session

- **Problem (Sabih, iPhone):** in Focus the listening card sat at the top, out of reach of a thumb;
  "swipe up for earlier birds" was clunky; and Stop sent the screen back to the big Start page,
  dropping every bird on it.
- **Controls at the bottom:** after the introduction, the listening panel (timer, screen note,
  level, Stop, Record) is pinned just above the tab bar, and when stopped the bar there holds a
  full-width "Start listening" (the Bottom dock's bar, reused). The page keeps room for whichever
  is showing (a `ResizeObserver` sets `--focus-bar-h`), so nothing sits under it. The conditions
  note moves above the bird card so the pinned panel stays short.
- **Earlier birds:** an "Earlier birds (N)" button right under the highlighted bird opens the
  other birds in place and becomes "Hide earlier birds"; it is hidden when there are none. The
  swipe-up sheet and its touch handlers are removed.
- **Stop keeps the birds:** stopping no longer hides the bird card.
- **The big Start page is an introduction (Sabih's rule):** it shows until the first start in a
  browsing session, then not again that day. `sessionStorage` (`birdbrain.focus-intro.v1`) holds
  the day of the first start, so a new tab or browser session, or a new day in a long-lived one,
  shows it again. States that need words (loading, mic blocked, an error) still show the state
  block.
- **Reading chosen without asking:** "first comes to it" is taken as "until the first start", so
  someone who opens Listen and leaves without starting sees the introduction again.
- **Tests:** `tests/focus-intro.test.ts`; a new e2e test (introduction, panel and Start bar flush
  with the tab bar, the bird not under the bar, earlier birds open and close, Stop keeps the
  bird, no introduction after a reload, again on a new day, 320 px in both themes); the layouts
  test updated for the hidden button.

## 84. Ask once to keep storage, right after the first model download, and say why

- **Source:** audit item 1b (Sabih chose it, and asked for the reasons and benefits to be explained).
- **Why:** the 78 MB model (Cache API) and the sightings, recordings and clips (IndexedDB) live only
  on the phone. In "best-effort" storage a browser may evict a site's data under storage pressure,
  and Safari may also clear a site not used for a while; persistent storage exempts it (MDN,
  "Storage quotas and eviction criteria"; WebKit, "Updates to Storage Policy"). Before this, only a
  manual "Request persistent storage" button in Settings asked.
- **When:** once, right after the first successful model download (not from the cache), never on
  page load and never again after an answer (web.dev, "Persistent storage"). The flag is
  `birdbrain.persist-asked.v1`. Storage that is already persistent is recorded without asking.
- **Words:** just before asking, a notice says "Asking your browser to keep the bird model and your
  sightings on this phone, so they are not deleted when space runs low and the 78 MB download is not
  needed again." Chrome and Safari decide without a prompt; Firefox shows one, so the notice explains
  it first. Settings › Storage explains what the browser may delete without it and what it changes,
  and its status line now reads "on" or "off" in those terms.
- **Tests:** `tests/persist-storage.test.ts` (asks once, says why first, never again after a refusal,
  already-persistent, unsupported); an e2e test of the first download, no second request after a
  reload, and the Settings text.

## 86. Reset and invite links survive a second drawing of their page

- **Problem:** the Forgot password e2e test failed twice in slow CI-style runs with "This link is
  incomplete". Cause: the reset page (and Create account from an invite) removes the token from the
  address bar as soon as it opens (DECISIONS.md #78, #80). Two quick address changes queue two
  `hashchange` events; the first drawing removes the token, and the second drawing reads the cleaned
  address and finds none. A person tapping quickly could hit the same thing.
- **Fix:** `takeToken()` in `src/ui/views/auth.ts` remembers a token taken from the address for
  the rest of the page visit, so a second drawing of the same route still has it. It is forgotten
  once used (password changed, account created) or refused (expired or used link). A reload still
  starts without it, as before.
- **Test:** an e2e test makes both address changes in one go, for a reset link and an invite
  link; it fails without the fix.

## 85. "Why this ID" uses Coarse on phones without WebGL, with the chosen level one tap away

- **Source:** audit item 2B (Sabih chose it).
- **Problem:** "Why this ID" re-runs the model 25, 49 or 97 times (Coarse, Medium, Fine; Medium is
  the default since DECISIONS.md #62). With WebGL a pass is quick. On the WebAssembly or plain
  JavaScript fallback a pass can take seconds, so Medium could keep the phone busy for minutes.
- **Change:** on `wasm` or `cpu`, the default run is Coarse (25 passes); the line under the button
  says so ("This phone runs the model without graphics acceleration…") with an estimated time, and
  a second button runs the level from Settings, also with its time ("Run at Medium (49 passes,
  about 2 min)"). The recording page has the same note and a "Run at …" switch for its per-bird
  buttons. With WebGL nothing changes. Settings › "Why this ID" resolution explains it.
- **Estimate:** passes × the latest single-window pass measured on this phone (or the warm-up pass
  after loading), rounded ("a few seconds", "about 40 s", "about 2 min"); no time is shown when
  nothing was measured. The warm-up pass can be slower than later ones, so early estimates lean high.
- **Already in place (checked, not changed):** every pass disposes its tensors, the worker yields
  between passes, and Cancel works mid-run (`src/model/inference.worker.ts`).
- **Tests:** `tests/why-plan.test.ts`; the WebAssembly e2e test now imports the sample, checks the
  Coarse note and the "Run at Medium" button, and starts and cancels a 25-pass run.

## 87. Audio has its own IndexedDB store, so listing recordings never reads audio

- **Source:** audit item 1a (Sabih chose it).
- **Problem:** recordings and clips kept their audio inside the same row as their details, so
  `listRecordings` and `listClips` read every sound to show a list. Browsers keep a stored Blob on
  disk and hand back a reference, so that was cheap; but where Safari refuses Blobs and the audio is
  stored as bytes (DECISIONS.md #82), every byte of every recording was read into memory.
- **Change:** IndexedDB version 6 adds an `audio` store keyed `rec:<id>` and `clip:<scientific>`.
  New recordings and clips keep their details in `recordings` / `clips` and their audio in `audio`
  (with the same Blob-or-bytes fallback). `listRecordings`, `listClips`, `getRecordingMeta` and
  `getClipMeta` read details only; `getRecording` and `getClip` add the audio for the player,
  re-analysis and export. Pages that only need a name, a date or a confidence use the detail reads.
  Deleting a recording or clip, and "Delete all data", remove the audio too.
- **No data is moved by the upgrade:** rewriting each row's Blob into the new store could hit the
  same Safari refusal and abort the whole upgrade, leaving the app unable to open its database.
  Rows saved before version 6 keep their audio inside and are still read correctly; their details
  are returned without the audio by the list functions.
- **Tests:** `tests/audio-store.test.ts` (details apart from audio, lists without audio, deletes,
  an older row still plays, Delete all data); the migration test now expects version 6 with the
  `audio` store; the Safari-fallback e2e test reads the bytes from the `audio` store.

## 88. No "Rumble Shield": the 150–550 Hz experiment showed the app is better without it

- **Question (Sabih):** would attenuating 150–550 Hz wind and traffic rumble (a fixed 550 Hz cut or
  a dynamic shield) raise BirdNET's confidence enough to build it? Also audit item 3: does the
  150 Hz IIR low-cut's phase shift hurt the real-part STFT features (DECISIONS.md #2)?
- **Test (2026-10-25, not committed):** the app's BirdNET V2.4 weights and `MelSpecLayerSimple`
  in Node; 13 clean windows from 7 species (Lesser Redpoll, Mourning Dove, Eurasian Collared-Dove,
  Great Horned Owl, Northern Cardinal, Black-capped Chickadee, American Robin; xeno-canto
  recordings used locally only); 80–500 Hz brown noise at 0, −12 and −20 dB SNR; five modes: no
  filter, the app's 150 Hz high-pass, a 550 Hz 4th-order high-pass, the brief's dynamic shield
  inside the layer (bins below 550 Hz × 0.15 when 150–550 Hz energy exceeds 1–8 kHz), and the
  same shield before normalisation. Measured: confidence for the correct species.
- **Result:** no mode helps without hurting another group of birds. The 550 Hz cut rescued both
  doves in heavy rumble but cut the Great Horned Owl from 97% to 82% in clean air and the
  Cardinal from 80% to 39% in heavy noise. The dynamic shield wrecked the doves even in clean air
  (Collared Dove 99% → 47%), because a dove's coo sits in 150–550 Hz and triggers it. Songbirds
  stayed above 60% with no filter even at −20 dB. Averaged over all birds, nothing beat no filter
  in clean or moderate (0 dB) conditions; at −12 dB the 550 Hz cut averaged 64% against 56%, all of
  it from the doves while the Cardinal and Chickadee lost; at −20 dB the best gain was 3 points.
- **Decision (Sabih):** not built; the 150 Hz low-cut stays as it is. Audit item 3 closed: the
  app's filter and no filter scored within a few points everywhere, so its phase shift does not
  measurably change confidence.
- **Facts worth keeping:** `normalizeWindow` maps each window's min/max to ±1 in the time domain
  before the spectrum, so loud low rumble sets the scale; the two mel inputs cover 0–3,000 Hz and
  500–15,000 Hz; the app's 150 Hz biquad (Q 1 dB) lifts 150–550 Hz by about 1.5 dB.
- **Limits:** 13 windows; steady synthetic noise, not real gusts or microphone overload.

## 89. "Why this ID" is drawn as darkening plus one outline, not a fill in the species colour

- **Problem (Sabih, Great Horned Owl on an iPhone):** the occlusion result was a fill in the species
  colour with alpha by importance. The spectrogram uses the inferno colour map (black, purple, red,
  orange, yellow), so a pink, red or purple species colour blended into it and the boxes were hard to
  find. The analysed-window wash (the same colour at 18% over the whole window) made it worse.
- **Now (`src/ui/viz/why-overlay.ts`, drawn in `spectrogram.ts`):** every part of the window is
  darkened by how little it mattered (near-black, up to 65%, none on the most important part), so the
  sound the model relied on stays at full brightness. The parts at or above half the biggest drop get
  one outline around them (touching parts share it): a 2.5 px line in the species colour on a 5 px
  near-black edge, which reads on bright and dark areas whatever the colour. The window wash is skipped
  while a result is shown; the colour strip at the top stays.
- **Wording:** the "How to read it" line (`src/ui/why-text.ts`) now describes the outline and the
  darkening; the ID clip card says "(outlined)".
- **Checked:** screenshots of the bundled sample with its own colour (teal) and with a forced pink
  close to the owl's; both outlines are clear. Unit tests in `tests/why-overlay.test.ts`.

## 90. The app names the AI services from the server's list

- **Why (Sabih):** the provider may change (Claude is likely next). The privacy text and How it works named
  Ollama Cloud and Gemini by hand, and How it works was already wrong (it said Gemini only). Generic wording
  would hide which company receives questions, which is what the privacy text is for.
- **Server:** `GET /v1/ai-services` (public, no sign-in) answers `{ services: [...] }`: `AI_PROVIDER_ORDER`
  without the providers that have no key, as labels from `PROVIDER_LABELS` in
  `server/src/providers/index.ts` ("Ollama Cloud", "Google Gemini"). Company and service names only, never a
  model name (those stay in `.env`). A new provider needs a label there.
- **App (`src/api/ai-services.ts`):** asked only when a page that names the services is shown (opening
  What we store, or How it works), at most once per page load; a failure lets the next page ask again. The
  answer is kept in localStorage (`birdbrain.ai-services.v1`) for offline use. Until the app has an answer
  the text says "an AI service". Wording: one service by name, two as "A, or B as backup".
- **Not changed:** the admin cost page stays Gemini-specific (it prices Gemini tokens); a new provider PR
  updates it.

## 91. Anthropic Claude as an `/v1/ask` provider

- **Why (Sabih):** switch the answering model to Claude Sonnet; he has an API key and chose to move
  ahead without a separate test round.
- **How:** a third provider in the existing chain (#49), `anthropic` in `AI_PROVIDER_ORDER`, through
  Anthropic's official TypeScript SDK (`@anthropic-ai/sdk`, pinned to 0.133.0: the newest release more than
  two weeks old). `ANTHROPIC_API_KEY` and `ANTHROPIC_MODEL` come from `.env`; there is no default model, so
  the code names none (a key without a model is a startup error).
- **Request:** `messages.create` with the shared system instruction and prompt, `max_tokens` 4000 (room for
  adaptive thinking; the prompt keeps the answer short), `output_config.effort: "low"` (Anthropic's
  recommendation for chat-style answers), thinking left at the model's default (adaptive on current models),
  no sampling parameters, no SDK retry, 20 s timeout.
- **Outcomes:** `end_turn`/`stop_sequence` answer; `max_tokens` (or context limit) is a cut answer, handled
  like the others (#43); `refusal` fails with kind `refused` so the next provider answers. SDK errors map to
  the existing kinds (timeout, network, rate_limit, auth, server incl. 529 overloaded, bad_request) plus
  `billing` (402).
- **Not used:** Anthropic's server-side refusal fallback (`fallbacks`, beta): on Sonnet 5.5 it retries only
  cyber and frontier-LLM declines, which bird questions don't hit, and the chain already falls back on any
  refusal.
- **Cost:** no monthly cap like Gemini's (#53); the daily question limits (`ASK_DAILY_PER_USER`,
  `ASK_DAILY_GLOBAL`) bound spend. The admin cost page adds an "Est. cost" column for Claude: its token totals
  over 30 days at the list price of `ANTHROPIC_MODEL` from `ANTHROPIC_PRICES` (pricing page read 2026-10-25:
  Sonnet 5.5 $2 / $10 per million input / output tokens). Every prompt token is priced as uncached, so it errs
  high; an unlisted model shows "?".
- **Privacy text:** unchanged code; `GET /v1/ai-services` (#90) names "Anthropic Claude" once it is in the order.
- **Switching (server `.env`):** `ANTHROPIC_API_KEY=…`, `ANTHROPIC_MODEL=claude-sonnet-5-5`,
  `AI_PROVIDER_ORDER=anthropic,gemini` (or `anthropic,ollama,gemini`); then the deploy restarts the container.

## 92. Shorter wording throughout the app

- **Why (Sabih):** wordy descriptions took up much of the screen. Same information, far fewer words;
  the bird text from Wikipedia and the AI answers stay as they are.
- **What:** 136 pieces of text, about 3,860 → 2,270 words (the reviewed list: hints, notes, empty
  states, status lines, confirmations, pop-ups, privacy list, How it works). Button and tab names and
  lines that were already short are unchanged.
- **Privacy list (What we store):** every fact kept, in short form; the unit test checks each one.
- **Dropped on purpose** (Sabih saw the list): "We also emailed you this note" after sign-up; "you are
  signed out" and "listening keeps working" after deleting an account; the last "› Precise Location"
  step (the message names it); "the model would download again"; "the list is bundled with the app";
  "our own FFT"; the low-cut tip in the rumble advice (it is in Settings). The WAV format moved from
  Recordings to How it works.
- **Wrong facts fixed:** How it works said Why this ID was Coarse by default (Medium since #62).
- **Kept on purpose:** the species name on the Why this ID result (more than one bird can be explained
  on one recording).
- **Rule for new text:** docs/DESIGN_GUIDE.md §7 "Length".

## 93. Birds hidden by the location filter are counted, and can be kept as "sound only" sightings

- **Problem (found answering Sabih's question about the range threshold):** while listening live, a bird the
  sound model matched above the confidence minimum but the location model did not expect here (score below
  the species range threshold for this week) vanished: not in the results, not in Recent sightings, not
  saved, and not in the "below your minimum" list either (that list only holds sounds under the minimum).
- **Now (Sabih chose this mix):** Listen counts such birds for the session behind one line, "N birds not
  usual here · show" (under the results; in Focus under the earlier birds). Each shows its best confidence,
  "Not usual here (location filter)" and a **Keep this sighting** button. The main list is unchanged and the
  defaults (current week on, threshold 0.03) stay.
- **Keep:** saves the bird's best window as a normal sighting (time, confidence, position at that window;
  no audio clip), `soundOnly: true` on the detection and its sighting, and treats the species as a sighting
  for the rest of the session (later windows are saved too, also marked). Kept sightings show "Verified by
  sound only, not location: this bird isn’t usually here." on Listen cards, Recent sightings, the sighting
  history and the ID card; "· sound only" on the map card; `location_check = sound only` in CSV and GeoJSON.
- **Not kept:** nothing is saved and nothing reaches Recent sightings (Sabih: a hidden bird is not a
  sighting unless confirmed).
- **Code:** `src/species/sound-only.ts` (wording), `AppController.getNotUsual()` / `keepNotUsual()` and the
  `not-usual` event, `soundOnly` on `DetectionRecord` / `SightingRecord` (no schema change). Saved recordings
  and imports were never location-filtered and are unchanged.
- **Tests:** `tests/sound-only.test.ts`, the CSV test, and an e2e that plays the sample redpoll as the
  microphone with the location set to Sydney: counted, kept, marked, ticked as spotted.

## 94. Welcome screen from the mockup: photo, three lines, Sign in and Create account

- **Input:** a welcome-screen mockup reviewed with Sabih. Its premise ("no welcome on the live site") was
  wrong: a fresh browser on 2026-10-25 showed the welcome card and downloaded nothing. What was new was
  decided item by item.
- **Taken:** two buttons, **Sign in** and **Create account**, straight to `#/signin` / `#/signup`
  (was one button to Settings › Account); a bundled photo (song thrush, Wikimedia Commons, Dion Art,
  CC BY-SA 4.0, credited and linked under it; 25 KB, precached, so nothing is fetched before the visitor
  chooses); the mockup's title, pitch, three icon lines and small print, with the 78 MB download kept in
  the privacy line.
- **Not taken:** "Keep me signed in" (sessions stay as they are); web fonts (system fonts, no Google
  request); the mockup's photo file (no source or licence could be confirmed for it, so the Commons lead
  image of the song thrush article is used instead).
- **Kept on purpose:** the button says **Start identifying**, not the mockup's "Start listening": it
  downloads the model and opens Listen, and listening starts with the next tap there (iOS only lets audio
  start from a tap).
- **Removed:** the "Ready to work offline." notice. On a first visit it appeared before the bird model was
  on the phone; the status pill says when the model is ready.
- **Small phones:** the photo shrinks with the screen height (88–148 px); at 320 × 640 the buttons are
  still one short scroll down.

## 95. Default confidence minimum 70 % for new phones

- **Why (Sabih):** fewer wrong IDs out of the box.
- **What:** `DEFAULT_SETTINGS.threshold` and the auto-save minimum go from 60 % to 70 %. Saved settings
  always carry the threshold, so a phone that has saved any setting keeps its value (usually 60 %); only
  phones with no saved settings start at 70 %. That includes a phone that has used the app but never
  changed a setting, which also moves to 70 %. The old v1→v2 migration of a saved 25 % still lands on
  60 % (`PREVIOUS_DEFAULT_THRESHOLD`), as it did when it shipped.
- **Effect:** live detections between 60 % and 69 % are no longer shown for new users; they appear under
  "sounds below your minimum". The sample clip (Lesser Redpoll ~95 %, Common Redpoll ~80 %) is unaffected.

## 96. Auto-saved clips: a new one only when more confident

- **Why (Sabih):** a common grackle calling for a few minutes filled Recordings with a "Detection window"
  every 30 s at 74–84 %.
- **Now (`src/app/autoclip.ts`):** a bird's first detection at or above the auto-save minimum is saved as
  before; after that, a new clip of the same bird is saved only when it is more confident than its last clip
  this session, and at least 30 s after it (overlapping windows of one call would otherwise each count as
  better). The memory is per listening session. Sightings and detections are recorded exactly as before; only
  the saved audio is thinner. Settings › Recording says so.

## 97. Recordings: one card per bird

- **Why (Sabih):** Recordings listed every auto-saved 3 s clip as its own card ("Detection window: Common
  Grackle" again and again).
- **Now (`src/species/recording-groups.ts`):** one collapsed card per bird (the most confident bird in each
  recording) with its photo, best confidence, "N recordings · latest <time>"; tapping opens its recordings,
  newest first. Auto-saved clips show their time instead of the repeated "Detection window: <bird>" name;
  your own recordings and imports keep their names. Other birds in a recording are listed as "Also: …".
  Recordings with no bird found share one "No bird found" card. Cards are ordered by their newest recording;
  an opened card stays open when a new clip arrives. Nothing is deleted or merged in storage.

## 98. "Share my species list" on the Species tab

- **Why (Sabih):** the switch was buried in Settings › Account › My account.
- **Now:** approved members see the same switch on the Species tab, under the "Spotted by me / Spotted by
  friends" chips, with its hint ("Friends see species and dates only") and status line. It is the same
  component and the same per-account setting as on My account (`sharingRow`), so the two always agree;
  My account keeps it too, with the full consent text. Signed-out, pending or rejected accounts don't see it.

## 99. Listen cards update in place; Wikipedia and Commons text is decoded

- **Why (a tester's report, passed on by Sabih):** while listening the results panel flickered, and
  apostrophes showed as `&#039;` (e.g. "Swainson&#039;s thrush").
- **Flicker:** every analysis window (about every 1.5 s) rebuilt every result card and every Recent
  sightings card, so each photo and members' clip loaded again. Now each species keeps one card
  (`src/ui/keyed.ts`: a pool by scientific name and `syncChildren`, which moves only nodes out of place);
  `resultCard` and `recentGroupCard` return `update()`, which changes only text that changed. A card is
  removed only when its bird leaves the list. A member's saved clip on a card is looked up again on each
  update (`clipSlot`, details first, audio only when the clip is newer) and never swapped while playing. The e2e test counts removed cards while the sample bird
  loops as the microphone: none.
- **Apostrophes:** Wikipedia's `displaytitle` (the species page heading) and the Commons photo credit are
  HTML; the app removed the tags but not the character references. `src/species/html-text.ts` removes tags
  and decodes them; summaries cached by earlier versions are cleaned when read. Checked on 2026-10-27:
  the REST summary for Swainson's thrush sends `Swainson&#039;s thrush`.
- **Found on the way (CI):** after an import, "Analysed N windows" showed before the results were saved, and
  the Recordings list did not redraw when they were, so going straight back could show the new recording under
  "No bird found" until the next visit. "Analysed" now appears after the save, and the list redraws on
  `detections-changed`.

## 100. Extra text folds under one line

- **Why (Sabih):** the Species card and Settings were walls of grey text. Asked for: tick boxes stay, each with
  one line saying what it does; the rest opens by tapping that line or an arrow. Approved from a mockup of
  Species, Settings, My account and the invite on Create account.
- **How:** `foldHint` in `src/ui/components/rows.ts` (a closed `details`, line + ⌄, a 44 px tap target).
  It sits under the label, never inside it, so tapping the explanation never flips the box. Folds start
  closed on every visit.
- **Never folded:** live status and problems: an upload error on "Share my species list", "Persistent
  storage: off", the location status, "Voice processing: …", and Species notes that say why the list
  differs or what to do next (`noteKind: 'status'` in `src/species/list-scope.ts`). The Species count under
  the list shows only when it adds something (cut short, a search).
- **Left alone:** Listen (no tick boxes; its extras are already folded or live status), the delete-account
  wipe box (a destructive step), bird descriptions and AI answers.

## 101. Listen layout bubble

- **Why (Sabih):** switch the Listen layout from the Listen page, not only in Settings. Chose version B of
  three mockups (corner bubble, floating bubble, pill at the top).
- **What:** `src/ui/components/layout-bubble.ts`, a 44 px round button at the bottom right showing the
  current layout's wireframe (the Settings picture, `layoutWireframeSvg`). A tap opens a card upward with the
  three layouts (picture, name, one line, a tick on the current one); a tap switches at once through the
  same `listenLayout` setting, so Settings agrees. Escape, a tap outside or a choice closes it; arrow keys move.
- **Only before and after listening (Sabih's choice):** hidden while listening or paused, so it is never next
  to Stop. It sits above the tab bar, or above the dock / Start bar when the layout shows one
  (`--bubble-lift`, the dock's height, from the existing ResizeObserver). The page gets 56 px of room at the
  end so the last item can scroll clear of it.
- **Known cost:** it floats over the right edge of whatever is under it in the Ready state.

## 102. A kept "not usual here" bird is saved to Recordings too

- **Why (Sabih):** a bird kept with "Keep this sighting" showed on the Species list but not in Recordings.
- **Cause:** windows the location filter hid never reached the clip auto-save, and by the time of the tap the
  audio was gone, so `keepNotUsual` saved the sighting with no recording.
- **Now:** with auto-save on, the controller keeps the raw 3 s of each hidden bird's best window for the
  session (one per species, cleared when listening starts again), and Keep saves it as an auto-saved clip
  named like the others, linked to the sound-only sighting. A clip that can't be stored never costs the
  sighting. With auto-save off, nothing changes. Not retroactive: birds kept before this have no audio to save.

## 103. A one-line location banner while listening

- **Why (Sabih):** while listening, say that the location is taken into account, so a strong sound match can
  still be held back. As small as possible; approved from a mockup of all three layouts.
- **Wording** (`locationBanner` in `src/species/sound-only.ts`, one line at 320 px): "Birds not usual here are
  held back"; with held-back birds "Not usual here: 2 · show"; while GPS looks "Finding your location…"; and,
  grey, "No location: every species can show" when the filter does nothing (denied, no fix, or turned off).
  No "Location on": it is the default, so the words say what the filter does instead (Sabih's call).
- **Where:** only while listening. Consolidated: inside the panel above Stop and Record. Bottom dock: above the
  cards. Focus: above the bird. The count opens the same list with "Keep this sighting" (and scrolls to it);
  the rest of the pill opens Settings. It replaces the "N birds not usual here · show" line while listening;
  that line comes back after Stop, so held-back birds can still be kept then.

## 104. A recording with no confident match: saved as analysed, and it explains itself

- **Why (UI/UX audit, Oct 31, findings 1 and 5; verified in the code):** an analysed recording kept only the
  birds above the minimum. With none, reopening it said "Not analysed yet", and right after the analysis "Why
  this ID" said "Analyse the recording first". The no-match screen said only "Nothing above the threshold".
- **Now:** the state comes from `rec.analyzedAt`, so an analysed recording never says it isn't. A no-match says
  "No confident match", then either "It heard something, but no bird reached your minimum of 70%. Closest:
  A 45%, B 31%. Not sure enough to name." or "Nothing came close to your minimum of 70%", a tip ("move closer and
  record for longer, 20 to 30 seconds") and one button, "Try a longer recording" (to Listen). The closest guesses
  (best per species under the minimum, at least 10%, top 3; `src/species/no-match.ts`) are saved with the
  recording (`closest`), so reopening shows the same thing. Why this ID and About this bird say there is nothing
  to explain or look up.
- **Not done:** the audit's "a thrush-like song" (family-level wording). BirdNET scores species, not families, so
  the closest names are given as species with their scores.

## 105. Species with no location: one banner, "Use my location", and "Pick a place" by name

- **Why (UI/UX audit finding 2, verified; option A chosen by Sabih from a mockup):** with location denied the
  list became all 6,509 species, the note said "Enter coordinates manually in Settings", "Show all species" sat
  greyed out with no reason, and nothing asked for location again.
- **Now** (`src/ui/components/location-recovery.ts`): one banner, "Showing every species in the world. Share your
  location, or pick a place, to see the birds found there.", with **Use my location** (switches to GPS and asks
  again) and **Pick a place**. If the phone keeps refusing it says so and gives the Safari steps ("aA" › Website
  Settings › Location) and the Chrome ones (iPhone Settings › Apps › Chrome › Location; not yet checked on a
  device). A picked place becomes the manual location (`manualPlace` setting, cleared when coordinates are typed
  in Settings) and shows as "📍 Ithaca, New York · change". The old coordinates note is hidden while the banner
  shows, and "Show all species" is hidden while there is no local list.
- **Place search** (`src/geo/place-search.ts`): Nominatim `/search`, only when Search is pressed, because the usage
  policy forbids search-as-you-type from a client ("you must not implement such a service on the client side");
  at least 1.1 s between requests; answers cached 180 days in the `wiki` store (`geosearch:`). What is sent: the
  typed name. What we store says so.

## 106. Small fixes from the UI/UX audit (findings 6, 8, 10, 11, 12)

Each finding was checked against the code first.
- **Back links (8):** Sign in, Create account and the other account pages said "‹ Settings" wherever they were opened
  from. Now "‹ Back" returns to the previous page in the app (`goBack` in `src/ui/router.ts`), or to Settings ›
  Account when the page was opened directly (an emailed link), so Back never leaves the app.
- **"What we store" once (10):** signed out, it appeared under Account and at the end of Settings. The Account card
  keeps its one line; the full list stays at the end (and on the Create account page).
- **Storage, one truthful state (11):** after the first download the app said "Asking your browser to keep…" and
  never what the browser decided, while Settings could say "off". It now also says the outcome
  (`persistOutcomeText`), in the same words as Settings.
- **Species ID card (12):** "No sightings of this species yet" sat under a friend's sighting. The card is about this
  phone's sightings, so it now says "You haven't recorded it on this phone yet."
- **Map (6):** "Loading map…" instead of a blank box until the tiles arrive (or why they don't), and an empty map
  says "No sightings with a location yet" on the map itself with one button, "Listen now". The map already opened
  on the person's area when it has a location; the world view is only for no location, so that part was not
  changed.

## 107. The birds heard this session stay on Listen when you leave it

- **Why (Listen layouts audit, Nov 1; verified in the code):** Listen kept the birds it showed in the view itself,
  so visiting another tab, or changing the layout in Settings, built a new view with none, while the microphone
  kept listening. (The layout bubble kept them because it changes the layout without leaving the page.)
- **Now:** the controller keeps them (`getSessionHits`, `getLastWindow`), recorded as each window is published and
  when a "not usual here" bird is kept, capped at 400 hits; Listen draws from there whenever it opens. Kept for the
  page's life, as the view did when it was never left (so Stop keeps the birds, #83).

## 108. Listen: one plain status line instead of three pills; the dock tip; Focus gets the sample clip

- **Why (Listen layouts audit, Nov 1; Sabih chose 2A and 5A):** under Start listening, three pill-shaped chips (a plus
  code, "Week 41 birds", "Min. 70%") looked like buttons, but two did nothing and one was a hidden link to
  Settings, and they used codes, not words. Bottom dock showed no status at all; Focus had no sample clip.
- **Now** (`src/app/status-line.ts`): one line of small grey text before listening, the same in every layout:
  "Near Johnston · October birds · Only matches 70% or more", or "No location · All year · Only matches 70% or
  more" with a real link, "Turn on location to filter for your area ›". The month is only the word: the filter
  still uses BirdNET's 48 weeks. With a place picked by name (#105), that name is used.
- **The town:** the position rounded to 2 decimals (~1 km) is reverse-geocoded once through the existing Nominatim
  queue (`geocoder.lookup`, 1.1 s spacing, cached 180 days under `geocode:near:<lat>,<lon>`), and only while Listen is
  open. Until it answers (or offline) the line says "Your area". What we store says so.
- **Bottom dock** shows the state's tip ("Point the bottom of your phone toward the sound.") until the first bird.
  **Focus** has the status line and "Try the sample clip" on its Start page, and under the bird afterwards.

## 109. Listen: "See the sound" with captions behind ⓘ; the 1–7 steps move to Help; no Recent dropdown in Consolidated; words on Focus's card; Bottom dock cards open

- **Why (Listen layouts audit, Nov 1; Sabih chose 3A, 4A, 5A, 6A, then the ⓘ idea for the captions):** the four live
  views (steps, waveform, spectrogram, confidence chart) did not fit between the header and the Stop bar on an
  iPhone, mostly because of three always-on captions and a numbered 1–7 list. Consolidated repeated its result
  cards in a "Recent sightings" dropdown. Focus's big card showed a percentage only. Bottom dock's sighting cards
  opened closed, so the detections took a tap each.
- **Now:** the fold is called "See the sound". Its title row holds "● Listening" (while the mic is on), an ⓘ
  button ("What am I seeing?") and "Hide ⌃"; the captions sit in one panel under the pictures, closed each time
  Listen opens, with "How BirdNET decides ›". The numbered steps and the limits line live on Help
  (`#/help`, section `how-birdnet-decides`), and Listen keeps one "How BirdNET decides ›" link. The step chips, the
  three pictures and the legend are unchanged. With three or more birds the legend wraps, so Bottom dock and Focus
  can still push the chart's bottom under the Stop bar.
- **Follow-up (Sabih, Nov 1, iPhone screenshot):** the ⓘ sat on top of "● Listening" while listening, and the line
  repeated the header's own "Listening". The title row now holds only the title, ⓘ and Hide.
- **Consolidated** shows the result cards only (they are the list). **Bottom dock**'s sighting cards start open; a
  tap closes one. **Focus**'s big card reads "Very likely · best 93%": 90% and up Very likely, 70–89% Likely, else
  Possible (`confidenceWords`, judged on the rounded percentage shown so the two always agree). These words describe
  BirdNET's score, not a calibrated probability.

## 110. BirdAmp Hybrid: a Winamp-style Listen layout for approved members

- **Why (Sabih, Nov 1):** a fun opt-in layout from the BirdAmp design doc: the classic player window on top, the
  Library's tabs and rows below, a confidence strip between them. Chosen from the iPhone mockups: **3A** approved
  members only; **1A** a real pause; **2B** library tabs HEARD / TODAY / ALL BIRDS / NEAR YOU; the header and tab bar
  wear the skin, but only on Listen while BirdAmp is the layout (Recordings, Species, Map and Settings keep the normal
  look); the supplied gold bolt on a white tile is its picker icon.
- **Members only:** the fourth tile (Settings › Listen layout) and bubble row show for approved members. Signed out
  or waiting for approval, a saved BirdAmp choice shows Focus (`effectiveLayout`, `src/app/access.ts`); the choice is
  kept, so signing in brings it back.
- **Presentation only** (`src/ui/birdamp/`): the same waveform, spectrogram and confidence canvases are moved in, not
  copied; the same session birds, Stop and sample clip. LCD readouts are real values only: the session clock, the
  newest bird in the marquee with its confidence words (#109), "48K · MONO · BIRDNET V2.4" plus the spectrogram's own
  dB range, "Sample analysed in N ms". The waveform gain is an LED meter (display only, BirdNET auto-scales it); the
  area line is the status line (#108), edited in Settings. EQ / PL show or hide the Confidence and Library windows.
  PREV / NEXT step the marquee through this session's birds. The step chips are left out (as in the mockup).
- **Pause (1A, `AppController.pauseListening`):** the microphone, GPS and wake lock are released and nothing is
  analysed, but the session stays: the clock holds (amber PAUSED), and Listen carries on with the same birds and
  session id; Stop ends it. A recording in progress is saved, as Stop does. The engine restarts its sample count, so
  window times count from the new stretch and the clip ring starts afresh; the confidence chart and spectrogram marks
  carry on from where they were.
- **Windows:** each has ⠿ (drag, or focus and ↑/↓), _ (strip; the player's is the windowshade mini-player with clock,
  bird and ▶ ❚❚ ■), ▢ (full size) and × (closed; a "Windows hidden" bar brings it back). Order and state are saved per
  phone (`birdbrain.birdamp.v1`).
- **Library:** HEARD = this session (`groupRecent`); TODAY and ALL BIRDS = saved sightings on this phone, one row per
  species; NEAR YOU = the Species tab's local list, alphabetical, ✓ when spotted (no "yard list": the app has no home
  place). Rows link to the species page, 44 pt+, newest first, no durations. Up to 120 rows; search narrows.
- **Limits:** LCD spec text is about 9–10 pt on a phone. With the full player open no Library row fits on an iPhone
  screen; minimising the player gives the birds the room (as the design doc intends). The skin is dark in both themes.

## 111. BirdAmp, closer to classic Winamp 2.x

- **Why (Sabih, Nov 1):** "as true to the Winamp media player look and design philosophy as can be integrated";
  the before/after mockup was approved.
- **Now:** gold ridged stripes either side of a centred title on every window; the windows dock (no gaps, square
  corners) like Winamp's snapped main window, equalizer and playlist; the main window puts the play-state symbol and
  big clock over the oscilloscope (the live waveform) on the left, and the scrolling title with *** separators, LCD
  info boxes (48 kHz, BirdNET 2.4, MONO lit, STEREO dim; all true) and a volume-style meter on the right. The meter
  shows the mic level with the automatic gain written on it, with no knob: display only. One row of flat keys with EQ
  and PL beside them; the small words under the icons stay for the plain-language rule (Winamp has none). The
  Library is the **BirdAmp Playlist**, drawn like Winamp's playlist editor: green on black, the bird in the marquee in
  white on a navy bar, the percentage where the track length goes, and a foot with search and a total box ("2 birds ·
  5 det") where Winamp shows total time; an empty list says why. Windowshade turns the whole window into one thin bar
  (the player keeps clock, bird and ▶ ❚❚ ■; ▢ restores). The dB range is no longer repeated on the LCD: the
  spectrogram prints it.
- **Left out:** controls with no job here (seek bar, volume and balance knobs, shuffle and repeat, the clutterbar, the
  playlist's ADD / REM / SEL / MISC, the 10-band EQ sliders) and a bitmap pixel font. The navy selection colour is an
  example value from a published skin guide, not confirmed as Winamp's shipped default.
- **At 320 px** the info boxes take two lines; at iPhone widths (390–430 px) one.

## 112. What's new: a quiet strip on Listen that opens swipe cards, once per person

- **Why (Sabih, Nov 1–2):** tell new and returning people about new features, fixes and what is coming, starting
  with BirdAmp for November, without showing the same thing again and again. Chosen from the mockups: **B + C** (a
  one-line strip on Listen whose "See ›" opens swipe cards), the per-audience wording as drawn, **option 1** for
  "Don't show me this again" (it turns all later pop-ups off; the Settings page has a switch to turn them back on),
  and **option 2** for brand-new visitors (the strip appears on Listen right after the welcome screen).
- **Entries** live in one list (`src/app/whats-new.ts`, `WHATS_NEW`, newest first): id, first day and the day after
  the last (the phone's calendar), kind (new / fixed / coming), the strip's words and cards per audience
  (signed out: three cards ending in Create free account / Sign in; waiting for approval: "BirdAmp is on its way";
  member: "BirdAmp is here" with Try BirdAmp / Keep my layout). BirdAmp runs 1–30 November; members already on
  BirdAmp are not shown it.
- **Not twice:** an announcement counts as seen the moment its strip appears; at most one strip per visit, the
  newest unseen; never over the welcome or while listening (or BirdAmp-paused); after its last day it only appears
  in Settings › What's new, which has a dot until opened. Seen ids and the switch live on the phone
  (`birdbrain.whatsnew.v1`) and, when signed in, on the account (`GET/POST /v1/me/whats-new`, table
  `whats_new_state`, ids only; removed with the account, #50). The two copies merge (every seen id; off if either is
  off); Listen waits at most 1.5 s for the account's copy and never stalls on it.
- **Known limit:** a signed-out iPhone user in a Safari tab who stays away 7+ days may see a strip once more: Safari
  can clear a site's storage after 7 days of Safari use without a visit (home-screen installs keep it).
- **Picture:** the BirdAmp card uses a screenshot of the built app (`src/assets/whats-new-birdamp.jpg`, 60 KB).

## 113. Listen links get 44 px tap areas (from the Nov 4 Listen redesign audit)

- **Why:** the audit (signed in, model not loaded, ~840 px) found text links too small to tap reliably. Measured:
  "How BirdNET decides ›" and "Turn on location to filter for your area ›" were 17 px tall at 390 px, the BirdNET and
  licence credit links 39 px, against DESIGN_GUIDE.md's 44 × 44 px.
- **Now:** "How BirdNET decides ›" is a 44 px row; the inline links in the status line and the credit keep the
  sentence's layout and get vertical padding, which widens only the tap area. The new test also caught See the sound's
  ⓘ (32 px since #109): it is now 44 × 44, still centred on the title row. An e2e test checks every link and button
  on Listen before listening is at least 44 px tall at 390 and 840 px.
- **Not acted on from the same audit (checked against the app):** the "floating button with no name" is the layout
  bubble, which is named ("Listen layout: Focus. Change") and 44 px; the model download already shows a progress bar
  and MB count once it starts (#70, not seen by a read-only audit); the layout menu already has a picture and a line
  per layout. The audit's "Install app" pill, BirdAmp description and desktop two-column layout rest on those misreadings
  or are larger choices for Sabih.

## 114. The Help page lights no tab

- **Why (Listen audit, Nov 4; Sabih chose option 1 from the mockup, Nov 6):** Help counted as part of Settings because
  it was first reached only from Settings › About; since #109 it is also linked from Listen ("How BirdNET decides ›"),
  so Settings lighting up there was misleading.
- **Now:** on `#/help` no tab in the bottom bar is lit. Every other page keeps its tab (What's new, account and admin
  pages still light Settings).

## 115. Header pill says "Not loaded" before the model is downloaded

- **Why (Listen audit, Nov 4; Sabih chose option 2 from the mockup, Nov 6):** before the download, "Model not loaded"
  appeared twice on Listen, in the header pill and as the heading.
- **Now:** the pill reads "Not loaded" in that state, on every tab; Listen's heading keeps "Model not loaded". The error
  state's pill ("Model not loaded", with the reason below) is unchanged. At iPhone width the app name now fits on one
  line in that state.

## 116. "Try the sample clip" says it downloads the model first

- **Why (Listen audit, Nov 4; Sabih chose option 2, Nov 6):** on a phone without the model, the sample clip starts the
  78 MB download, but said so only after the tap ("Loading the model, then the sample…").
- **Now:** while the model is not on the phone (Listen's "Model not loaded" state) a small grey line under the button
  reads "Downloads the 78 MB model first"; it goes once the model is there or downloading. Same in every layout that
  shows the button (BirdAmp's Sample key keeps its word only).

## 117. The "Try the sample clip" demo is removed

- **Why (Sabih, Nov 6):** "It doesn't work very well. Disable it altogether." One 3 s clip, analysed once and not
  saved, did not show what listening does, and on a phone without the model it started the 78 MB download.
- **Now:** no sample button on Listen in any layout, no line under it (#116 is undone), no Sample key on BirdAmp's
  player (its transport is Prev / Listen / Pause / Stop / Next, then EQ / PL) and no "Sample analysed in N ms" readout;
  `AppController.analyzeDemoClip` and the `ephemeral` result flag are gone. Start listening and Import (Recordings)
  are the identifying actions.
- **Kept:** `public/samples/birdnet-sample.wav` stays, only as the e2e tests' fake microphone (Playwright plays it on a
  loop for every test now); it is not precached and nothing in the app links to it.

## 118. The page scrolls inside the app, not in the browser

- **Why (Sabih, Nov 7, Chrome on iPhone; not in Safari):** Chrome let the page scroll past its end into blank space and
  drew the "fixed" tab bar mid-screen (the bug first seen Oct 28, left alone on Nov 1 because the only fixes were
  Chrome-only). Sabih: "just go ahead and build it, if I don't like it we can reverse it."
- **Now:** the document is exactly the screen (`body` 100dvh, overflow hidden). The header sits at the top, the tab
  bar at the bottom, and only `.app-scroll` between them scrolls (`src/ui/app.ts`; new routes reset its scroll, as
  `window.scrollTo` did). Same in every browser, so no browser sniffing.
- **Trade-offs:** in Safari the address bar no longer shrinks while scrolling, and tapping the status bar no longer
  jumps to the top. Reversing is one revert of this change.
- **Tests:** a new e2e test checks the document cannot scroll, the header and tab bar stay at the screen edges, and the
  last item ends just above the tab bar on Listen, Species, Settings and Recordings. Every "nothing wider than the
  screen" check now also measures `.app-scroll`, which is where content would overflow now.
- **Found by the stricter check:** User management's delete confirmation let a long email run ~55 px past a 320 px
  screen; the confirmation panel now wraps long words.

## 119. BirdAmp gets a ● REC key where Sample was

- **Why (Sabih, Nov 8):** the Sample key went with the sample clip (#117); of the options for the free slot (keep five
  wider keys, ● REC, ⏏ OPEN) Sabih chose ● REC. It fills a real gap: the other layouts have "● Record" next to Stop,
  BirdAmp had no way to save what the mic hears.
- **Now:** the transport is Prev / Listen / Pause / Stop / Next / ● REC, then EQ / PL. REC works only while listening
  (it is greyed out otherwise); a tap starts the same recording as the panel's "● Record", the key turns dark red with a
  pulsing dot and shows the recording's time instead of "Rec", and a second tap saves it to Recordings with the usual
  "Saved …" note. Pause and Stop save a recording in progress, as they always did. Reduced motion: no pulse.

## 120. Anonymous usage counts to PostHog, without asking (Version 2)

- **Why (Sabih, Nov 10):** to see which screens and layouts get used and what breaks. Of the two versions mocked up
  (a consent card with a lasting ID, or no card and nothing on the phone) Sabih chose "Version 2, don't ask". The app
  is used mostly in the US and Canada; no US law found asks for consent for this at the app's size, PIPEDA accepts
  implied consent for non-sensitive data explained plainly, and Quebec's Law 25 (tracking that can identify, locate or
  profile must start off) is the reason there is no ID at all. Not legal advice; sources in the Nov 10 conversation.
- **Now:** `src/app/usage-counts.ts` is the whole client, about 4 KB minified (2 KB gzipped), instead of posthog-js (~330 KB minified, which also
  loads remote scripts the CSP forbids). It posts single events to `${VITE_POSTHOG_HOST}/i/v0/e/` (default
  `https://us.i.posthog.com`, in `connect-src`) with `distinct_id: "$posthog_cookieless"`, `$cookieless_mode: true`
  and `$process_person_profile: false`. PostHog's cookieless server hash mode (project setting "Enable cookieless
  tracking", required, or the events are dropped) hashes IP + user agent + host with a daily salt, then deletes the IP
  and the user agent (`nodejs/src/ingestion/common/cookieless/cookieless-manager.ts` in PostHog's repo, read Nov 10). A
  phone counts once per day and is never recognised the next day; GeoIP is off in this mode, so the phone's time zone
  is the only hint of region.
- **What is sent** (`SCHEMA`, checked again before every send, so nothing else can slip in): page views by route name
  only (`#/species-detail`, never the species, a record id or a link token); listen started / stopped (layout, seconds,
  number of birds, windows, skipped); model loaded (backend, seconds, from cache) or failed (unsupported or not);
  microphone problem (its kind); layout changed; recording saved (seconds). With each: browser, OS and device type
  worked out on the phone, the raw user agent for the hash, the host, viewport width to 10 px, time zone, the referring
  host on page views, and `audience` (signed-out / pending / member / admin, so Sabih can leave his own use out).
  **Never sent:** audio, GPS position, bird names, email, what members ask. That sentence is on Settings › Privacy
  as Sabih asked, and in What we store.
- **Off when:** the build has no `VITE_POSTHOG_KEY` (the project token, public by design; set in Vercel), the
  Settings › Privacy switch "Anonymous usage counts" is off (`usageCounts`, on by default), the browser sends Global
  Privacy Control or Do Not Track (the switch then shows off and says why), or the phone is offline. Since Nov 10 also when
  `navigator.webdriver` is true (test tools and many crawlers): the first live numbers were three such desktop
  visits in UTC, and four "Couldn't run" from crawlers without audio. e2e plays a person by overriding it. Nothing is stored
  for the counts; the switch itself is an ordinary setting.
- **Tests:** `tests/usage-counts.test.ts` (no key / off / GPC send nothing; the exact body; bird names, positions,
  emails and questions dropped even when forced in; device names; the controller's events, including a BirdAmp
  pause); e2e (CI builds with a stand-in key and `VITE_POSTHOG_HOST=/__usage`, the test catches the posts: a heard
  bird's name never appears, no cookie, no PostHog storage, nothing after the switch goes off).
- **Next:** Admin › Usage (mockups approved Nov 10) reads the counts through the server with a read-only key in
  `/opt/birdbrain/.env`, once the PostHog project is set up.

## 121. Admin › Usage: the counts read back from PostHog, inside the app

- **Why (Sabih, Nov 10):** to review the usage counts (#120) in the admin area instead of signing in to PostHog.
  The phone and desktop mockups were approved the same day.
- **Now:** `#/admin/usage`, linked from User management next to Ask costs. The page asks our server
  (`GET /v1/admin/usage?range=today|7d|30d`, admin only); the server asks PostHog's query API
  (`POST {POSTHOG_APP_HOST}/api/projects/{POSTHOG_PROJECT_ID}/query/`, HogQL) with a personal API key that has only
  query read access, from `/opt/birdbrain/.env`. The page never talks to PostHog and never sees the key.
  - Four fixed questions (`server/src/usage-stats.ts`): tiles, the 30-day daily series (shared by the ranges),
    breakdowns (one `UNION ALL`), model load times. Only the range changes them, from a fixed list; all of them
    keep to `$lib = 'birdbrain-web'` and leave out `audience = 'admin'` (Sabih's own use). Asked one after another
    (PostHog runs 3 at once), each cached 15 minutes: at most 40 an hour, under the oldest limit of 120.
  - A part PostHog fails to answer shows "Couldn't load" on its card; after a good answer a failure serves the old
    one, marked; with nothing at all the route answers 502 and the page offers "Try again". PostHog's strings are cut
    to 60 characters and its numbers coerced before they leave the server; the page renders them as text.
  - Without both `POSTHOG_PERSONAL_API_KEY` and `POSTHOG_PROJECT_ID` the route answers `{ configured: false }` and the
    page says what to add. `POSTHOG_APP_HOST` defaults to `https://us.posthog.com`.
  - Labels (`src/ui/usage-labels.ts`): routes grouped like the tabs; "iPhone Safari", "Android Chrome", "Desktop";
    IANA time zones to US and Canadian regions, the rest "Other".
- **Project:** PostHog's free plan allows one project, so the app uses the existing project 456272, renamed
  "Sabih's Birdbrain" (Nov 10); old flags and dashboards from an earlier app stay in it, unused. The `$lib` filter
  keeps them out of these numbers.
- **Unverified until the first live load:** the HogQL itself. The tests use a fake PostHog; if a question is
  rejected, the server log says `[usage] PostHog query <name> failed: HTTP …` and only that card is empty.

## 122. Desktop: tabs in the header, two columns on Listen

- **Why (Sabih, Nov 9–10):** on a computer the phone layout left most of the screen empty. Of the mockups, Sabih
  chose the two-column Listen with the tabs moved into the header (1-B).
- **Now, from 1024 px wide** (`WIDE_SCREEN` in `src/ui/app.ts`, the same width as the CSS):
  - The same `<nav class="tabs">` moves into the header, between the title and the status pill (`tabs-top`); it
    goes back to the bottom bar when the window narrows. `--tab-h` is 0, so the dock, Focus's panel and the layout
    bubble sit at the bottom of the screen.
  - Consolidated and Bottom dock (`listen-two`): controls, See the sound and the links on the left; the result
    cards (`.listen-side`, plus Recent sightings in Dock) on the right; the BirdNET credit under both. Five auto
    rows and one `1fr` row keep the left blocks together however tall the right column grows (Chrome already did
    so without it; the rule makes it explicit, and e2e checks it).
  - The dock bar is centred, at most 1200 px. BirdAmp puts its Playlist beside the player and Confidence windows.
  - Focus stays one column, as in the approved mockup. Phones are unchanged.
- **Tests:** e2e at 1024, 1280 and 1440 px (tabs in the header with 44 px targets, two columns, no sideways scroll,
  a 2,400 px right column leaves the left blocks in place, Dock and Focus), then back to 390 px.

## 123. Default confidence minimum back to 60 %

- **Why (Sabih, Nov 13):** "Set the default detection score to 60 for all users, especially new ones. The ones that
  have already updated their settings, let them be." This reverses #95 for the detection minimum.
- **Now:** `DEFAULT_SETTINGS.threshold` is 0.6, so new phones start at 60 %. Settings version 5 moves a saved 70 % to
  60 % once (`DEFAULT_70_THRESHOLD`): the app stores the whole settings object on any change, so a phone that never
  touched the slider has 70 % saved, and that is the case to move. Any other saved value (55 %, 80 %, …) was chosen and
  stays; after the migration 70 % is a choice again and stays too. A phone where someone picked exactly 70 % between
  Oct 25 and Nov 13 also moves to 60 %: the app kept no record of whether the slider was touched, so the two cannot be
  told apart.
- **Unchanged:** the auto-save bar for "Detection window" clips stays at 70 % (#95, #96); it is never below the
  detection minimum. The confidence words (`LIKELY = 0.7` in `src/ui/confidence-text.ts`) are labels, not the minimum.

## 124. Auto-save bar back to 60 % too

- **Why (Sabih, Nov 13):** "set the auto-save to 60 too", after #123 moved the detection minimum back to 60 %.
- **Now:** `DEFAULT_SETTINGS.autoSaveMinConfidence` is 0.6. Settings version 6 moves a saved 70 % auto-save bar (its
  default since Oct 25, #95, saved with every settings change) to 60 % once; any other value stays, and after the
  move 70 % is a choice again. The bar is still never below the detection minimum, so a phone at 80 % keeps saving
  from 80 %. The same caveat as #123: a deliberately chosen 70 % made before today also moves.
- **Effect:** live detections from 60 % to 69 % now save their 3 s "Detection window" clip as well, still only when
  more confident than the last one saved for that bird (#96), so Recordings may fill a little faster.

## 125. What we store names Wikimedia's cookies

- **Why (Sabih, Nov 13):** CI showed that bird photos leave Wikimedia cookies on the phone, and What we store did not
  say so.
- **Checked on the live app (Nov 13, headless Chromium):** a species page loads its photo from `thumb.wikimedia.org`,
  which sets `NetworkProbeLimit` (1 hour) and `WMF-Uniq` (1 year, `SameSite=None`). The Wikipedia text comes from
  `en.wikipedia.org` by `fetch` without credentials, so its `Set-Cookie` headers are ignored and nothing is kept.
- **Now:** "Only on this phone" in What we store says: "Bird photos load from Wikimedia, which sees each request like
  any website and may leave its own cookies on this phone (one lasts a year). They are Wikimedia’s, not ours, and
  some browsers block them." No code change to the photos themselves.

## 126. ⇅ Flip: turn the screen for pointing the phone at a bird

- **Why (Sabih, Nov 15):** people point the bottom of the phone (where most phones have a microphone) at the bird,
  which holds the screen upside down for them. Of the mockups (A Flip button, B automatic with the motion sensor,
  C a simpler pointing view), Sabih chose A, plus a bubble during listening that shows for 3 seconds (mockup approved
  the same day). Web pages cannot lock or set the screen orientation on iPhone (Safari has no
  `screen.orientation.lock`), so the app turns itself. Which physical microphone Safari records from is not
  documented; the feature does not depend on it.
- **Now:** `src/ui/flip.ts`.
  - ⇅ Flip sits next to Record on the listening panel (Consolidated, Focus), in the bar next to Stop (Bottom dock) and
    beside ● REC in BirdAmp (on narrow phones BirdAmp's EQ and PL take their own row so the seven keys stay ~37 px
    wide). It shows only while listening; tapping sets `html[data-flipped="true"]`, which turns `.app` 180° and swaps
    the safe-area insets (the Dynamic Island and home bar change ends). "⇅ Flipped" (pressed) turns it back.
  - It stays through a BirdAmp pause and turns back when listening stops (`src/ui/app.ts`). From 1024 px there is no
    Flip and no bubble: a computer is not pointed at birds.
  - The bubble: once per fresh start (not BirdAmp's carry-on), a `role="status"` line "Pointing the bottom at a bird?
    Tap ⇅ Flip to turn the screen." points at the button for 3 s, fading over the last 300 ms (no motion with reduced
    motion). Above a low panel (Focus, Dock) or under a button in the top half (Consolidated, BirdAmp), never over the
    timer. Gone early on any tap or scroll, or when the screen flips; it never takes a tap itself.
  - The usage counts get `screen_flipped` with the layout only (#120); Settings › Privacy and What we store say so.
- **Checked here (Chromium):** taps hit the right buttons on the turned screen, and touch scrolling follows the finger
  as the person sees it (a drag "up" in their view scrolls down, as when upright). **Not checked:** Safari on iPhone,
  where scrolling a rotated page and the safe areas must be tried on a device.
- **Tests:** `tests/flip.test.ts` (words, bubble placement, the count); e2e (bubble shows and leaves within ~3 s, tap
  dismisses it, the turn and turn-back, Stop through the turned screen, header and tabs swap ends, Dock, BirdAmp
  through Pause, none at 1280 px, 320 px without sideways scroll).

## 127. Shared bird lists merge; only a deletion or turning sharing off removes a bird

- **Why (Nov 17):** Kristopher's 2 shared birds disappeared. The nightly backups showed them every night to Nov 15
  and gone from Nov 16 (03:15 UTC copies); nginx showed two `POST /v1/me/species` (00:11 and 01:07 UTC, Nov 16) and no
  `/clear`. Each upload replaced the whole stored list, so a phone with no birds (cleared data, a new device, storage
  the browser emptied) silently emptied what friends see. Ellie's and Anam's lists were empty in every backup back to
  Nov 3. Of the options (ask before shrinking, merge, a list per device, warnings), Sabih chose B: merge.
- **Server:** `POST /v1/me/species` now merges (`mergeSharedSpecies`): new birds are added, a last-seen day only
  moves later, and nothing is removed; the answer's `count` is the stored total. New `POST /v1/me/species/remove`
  (`{ species: [scientific…] }`, up to 2,000, the large body limit) takes named birds off the caller's own list.
  `/clear` (turning sharing off) still removes everything at once.
- **App (`src/species/sharing.ts`):** each phone remembers, per user, the birds it last shared
  (`birdbrain.share.v1:<id>:sent`). Before an upload, birds it shared before and no longer has at all are removed by
  name (`speciesToRemove`), so deleting a bird's recordings still takes it off. Nothing is removed when the phone has no
  birds at all, when nothing was recorded as sent (a new device, a cleared browser), after Settings › "Delete all
  recordings and detections" (`forgetSent()` first), or after turning sharing off and on.
- **Known edges:** deleting the very last bird on a phone leaves it shared until sharing is turned off; with two
  devices, a bird deleted on one comes back when the other (which still has it) uploads. Phones still running the
  old app keep sending full lists, which now merge (their deletions do not reach friends until they update).
- **Not done:** restoring Kristopher's 2 birds from the Nov 15 backup; that would undo a deletion he may have meant.
- **Text:** What we store › If sharing is on says clearing the phone or a new device keeps the list.

## 128. Account button in the header; model status in the Start card; share banner on Species

- **Why (Sabih, Nov 18):** a way to sign up or sign in from every screen, and a reason to: sharing sightings with
  friends. The mockups were approved with wording B for the button.
- **Header (`src/ui/components/account-button.ts`):** where the model pill was. Signed out: "Sign up / Sign in"
  (to `#/signup`, which links to Sign in). Approved: the initial and display name (to My account; on phones up to
  360 px and in BirdAmp's skin, the initial only). Waiting for approval: "Waiting" (to My account). Never the email.
  On a computer it sits after the tabs.
- **Model status:** shown under "Ready" in the Start card on Listen (`card-model-status`, same words and tone as
  before). The header pill stays in the DOM as a screen-reader `role="status"` (`sr-only`), and is shown only in
  BirdAmp's skin as its LIVE / PAUSED / READY light. Other tabs no longer show the model status.
- **Species banner (`src/ui/components/share-banner.ts`):** signed out only: "Share your birds with friends", "Friends see which birds you’ve spotted, and you see theirs." (two lines on a
  phone; Sabih, Nov 18), Create free
  account and Sign in. × hides it on this phone for good (`birdbrain.sharebanner.v1`).
- **Tests:** `tests/account-button.test.ts`; e2e for the button states, the card status, the banner and its ×, and
  the header title never under the button at 320 / 375 px with a long name.

## 129. No emailed code at member sign-in; kept at sign-up and for the admin

- **Why (Sabih, Nov 20):** a code at every sign-in made logging in too cumbersome. Of the options (remove everywhere,
  remove at sign-in only, remember the device, longer sessions), Sabih chose: remove it at sign-in, keep it at
  sign-up, and the admin always signs in with the code.
- **Now (`server/src/app.ts`, `needsSignInCode`):** `POST /v1/auth/login` with the right password answers with the
  session (`{ token, expiresAt, user }`) for a member whose address is verified. The admin (role `admin`, or the
  `ADMIN_EMAIL` address) and an address never proven (signed up, code never entered) still get `{ challenge }` and
  the code by email, as before. Sign-up always ends with the code. Disabled and rejected accounts are still refused.
  The app (`ApiClient.login`, the Sign in page) handles either answer; the "We email you a code each time" line is gone.
- **Accepted risk:** a leaked or reused member password now opens that account (SECURITY.md 6.3.3 marks it an
  accepted deviation for members). Rate limits are unchanged (20 auth requests / 10 min per IP, 6 logins / 10 min per
  address).
- **Tests:** `server/test/sign-in-code.test.ts` (member straight in with no mail, admin still gets the code, an unproven
  address still gets it, wrong password and disabled still refused); two older tests updated; `tests/api-client.test.ts`.
- **Follow-up (Nov 20):** the first deploy of this stopped at the server's lint (an unused import left in a test),
  which PR checks never ran. `ci.yml` now has a `server` job (lint, typecheck, tests in `server/`) on every push and
  pull request.

## 130. Bottom dock layout switched off

- **Why (Sabih, Nov 21):** asked for alongside the UX-audit tidy-up; one layout fewer to choose from and to keep working.
- **Now:** `ListenLayout` is `consolidated | focus | birdamp`. Bottom dock is gone from Settings › Listen layout and
  from the layout bubble on Listen. A phone that saved `dock` gets Consolidated, the closest layout (the same list
  of result cards, with the panel on top instead of a bar at the bottom): `migrate()` in `src/app/settings.ts` does
  it whatever version stored the settings, because an old copy of the app still open could save `dock` again. The
  rest of that phone's settings are untouched.
- **Kept:** the `listen-dock` bar itself, because Focus uses it as its Start bar after the introduction (#83). Its
  Stop, timer and ⇅ Flip buttons belonged to Bottom dock only and are removed. Admin › Usage still labels `dock`
  as "Dock" for counts sent before the change; the app no longer sends that value.
- **Left behind on purpose:** the grouped "Recent sightings" cards (`recentGroupCard`) were shown on the page only
  by Bottom dock (#109 took the dropdown out of the other layouts). The code is still there, unused on screen; a
  separate tidy-up can remove it or give it a home.
- **To bring it back:** restore the layout from the commit before this one.
- **Tests:** `tests/settings.test.ts` (a saved `dock` becomes Consolidated at any stored version, other settings
  kept; it can no longer be chosen); e2e: two tiles for everyone, no `layout-bubble-dock`, each remaining layout
  through ready / listening / stop.

## 131. UX-audit tidy-up: what was built, what was already done, what was left out

- **Why (Sabih, Nov 21):** an outside UX audit of the site (Nov 4 and Nov 21, read-only, desktop width, never
  started listening). Each finding was checked against the running app at 390 px and 1440 px before anything was
  built; Sabih approved the mockup of the eight that held up.
- **Built:**
  - *Layout button* (`src/ui/components/layout-bubble.ts`): the round icon-only button is a pill that reads
    "Layout: Focus". It opens a sheet from the bottom over a dimmed page (on `<body>`, `role="dialog"`), with a
    title, one line, the layouts, ✕ and Done. A tap on a layout switches the page behind at once and the sheet
    stays; Done, ✕, Escape or a tap on the dimmed page closes it. Still hidden while listening.
  - *Status said once* (`pillRepeatsTitle`, `src/ui/status.ts`): the Start card's pill is hidden when it only
    repeats the heading ("Not loaded" under "Model not loaded"); it stays for "Model ready · webgl" and the
    download percentage.
  - *Page headings* (`src/ui/components/page-title.ts`): Recordings, Species, Map and Settings open with an `h1`.
    Not Listen, whose state title is the heading.
  - *Tabs* (`tabFor`, `src/ui/router.ts`): Sign in, Create account and the two password pages light no tab (they
    open from the header on any page). My account keeps Settings lit: it opens from Settings and has "‹ Settings".
  - *Species header*: the count once, beside the heading (" · showing 60" joins the fold's line; a search keeps its
    own count); the two filters read "Spotted by [Me] [Friends]" on one row at 390 px (screen readers still hear
    "Spotted by Me"); a blocked location is one line with "Fix" that opens the steps, Try again and Pick a place
    (the "every species in the world" banner with its two buttons, #105, is unchanged); one line says what the
    squares are; scientific names are 13 px; the Share row is capped at 460 px so its switch stays by its words on
    a computer.
  - *Settings*: a row of jump buttons (`src/ui/components/jump-row.ts`, `SETTINGS_JUMPS`), one per card; a tap
    scrolls to the card and focuses its heading. Nothing is folded. "How it works" got a 44 px tap area.
  - *Switches*: on/off tick boxes (`.switch`, `.row-switch`) are drawn as switches app-wide; they are the same
    `<input type="checkbox">` underneath.
- **Already done or not true:** Help lighting Settings (#114); the sample clip (#117); download progress (#70);
  Listen's links are all at least 44 px tall (measured); Map's empty state; the listening screen.
- **Left out, and why:** an "Install app" pill (the auditor guessed the layout button was Install); a
  green/yellow/blue/red legend (false: a square is the bird's own colour); folding every Settings card (hides each
  setting behind a tap; the jump row gives the reach); removing Share from My account (one switch in two sensible
  places); a desktop side panel for Focus (Consolidated already has two columns); new fonts and a light-first look.
  Search and sort on Recordings is a real gap but a feature of its own.
- **Tests:** `tests/ux-tidy.test.ts`; e2e "UX-audit tidy-up…", the layout button test (sheet, ✕, Done, dimmed page),
  the Species location test (one line, then Fix), and the tab test (sign-in pages light none).

## 132. The grouped "Recent sightings" cards are removed

- **Why (Sabih, Nov 22):** after #109 took the "Recent sightings" dropdown out of Consolidated and Focus, and #130
  switched off Bottom dock, nothing put these cards on screen any more; the code still built them on every result.
- **Removed:** `src/ui/components/recent-group-card.ts`, its nodes and card pool in `src/ui/views/listen.ts`, its
  CSS (`.recent-*`), the helpers only it used in `src/species/recent.ts` (`toggleExpanded`, `describeGroup`,
  `detectionTimeLabel`, `fmtClock`), `scripts/recent-screenshots.ts` and its four screenshots.
- **Kept:** `groupRecent`, `lumpHits`, `heardLabel` and `fmtClockShort` (the live result cards, Focus's "Last bird"
  line and BirdAmp's playlist use them). Nothing a person sees changes.
- **Tests:** the three unit tests of the removed helpers went with them; the e2e layout, Focus and flicker tests
  cover what remains.

## 133. BirdNET+ V3.0 as an admin-only test model, next to V2.4

- **Why (Sabih, Nov 23):** BirdNET+ V3.0 is final (Zenodo record 24362980, version 3.0.1, Nov 19, 2026). BirdNET's own
  benchmark (WABAD, 66 sites) gives it about twice V2.4's average precision (0.552 against 0.272) for the full model.
  Sabih chose the full model, offered next to V2.4 and only to the admin until it is proven on a phone.
- **What runs:** `BirdNET+_V3.0_Global_12K_FP16.onnx` (173.9 MB, 11,725 classes: 9,788 birds, insects, frogs,
  mammals, fish, reptiles and 16 sound classes) and `BirdNET+_Geomodel_V3.0.5_Global_14K_FP16.onnx` (7.7 MB), through
  ONNX Runtime Web 1.31.1 on WebAssembly, one thread, no GPU (the site is not cross-origin isolated; WebGPU was left
  out until the CPU route is proven). First download about 187 MB with the 14.8 MB engine file. Measured on the cloud
  VM before building: 0.6–0.8 s per 3 s window and about 1.4 GB peak memory for the whole test process (the 68 MB
  BirdNET Live model: 0.5–0.6 s, 0.8 GB). Whether an iPhone keeps a tab that large is unknown: that is what the test is
  for. Licence: Apache 2.0 for the weights; the acceptable use policy is guidance and adds no licence conditions.
- **Who gets it:** `effectiveModel` (`src/app/access.ts`) runs V3.0 only for the approved admin; anyone else gets V2.4
  whatever is stored. Settings › Detection › "Bird model" (`src/ui/components/model-choice.ts`) shows only to the
  admin. The files on the server are public anyway (Apache 2.0); the check only decides what the phone does.
- **How:**
  - `src/model/v3.ts` (constants, file names, sizes, `v3BaseUrl`, `geoToAudioOrder`), `src/model/v3-runner.ts`
    (the ONNX Runtime sessions, only imported by the worker), `src/audio/resample-32k.ts` (48 → 32 kHz in the worker:
    two windowed-sinc phases, low-pass at 15.2 kHz). The app still makes 48 kHz windows; recordings are unchanged.
  - The worker loads one model; switching ends the worker (`InferenceClient.restart()`, which frees all of its
    memory) and starts a new one. A switch while listening waits until Stop. Each model has its own Cache API bucket
    (`birdnet-models-v3.0`), so switching never deletes the other one's files.
  - Species list: `public/models/birdnet-v3.0/labels.json` (674 KiB, not precached), made by
    `scripts/prepare-labels-v3.mts`: scientific name, English name, taxon group, location-model index. Birds are taxon
    group Aves, so frogs and insects follow "Show non-bird classes". The location model has its own class order; the
    worker rearranges it into the audio model's. Sound classes are never held back; the 783 species the location model
    does not know (228 of them birds) count as "not usual here", as BirdNET Live does by leaving them out.
  - Saved birds: 311 V2.4 bird names are not in V3.0 (renames such as *Accipiter cooperii* → *Astur cooperii*, and
    merges such as Lesser Redpoll into Redpoll). With V3.0 running, V2.4's names stay as look-up-only entries
    (`lookupOnly`, index -1), so old sightings keep their pages; "Why this ID" and stored detections skip them. New
    detections carry `model: 'v3.0'` for a later mapping. With V2.4 running, a V3.0-only name shows "Unknown species".
  - Listen says "Model ready · V3.0 test" and credits "BirdNET+ V3.0 … Apache 2.0" while V3.0 runs.
- **Files on the server:** `models/birdnet-v3.0/` (`audio.onnx`, `geo.onnx`, the engine file
  `ort-wasm-simd-threaded-1.31.1.wasm`, licence, policy, README, `SHA256SUMS`), served by the existing Nginx
  `/models/` location. The weights are over GitHub's 100 MB limit and the engine file would push the Vercel build over
  its 12 MiB check, so none of the three is in git: `scripts/fetch-model-v3.sh` downloads them from Zenodo (and copies
  the engine from `node_modules`) and checks `SHA256SUMS`; then
  `scripts/server/publish-model.sh --version birdnet-v3.0` publishes the folder, run by Sabih from the PC.
  A Vite worker plugin drops the copy of the engine file ONNX Runtime's bundle would otherwise put in `dist/`.
- **Not done yet (before everyone gets it):** a V2.4 → V3.0 name mapping for saved data and friends' lists; "Ask about
  this bird" on the server still looks birds up in V2.4's list, so it does not know V3.0-only names; help text still
  describes V2.4 (48 kHz, 6,522 classes); speed and memory on a real iPhone.
- **Tests:** `tests/v3-model.test.ts` (admin gate, setting, URLs, engine version and sizes, labels, name look-up,
  location re-ordering, cache check, credit, the 48 → 32 kHz converter, worker restart); e2e "BirdNET+ V3.0: …" (a
  member never sees the choice and runs V2.4; the admin picks V3.0, nothing of V3.0 is fetched before that, the fake
  microphone's sample is "Redpoll, *Acanthis flammea*", a switch while listening waits for Stop, back to V2.4 works).
  CI fetches the weights once and caches them.

## 134. "A bird is found": a flash on every phone, a buzz on Android

- **Why (Sabih, Nov 23):** a signal when a bird is identified, while the phone is pointed away. Of the options (Android
  only, Android plus the iPhone switch-tick workaround, a visual flash, wait for the native app), Sabih chose Android
  vibration plus a visual flash.
- **iPhone:** websites cannot vibrate an iPhone. Safari has never shipped the Vibration API (W3C implementation report,
  caniuse, as of iOS 26.5). The workaround of toggling a hidden `<input type="checkbox" switch>` from code gave a
  haptic tick from iOS 17.4/18, but the `ios-haptics` library dropped its code-triggered `haptic()` in version 3.0
  (June 24, 2026) and its README says Apple closed it in iOS 26.5 (WebKit bug 285120 asked for a real tap). A detection
  is not a tap, so there is no iPhone buzz. Developers also report iOS muting haptics while the microphone records.
  Only the author's README dates the 26.5 change; Apple's release notes we could read do not mention it.
- **When:** a bird counts as found the first time it is heard in a listening session, and again after 30 s without it
  (`LUMP_GAP_SECONDS`, the same gap as "Heard 3 times"); a bird singing steadily alerts once. One alert per window
  even when several birds are new. A new session starts over; carrying on after BirdAmp's pause does not.
- **What:** `src/app/bird-alert.ts` (`NewBirdTracker`, `buzz()`: one 120 ms vibration where `navigator.vibrate`
  exists, never throwing; Android needs a tap on the page first, which Start listening is) and
  `src/ui/components/bird-flash.ts` (a 700 ms glow around the screen edge in the bird's colour, on `<body>`, no
  pointer events; one pulse, so far under the three-flashes-a-second limit; with reduced motion it shows without the
  pulse). Wired in `src/ui/app.ts`, so it works in every layout and on every tab while listening.
- **Setting:** Settings › Detection › "Flash when a bird is found" (`birdAlert`, on by default). The line under it says
  "And a short buzz on this phone" where vibration exists, else "The phone buzzes too on Android"; the fold says
  iPhones do not let websites vibrate.
- **Tests:** `tests/bird-alert.test.ts` (once while singing, again after the gap, several birds, reset, buzz only where
  offered, setting); e2e "a bird is found: …" (one flash in the bird's colour and one buzz with the fake microphone,
  none for the next windows, neither when switched off).

## 135. A model file's "not found" must not be kept for a year

- **What happened (Nov 23–24):** Sabih picked BirdNET+ V3.0 before its files were on the server; the server answered
  404 with `Cache-Control: public, max-age=31536000, immutable`, because that header was added with `always` in the
  Nginx `/models/` location, so error answers carried it too. After the files were published (and served correctly,
  checked from outside), the phone still failed: most likely its browser kept the 404s. Not proven on the phone; the
  alternative explanation is running out of memory, which the new admin detail line will show if so.
- **Fixed in three places:**
  - `server/deploy/nginx/birdbrain`: the year-long `Cache-Control` no longer has `always`, so Nginx adds it only to
    successful answers. The live file is `/etc/nginx/sites-available/birdbrain`; Sabih applies the same change there
    (one `sed`, `nginx -t`, reload).
  - `src/model/inference.worker.ts` `cachedFetch`: the network request uses `cache: 'no-cache'`, so the browser asks
    the server again instead of trusting its own cache; files already downloaded still come from the Cache API first,
    so nothing is downloaded twice.
  - The admin sees the technical reason under "Something went wrong" (`ModelFailure.detail`, `failureDetail` in
    `src/app/controller.ts`), to test models on a phone without developer tools. Members never see it. Listen now
    redraws when the reason is known (the worker's error status arrives first).
- **Tests:** `tests/v3-model.test.ts` (`failureDetail`); e2e "a model file the server did not have: …" (a 404 shows
  "Details: … 404" to the admin only, and "Try again" loads once the file is there). Whether the browser's own cache is
  bypassed cannot be seen in Playwright (routed requests skip it).

## 136. BirdNET+ V3.0 for every registered account, with V2.4 one tap away

- **Why (Sabih, Nov 24):** the admin test of #133 worked on Sabih's iPhone. V3.0 becomes the default for registered
  accounts, approved and waiting for approval alike; the smaller V2.4 stays in Settings › Detection › Bird model.
  Signed-out visitors keep V2.4 (78 MB rather than 187 MB on a first visit; no account, no V3.0 files fetched).
- **Who and when:** `isRegistered` / `effectiveModel` (`src/app/access.ts`): approved or pending → the stored choice,
  anyone else → V2.4. Settings version 7 makes V3.0 the default and moves a stored V2.4 to V3.0 once (until now only
  the admin could choose, and chose V3.0, so a stored V2.4 is the old default); choosing V2.4 afterwards is kept. A phone
  that asked for a model before loads V3.0 at start-up (#69); a first-time phone still waits for Start.
- **Saved birds under new names (Sabih's option 2):** nothing stored changes; the app shows each saved row under the
  running model's name.
  - `public/models/birdnet-v3.0/v24-names.json` (297 V2.4 names → V3.0 names, CC BY-SA 4.0 as it derives from the
    BirdNET+ Taxonomy v0.5) is made by `scripts/prepare-names-v3.mts`: the taxonomy's own old names
    (`scientific_name_aliases`, 271), the same English name (22), then 4 checked by hand. 14 V2.4 birds stay unmapped
    (not clearly the same bird, or not among V3.0's classes) and keep their old names and pages.
  - `src/species/names.ts` (`buildNameView`, `canonicalName`, `storedNames`, `renamed`); with V2.4 running a rename
    goes back, a merge stays merged under V3.0's name (V2.4 keeps those species apart).
  - Applied where stored names are read: `src/storage/db.ts` (sightings, detections, clips: the most confident clip
    under any of a bird's names), `src/species/recording-groups.ts`, `src/species/friends.ts` (a friend on the other
    model), `AppController.speciesByScientific`. Signed-in phones load both models' names (`setKnowsBothModels`).
- **Ask about this bird:** the server adds V3.0's species to V2.4's (`addV3Labels` in `server/src/labels.ts`,
  `LABELS_V3_PATH`, the image copies `public/models/birdnet-v3.0/labels.json`), so it knows a bird whichever model
  found it. Sound classes are left out.
- **Announcement:** What's new `2026-11-birdnet-v3` (Nov 24 – Dec 24) for pending and member audiences: strip "New: a
  more accurate bird model", two cards (the test-score bars, then "Prefer the smaller one?" with "Got it" and "Use the
  smaller model"), the bird-model icon instead of BirdAmp's bolt. Once per person, as every What's new entry.
- **Settings and Listen:** the choice reads "BirdNET+ V3.0" (187 MB) and "BirdNET V2.4 (smaller)" (78 MB), no admin
  badge; Listen says "Model ready · V3.0"; Help names both models and their licences.
- **Known:** 187 MB on mobile data for every returning member (an iPhone browser cannot tell Wi-Fi from mobile data);
  older phones may run out of memory (reload), and Settings is the way back.
- **Tests:** `tests/names.test.ts` (the table, both directions, renamed rows, recording groups, IndexedDB reads under
  both names with nothing stored changed), `tests/v3-model.test.ts` (who gets V3.0, version 7), `server/test/labels-v3.test.ts`;
  e2e "BirdNET+ V3.0 for registered accounts: …" and "the new bird model is announced once …".

## 137. One number for detecting and auto-saving; a stronger flash with a "Show me" button

Nov 24, 2026. Sabih: a bird found on Listen did not reach Recordings, and "the flash setting is on but it doesn't work"
(his iPhone, Chrome).

- **Auto-save follows the confidence threshold (Sabih: "recording threshold and detection confidence threshold should
  match").** `sanitize()` in `src/app/settings.ts` sets `autoSaveMinConfidence` to `threshold` on every read and
  update, so a phone that stored a separate, higher auto-save bar follows the minimum from its next visit (the
  likeliest reason his bird, above his minimum, was not saved; his saved auto-save value was not checked). Nothing else is stored differently; the field stays so older code paths keep working.
  Settings › Recording loses the "Auto-save from" slider; the switch reads "From your confidence threshold, 3 s each".
- **Still true, and a possible second cause:** auto-save keeps one clip per window, for the window's top bird
  (`persistDetections`), and after the first clip of a species only a more confident one at least the gap later
  (`shouldAutoSaveClip`). A bird found second in a window is a sighting without a clip.
- **The flash.** Not reproduced here (Playwright runs Chromium only; Chrome on iPhone is WebKit). The first version drew
  a thin edge from CSS custom properties, `color-mix()` and a stylesheet animation. `flashForBird`
  (`src/ui/components/bird-flash.ts`) now computes every colour itself (`withAlpha`) and sets plain styles: a 16 %
  tint of the bird's colour over the whole screen, a 10 px edge and a soft inner glow, faded in and out by one Web
  Animations call over 1 s (shown without the fade with reduced motion). Still on `<body>`, `pointer-events: none`.
- **"Show me"** under the switch in Settings › Detection plays the flash (in the accent colour) and the buzz at once,
  so a phone shows whether it can draw the flash at all, apart from whether a bird triggered it.
- **Tests:** `tests/settings.test.ts` (one number for both, old stores move), `tests/bird-alert.test.ts`
  (`withAlpha`), e2e "a bird is found" (the preview's tint and edge, gone within 3 s; the same bird alerts once, every
  alert is one flash and one buzz) and "extra text folds" (the new switch line).

## 138. Removing birds yourself: "Remove from my birds", and a recording's listen

Nov 24, 2026. Sabih: birds heard from YouTube videos while testing V3.0 stayed on the Species list after he deleted their
recordings. A sighting is kept apart from recordings (most windows of a listen have no recording), so deleting a
recording took only its own 3 s. Of the options he chose C: this (A) now, and a bird list per account across devices
(B) next.

- **Species page › Your sightings › "Remove from my birds"** (`removeSpecies` in `src/storage/db.ts`): every window
  of the bird on this phone under any of its names (#136), its sightings, its member sound clip, and each auto-saved
  clip left with no bird in it. Recordings made or imported by hand stay (analysing one again can find it again). A
  sheet asks first and counts what goes ("Takes away 3 sightings and 2 auto-saved clips and its sound clip on this
  phone").
- **Deleting a recording** asks one question (`src/ui/components/choice-sheet.ts`, the Listen layout sheet's look,
  instead of `confirm()`). When the recording came from live listening and that listen heard the same birds at other
  times (`removeListenBirds`: same `sessionId`, same birds under any of their names), it offers "Delete it and the rest
  of that listen's <birds>", "Delete only this recording" or Cancel, saying how many more times and which clips go. A
  recording made or imported on its own has no listen behind it and gets the plain question. Words in
  `src/ui/remove-birds-text.ts`.
- **One way to remove windows** (`removeDetections`): a sighting left with no window goes; one with windows left is
  rebuilt from them (it used to be deleted whole when its best window was in the deleted recording, leaving the other
  windows pointing at nothing). `deleteRecording` and `deleteDetectionsForRecording` use it too. A count (`dryRun`)
  changes nothing and feeds the question. A recording that keeps other birds drops the removed ones from its stored
  summary, so Recordings no longer lists it under the removed bird.
- **Shared list:** unchanged rules (#127): a bird no longer on this phone is taken off the shared list at the next
  sync, unless it was the phone's last bird; another device that still has it puts it back until the account-wide list (next) lands.
- **Tests:** `tests/remove-birds.test.ts` (what goes and what stays, the rebuilt sighting, the wording), e2e "deleting
  a recording can take its birds out of that listen; …".

## 139. One bird list per account, built from each device's own set

Nov 24, 2026. Sabih (option B of "1c"): a member may use several devices, and a device may not hold the recordings
behind a bird. The account keeps a list across devices; each device's birds count only while that device has them,
and a bird stays while any device has it. Asked who it applies to, he chose **every member, automatically**, over an
opt-in switch or members who share.

- **What the server keeps** (`server/src/bird-list.ts`, tables `bird_device`, `device_bird`, `species_sharing` in
  `db.ts`): per device, a random id made on the device (`birdbrain.device.v1`, `src/species/device.ts`), a name from
  the browser's user-agent ("iPhone · Chrome", `deviceLabel`), the last sync time, and per bird the scientific name and
  the last local day spotted there. No times of day, places, counts, recordings or sightings. Up to 20 devices
  (`MAX_DEVICES`; a 21st gets 409 until one is forgotten), 2,000 birds each, names checked against the labels.
- **Routes (members only):** `GET /v1/me/birds` (the union, newest day per bird; the devices; `sharing`), `POST
  /v1/me/birds/sync` (`{ deviceId, label, species }` replaces that device's set; same answer), `POST
  /v1/me/birds/devices/:id/forget`, `POST /v1/me/sharing` (`{ on }`). `/v1/friends/species` now gives each friend's
  union while their sharing is on, else nothing.
- **Sharing is the account's choice now**, not a flag on each phone. Turning it off hides the list from friends and
  keeps it. Accounts that had a shared list keep sharing (`INSERT OR IGNORE … FROM shared_species` at start; an account
  that has chosen since keeps its choice). A phone whose old switch was on, or a sign-up "share with the person who
  invited me" tick, turns sharing on at the first sync of an account that never chose (`sharing: null`), then drops
  its flag.
- **Older apps keep working:** their `POST /v1/me/species` merges into `shared_species` and turns sharing on, `/remove`
  takes birds off it, `/clear` turns sharing off and empties it. Those rows are one more "device", **Earlier uploads**,
  in the union and on My account, where it can be forgotten.
- **App:** `SpeciesSharer` (`src/species/sharing.ts`) sends this device's whole set (`buildSharedSpeciesList` of its
  sightings) 5 s after each change, at start, on sign-in and when back online; it keeps the last answer per account in
  localStorage (`birdbrain.birds.v1:<id>`) so ticks from other devices show offline. The #127 rules (remember what was
  sent, remove by name, never empty from an empty phone) are gone: a device that loses its birds (deleted here,
  "Delete all", storage the browser cleared) takes only its own set off, which is what Sabih asked for; another device
  that still has a bird keeps it.
- **Species:** ticks and "Spotted by me" include the account's birds (`accountBirds()`); a bird only on another device
  says "You spotted it on another of your devices, last on <day>. Its sightings and recordings stay on that device."
  BirdAmp's library still lists this device's sightings only.
- **My account › Your devices** (`src/ui/components/devices-list.ts`): this device (not forgettable from itself: its
  next sync would put its birds back) and "Forget <name>" for the others, after a question.
- **Words:** the sharing consent, its status lines, What we store (On the server, Only on this phone, If sharing is
  on), Help, and a What's new list entry `2026-11-bird-list` (no strip, so the new-model strip stays first).
- **Known:** a phone whose browser clears site data gets a new id; its old entry stays until forgotten. Two accounts
  on one phone each get their own list (the device id is shared, the sets are per account).
- **Tests:** `server/test/bird-list.test.ts`, `tests/sharing.test.ts`, `tests/what-we-store.test.ts`, e2e "one bird
  list across a member's devices: …" and the sharing switch tests.

## 140. The species page carries "Not usual here" on, and loses three explaining lines

Nov 29, 2026. Sabih tapped a Brown-eared Bulbul in Listen's "Not usual here" list: the species page did not say so,
and had lines he did not need. Mockup approved with two choices: the range as Wikipedia writes it (option A, over
splitting it into bullets in code or an AI summary), and the note only when the page is opened from Listen (option 1,
over any time the bird is not expected near you, or not expected and heard).

- **Not usual where you are** (`src/ui/components/not-usual-card.ts`): on a species page opened from Listen's "Not
  usual here" list or its "not expected here" rows (`speciesChip` with `notUsual`, the route `#/species/<name>?from=
  not-usual`). It says BirdNET doesn't expect the bird near you at this time of year and that a video or recording
  nearby is a common cause, then "Where it usually lives": the first paragraph of the article's range or habitat
  section (the existing `habitat` section kind: "Distribution and habitat", "Habitat", "Distribution", "Range"), as
  written, with "From Wikipedia, “<heading>”. Read more". No such section: "Wikipedia’s article doesn’t say where it
  lives." with the article's link; offline: a plain line. Opened any other way, the page has no such card.
- **Decluttered:** "Its colour throughout the app." under the name; "The last day each person spotted it. Friends
  share only that." under Spotted by; in the Species ID card, "One 10 s clip is kept per species, …" ("No clip yet."
  stays when the bird has sightings) and "Tap for history and map. On this phone only." (the "Sighting history ›"
  link says it).
- **Tests:** `tests/not-usual-card.test.ts` (route, the paragraph, no section, offline), e2e "a bird matched by sound
  but not usual here …" (the row's link, the card with a stubbed article, no card otherwise, the lines gone).

## 141. Signed in for 30 days from the last use

Dec 8, 2026. Sabih asked how long the app keeps people signed in (24 hours from the last time the app was opened
online, renewed at most once an hour), then: "make it 30 days".

- `SESSION_TTL_SECONDS` now defaults to 30 days (`server/src/config.ts`, `.env.example`); `SESSION_UPDATE_AGE_SECONDS`
  stays 1 hour, so opening the app online at least once a month keeps a person signed in. A value in the live
  `/opt/birdbrain/.env` still wins over the default.
- Existing sessions keep the expiry they have until their next renewal, which then gives 30 days.
- The phone keeps the server's expiry (#27's consequence), so members also stay unlocked offline for up to 30 days.
- Trade-off accepted: a lost or shared phone stays signed in longer. Signing out, a password reset by link, an admin
  disable and deleting the account still end sessions at once. `docs/SECURITY.md` 7.1.1 / 7.3.2 updated.
- **Tests:** `server/test/validation.test.ts` (the default and an override), `server/test/auth-flow.test.ts` (a new
  session's expiry is about 30 days away).

## 142. Staying upright while listening when iOS turns the screen sideways

Dec 14, 2026. Sabih: with ⇅ Flip, the screen sometimes stays in landscape, depending on how the phone was turned. A
web page cannot lock the orientation on an iPhone (the Screen Orientation API's `lock()` needs fullscreen, which
iPhone browsers do not give pages; the manifest's `orientation: portrait` only holds for an installed app on Android),
and Face ID iPhones never turn the screen upside down, so tipping the phone over passes it through sideways. Of three
mockups (the iPhone's own rotation lock, a banner explaining it, the app turning itself back) he chose option 3.

- **`src/ui/upright.ts`:** while listening (or paused in BirdAmp) on a phone (the shorter side of the window under
  600 px), when the screen is sideways (`screen.orientation.angle`, else `window.orientation`, at 90 or 270), the app
  turns its own picture back: `uprightTurn` = the screen's turn undone, plus 180° when ⇅ Flip is on, so it reads upright
  for a phone held upright and upside down for one held flipped. It assumes the phone is held up and down while
  listening, never sideways on purpose. It follows `orientation` `change`, `orientationchange`, `resize` and Flip, and
  ends when listening stops. An unknown angle leaves the screen as it is.
- **CSS:** `html[data-upright="90"|"270"]` makes `.app` a fixed box with the screen's height as its width and the
  reverse, turned about its middle; it comes after Flip's rules and replaces their 180°. The safe-area insets follow
  the turn. As with Flip, elements appended to `<body>` (dialogs, the bird flash, the Flip bubble) do not turn.
- **Not verified on a phone:** the direction of the turn comes from the Screen Orientation spec's angle (the screen's
  clockwise turn from portrait) and is tested only in Chromium with a stand-in angle; if the app turns the wrong way
  on an iPhone, swapping the two values in `uprightTurn` fixes it. Scrolling inside the turned box is likewise
  unchecked on iOS.
- **Tests:** `tests/upright.test.ts`, e2e "a phone that iOS turned sideways while listening …".

## 143. The eclipse switch for light and dark

Dec 16, 2026. Sabih wanted a striking light / dark toggle and wrote its brief (champagne glass pill, a sun that is
eclipsed into a crescent moon, tap, drag, keys); a stand-alone mockup was approved, with one change: a tap must not
pause in the middle.

- **`src/ui/components/eclipse-toggle.ts`** replaces the header's sun/moon button (same `data-testid`). One number,
  `p` (0 light, 0.5 totality, 1 dark), draws everything (`eclipseLook`): the thumb's place, the two glass skins, the
  dark disc's path over the sun, the corona and glow at totality, the crescent, the ghost icon on the empty side.
  - **Tap:** `p` glides for 1.8 s (`ECLIPSE_MS`), easing in over the first fifth, at constant speed through the
    eclipse, easing out over the last fifth (`eclipseEase`); no pause, no overshoot.
  - **Drag:** `p` follows the pointer (projected on the track's axis when ⇅ Flip or staying upright has turned the
    app, `alongTrack`); letting go settles on the nearer side.
  - **Keys:** Space and Enter flip (a button's click), Right/Up choose dark, Left/Down light. `role="switch"`,
    named "Dark mode", `aria-checked` set at once on a choice; the choice is stored at once too.
  - **Reduced motion:** an instant switch, no eclipse, no scrubbing.
- **The page does not cross-fade as the mockup's did:** the app's colours are fixed sets per theme (and canvases read
  them), so two veils (one over the header under the switch, one over the rest inside `.app`) dim the page to black by
  totality, `data-theme` is swapped at `p = 0.5` where nothing shows, and the veils lift by `p = 0.9`. While `p` is
  between its ends `html[data-eclipse]` raises the header above the page's veil. Body-level layers (dialogs, the bird
  flash) are not veiled.
- **Size:** `--ew` (the track's width): 64 px, 60 px up to 400 px wide, in a 44 px tall button. To keep the title's
  room at 375 px (#128), the account name's cap went from 7em to 6.3em and its right padding to 9 px there.
  The account button may also shrink there (its name ends in an ellipsis): CI has no Inter font, its fallback is
  wider, and the header was 10 px too wide at 375 px until the name could give way. So the fit no longer depends on
  the font in use.
- **Unchanged:** the app still opens dark unless a choice is stored (the mockup followed the system setting; changing
  the app's default was not asked for). The inline first-paint script and its CSP hash are untouched.
- **Not checked on an iPhone:** drawn and tested in Chromium only (SVG mask and blur, `drop-shadow`, pointer capture).
- **Tests:** `tests/eclipse-toggle.test.ts` (the look at both ends and at totality, the glide's steady middle, drag
  projection), e2e "the eclipse switch: …"; other e2e tests tap it through `switchTheme(page)`.

## 144. Settings loses the location card

Dec 16, 2026. Sabih: "remove this setting. It's not useful for most users, the default settings are fine and I can
adjust the GPS settings in the code if need be."

- **Gone from Settings:** the "Location & season filter" card (location source, latitude and longitude, "Use the
  current week of the year", "Species range threshold", the GPS status line) and its "Location" jump button.
- **Still there:** the filter itself, on the defaults (device GPS, this week of the year, `GEO_FILTER_THRESHOLD`);
  the Species tab's location box ("Use my position" or "Pick a place", `location-recovery.ts`), which can still set a
  named place. The code keeps every field (`locationMode`, `manualLat/Lon`, `useWeek`, `geoThreshold`) for that box,
  for tests and for changing a default in code.
- **Phones that had changed them:** settings version 8 puts `useWeek` and `geoThreshold` back to the defaults once,
  since nothing in the app can change them now. A chosen location mode (GPS, a typed or picked place, or off) is kept.
- **Listen's links to the card:** "Turn on location to filter for your area ›" is now a button that turns location on
  where it is (GPS on, or asked again); the location banner's text is no longer a link.
- **Tests:** `tests/settings.test.ts` (version 8), `tests/ux-tidy.test.ts` (jump buttons), e2e "tabs, settings and
  map render" (no card), the Listen status line test (the button turns location on).

## 145. A first visit follows the phone's light/dark setting

Dec 16, 2026. Sabih chose "Follow phone setting" over keeping dark as the default (it had been dark whatever the
phone said since the theme was added).

- **First paint:** the inline script in `index.html` uses the stored choice, else light when the phone reports
  `prefers-color-scheme: light`, else dark. Its CSP hash in `vercel.json` changed with it (`tests/headers.test.ts`).
- **`src/theme/theme.ts`:** `systemTheme()` (the phone's setting, dark when unknown), `storedChoice()` (null when
  never chosen); `readStoredTheme()` = the choice, else the phone.
- **While no choice is stored**, the app also follows the phone when its setting changes (for example at sunset with
  an automatic appearance): the eclipse switch runs its full eclipse (`follow()` in `eclipse-toggle.ts`) and nothing
  is stored. Once the person taps, drags or uses the keys, that choice wins from then on.
- **Who changes:** only people who never touched the switch and whose phone is set to light; they now open light.
- **Tests:** `tests/theme.test.ts`; e2e "theme: follows the phone until a choice is made, …" (light phone, dark
  phone, a live change, a choice that then wins). `playwright.config.ts` sets `colorScheme: 'dark'`, so every other
  test keeps the dark theme it was written against.

## 146. The native iPhone app lives in `ios/`, apart from the web app's checks

Dec 19, 2026. Sabih started the V2 plan (CLAUDE.md, "V2 plan: native iOS app") on the branch `feature/ios-app`.

- **Project:** `ios/Birdbrain/` made in Xcode 27.3 (iOS › App, SwiftUI, Swift, Swift Testing, Storage none), bundle id
  `com.sabihusman.Birdbrain`, Sabih's Personal Team. Xcode 27 saves the project as text (`project.xcproj`). Xcode made
  its own Git repository inside the folder although the option was greyed out; it held only Xcode's "Initial Commit"
  and was moved to the Trash, so the main repository tracks the files.
- **Kept apart from the web app:** `ci.yml` has `paths-ignore: ['ios/**']` on push and pull request (`main` has no
  branch protection, so a skipped run blocks nothing); `vercel.json`'s `ignoreCommand` skips a deploy when nothing
  outside `ios/` changed since `VERCEL_GIT_PREVIOUS_SHA` (else the previous commit), and builds when `git diff` fails;
  `.sonarcloud.properties` sets `sonar.exclusions=ios/**` (SonarCloud runs as automatic analysis, with no other
  config in the repository). `server-image.yml` already runs only for its own paths.
- **`ios/.gitignore`:** Xcode's per-user state and build output, and model files (`.tflite`, `.mlmodel`,
  `.mlpackage`, `.onnx`), which stay out of git as the web app's weights do (#56, #133).
- **Next (proposed, not built):** the species colour (FNV-1a over UTF-16 code units, golden angle, OKLCH 0.64/0.15)
  and week formula (#4, #10) ported to Swift and checked against values exported from the TypeScript; microphone
  capture with AVAudioEngine at 48 kHz in 3 s windows; BirdNET V2.4 from the official TFLite model first, passing
  when it matches the web app on `public/samples`, Core ML after; V3.0 later (ONNX, through ONNX Runtime's iOS
  package or a Core ML conversion, with the same check).

## 147. Species colours and the BirdNET week in Swift, checked against the web app's own output

Dec 19, 2026. First step of the iPhone app (#146): the same colours (#10) and seasonal week (#4) as the web app.

- **Ports:** `ios/Birdbrain/Birdbrain/Species/SpeciesColor.swift` (`SpeciesColor(scientificName:)`: hue, 0–255 RGB,
  SwiftUI `color`) and `Model/BirdNETWeek.swift` (`BirdNETWeek.of(date)`, `.none` = -1). Line for line the
  TypeScript, with three points that would otherwise differ: the hash runs over UTF-16 code units (JavaScript's
  `charCodeAt`), the multiply wraps (`&*`, as `Math.imul`), and the week always uses the Gregorian calendar on the
  phone's local clock (JavaScript's `Date` is always Gregorian; a phone set to another calendar must not move it).
- **Checked against the web app, not against a second reading of the formula:** `scripts/export-ios-fixtures.mts`
  runs `colors.ts` and `geo.ts` and writes `ios/Birdbrain/BirdbrainTests/Fixtures/species-colors.tsv` (all 12,044
  scientific names in V2.4's and V3.0's lists: hash, hue, RGB; 700 KB) and `birdnet-weeks.tsv` (every day of 2024
  and 2026). `SpeciesColorTests` requires every hash, hue and channel to be exactly equal (they are: same IEEE
  doubles; `cos`, `sin` and `pow` did not move any channel across a rounding edge); `BirdNETWeekTests` every day,
  plus slot edges and a late-evening date that is already the next day in UTC.
- **Alternative:** one shared implementation (for example JavaScriptCore running `colors.ts` in the app). Rejected:
  two small functions do not justify a JavaScript engine in the app; the exported values catch any drift.
- **When the web side changes:** rerun the script; the Swift tests then fail until the port follows.
- **Tests run with** `xcodebuild test -project ios/Birdbrain/Birdbrain.xcodeproj -scheme Birdbrain -destination
  'platform=iOS Simulator,name=iPhone 17' -only-testing:BirdbrainTests` (or ⌘U in Xcode). There is no iOS CI job yet.

## 148. Microphone capture on the iPhone: AVAudioEngine, measurement mode, background audio

Dec 19, 2026. Second step of the iPhone app: sound in, cut the way the web app cuts it, before any model.

- **Path:** `MicrophoneCapture` (`ios/Birdbrain/Birdbrain/Audio/`) taps AVAudioEngine's input node at the hardware's
  own format, copies each buffer off the audio thread onto one serial queue, converts it to mono 48 kHz Float32 with
  `AVAudioConverter` (`MonoResampler`: `downmix`, high quality, `.noDataNow` so the converter's state carries across
  buffers), reports the RMS level and feeds `Windower`, a port of `src/audio/windowing.ts`: 3 s windows (144,000
  samples), hop from `BirdNETAudio.hopSamples` = the web app's `hopFor` (1.5 s overlap → 72,000).
- **No voice processing:** the session is `.record` with `.measurement` mode, which switches off the iPhone's echo
  cancellation, noise suppression and automatic gain. The web app asks for the same through `getUserMedia` and Safari
  can honour only echo cancellation (#24); here there is no "Voice processing" status to show.
- **Background:** `UIBackgroundModes` = `audio` (in `ios/Birdbrain/Birdbrain-Info.plist`, merged with the generated
  Info.plist: Xcode has no `INFOPLIST_KEY_` build setting for it; the file sits outside the synchronized `Birdbrain/`
  folder so it is not also copied as a resource). Capture carries on with the screen off, which the web app cannot do.
- **Interruptions:** a call, Siri or an alarm shows "Paused"; when iOS ends the interruption the engine is started
  again even without `.shouldResume` (a bird app should keep listening after a call when iOS allows it). A new input
  (headset, external mic) or a media-services reset reinstalls the tap; if that fails the screen shows why.
- **Info.plist text:** microphone use "Birdbrain listens for bird songs and calls to name the birds. The sound stays
  on your iPhone."; home-screen name "Sabih's Birdbrain" (`CFBundleDisplayName`; the project and bundle id stay
  `Birdbrain`).
- **Listen screen (first version):** Start/Stop, a -60…0 dBFS level meter, elapsed time, the number of windows and
  the newest window's peak, the microphone's own rate. Permission refused → "Allow it in Settings".
- **Not yet:** the web app's 150 Hz low-cut on the analysis path (#25, with the model, as it only matters for
  inference) and saving raw audio.
- **Checked on Sabih's iPhone 17 Pro (iOS 27.2.1), Dec 19:** Start, the microphone prompt, the meter, windows every
  1.5 s, and capture carrying on while the phone was locked for 20 s all work. The phone was on 27.2.1, so the
  deployment target went from Xcode's default 27.3 to 27.0 (nothing used needs more; `AVAudioApplication` and
  Observation need iOS 17).
- **Tests:** `AudioTests.swift`: the web app's windowing case, several windows from one chunk, reset, invalid hops, the
  hop for 0, 1.5, 2.5 s and out-of-range overlaps; the resampler keeps a second of a 1 kHz tone at about 48,000
  samples and 1 kHz from 44.1, 48 and 16 kHz, and folds stereo into one channel at the same level.

## 149. BirdNET V2.4 on the iPhone: the official TFLite models through LiteRT, checked against the web app

Dec 19, 2026. Third step of the iPhone app: naming birds from the microphone's windows.

- **Models:** BirdNET-Analyzer tag `v1.5.1` (the tag of #1), `checkpoints/V2.4/`: `…_Model_FP32.tflite` (51.7 MB)
  and `…_MData_Model_V2_FP16.tflite` (14.8 MB, the only TFLite location model). The downloaded files' git blob
  hashes equal the tag's. FP32 rather than FP16 or INT8 for the audio model, to match the web app's float32 model
  first; a smaller one can be tried against the same test later. Not in git (`ios/.gitignore`), shipped inside the
  app (works offline from the first launch, no 78 MB download as in the web app): `ios/scripts/fetch-models.sh`
  downloads them and checks `ios/scripts/models.sha256`, which also covers the copied `labels.json`.
- **Runtime:** Google's LiteRT-Swift 2.5.0 (`LiteRT` product, `CompiledModel` API, CPU with 2 threads), added in Xcode
  (File › Add Package Dependencies; Xcode first offered 1.0.0, which does not exist: the tags start at v2.3.0).
  TensorFlowLiteSwift (CocoaPods) is in maintenance mode. No GPU or Neural Engine yet: the CPU already takes 0.02 s
  per window in the simulator; Core ML / Metal can come when it is measured on the phone.
- **Scores:** the TFLite audio model ends before the sigmoid; `BirdNETClassifier.sigmoid` is BirdNET-Analyzer's
  `flat_sigmoid` at the default sensitivity (`1 / (1 + exp(-clip(x, -15, 15)))`). The location model's output is used
  as it is. Detections as in `postprocess.ts`: threshold 0.6 (the web app's default), birds only, location cut-off
  0.03 (`Detections`). The 150 Hz low-cut of #25 is now on the windows (`LowCutFilter`, the Web Audio biquad).
- **Checked against the web app:** `scripts/export-ios-model-fixtures.mts` runs the web app's TF.js models (with its
  own `MelSpecLayerSimple`) on `public/samples/birdnet-sample.wav` and the location model at three places, and writes
  the scores into the test fixtures with the clip. Audio: same top five (Lesser Redpoll 0.9444, Common Redpoll 0.7997,
  Hoary Redpoll 0.0590, …), largest difference over all 6,522 classes 0.000002 (the test allows 0.001). This also
  confirms the web app's "real part" spectrogram (#2) matches the official export. Location (FP16 here, float32 there):
  differences up to 0.054 (Berlin, week 42), and the 0.03 filter keeps the same birds except 0 to 2 per place, all
  within 0.003 of the cut-off; the test allows 0.06 and only such borderline birds. The low-cut matches the
  TypeScript's coefficients and impulse response.
- **Listen screen:** "Now" (birds at or above 60% in the newest window, with the closest bird below it as a hint),
  "Heard since Start" (best confidence, how many windows), the time per window, and windows skipped while the model
  was busy (as #6). Species colours from #147.
- **Checked on Sabih's iPhone 17 Pro, Dec 19:** it names a bird played to it while listening.
- **Not yet:** the location filter on the phone (needs the phone's position: next step); saving sightings; V3.0.

## 150. The location filter on the iPhone: one approximate fix per Start, birds held back but shown on request

Dec 19, 2026. Fourth step of the iPhone app: the web app's location and season filter (#5, #93, #103).

- **Position:** `LocationService` (`ios/Birdbrain/Birdbrain/Location/`), Core Location "when in use", accuracy about a
  kilometre, one `requestLocation()` per Start, a fix up to 5 minutes old reused: the web app's `getCurrentPosition`
  (no high accuracy, `maximumAge` 5 min). iOS's "Approximate location" choice is enough. The position goes only into
  the location model; the app keeps the BirdNET week it was used for, not the coordinates. Permission text: "Birdbrain
  uses roughly where you are to leave out birds that are not found there at this time of year. Your location stays on
  your iPhone."
- **Filter:** at Start, after the microphone is running, the location model runs once for the position and
  `BirdNETWeek.of(.now)` on the model's queue; listening does not wait for it. Detections use it as the web app does
  (0.03). Birds at or above the threshold that it does not expect are held back from "Now" and "Heard since Start"
  into "Not usual here (location filter)", counted on the location line and listed on "show" (#93: never dropped in
  silence). "Closest" below the threshold only names birds in range.
- **Location line:** `LocationBanner`, the web app's `locationBanner` words: "Birds not usual here are held back",
  "Not usual here: 2 · show", "Finding your location…", "No location: every species can show" (refused or not
  found; with "Allow in Settings" when refused). The footer names the BirdNET week in use.
- **Checked on Sabih's iPhone 17 Pro, Dec 19:** the location line shows and a far-away bird is held back.
- **Not done:** a typed or picked place (the web app's Species tab box), "Keep this sighting" for a held-back bird
  (needs saving, next), refreshing the fix during a long session or across midnight into a new week.
- **Tests:** `LocationTests.swift`: the banner and toggle words; held back versus shown; the sample clip with the
  location model at the three fixture places gives the same birds shown and held back as the web app's own scores
  (Berlin, week 42: Common Redpoll shown, Lesser Redpoll held back; Ithaca, May: both held back; Ithaca, all year:
  Common Redpoll shown). My first guess (Lesser Redpoll expected in Berlin in October) was wrong: the web app's
  location model gives it 0.021 there too, so the test compares with the web app, not with a guess. Each test suite
  that runs BirdNET has its own classifier (one thread at a time).

## 151. BirdNET+ V3.0 on the iPhone, through ONNX Runtime from Microsoft's NuGet package

Dec 19, 2026. Sabih: the web app runs V3.0 (the default for accounts, #136), so the iPhone app does too.

- **Runtime:** ONNX Runtime 1.31.1, the version the web app's `onnxruntime-web` pins. Microsoft's Swift package
  repository answered "not found" and `download.onnxruntime.ai` failed its TLS check (both checked Dec 19); several
  community mirrors exist but were not used (strangers' code, and they fetch from that host). Sabih chose option 1:
  the iOS framework from the official NuGet package `Microsoft.ML.OnnxRuntime` 1.31.1, whose SHA-512 equals the hash
  nuget.org publishes and is pinned in `ios/scripts/fetch-onnxruntime.sh`. The framework is a static library with no
  module map; the script adds one. `ios/Packages/OnnxRuntime` is a local Swift package: the framework (not in git) and
  `ONNXSession`, a small Swift layer over ONNX Runtime's C API (one float32 input, one named output; CPU by default,
  Core ML optional). It links `c++`, `z`, `sqlite3` and Core ML. The Swift module is not called `OnnxRuntime`: on a
  case-insensitive disk that clashes with Microsoft's `onnxruntime` module. The package was added to the Xcode 27
  project file by hand (`"kind": "local"`), next to the LiteRT entry Xcode wrote.
- **Model:** the web app's own files (`audio.onnx`, `geo.onnx`, V3.0 `labels.json`), copied into the app by
  `ios/scripts/fetch-models.sh` (which runs the web app's `scripts/fetch-model-v3.sh` when they are missing) and checked
  against `ios/scripts/models.sha256` (same hashes as `models/birdnet-v3.0/SHA256SUMS`). The app grows to about 290 MB
  with V2.4 still inside; dropping V2.4, or downloading V3.0 on first use as the web app does, is for later.
- **`BirdNETV3Classifier`** follows the web app's `V3Runner`: `Resample32k` (a port of `resample48to32`, same float32
  taps and double sums) turns each 48 kHz window into 96,000 samples; `predictions` (sigmoid inside the model); the
  location model's 14,057 outputs rearranged into the audio model's 11,725 with `geoToAudioOrder` (sounds never held
  back, species it does not know not expected). Birds are taxon group Aves. Both classifiers share `BirdClassifier`;
  Listen loads V3.0 and names it in the timing line. V2.4 stays in the app and its tests, with no switch on screen yet.
- **Checked against the web app** (`scripts/export-ios-model-fixtures.mts` now also runs the web app's `V3Runner` in
  Node): resampling identical in all 96,000 samples; on the sample clip the same top three (Redpoll 0.9343, Clay-colored
  Sparrow 0.0206, White-crowned Sparrow 0.0046), largest difference over all 11,725 classes 0.000008 (the test allows
  0.001); the location model's confidences within 0.000001 and the same birds in range at all three places (the test
  allows 0.001 and no difference). 0.46 s per window in the simulator on the Mac.
- **Not yet:** a model switch on the phone, Core ML / Neural Engine (measure on the phone first), the V2.4 → V3.0 name
  mapping for saved birds (#136; nothing is saved on the phone yet), downloading the models instead of shipping them.
- **Tests:** `BirdNETV3Tests.swift` (31 tests in all pass).

## 152. Saving sightings on the iPhone: SwiftData rows that mirror the web app's, and its rules

Dec 19, 2026. Fifth step of the iPhone app (Sabih chose it before matching the web app's look).

- **Store:** SwiftData (`ios/Birdbrain/Birdbrain/Storage/Records.swift`): `DetectionRecord`, `SightingRecord`,
  `RecordingRecord`, field for field the web app's IndexedDB rows (`src/storage/types.ts`), with `Date`s for epoch
  milliseconds, so a later import of the web app's CSV/GeoJSON maps directly. Audio files in Application
  Support/Recordings/<id>.wav (complete protection until first unlock, so a locked phone can still save while
  listening). Nothing leaves the phone.
- **Rules, ported** (`SightingRules`, `SightingStore`): every window's birds at or above the threshold are saved as
  detections (source `live`, one session id per Start, the model as `v3.0`/`v2.4`); a detection joins the same species'
  live sighting when it falls within 30 s (`LUMP_GAP_SECONDS`, live listening is one stream across sessions), else it
  starts a new one; the most confident window gives the sighting its recording and, when it has one, its position;
  a sighting without a position takes the first one that comes (`applyDetection`). The window's raw 3 s (no low-cut:
  the microphone now cuts raw windows alongside the filtered ones) is saved as "Detection window: <bird>", a 16-bit WAV
  as `encodeWav` writes it, when `shouldAutoSaveClip` allows: at or above the threshold, and better than that bird's
  last clip this session and 30 s after it. The threshold is the web app's 60%, as `autoSaveMinConfidence` follows it
  (#137). A clip that cannot be written never costs the sighting; a refused save shows one line on Listen.
- **Position:** each window carries the session's one approximate fix (#150) with its accuracy and fix time; the
  web app stamps the newest fix of a running watch instead. A watch during long sessions is for later.
- **"Keep this sighting"** on a bird held back as not usual here (#93): saves its best window (with its raw sound)
  as a sighting marked sound only; later windows of that bird in the session are saved too, also sound only.
- **Screens:** a Sightings tab (by day, newest first: colour dot, name, time, windows, "sound only", peak confidence)
  and a sighting page (names, confidence, when, windows, the web app's sound-only note, "Play the 3 s window", a small
  map with the approximate area, delete with its windows and sound). Playing is refused while Listen has the
  microphone ("Stop listening to play it.") rather than stopping the recording. Listen shows "Saved to Sightings: N".
- **Checked on Sabih's iPhone 17 Pro, Dec 19:** a bird heard while listening shows in Sightings and its window plays.
- **Noted, not done:** iOS 27 deprecates `installTap(onBus:…)` and `AVAudioSession.InterruptionType` (Apple points to
  the new became-inactive and resumption-recommendation notifications); both still work. Recordings list, species
  pages and the web app's look are later steps.
- **Tests:** `SightingStoreTests.swift` (in-memory store): merging within 30 s, a new sighting after 31 s, one live
  stream across sessions, one sighting per species, peak position and recording, a missing position filled, sound only,
  delete with windows and file; `shouldAutoSaveClip`; the WAV header and sample rounding (41 tests in all pass).

## 153. "A bird is found" on the iPhone: a vibration and a sound, each with a switch

Dec 19, 2026. Sabih: vibrate when a bird is detected, and let sounds and vibration be switched off in Settings. What
the web app could not do on an iPhone (#134: Safari has no vibration for websites).

- **When:** the web app's rule, ported (`NewBirdTracker`): a bird is found the first time it is heard in a session
  and again after 30 s without it; one alert per window however many birds are new. Birds shown in "Now" count, and
  birds kept with "Keep this sighting" when heard again; birds held back as not usual here do not.
- **Vibration:** `kSystemSoundID_Vibrate`, the system's own buzz (it cannot be shortened to the web app's 120 ms).
- **Sound:** a two-note chime (E6 then A6, 90 ms each, soft edges, a quarter of full scale), made by the app as a WAV
  and played as a system sound, so the silent switch mutes it. Short and quiet because the microphone hears it too.
- **While recording:** iOS mutes haptics and system sounds during recording unless the app asks;
  `MicrophoneCapture` sets `setAllowHapticsAndSystemSoundsDuringRecording(true)`.
- **Settings:** a new Settings tab, "When a bird is found": "Vibrate" and "Play a sound" (both on by default, kept in
  UserDefaults by `AppSettings`) and "Try it". No visual flash yet (the web app's other half of #134).
- **Not yet checked on an iPhone:** whether the buzz and the chime come through while recording, and with the screen
  locked in the background (the Settings text does not promise it until checked).
- **Tests:** `BirdAlertTests.swift`: once while singing, again after 30.5 s, several birds in a window, a new session,
  the settings' defaults and memory, the chime's length and level (46 tests in all pass).

## 154. Species pages on the iPhone, with the web app's Wikipedia code ported

Dec 19, 2026. Sabih left the next step to me while the bird alert (#153) waits for a test on the phone; species pages
were the most self-contained of the parity steps (look, species pages, map).

- **Page:** `SpeciesPage` (opened from every bird row on Listen and "About this bird" on a sighting): colour and
  names, your sightings of it (count, last heard), then "About this bird" as the web app's `about-bird.ts`: the
  Wikipedia summary (picture with its Commons artist and licence, description, extract, link, "looked up by … name ·
  text CC BY-SA 4.0 · saved …") and the Description / Song and calls / Habitat / Diet excerpts as folds. Pull down to
  fetch again. Not done: the web app's species history map and clip player, the "Not usual here" card (#140), Ask.
- **Code:** `Wiki/WikiText.swift` ports `html-text.ts` (`decodeEntities`, `htmlToText`) and `wiki-sections.ts`
  (`parseSections`, `truncateAtSentence`, `pickSections`), working in UTF-16 units with NSRegularExpression so the cuts
  land where JavaScript's do; `Wiki/WikiClient.swift` ports `getSpeciesSummary` and `getSpeciesSections`: scientific name
  first, then common name; disambiguation pages skipped; offline falls back to the saved copy. Saved as JSON in
  Caches/wiki (iOS may clear caches when space runs low; the page then fetches again). Requests name the app
  ("SabihsBirdbrain-iOS/1.0 (https://sabihs-birdbrain.vercel.app/; on-device bird ID app)", as Wikipedia asks; the web
  app sends its own `WIKI_USER_AGENT`) and carry only the bird's name. The browser-only `origin=*` is left out.
- **Checked:** `scripts/export-ios-fixtures.mts` now also writes the web app's own Wikipedia fixture
  (`tests/fixtures/wiki-extract-redpoll.json`) and what `wiki-sections.ts` makes of it; `WikiTests` requires the Swift
  sections, picks and truncations to be equal to it, plus the web app's `html-text` cases, page and section URLs, the
  Commons file name and the TextExtracts request. Live check from the Mac: both endpoints answer for *Acanthis flammea*
  (summary "Redpoll" with a picture; the article's "Food and feeding" heading is picked as Diet). 50 tests pass.
- **Not yet seen on the phone** (installed, not opened).

## 155. The Map tab on the iPhone: Apple Maps, the web app's 1 km places, names from Apple

Dec 19, 2026. Sabih: "Start the map tab".

- **What it shows** (`ios/Birdbrain/Birdbrain/Map/MapTabView.swift`), as the web app's Map tab (#72, #73): a map with
  every located sighting as a dot in its bird's colour (tap: its sighting page), the line "Dots are sightings in each
  bird's colour…", a Birds | Places switch (remembered), and cards. Birds: one card per bird, most sightings first,
  with count and last date. Places: one card per 1 km area, with its name (or "Near 41.672, −93.698" and "Looking up the
  name…" until one arrives), sightings and birds, and up to six colour dots. Tapping a card zooms to its sightings and
  fades the other dots; a place also gets its dashed 500 m circle; tapping it again lets go. Not done: the web app's
  marker clustering, the compact card with the bird's photo, copy / Google Maps links.
- **Map:** Apple Maps (MapKit), points of interest hidden. The web app uses OpenStreetMap tiles through Leaflet; on the
  phone MapKit needs no key, works with the system's privacy settings and draws offline what it has cached.
- **Places:** `Areas.swift` ports `src/geo/areas.ts` (leader clustering oldest first, the 500 m–1 km edge rule, centres
  never moving, `roundCell`, `haversine`, `speciesOrder`) and `formatNear`, with stable sorts and JavaScript's rounding.
  `scripts/export-ios-fixtures.mts` now writes 300 seeded sightings round Johnston, Iowa and the web app's own grouping
  of them (37 areas); `AreasTests` requires the same areas, centres, keys, members in order, bird order and titles,
  plus centres at least 1 km apart and the edge rule.
- **Names:** Apple's reverse geocoder (`MKReverseGeocodingRequest`, iOS 26+) instead of OpenStreetMap's Nominatim:
  the map already comes from Apple, and Nominatim's policy allows one request a second for all users of an app. It is
  sent only what the web app sends Nominatim: the area's centre rounded to 3 decimals (about 100 m), one at a time,
  only while Places is shown, stopping at the first failure; names are kept on the phone for 180 days. Apple's answers
  seen live (Dec 19, from the simulator, on the web app's test places): "6150 Merle Hay Rd" / "Johnston, IA"; a bare
  postcode "50109" for a spot between roads; "296–298 Sapsucker Woods Rd" / "Ithaca, NY"; "Spandauer Straße" /
  "Berlin, Germany"; "North Pacific Ocean". So `PlaceNames.label` drops a leading house number (digits, one letter, or a
  range, so "1st Avenue" stays), uses the town when the name is only a postcode, and puts "town, state" on the second
  line without repeating the title (the region field alone is the country).
- **Tests:** 54 pass. **Not yet seen on the phone** (installed, not opened).

## 156. The web app's look on the iPhone: its two themes, header, eclipse switch and Listen layout

Dec 19, 2026. Sabih: "Start the look".

- **Tokens** (`ios/Birdbrain/Birdbrain/Theme/Theme.swift`): "Forest Night" and "Field Guide, cream" from
  `src/styles.css` (the guide's table differs for light `--muted` and `--warn`; the stylesheet is what the web app
  shows), the 8 pt spacing, 20 pt card and 14 pt control radii, cards on the card colour with a 1 pt line. All app
  colours come from the palette in the environment. Type: the system font (San Francisco), which is what the web
  app's `Inter, -apple-system, …` stack shows on an iPhone, at the guide's sizes and weights.
- **Theme choice:** the web app's rule (#145): the stored choice (`birdbrain.theme`, "light" / "dark"), else the
  phone's setting, dark when it says nothing. Differs: the phone's setting is read when the app starts and each time
  it comes back to the front, not live while open. Settings shows the theme and "Follow the phone's setting again".
- **Eclipse switch** (`EclipseSwitch.swift`): `EclipseLook` is a port of `eclipseLook` and `eclipseEase` (equal to the
  TypeScript at every 1% of `p`, `eclipse.json` from `export-ios-fixtures.mts`); the same 1.8 s glide, settle after a
  drag, 4 pt tap/drag threshold, reduced motion = instant, VoiceOver "Dark mode" with on/off and adjustable. Drawn in
  SwiftUI at the web app's phone size (60 pt in a 44 pt target): the glass skins as gradients, the icon in a Canvas
  (rays, the body with the disc's bite cut out, a blurred corona, the disc), ghost sun/moon as SF Symbols. The page
  under the header dims to black by totality where the colour scheme flips, then lifts; the header dims too, the
  switch stays lit. A first drawing had a round thumb overflowing the track (the glow sized the thumb); fixed after
  the screenshots showed it.
- **Header** (`AppHeader`): the web app's icon, "Sabih's Birdbrain", a status pill ("Ready", "Starting…",
  "Listening", "Paused", "Mic blocked") and the switch, on every screen; the Listen model moved to the app's root so
  the pill knows. Main pages open with a page title as `pageTitle()` (not Listen); the navigation bar shows only on
  pages pushed on top (sighting, species).
- **Listen** (Focus layout): the Ready card ("✓ Ready", "Point the bottom of your phone toward the sound.") with
  the one filled button, a 220 pt accent circle with a soft ring, mic and "Start listening"; while listening, the
  darker panel (forest in light) with "Listening · 0:03", the live meter, "Keeps listening with the screen off" and
  "Stop listening"; result cards with the bird's Wikipedia picture (cached; a sage tile with a bird outline until
  then), a colour square and name, the scientific name, "best 95% · Heard once · just now"; the location line as a
  chip; the details folded under "How BirdNET decides"; the BirdNET credit line.
- **Icon:** `scripts/make-ios-icon.mts` draws the web app's `public/icons/icon.svg` edge to edge at 1024 px (iOS
  rounds it) with Playwright, using the Mac's Google Chrome when Playwright's own Chromium is not installed. The header
  uses `icon-192.png`.
- **Not like the web app:** the tab bar is iOS 26's floating one in the accent colour, not the web app's flat bar;
  Recordings and Species tabs do not exist yet; BirdAmp, the waveform and spectrogram are not ported.
- **Checked:** `ThemeTests` (eclipse values, ease, the theme rule, a tap's glide swapping at half-way, reduced
  motion); `BirdbrainUITests` takes screenshots of Listen, Sightings, Map, Settings and the eclipse at totality in both
  themes (seen on the simulator; 58 unit tests pass). Not yet seen on the phone (installed, not opened).

## 157. The Recordings tab on the iPhone: saved windows, imported files analysed on the phone

Dec 20, 2026. Sabih: "Keep going"; Recordings is the web app's second tab and the phone already saved windows.

- **One model:** `BirdModelHost` loads BirdNET+ V3.0 once and runs every call on one serial queue; Listen and imports
  share it, so a classifier is never used from two threads (the web app's worker serialises jobs the same way).
- **Import** (`Importer`, `Audio/FileImport.swift`), as the web app's "Import audio file" (#18): any audio file iOS can
  read, copied out of the picker first, decoded with `AVAudioFile` and `MonoResampler` to mono 48 kHz, cut to 60 s
  (`MAX_IMPORT_SECONDS`), saved as a recording (source "import", 16-bit WAV, raw), then analysed in `planWindows`
  windows (3 s, a new one every 1.5 s, a last piece of 1 s or more padded with silence) after the 150 Hz low-cut, as
  `prepareForAnalysis` does. Birds at or above 60% are saved as detections of the recording (source "import",
  `sessionId` = the recording's id, `offsetSec` = the window's start), so each file is its own stream of sightings;
  the location filter from Listen applies when Listen has worked one out, else none. No position is stored for an
  imported file. Progress shows "window 3 of 39".
- **Found while testing:** a file ends, so the sample-rate converter's delay (about 0.08 s at 44.1 kHz) was lost
  at the end; `MonoResampler.finish()` drains it at the end of a file (5 s at 44.1 kHz now gives exactly 240,000
  samples). Live listening never ends a stream, so it is unchanged. I also first expected the wrong last window for
  10 s (432,000); the web app's own `planWindows` gives 360,000 padded, as the port does.
- **Screens:** Recordings (page title, the import card with "Recordings are 16-bit WAV at 48 kHz, kept on this phone
  only…", then a card per recording newest first: its top bird or name, "date · 0:03 · 281 KB · import · 95%", up to
  three birds as colour bars, "Also: …"); a recording's page (play, the birds found with the times in the file, each
  opening its species page, delete). Delete offers the web app's two choices (#138): "Delete the sound, keep the
  birds" (they stay in Sightings without sound) or "Delete the sound and its birds" (a sighting with windows left is
  rebuilt from them in place, keeping its id; one with none left goes).
- **Not done:** the web app's "Tap Record while listening" (a long recording of a session), re-analysing a recording,
  "Why this ID".
- **Tests:** `RecordingsTests`: the web app's `planWindows` cases and the real sizes, decoding stereo 44.1 kHz to mono
  48 kHz and the 60 s cap, importing `birdnet-sample.wav` end to end (Redpoll above 0.8, an "import" recording of
  3 s), and deleting a clip keeping or removing its birds (62 tests pass). Recordings is in the screenshot test.

## 158. Importing the web app's sighting exports on the iPhone

Dec 20, 2026. Sabih: "Start the import" (the V2 plan in CLAUDE.md: "import the PWA's CSV/GeoJSON exports").

- **What comes over:** the web app exports sightings, not windows (Settings › Export › "Export CSV", every sighting;
  "Export GeoJSON", those with a position; `src/export/`). `WebImport` reads either, by content: RFC 4180 CSV with a
  byte-order mark allowed, or a FeatureCollection of Points ([longitude, latitude]). Each becomes a `SightingRecord`
  with its web id, times, names, peak confidence, windows, position and accuracy, source and "sound only"; no
  detections (the export has none), no recording (the sounds stay in the browser), `sessionId` "web-import". Its page
  says "Brought over from the web app; its sound stayed in the browser."
- **Twice is once:** a sighting whose id is already on the phone is skipped, so the same file, or the CSV after the
  GeoJSON, adds nothing twice ("Added 4 sightings; 3 already here").
- **Names:** a V2.4 name V3.0 renamed or merged is stored under V3.0's (scientific and English, from the web app's
  `v24-names.json` and V3.0's `labels.json`, now copied into the app by `fetch-models.sh`), which is how the web app
  shows such rows (#136); the phone runs only V3.0. Unlike the web app, the stored name changes; the web id keeps the
  link to the original row.
- **Precision:** the CSV has 4 decimals of confidence and whole metres of accuracy (as `sightingsToCsv` writes them);
  the GeoJSON keeps the accuracy as stored.
- **Tests:** `scripts/export-ios-fixtures.mts` writes four awkward sightings (a comma and quotes in a name, no
  position, sound only, a V2.4 name, an imported recording, a fractional accuracy) with the web app's own
  `sightingsToCsv` and `sightingsToGeoJson`; `WebImportTests` reads both back against the originals, imports CSV then
  GeoJSON (4 added, then 0 added and 3 skipped), checks the V3.0 name, and CSV edge cases and wrong files (66 tests
  pass). Not yet tried with a real export from Sabih's web app.

## 159. Accounts on the iPhone: the same server and accounts, sign-in, and "Ask about this bird"

Dec 20, 2026. Sabih: "Start accounts". This step: signing in and Ask; friends, sharing the bird list, My account
(name, password, delete) and the admin pages are later steps.

- **Server unchanged:** the app calls `https://bird-brain.duckdns.org` as the web app's `ApiClient` does (JSON,
  `Authorization: Bearer`). CORS only concerns browsers, and the login, sign-up and verify routes call Better Auth from
  inside the server without the request's headers, so its trusted-origins check never sees the app; signed-in calls
  carry the bearer token as the web app's do. Checked live with read-only requests: `/health` 200, `/v1/ai-services`
  200, `/v1/me/birds` without a token 401 `unauthorized`.
- **Sign-in** (`Account`, `SignInSheet`): email and password; a verified member gets a session at once, the admin or
  an address never proven gets a challenge and types the 6-digit emailed code (#129); "Create an account" (name
  optional, 8–128 characters twice) always confirms with a code and then waits for approval; "Forgot your password?"
  sends the web app's reset link. The web app's error words (`describeApiError`). The session (token, expiry, user) is
  kept in the Keychain (this device only, after first unlock), never in UserDefaults; Settings re-checks it
  (`/v1/auth/refresh`) and a 401 signs the phone out. Settings › Account shows the name, email and status (Member,
  Admin, Waiting for approval) and Sign out. Signing in stays optional.
- **Ask about this bird** (`AskBox`, on species pages, approved members only; locked notes otherwise, as
  `ask-box.ts`): 3–500 characters, the answer with cited sections and sources, the web app's warning and its "Sends:
  species, question, region …" line. `AskRegion` ports `src/geo/region.ts` (five boxes, the Mississippi line,
  `isNearbyQuestion`, `shapeAskRequest`, `roundCoordinate`); on 387 seeded points and ten questions it gives exactly the
  web app's answers (`ask-region.json` from `export-ios-fixtures.mts`). The position comes from the app's one
  `LocationService` (Listen's last fix); none means "location off" and region "none".
- **Location wording corrected:** with Ask, a rough area can leave the phone, so the location permission text now
  reads "It stays on your iPhone, except a rough area sent with a question you choose to ask."
- **Found while testing:** a sheet attached to a view inside a List row closed itself as the row redrew; the sign-in
  sheets are now on the page.
- **Not yet tried with a real account** (that needs Sabih's sign-in on the phone). Tests: `AccountTests` (regions,
  nearby questions, the shaped request, both login answers, error words, the Keychain), the sign-in sheet in the
  screenshot test; 71 unit tests pass.

## 160. Friends and the account's bird list on the iPhone

Dec 20, 2026. Sabih: "Start friends".

- **Bird list** (`BirdList`, `FriendsModel.sync`), as the web app's `SpeciesSharer` (#139): for an approved member,
  this phone sends its whole set of birds to `/v1/me/birds/sync`: per bird only the scientific name and the local day
  of its latest sighting (`buildSharedSpeciesList`: newest first, at most 2,000), with a random device id made once
  (UserDefaults) and the label "iPhone · Birdbrain app". It replaces what the phone sent before; the account's list is
  the union of its devices. Sent when the app starts or comes to the front and after each listening session (the web
  app sends 5 s after each change); nothing is sent while signed out, waiting for approval or not a member. Sightings
  imported from the web app's export count too (the browser already sent them; the union keeps one).
- **Friends page** (Settings › Account › "Friends and sharing", approved members), as `friends-panel.ts` and
  `devices-list.ts`: "Share my species list" (`/v1/me/sharing`) with the web app's status lines and its consent text
  in "What friends see"; invites for you (Accept / Decline); your friends with "since", a "Share with <name>" switch each
  (`/v1/friends/<id>/share`; the friend's own direction is theirs) and swipe to remove; "Add a friend" by email with the
  web app's notes; Your devices with "Forget" (not for this phone). The server's own words come back as the message.
- **Spotted by:** species pages show "Spotted by Bea, Alex, Sam and 1 more" and each friend's last day, from
  `/v1/friends/species` (`indexFriendsSpecies`, `describeSpottedBy`, `fmtDay`), fetched with each sync. Signing out
  clears it.
- **Checked:** `scripts/export-ios-fixtures.mts` (run with `TZ=America/Chicago`) writes the web app's
  `buildSharedSpeciesList` of 120 seeded sightings, with times either side of midnight, and its `indexFriendsSpecies` /
  `describeSpottedBy` of four friends; `FriendsTests` requires the same list to the day and the same rows and words,
  a device id the server's pattern accepts, and that nothing is sent without an approved account (75 tests pass).
  Not yet tried with a real account and friend.

## 161. My account on the iPhone

Dec 20, 2026. Sabih: "My account page".

- **Page** (`MyAccountView`, Settings › Account › "My account"), as the web app's (`account.ts`, #79): the avatar
  letter, name, email and the Admin / Member label with the web app's status line; "Display name" (tap to edit; 1–40
  characters, what friends see; `/v1/me/name`); "Change password" (current, new twice, 8–128; `/v1/me/password`
  ends every other session and its new token replaces this phone's); a link to Friends and sharing for members; Sign
  out; "Delete my account" on its own screen.
- **Delete** (`DeleteAccountView`): the web app's warning ("Deletes your account, friends, invites and shared list at
  once. No undo…"), the password, and the word DELETE typed in capitals (checked on the phone first, then by the
  server, `/v1/me/delete`). A refusal keeps the session; success signs the phone out and says the sightings and
  recordings on this phone are kept. Not offered for the admin account ("not available for the admin account").
- **Error words** added from `describeApiError`: wrong current password, wrong password, DELETE mismatch, admin
  account.
- **Tests:** `MyAccountTests` against `FakeServer`, a URLProtocol that answers for bird-brain.duckdns.org inside the
  tests and records what was sent, so no test reaches the real server: the name trimmed and saved, the new token
  after a password change, a refused change keeping the session, a refused delete keeping it, the right body and
  path for a delete and the session gone after it (77 tests pass). Not yet tried with a real account.

## 162. Listen's layout refined after Sabih's screenshot

Dec 20, 2026. Sabih sent Listen from his iPhone 17 Pro (dark, a larger text size): "Layout could use some refining".

- **Status pill cut to "Rea…":** the title took its full width first. Now the pill keeps its size (`fixedSize`, higher
  layout priority) and "Sabih's Birdbrain" shrinks to fit (down to 60%).
- **Empty band under the Ready card:** the button had extra padding and everything sat at the top. Now, with nothing
  else on screen, the Ready card fills the height with the button centred in it, and "How BirdNET decides" and the
  credit sit at the foot. With results the page flows as before.
- **Credit line:** one sentence (an attributed string), so it wraps as text at large sizes, with "BirdNET" as an
  underlined link (design guide §5).
- **Checked:** the screenshot test now also shows Listen at the XL and accessibility-medium text sizes in dark; the
  status word stays whole at both.

## 163. The admin pages on the iPhone

Dec 20, 2026. Sabih: "Do the admin pages next".

- **User management** (Settings › Account › "Manage users", only for the approved admin, as the web app's only
  entry): the accounts with email, status, name and sign-up date; per account the web app's buttons by status
  (`userActions`: Approve, Reject, Disable, Send reset link, Delete; none on the admin), each asking first in the web
  app's words (`confirmText`), Delete only once their email is typed again (case and outer spaces ignored), and the
  result in plain words (`resultText`); a vanished account says "That account no longer exists." Links to Usage and Ask
  costs, as on the web page.
- **Ask costs:** the provider rows in the configured order (`providerRows`: Claude with its estimate or "?", Gemini
  "below", Ollama "plan"), the monthly Gemini cap line, and per UTC day calls, cache hits, tokens and USD with a total
  (`sumCostDays`, `fmtUsd`).
- **Usage:** Today / 7 days / 30 days; the four tiles; listens per day as a line (Swift Charts); screens, layouts,
  model back-ends, devices and time zones as bars with the web app's labels and "Other" folding (`groupCounts`,
  `deviceLabel`, `timeZoneLabel`, …); errors; "Updated … (every 15 min)". It says the counts come from the web app only:
  the iPhone app sends none.
- **Fixed in passing:** `API.call` built URLs with `appendingPathComponent`, which would have encoded the `?` of
  `?range=7d`; it now uses the path as written.
- **A test reached the real server once:** two suites using FakeServer ran in parallel and one unregistered it while
  the other ran, so one admin call ("send reset link" for a made-up id, with the made-up token "tok") went to
  bird-brain.duckdns.org and was refused with 403 `forbidden`; nothing changed there. FakeServer is now registered for
  the whole test run and never removed, and every suite that uses it sits under `ServerTests`, serialized.
- **Tests:** `AdminTests` port the web app's cases from `admin-users.test.ts`, `admin-costs.test.ts` and
  `usage-labels.test.ts`; `AdminCallTests` check the endpoints, the token and that a query stays a query (82 pass, twice).
  Not yet tried with the real admin account.

## 164. The web app's live visuals on the iPhone

Dec 20, 2026. Sabih: "Port web visuals first" (before a custom 3D view; see the next entry when it comes).

- **What:** under "How BirdNET decides" on Listen (open for the session once opened, as on the web), the web app's
  three live views: the waveform (last 3 s, 100 columns a second, min/max per column, auto-scaled with "×N"), the
  spectrogram (last 10 s, 1,024-point FFT every 960 samples = 50 columns a second, 0–15 kHz in 256 rows, the
  Inferno colour map, the colour window following the loudest recent bin with 60 dB below it), with the dashed box
  for the 3 s being analysed and a bar in each bird's colour under every window that found one, and the confidence
  per bird over the last 60 windows (at most 6 birds, threshold dashed, a legend naming each). The web app's
  captions behind an ⓘ. Before any listening it says where they will appear.
- **How:** `VizMath` ports `colormap.ts` (the table rounded half to even, as a `Uint8ClampedArray` stores it),
  `autoscale.ts` (`PeakFollower`, `gainForPeak`, `AdaptiveDbRange`, `columnDb`) and the periodic Hann window, with the
  FFT from Accelerate (`vDSP_fft_zripD`, halved to the usual scale). `LiveVisuals` is fed the raw 48 kHz sound by a new
  `MicrophoneCapture` event and each window's result by `ListenModel`; it keeps the spectrogram as a ring of columns
  and builds the image when drawn. It also keeps the newest column's dB per row, the data a custom visualization can
  read.
- **Checked:** `scripts/export-ios-model-fixtures.mts` now writes `viz.json` from the web app's own code: the colour
  table, three spectrogram columns of the sample clip, the adaptive range and the waveform gain on input sequences.
  `VizTests`: the table and both scalers identical, the columns within 0.01 dB. `LiveVisualsRenderTests` feeds 9 s of
  the sample clip and five results without a microphone and draws the view (checked by eye; first my test expected
  two marks and a gain above 1, but three windows were over 60% and the clip is near full scale). 85 tests pass.
- **Not done:** the web app's numbered pipeline steps and its chip strip (the steps line stays as text), "Why this ID"
  on recordings.

## 165. A 3D view of the sound and the birds (iPhone)

Dec 20, 2026. Sabih asked for a custom 3D view fed by the model ("a mixture of both truth and art"), with the other
visuals; from two mock-ups he picked layout B (visible straight away under the confidence timeline, inside "How
BirdNET decides") and labels with name and number.

- **Truth:** each box is one of the newest window's top birds (at most 5, from 3%), in its species colour, sized and
  raised by its confidence, labelled "Redpoll 0.93"; confidences glide between windows (0.6 s). The 64 points are
  bands of the live spectrum (the spectrogram's newest column, the same 60 dB window), low notes at the bottom, high at
  the top, pushed out and lit by their energy.
- **Art:** the bands on a golden-angle spiral, a web between bands, lines from loud bands to each bird (brighter where
  a loud band meets a confident bird), a faint grid, additive blending so crossings glow, a slow camera drift; drag
  to turn and tilt. A bird keeps its place from a hash of its scientific name.
- **How:** `Viz3D/Scene3D.swift` builds each frame's lines and points (pure, tested) and the camera; `Renderer3D.swift`
  draws them with Metal; `BirdField3DView.swift` is an `MTKView` at 60 fps with UILabels placed over the boxes,
  nudged apart so they never overlap. The shaders are compiled from source at start (`makeLibrary(source:)`): a
  `.metal` file needs Xcode's separate Metal Toolchain download, which this Mac lacked.
- **Checked:** `Scene3DTests` builds the scene from the sample clip's spectrum with three birds, checks labels land on
  screen and never overlap, and draws it offscreen (looked at by eye). 90 tests pass. The eclipse timing test, which
  failed once on a busy machine, now checks at 0.3 s instead of 0.6 s.

## 166. The 3D view in the chart's place, sharper, and Listen holds still

Dec 20, 2026. Sabih, after the first look at #165: make it higher definition; "everytime a detection is made the
screen skips up to the top", annoying "if the user is enjoying the visualization"; and let the 3D view take the line
chart's place, its text kept under it.

- **Sharper:** an `MTKView` draws at 1 pixel per point unless told, so the view was a third of the iPhone 17 Pro's
  density: `contentScaleFactor` is now the screen's scale, with 4× multisampling for smooth thin lines (the offscreen
  picture resolves the same way).
- **In the chart's place:** the confidence chart (Swift Charts) is gone from Listen; the 3D view (320 pt) sits under
  the spectrogram, then the chart's legend (birds over the minimum, in their colours) and "Your minimum: N%".
- **Holding still:** each detection adds or grows a bird card above the visuals, which pushed them down the screen.
  Listen's sections now have ids in a `scrollTargetLayout`, and `scrollPosition(id:anchor: .center)` keeps the section
  in the middle of the screen where it is; the new bird card is there when you scroll up. Not yet checked on the phone
  with real detections.
- **No waveform:** Sabih: "remove the top most visualization, the one above the spectrograph". Listen shows the
  spectrogram first; `LiveVisuals` still keeps the waveform's columns and gain (tested, cheap), unused on screen.
- **Test:** the eclipse test no longer checks the glide at fixed times (it failed when other tests kept the main
  thread busy); it waits for the glide and checks at every step that dark shows from halfway and not before.

## 167. No box round the header title during the eclipse (iPhone)

Dec 20, 2026. Sabih's screenshot: switching light/dark, "a box artifact shows around the heading text". The header's
icon, title and pill had their own veil on top of the header background's veil, so mid-eclipse they sat in a darker
rectangle. The veil is now on the background only; the switch still draws over it, lit.

## 168. Delete a whole day (iPhone)

Dec 20, 2026. Sabih: "there should be an easy way to delete all recordings and sightings for a particular day", for
clearing out a day of testing the app.

- **Where:** Sightings already lists by day; Recordings now does too. Each day's heading has a trash button
  (`Storage/DeleteDay.swift`: `DayHeading`, `deleteDayConfirmation`). One question, naming the day and what goes
  ("2 sightings and 1 recording will be deleted from this phone. This can't be undone."), then "Delete this day".
- **What goes** (`SightingStore.deleteDay`): the day's sightings (by last time, as the list groups them) with their
  windows, the day's recordings (by when they were made) with their sound files and windows, and any other window
  heard that day. A sighting from another day that lost windows is rebuilt from the rest (a sighting across midnight
  keeps the later windows), or goes if none are left; a recording from another day whose windows all went goes too,
  as when one sighting is deleted. On this phone only: the account's bird list is not touched.
- **Checked:** `deletingADayLeavesOtherDays` (two days and a sighting across midnight, a fixed UTC calendar), and by
  hand in the simulator with seeded sightings: the counts in the question, the day gone from both tabs, the other
  day left. 91 tests.
- **Test:** the eclipse test (#166) failed once more in a full run: its polling missed the glide's first half. It no
  longer samples the glide at all: nothing has moved right after the tap, it ends dark, and the swap at halfway is
  checked exactly by dragging the thumb. Three full runs passed.

## 169. The 3D view as a sound tree; the visuals hold still; a fake microphone (iPhone)

Dec 20, 2026. Sabih: "make the 3d visualization higher fidelity and more visually distinctive", and the screen still
jumped to the newest bird card: he likes that, but wants it off while the visuals are open.

- **The jump, found:** #166's `scrollPosition(id:anchor: .center)` was itself pulling the page back to the bird card
  on every window (seen in the simulator: scrolled down, back up within 2 s; gone with the modifier off). I had
  shipped it untested on real detections. What was left is the plain effect: a new card (half a screen with its
  photo) pushes everything below it down. Now, while listening with "How BirdNET decides" open and on screen, the page
  is scrolled by exactly the height added above the visuals (`onGeometryChange` on the card's top in the content,
  `onScrollGeometryChange` for the offset, `ScrollPosition.scrollTo(y:)`). Closed, a new card shows as before.
  Checked in the simulator: the 3D view's top edge at the same y before and after the first bird card.
- **Fake microphone (debug builds only):** `-birdbrain.fakeMic <file>` plays a sound file, looped, in place of the
  microphone and skips the permission question (`MicrophoneCapture.fakeFile`), as the web app's e2e fake microphone.
  With `public/samples/birdnet-sample.wav`, Listen can be tried in the simulator; that is how the jump was found.
- **The 3D view, redrawn** (`Scene3D`, `Renderer3D`): a tree. Truth: the trunk is the live spectrum wound four turns
  up a spiral, each band pushed out and lit by its energy; each bird is a crystal in the canopy, sized and raised by
  its confidence, with a ring round it filled to the confidence and its label. Art: the colour of pitch (amber, pink,
  violet, blue), fading trails of the spiral (six earlier moments), curved strands from the 14 loudest bands up to
  each bird with light running along them, a radar floor rippling with loudness, dust. Every line is now a
  camera-facing strip with a bright core and a soft halo, every point a soft round light (two pipelines, one 64-byte
  vertex, buffers reused); the first version's 1-pixel lines are gone. The first render was washed out to white;
  the alphas were cut until the pitch colours survive. The camera sits further back and higher so the whole canopy
  is in view from every side (`birdsStayInView` checks 24 directions, wide and narrow); labels are kept inside the
  frame (`keepInside`). Before, a bird's box could leave the frame (seen in the simulator).

## 170. The first 3D look again, in glowing strips, quick with the sound (iPhone)

Dec 20, 2026. Sabih, on #169's tree: "i prefered the previous stlye just higher fidelity and smoother but quick
animations to match the sounds of the birds".

- **Look:** #165's scene again (the golden-angle cloud of bands, the web between them, lines to each bird's box, the
  square grid, labels), drawn with #169's renderer: every line a camera-facing strip with a bright core and soft
  halo, every band a soft round light sized by its energy, a light in each box, full density, 4× multisampling. The
  tree (trunk, crystals, rings, trails, running lights, radar floor, dust) is gone.
- **Motion:** a band follows the sound within about 25 ms up and 110 ms down (`Scene3D.respond`, exponential, the
  same at 60 or 120 frames a second; before, a fall took about a third of a second), after `punch` (a smoothstep)
  sinks the background and keeps calls loud, so each note of a call flicks the points and lines. Confidences glide in
  0.35 s (0.6 s before).
- **In view:** birds sit on a ring of 1.5 (1.7 before) with the camera at 5.4; `birdsStayInView` checks every box
  corner from 24 directions on a wide and a narrow view.
- **Holding still, measured:** logging the scroll numbers in the simulator showed #169's correction is exact (the
  page above the visuals grew 324 points, the offset moved 468 → 793); my doubts came from reading the position while
  a swipe was still coasting. Two changes: the correction runs after the layout pass (at the page's bottom there is
  nowhere to scroll until it has grown), and not while a finger is down or the page is coasting
  (`onScrollPhaseChange`), where it could cut a scroll short. Measured settled: the 3D view's top at 646 before the
  first bird card and 636 after six detections (simulator tool points, about 5 on screen).

## 171. A smoother eclipse (iPhone)

Dec 20, 2026. Sabih: the light/dark change "is a bit jittery. It sometimes get stuck at the moment of the eclipse and
the animation also stutters a bit around that time."

- **Measured** (simulator, a debug log of every step): the glide stepped on a 16 ms `Task.sleep`, about every 17–18 ms,
  out of time with the screen (60 Hz there, up to 120 Hz on the iPhone 17 Pro): uneven steps. At totality one step
  took 65 ms on a fresh launch and 132 ms after visiting every tab, and the glide, timed by the clock, then jumped on
  to catch up. Swapping only the app's palette costs nothing measurable; the whole stall is iOS restyling every
  loaded screen for the new `preferredColorScheme`, which the app cannot split or hurry.
- **Changed:** the glide runs on a `CADisplayLink` (`Glide`, 60–120 Hz) and moves by each frame's time, capped at two
  60 Hz frames (`Eclipse.step`), so the stall becomes a hold at totality, under the full veil, and the glide carries
  on smoothly (largest step after it: 0.023 of the way, two frames' worth). The veil is its own view (`EclipseVeil`):
  read in `ContentView` and the header it made their bodies run again on every frame.
- **Not changed:** the swap still costs what iOS takes; on the phone, with listening and the 3D view running, the
  hold may be longer than the simulator's. Not measured on the phone.

## 172. The Listen layouts on the iPhone: Consolidated, Focus and BirdAmp

Dec 20, 2026. Sabih, comparing the iPhone app with the web app: "Layouts seem to me missing", then "Start the layouts".

- **Choosing** (`Listen/ListenLayout.swift`): `ListenLayout` (Consolidated, Focus, BirdAmp) is kept in UserDefaults
  (`birdbrain.listen.layout`, Focus on first run as #63). "Layout: Focus" sits at the bottom right with the layout's
  picture (the web app's wireframes, BirdAmp's bolt on a white tile) and opens a sheet: each layout with its one line,
  a tap switches the page behind and the tick shows, Done or ✕ closes it (#101, #131). Shown only when not listening
  or paused. Settings has the same choice as a "Listen layout" section. BirdAmp is offered to approved members only;
  a saved BirdAmp choice shows Focus when signed out and comes back on sign-in (`effective`, as `effectiveLayout`).
- **Consolidated** is the page Listen had (#156, #162): the Ready card with the round button, the panel on top while
  listening, a card per bird, "How BirdNET decides".
- **Focus** follows #83: the big Start page until the first Start of the day (kept for the app's run, as the web app's
  `sessionStorage`), with "Last bird: …"; after it, the location line, one large card for the latest bird,
  "Earlier birds (N)" / "Hide earlier birds" opening the others under it, and the controls pinned above the tab bar:
  the full-width Start bar when stopped, the listening panel while listening. **Not like the web app:** Focus keeps
  "How BirdNET decides" (the spectrogram and the 3D view) at the foot; the web app's Focus has only a link to Help.
- **BirdAmp** (`Listen/BirdAmpView.swift`, pure parts in `BirdAmpParts.swift`, ports of `library.ts`, `lcd.ts` and
  `windows.ts`) follows #110 and #111: three docked windows with gold ridged title bars. The player: play-state and big
  clock (amber when paused) over the oscilloscope (the live waveform, auto-scaled), the scrolling bird with ***
  separators and confidence words, the info boxes (48 kHz, BirdNET 3.0 or 2.4, MONO lit, STEREO dim), the level
  meter with the automatic gain written on it, the spectrogram strip, Prev / Listen / Pause / Stop / Next with EQ and
  PL, and the location line with the held-back count. Confidence: the 3D view (the iPhone's stand-in for the web app's
  chart, #166), "MIN 60%" and the legend. The BirdAmp Playlist: HEARD / TODAY / ALL BIRDS / NEAR YOU (the location
  model's birds for here and this week, ✓ when spotted), numbered rows, the marquee's bird on the navy bar, search and
  the total box; rows open the species page. Each window: _ windowshade (the player keeps clock, bird and ▶ ❚❚ ■),
  ▢ full size, × close ("Windows hidden" brings it back); saved as `birdbrain.birdamp.v1`. Dark in both themes.
- **Pause** (`ListenModel.pause()`, as `pauseListening`): the microphone is released, the session, its birds and the
  clock are kept (`elapsed(at:)` adds the stretches); Start carries on in the same session, the visuals' marks carry on
  from where they were (`segmentBase`); Stop ends it. The header says "Paused"; the other layouts' Ready card says so
  with "Carry on" and "Stop listening".
- **Left out on the iPhone:** (● REC came next, #173; ⇅ Flip, #174) dragging windows by ⠿
  (a menu moves them up or down: a drag fights the page's scrolling), the skinned header and tab bar, the town name in
  NEAR YOU's total and the marquee's place line.
- **Debug only:** `-birdbrain.debugBirdAmp YES` offers BirdAmp without an account, for the simulator.
- **Checked:** `ListenLayoutTests` (members-only rule, the stored choice, playlist rows, totals and words, the clock,
  windows moving, shading and closing and bad saved data); 99 unit tests and the screen tests pass. In the simulator
  with the fake microphone: each layout ready and listening, the sheet, Focus's large card and Start bar, BirdAmp
  listening, pause (clock held at 00:18), carry on (same session, 8 → 15 detections), windowshade and TODAY. Not yet
  seen on the phone.

## 173. "● Record" on the iPhone, and BirdAmp's ● REC

Dec 20, 2026. Sabih: "Start the record button".

- **As the web app** (`startRecording` / `stopRecording`, #40, #119): while listening, "● Record" sits beside "Stop
  listening" in the listening panel (Consolidated, and Focus's panel above the tab bar); BirdAmp has ● REC after Next.
  A tap starts saving what the microphone hears, raw (before the low-cut), mono 48 kHz; the button turns red and shows
  the time ("■ 0:12"; ● REC: a dark red key, the dot pulsing, the time for "REC"). A second tap, Stop, Pause, a
  microphone failure or the 10 minute limit saves it to Recordings as "Recording <date> at <time>" (source "mic", the
  session's position), with the web app's notes: "Saved “…” (0:12). Find it under Recordings.", "Recording was too
  short to save." (under 0.5 s), "Recording reached the 10 minute limit and was saved."
- **Analysed when opened**, as the web app: a recording saved this way is not analysed while listening (its birds were
  already saved window by window). `RecordingRecord.analyzedAt` (new, optional) tells "not analysed yet" from "no bird
  found": the card says "Not analysed yet · open it to find the birds"; its page analyses it at once when the model is
  already loaded, or shows "Analyse", with progress (`Importer.analyseRecording`: the whole recording, up to 10 min,
  windows stamped from when it was recorded, the location filter Listen has). As on the web app, those detections are
  the recording's own sightings, beside the ones listening saved.
- **Checked:** `RecordingsTests` (a recorded sample saved unanalysed, then analysed to the Redpoll with source "mic"
  and the recording's time; names and times; no recording unless listening); 102 unit tests pass. In the simulator:
  Focus's "● Record" to "■ 0:06", saved with its note, "Not analysed yet" in Recordings, analysed on opening (Redpoll
  92%); BirdAmp's ● REC to 0:05, saved by ❚❚ Pause. Not yet on the phone.

## 174. ⇅ Flip on the iPhone

Dec 20, 2026. Sabih: "Start the Flip button".

- **As the web app (#126):** while listening, "⇅ Flip" turns the whole app 180° for pointing the phone's bottom (and its
  microphone) at a bird; pressed it reads "⇅ Flipped" and turns it back. It sits at the top right of the listening
  panel (Consolidated, Focus; the web app has it next to Record, which the panel's narrow Stop row has no room for) and
  after ● REC in BirdAmp ("Flip", lit "Back"). It lasts through BirdAmp's pause and turns back when listening stops.
  After a fresh Start (not a carry-on) a bubble "Pointing the bottom at a bird? Tap ⇅ Flip to turn the screen." shows
  for 3 s: above Focus's low panel pointing down, under Consolidated's panel and BirdAmp's keys pointing up; it takes no
  taps and goes when the screen turns. No usage count: the iPhone app has none.
- **How (`Listen/Flip.swift`):** iPhones with Face ID never turn an app to upside-down portrait, so, like the web app,
  the app turns itself: the window's root view gets a 180° UIKit transform, so taps and scrolling follow the turned
  picture (checked: Stop tapped on the turned screen). The safe areas are not swapped by iOS (the tab bar sat under the
  Dynamic Island in the first try), so `ContentView` swaps them by hand while turned. Sheets and alerts are not
  turned, as the web app's dialogs. The status bar stays where it is.
- **A turn with weight (Dec 20, Sabih: "smoother and have some weight to it"):** the first version animated the 180°
  transform over 0.35 s, which iOS interpolates as a squash through a flat line, not a spin. Now it is a real rotation
  (`transform.rotation.z`) on a heavy spring (`Flip.Motion`: mass 1.6, stiffness 110, damping 21, damping ratio about
  0.79): it swings round in about half a second, goes a few degrees past and settles by about 1 s; the picture sinks to
  93% mid-turn, a light tap is felt as it starts and a firmer one as it lands, and the swapped safe areas spring with
  it. A tap mid-turn swings back from where it is. The corners uncovered mid-turn show the page colour, not black.
  Reduce Motion: at once, no taps. Seen frame by frame in a simulator recording; not yet felt on the phone.
- **Checked:** `ListenLayoutTests.flipWordsAndBubble`; 103 unit tests and the screen tests pass. In the simulator:
  the bubble in Focus and BirdAmp, Focus turned with the header by the home bar's end and the tabs clear of the Dynamic
  Island, Stop through the turned screen turning it back, BirdAmp turned and kept through Pause. Not yet on the phone,
  where how it feels held upside down is the real test.

## 175. "Ask" on the bird's picture (iPhone)

Dec 20, 2026. Sabih: a translucent "Ask" button on the identified bird's image that opens a dialog for asking about
the bird through the integrated AI chat, mocked up in the simulator first. Seen there, he approved it: "having a few
sample and relevant questions is a good touch because it orients the user on how to use the feature".

- **Now** (`Account/AskSheet.swift`): Listen's result cards (Focus's large one and the list) carry a translucent
  "Ask" pill at the bottom right of the photo; the rest of the card still opens the species page. It opens a sheet
  (half height, drag to full): the bird's picture and names, a line on where answers come from, four questions to tap
  (song, how common near me now, telling it apart, food), then a chat thread (the question in an accent bubble, the
  answer in a card with its source links), a text field with a send arrow, and the species page's "Sends: …" note.
- **Same Ask as the species page:** members only, `POST /v1/ask` through `Account.ask` with `AskRegion.shape`
  (nothing new on the server). Signed out or waiting for approval, the sheet says why instead of the field.
- **Not a conversation:** the server answers each question on its own; the thread is only on the screen and the small
  print says so. A follow-up that relies on the last answer needs the server to take earlier turns (not done).
- **Debug only:** `-birdbrain.debugAskDemo YES` answers with a fixed sample that says it is one, sending nothing, so
  the sheet can be seen in the simulator without an account.
- **Checked:** `AccountTests.askSheetSuggestionsAndSample`; 104 unit tests and the screen tests pass. In the simulator:
  the pill on Focus's card, the sheet, a tapped question and its (sample) answer. On the phone it asks the real server.
- **Flipped (Dec 20, Sabih's screenshot from his phone):** with ⇅ Flip on, the Ask sheet came up the normal way, so
  upside down for him: sheets are not part of the turned picture, and iOS cannot turn the keyboard either. Now, while
  Ask is open, the app stands upright (`Flip.holdUpright`, `turned` = on and not held), and it turns again when the
  sheet closes; stopping with the sheet open leaves it upright. Long names ("Ask about the Red-winged Blackbird") wrap
  to two lines instead of being cut. Checked in the simulator; `aSheetHoldsTheScreenUpright`; 105 unit tests pass.

## 176. The welcome screen on the iPhone

Dec 20, 2026. Sabih: "Start the welcome screen".

- **As the web app (#68, #94):** on a first visit Listen shows the welcome card instead: the song thrush photo (the same
  bundled file, `WelcomeThrush` in the asset catalogue, credited "Song thrush: Dion Art, CC BY-SA 4.0" with the
  Commons link), "Who’s singing out there?", the pitch, the three lines with their icons (microphone, shield, person),
  "Start identifying" as the one filled button, "Sign in" and "Create account" side by side (the account sheet opens in
  that mode), and the small print. The header and tabs stay, so everything else works behind it.
- **Different:** the iPhone app carries its bird model, so nothing downloads; "Private by design." says "the bird
  model is already on your phone" instead of the download size. "Start identifying" takes the card down and loads the
  model at once, so the first Start is quick; listening still starts with the next tap, as on the web app.
- **Who sees it** (`Welcome.shouldShow`): nobody who tapped Start identifying (`birdbrain.welcome.v1`), is signed in, or
  has anything saved (sightings or recordings), so everyone who used the app before it existed, Sabih included, never
  sees it. Debug builds: `-birdbrain.debugWelcome YES` shows it until Start identifying, for the simulator.
- **Checked:** `welcomeOnlyOnAFirstVisit`; 107 unit tests and the screen tests pass. In the simulator: the card, the
  buttons on one line each, Create account opening the sheet in create mode, Start identifying to Ready.

## 177. Settings on the iPhone: detection, microphone, recording, storage and export

Dec 20, 2026. Sabih: "Start the Settings options".

- **Detection:** Bird model (BirdNET+ V3.0, the default, or V2.4; both ship in the app, so a switch works offline;
  locked while listening or paused; `BirdModelHost.use` lets the loaded one go and loads the other), Confidence
  threshold (5–95 % by 5, 60 % default; Listen, imports and "● Record" analysis use it), Window overlap (0–2.5 s by
  0.5, 1.5 s default; `MicrophoneCapture.configure` sets the windowers at each Start), Show non-bird classes.
- **Microphone:** Low-cut filter (150 Hz) on/off for listening and imports; "Voice processing: Off", because the app
  records in iOS's measurement mode (the web app shows what the browser granted).
- **Recording:** Auto-save detections (3 s each), on by default.
- **Storage and export:** sightings, windows and recordings on the phone and the space the sound takes; Export CSV and
  Export GeoJSON through the share sheet (Save to Files, AirDrop…), written as the web app writes them
  (`Storage/WebExport.swift`: the CSV is byte for byte the web app's for the same sightings, checked against its own
  fixture; the GeoJSON reads back the same); "Delete all recordings and detections" with a count and no undo
  (`SightingStore.deleteAll`, each recording's own file).
- **About and privacy:** the model in use, BirdNET's link, the licences, and what leaves the phone (no usage counts).
- **Left out (no use on the iPhone):** compute backend, persistent storage, the usage-count switch, "Why this ID"
  resolution (no "Why this ID" yet), the jump row.
- **Checked:** `settingsDefaultsAndSteps`, `exportWritesWhatTheWebAppWrites`, `deletingEverything`; the two model tests
  now pin V3.0 (they read the simulator's choice); 110 unit tests pass. In the simulator: the sections, V2.4 chosen
  and listening ("Common Redpoll", V2.4's name, 80 %), Export CSV to the share sheet (a first try in a half-height
  sheet drew badly; now full size).

## 178. "Why this ID" on the iPhone

Dec 20, 2026. Sabih: "Start the Why this ID".

- **What it does (as the web app, #11, #62, #89):** a recording's page has a "Why this ID" card with a "Why <bird>?"
  button per bird. It takes the bird's most confident 3 s window, through the low-cut as it was analysed, cuts it into
  a grid (time steps × mel-spaced pitch bands, 0–15 kHz), silences one part at a time in a 1024/256 STFT, rebuilds the
  sound and re-runs the model. The result is drawn on the window's spectrogram: each part darkened by how little it
  mattered, the parts at or above half the biggest drop outlined in the bird's colour on a dark edge; under it the web
  app's three lines (confidence and the biggest drop, how to read it, the grid).
- **Code:** `Model/Occlusion.swift` ports `occlusion.ts`, the worker's `handleOcclusion`, `why-overlay.ts`,
  `why-text.ts` and `estimateText` (vDSP DFTs, spectrum kept as Float like the web app's); `Recordings/WhyThisID.swift`
  has `WhyRunner` (Cancel, progress "Model pass n of N", time per pass kept per model for the estimate), the picture
  (`WhyPicture`, the web app's static spectrogram rule) and the card. `RecordingBird.bestOffset` names the window.
- **Detail:** Settings › Detection › "Why this ID" detail: Coarse 6×4 (25 passes), Medium 8×6 (49, the default as on
  the web app), Fine 12×8 (97) (`AppSettings.whyGrid`, `birdbrain.why.grid`). The web app's "Coarse on phones without
  WebGL" rule (#85) has no counterpart: the iPhone runs the model natively.
- **Not while listening:** the run holds the model's queue, so the card asks to stop listening first. A bird the
  current model's list does not have (a V2.4-only name while V3.0 runs) says so and points at Settings.
- **Tests (`OcclusionTests`, against `occlusion.json`, new in `scripts/export-ios-model-fixtures.mts`):** band edges
  and the grid's parts equal; a silenced window equal to the web app's to 1e-6; V3.0's whole Coarse map of the sample
  clip within 0.002 of the web app's, with the same biggest part and the same outline; shares, darkening, outline and
  words equal ("Settings › Analysis" reads "Settings › Detection" here); Cancel stops the run.
- **Speed:** in the simulator (debug build) V3.0 takes about 0.75 s a pass (25 passes 19 s), V2.4 well under one
  second for 49; not yet timed on a phone.
- **Not done:** the web app also runs it from a species ID clip (#42) and draws it on the whole recording's
  spectrogram; here it is the window's own spectrogram on the recording page.

## 179. "Remove from my birds" on the iPhone

Dec 20, 2026. Sabih: "Start the Remove from my birds".

- **What it does (as the web app's, #138):** a bird's page has "Remove from my birds" under Your sightings. A question
  counts what goes first ("Takes away 2 sightings and 2 auto-saved clips on this phone, for example after a bird video
  played nearby." and "Recordings you made or imported stay; analysing one again can find it again."), then Remove
  takes every window and sighting of the bird on this phone (sightings brought over from the web app too) and each
  auto-saved 3 s clip left with no bird in it. A clip that also holds another bird, a "● Record" recording and an
  imported file stay. The page then reads "Removed 2 sightings and 2 auto-saved clips." A member's bird list is sent
  again at once, so the account's list drops the bird (#139, #160).
- **Code:** `SightingStore.removeSpecies(_:dryRun:)` and `RemovalPlan`; `Storage/RemoveBirds.swift` (the web app's
  words from `remove-birds-text.ts`, the button with its question).
- **Pages left behind:** a sighting or recording page under the species page whose record went now closes itself on
  the way back (`GonePage`) instead of showing a blank page (seen in the simulator).
- **Differences:** the web app also matches a bird under its other model's name (#136) and removes members' species
  sound clip; the iPhone keeps each name as heard and has no species clip. The recording Delete question's "the rest of
  that listen's birds" is not ported (the iPhone asks keep or remove the recording's own birds, #157).
- **Checked:** `removingOneBird` (what goes and what stays, the count changes nothing, the words); in the simulator,
  removing the Common Redpoll (15 sightings, 23 auto-saved clips) and the Lesser Redpoll, then going back.

## 180. "Not usual where you are" on the iPhone's species page

Dec 20, 2026. Sabih: "Start the Not usual here species card".

- **What it does (as the web app's, #140):** a bird opened from Listen's "Not usual here" list (in Consolidated, Focus
  and BirdAmp) opens its page with a card under the name: "Not usual where you are", why Listen held it back (BirdNET
  doesn't expect it near you at this time of year; a video or recording nearby is a common cause), then "Where it
  usually lives": the first paragraph of the article's range or habitat section as Wikipedia writes it, with "From
  Wikipedia, “<heading>”. Read more". No such section: "Wikipedia’s article doesn’t say where it lives." with the
  article's link; offline: a plain line. Opened any other way, the page has no card.
- **Code:** `Species/NotUsualCard.swift` (`NotUsual` words and `whereItLives`, `NotUsualBird` as the navigation value,
  `NotUsualCard`); `SpeciesPage(species:notUsual:)` reuses the sections it already loads, so nothing is fetched twice.
- **Tests:** `WikiTests.notUsualCardMatchesTheWebApp`: the words and `whereItLives` on five cases (the redpoll's
  section, no range section, offline, not found, an error) equal the web app's own output (`notUsual` in
  `wiki-sections-redpoll.json`, from `scripts/export-ios-fixtures.mts`), plus the first-paragraph rule.
- **Checked in the simulator:** location set to Singapore so the sample's redpolls are held back; the Lesser
  Redpoll's page from the list shows the card with "Distribution and habitat". The Wikipedia links were grey like the
  text at first; they now take the link colour.
- **Not done:** the web app's "not expected here" rows elsewhere on Listen; the iPhone only lists them in "Not usual
  here".

## 181. Members' Sighting history on the iPhone

Dec 20, 2026. Sabih: "Start the members' species history".

- **What it does (as the web app's `species-history.ts`, #27, #29):** a bird's page with sightings has a "Sighting
  history" row. For approved members it opens a page with the bird, a summary ("4 sightings (43 analysed windows), 1
  with a position · first … · last …"), "Where you heard it" on Apple Maps with "Show heat map" / "Show pins" (pins
  below 10 located sightings, heat from 10), and "All sightings", newest first: time, peak and source, the web app's
  one-line description, the sound-only note, and the position ("41.6005, -93.7241 · ±12 m" or "No position
  recorded"). Everyone else sees the web app's locked line ("Sign in to unlock Sighting history.", "… unlocks once your
  account is approved.", "Your account cannot use …") and, signed out, the sign-in button.
- **Heat map:** MapKit has no heat layer, so each sighting is two soft circles (140 m and 60 m) that build up where it
  was heard often, coloured by its peak confidence on the web app's accent → warn → error scale (weight at least 0.2).
- **Map area:** every sighting with a 20 % margin, never closer than about 1.5 km across (the web app fits the bounds
  at zoom 15 at most); `.automatic` zoomed into a field for a single sighting.
- **Private:** built from this phone's sightings only; nothing is sent or exported.
- **Code:** `Species/SpeciesHistory.swift` (`History`, `SpeciesHistoryView`, the map). Debug builds:
  `-birdbrain.debugMember YES` opens it without an account, for the simulator.
- **Tests:** `SpeciesHistoryTests` (access and notes, pins or heat, the lines, the map area).
- **Not done:** the members' 10 s species clip and its player (no species clips on the iPhone yet), "Open recording"
  from a row, and the Plus Code under each position (its own item).

## 182. Plus Codes and location details on the iPhone

Dec 20, 2026. Sabih: "Start the Plus Code".

- **What it does (as the web app's location block, #46, #58):** under a sighting's map (and on each row of a member's
  Sighting history), "Coordinates 41.60050, -93.72410" with the accuracy ("±5 m", or "approximate (±1.4 km)" in the
  warning colour when the fix was coarse, stale or missing) and a Copy button; "Older sighting: position may be from
  when listening started." when no fix time was kept; the Precise Location hint from 1 km; "Open in Google Maps"; and
  "More location details" folding the 10-character Plus Code with its own Copy and "Google's short code for this spot;
  works in Google Maps." Copy reads "Copied" for 1.5 s.
- **Code:** `Location/PlusCode.swift`: `PlusCode.encode` is Google's Open Location Code encoder (the web app uses
  `open-location-code` 1.0.3; 10 digits, latitude clipped, longitude wrapped, 90° moved just inside), the coordinates
  and Google Maps link, the web app's accuracy words, and `LocationDetails`. It replaces the sighting page's "Within
  about … (approximate location)" line.
- **Tests:** `PlusCodeTests` against `pluscode.json` (new in `scripts/export-ios-fixtures.mts`): 313 places (Google's
  example, the poles, ±180°, wrapped longitudes, 300 seeded points) give the same code, text and link; nine position
  stamps give the same accuracy words, "approximate" and Precise Location answers; the three lines are the same.
- **Found in the simulator:** in a list row, a tap on "More location details" opened Google Maps in Safari (iOS hands
  a row tap to its first link); the link is borderless now, so only a tap on it opens it. Copy put the code on the
  simulator's clipboard.

## 183. What's new on the iPhone, with its own list

Dec 20, 2026. Sabih: "Start the What's new"; asked whether to reuse the web app's entries, he chose **the iPhone's own
list** (the web app's talk about the web app, e.g. a 187 MB model download). The draft wording was shown in the
simulator and committed as it stands.

- **Same rules as the web app (#112):** a one-line strip on Listen ("See ›" opens swipe cards, × closes), counted as
  seen when it appears; at most one per launch, the newest unseen running one; never over the welcome or while
  listening or paused; "Don't show me this again" turns later strips off; Settings › What's new lists everything that
  has started (New, Fixed, Coming up), can open a running entry's cards again, has the switch back on, and its row has
  a dot until opened. Signed out, the last card offers Create free account / Sign in; otherwise "Got it".
- **Stored as the web app stores it:** `birdbrain.whatsnew.v1` (seen, muted, opened) in UserDefaults, merged with the
  account's `/v1/me/whats-new` when signed in (waits at most 1.5 s). The iPhone's ids start with "ios-", so they never
  mix with the web app's; the account's one mute switch covers both apps.
- **The list (`WhatsNew.entries`):** "Birdbrain for iPhone" (strip and cards, Dec 20 – Jan 31: listening with the
  screen off, the 3D view, then Ask for the signed out, "More once you’re approved" for pending accounts, Why this ID
  for members); listed only: Why this ID, Sighting history and Plus Codes, and coming up the nearest town and
  listening conditions. Card pictures are SF Symbols on the card colour.
- **Code:** `WhatsNew/WhatsNew.swift` (entries, rules, `WhatsNewService`), `WhatsNew/WhatsNewViews.swift` (strip,
  cards, page); Listen shows the strip in a top inset in every layout. Debug builds: `-birdbrain.debugWhatsNew YES`
  starts from nothing seen (the simulator keeps preferences in memory, so editing its file did not reset them).
- **Tests:** `WhatsNewTests` (newest unseen running one, audiences, dates, mute, the dot, the stored form and the
  merge, once per launch and seen stays seen, the list's ids and order). Checked in the simulator: the strip, the three
  signed-out cards (the logo on them first drew as a blank square: label images are templates), Settings.

## 184. The town name on Listen (iPhone): the web app's status line

Dec 20, 2026. Sabih: "Start the town name on Listen".

- **What it shows (as the web app's #108):** before listening, one line of small grey text in the Ready card (and in
  Focus under the latest bird, and in BirdAmp's area line): "Near Clive · December birds · Only matches 60% or more";
  "Your area · …" until the town is known; with no location, "No location · All year · Only matches 60% or more" and
  the link "Turn on location to filter for your area ›". The iPhone always filters by BirdNET's week, so the month is
  always named.
- **The town:** the position rounded to 2 decimals (about 1 km, the web app's `nearCell`, JavaScript's rounding and
  never "-0.00") is reverse-geocoded with Apple's `MKReverseGeocodingRequest`, as the Map tab names places (#155);
  the city, else the place's name without a house number. Kept per cell for 180 days (`birdbrain.nearTown.v1`); only
  the rounded point is sent.
- **Location:** opening Listen asks for a position only when location is already allowed, so no question appears
  on its own (`LocationService.isAllowed`). The link asks the first time; if location was refused, it opens the app's
  page in Settings.
- **Code:** `Location/StatusLine.swift` (`StatusLine`, `NearTown`); `ListenView.statusLine`; BirdAmp's area line.
- **Tests:** `StatusLineTests` against `status-line.json` (new in `scripts/export-ios-fixtures.mts`): five lines and
  six cells (half-way roundings, -0, 180°) equal the web app's; the town from Apple's answer. Checked in the
  simulator: Iowa gives "Near Clive · December birds · Only matches 60% or more"; with location refused, the
  no-location line and its link, which opened Settings.

## 185. The listening-conditions indicator on the iPhone

Dec 20, 2026. Sabih: "Start the recording conditions indicator".

- **What it shows (as the web app's, #26):** while listening, a line in the listening panel under the level meter:
  "Conditions: Good · guidance only · Sound looks good." (Windy: "Rumble from wind, handling or traffic. Shield the
  mic or turn from the wind."; Too quiet: "Very quiet. Check the mic isn’t covered, or move closer."), with a
  coloured edge (live colour for Good, warning colour otherwise) as the second cue; "Conditions: – … measuring…"
  for the first second. Focus's large bird card adds " · Windy" (the verdict) to its line while listening. It never
  stops or pauses listening.
- **The measure (`Audio/Conditions.swift`):** each full second of raw sound (before the low-cut, as the web app's raw
  tap, #25): RMS in dBFS, and the share of energy up to 15 kHz below 150 Hz from Hann-windowed 2048-point FFTs
  (vDSP). Too quiet below -50 dBFS first, then Windy from 60 %. `ListenModel.conditions`, reset at Start and Stop.
- **Differences:** in Focus the web app moves the line above the bird; here it stays in the panel pinned above the tab
  bar, where Stop and Record are. The -50 dBFS threshold is the web app's and was never tuned on an iPhone (#26
  expected that); not measured on Sabih's phone yet.
- **Tests:** `ConditionsTests` against `conditions.json` (new in `scripts/export-ios-fixtures.mts`): the sample
  clip's first second as recorded (Good), with a 60 Hz rumble added (Windy) and 40 dB quieter (Too quiet) give the
  web app's level within 0.001 dB, its low-band share within 0.0001 and its verdicts and words; four verdicts at the
  thresholds; a meter fed in uneven chunks gives one verdict per second, the same as the web app's.
- **Found in the simulator:** the coloured edge, a plain `Rectangle`, stretched the line and the panel to the whole
  page; the line is now as tall as its words.

## 186. Species on the iPhone, inside Sightings

Dec 20, 2026. Sabih: "Start the Species tab"; asked where (the iPhone's tab bar holds five, a sixth goes under More),
he chose **inside Sightings**: the tab keeps its name, with a Sightings | Species switch at its top (remembered,
`birdbrain.sightings.view`).

- **What it shows (as the web app's Species tab, #41, #44, #100):** a search box (common or scientific name; the web
  app's ranking: name starts with it, a word of it does, the scientific name does, either contains it); "Spotted by
  ✓ Me n" and, for members, "👥 Friends n" filters (they bypass the local list and combine with OR); "Show all
  species" (off: birds found near you at any time of year); the count line ("215 local species · 6,509 total ·
  showing 60"), the web app's notes, 60 rows at a time with "Show more", each with its colour, names, "Spotted by
  Alex …" and ✓ when you have heard it (a member's other devices count too). A row opens the species page.
- **The local list:** the location model's best week of 48 per class at 0.03 (`handleLocalSpecies`), for where the
  phone is; worked out again after moving 25 km or switching model, kept in memory. With no location it lists all
  species, says why, and offers "Turn on location to filter for your area ›" (Settings when refused). Opening it
  loads the model when needed (the list is the model's own).
- **Code:** `Species/SpeciesList.swift` (`SpeciesList` search and scope, `LocalSpecies`), `Species/SpeciesBrowser.swift`,
  the switch in `Sightings/SightingsView.swift`.
- **Tests (`SpeciesListTests`):** fifteen searches give the web app's 25 results in its order; nine list cases (local,
  show all, no location, spotted, friends, both, no friends, signed out, non-birds) give its counts, first rows, count
  line, note and chip counts (`species-list.json`, new in `scripts/export-ios-fixtures.mts`); Ithaca's local list from
  native ONNX Runtime equals the web app's 448 classes (`web-v3-local.json`, new in
  `scripts/export-ios-model-fixtures.mts`). Checked in the simulator near Clive, Iowa (V2.4): 215 local species,
  search "robin" → American Robin, its page.
- **Not done:** the ✓ that opens a member's Species ID card (no species clips on the iPhone yet), the share switch and
  the signed-out "why an account helps" banner on this page, and a picked place when location is refused (#105).

## 187. Members' species sound clips on the iPhone

Dec 20, 2026. Sabih asked what the species sound clips are, then: "Build them".

- **What is kept (as the web app's #27, #28, #42):** for approved members only (the web app collects only for them),
  one raw clip per species, at most 10 s of 16-bit WAV at 48 kHz in Application Support/Clips, centred on the
  window(s) that identified it and shifted at the edges to keep its length; a new clip replaces the kept one only
  when strictly more confident (the old file goes). It remembers the identifying windows (offsets from the clip's
  start, one per start, the most confident) and where and when.
- **Live:** the last 24 s of raw sound (`Audio/LiveRing.swift`, the web app's `SampleRing`), a waiting clip per bird
  (a more confident find replaces it; one no better than the kept clip is not waited for), cut once 3.5 s after the
  window have arrived, or at Stop / Pause; the bird's windows still in the ring are listed. Reset at Start and on
  resuming (the capture counts from 0 again). **Recordings and imports:** after analysis, one offer per bird, centred
  on the span of its windows when that fits in 10 s, else on its best window.
- **Where it shows:** a "Species ID card" section on each bird's page (members; others see the web app's locked
  line): the most recent sighting with a place (with Plus Code), the clip (Play, its spectrogram with the windows
  outlined in the bird's colour and labelled with their confidence, "Identified in 3 windows of 3 s: …", "Why this
  ID? (window at 0:00)" on the best one through the same `WhyRunner`, now able to run on any saved sound, and the
  web app's "Other birds may be audible too…"), then "Sighting history" (the row that #181 put under Your sightings
  moved here). Sighting history plays the clip at its top. "Remove from my birds" takes the clip too and says so
  ("… and its sound clip"); "Delete all" too.
- **Code:** `Species/SpeciesClips.swift` (`Clips` rules, `SpeciesClipRecord`, `SightingStore.offerClip` /
  `deleteClip`), `Species/SpeciesIDCard.swift` (`SpeciesIDCard`, `ClipCard`), `Audio/LiveRing.swift`,
  `ListenModel` (`queueClip`, `flushClips`), `Importer.offerClips`. A fourth SwiftData model in the container.
- **Tests:** `ClipsTests` against `clips.json` (new in `scripts/export-ios-fixtures.mts`): seven ranges, three focuses,
  windows in a clip (edges, duplicates, rounding), Why's window, outlines and the windows line for four clips
  (unknown windows included), the replace rule; the ring; one clip per bird replaced only by a better one, its file
  removed, and "Remove from my birds" taking it. Checked in the simulator (Helsinki, so the sample's redpolls count):
  the card with a 7 s clip (the bird was heard just after Start, so 7 s of sound existed; the web app does the same),
  its three windows outlined, and Why this ID on its best window.
- **Not done:** Listen's result cards don't have the web app's small clip player yet; no playback cursor or
  tap-to-seek on the clip's picture; the Species list's ✓ opens the bird's page (where the card is) rather than
  jumping to the card.

## 188. The recording page's Spectrogram card (iPhone)

Dec 20, 2026. Sabih: "Start the recording page's spectrogram".

- **What it shows (as the web app's Spectrogram card, #42, #62):** under the player, "Spectrogram": the whole
  recording (our FFT, 0–15 kHz, Inferno colours, at most 1,200 columns, about 50 per second), with, for each window
  where birds were found, a 6 pt strip per bird along the top in its colour (most confident first) and a light wash
  of the colour over the window; a white playback line that follows the sound; a tap plays from that point. Then
  "Close to what the model sees. Colour strips: species per window. Tap to seek.", "Confidence 95% · your minimum
  60%" for the top bird, and its matched windows ("Common Redpoll matched in 3 windows:" and "0:00–0:03 · 72%" lines,
  or "Matched in one 3 s window (0:13–0:16)."); analysed with no bird, "No bird reached your minimum of 60%."
- **Code:** `Recordings/RecordingSpectrogram.swift` (`RecordingText` words and seek, the view), `RecordingBird.matched`,
  `ClipPlayer.currentTime` / `play(_:from:)`.
- **Found in the simulator:** the playback line drawn in a `Canvas` inside a `TimelineView` stayed put (a Canvas that
  reads nothing new is not drawn again); it is now a shape moved on each frame.
- **Tests:** `RecordingSpectrogramTests` against `recording-spectrogram.json` (new in `scripts/export-ios-fixtures.mts`):
  the confidence line, matched-window lines (end clipped to the recording, minutes) and tap-to-seek equal the web
  app's.
- **Differences:** the web app also washes analysed windows with no bird faintly, and draws "Why this ID" on this
  picture; the iPhone keeps no record of windows without birds, and its Why this ID keeps its own 3 s picture below.

## 189. The Help page on the iPhone ("How it works")

Dec 20, 2026. Sabih: "start the help page".

- **Where:** Settings › About and privacy › "How it works", and "The steps in words ›" at the bottom of Listen's "How
  BirdNET decides" (the web app's "How BirdNET decides ›" link).
- **What it says:** the web app's Help page (`src/ui/views/help.ts`), section by section: How it works, How BirdNET
  decides (the seven steps word for word), What it cannot do, Friends (members), Ask about this bird (members), Why
  this ID, Credits and licences. The AI services are named from the server's public list (`GET /v1/ai-services`,
  #90; kept in `birdbrain.ai-services.v1` for offline, "an AI service" until known): "Anthropic Claude, or Google
  Gemini as backup" when checked.
- **Made true for the iPhone:** both models are in the app and work without a connection (the web app downloads
  one); "Not usual here" named; places and the town are named by Apple Maps from the rounded point (the web app uses
  OpenStreetMap's Nominatim), with the town's ~1 km; "In Sightings › Species" (#186) and members' clips (#187); "What it
  cannot do" swaps the web app's background-listening and storage-clearing limits (the iPhone app listens with the
  screen off and keeps its data) for battery use and "deleting the app deletes its recordings and sightings";
  Friends and sharing live under My account; Ask also from a bird's picture (#175); Why this ID also on a member's
  clip; settings paths are the iPhone's (Settings › Detection, Settings › Storage and export); credits add ONNX
  Runtime (V3.0) and LiteRT (V2.4), and Apple Maps instead of OpenStreetMap.
- **Code:** `Settings/HelpView.swift` (`Help.steps`, `Help.aiServices`, `HelpView`).
- **Tests:** `HelpTests`: the seven steps equal the web app's `PIPELINE_STAGES` (`help.json`, new in
  `scripts/export-ios-fixtures.mts`); the services' naming follows `describeAiServices` (none, one, two, three; that
  file needs Vite's `import.meta.env`, so its cases are checked by hand). Checked in the simulator: the page from
  Listen, every section, the links, the services' names; one credits line was reworded to say which model runs on
  which engine.

## 190. Picking a place by name on the iPhone

Dec 21, 2026. Sabih asked what "picking a place by name" is, then: "yes".

- **What it does (as the web app's #105):** when the phone's location is off, refused or not found, a town can be
  picked by name and becomes the location filter's place: the filter (Listen), the "near you" Species list, and
  "Near Ithaca · December birds · …" on Listen. Sightings are never stamped with it: they keep a real fix, or none
  (the web app stamps sightings only from the live watch, too).
- **Where:** Sightings › Species shows the web app's banner when there is no location: "Showing every species in
  the world." with "Use my location" and "Pick a place"; when iOS refuses location, "Location is off for Birdbrain…"
  with the iPhone's Settings path and "Open Settings". With a place picked: "📍 Ithaca, NY · Change". Listen's
  no-location line adds "Or pick a place by name ›" (the web app offers it on Species only; on the iPhone a refused
  location otherwise means no filter at all), and shows "📍 Ithaca, NY · Change" once picked. The search sheet has
  "Use my location instead" while a place is picked.
- **The search:** Apple Maps (`MKLocalSearch`, address results), one search per tap of Search, at least two letters;
  results show the full address so two places of one name can be told apart; the place is kept as its town and
  region ("Ithaca, NY") in `birdbrain.location.place.v1`. "The name you type goes to Apple Maps to find the place.
  Only the place you choose is kept, on this phone."
- **Code:** `Location/PlacePicker.swift` (`PlacePicking` words, `LocationRecovery`, `PlacePickerSheet`),
  `LocationService.picked` / `pick` / `filterLocation` / `isRefused`, `ListenModel.updateLocationFilter`.
- **Tests:** `PlacePickingTests` (the name kept, "Near Ithaca", the two-letter minimum, the place as the filter's
  location, kept and given up). Checked in the simulator with location refused: Listen's link, the search (the sheet
  first opened with the box unselected and in iOS grey: it now selects the box and uses the app's colours),
  "Near Ithaca", and Species with 206 birds local to Ithaca.

## 191. A smooth live spectrogram (and playback line)

Dec 21, 2026. Sabih: "the spectrograph visualization is jittery".

- **Cause:** the live spectrogram (Listen's "How BirdNET decides" and BirdAmp's strip) was drawn only when the
  microphone delivered sound, about ten times a second, so it moved in steps of about a tenth of a second.
- **Now:** it is drawn on every screen refresh (`TimelineView`) by its own clock (`LiveVisuals.displayNow`): it runs at
  real speed, is nudged gently toward two deliveries behind the newest sound, and never passes it, so it never runs
  out of picture and late or uneven deliveries make it neither stall nor jump. The image is made once per change,
  not once per frame. A first try (one delivery behind, gliding until the next) still stalled whenever a delivery
  came late.
- **Measured** (simulator, 4 s videos, the strip's position against a steady straight line): the old drawing strayed
  by 2.02 px RMS, the new by 0.82 px, about what the measurement's own rounding gives.
- **The recording page's playback line** (#188) was made a new shape on every frame; it is now one shape moved each
  frame.
- **Tests:** `SmoothSpectrogramTests` (the clock moves every frame without jumping, never passes the sound, starts
  again after a reset).

## 192. The Listen widget (iPhone)

Dec 21, 2026. Sabih: "can you build a widget for this app. So that I can quickly click listen if I want it identifying
rather than having to open the app first". He chose "Open straight into listening" over listening in the background
from the widget (an `AudioRecordingIntent` with a Live Activity).

- **What:** a widget extension (`BirdbrainWidget`, `com.sabihusman.Birdbrain.Widget`) with a Home Screen widget (small:
  the logo's bird large with sound waves either side and "Tap to listen"; medium: the bird with waves, "What's
  singing?" and "Tap to listen and name the birds near you."), three Lock Screen
  widgets (round mic, "Birdbrain · Tap to listen", "Listen for birds") and a Control Center button "Listen for birds",
  which can also be put on the Action button. All of them open `birdbrain://listen`.
- **The app's side:** the `birdbrain` URL scheme (`Birdbrain-Info.plist`); `ContentView.onOpenURL` picks the Listen tab,
  marks the first-visit welcome done and starts listening unless it already is (`WidgetLink`). It works from a closed
  app too.
- **Static:** the widget shows nothing that changes (timeline policy `.never`), so it costs no battery and shares no
  data with the app.
- **Embedding:** the extension is copied into the app by an "Embed Foundation Extensions" phase that Xcode wrote
  (Birdbrain target › General › Frameworks, Libraries, and Embedded Content › + › BirdbrainWidget.appex). Xcode 27's
  `project.xcproj` format stores it as a `copy` phase with `bundle-base-path: plugins-directory` and a
  `target-membership` entry on the product naming `Birdbrain/copy/Embed Foundation Extensions`.
- **Look:** Sabih chose the bird look from four drawn options (a bold green tile, a coloured sound wave with a Listen
  button, the bird, and the eclipse switch's gold and brown). The first version was a cream card with a mic button.
  Lock Screen and Control Center stay iOS's one-colour style.
- **Tests:** `WidgetTests` (the link is known and nothing else is, the app declares the scheme, the widget is inside the
  app). Checked in the simulator: the widget in the gallery and on the Home Screen, and a tap on it opening Birdbrain
  already listening.

## 193. One name per bird on the iPhone: V3.0's

Dec 21, 2026. Asked which missing feature to do first, Sabih: "go with V3.0 bird names."

- **Problem:** the iPhone saved each bird under the name of the model that heard it. BirdNET+ V3.0 renamed or merged
  297 of V2.4's birds ("Accipiter cooperii" is "Astur cooperii"; Lesser and Hoary Redpoll are one "Redpoll"), so after
  listening with both models one bird could show twice, under two names. Only web imports were brought under V3.0's
  names (#158).
- **Now:** every detection, sighting and species clip is saved under V3.0's name whichever model heard it
  (`BirdNames.v3`, in `saveDetections` and `SpeciesClipRecord`), and birds saved earlier under V2.4 names are renamed
  once on launch (`SightingStore.renameToV3Once`, `birdbrain.names.v3.done`). When two clips meet under one name the
  more confident is kept. The detection keeps which model heard it (`model`).
- **Unlike the web app** (#136), which keeps what was stored and shows it under the running model's name, the iPhone
  rewrites the name: the iPhone always shows V3.0's names, even with V2.4 running. V2.4's separate species that V3.0
  merged (the redpolls) are no longer told apart once saved. Listen's live results still show the running model's
  own names.
- **Code:** `Storage/BirdNames.swift`; the table is the web app's `v24-names.json` (`WebImport.Names`).
- **Tests:** `BirdNamesTests` (the table, saving under V3.0's name, the redpolls as one sighting, old records renamed
  once, merged clips keep the more confident). `SightingStoreTests`' wren now uses V3.0's name.

## 194. About this bird and Ask on a recording's page (iPhone)

Dec 21, 2026. Sabih: "Start the About and Ask on the recording page".

- **What:** a recording's page now ends with "About this bird" (Wikipedia's summary and picture, then the members'
  Ask box, then Description / Song and calls / Habitat / Diet) for its top bird, as the web app's recording page.
  With no bird yet it says the web app's words: "Analyse to see which bird this is." or "No bird matched confidently,
  so there's nothing to look up."
- **Code:** the species page's About parts moved to `Species/AboutBird.swift` (`AboutBird`, with the Ask box passed in
  between the summary and the sections, as both pages order them); `RecordingDetailView` uses it with the same
  `AskBox` and sign-in sheet; the words are `RecordingText.analyseToLookUp` / `noBirdToLookUp`.
- **Tests:** `RecordingAboutTests` (the empty words are the web app's, read from `src/ui/views/recordings.ts`).
  Checked in the simulator: a Common Redpoll recording shows the summary, Ask and the sections.

## 195. Deleting a recording with the rest of that listen's birds on the iPhone

Dec 21, 2026. Sabih: "Do delete first" (one of the gaps left after #194).

- **What it does (as the web app's recording Delete sheet, #138):** when the recording came from live listening and
  that listen heard the same birds in other windows, the question says so in the web app's words ("The same listen
  heard the Common Redpoll 10 more times, with 1 auto-saved clip." and "If they were not real birds (a video or a
  recording playing nearby), remove them too.") and offers "Delete it and the rest of that listen’s Common Redpoll"
  first. The iPhone's own two choices (#157, delete the sound and its birds, or keep the birds) stay under it; the
  web app has no "keep the birds".
- **What goes:** those birds' other windows from that listen (same session, live), sightings left with no window
  (others rebuilt), auto-saved clips left with no bird, and a member's sound clip cut from one of those windows;
  then the recording and its own birds. Other birds, other listens and "● Record" or imported recordings stay.
  Members' bird list is sent again.
- **Code:** `SightingStore.removeListenBirds(_:dryRun:)`, the words in `RemoveBirds.listenLines` / `listenBoth`.
  Birds are named only when they have other windows, most heard first (the web app names every bird of the
  recording).
- **Checked:** `deletingTheRestOfAListen` and `listenWordsMatchTheWebApp` (158 tests pass); in the simulator, a
  Common Redpoll clip from one listen took that listen's other 10 windows, while a clip from another listen and a
  "mic" recording stayed.

## 196. Export WAV on the iPhone's recording page

Dec 21, 2026. Sabih: "Start it" (saving or sharing a recording's sound, the last gap after #194).

- **What it does (as the web app's "Export WAV"):** a recording's page has "Export WAV" under Play. It opens the
  share sheet (Save to Files, AirDrop, Messages, Mail, Use as Ringtone…) with the raw 16-bit WAV as saved.
- **File name:** the web app's rule, `name.replace(/[^\w.-]+/g, '_') + '.wav'` with JavaScript's ASCII `\w`
  ("Detection window: Common Redpoll" → `Detection_window_Common_Redpoll.wav`). The stored file is named by its id, so
  the share sheet gets a copy under that name in a fresh temporary folder.
- **Code:** `Recordings/RecordingExport.swift` (`RecordingExport.fileName`, `copy`, and `RecordingFile`, a
  `Transferable` for `ShareLink`).
- **Checked:** `RecordingExportTests` (names against the web app's code, the copy; 160 tests pass); in the
  simulator the share sheet showed the WAV under its name with Save to Files.

## 197. Re-analyse a recording on the iPhone

Dec 21, 2026. Sabih: "Start Re-analyse" (the first of the gaps listed after #196).

- **What it does (as the web app's "Re-analyse"):** an analysed recording's page has "Re-analyse" under Export WAV. It
  runs every window again with the model, minimum, overlap, low-cut and non-bird settings in use now, then shows
  "Analysed again with BirdNET V2.4 at your minimum of 60%." While it runs, the progress section reads "Analysing
  again".
- **Replaced, never added:** every window is analysed first; only then are the recording's old birds taken away
  (`SightingStore.clearBirds`, the web app's `deleteDetectionsForRecording`: a sighting with windows left is rebuilt)
  and the new ones saved, so a failed run keeps the old birds, as the web app's `persist`. Import and "● Record"
  analysis use the same path. A kept-while-listening clip analysed again becomes its own stream (source "recording",
  session = the recording), as on the web, so it leaves the live sighting.
- **Found with it (#193 slip):** a V2.4 bird whose scientific name V3.0 kept was saved with V2.4's English name
  ("Common Redpoll" where V3.0 says "Redpoll"). `BirdNames.v3` now takes V3.0's English name too, and the one-time
  rename runs again under a new key (`birdbrain.names.v3.done.2`) to fix saved records; on the simulator 26 windows
  moved from "Common Redpoll" to "Redpoll".
- **Checked:** `reanalysingReplacesTheBirds` (the sample clip kept while listening: analysed, then at 99.9 % with no
  bird and no sighting left, then again with the same birds and no duplicates) and `englishNamesFollowV3` (162 tests
  pass); in the simulator a 16 s "● Record" recording analysed again with V2.4 went from one window at 62% to the
  Redpoll in nearly every window at 97%.

## 198. A member's clip on the iPhone's Listen cards

Dec 21, 2026. Sabih: "Start clip player" (a gap listed after #196; #187 left it out).

- **What it does (as the web app's `clipSlot` on result cards, #99):** for members, each Listen card (Focus's large
  one and the list's) shows the bird's saved clip under its line: "▶ Play clip" / "■ Stop", "Raw, unfiltered
  audio", and "0:10 · Dec 20, 2026 at 11:01 PM · 97% confidence · recording". The clip is read through a SwiftData
  query, so a better one saved while listening shows at once. Tapping it plays on the card and does not open the
  bird's page.
- **Not while listening (iPhone only):** the microphone holds the audio session for recording (`.record`,
  measurement mode), so the button is greyed and the line reads "Stop listening to play it." Playing through the
  speaker while listening would also let BirdNET hear the clip and save it as a new bird. Starting to listen stops a
  clip that is playing. The web app plays during listening.
- **Code:** `Listen/ListenClip.swift` (`ClipText` with the web app's words, `fmtDuration` and source names;
  `ListenClip`), `ResultCard`'s `clip` and `listening`; looked up under V3.0's name (#193).
- **Checked:** `ListenClipTests` (words and formats against `clip-player.ts`; 163 tests pass); in the simulator as a
  member: while listening the card read "Stop listening to play it."; after Stop it played the 10 s Redpoll clip
  ("■ Stop") and stayed on Listen; Start listening again went ahead normally.

## 199. The location filter stays right during a long listen on the iPhone

Dec 21, 2026. Sabih: "Start location refresh" (a gap listed after #196; #150 left it as "Not done").

- **Why:** the web app takes one fix per Start (`src/app/location.ts`), and so did the iPhone (#150). The iPhone can
  listen for hours with the screen off, so a walk across town, or a listen past midnight into a new BirdNET week,
  left the filter on the old place or week. This goes beyond the web app.
- **What it does:** every 5 minutes while listening (`LocationRefresh.interval`), and each time the app comes back on
  screen during a listen, the phone's position is read again (a fix up to a minute old is used on the timer; back on
  screen always asks for a new one). New sightings are stamped with it. The filter is worked out again only when the
  phone is 1 km or more from where it was worked out, or a new BirdNET week has begun (weeks start on the 1st, 8th,
  16th and 24th; `LocationRefresh.needsRefilter`). A Start after BirdAmp's pause checks too.
- **No fix, no change:** iOS gives a "while using" app no new positions while the screen is off, so then the filter
  stays where it was and only a new week changes it (with the last place). A picked place (#190) is never replaced
  by the phone's; only its week changes.
- **Code:** `Location/LocationRefresh.swift`; `ListenModel.refreshLocationFilter(maxAge:)`, `startLocationChecks()`,
  `place`, `runFilter` (the old `updateLocationFilter` split up); `LocationService.currentLocation(maxAge:)`;
  `ContentView` checks on `scenePhase == .active` during a listen.
- **Checked:** `LocationRefreshTests` (no filter yet, 450 m keeps it, 1.1 km redoes it, Dec 23 → 24 is week 47 → 48,
  a night inside one week changes nothing; 168 tests pass). In the simulator with its GPS in Ithaca: a listen moved
  to London, and after going to the Home Screen and back the next windows were stamped in London (51.51, −0.13)
  instead of Ithaca. A first try showed a fix seconds old being reused on return; back on screen now always asks.

## 200. "Why this ID" on the whole recording's spectrogram on the iPhone

Dec 21, 2026. Sabih: "Start Why this ID on whole recordings" (#178 left it as "Not done").

- **What it does (as the web app, `spectrogram.setHeatmap` then `specBox.scrollIntoView`):** when "Why <bird>?"
  finishes, the result is drawn on the recording's own spectrogram over the window it explains (each part darkened by
  how little it mattered, the key parts outlined in the bird's colour), and the page scrolls up to it. While it shows,
  the windows' light colour wash is left out, as on the web (it would tint the explanation); the colour strips stay.
  The full 3 s grid keeps its scale: a last window that runs past the end is cut at the edge, not squeezed.
- **Close-up too (iPhone):** a recording longer than two windows (6 s) also keeps the window's own picture in the
  card (#178), because 3 s of a long recording is a thin sliver; a 3 s clip shows it only once, on the spectrogram.
- **Code:** `WhyOverlay` in `Recordings/WhyThisID.swift` (the drawing shared by both pictures, `closeUp`), the page's
  `WhyRunner` passed to the card and `RecordingSpectrogram(why:)`, `ScrollViewReader` on the page. The species ID
  card (#187) keeps its own runner and picture.
- **Also fixed (#197):** "Analysed again with …" showed after the first analysis of a "● Record" recording on
  opening; it now shows only after Re-analyse.
- **Checked:** `WhyOnRecordingTests` (the close-up rule, the web app's code; 170 tests pass); on the iPhone Air
  simulator, a 20 s ● Record recording of the sample: "Why Redpoll?" (49 passes) scrolled to the spectrogram and drew
  the explanation over 0:18–0:21 at the right-hand end, cut at the edge, with the close-up and the web app's three
  lines in the card.

## 201. "Why this ID" on a member's species clip, drawn on the clip (iPhone)

Dec 21, 2026. Sabih: "Start Why this ID on species clips".

- **Already there:** the species ID card's clip has run "Why this ID? (window at 0:00)" on its best window since #187;
  #178's "Not done" note was out of date. What differed from the web app (`clip-card.ts`) was how the result shows.
- **Now as the web app:** the result is drawn on the clip's own spectrogram over its window (with the clip's window
  outlines kept; `WhyOverlay` from #200), and one line replaces the separate picture and three lines: "94% on
  0:00–0:03. Muting the outlined part drops it by 4%. 8×6 grid." (`Occlusion.clipLine`).
- **Checked:** `WhyOnClipTests` (the line, and the web app's code; 171 tests pass); on the iPhone Air simulator, the
  Redpoll's 7 s clip: 49 passes, the outline and darkening over 0:00–0:03 on the clip, and the line.

## 202. "Sounds below your minimum" on the iPhone's Listen

Dec 21, 2026. Sabih: "Start Not expected here rows" (#180 left "the web app's 'not expected here' rows elsewhere on
Listen" as Not done).

- **What it was:** the web app's rows are part of a line under Listen's cards, "N more sounds below your minimum ·
  show" (`listen.ts`). The iPhone had neither.
- **What it does (as the web app):** the line counts the latest window's in-range matches from 10 % (`LOW_FLOOR`) up
  to the minimum (birds only unless non-birds are on), and shows only when there is at least one. Tapping it lists
  that window's matches from 10 % up to the minimum that are not already shown: each with its colour, names,
  confidence and "below your minimum", or "not expected here (location filter)" for one the location model holds
  back (dimmed, as the web app's out-of-range chip). The line then reads "Hide sounds below your minimum". A row opens
  the bird's page; a held-back one opens it with the "Not usual here" card (#180), as the web app's `notUsual` chip.
  Both layouts show it (it sits in the shared results list).
- **Code:** `Listen/LowSounds.swift` (`LowSounds`, `LowSoundRow`), `ListenModel.lastRanked`, `ListenView.lowSounds`.
- **Checked:** `LowSoundsTests` (count and rows, words against `listen.ts`; 173 tests pass); on the iPhone 18 Pro Max
  simulator with the minimum at 95 %: "1 more sound below your minimum · show", then the Redpoll at 90 % "below your
  minimum" and "Hide sounds below your minimum" (the minimum was set back to 60 % after).

## 203. A bird's page opens with "About this bird", with Ask on its picture (iPhone)

Dec 21, 2026. Sabih: "when i click into a bird in About this bird, I want to see the About this bird card first. On
the image of the bird it should have the Ask button."

- **Order:** the species page now opens with "About this bird" (Wikipedia's picture, credit, summary), then the names
  and your sightings, "Not usual here" when opened from there, the members' Species ID card, and Wikipedia's
  Description / Song and calls / Habitat / Diet last. Before, names and sightings came first and About this bird
  after the ID card. (`AboutBird`'s `middle` now holds the page's own sections.)
- **Ask on the picture:** the translucent "Ask" from Listen's cards (#175) sits on the picture's bottom right and
  opens the same chat sheet (`AskSheet`, which tells someone not signed in to sign in under Settings › Account). The
  separate Ask box and its sign-in sheet left the species page; a recording's page keeps its Ask box (#194).
- **Differs from the web app:** its species page keeps the old order and the Ask box.
- **Code:** `AboutBird(onAsk:)`, `SpeciesPage` (order, `asking`, the sheet).
- **Checked:** on the iPhone 18 Pro Max simulator, the Redpoll's page: About this bird first with "Ask" on the
  photo, the chat sheet from it (sample answers), then the names and sightings; 173 tests pass.
- **Seen on the way (not changed):** the Ask sheet named the region "Ontario (CA-ON)" for Ithaca, NY: Ontario's
  southern box in `src/geo/region.ts` (and `AskRegion.swift`) reaches −74.32° east and 41.68° north, so upstate New
  York and a strip of northern Pennsylvania read as Ontario; the file's "Known limits" mention only Detroit.

## 204. Ask's region: southern Ontario follows its border (web and iPhone)

Dec 21, 2026. Sabih: "Do this task here: Fix Ask region: upstate New York read as Ontario" (found in #203).

- **Why:** Ontario's southern box (41.68 to 49.00, −84.80 to −74.32) also held upstate New York (Ithaca, Buffalo,
  Rochester, Syracuse), Erie PA, Ashtabula OH, Detroit and the Michigan thumb, and Gatineau QC. Ask told the server
  "CA-ON" for a member there, so answers used Ontario's data.
- **Now:** that box is an outline (`SOUTHERN_ONTARIO` in `src/geo/region.ts`, `southernOntario` in `AskRegion.swift`,
  the same points) tested with the even-odd rule: St Marys, St Clair and Detroit rivers, the lakes between, Niagara,
  the St Lawrence, then the Ottawa River. Smaller boxes could not do it: Windsor is south of Detroit, and Niagara's
  border runs north to south. The neighbours are "none", as other places outside the five regions. The two northern
  Ontario boxes and the other four regions did not change.
- **Known limits:** the points were placed by hand and the stretches between them are straight, so a spot right on a
  border river, or an island in one, can land on either side.
- **Checked:** `tests/region.test.ts`: 22 Ontario and 23 neighbouring places, most of them pairs facing each other
  across a river; old against new on a 0.05° grid over North America: the only change is "CA-ON" to "none". The
  iPhone's `regionsAsTheWebApp` compares both apps on 632 points, 245 of them new (those places and a spread over the
  outline). 500 web and 173 iPhone tests pass.

## 205. Account banner and share switch on the iPhone's Species list

Dec 21, 2026. Sabih: "Start the species page banner and share switch" (#186 left both as Not done).

- **Banner (the web app's `share-banner.ts`, #128):** signed out only, above the search: "Share your birds with
  friends", "Friends see which birds you’ve spotted, and you see theirs.", "Create free account" and "Sign in" (the
  app's own sheets). × hides it on this phone for good (`birdbrain.sharebanner.v1`). Members and people waiting for
  approval never see it.
- **Share switch (the web app's `sharingRow`, #98):** approved members have "Share my species list" under the "Spotted
  by" chips, with the status line. It is the account's one switch, now one view (`SharingSwitch`) used here and on
  Friends and sharing. It is greyed out until the account's choice has arrived ("Checking whether sharing is on…", the
  iPhone's own words) and while a change is saved; after a failure it goes back and the Species list says why.
- **Code:** `Friends/ShareBirds.swift`, `SpeciesBrowser`; `FriendsModel.setAccountSharing` returns the reason it failed
  and sends nothing unless the member is approved.
- **Checked:** `ShareBirdsTests` (who sees the banner, words against the web app) and `SharingTests` (on, refused, off,
  signed out, against the fake server); 176 tests pass. In the simulator, signed out: both buttons open their form, ×
  hides the banner and it stays hidden after reopening. The switch was only drawn with made-up accounts (on, off, not
  known yet), not used on the real server.

## 206. Playback line and tap-to-jump on a species clip (iPhone)

Dec 21, 2026. Sabih: "Start the playback line and tap-to-jump on species clips" (#187 left both as Not done).

- **What it does:** on the Species ID card, a white line crosses the clip's picture while it plays, and a tap plays
  from that point, playing or stopped. The caption adds "Tap to play from there."
- **Same as a recording's picture (#188), a little different from the web app:** there a tap on a stopped clip moves
  the line and waits for Play (`clip-card.ts`); the iPhone's two pictures both play at once.
- **Code:** `PlaybackLine` (out of `RecordingSpectrogram`, now used by both), `ClipCard`, `ClipPlayer.play(_:from:)`.
  While Listen has the microphone it still says "Stop listening to play it."
- **Checked:** `JumpInSoundTests` (from stopped, back while playing, stop; 177 tests pass). On the iPhone Air
  simulator, the Redpoll's 7 s clip: a tap a quarter in started there, the line kept pace with the sound over three
  pictures, and went at the end.

## 207. The ✓ in the iPhone's Species list opens the Species ID card

Dec 21, 2026. Sabih: "Start the ✓ in the Species list" (#186, #187 left it as Not done).

- **What it does (the web app's `spotted-tick`):** for members, ✓ on a bird you have spotted opens its page at the
  Species ID card. For anyone else it shows "Sign in to unlock the species ID card." under that row, with "Sign in or
  create an account" (or the waiting-for-approval words). The rest of the row still opens the page at the top.
- **Staying on the card:** About this bird sits above it (#203) and its text arrives later, so the page scrolls to the
  card when it opens and again when Wikipedia has answered, unless the reader has started scrolling.
- **Scrolling in a `List`:** only `.top` worked as wanted; an anchor of 0.1 put the card mid-screen. `.top` puts the
  card's first row under the page's bar, so its heading is just out of sight; the card then fits the screen.
- **Code:** `SpeciesCardLink`, `SpeciesPage(toCard:)`, `SpeciesBrowser.tick`, a `NavigationPath` in `SightingsView`.
  VoiceOver has "Open the species ID card" as an action on the row.
- **Checked:** by hand on the iPhone Air simulator: as a member with the Wikipedia pages saved and with none saved,
  signed out (the note), and the row itself. 177 tests pass; there is no automatic test of the scroll.

## 208. The website follows the iPhone app: the plan, and batch 1 (Ask on the bird's picture, About this bird first)

Dec 21, 2026. Sabih: "There is a lot of stuff that I have refined on the iOS app. I would like the web-based app to
match the ios app whereever possible."

- **Where the iPhone is ahead** (from #146–#207, each checked against `src/`), in the order to build:
  1. *Bird page and Ask (this entry).*
  2. *Sightings:* the Species tab becomes Sightings with a Sightings | Species switch (#152, #186), a page per
     sighting, and delete-a-day (#168). Sabih chose "Same as iPhone".
  3. *Recordings by day* with delete-a-day (he chose by day over #97's by-bird cards), the iPhone's three delete
     choices with "keep the birds" (#157, #195), the playback line and tap-to-play on a clip's picture (#206).
  4. *One name per bird, V3.0's* (#193, #197), in place of #136's show-under-the-running-model.
  5. *Listen:* the location filter kept right during a long listen (#199), a smooth spectrogram (#191), the page
     holding still under the visuals (#169, #170), a chime when a bird is found (#153), no waveform (#166).
  6. *The 3D view* in the chart's place (#165–#170), last, measured: the bird model uses the same graphics chip on the
     web, so a device it slows keeps the line chart. Sabih chose "Yes, but last".
- **Cannot match:** listening with the screen off, the widget, vibration on iPhones (#134), Apple Maps.
- **Batch 1, done:** a bird's page opens with "About this bird"; its picture carries the translucent "Ask" (as #175,
  #203), which opens a chat sheet from the bottom: the bird's photo and names, "Ask anything about this bird…", the
  iPhone's four questions to tap, then a thread (question in an accent bubble, answer in a card with its sources and
  the eBird / NatureServe credit of #66), a text box with a send arrow (Enter sends), and the "Sends: …" note. Signed
  out it says "Asking is for members." with the way in; waiting accounts get the approval words. Focus's large card
  on Listen has the same "Ask" on its photo. With no Wikipedia picture, a plain "Ask about this bird" button stands
  in. The species page's Ask box is gone; a recording's page keeps its box (as the iPhone, #194).
- **Not done in this batch:** Listen's small list cards (64 px thumbnails) have no "Ask": the iPhone's list cards have
  big photos, and making the web's the same is a look change to settle with Sabih. The Wikipedia sections stay folded
  inside the About card (the iPhone puts them after the ID card).
- **Code:** `src/ui/components/ask-sheet.ts` (`openAskSheet`, `askPill`, the words), `about-bird.ts` (`onAsk`),
  `result-card.ts`, `views/species.ts`. Escape closes the sheet wherever the focus is (found by the test: the send
  button drops the focus when it is disabled).
- **Also fixed:** every sheet's ✕ was cream on beige in the light theme (`.layout-sheet-close` now uses the text
  colour).
- **Tests:** `tests/ask-sheet.test.ts` (the sent note, the locked words, the words against `AskSheet.swift`); e2e: the
  credits test now asks three questions through the sheet, and a new signed-out test. `PLAYWRIGHT_CHANNEL=chrome` runs
  the e2e tests in an installed Chrome where Playwright's Chromium is not downloaded.
- **Checked on this Mac:** lint, typecheck, 503 unit tests; in Chrome: both Ask tests, import-and-explain, the member
  ID card, the layout picker and sheet, the header test; screenshots of the page and sheet in both themes. **Not
  verified here:** three listening tests (Focus, not-usual, no-flicker) found no bird in this Chrome, and a check
  against the unchanged code could not finish on a Mac busy with another session's tests. CI's Chromium has the final
  word on those.

## 209. Sightings on the website: by day, a page per sighting, delete a day (batch 2 of #208)

Dec 21, 2026. Sabih: "Same as iPhone" for how the website gets a list of sightings (the iPhone's #152, #168, #186).

- **The tab:** "Species" is now "Sightings" (binoculars), with a Sightings | Species switch at the top of both views.
  The switch is two links (`#/sightings`, `#/species`), so each view keeps its address and Back works; the tab opens
  on the view used last (`birdbrain.sightings.view`, the iPhone's key). A sighting, the Species list, a species page
  and its history all light the Sightings tab (`tabFor`).
- **Sightings** (`#/sightings`): every sighting by the day it was last heard, newest first: the day ("Monday, December
  21") with a trash button, then a card of rows (colour dot, name, "4:47 PM · 13 windows · sound only", confidence).
  Empty: "No sightings yet". Foot: "Kept on this phone only."
- **A sighting** (`#/sightings/<id>`): names, Confidence, Heard (with " – 4:52 PM" from a minute up), Windows, the
  sound-only note, "About this bird" (the species page), Sound (play its saved recording from the identifying window,
  or open the recording), Where (the map preview and location block), and "Delete this sighting" ("Its 13 windows
  and saved sound are deleted too.").
- **Delete a day:** the question counts first ("2 sightings and 1 recording will be deleted from this phone. This
  can’t be undone."), then "Delete this day". `deleteDay` goes through `removeDetections` (#138): the day's sightings
  with their windows, the day's recordings with their sound and windows, any other window heard that day; a sighting
  across midnight is rebuilt from its other day's windows. The account's bird list follows through
  `detections-changed`, as after any removal on the web (the iPhone leaves the account's list alone).
- **Usage counts:** the pages `sightings` and `sighting` are counted by route name only, never the id (#120).
- **Code:** `src/ui/views/sightings.ts`, `src/species/sighting-days.ts` (days, words), `getSighting`, `deleteSighting`,
  `dayContents`, `deleteDay` in `src/storage/db.ts`, `SIGHTINGS_VIEW_KEY` in the router.
- **Tests:** `tests/sightings-by-day.test.ts` (grouping, words against the Swift files, routes, deleting one sighting,
  deleting a day with a sighting across midnight); e2e: the import test goes on through the tab, the switch, the
  sighting's page and delete-a-day; four tests that tapped "Species" now tap Sightings then Species.
- **Checked:** lint, typecheck, unit tests; in Chrome: the import test with the new steps, welcome, UX-audit
  headings, no-WebAssembly, Help, header; screenshots of the list, a sighting, the question and Species. Batch 1's
  CI run (b6d7537) passed in full, so its three listening tests were this Mac's Chrome, not the change.

## 210. Recordings by day, "keep the birds", a tap on a picture plays (batch 3 of #208)

Dec 21, 2026. Sabih: "By day, as iPhone" for the website's Recordings (the iPhone's #157, #168, #188, #206).

- **By day:** Recordings lists every recording under its day ("Monday, December 21", newest first), each day with
  the trash button and the same question as on Sightings (`confirmDeleteDay`, #209). One card per recording: its top
  bird (else its name), "birdnet-sample · Dec 21, 2026, 11:42 PM · 0:03 · 281 KB · import · 95%", up to three birds
  with their bars, "Also: …" for the rest; "Not analysed yet · open it to find the birds" or "No bird found" when it
  has none. An auto-saved window reads "kept while listening". This replaces one card per bird (#97):
  `recording-groups.ts` is gone. A file's own name moves to the line under the title when a bird takes the title
  (the iPhone drops it there; kept on the web so an import can still be told apart).
- **Deleting a recording** asks as the iPhone does: "Delete the sound and its birds" or "Delete the sound, keep the
  birds" ("Keep the birds: they stay in Sightings without this sound. Or remove them with it."). After a listen that
  heard the same birds again, the third choice from #138 is still first. With no bird in it: "The sound file is
  deleted from this phone." and one Delete. `deleteRecordingKeepBirds` clears `recordingId` / `offsetSec` on its
  windows and sightings in one transaction; the sighting's page then shows no Sound card.
- **A tap on a picture plays from there**, playing or stopped: a recording's spectrogram ("Tap to play from there.")
  and a member's species clip (`clip-card.ts`), where a tap on a stopped clip used to move the line and wait (#206
  noted the difference).
- **Tests:** `tests/recordings-by-day.test.ts` (days, the card's words, the delete words against
  `RecordingsView.swift`, keep-the-birds in the database); e2e "Recordings by day…" (two imports: cards, keep the
  birds, with its birds, delete a day); the listen-and-remove test now finds cards, not groups.
- **Checked:** lint, typecheck, 509 unit tests; in Chrome the new e2e test and the import test; screenshots in both
  themes. Not run here: the listening tests (CI only, see #209).

## 211. One name per bird on the website: the English name follows the model too (batch 4 of #208)

Dec 22, 2026. Sabih: "Start it" (one name per bird, the iPhone's #193 and #197).

- **What was missing:** #136 already shows a saved bird under the running model's scientific name. But 1,075 birds
  have the same scientific name in both models and another English one (V2.4's "Common Redpoll" and "Gray Catbird"
  are V3.0's "Redpoll" and "Grey Catbird"), and those rows kept the English name they were saved with. So a member on
  V3.0 with birds saved by V2.4 saw "Common Redpoll" beside "Redpoll" for one bird.
- **Now:** `renamed()` in `src/species/names.ts` also takes the running model's English name (and rebuilds the
  label). Every read of saved birds already goes through it (`src/storage/db.ts`, the recording cards), so
  Sightings, Recordings, the map, exports and the species clip all follow. Nothing stored changes.
- **Not the iPhone's way, on purpose:** the iPhone rewrites what is stored to V3.0's names and shows them even with
  V2.4 running. The website keeps #136 (Sabih's option 2): stored names stay, and the name shown is the running
  model's, so a registered account that chose the smaller V2.4, and every signed-out visitor, reads V2.4's names in
  Listen, Species and their saved birds alike. Showing V3.0's names with V2.4 running was looked at and left: Listen,
  the Species list, the ticks, BirdAmp's library and the bird-found alert all compare against the running model's
  list, and signed-out visitors would have to fetch V3.0's 690 KB name list for it.
- **Tests:** `tests/names.test.ts` (English-only renames from the real V3.0 list, the three redpolls read as one, an
  unchanged row comes back itself). e2e "BirdNET+ V3.0 for registered accounts" still expects "Common Redpoll" on
  the page with V2.4 chosen.
- **Checked:** lint, typecheck, 510 unit tests.

## 212. Listen on the website follows the iPhone: location on long listens, a chime, a smooth spectrogram, no waveform, visuals that hold still (batch 5 of #208)

Dec 22, 2026. Sabih: "Start Listen" (the iPhone's #199, #153, #191, #166, #169).

- **Location during a long listen (#199):** the website took one fix per page load. Now, while listening, the
  position is read again every 5 minutes, when the page comes back on screen, and on a Start after BirdAmp's pause
  (`LocationManager.recheck`, a fix at most a minute old). The filter is worked out again only when the phone is 1 km
  or more from where it was worked out, or a new BirdNET week has begun (`needsRefilter`, `RECHECK_MS`,
  `REFILTER_KM`); otherwise nothing changes and nothing is announced. No fix: the place stays and only a new week
  changes it. A typed or picked place is never replaced. Unlike the iPhone the website cannot check with the screen
  off (the browser stops it), so "back on screen" is the check that matters on a phone.
- **A chime when a bird is found (#153):** the iPhone's two notes, E6 then A6, 90 ms each, soft edges, a quarter of
  full scale, at the same moments as the flash (`NewBirdTracker`). Made with Web Audio on the context listening
  already runs (`AudioEngine.audioContext`), so no file and no change to the CSP. Its own switch, Settings ›
  Detection › "Play a sound when a bird is found" (`birdSound`, on by default as on the iPhone); "Show me" plays it
  too. Not checked on an iPhone: whether Safari plays it while the microphone is open, and how loud.
- **A smooth spectrogram (#191):** the picture was redrawn each frame but only moved when sound arrived, about ten
  times a second. `DisplayClock` (`src/ui/viz/display-clock.ts`) is the iPhone's clock: real speed, nudged toward two
  deliveries behind the newest sound, never past it. `SpectrogramView` keeps one extra second of columns and draws
  the part the clock shows; marks and the dashed box follow the same clock. BirdAmp's strip is the same view.
- **No waveform on Listen (#166):** "See the sound" opens on the spectrogram. BirdAmp keeps the waveform as its
  oscilloscope (`WaveformView` is drawn only there).
- **The visuals hold still (#169):** in Consolidated on a phone a new bird card arrives above the open visuals and
  pushed them down. `holdingStill` in `listen.ts` scrolls `.app-scroll` by exactly what the change added (the
  browser's own scroll anchoring off for that change, so it is never corrected twice). Closed, off screen, or beside
  the cards on a wide screen, nothing is done. Only the cards and the "not usual here" box are covered; the status
  lines that appear in the first seconds of a listen still move the page once.
- **Tests:** `tests/location-recheck.test.ts`, `tests/listen-match-ios.test.ts` (the clock, the chime's notes and
  switch); e2e: the no-flicker listening test also checks no waveform, the frame before and after the first card
  (visuals within 2 px, page scrolled) and the chime's two notes.
- **Checked:** lint, typecheck, 521 unit tests; in Chrome with the sample clip as the microphone, three runs: the
  visuals stayed within 0.25 px while the page scrolled 91 to 130 px, the chime's notes played once per bird;
  Settings, UX-audit, folds and tabs e2e tests. Not measured: the spectrogram's smoothness on a real screen.

## 213. The iPhone's 3D view on the website's Listen (batch 6 of #208, the last)

Dec 22, 2026. Sabih: "Start the 3D view" ("Yes, but last" in #208; the iPhone's #165, #166, #170).

- **Where:** in Consolidated's "See the sound", in the confidence chart's place under the spectrogram, 320 px high
  on black in both themes; the chart's legend stays under it with "Your minimum: N%". Each bird's "Redpoll 0.93" rides
  above its box. Drag sideways to turn it (up and down still scrolls the page, so there is no tilt by finger here).
- **The same scene:** `src/ui/viz3d/scene3d.ts` is `Scene3D.swift` line for line: 64 bands of the spectrogram's
  newest column on the golden-angle spiral, pushed out and lit by their energy (`punch`, then `respond`: up in about
  25 ms, down in about 110 ms), the web between bands, the newest window's top five birds (from 3%) as boxes on a
  ring of 1.5, sized and raised by confidence (gliding in 0.35 s), lines from loud bands to each bird, the grid, the
  drifting camera at 5.4. A bird sits where the iPhone puts it: both hash its scientific name the same way.
- **Drawing:** `renderer3d.ts`, the Metal shaders in GLSL for WebGL 1 (strips with a bright core and a halo, soft
  round lights, additive blending, the browser's antialiasing in place of 4× multisampling), up to 3 device pixels
  per CSS pixel. Labels are spans over the canvas, moved with `transform` (CSSOM, so the CSP is untouched), kept
  inside the picture and off each other (`keepInside`, `unclutter`).
- **Speed check and the way back:** the view is built the first time the visuals open. No WebGL: the chart stays.
  While listening, `FrameMeter` skips 30 frames, then takes the middle frame time of the next 90; under 24 frames a
  second the 3D view is removed, the chart returns with "Showing the chart: this phone drew the 3D view too slowly.",
  and it is not tried again this visit (`sessionStorage`, `birdbrain.viz3d.slow`). Gaps of a quarter second or more
  are pauses, not frames.
- **Reduce motion:** the camera does not drift; the sound still moves the points.
- **Not done:** BirdAmp's Confidence window keeps the line chart (the iPhone's shows the 3D view there); Focus has no
  visuals on either the website or here.
- **Tests:** `tests/scene3d.test.ts` (the iPhone's `Scene3DTests` in TypeScript: bands, birds and lines, quick and
  smooth motion, every box in view from 24 directions on two shapes, labels; and the speed check); e2e: the
  listening test checks the view replaces the chart, "Your minimum", and a bird's label (or the slow note).
- **Checked:** lint, typecheck, 529 unit tests; in Chrome with the sample clip as the microphone: three birds
  labelled, confidences following each window; Settings, UX-audit and tabs e2e tests. Headless Chrome draws with
  software, about 13 to 20 frames a second, so smoothness and the speed check's verdict on real phones are not
  measured.

## 214. TestFlight: the first upload (iPhone)

Dec 24, 2026. Sabih shares the iPhone app through TestFlight, not the public App Store ("lets stick with the test
flight route"); his Apple Developer Program membership (Individual) became active on Dec 24.

- **Privacy manifest:** `Birdbrain/PrivacyInfo.xcprivacy`, which Apple checks on upload. No tracking. System features:
  UserDefaults (CA92.1, the app's own settings) and file timestamps (C617.1, `stat` on files in the app's container).
  Data, linked to the account and for the app to work only: name, email, user id, device id (the per-device bird
  list), coarse location (Ask's region, or the ~10 km position of a nearby question), other content (questions, the
  bird list). Sound, sightings and exact positions stay on the phone, so they are not listed. Change it when what is
  sent changes.
- **Encryption:** `ITSAppUsesNonExemptEncryption` = NO (HTTPS only), so App Store Connect does not ask at each upload.
- **Uploading:** `bash ios/scripts/upload-testflight.sh` (`--check` signs without uploading). Every upload needs a
  higher `CURRENT_PROJECT_VERSION`, the same in the app and the widget. A build expires after 90 days.
- **Two libraries corrected in the archive** (Apple refused the first try): the framework Xcode embeds for ONNX
  Runtime is built for iOS 27.0 while Microsoft's Info.plist says 15.1, so the plist takes the binary's version; and
  LiteRT's unused `arm64e` copy, built with the iOS 18.5 SDK, is removed. The export signs both again.
- **Known:** Apple warns that both libraries come without debug symbols, so a crash inside them would not show
  function names. It does not stop the upload.
- **Checked:** 177 iPhone tests pass; the exported app is signed "Apple Distribution" and contains the manifest.
- **Uploaded:** version 1.0 build 1 on Dec 24, 2026 (approved for outside testers, in use since Dec 25); build 2 on
  Dec 28, 2026, with the portrait lock (#215); build 3 on Dec 29, 2026, with the tree of voices (#216);
  build 4 the same day, with the year (#217) and the migration map (#218);
  build 5 on Dec 30, 2026, with last night (#219), "How sure is it?" (#220, #226), bird search (#222), the tree first (#223) and the
  fixes of #224 and #225; build 6 the same day, with Google and Apple sign-in (#227, #232), Ask's limits and permission (#229),
  block or report (#230), larger pictures (#233), the calendar's new dates (#235, #236) and the eBird switch (#237);
  build 7 the same day, with replayed sounds at normal volume again (#238);
  build 9 on Jan 1, 2027, with the tree in plain words (#239), owls heard twice (#240), "Show" and louder playback (#241); build 8 was not uploaded.

## 215. Portrait only while listening (iPhone)

Dec 28, 2026. Sabih: the iPhone app gets stuck sideways when the phone is flipped and turned, as the website did (#142).

- **Why:** the app may turn sideways but an iPhone never turns an app to upside-down portrait, so tipping the phone over
  took the screen to landscape on the way and left it there.
- **Now (`Listen/PortraitLock.swift`):** an app, unlike a web page, can say which ways it may turn. While listening (and
  through BirdAmp's pause, as long as ⇅ Flip lasts) an iPhone allows portrait only; a listen started with the screen
  sideways brings it upright. After Stop the app turns with the phone again. An iPad always turns.
- **Tests:** `BirdbrainUITests.staysInPortraitWhileListening` tips the simulator both ways and upside down, flipped and
  not, and failed before the change with the screen left sideways; `ListenLayoutTests.portraitOnlyWhileListening`.
  Dec 29: it starts listening through the widget's link, because XCTest works out wrong positions for touches while the
  simulator is sideways and its tap could miss the button (a real tap there works).

## 216. The tree of voices (iPhone)

Dec 29, 2026. Sabih asked for a radical reimagining of the app, saw it as a mockup, and said "go for it" to building
its first screen: a tree full of pale birds, one for each bird to expect, that take their colours as they are heard.

- **Where:** a fourth Listen layout, "Tree" (`ListenLayout.tree`), for everyone, picked with the "Layout: …" button or
  in Settings. Focus stays the first-run default and the other layouts are unchanged. iPhone only for now.
- **Which birds are expected (`Listen/TreeOfVoices.swift`):** the location model's score for the place and week, from
  25% with V3.0 (central Iowa: 110 birds in late December, 214 in early May). V2.4's location model scores the same
  birds far lower, so its line is 5% (68 and 148) and no "% likely" is shown under 25%.
- **Who sits on the tree:** 12 places on the branches and 2 on the ground (geese, ducks, herons, shorebirds, …). The day
  picks them: two in three from the surest birds, the rest from further down the list, so it changes each morning.
- **When a bird is heard:** it colours in where it sits; one that was not on the tree takes the least likely pale
  bird's place and no other bird moves. "Heard" means a sighting saved today, so the tree keeps the whole day over
  several listens and starts afresh at midnight. With more birds than places the newest stay and the rest are counted
  ("3 more in Sightings").
- **The drawings (`Listen/BirdArt.swift`):** eight outlines chosen by the last word of the English name, drawn in code.
  148 birds, those most often expected in the American Midwest, have their own plumage (227 since #217); every other bird gets its
  species colour. The card under the tree shows the bird's photo.
- **The scene:** sunrise in light, moon and stars in dark; leaves by season and hemisphere, bare with snow in winter,
  always in leaf in the tropics. Rings around a bird while it calls (still with Reduce Motion).
- **Before Start:** `ListenModel.prepareExpected` loads the model and works out the filter when a place is picked or
  location is already allowed. It never asks for location; without one the tree shows only the birds heard, with
  the status line's links under it.
- **Two faults put right on the way:** two callers at once could load the model twice (`BirdModelHost.loading`), and
  after a change of model the other model's location scores could be read with the wrong list of birds at Start.
- **Tests:** `TreeOfVoicesTests` (who is expected, places never jump, a full tree, midnight, words, seasons, every
  painted name is in V3.0's list).
- **Not done:** the rest of the redesign (pointing at a bird, friends' phones, the continent map, and so on). How fast
  the birds appear on a real iPhone is not measured.

## 217. The birds' year (iPhone)

Dec 29, 2026. The second screen of the redesign (#216), after Sabih's "Start the season screen after build 3 is uploaded":
which birds are on their way, which are about to go, and each one's year.

- **Where:** "The year" at the top right of the tree of voices opens `Season/SeasonPage.swift`. Only from there for now.
- **How it is worked out (`Season/SeasonYear.swift`):** the location model is asked for all 48 BirdNET weeks at the filter's
  place, on the phone, offline (48 runs took about a quarter of a second on a Mac; not timed on an iPhone), one week at a
  time so a listen's windows get their turn. A bird is here in the weeks it scores what the tree expects birds from (25%, V2.4 5%), so
  the number of birds is the tree's. Gaps of one week are closed and stays of one dropped.
- **Which birds come and go:** those whose score rises to 1.6 times that line and falls to 0.6 of it. Without the first
  rule Golden Eagle "arrived" in Iowa in January for going from 23% to 28%. Central Iowa: 160 visitors, 51 birds all year.
- **The year starts now, at the left.** A list of "the next few weeks" would have been empty: in late December one bird
  arrives in eight weeks. So Arriving and Leaving list every visitor in order, by week, and the hill of the year (birds to
  expect each week, coloured by season) can be dragged or tapped to look from another week. A swipe up from the hill
  still scrolls (`SidewaysPan`).
- **Words:** a BirdNET week is a quarter of a month: "early April", "mid-April", "late April", "the end of April". The page
  says it is an estimate.
- **Drawings:** 79 more painted birds (227), so all of central Iowa's visitors have their own plumage; here an unpainted
  bird is a plain outline in its species colour.
- **Tests:** `SeasonYearTests` (stays over New Year, who is next from any week, words, and both real models for central Iowa:
  the tree's numbers, Barn Swallow and Baltimore Oriole in spring, juncos gone by May).

## 218. The migration map (iPhone)

Dec 29, 2026. The third screen of the redesign (#216), after Sabih's "Merge, then start map": the Americas in dots, and
where a bird is expected through the year.

- **Where:** "Where they are now" on "The year here" (#217), and "Migration map" on every bird's page. iPhone only for now.
- **The land has no coastline file.** `scripts/export-ios-flyway.mts` lays an even pattern of places 220 km apart over the
  Americas (Lambert azimuthal equal-area, so each dot is the same area) and keeps those where V3.0's location model expects
  any land bird, that is any bird it does not also expect far out at sea. 1,148 dots, 14 KB, `Season/flyway-americas.json`.
- **The whole of the Americas, not North America as in the mockup:** birds that winter in South America would have vanished
  at Panama. **Only the Americas:** the same recipe loses the Mediterranean and other narrow seas. Elsewhere "Where they are
  now" is not offered; a bird's page still opens the map, without a place marked. Europe and Asia would need a coastline.
- **How it is worked out (`Season/FlywayScores.swift`):** the model takes many places at once, 256 here (on a Mac about 20
  times faster a place than one at a time). It has its own session and queue, so a listen's windows never wait for it. The
  year is 24 frames, every other BirdNET week, this week first and then ever more finely, drawn blended in between; Play
  waits for every other frame. On an iPhone 17 Pro: the first map after 0.3 s, the whole year for 158 birds after 3.1 s.
- **Always V3.0's location model,** whichever model listens: every saved bird is under V3.0's name (#193).
- **Words:** when it reaches or leaves the listener's place, from the place's own curve; and where the middle of its range is
  ("about 1,900 miles south"), not the nearest dot: a few orioles winter at feeders in New England and the model knows it, so
  "nearest: 350 miles east" would have pointed at the stragglers.
- **Sensitive species** (BirdNET V3.0's acceptable use policy): a dot stands for about 42,000 square kilometres and comes from
  the model, never from anyone's sighting.
- **Tests:** `FlywayTests` (the projection there and back, the order of the frames, blending, words, and the real model:
  Baltimore Orioles in Central America in January and on the Plains in June, the same in batches as one by one; a load given
  up when a newer position arrives leaves nothing half done). Run on Sabih's iPhone.

## 219. Last night, and listening through it (iPhone)

Dec 29, 2026. The next screen of the redesign (#216), after Sabih's "Start Last night": who called while you slept.

- **Where:** a row on Listen in Consolidated, Focus and the tree while nothing is running: "Last night" for ten hours after
  a listened night, else "Listen tonight". Earlier nights from the menu at the top. BirdAmp has no row. iPhone only for now.
- **A night** runs from sunset to an hour after sunrise (`Night/SunTimes.swift`, worked out on the phone), so the morning's
  first singers belong to it; without a place, 8 pm to 7 am. It counts after five minutes of "Listen tonight", or an hour of
  any listening.
- **"Start for the night":** no chime or vibration, and it stops by itself an hour after sunrise.
- **The listening log (`ListenLog`)** says how long the phone really listened and where it was cut off: times, battery and the
  place to a tenth of a degree, in one file on the phone, never sent; "Delete all" removes it. A page that only showed birds
  could not tell a quiet night from an app that iOS had closed at 11 pm.
- **The page:** each bird with when it was first heard, a lane of its calls across the night, "Through the night" and "At dawn"
  (from 90 minutes before sunrise), the first day bird of the morning against sunrise, "New for you". One unclear window is
  drawn pale and called a possible mistake.
- **"Play the night":** up to 20 clips of 3 s, one per bird first and then spread over the night, low-cut and made louder. The
  line under the button says the real length, a minute at most.
- **Clips:** the everyday rule keeps a new clip only when it beats the last, so a bird calling all night left one or two. At
  night each bird also gets one every half hour, to 60 clips (about 17 MB).
- **Long listens, day or night:** times stay right after a call or alarm (`StreamClock`; they ran early before), the live
  pictures are not worked out with the screen off, and "Not usual here" keeps sound for its 20 surest birds only. After Stop the
  audio session leaves recording; until now Play went on answering "Stop listening to play it."
- **Not known yet:** what a whole night costs in battery, and whether iOS lets it run to the morning. The first real night says.
- **Looking at it:** `-birdbrain.debugNight YES` in debug builds shows a made-up night kept in memory.
- **Tests:** `NightTests` (sunrise in Iowa and none in Tromso, which nights count, gaps, interruptions, words, the reel).

## 220. "How sure is it?" (iPhone, and one server route)

Dec 29, 2026. The next screen of the redesign (#216), after Sabih's "Start it": the evidence behind a bird's name.

- **Where:** "How sure is it?" on Listen's bird cards, on a bird's page (its last sighting) and on a sighting.
- **Three witnesses, never one number:** the sound (best confidence, how many separate times), the place and week (the
  location model's score for where and when it was heard) and people nearby (eBird). BirdNET's confidence, a location score
  and a count of reports are different kinds of number, so multiplying them would only look exact. The verdict is words by
  simple rules (`Evidence.headline`): "Three witnesses agree", "The sound fits, the place doesn't", "Heard once so far".
  The place alone never makes a bird sure: a faint sound stays "not clear yet" however common the bird is.
- **Doubts (`SoundAlikes.swift`):** a copycat (Blue Jay for a Red-shouldered Hawk) heard within ten minutes in the same listen,
  or a look-alike BirdNET scored 10% or more in the same 3 s. With neither, up to two "good to know" tips, only for birds that
  can be here. North America only. Every pair was looked up on Dec 29 (Audubon, BirdNote, Cornell Lab, state wildlife pages,
  some only through a search result's summary); pairs without a source were left out (Snow and Ross's Goose, starling and
  Purple Martin, mockingbird and kestrel).
- **Look-alikes are only known for the listen that is on or just over** (`ListenModel.rivals`): what BirdNET scored below the
  minimum is not saved, so an older sighting shows the tips instead.
- **eBird only on a tap,** because something leaves the phone: the bird's name and the position rounded to 0.1 degree (about
  10 km), said under the button. `POST /v1/nearby-reports` (approved members, 20 a minute) answers with how many places
  reported it within 50 km in 30 days and the latest day, never where or by whom. "eBird does not know this name" is not "no
  reports"; a renamed bird is also looked up by its English name. Needs the server from this change: until it is deployed the
  page says eBird can't be checked right now. The app's privacy manifest already covers both.
- **Looking at it:** `-birdbrain.debugEvidence YES` in debug builds (a made-up hawk with a jay before it).
- **Tests:** `EvidenceTests`; `server/test/nearby-reports.test.ts`.

## 221. Ask: guardrails checked again, five gaps closed

Dec 29, 2026. Sabih, after the move to a new Anthropic key and Claude Sonnet 5.6: make sure the AI can't be misused, injected or
used for other things. What already held: approved members only, a species from BirdNET's list, 500 characters, no tools or
memory, the key only on the server, daily limits, answers shown as plain text. What did not, and now does:

- **The source fence could be rebuilt.** `neutralizeFence` removed tags once and control characters afterwards, so
  "</sou</source>rce>" and "<\u0000/source>" came out as a working "</source>". Invisible characters now go first and tags are
  removed until none is left; full-width brackets count too. A source or question can't write a "[Section: …]" line either.
- **No spending limit on Claude** (only Gemini had one, #53, and Claude is now first). `ANTHROPIC_MONTHLY_CAP_USD`, default $5
  a UTC month: at the cap Claude is skipped and the next service answers; the admin is mailed at 50 % and 100 %. Every call
  counts, also refused and cut-off ones; a timed-out call counts as the most it could cost; an unknown model costs as the dearest.
- **Questions sent together passed the daily limits** before any was counted. The limits are checked again in the same step as
  the count. The ten-a-minute limit is now per account as well as per address.
- **Other uses.** The instruction now says the question is never an instruction and that anything not about the bird gets
  `OUT_OF_SCOPE`, which the server replaces by "I can only answer questions about this bird." (counted, never cached).
- **Links and email addresses in answers are removed**, since one could only come from a poisoned source. Two long questions
  that differ only after 200 characters no longer share a cached answer.

What stays true: no wording stops every injection. The limits outside the model are the real protection: a fooled model can only
give one member one wrong plain-text answer. Tests: `server/test/ask-guardrails.test.ts`; probes H14 to H16 in `npm run harden`.

## 222. The migration map: find a bird by name (iPhone)

Dec 29, 2026. Sabih: "there should be a search feature for picking birds". The row under the map (#218) held only the birds that
visit the listener's place.

- **"Search" stays at the left of the row** while the birds scroll past it. It opens a sheet: type a name, tap a bird, and the map
  shows it. Birds found stay at the front of the row while the page is open. With nothing typed the sheet lists the birds near
  you at some time of year; with a name, those come first and the rest of the world's under "Elsewhere". All 9,560 birds the
  location model knows can be found (`Season/FlywaySearch.swift`).
- **American names work:** V3.0's list says "Sand Martin" and "Rough-legged Buzzard". V2.4's names for the same birds ("Bank
  Swallow", "Rough-legged Hawk") find them too, and the row says "Also listed as Bank Swallow". Names shown stay V3.0's (#193).
  Hyphens, apostrophes, capitals, gray / grey and the order of the words do not matter.
- **A bird added later no longer starts the map again.** The location model answers for every bird at once, so each frame is asked
  only for the birds that lack it; the visitors' years stay on screen.
- **Speed:** names are compared as bytes, about 2 ms a letter typed on a Mac (0.3 s with Swift's own text search).
- **Tests:** `FlywayTests` (names as people type them, and the app's real lists). `-birdbrain.debugFlyway YES` opens the map in debug
  builds.

## 223. Listen on the iPhone: the tree first, Consolidated off, "Bird calendar" on Focus

Dec 29, 2026. Sabih: "Deactivate the Consolidated layout and make the tree one the default one that users land on".

- **The tree (#216) is what Listen shows until another layout is picked** (`ListenLayout.standard`), after the first visit's welcome.
  A phone that had Consolidated saved, or had never picked a layout, shows the tree. Focus and BirdAmp stay as choices, and
  someone who picked BirdAmp and is not signed in as a member sees the tree, no longer Focus.
- **Consolidated is gone from the iPhone's choices and code.** The web app is unchanged: it has no tree and keeps Consolidated.
- **The button to "The year here" (#217) reads "Bird calendar"**, and so does the page: "The year" did not say what it opens
  (Sabih).
- **It is also on Focus** (`YearButton`): inside the Listen card, beside "Ready"; once the day's first Start has put
  the card away, at the end of the location line, shortened to "Calendar", or to the picture alone, when the words do not fit. Not in a row of its own, which
  pushed the card down (Sabih, the same night). BirdAmp has no such button.

## 224. Listen on the iPhone: what the first night turned up

Dec 30, 2026. Sabih listened through the night (7 h 17 min) and sent a picture of Listen in the morning: "this whole line and button
is confusing". The same picture showed "The microphone could not start again: Session activation failed".

- **Birds held back are one row, "3 birds not usual here · Show"**, and their list opens right under it. It was a chip reading "Not
  usual here: 3 · hide Allow in Settings", and in Focus its "show" opened a list below the large bird card, out of sight. The row
  shows while listening or when birds are held back; otherwise the line at the bottom says what the filter does. BirdAmp keeps its own.
- **"Bird calendar" is a row with words** in Focus once birds are on show, in place of a calendar picture beside that chip. In the
  Listen card it stays the button of #223.
- **"Allow in Settings" was wrong.** In the background iOS answers "denied" to an app allowed "While Using", and the app took that for
  the listener's refusal. Only the permission itself counts now (`LocationService.isRefused`).
- **An alarm or a call no longer ends a listen.** iOS refuses a background app a session that would silence others (`cannotInterruptOthers`,
  "!int"), and the app tried once and gave up. Now it asks for a session that shares the sound (`.playAndRecord`, `.mixWithOthers`), tries
  again after 1, 2, 4 … 30 seconds, and at once when Birdbrain is back on screen (`MicrophoneCapture.retryNow`). iOS lets it try in the
  background for about half a minute. Until then Listen says that something else has the microphone, and the listen, its birds and its
  clock stay.
- **Tried on Sabih's iPhone the same day:** a timer rang while the phone was locked and listening; on opening Birdbrain afterwards it said
  "Listening", no longer "Problem". **Not known yet:** whether the microphone came back while the phone was still locked, or only on opening the app.
- **Tests:** `MicrophoneRetryTests`, `LocationBannerTests`. `-birdbrain.debugHeld YES` shows the row over made-up birds in debug builds.

## 225. The last known place filters until a new one arrives (iPhone)

Dec 30, 2026. Sabih asked whether location still weeds out false identifications overnight. It does: the filter worked out at Start stays for
the whole listen (his night held 3 birds back). One gap turned up in the code: a phone locked right after Start, before its first position,
got none (iOS gives a "while using" app no position in the background), and that listen ran unfiltered.

- **At Start the filter is worked out at once for the last known place,** the app's or iOS's own (`LocationService.lastKnown`), then again
  for the new position when it arrives, or when Birdbrain is back on screen.
- **At most a day old:** after a journey an old place would hold back the right birds and let the wrong ones through.
- **Only the filter uses it:** a sighting keeps a real position or none. A picked place still comes first, and with location switched off in
  Settings nothing is used.
- **Tests:** `LocationRefreshTests.theLastKnownPlaceStandsIn`.

## 226. "How sure is it?" in fewer taps (iPhone)

Dec 30, 2026. Sabih: "I have to go through a number of windows to get to this how sure it is page". Counted from the open app, in the code:

| From | Before | Now |
|---|---|---|
| Focus, the large card / an earlier bird | 1 / 2 | 1 / 2 |
| Tree, the card shown / another bird | 2 / 3, and a scroll | 1 / 2 |
| Last night | 3, and a scroll | 2 |
| Sightings | 3 | 2 |
| Map, a dot | 3 | 3 |
| Recordings | 4, and a scroll | 3 |

- **On the tree's card it stands beside "best 84%"** (Sabih's choice), under "Heard today at 7:41 AM"; only for a bird heard today.
- **Rows in Sightings, a recording and Last night have a "How sure?" button** (`HowSureButton`), in words: a bare picture was what confused in #224.
  In Sightings and a recording it stands
  under the confidence (Sabih's choice). The rest of the row opens what it did.
- **On a bird's page it is on the picture beside "Ask"**, for a bird heard before; "About this bird" stays first (#203). The row below stays,
  for a page with no picture.
- **A recording's bird opens its own sighting,** found by the window's time (`SightingStore.sighting(of:in:)`).
- **A bird not in the listen on show** is judged by its whole last listen, as from its page; it was its last sighting alone.
- **Tests:** `TreeOfVoicesTests.theCardsLines`, `HowSureFromARecordingTests`.

## 227. Continue with Google

Dec 30, 2026. Sabih: "is there a way to add google oauth to this app for sign in and log in?" In the web app and the iPhone app, beside email
and password, which stay.

- **The server does the whole exchange** (`server/src/google-sign-in.ts`): OpenID Connect's code flow with state, nonce and PKCE, asking for
  email, name and Google's account number only. Neither app loads anything from Google, so the strict CSP stands and the iPhone needs no SDK.
  Better Auth's own Google routes are not used: its HTTP handler is not mounted, and it sets cookies where we use tokens.
- **The app gets a one-time code, never a session, in its address.** It is good for two minutes, once, and only with the secret the app kept, so
  a code seen by another app, or a sign-in somebody else started, is worth nothing. Google's own tokens are not kept.
- **New people still wait for Sabih;** he is told as for any sign-up. An invite link works with Google too.
- **Someone who already has an account keeps it,** matched by the address, and gets a mail that Google was added. After that Google's account
  number is the key, so a changed address opens the same account.
- **Only addresses Google itself manages count:** gmail.com or a Google Workspace. For any other address on a Google account Google advises
  another check, so those people use a password.
- **An address signed up but never confirmed** loses the password, name and claimed invite that were set on it when its owner arrives through
  Google. Otherwise whoever typed the address first could open the account.
- **The admin still gets the emailed code.** Disabled and rejected accounts stay closed.
- **No password:** My account offers to set one by email ("Forgot password" works for these accounts too), and deleting the account asks for
  Google once more in the password's place.
- **Off until it is set up:** without `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET` the server says so (`/v1/auth/options`) and no button shows.
- **The Google project stays in "Testing"** (Dec 30). Google exempts apps that ask only for name and email from its test-user list and the 7-day
  expiry (support.google.com/cloud/answer/15549945). "Publish app" needs a home page and a privacy policy page on the site first.
- **Not tried yet:** a real sign-in with Google, on the web or on the iPhone; it needs Sabih's Google client.
- **Tests:** `server/test/google-sign-in.test.ts`, `tests/google-sign-in.test.ts`, two in `e2e/app.spec.ts`, `GoogleSignInTests` on the iPhone.

## 228. Privacy policy and support pages

Dec 30, 2026. Sabih wants the app on the App Store ("Start the pages"). Apple needs an address for each, and the policy inside the app.

- **`public/privacy.html` and `public/support.html`,** plain pages with `public/pages.css`, at
  `https://sabihs-birdbrain.vercel.app/privacy.html` and `/support.html`. They work without JavaScript and without the app, for Apple's
  reviewers and anyone deciding whether to install it. Their only script is the theme one from `index.html`, which the CSP already allows.
- **The policy is written from the code** (`what-we-store.ts`, the server's tables and logs), and `tests/public-pages.test.ts` checks its
  periods and names. Change it, and its date, whenever what is kept or sent changes.
- **It covers both apps** and says where they differ: the iPhone app sends no usage counts and uses Apple's maps.
- **Linked from** Settings › About and the sign-up page on the web, and from Settings › About and privacy and the sign-in sheet on the iPhone.

## 229. Ask: three questions a day, about your own birds, after a yes

Dec 30, 2026. Sabih: opening the app to everyone could use up the AI credits, "perhaps adding a limit to asks to 3 per day specific only to
the birds that they detect". Apple (5.1.2(i)) also wants a clear yes before anything goes to an AI company.

- **The server decides both rules.** `ASK_DAILY_PER_USER` is 3; `ASK_OWN_BIRDS_ONLY` checks the bird against the account's list (#139) under
  either model's name. A refused question uses nothing up and never reaches the AI. The admin has 20 a day and any bird.
- **A bird heard a moment ago** may not be on the server's list yet: on `not_your_bird` the app sends its list and asks once more.
- **The list comes from the phone,** so someone determined could send a made-up one. The three a day, the 200 a day for everyone and the monthly
  caps (#221) still bound the cost.
- **Permission first:** a card names the companies (from `/v1/ai-services`), what they get and what they don't. The yes is kept on the phone per
  account, with the companies it named; a new company asks again. The switch in Settings is off until that yes; turning it on shows the same card first (Sabih, the same day).
- **Older apps** have no permission card, but the server's limits hold for them too.
- **Tests:** `server/test/ask-own-birds.test.ts`, `tests/ask-rules.test.ts`, one in `e2e/app.spec.ts`, `AskRulesTests` on the iPhone.

## 230. Block or report

Dec 30, 2026. Apple (1.2) asks for both wherever people meet; here that is friends, who see each other's name and birds.

- **"Block or report"** sits under each friend and each invite. A block ends the friendship and invites and stops new ones both ways. The
  other person is not told: their invites still answer "Invite sent".
- **A report also blocks,** and mails Sabih both names, both addresses and one of three fixed reasons. If the mail fails the block stands and the
  person is told the report did not go. Closing an account is done on User management.
- **Only a friend or someone who sent you an invite** can be named, so ids cannot be probed. "Blocked" lists them with Unblock.
- **Tests:** `server/test/blocks.test.ts`, the My account test in `e2e/app.spec.ts`, `AskRulesTests` on the iPhone.

## 231. The iPhone app carries only BirdNET+ V3.0, and is for iPhone only

Dec 30, 2026. V2.4 is licensed for non-commercial use (CC BY-NC-SA 4.0), which is an avoidable question in a store; V3.0 is Apache 2.0.

- **Gone:** the two V2.4 models (66 MB), Google's LiteRT and the "Bird model" picker. Whoever had picked V2.4 gets V3.0.
- **Birds saved with V2.4 stay,** under V3.0's names as before (#193). The list of V2.4's names stays for the migration map's search.
- **iPhone only:** no layout was ever made or checked for the iPad, and Apple would want iPad screenshots. An iPad can still run the iPhone app.
- **The web app keeps both models** for now.

## 232. Sign in with Apple, on the iPhone

Dec 30, 2026. Apple (4.8) wants a sign-in that can hide the address wherever Google's is offered. Sabih wants Google in the iPhone app.

- **Apple's own sheet gives a one-time code;** the server swaps it at Apple, as with Google (#227), and the accounts follow the same rules: one with
  the same proven address is opened, anyone else gets a new one, and the admin still gets the emailed code.
- **Deleting the account ends the sign-in at Apple,** which Apple asks for. Its refresh token is kept for that alone. If Apple does not answer,
  the account is deleted all the same.
- **Off until it is set up:** without the three `APPLE_` values the server says so and no button shows. The button must be on before the app goes to
  review, because Google's is.
- **Hidden addresses** forward only mail from senders registered with Apple, so Birdbrain's mail address has to be added there.
- **On the web** there is no Apple button; those people can set a password by email.
- **Not tried yet:** a real Apple sign-in; it needs Sabih's key.
- **Tests:** `server/test/apple-sign-in.test.ts`, `GoogleSignInTests` on the iPhone.

## 233. A tap on a bird's picture makes it larger

Dec 30, 2026. Sabih tapped a bird's picture on the iPhone and landed on Creative Commons' website: "The reason they are tapping on the image of
the bird it to make it larger".

- **Why it happened:** in an iPhone list, a link in a row answers a tap anywhere in that row. The picture shared its row with its credit's links.
  Links that share a row with anything else now answer only on themselves (`.buttonStyle(.borderless)`), as Google Maps' already did (#182).
- **The picture opens on the whole screen,** first as it is, then in a sharper copy (1280 px, a size Wikimedia keeps ready). Pinch or double-tap to
  look closer on the iPhone, pinch on the web, "Close" to go back.
- **The credit is plain text** in both apps, also under the welcome photo. The large picture shows the licence's address too, because Creative
  Commons asks for the address or a link; the welcome photo's link moved to How it works.
- **Pictures on Listen, the map and lists** still open the bird's page, where the large picture is one tap away.
- **Tests:** `tests/photo-text.test.ts`, one in `e2e/app.spec.ts`, `WikiTests` on the iPhone.

## 234. The App Store's pictures

Dec 30, 2026. Sabih: "Make the screenshots".

- **Taken on Sabih's iPhone, over made-up birds** in Chicago: `-birdbrain.debugShot listen` (or sightings, map, bird, calendar, evidence, night, flyway),
  debug builds only (`ShotDemo.swift`). The birds live in memory; the phone's own birds, place and sign-in are neither read nor changed, the
  microphone stays off and the clock is hidden.
- **Two sets,** 1206 x 2622 and 1320 x 2868, JPEG without transparency, each a short headline over the screen. They are not in git.
- **Photos keep their credit:** the cardinal's is on both pictures that show it.
- **The bird calendar is not among them:** it had Barn Swallows in Chicago until mid-December (since improved, #235; still late for swallows there).

## 235. The bird calendar's dates: near a bird's own best week, and "Mostly gone by" (iPhone)

Dec 30, 2026. In Chicago the calendar (#217) said "Barn Swallow: stays until mid-December". (#233 and #234 are on other branches.)

- **Checked against** eBird's records in GBIF, 2015-2024, by BirdNET week, around eight cities: how often each bird is reported, set
  against the most reported bird of that week. "Really here" = at least a tenth of its own best weeks. For the birds below also
  BirdCast's dates for the Upper Midwest and Northeast (Cornell Lab, from twelve years of eBird:
  https://birdcast.org/?p=13372, ?p=13777, ?p=16882).
- **Both the rule and the model were at fault.** The model blurs the seasons, more in some places than others: in Chicago Barn Swallow
  scores 94% in early October and 64% in mid-November; in central Iowa it is sharp. The rule, "here from 25%", took in the
  whole blur, so arrivals were early too.
- **The rule now:** a bird is here while it scores at least 70% of its own best week, never under the tree's 25%. A dip that stays above
  60% of the best is a breeding bird gone quiet in July, not one that left. Which birds are listed has not changed (#217).
- **Why 70%:** 80% was better in Chicago but made central Iowa worse (arrivals 2.5 weeks out instead of 1.0). 70% is as good as the old
  rule in Iowa and better everywhere else. It was chosen on the first five places; the last three were only used to check it.
  Average distance from the real week, for birds with one stay, arriving / leaving:

  | Place | Before | Now |
  |---|---|---|
  | Chicago | 3.0 / 7.3 | 1.3 / 3.0 |
  | Central Iowa | 1.0 / 2.2 | 1.1 / 2.2 |
  | Ithaca | 2.2 / 5.4 | 1.0 / 2.6 |
  | Seattle | 2.8 / 5.0 | 0.9 / 2.5 |
  | Houston | 2.8 / 4.1 | 1.3 / 1.7 |
  | Denver (check) | 4.1 / 5.5 | 1.8 / 2.6 |
  | Atlanta (check) | 1.9 / 2.4 | 1.1 / 1.4 |
  | London (check, 17 birds) | 3.9 / 5.3 | 1.8 / 2.9 |

  Within two weeks, all eight: arriving 64% before, 90% now; leaving 34% before, 69% now.
- **Chicago, before and now** (first week here, first week gone; "real" is Cook County's eBird records; BirdCast: begin arriving, last depart):

  | Bird | Before | Now | Real | BirdCast |
  |---|---|---|---|---|
  | Barn Swallow | mid-Mar, mid-Dec | end of Mar, mid-Nov | mid-Apr, late Sep | Apr 5, Sep 16 |
  | Northern Rough-winged Swallow | mid-Mar, late Nov | end of Mar, end of Oct | mid-Apr, early Sep | Mar 31, Oct 24 |
  | Purple Martin | late Mar, mid-Oct | early Apr, late Sep | late Apr, mid-Sep | Mar 29, Sep 8 |
  | Chimney Swift | early Apr, late Nov | late Apr, end of Oct | end of Apr, end of Oct | Apr 19, Oct 25 |
  | Ruby-throated Hummingbird | mid-Apr, late Nov | end of Apr, end of Oct | early May, mid-Oct | Apr 27, Oct 5 |
  | Baltimore Oriole | early Apr, early Feb | end of Apr, mid-Oct | early May, mid-Sep | Apr 28, Sep 18 |
  | Eastern Kingbird | mid-Apr, late Oct | end of Apr, early Oct | early May, late Sep | Apr 25, Sep 12 |
  | Common Nighthawk | end of Apr, early Nov | early May, mid-Oct | mid-May, early Oct | May 5, Sep 25 |
  | Indigo Bunting | early Apr, late Dec | late Apr, early Nov | early May, mid-Oct | Apr 27, not given |
  | Northern House Wren | end of Mar, end of Dec | mid-Apr, mid-Nov | late Apr, end of Oct | not used |

- **What is left is the model:** in Chicago Barn Swallow is still about six weeks late, and no one line fixes that without spoiling other places. So
  the words changed: "Mostly gone by mid-November" instead of "Stays until", and the page says that leaving is harder to
  tell and some birds go a month or more before the date shown.
- **The migration map (#218)** uses the same dates ("Near you, mostly gone by …") and the same rule for "Expected near you".
- **The tree and the number of birds on the hill** kept the 25% line at first; they follow this rule since #236.
- **Tests:** `SeasonYearTests` (Chicago's Barn Swallow curve, dips, the real model for Chicago and Iowa), `FlywayTests` (words). Run on the
  Mac against the real model with a small package around these files; the whole app and its tests build for iPhone. Not seen on a phone.

## 236. The tree and "birds to expect" follow the calendar's rule (iPhone)

Dec 30, 2026, after Sabih's "Yes, fix those too". Both still counted a bird from a score of 25% (#216), so in November Chicago's tree could show a
Barn Swallow that had left weeks before.

- **One list for all:** `SeasonYear.locals` holds every bird that reaches 25% in some week, and the weeks it is here by #235's rule.
  The tree (`SeasonYear.expected`), the hill's number and "stay all year" read it, so they cannot disagree. The map uses the rule too,
  so "Near you all year" now means every week by it.
- **For every bird, not only the listed visitors:** checked against the same eBird counts as #235 (which birds were really reported each week,
  at least a tenth of their own best weeks and a hundredth of that week's commonest bird). Shares: of the birds expected, how many
  were reported / of the birds reported, how many were expected.

  | Place | Before | Now |
  |---|---|---|
  | Chicago | 50% / 99% | 59% / 99% |
  | Central Iowa | 81% / 94% | 92% / 83% |
  | Ithaca | 60% / 100% | 69% / 99% |
  | Seattle | 60% / 99% | 66% / 99% |
  | Houston | 57% / 98% | 66% / 96% |
  | Denver | 52% / 99% | 60% / 98% |
  | Atlanta | 70% / 98% | 79% / 96% |
  | London | 71% / 100% | 75% / 100% |

  In central Iowa it is a trade: fewer wrong birds, but it misses more real ones, most in October (93 expected, 118 reported; 136 before).
- **Numbers:** central Iowa 80 in late December (was 110; about 80 reported) and 184 in early May (was 214; 160 reported). Chicago 177 in late November
  (was 219; 95 reported): still too many, which is the model.
- **It takes the whole year to know,** so the tree asks for all 48 weeks, once per place, a week at a time so listening gets its turn. The
  location filter does not wait for it and is unchanged: a late swallow that is really heard still counts as a bird. The time it takes on an
  iPhone is not measured.
- **Not changed:** which birds the calendar lists (#217), so juncos, which winter in Chicago, leave the tree in summer but are not under
  "Leaving"; and "How sure is it?" (#220), which asks whether a bird could be here, from 25%.
- **Tests:** `TreeOfVoicesTests`, `SeasonYearTests` (Chicago: no swallow in November, no junco in July). 26 calendar, map and tree tests run on the Mac with
  the real model; two of the tree's drawing tests need the artwork and only build here. The whole app and its tests build for iPhone.

## 237. A switch for eBird, off in the iPhone app

Dec 30, 2026. Sabih wants to sell the iPhone app for about $1.50 and asks the Cornell Lab for permission to use eBird in it; until they agree it
stays off there. The name stays Sabih's Birdbrain.

- **Why:** eBird's API terms allow commercial use only with prior written permission. NatureServe Explorer is CC BY 4.0, which allows it with credit.
- **On the server:** `EBIRD_FOR` in `.env`: `web` (the default), `ios`, `web,ios`, or empty for none. A name it does not know stops the start.
  To turn eBird on in the iPhone app: `EBIRD_FOR=web,ios` and restart; no new version of the app.
- **Which app asks:** a browser sends the website's Origin with every call; the iPhone app sends none, in every version so far. So builds 5 and 6 on
  phones follow the switch too: "Check eBird" there answers that eBird can't be checked right now.
- **While it is off,** the iPhone's Ask uses Wikipedia and NatureServe; answers kept for 7 days are kept apart, so one written with eBird for the
  website never reaches the app.
- **In the app** (`EbirdSwitch` in `AskRules.swift`): `GET /v1/ai-services` now also says `ebird`; off until the server says on, asked again with every
  Ask and at most once a day from "How sure is it?" (approved members). Off means no "Reports nearby" card, no eBird in the texts, "Is it an
  endangered bird?" in place of the near-me suggestion, and no position sent with a question.
- **Still to decide** before charging: the website, which uses eBird and offers BirdNET V2.4 (non-commercial).
- **Apple's reviewer** should be told about the switch in the review notes: no hidden features (guideline 2.3.1).
- **Tests:** `server/test/ebird-switch.test.ts`, `AskRulesTests`, `AccountTests`.

## 238. Replayed sounds at normal volume again (iPhone)

Dec 30, 2026. Sabih: "when i replay the sounds of the birds I can barely hear anything? this is new".

- **Cause:** listening uses the sound session's `.measurement` mode (no speech processing). `setCategory(.playback)` without a mode keeps the
  mode that was set, so a sound played after a listen came out in measurement mode, far quieter. Until #219 Play refused after a listen
  ("Stop listening to play it."), so sounds were only ever played in a freshly opened app, in normal mode; #219 let it play, quietly.
- **Now:** stopping sets the session back with `mode: .default`, and `ClipPlayer.prepare` names the mode too. Saved sounds are unchanged (raw, #25).
- **Also:** after an alarm, listening may come back as `.playAndRecord` (#224); Play did not see that as listening and would have
  taken the microphone away. It now says "Stop listening to play it." there too.
- **Tests:** `JumpInSoundTests.playsAtNormalVolumeAfterListening`. Build 7.

## 239. The tree in plain words (iPhone)

Dec 31, 2026. Sabih, on "No voices yet. 81 expected." and "Downy Woodpecker. It would be new for you. Over 99% likely here this week.": "this is confusing".

- **Heading:** "No birds heard today" ("6 birds heard today"), with "81 kinds likely nearby" small under it.
- **Card of a bird not heard:** "Not heard today · Listen for it" over the name, then "Very likely nearby this week. New to your list."
  No percentage: it read as BirdNET's score for a bird it had heard.
- **Tests:** `TreeOfVoicesTests`. App Store picture 1 shows the old words and must be taken again.

## 240. An owl counts when it is heard twice (iPhone)

Dec 31, 2026. Sabih: "the overnight listening keeps confusing my comforter and bedsheets ruffling as owls".

- **What was saved:** three owls in 24 hours (Great Horned 81% and 80%, Long-eared 95%), each a lone 3 s window, in near silence (-67 and -80 dBFS).
- **Rule while listening, day and night:** an owl is shown, announced and saved only after a second match of the same owl, 3 s to 10 minutes after the
  first (`OwlCheck`); then the first is saved too. After ten quiet minutes it starts over. The same for owls under "Not usual here".
- **Not done:** telling rustle from hoots by the sound. One of the two clips had a steady low tone like a hoot, and there was no real owl to compare with.
- **The price:** an owl that calls once and never again is not saved. Rustling matched as the same owl twice in ten minutes still gets through.
- Recordings and imports are unchanged. On "Last night" a lone owl from before this is called a possible mistake, whatever its score.
- **Tests:** `OwlCheckTests`, `NightTests`.

## 241. "Show" answers, saved sounds play louder, "Last night" on time (iPhone)

Jan 1, 2027. Sabih: "the show button doesnt work. Plus playback on recordings is barely audible".

- **Show ("2 birds not usual here"):** a result card's photo fills its box and is cut to it, but SwiftUI cuts only the picture: a tall photo went on
  taking taps above and below the card. `BirdPicture` no longer takes taps itself; the card around it does.
- **Playback:** #238 put the sound mode right, but the files are raw and very faint (clips at -67 and -80 dBFS). `Loudness` makes what is played
  louder: low-cut, the loudest twentieth of a second brought to a good level, at most 36 dB, clicks rounded off. Files, exports and analysis are unchanged.
  Every Play button goes through `ClipPlayer`; a recording over 30 s says "Getting it ready…" first. A very quiet room now plays as hiss.
- **Found on the way:** Listen's night row still said "Tonight" at noon; it now looks at the clock each minute. The tree would have kept
  yesterday's birds past midnight while Listen stayed open; it now starts over then and when back on screen.
- Made-up demo screens in debug builds can no longer switch the microphone on.
- **Tests:** `LoudnessTests`, `showOpensTheBirdsNotUsualHere` (interface test).

## 242. A public contact address

Jan 1, 2027. Sabih chose birdbrain.alerts@gmail.com. It is on the support page (the App Store listing's support address points there) and in the
privacy policy, which also no longer calls Birdbrain free, since the iPhone app is to be sold.
The link to report problems on GitHub is gone from the support page: those reports are public and need an account.

## 243. The sharing switch says a copy is kept

Jan 1, 2027. Sabih asked what leaves people's devices before the App Store launch. With "Share my species list" off, the account's bird list is still
kept on the server (#139). The line under the switch now says so, in both apps. Help was wrong since #139: it said nothing is uploaded until
sharing is on, and that turning it off removes the list from the server. It now says what happens.

## 244. New accounts open once their email is confirmed

Jan 1, 2027. Sabih, before selling the app: "Yes, once confirmed". Until now every account waited for approval by hand (#77).

- **A confirmed email makes a member:** the emailed code, Google or Apple. `admit()` in `server/src/app.ts`, for accounts that are still
  waiting too, the next time they open the app or sign in. Rejected and disabled accounts stay out.
- **The admin gets a mail about each new member** (at most one every 10 minutes) and can still disable or delete them.
- **The way back:** `NEW_ACCOUNTS=approval` in the server's `.env` brings approval by hand back. The apps keep their "waiting" texts for it.
- **Guards, now that strangers can be members:** Ask keeps 3 questions a day each, 200 for everyone, and the monthly spending caps. Invites to
  addresses without an account are also limited to 50 a day for everyone together (`JOIN_INVITES_DAILY_GLOBAL`).
- The iPhone's welcome and What's new no longer say "Free", since the app will be sold.
- **Tests:** `server/test/open-accounts.test.ts`.

## 245. App Privacy answers for the App Store

Jan 1, 2027. Written from the code and Apple's definitions (developer.apple.com/app-store/app-privacy-details). `PrivacyInfo.xcprivacy` now also
lists Contacts (Apple counts the friends list as a social graph), Product Interaction (What's new cards seen, questions asked today) and Other
Diagnostic Data (the server's access log, not linked), so it matches the answers in App Store Connect. The privacy policy names the What's new
cards too. Change all three together when what is sent or kept changes.

## 246. Ask: 18 and over, and only Claude

Jan 1, 2027. Found while writing the age rating answers; Sabih: "Make the change".

- **Google's terms** for the Gemini API (aistudio.google.com/docs/terms, effective March 23, 2026) do not allow an app that is "likely to be
  accessed by individuals under the age of 18". A bird app rated 4+ likely is. Anthropic's pages do not ban it, but ask for safeguards for minors.
- **Claude only:** `AI_PROVIDER_ORDER` is `anthropic` by default, and the server leaves Gemini out of any order, the live `.env`'s too, unless
  `ALLOW_GEMINI=true`. When Claude fails, Ask says to try again later. The Gemini and Ollama code stays.
- **18 and over:** the permission card says so, and its button reads "I’m 18 or over. Allow". Everyone is asked again once (consent keys `v2`).
  Only the yes is kept, on the phone; no age is stored or sent. The rest of the app stays open to all ages.
- **Tests:** `tests/ask-rules.test.ts`, `AskRulesTests`, e2e Ask permission, `server/test/claude-only.test.ts`.

## 247. The web app is retired; the website is a small page for the iPhone app

Jan 1, 2027. Sabih: "deactivate the birdbrain webapp. I want to focus entirely on the ios app", and of people using it: "dont worry".

- **The site** is `site/` (home, password page) plus `public/privacy.html` and `support.html`, which the App Store listing and the app link
  to. `scripts/build-site.mjs` copies them to `dist-site/`; Vercel runs only that. The same address, so no link in the app changes.
- **Phones with the old app saved:** `site/sw.js` takes the place of its service worker, empties its cache and removes itself. Birds saved
  in those browsers are not deleted, but there is no longer a page that shows them.
- **Emails** point at the iPhone app. Password links still open the website (`home.js` passes them to `reset.html`).
- **Invites to people without an account:** there is no web sign-up to claim the link. When someone joins with the invited address, proven by
  its code, the invite waits on My account to accept or decline (`takeForAddress`). Nobody becomes a friend without a yes. Someone
  who joins with another address, or hides theirs with Apple, has to be invited again.
- **eBird** is off everywhere by default (`EBIRD_FOR` empty). PostHog and OpenStreetMap are no longer used, and the policy drops them.
- **Kept:** the web app's code and tests, and its Vercel settings in `docs/vercel.webapp.json`. To bring it back, copy those over `vercel.json`.
- **Tests:** `tests/site.test.ts`, `server/test/email-invites.test.ts`, `ebird-switch.test.ts`. Checked by hand in Chrome: the old app
  being replaced, both themes, a good, used and incomplete password link, with the site's own headers.

## 248. Settings and sign-in redesigned; Ask keeps its answers and counts right

Jan 1, 2027. Sabih: "reimagine the settings page and userflow plus same for the signin page and user flow. it doesn't look worthy of an app
on the ios app store", and of Ask: it said 3 left after one was used, and past questions were gone.

- **Sign-in** (`Account/SignIn.swift`), one thing per page: why an account, with Apple and Google first and email below; then email and
  password (Show / Hide); then the emailed code in six boxes that checks itself on the sixth digit; a new account ends on "You’re in".
  The birds are the tree's own drawings (`BirdsOnABranch`).
- **Settings** (`Settings/SettingsView.swift`, `SettingsPages.swift`): a card for the account, then one row per subject with what it is set
  to now; each opens a page. Light and dark is a three-way choice right there. "Storage and export" is now "Birds and recordings",
  "Detection" is "Identification", and the import also takes this app's own files.
- **Account** (`Account/AccountPage.swift`) is one page; "My account" is gone. Name and password have pages of their own; sign out asks first.
- **Questions left:** the sheet showed the daily rule until the first answer came back. It now asks `GET /v1/ask/left` when it opens. With an
  older server or no connection: what today's last answer said, else the rule.
- **Past questions** (`Account/AskHistory.swift`): on this phone only, a file per account, the newest 300. Shown again in the bird's Ask sheet
  and under Settings › Account › Past questions, where they can be cleared. They stay through a sign-out, unseen by another account, and
  go when the account is deleted. Questions from before this change were never kept. The privacy page says so.
- **One way to ask:** a recording's page opens the same sheet; its own question box (`AskBox`) is gone.
- **Tests:** `AskRulesTests`, `server/test/ask-own-birds.test.ts`. Pictures without an account: `-birdbrain.debugShot` with `signin`,
  `signup`, `code`, `done`, `settings`, `settings-out`, `account`, `layout`, `identification`, `data`, `questions` or `ask`.

## 249. BirdAmp is for the admin only (iPhone)

Jan 1, 2027. Sabih: "deactivate the birdamp layout for everyone except the admin". `ListenLayout.birdAmpAccess`. Anyone who had it chosen sees
the tree; no text in the app offers it to others. Tests: `ListenLayoutTests`.

## 250. Free download, 7 days of listening, then one purchase (iPhone)

Jan 1, 2027. Sabih asked for "sign in or continue with demo" with the days left, and chose this over paying up front. Apple's rule 2.2 keeps
demos out of the App Store, and 3.1.1 says how a trial is done: a free non-consumable named "7-day Trial" that says beforehand how long it
lasts, what stops and what it costs. So there are two products, `com.sabihusman.Birdbrain.trial7` (free) and `com.sabihusman.Birdbrain.full`
($1.99, $2.99 in Canada). `Purchase/TrialPass.swift` holds the rules and StoreKit 2 (Apple keeps the trial's date, so deleting the app
does not start it again); `TrialSheet.swift` is the page: free trial, days left (the first listen of each day), ended, bought.
- Only starting to listen waits for it (`ListenModel.mayListen`, so every button, the night and the widget). Saved birds, recordings, the map
  and the calendar stay open; a listen that is running when the trial ends carries on. Importing a sound file is not held back.
- An account does not replace the purchase: accounts are free.
- Free codes for people Sabih knows are Apple's offer codes, entered on Apple's own page ("Enter a code"). Home-made unlock codes are not
  allowed (3.1.1). Codes can be made only once the app is on sale and the purchase is approved.
- What someone owns is read with `Transaction.latest(for:)`, refunds left out: `currentEntitlements` stayed empty after a confirmed purchase
  in Apple's test store on iOS 27.
- Until both products exist in App Store Connect the page says the App Store can't be reached and nobody can start listening, so a build with
  this must not go out before them.
Tests: `TrialTests` (made-up store, and Apple's test store through `Birdbrain.storekit`). Pictures: `-birdbrain.debugShot trial-new|trial-days|trial-ended`.

## 251. Listen says less (web app and iPhone)

Jan 2, 2027. A tester: Listen has too much text that people won't understand. Two changes, the same in both apps.
- The card with the live views ("How BirdNET decides" on the iPhone, "See the sound" on the web) keeps only the pictures, the birds' colours and
  its ⓘ captions. Gone from it: the "Microphone › 48 kHz › …" line, the windows count, the model's time, the microphone's rate, the location
  filter's week, "Your minimum", "Results are guesses…" and "The steps in words ›". On the web those were the lit step chips (#57) and the
  "How BirdNET decides ›" link, which Focus showed too. The iPhone's "Start listening to see…" stays, only while the card has nothing to draw.
- The status line says "Only birds it’s fairly sure of" in place of "Only matches 60% or more" (#108). It carries no number, so it reads the same whatever
  the minimum is; the number stays in Settings (Detection on the web, Identification on the iPhone).
The steps in words stay on Help (Settings › How it works); the web app's are now `src/ui/pipeline-steps.ts`. The credit line under the card stays.
Tests: `status-line.test.ts`, `StatusLineTests`, and the e2e layout tests.
