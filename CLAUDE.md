# CLAUDE.md — notes for future sessions

Sabih’s Birdbrain is a mobile-first PWA that identifies bird sounds on-device
with BirdNET V2.4 running in TensorFlow.js inside a Web Worker. Audio never
leaves the phone. Front end on Vercel at `https://sabihs-birdbrain.vercel.app`
(base path `/`; verified live with the strict CSP on 2026-10-19; the former
GitHub Pages site was switched off the same day). Optional back end (`server/`) at
`https://bird-brain.duckdns.org`: accounts with an emailed login code, admin
approval, and member-only "Ask about this bird" answered by Gemini from the
Wikipedia summary.

**The web app is retired (DECISIONS.md #247); work goes into the iPhone app (`ios/`).** The website is now `site/` (home, password page, a
service worker that removes the old app) plus `public/privacy.html` and `support.html`, built by `scripts/build-site.mjs` into `dist-site/`.
The web app's code and tests stay but are not deployed; its old Vercel settings are `docs/vercel.webapp.json`. What is said below about the
web app on Vercel describes that code, not the live site.

## Architecture

```
Microphone ─► AudioWorklet (public/worklet/capture-processor.js, mono batches)
          ─► AudioEngine (src/audio/engine.ts): resample to 48 kHz, Windower (3 s, overlap)
          ─► AppController (src/app/controller.ts): orchestrates everything below
          ─► InferenceClient (src/model/worker-client.ts) ⇄ inference.worker.ts
                 worker: TF.js backend (webgl→wasm→cpu), MelSpecLayerSimple (our JS STFT),
                 acoustic Layers model, geo Graph model, occlusion analysis
          ─► rankScores / selectDetections (src/model/postprocess.ts)
          ─► IndexedDB (src/storage/db.ts: recordings, detections, wiki cache)
          ─► UI views (src/ui/views/*), canvas visualisations (src/ui/viz/*)
```

Key modules:

- `src/model/melspec-layer.ts` — re-implementation of BirdNET's custom Keras
  layer. The STFT is done in plain JS (`src/audio/fft.ts`, `stft.ts`) using the
  **real part** of the spectrum (what the official export does). Do not switch
  to magnitude: it degrades results (see DECISIONS.md #2).
- `src/model/inference.worker.ts` — all TF.js work. Message protocol in
  `src/model/protocol.ts`. Jobs are serialised; `cancel` is handled out of band.
- `src/app/controller.ts` — session state, persistence, wake lock, visibility,
  auto-save clips. Views subscribe to its events. (The "Try the sample clip" demo is gone, DECISIONS.md #117.)
  `prepareForAnalysis()` applies the low-cut to clips before inference.
  The model loads on demand (`ensureModel()`, DECISIONS.md #69): `init()` loads
  only the species list, plus the model when `src/app/first-visit.ts` says the
  phone asked for it before (cached, or the `birdbrain.model.v1` flag). A first
  visit shows the welcome layer (`src/ui/components/welcome.ts`, #65) and nothing
  downloads until an identifying action.
- `src/audio/engine.ts` — two worklet taps: raw (recording, viz, conditions)
  and analysis (through a 150 Hz `BiquadFilterNode` when `lowCut` is on).
  Saved audio is always raw. `src/audio/mic-constraints.ts` classifies
  `track.getSettings()` into the "Voice processing" status; `highpass.ts`,
  `conditions.ts`, `ring-buffer.ts` hold the filter, the indicator thresholds
  and the raw sample ring (see DECISIONS.md #24–26).
- Listen says little on purpose (DECISIONS.md #251): "See the sound" ("How BirdNET decides" on the iPhone) holds only the live views, and the status
  line has no number; the steps in words are `src/ui/pipeline-steps.ts`, shown on Help only.
- Listen layouts: Consolidated, Focus (first-run default) and, for members, BirdAmp. Bottom dock was switched off on
  Nov 21 (DECISIONS.md #130): `migrate()` in `src/app/settings.ts` turns a saved `dock` into Consolidated; the
  `listen-dock` bar that remains is Focus's Start bar.
- BirdNET+ V3.0 is the default for registered accounts (approved or pending; V2.4 when signed out or chosen; DECISIONS.md
  #133, #136): Settings › Detection › "Bird model" (`model-choice.ts`, `effectiveModel`/`isRegistered` in `src/app/access.ts`).
  Saved birds show under the running model's name through `src/species/names.ts` and `v24-names.json`
  (`scripts/prepare-names-v3.mts`); read stored names through `src/storage/db.ts`, never raw (`renamed()` also gives
  the running model's English name, #211). The server's Ask knows
  both lists (`addV3Labels`, `LABELS_V3_PATH`); `src/model/v3.ts`, `v3-runner.ts` (ONNX Runtime Web, worker only),
  `src/audio/resample-32k.ts`; `AppController.setModel()` restarts the worker (`InferenceClient.restart()`). Weights are
  not in git: `scripts/fetch-model-v3.sh`, then `scripts/server/publish-model.sh --version birdnet-v3.0`. Keep
  `ORT_VERSION` in `v3.ts` equal to the pinned `onnxruntime-web` (a test checks).
- "A bird is found" (DECISIONS.md #134, #137): `src/app/bird-alert.ts` (`NewBirdTracker`, `buzz()`) and
  `src/ui/components/bird-flash.ts`, wired in `src/ui/app.ts` on `window-result`; setting `birdAlert`. Android buzzes;
  iPhones cannot (no Vibration API, switch-tick workaround closed in iOS 26.5): do not re-add it. The flash sets plain
  styles and a Web Animations fade (no CSS variables or `color-mix()`, #137); Settings › Detection › "Show me" plays it.
  Auto-save uses the confidence threshold itself (`sanitize()` sets `autoSaveMinConfidence` to `threshold`, #137).
- The website follows the iPhone app where it can (DECISIONS.md #208 has the plan and what is done). Ask is a chat
  sheet opened from "Ask" on a bird's picture (`src/ui/components/ask-sheet.ts`: species page, Focus's large card);
  `ask-box.ts` remains on a recording's page. e2e without Playwright's Chromium: `PLAYWRIGHT_CHANNEL=chrome`.
- Sightings tab (DECISIONS.md #209): `#/sightings` (by day, delete-a-day) and `#/sightings/<id>` in
  `src/ui/views/sightings.ts`; the Species list (`#/species`) is its second view behind `sightingsSwitch`; the tab
  opens on the view used last. Day rules and words: `src/species/sighting-days.ts`; `deleteDay` / `deleteSighting`
  in `src/storage/db.ts`.
- Recordings by day (DECISIONS.md #210): `recordingsView` lists a card per recording under day headings
  (`groupByDayOf`, `dayHeading` / `confirmDeleteDay` from `sightings.ts`, words in `src/species/recording-text.ts`);
  Delete offers "keep the birds" (`deleteRecordingKeepBirds`); a tap on a spectrogram or clip picture plays from there.
- Listen follows the iPhone (DECISIONS.md #212): `LocationManager.recheck()` every 5 min and back on screen while
  listening (1 km or a new week changes the filter); the chime (`chime()` in `bird-alert.ts`, setting `birdSound`);
  the live spectrogram draws by `src/ui/viz/display-clock.ts`; no waveform outside BirdAmp; `holdingStill` in
  `listen.ts` keeps open visuals in place when a card arrives.
- 3D view on Listen (DECISIONS.md #213): `src/ui/viz3d/` (`scene3d.ts` ports the iPhone's `Scene3D.swift`,
  `renderer3d.ts` WebGL 1, `view.ts` `BirdField3D` with labels); in the confidence chart's place in Consolidated;
  `FrameMeter` puts the chart back on a slow phone. After changing `Scene3D.swift`, change `scene3d.ts` to match.
- Removing birds (DECISIONS.md #138): `removeSpecies` / `removeListenBirds` / `removeDetections` in `src/storage/db.ts`
  (a sighting with windows left is rebuilt, never orphaned), the species page's "Remove from my birds", and the
  recording Delete sheet (`src/ui/components/choice-sheet.ts`, words in `src/ui/remove-birds-text.ts`).
- Species page from Listen's "Not usual here" (DECISIONS.md #140): `#/species/<name>?from=not-usual` (`speciesChip`
  `notUsual`) adds `not-usual-card.ts`: why, and the first paragraph of Wikipedia's range section as written.
- Account bird list (DECISIONS.md #139): every member's devices each send their own set (bird + last day); the account's
  list is the union (`server/src/bird-list.ts`, `/v1/me/birds*`, `/v1/me/sharing`). App: `SpeciesSharer` in
  `src/species/sharing.ts`, `src/species/device.ts`, My account › Your devices (`devices-list.ts`). Sharing is the
  account's switch on the server; the old `/v1/me/species*` routes still serve older apps ("Earlier uploads").
- UX-audit tidy-up (DECISIONS.md #131): main pages open with `pageTitle()` (`src/ui/components/page-title.ts`; not
  Listen); the lit tab comes from `tabFor()` in `src/ui/router.ts`; the layout button
  (`src/ui/components/layout-bubble.ts`) reads "Layout: Focus" and opens a sheet appended to `<body>`; Settings has
  jump buttons (`jump-row.ts`, `SETTINGS_JUMPS`: keep it in step with the cards' `h2` text); on/off tick boxes are
  styled as switches in CSS only.
- BirdAmp Hybrid (`src/ui/birdamp/`, DECISIONS.md #110): a Listen layout for approved members
  (`effectiveLayout` in `src/app/access.ts` shows Focus to anyone else). `view.ts` builds the player, confidence and
  library windows and borrows Listen's canvases; `windows.ts` (order/state, `birdbrain.birdamp.v1`), `library.ts` (the "BirdAmp Playlist", Winamp look #111)
  (HEARD / TODAY / ALL BIRDS / NEAR YOU rows), `lcd.ts`, `icon.ts` (gold bolt). `src/ui/skin.ts` sets
  `html[data-skin="birdamp"]`, which skins the header and tab bar on Listen only. Pause is
  `AppController.pauseListening()` (mic released, session and clock kept; `startListening()` carries on).
- What's new (DECISIONS.md #112): `src/app/whats-new.ts` (the `WHATS_NEW` entries, the once-only rules and
  `WhatsNewService`: phone copy `birdbrain.whatsnew.v1` merged with the account's `/v1/me/whats-new`),
  `src/ui/components/whats-new.ts` (strip on Listen, swipe cards), `src/ui/views/whats-new.ts` (`#/whats-new`, the
  Settings row has a dot until opened). Add the next announcement as a new first entry; e2e pins the clock.
- Usage counts (DECISIONS.md #120): `src/app/usage-counts.ts` (own ~4 KB PostHog cookieless sender, fixed `SCHEMA`,
  route names only, `VITE_POSTHOG_KEY` / `VITE_POSTHOG_HOST`), `src/app/usage-wiring.ts` (controller events → counts),
  `src/ui/components/privacy-card.ts` (Settings › Privacy switch and "Never sent: …"). Never add a field that could
  carry audio, a position, a bird name, an email or a question. Admin › Usage (`#/admin/usage`,
  `src/ui/views/admin-usage.ts`, `src/ui/usage-labels.ts`, DECISIONS.md #121) reads them back through the server.
- `src/app/settings.ts` — localStorage settings; `src/app/location.ts` — GPS /
  manual / off and BirdNET week (`src/model/geo.ts`).
- Light / dark is the eclipse switch in the header (`src/ui/components/eclipse-toggle.ts`, DECISIONS.md #143): one
  position `p` (0 light, 1 dark) draws everything; a tap glides it over 1.8 s, a drag sets it. The theme attribute is
  swapped at `p = 0.5` under two veils (`.eclipse-veil-*`); `html[data-eclipse]` is set while it is between its ends.
  In e2e, tap it with `switchTheme(page)`, which waits for the eclipse to finish.
- `src/ui/app.ts` — shell, hash router (`src/ui/router.ts`), bottom tabs; the header has the account button
  (`src/ui/components/account-button.ts`) where the model pill was; the model status reads in Listen's Start card
  (`card-model-status`), the header pill is screen-reader only except in BirdAmp (DECISIONS.md #128); from 1024 px (`WIDE_SCREEN`) the same
  tabs move into the header and Consolidated uses two columns (`.listen-two`, `.listen-side`; DECISIONS.md #122).
- ⇅ Flip (`src/ui/flip.ts`, DECISIONS.md #126): while listening on a phone, turns the whole app 180°
  (`html[data-flipped]` rotates `.app`, safe areas swap) for pointing the phone's bottom at a bird; a 3 s bubble after
  Start points at it; back when listening stops. Elements appended to `<body>` (dialogs) do not turn.
  If iOS turns the screen sideways while listening, `src/ui/upright.ts` turns the app 90° back (`html[data-upright]`,
  DECISIONS.md #142; direction unverified on an iPhone).
- `src/species/colors.ts` — deterministic OKLCH species colours;
  `src/species/wiki.ts` — Wikipedia REST summary with IndexedDB cache;
  `src/species/wiki-sections.ts` — Description / Song / Habitat / Diet
  excerpts from the full article via TextExtracts (same request as the
  server, plus `origin=*`), cached in the same `wiki` store.
- Sighting card (`src/ui/views/recordings.ts`, `recordingDetailView`): title
  = top species, `src/ui/components/map-preview.ts` (non-interactive Leaflet
  preview, "Tap to explore") above `location-block.ts` (Plus Code folded under
  "More location details"), confidence as text (`src/ui/confidence-text.ts`),
  `about-bird.ts` (summary + sections, also used by the species page) and
  `ask-box.ts` for members. See DECISIONS.md #46.
- `src/export/` — CSV / GeoJSON.
- Map tab (`src/ui/views/map.ts`): map, then a Birds | Places switch
  (`mapCardsView` setting) and cards. Places are 1 km-diameter areas
  (`src/geo/areas.ts`, leader clustering, centres ≥ 1 km apart) named by
  OpenStreetMap's Nominatim reverse geocoder (`src/geo/geocode.ts`: 1.1 s serial
  queue, `geocode:` entries in the `wiki` store, 180 days, `VITE_GEOCODER_URL`),
  only while Places is open; Listen's status line also names the nearest town through it (position rounded to
  ~1 km, `src/app/status-line.ts`, #108). See DECISIONS.md #73 (Overpass, #72, is gone).
- Member-only, on-device: `src/app/access.ts` (gating from the cached
  session), `src/species/clips.ts` (one raw clip per species, replace-if-higher,
  10 s cap), `src/ui/components/{member-gate,species-id-card,clip-player}.ts`,
  `src/ui/views/species-history.ts` (list + `leaflet.heat` / pins map). DB
  version 2 adds the `clips` store. See DECISIONS.md #27–29.
- `src/api/client.ts` — bearer-token client for the API (`src/api/config.ts`
  holds the base URL from `VITE_API_BASE_URL`); `src/ui/views/account.ts`,
  `admin.ts`, `src/ui/components/ask-box.ts`, `location-block.ts`,
  `src/geo/pluscode.ts`, `src/audio/import-cap.ts`. `admin.ts` holds two
  admin-only pages: `#/admin/users` (User management: approve, send reset link,
  delete; the only entry is Settings › Account › "Manage users") and `#/admin`
  (Ask costs). See DECISIONS.md #61. Account pages (`src/ui/views/auth.ts`):
  `#/signin`, `#/signup` (code at sign-up, "Waiting for approval", #77),
  `#/forgot-password` and `#/reset-password?token=` (emailed one-use link,
  `server/src/password-reset.ts`, token hashed at rest, #78). My account
  (`#/account`, `accountView` in `src/ui/views/account.ts`, #79): password,
  sharing, friends with a "Share with <name>" switch each (`friendship.a_shares`
  / `b_shares`); the Settings card is a summary that links there. Invites to an
  address with no account (`server/src/email-invites.ts`, #80) mail a
  `#/signup?invite=` link; approval makes the two friends.

- Privacy policy and support (DECISIONS.md #228): `public/privacy.html`, `public/support.html`, `public/pages.css`; links in
  `src/ui/components/public-pages.ts` and the iPhone's `Settings/PublicPages.swift`. The App Store listing uses both addresses. Update the policy and
  its date whenever what is kept or sent changes.
- Ask's rules (DECISIONS.md #229): members ask 3 questions a day, only about birds on their account's list (`ownsBird` in
  `server/src/ask.ts`, `ASK_DAILY_PER_USER`, `ASK_OWN_BIRDS_ONLY`; the admin 20 a day, any bird), after a yes to the AI companies by name
  (`src/app/ask-consent.ts`, `src/ui/components/ask-common.ts`; iPhone `Account/AskRules.swift`). `not_your_bird` = send the list, try once more.
- Ask is 18 and over (DECISIONS.md #246): one tap on the permission card says both (`CONSENT_ALLOW`, `AskRules.allow`; consent keys are `v2`).
- Bird pictures (DECISIONS.md #233): a tap enlarges (`src/ui/components/photo-viewer.ts`, `src/ui/photo-text.ts`; iPhone `Species/PictureViewer.swift`); credits
  are plain text. iPhone: a `Link` sharing a list row needs `.buttonStyle(.borderless)`, or the whole row opens it.
- New accounts (DECISIONS.md #244): members once their email is confirmed (`admit()` in `server/src/app.ts`); `NEW_ACCOUNTS=approval` on the
  server brings approval by hand back, which is what the "Waiting for approval" texts are for. Server tests run with `approval` unless they say `open`.
- Block or report (DECISIONS.md #230): `server/src/blocks.ts`, `/v1/blocks`; `friends-panel.ts`; iPhone `Friends/BlockReport.swift`.
- Sign in with Apple (DECISIONS.md #232), iPhone only: `server/src/apple-sign-in.ts`, `/v1/auth/apple/finish`, `accountFor(provider, …)`,
  `APPLE_TEAM_ID` / `APPLE_KEY_ID` / `APPLE_PRIVATE_KEY`; without them no button. iPhone `Account/AppleSignIn.swift`, `Birdbrain.entitlements`.
- Continue with Google (DECISIONS.md #227): `src/api/google.ts` (the verifier this device keeps, whether the server offers it),
  `src/ui/components/google-button.ts`, `googleView` in `src/ui/views/auth.ts` (`#/google`). Nothing loads from Google in the app. An account
  without a password sees "Set a password" and confirms its deletion with Google (`GET /v1/me/sign-in`).

Back end (`server/`, TypeScript, Hono + Better Auth + `node:sqlite`):

- `src/app.ts` routes; `src/auth.ts` Better Auth options (bearer plugin,
  `status`/`role` user fields, admin via `ADMIN_EMAIL`); `src/login-codes.ts`
  the email second factor; `src/ask.ts` the Gemini pipeline and caps;
  `src/wiki-article.ts`, `src/natureserve.ts`, `src/ebird.ts` the three
  fetched, cached sources (`EBIRD_API_KEY` optional; DECISIONS #47);
  `/v1/nearby-reports` (#220) answers a count and a day from `ebird.ts`;
  `src/context-select.ts` (Wikipedia sections relevant to the question, the
  whole fenced source ~1,500 tokens), `src/answer-cache.ts` (same species +
  region + position + question → 7-day reuse), `src/pricing.ts` (list prices
  and thinking level per model, verified dates in the comment) and
  `src/ask-cost.ts` (per-day token/cost totals, `GET /v1/admin/ask-costs`;
  DECISIONS #48); `src/users.ts` admin SQL; `src/whats-new.ts` the What's new seen ids and pop-up switch per account (#112); `src/usage-stats.ts` Admin › Usage from PostHog's query API (`POSTHOG_PERSONAL_API_KEY`, `POSTHOG_PROJECT_ID`, `POSTHOG_APP_HOST`; fixed HogQL, 15 min cache, #121); `src/account-deletion.ts` the
  one-transaction account wipe (DECISIONS.md #50); `src/backup.ts`
  `VACUUM INTO` backups.
- eBird switch (DECISIONS.md #237): `EBIRD_FOR` (empty by default, #247; `ios` only with the Cornell Lab's permission) and `ebirdFor` in `src/app.ts`
  (no Origin = the iPhone app); iPhone `EbirdSwitch` in `Account/AskRules.swift`, read from `/v1/ai-services`.
- Google sign-in (DECISIONS.md #227): `src/google-sign-in.ts` (the whole OpenID Connect exchange, flows in memory), routes
  `/v1/auth/options`, `/v1/auth/google/{start,callback,finish}` and `accountForGoogle` in `src/app.ts`. `GOOGLE_CLIENT_ID` +
  `GOOGLE_CLIENT_SECRET`; without both it is off and the apps show no button. Tests: `test/google-sign-in.test.ts` (Google is faked).
- Migrations: `migrateAuth(db, config)` must run **before** `createAuth` or
  Better Auth logs a schema mismatch.
- Tests: `cd server && npm test` (Vitest, in-memory SQLite, `FakeMailer`).
- Image: `server/Dockerfile` (context = repo root, copies `labels.json`),
  built by `.github/workflows/server-image.yml` to
  `ghcr.io/sabihusman/birdbrain-api`; `server/compose.yml` is the hardened
  production compose file; `server/deploy/` holds the server install kit
  (`setup.sh` numbered steps with `--dry-run`, `rollback.sh`, `verify.sh`,
  Nginx site files, lego renew units, forced-command deploy user files; see
  `server/deploy/README.md`). Env variable names: `server/.env.example`.
  Default Gemini model: `gemini-3.8-flash` (`GEMINI_MODEL`).
- AI providers for `/v1/ask` (DECISIONS.md #49): `src/providers/ollama.ts`
  (Ollama Cloud, `POST https://ollama.com/api/chat`, plain `fetch` with an
  `AbortController` timeout), `src/providers/gemini.ts` (the existing wrapper
  behind the provider interface), `src/providers/index.ts` (the chain:
  `AI_PROVIDER_ORDER`, default `anthropic`; Gemini is left out unless `ALLOW_GEMINI=true`, by Google's under-18 rule, #246; fallback on any failure,
  empty or cut-off answer; one `[ask] provider=… fallback_from=…` line per
  request). `src/provider-usage.ts` keeps per-provider daily totals
  (`ask_provider_usage`) shown on the admin cost summary. The live `.env`
  sets `OLLAMA_MODEL` and `GEMINI_MODEL`; never hardcode model names.
  `GET /v1/ai-services` lists the configured services by company name (`PROVIDER_LABELS`); the app's
  privacy text and How it works name them from it (`src/api/ai-services.ts`, DECISIONS.md #90).
  `src/providers/anthropic.ts` (DECISIONS.md #91): Claude through `@anthropic-ai/sdk` (pinned),
  `ANTHROPIC_API_KEY` + `ANTHROPIC_MODEL` (no default) + `ANTHROPIC_TIMEOUT_MS`, name `anthropic` in
  `AI_PROVIDER_ORDER`; effort low, no SDK retry, refusal = fall back. List prices for the admin
  estimate in `src/pricing.ts` (`ANTHROPIC_PRICES`, verified date in the comment). Tests:
  `test/anthropic-provider.test.ts` (fake client, never the real API).
  Tests: `test/fake-ollama.ts`, `test/providers.test.ts`,
  `test/adversarial-ollama.test.ts`, `test/provider-usage.test.ts`.
  `docs/LIVE_HARDENING.md` is the checklist to run against the live server.
- Ask guardrails (DECISIONS.md #221): `neutralizeFence` / `neutralizeLabels` / `OUT_OF_SCOPE` in `src/ask.ts`, `src/hardening/filters.ts`
  on every answer, monthly caps in `src/gemini-cap.ts` (`createCapGuard`; Claude's spend in `createSpendStore`,
  `ANTHROPIC_MONTHLY_CAP_USD`). Tests: `test/ask-guardrails.test.ts`; live probes: `npm run harden` (costs a few cents).
- Server state (installed 2026-10-19 with `setup.sh` steps 1-8 on 95.216.159.93,
  which also hosts other projects that must never be touched; see
  `server/deploy/README.md`): `/opt/birdbrain/.env` sets `BIRDBRAIN_IMAGE_TAG=latest`,
  so every push to `main` that touches `server/` rebuilds the image and the CI
  deploy job redeploys it through the forced command; pin a `sha-<commit>` tag
  there to roll back. The Nginx vhost has **no** `http2` listen flag (nginx 1.24
  sets HTTP/2 per socket and the mba-vault catch-all already enables it; the
  flag only made `nginx -t` warn). `~birdbrain-deploy/.ssh` and its
  `authorized_keys` are root-owned. `server/deploy/verify.sh check` is the
  acceptance test: other sites unchanged, `/health` 200, 8010 loopback-only.

Folder map:

```
server/                       API (see above); server/deploy/ server-side install files
vercel.json                   Vercel headers (strict CSP) and build settings; .env.example front-end vars
models/birdnet-v2.4/          BirdNET TF.js weights (CC BY-NC-SA 4.0, ~78 MiB, 23 files) + SHA256SUMS.
                              NOT served by Vercel: scripts/server/publish-model.sh copies them to
                              /opt/birdbrain/models/ and Nginx serves them (DECISIONS.md #56).
public/models/birdnet-v2.4/   labels.json (precached for the offline list) + LICENSE.md
public/samples/               3 s sample clip from the BirdNET repo (e2e fake microphone only; not precached)
public/worklet/               AudioWorklet processor (plain JS, served as-is)
public/icons/, *.png          PWA icons (generated by scripts/make-icons.ts)
src/                          app code (TypeScript, no framework)
tests/                        Vitest unit tests (node environment, fake-indexeddb)
e2e/                          Playwright test (Chromium, iPhone viewport)
scripts/                      validate-model.ts (Node check of the model), make-icons.ts, screenshots.ts
                              (the model eval lives in server/scripts/eval-models.ts: `cd server && npm run eval`)
scripts/server/               update-planner.sh, backup-restore-test.sh (run by hand on the host, read-only; test.sh; docs/SERVER_RUNBOOK.md)
docs/                         BUILD_SPEC.md (original brief), SOURCES.md, screenshots/
ios/Birdbrain/                native iPhone app (Xcode 27, SwiftUI, com.sabihusman.Birdbrain; DECISIONS.md #146).
                              CI, Vercel and SonarCloud skip changes that only touch ios/.
                              Species colours (Species/SpeciesColor.swift) and BirdNET week (Model/BirdNETWeek.swift)
                              are ports checked against the web app: after changing src/species/colors.ts or
                              src/model/geo.ts, run `npx tsx scripts/export-ios-fixtures.mts` (DECISIONS.md #147).
                              Microphone: Audio/MicrophoneCapture.swift (AVAudioEngine, .measurement mode, background
                              audio) → MonoResampler (48 kHz mono) → Windower (3 s, 1.5 s hop); Listen/ (DECISIONS.md #148).
                              An alarm or a call never ends a listen: it waits, retries, and again when back on screen (#224).
                              The app carries only BirdNET+ V3.0 (#231): `bash ios/scripts/fetch-models.sh` before building (not in git); iPhone
                              only, no iPad. labels.json there is V2.4's names, for the migration map's search.
                              Location filter: Location/ (Core Location, ~1 km, a fix per Start and every 5 min, #199; the web app's
                              banner words), held-back birds under "Not usual here" (DECISIONS.md #150).
                              Listen runs BirdNET+ V3.0 (Model/BirdNETV3Classifier.swift: the web app's ONNX files
                              through ONNX Runtime 1.31.1 from Microsoft's NuGet package, ios/Packages/OnnxRuntime,
                              `bash ios/scripts/fetch-onnxruntime.sh` before building; DECISIONS.md #151).
                              Saving: Storage/ (SwiftData detections, sightings, auto-saved raw WAV windows; the web
                              app's sighting and clip rules), Sightings tab (DECISIONS.md #152).
                              Delete a day: trash button on each day's heading in Sightings and Recordings
                              (Storage/DeleteDay.swift, SightingStore.deleteDay; DECISIONS.md #168).
                              Bird found: Alerts/BirdAlert.swift (NewBirdTracker, vibration + chime as system sounds),
                              Settings tab with both switches (Settings/, UserDefaults; DECISIONS.md #153).
                              Species page: Species/SpeciesPage.swift, Wiki/ (ports of wiki.ts, wiki-sections.ts,
                              html-text.ts; cached in Caches/wiki; DECISIONS.md #154).
                              Map tab: Map/ (Apple Maps, Birds | Places; Areas.swift ports areas.ts, place names from
                              Apple's reverse geocoder on the rounded centre; DECISIONS.md #155).
                              Look: Theme/ (the two palettes as tokens, cards, EclipseSwitch ports eclipse-toggle.ts),
                              AppHeader on every screen; icon from `npx tsx scripts/make-ios-icon.mts`; screenshots:
                              BirdbrainUITests with TEST_RUNNER_SCREENSHOT_DIR (DECISIONS.md #156).
                              Recordings tab: Recordings/ (Importer, list, detail, delete keeping or removing birds),
                              Audio/FileImport.swift (planWindows, 60 s cap); one model for all: BirdModelHost (#157).
                              Web exports: Storage/WebImport.swift reads the CSV / GeoJSON (Settings › From the web
                              app), V2.4 names under V3.0's via v24-names.json, same id never twice (DECISIONS.md #158).
                              Accounts: Account/ (APIClient to bird-brain.duckdns.org with a bearer token in the Keychain,
                              sign-in with the emailed code, Ask about this bird with AskRegion = region.ts; #159).
                              Continue with Google: Account/GoogleSignIn.swift (iOS's own sign-in window on our server, back on
                              birdbrain://google; no Google SDK; button only when the server offers it; #227).
                              Friends: Friends/ (bird list sync per device, "Share my species list", invites, per-friend
                              switches, devices, "Spotted by" on species pages; ports sharing.ts / friends.ts; #160).
                              Sign-in: Account/SignIn.swift (a page per step); Settings: Settings/SettingsView.swift (rows) and SettingsPages.swift;
                              Ask's past questions: Account/AskHistory.swift (this phone only), questions left from /v1/ask/left (#248).
                              Account: Account/AccountPage.swift (name, password, past questions, sign out, delete with DELETE;
                              tests use FakeServer, never the real server; #161).
                              Admin: Admin/ (User management from Settings › Account › Manage users, Ask costs, Usage;
                              server tests live under ServerTests, serialized, FakeServer registered for the whole run; #163).
                              Live visuals: Viz/ (VizMath ports colormap.ts / autoscale.ts with vDSP; LiveVisuals keeps the
                              waveform, spectrogram, timeline; shown alone under "How BirdNET decides"; #164, #251).
                              3D view: Viz3D/ (Scene3D builds a web of glowing strips and lights from the spectrum and the
                              top birds' boxes, Renderer3D draws with Metal, shaders compiled from source; #165, #169, #170).
                              While the visuals are open Listen scrolls by the height a new bird card adds, so they hold still.
                              Layouts: Listen/ListenLayout.swift (Tree, the default; Focus; BirdAmp for the admin only, #249; Consolidated is off on the iPhone, #223; "Layout: …" button
                              and sheet, Settings), Listen/BirdAmpView.swift + BirdAmpParts.swift (Winamp windows, pause;
                              `-birdbrain.debugBirdAmp YES` in debug builds offers it without an account; DECISIONS.md #172).
                              Free trial and purchase: Purchase/ (7 days of listening, then one StoreKit purchase; `ListenModel.mayListen` asks it
                              before every listen; the two products must exist in App Store Connect; #250).
                              Tree layout: Listen/TreeOfVoices.swift (which birds are expected and where they sit),
                              TreeOfVoicesView.swift (the scene), BirdArt.swift (outlines and `Plumage.painted`, under
                              V3.0's scientific names); ListenModel.expected / prepareExpected (#216).
                              The year (from "Bird calendar" on the tree and Focus): Season/SeasonYear.swift (the location model over 48 weeks,
                              who arrives and leaves when) and SeasonPage.swift (#217).
                              Here = at least 70% of its own best week, the map too; "Mostly gone by" (`SeasonYear.present(of:)`, #235); the tree and "birds to expect" read the same year (#236).
                              Migration map: Season/FlywayMap.swift (the Americas' dots, `npx tsx scripts/export-ios-flyway.mts`),
                              FlywayScores.swift (V3.0's location model in batches, its own session), FlywayPage.swift (#218) and
                              FlywaySearch.swift (find a bird by V3.0's or V2.4's name; `-birdbrain.debugFlyway YES`; #222).
                              Last night: Night/ (SunTimes.swift: sunset to an hour after sunrise; ListenLog.swift: when the
                              phone listened, StreamClock, NightClips; NightStory.swift: words and the reel; NightPage.swift);
                              ListenModel.start(night:) is silent and stops itself; `-birdbrain.debugNight YES` = made-up night (#219).
                              Owls count while listening only when heard twice within 10 minutes: Listen/OwlCheck.swift (#240).
                              How sure is it?: Evidence/ (Evidence.swift: three witnesses, verdict in words, doubts;
                              SoundAlikes.swift: copycats and look-alikes, sourced; EvidencePage.swift); eBird on a tap through
                              the server's /v1/nearby-reports; `-birdbrain.debugEvidence YES` (#220).
                              Reached in one tap from a bird's card, row or picture (HowSureButton, AskPill; #226).
                              ● Record / ● REC: ListenModel.toggleRecording (raw, 10 min cap, source "mic"); such a
                              recording is analysed when opened (Importer.analyseRecording, RecordingRecord.analyzedAt; #173).
                              ⇅ Flip: Listen/Flip.swift turns the window's root view 180° while listening; ContentView swaps
                              the safe areas by hand (#174).
                              Portrait only while listening: Listen/PortraitLock.swift (the app delegate; #215).
                              Ask on a result card's photo: Account/AskSheet.swift (the species page's members-only Ask as a
                              chat sheet with questions to tap; `-birdbrain.debugAskDemo YES` = sample answers; #175).
                              Welcome: Listen/Welcome.swift (first visit only: not signed in, nothing saved, Start identifying
                              not tapped; `-birdbrain.debugWelcome YES` shows it; #176).
                              Settings (#177): AppSettings holds model, threshold, overlap, non-birds, low-cut, auto-save;
                              Storage/WebExport.swift writes the web app's CSV / GeoJSON; SightingStore.deleteAll.
                              Why this ID: Model/Occlusion.swift (ports occlusion.ts, why-overlay.ts, why-text.ts; tests
                              against occlusion.json) and Recordings/WhyThisID.swift (runner, picture, card; #178); drawn on the
                              whole recording's spectrogram too (WhyOverlay, #200) and on a member's species clip (#201).
                              Remove from my birds: SightingStore.removeSpecies, Storage/RemoveBirds.swift (#179).
                              Not usual here: Species/NotUsualCard.swift, pushed as NotUsualBird from Listen (#180).
                              Sounds below your minimum on Listen: Listen/LowSounds.swift (#202).
                              Sighting history (members): Species/SpeciesHistory.swift, list + pins/heat map;
                              `-birdbrain.debugMember YES` unlocks it in debug builds (#181).
                              Plus Codes: Location/PlusCode.swift (Open Location Code encoder, LocationDetails; #182).
                              What's new: WhatsNew/ (the iPhone's own "ios-" entries, the web app's once-only rules,
                              strip on Listen, cards, Settings page); `-birdbrain.debugWhatsNew YES` resets it (#183).
                              Status line + town on Listen: Location/StatusLine.swift (web status-line.ts, Apple's reverse
                              geocoder on the ~1 km cell; #184).
                              Conditions while listening: Audio/Conditions.swift (web conditions.ts; Good / Windy / Too
                              quiet each second of raw sound), ListenModel.conditions, the panel's line (#185).
                              Species: a Sightings | Species switch in the Sightings tab; Species/SpeciesList.swift (web
                              search, list-scope, local list) and SpeciesBrowser.swift (#186).
                              Account banner (signed out) and share switch there: Friends/ShareBirds.swift (#205).
                              ✓ there opens the bird's page at its ID card: SpeciesCardLink, SpeciesPage(toCard:) (#207).
                              Species clips (members): Species/SpeciesClips.swift (web clips.ts rules, SpeciesClipRecord, one
                              WAV per bird in Application Support/Clips), Audio/LiveRing.swift, SpeciesIDCard.swift (#187);
                              its picture shares PlaybackLine and tap-to-jump with a recording's (#206).
                              Recording spectrogram: Recordings/RecordingSpectrogram.swift (strips per window, seek; #188).
                              Help: Settings/HelpView.swift ("How it works", the web app's Help made true for the iPhone; #189).
                              Picked place: Location/PlacePicker.swift (Apple Maps town search), LocationService.picked is the
                              filter's place when location is off; sightings never get it (#190).
                              Bird names: Storage/BirdNames.swift saves every bird under V3.0's name, renames V2.4-named
                              records once on launch (#193).
                              About this bird: Species/AboutBird.swift, on the species page (first, Ask on its picture, #203)
                              and a recording's page (#194).
                              Delete a recording with the rest of that listen's birds: SightingStore.removeListenBirds (#195).
                              Export WAV: Recordings/RecordingExport.swift (share sheet, the web app's file name; #196).
                              Re-analyse: Importer.analyse saves only after every window, in place of the old birds
                              (SightingStore.clearBirds; #197).
                              Clip on Listen's cards (members): Listen/ListenClip.swift, plays once listening stops (#198).
                              Location during a long listen: Location/LocationRefresh.swift (every 5 min and back on screen;
                              filter again after 1 km or a new BirdNET week; #199).
                              Widget: BirdbrainWidget/ (Home Screen, Lock Screen and Control Center "Listen", all opening
                              birdbrain://listen; ContentView's WidgetLink starts listening; embedded by Xcode's phase; #192).
                              Simulator: `-birdbrain.fakeMic <wav>` (debug builds) plays a file as the microphone (#169).
                              App Store pictures: `-birdbrain.debugShot <screen>` (ShotDemo.swift, debug builds): made-up birds in memory (#234).
                              TestFlight: `bash ios/scripts/upload-testflight.sh`; PrivacyInfo.xcprivacy (update it when what is sent changes); raise
                              CURRENT_PROJECT_VERSION in app and widget for every upload; builds expire after 90 days (#214).
```

## Run, test, deploy

```
npm install
npm run dev          # http://localhost:5173/
npm run typecheck    # tsconfig.json (DOM) + tsconfig.worker.json (WebWorker lib)
npm run lint
npm test             # vitest
npm run build        # typecheck + vite build → dist/ (includes sw.js)
npm run preview      # serve dist/ at http://localhost:4173/
npm run test:e2e     # playwright (starts preview itself); needs Chromium installed
npx tsx scripts/validate-model.ts <modelDir> real <file.wav> [windows]   # Node sanity check
cd server && npm run eval -- --dry-run   # plan only; with GEMINI_API_KEY set it runs (refuses above $0.10)
```

Deploy: Vercel builds from the repo with base `/` (Sabih connected it); the
GitHub Pages workflow is gone (Pages switched off 2026-10-19). `VITE_BASE_PATH`
remains as a generic override for serving under a sub-path. `ci.yml` runs lint, typecheck, unit tests,
build and the e2e test on every push. `server-image.yml` tests the API, pushes
the image to GHCR, and on `main` triggers the server's forced-command deploy
over SSH (secrets `DEPLOY_SSH_KEY`, `DEPLOY_KNOWN_HOSTS`). The CSP in
`vercel.json` lists the API host; `scripts/csp-check.mts` serves the build with
those headers and fails on any violation.

## Key decisions and known issues

See DECISIONS.md for the full list. The ones that bite:

- WebGL in a Worker on Safari: TF.js refuses `OffscreenCanvas` when
  `IS_SAFARI` is true; the worker overrides that flag and disables the fence
  API. If iOS still fails, the WASM backend takes over automatically (slower,
  ~1-3 s per window on recent iPhones is the expectation, unverified).
- Windows that arrive while inference is busy are skipped (counted in the UI),
  so slow devices degrade gracefully.
- Live listening applies the location filter; a bird matched above the minimum but
  "not usual here" is counted on Listen and can be kept as a sound-only sighting
  (`src/species/sound-only.ts`, `keepNotUsual`, DECISIONS.md #93).
- iOS stops web audio in the background and may clear site storage; the app
  keeps the screen awake with the Wake Lock API while listening and says so.
- The occlusion "Why this ID" is 25–97 model passes; keep it on saved
  recordings only.
- The three TF.js WASM binaries are precached (~1.2 MB); model shards are
  runtime-cached on first use (cache `birdnet-models-v2.4`), and come from
  `https://bird-brain.duckdns.org/models/birdnet-v2.4/`, not from Vercel
  (`src/model/model-source.ts`, `VITE_MODEL_BASE_URL`). `npm run dev` and
  `npm run preview` serve the repository's `models/` folder themselves
  (`scripts/serve-models.mts`); a local `npm run build` for a preview needs
  `VITE_MODEL_BASE_URL=/models/birdnet-v2.4/`, which is what CI uses.
- Playwright here runs Chromium only; iOS behaviour must be tested on a device.
- Chrome on iPhone (seen on Sabih's phone, Oct 28) lets the fixed bottom tab bar scroll with the page, so it
  floats mid-screen; Safari is fine. A Chrome iOS bug (reported in WebKit bug 297779, comment 41, iOS 26.6.1 /
  Chrome 154), not the app's CSS. Left alone on Nov 1; on Nov 7 Chrome also scrolled past the page into blank space,
  so the document no longer scrolls at all: `.app-scroll` (between header and tab bar, `src/ui/app.ts`) does, in every
  browser (DECISIONS.md #118). Overflow checks in e2e must measure `.app-scroll` too.
- `el()` sets styles through `style.cssText` (CSSOM), never the `style`
  attribute, because the CSP has no `'unsafe-inline'`. Keep it that way.
- Changing the API domain later: `VITE_API_BASE_URL` (or the default in
  `src/api/config.ts`), the `connect-src` in `vercel.json`, and on the server
  `ALLOWED_ORIGINS`, `BETTER_AUTH_URL`, `MAIL_FROM`.

## V2 plan: native iOS app

- Swift/SwiftUI app with AVAudioEngine capture and Core ML / TensorFlow Lite
  for BirdNET (the official TFLite FP16/INT8 models exist), running in the
  background with the `audio` background mode, which the web app cannot do.
- Keep the same data model (recordings, detections, species) and import the
  PWA's CSV/GeoJSON exports.
- Use the Neural Engine via Core ML for ~10x faster inference and lower
  battery use; MapKit instead of Leaflet; Wikipedia summaries via the same
  REST endpoint.
- Share the species-colour function and week formula so colours and seasonal
  filtering match the web app.
