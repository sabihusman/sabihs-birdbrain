import type { AppController, Notice } from '../app/controller';
import { el, clear } from './dom';
import { hrefFor, noteInAppNavigation, parseHash, SIGHTINGS_VIEW_KEY, sightingsViewOf, tabFor, type Route } from './router';
import { listenView } from './views/listen';
import { recordingsView, recordingDetailView } from './views/recordings';
import { speciesListView, speciesDetailView } from './views/species';
import { sightingDetailView, sightingsListView } from './views/sightings';
import { speciesHistoryView } from './views/species-history';
import { mapView } from './views/map';
import { settingsView } from './views/settings';
import { helpView } from './views/help';
import { whatsNewView } from './views/whats-new';
import { usageView } from './views/admin-usage';
import { effectiveLayout } from '../app/access';
import { setFlipped } from './flip';
import { appTurn, watchUpright } from './upright';
import { accountButton } from './components/account-button';
import { UsageCounts, usageConfig } from '../app/usage-counts';
import { audienceFor, pageOf, wireUsageCounts } from '../app/usage-wiring';
import { WhatsNewService } from '../app/whats-new';
import { adminView, userManagementView } from './views/admin';
import { forgotPasswordView, googleView, resetPasswordView, signInView, signUpView } from './views/auth';
import { accountView } from './views/account';
import type { ApiClient } from '../api/client';
import { FriendsCache } from '../species/friends';
import { SpeciesSharer } from '../species/sharing';
import { applyTheme, currentTheme, storedChoice, storeTheme, systemTheme } from '../theme/theme';
import { eclipseToggle } from './components/eclipse-toggle';
import { listenStatus } from './status';
import { onShellSkin, shellSkin } from './skin';
import { buzz, chime, NewBirdTracker } from '../app/bird-alert';
import { flashForBird } from './components/bird-flash';
import { speciesColor } from '../species/colors';

export interface View {
  el: HTMLElement;
  dispose?: () => void;
}

export interface ViewContext {
  controller: AppController;
  api: ApiClient;
  notify: (n: Notice) => void;
  /** Uploads my species-only list while sharing is on (DECISIONS.md #44). */
  sharing: SpeciesSharer;
  /** Friends' shared lists for the Species tab. */
  friends: FriendsCache;
  /** What's new: what was shown, and the pop-up switch (DECISIONS.md #112). */
  whatsNew: WhatsNewService;
  /** Anonymous usage counts, Settings › Privacy (DECISIONS.md #120). */
  usage: UsageCounts;
}

const ICONS: Record<string, string> = {
  listen: '<svg viewBox="0 0 24 24"><rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/></svg>',
  recordings: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="3"/></svg>',
  sightings: '<svg viewBox="0 0 24 24"><circle cx="7" cy="15.5" r="3.5"/><circle cx="17" cy="15.5" r="3.5"/><path d="M3.5 15.5 6 6h3l1.5 6M20.5 15.5 18 6h-3l-1.5 6M10.5 12h3"/></svg>',
  species: '<svg viewBox="0 0 24 24"><path d="M4 20c2-8 8-13 16-14-1 8-6 14-14 14H4zM4 20l6-6"/></svg>',
  map: '<svg viewBox="0 0 24 24"><path d="M3 6l6-2 6 2 6-2v14l-6 2-6-2-6 2zM9 4v14M15 6v14"/></svg>',
  settings: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/></svg>',
};

/** Where the tabs move into the header; the same width as the two-column Listen in styles.css. */
export const WIDE_SCREEN = '(min-width: 1024px)';

const TABS: Array<{ route: Route; label: string; icon: string }> = [
  { route: { name: 'listen' }, label: 'Listen', icon: 'listen' },
  { route: { name: 'recordings' }, label: 'Recordings', icon: 'recordings' },
  // Sightings holds the Species list too, behind a switch (DECISIONS.md #209).
  { route: { name: 'sightings' }, label: 'Sightings', icon: 'sightings' },
  { route: { name: 'map' }, label: 'Map', icon: 'map' },
  { route: { name: 'settings' }, label: 'Settings', icon: 'settings' },
];

let updateBannerHost: { mount: (node: HTMLElement) => void; listening: () => boolean } | null = null;
let pendingUpdate: (() => Promise<void>) | null = null;

/**
 * "New version available — tap to update" banner. The reload happens only on
 * the tap, and never while listening: the banner then asks to stop first and
 * stays until the session ends.
 */
export function showUpdateBanner(apply: () => Promise<void>): void {
  pendingUpdate = apply;
  if (!updateBannerHost) return;
  const text = el('span', null, 'New version available — tap to update');
  const btn = el('button', { class: 'update-banner', type: 'button', 'data-testid': 'update-banner', 'aria-live': 'polite' }, text);
  btn.addEventListener('click', () => {
    if (updateBannerHost?.listening()) {
      text.textContent = 'New version ready. Stop listening first, then tap to update.';
      return;
    }
    text.textContent = 'Updating…';
    btn.disabled = true;
    void pendingUpdate?.();
  });
  updateBannerHost.mount(btn);
}

export function mountApp(root: HTMLElement, controller: AppController, api: ApiClient): void {
  // The text sits in its own span so a long status ends in "…" on a narrow phone instead of running under the title.
  const pillText = el('span', { class: 'model-pill-text' }, 'Loading model…');
  const modelPill = el('span', { class: 'model-pill', 'data-testid': 'model-status', role: 'status' }, pillText);
  // The account button sits where the pill was (DECISIONS.md #128); the pill stays for screen readers and is shown
  // only in BirdAmp's skin (its LIVE / PAUSED / READY light). The Start card on Listen shows the model status.
  const account = accountButton();
  account.render(api.user);
  api.on('change', (u) => account.render(u));
  // Light / dark: the eclipse switch (DECISIONS.md #143). The theme itself changes half-way, under its veils.
  const themeSwitch = eclipseToggle({
    theme: currentTheme(),
    onTheme: (t) => applyTheme(t),
    onChoose: (t) => {
      storeTheme(t);
    },
    turn: appTurn,
  });
  const header = el('header', { class: 'app-header' }, el('img', { class: 'app-logo', src: `${controller.baseUrl}icons/icon-192.png`, alt: '' }), el('h1', null, 'Sabih’s Birdbrain'), modelPill, account.el, themeSwitch.el);
  header.prepend(themeSwitch.headerVeil);
  // Until the person chooses, the app follows the phone's light/dark setting, also when it changes (DECISIONS.md #145).
  const systemLight = typeof matchMedia === 'function' ? matchMedia('(prefers-color-scheme: light)') : null;
  systemLight?.addEventListener?.('change', () => {
    if (storedChoice() === null) themeSwitch.follow(systemTheme());
  });
  const notices = el('div', { class: 'notices', 'aria-live': 'polite' });
  const main = el('main', { class: 'view' });
  const tabs = el('nav', { class: 'tabs', 'aria-label': 'Main' });
  const tabLinks = new Map<string, HTMLAnchorElement>();
  for (const t of TABS) {
    const a = el('a', { href: hrefFor(t.route), 'aria-label': t.label });
    a.innerHTML = ICONS[t.icon];
    a.appendChild(el('span', null, t.label));
    tabLinks.set(t.route.name, a);
    tabs.appendChild(a);
  }
  // The page itself never scrolls: this area between the header and the tab bar does (DECISIONS.md #118). Chrome on
  // iPhone otherwise scrolled past the end of the page into blank space and drew the "fixed" tab bar mid-screen.
  const scroller = el('div', { class: 'app-scroll', 'data-testid': 'app-scroll' }, notices, main);
  const shell = el('div', { class: 'app' }, header, scroller, tabs, themeSwitch.pageVeil);
  root.replaceChildren(shell);
  // On a wide screen the tabs sit in the header, between the title and the status pill (Sabih's 1-B, DECISIONS.md
  // #122); on a phone they are the bar at the bottom. The same links move, so their listeners and state stay.
  const wide = typeof matchMedia === 'function' ? matchMedia(WIDE_SCREEN) : null;
  const placeTabs = () => {
    const top = !!wide?.matches;
    if (top && tabs.parentElement !== header) header.insertBefore(tabs, modelPill);
    else if (!top && tabs.parentElement !== shell) shell.appendChild(tabs);
    tabs.classList.toggle('tabs-top', top);
  };
  placeTabs();
  wide?.addEventListener?.('change', () => {
    placeTabs();
    // A computer is not pointed at birds: no ⇅ Flip from 1024 px (DECISIONS.md #126).
    if (wide.matches) setFlipped(false);
  });
  // ⇅ Flip lasts while listening (a BirdAmp pause included) and turns back when listening stops.
  // While listening, a phone that iOS turned sideways turns itself back upright (or upside down when flipped; #142).
  let listeningNow = false;
  const upright = watchUpright(() => listeningNow);
  controller.on('stats', (st) => {
    if (!st.listening && !st.paused) setFlipped(false);
    const now = st.listening || st.paused;
    if (now !== listeningNow) {
      listeningNow = now;
      upright.update();
    }
  });
  // A bird is found (DECISIONS.md #134): a flash in its colour on every phone, a short buzz on Android. Once per bird
  // per listening session, and again after 30 s without it. A new session (not a carry-on after BirdAmp's pause) starts
  // over.
  const birds = new NewBirdTracker();
  let wasActive = false;
  controller.on('stats', (st) => {
    const active = st.listening || st.paused;
    if (active && !wasActive) birds.reset();
    wasActive = active;
  });
  controller.on('window-result', (r) => {
    const keys = r.detections.map((d) => controller.speciesByIndex(d.index)?.scientific).filter((k): k is string => !!k);
    const found = birds.check(keys, r.time);
    if (found.length === 0) return;
    const s = controller.settings.get();
    // The chime has its own switch, as on the iPhone (DECISIONS.md #212); it plays on the context listening runs.
    if (s.birdSound) chime(controller.engine.audioContext as never);
    if (!s.birdAlert) return;
    flashForBird(speciesColor(found[0]).css);
    buzz();
  });

  const notify = (n: Notice) => {
    const node = el('div', { class: `notice ${n.kind}`, role: n.kind === 'error' ? 'alert' : 'status' }, n.text);
    notices.appendChild(node);
    setTimeout(() => node.remove(), n.kind === 'error' ? 12000 : 6000);
  };
  controller.on('notice', notify);
  // Status pill (DESIGN_GUIDE.md §5): text always present, dot colour by tone.
  const renderPill = () => {
    const st = listenStatus(controller);
    const model = controller.inference.getStatus();
    // BirdAmp's header light says LIVE, PAUSED or READY (DECISIONS.md #110).
    const amp = shellSkin() === 'birdamp' ? (st.status === 'listening' ? 'Live' : controller.paused || st.status === 'paused' ? 'Paused' : st.status === 'ready' || st.status === 'offline' || st.status === 'idle' ? 'Ready' : null) : null;
    pillText.textContent = amp ?? (st.status === 'ready' && model.backend ? `${st.pill} · ${model.backend}` : st.pill);
    modelPill.dataset.amp = amp ? amp.toLowerCase() : '';
    modelPill.title = pillText.textContent;
    modelPill.className = `model-pill ${st.status} tone-${st.tone}${amp ? '' : ' sr-only'}`;
  };
  controller.on('model', renderPill);
  controller.on('engine', renderPill);
  controller.on('notice', renderPill);
  controller.on('stats', renderPill);
  onShellSkin(renderPill);
  window.addEventListener('online', renderPill);
  window.addEventListener('offline', renderPill);
  renderPill();

  updateBannerHost = {
    mount: (node) => {
      notices.querySelector('[data-testid="update-banner"]')?.remove();
      notices.prepend(node);
    },
    listening: () => controller.listening,
  };
  if (pendingUpdate) showUpdateBanner(pendingUpdate);

  const usage = new UsageCounts(usageConfig(import.meta.env as { VITE_POSTHOG_KEY?: string; VITE_POSTHOG_HOST?: string }), {
    enabled: () => controller.settings.get().usageCounts,
    audience: () => audienceFor(api.user),
  });
  wireUsageCounts(controller, usage, () => effectiveLayout(controller.settings.get().listenLayout, api.user));
  const ctx: ViewContext = { controller, api, notify, sharing: new SpeciesSharer(api, controller), friends: new FriendsCache(api), whatsNew: new WhatsNewService(api), usage };
  let current: View | null = null;

  const render = () => {
    const route = parseHash(location.hash);
    current?.dispose?.();
    clear(main);
    for (const [name, a] of tabLinks) a.classList.toggle('active', name === tabFor(route));
    // The Sightings tab opens on the view used last: Sightings or Species (DECISIONS.md #209).
    if (route.name === 'sightings' || route.name === 'species') {
      try {
        localStorage.setItem(SIGHTINGS_VIEW_KEY, route.name);
      } catch {
        /* private mode: the tab opens on Sightings */
      }
    }
    let lastView: string | null = null;
    try {
      lastView = localStorage.getItem(SIGHTINGS_VIEW_KEY);
    } catch {
      /* as above */
    }
    tabLinks.get('sightings')?.setAttribute('href', hrefFor({ name: sightingsViewOf(lastView) }));
    switch (route.name) {
      case 'listen':
        current = listenView(ctx);
        break;
      case 'recordings':
        current = recordingsView(ctx);
        break;
      case 'recording':
        current = recordingDetailView(ctx, route.id);
        break;
      case 'sightings':
        current = sightingsListView(ctx);
        break;
      case 'sighting':
        current = sightingDetailView(ctx, route.id);
        break;
      case 'species':
        current = speciesListView(ctx);
        break;
      case 'species-detail':
        current = speciesDetailView(ctx, route.scientific, { notUsual: route.from === 'not-usual' });
        break;
      case 'species-history':
        current = speciesHistoryView(ctx, route.scientific);
        break;
      case 'map':
        current = mapView(ctx);
        break;
      case 'settings':
        current = settingsView(ctx);
        break;
      case 'help':
        current = helpView(ctx);
        break;
      case 'whats-new':
        current = whatsNewView(ctx);
        break;
      case 'admin':
        current = adminView(ctx);
        break;
      case 'admin-users':
        current = userManagementView(ctx);
        break;
      case 'admin-usage':
        current = usageView(ctx);
        break;
      case 'signin':
        current = signInView(ctx);
        break;
      case 'google':
        current = googleView(ctx, route);
        break;
      case 'signup':
        current = signUpView(ctx, route.invite);
        break;
      case 'forgot-password':
        current = forgotPasswordView(ctx);
        break;
      case 'account':
        current = accountView(ctx);
        break;
      case 'reset-password':
        current = resetPasswordView(ctx, route.token);
        break;
    }
    main.appendChild(current.el);
    scroller.scrollTop = 0;
    // The route's name only: never a recording id, a species or a link's token.
    const page = pageOf(route.name);
    if (page) usage.pageview(page);
    if (route.name === 'settings' && route.section === 'account') {
      // From the welcome layer's "Sign in / Create account": land on the Account card, for the eye and for the focus.
      const account = main.querySelector<HTMLElement>('[data-testid="account"]');
      if (account) {
        account.tabIndex = -1;
        account.scrollIntoView({ block: 'start' });
        account.focus({ preventScroll: true });
      }
    }
  };
  window.addEventListener('hashchange', () => {
    noteInAppNavigation();
    render();
  });
  render();
}
