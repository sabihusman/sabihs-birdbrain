export type Route =
  | { name: 'listen' }
  | { name: 'recordings' }
  | { name: 'recording'; id: string }
  /** The Sightings tab's first view: every sighting, by day (DECISIONS.md #209). */
  | { name: 'sightings' }
  | { name: 'sighting'; id: string }
  | { name: 'species' }
  /** `from: 'not-usual'`: opened from Listen's "Not usual here" list (DECISIONS.md #140). */
  | { name: 'species-detail'; scientific: string; from?: 'not-usual' }
  | { name: 'species-history'; scientific: string }
  | { name: 'map' }
  /** `section: 'account'` (#/settings/account) scrolls to and focuses the Account card. */
  | { name: 'settings'; section?: 'account' }
  | { name: 'admin' }
  | { name: 'admin-users' }
  /** Admin › Usage (DECISIONS.md #121). */
  | { name: 'admin-usage' }
  | { name: 'help' }
  | { name: 'whats-new' }
  /** Sign in and Create account, each on its own page (DECISIONS.md #77). */
  | { name: 'signin' }
  /** Back from Google with a one-time code, or a reason it did not work (DECISIONS.md #227). */
  | { name: 'google'; code?: string; error?: string }
  /** `invite`: the token from an invite link (DECISIONS.md #80). */
  | { name: 'signup'; invite?: string }
  /** "Forgot password?" and the page the emailed link opens (DECISIONS.md #78). */
  | { name: 'forgot-password' }
  /** My account: password, sharing and friends (DECISIONS.md #79). */
  | { name: 'account' }
  | { name: 'reset-password'; token: string };

/** The `?a=b` part after a route, e.g. `#/reset-password?token=…`. */
function hashQuery(hash: string): URLSearchParams {
  const q = hash.indexOf('?');
  return new URLSearchParams(q < 0 ? '' : hash.slice(q + 1));
}

export function parseHash(hash: string): Route {
  const query = hashQuery(hash);
  const bare = hash.includes('?') ? hash.slice(0, hash.indexOf('?')) : hash;
  const path = bare.replace(/^#\/?/, '');
  const [head, ...rest] = path.split('/');
  const tail = rest.map(decodeURIComponent).join('/');
  switch (head) {
    case 'recordings':
      return tail ? { name: 'recording', id: tail } : { name: 'recordings' };
    case 'sightings':
      return tail ? { name: 'sighting', id: tail } : { name: 'sightings' };
    case 'species': {
      if (!tail) return { name: 'species' };
      if (rest.length >= 2 && rest[rest.length - 1] === 'history') return { name: 'species-history', scientific: rest.slice(0, -1).map(decodeURIComponent).join('/') };
      return query.get('from') === 'not-usual' ? { name: 'species-detail', scientific: tail, from: 'not-usual' } : { name: 'species-detail', scientific: tail };
    }
    case 'map':
      return { name: 'map' };
    case 'settings':
      return rest[0] === 'account' ? { name: 'settings', section: 'account' } : { name: 'settings' };
    case 'admin':
      return rest[0] === 'users' ? { name: 'admin-users' } : rest[0] === 'usage' ? { name: 'admin-usage' } : { name: 'admin' };
    case 'help':
      return { name: 'help' };
    case 'whats-new':
      return { name: 'whats-new' };
    case 'signin':
      return { name: 'signin' };
    case 'google':
      return { name: 'google', code: query.get('code') ?? undefined, error: query.get('error') ?? undefined };
    case 'signup': {
      const invite = query.get('invite');
      return invite ? { name: 'signup', invite } : { name: 'signup' };
    }
    case 'forgot-password':
      return { name: 'forgot-password' };
    case 'account':
      return { name: 'account' };
    case 'reset-password':
      return { name: 'reset-password', token: query.get('token') ?? '' };
    default:
      return { name: 'listen' };
  }
}

/**
 * The tab that lights up for a page, or 'none'. A page opened from inside a tab keeps that tab (a recording, a
 * sighting, the Species list and a species page, which sit under Sightings since DECISIONS.md #209, My account and What's new under Settings). Help is reached from Listen and from Settings › About, so
 * no tab lights up there (Sabih's option 1, DECISIONS.md #114). Sign in, Create account and the two password pages
 * are opened from the header button on any page, so they light none either (DECISIONS.md #131).
 */
export function tabFor(route: Route): 'listen' | 'recordings' | 'sightings' | 'map' | 'settings' | 'none' {
  switch (route.name) {
    case 'listen':
    case 'recordings':
    case 'sightings':
    case 'map':
    case 'settings':
      return route.name;
    case 'recording':
      return 'recordings';
    case 'sighting':
    case 'species':
    case 'species-detail':
    case 'species-history':
      return 'sightings';
    case 'help':
    case 'signin':
    case 'google':
    case 'signup':
    case 'forgot-password':
    case 'reset-password':
      return 'none';
    case 'whats-new':
    case 'admin':
    case 'admin-users':
    case 'admin-usage':
    case 'account':
      return 'settings';
  }
}

export function hrefFor(route: Route): string {
  switch (route.name) {
    case 'listen':
      return '#/listen';
    case 'recordings':
      return '#/recordings';
    case 'recording':
      return `#/recordings/${encodeURIComponent(route.id)}`;
    case 'sightings':
      return '#/sightings';
    case 'sighting':
      return `#/sightings/${encodeURIComponent(route.id)}`;
    case 'species':
      return '#/species';
    case 'species-detail':
      return `#/species/${encodeURIComponent(route.scientific)}${route.from === 'not-usual' ? '?from=not-usual' : ''}`;
    case 'species-history':
      return `#/species/${encodeURIComponent(route.scientific)}/history`;
    case 'map':
      return '#/map';
    case 'settings':
      return route.section === 'account' ? '#/settings/account' : '#/settings';
    case 'admin':
      return '#/admin';
    case 'admin-users':
      return '#/admin/users';
    case 'admin-usage':
      return '#/admin/usage';
    case 'help':
      return '#/help';
    case 'whats-new':
      return '#/whats-new';
    case 'signin':
      return '#/signin';
    case 'google':
      return '#/google';
    case 'signup':
      return route.invite ? `#/signup?invite=${encodeURIComponent(route.invite)}` : '#/signup';
    case 'forgot-password':
      return '#/forgot-password';
    case 'account':
      return '#/account';
    case 'reset-password':
      return route.token ? `#/reset-password?token=${encodeURIComponent(route.token)}` : '#/reset-password';
  }
}

export function navigate(route: Route): void {
  location.hash = hrefFor(route);
}

export function speciesHref(scientific: string): string {
  return hrefFor({ name: 'species-detail', scientific });
}

/**
 * "‹ Back" on the account pages (DECISIONS.md #106): back to the page the person came from inside the app, or to
 * `fallback` when they arrived straight on this page (an emailed link, a bookmark), so Back never leaves the app.
 */
let movedInApp = false;
export function noteInAppNavigation(): void {
  movedInApp = true;
}
export function goBack(fallback: string, h: Pick<History, 'back'> = history, loc: Pick<Location, 'hash'> = location): void {
  if (movedInApp) h.back();
  else loc.hash = fallback;
}
/** Tests only. */
export function resetInAppNavigationForTest(): void {
  movedInApp = false;
}

/**
 * The Sightings tab has two views, Sightings and Species, and opens on the one used last (the iPhone app's
 * `birdbrain.sightings.view`, DECISIONS.md #209).
 */
export const SIGHTINGS_VIEW_KEY = 'birdbrain.sightings.view';
export type SightingsView = 'sightings' | 'species';
export function sightingsViewOf(stored: string | null | undefined): SightingsView {
  return stored === 'species' ? 'species' : 'sightings';
}
