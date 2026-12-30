import { describeAiServices, refreshAiServices, storedAiServices } from '../../api/ai-services';
import { disclosure } from './disclosure';
import { el } from '../dom';
import { USAGE_NEVER_SENT } from './privacy-card';

/**
 * What the server keeps and where data goes. Written from the code, not from memory:
 * server/src/db.ts and auth.ts (tables), app.ts (what each route accepts), ask.ts /
 * natureserve.ts / ebird.ts (what leaves the server), src/storage/db.ts (what stays on
 * the device), src/geo/geocode.ts (what the Map tab's Places view sends to Nominatim). Keep it in step with them,
 * and public/privacy.html (the policy, DECISIONS.md #228) in step with this.
 *
 * The facts are grouped so they fit a phone behind one collapsed section; nothing was
 * dropped or softened when they moved out of the single paragraph. WHAT_WE_STORE_TEXT
 * is still the whole thing in one line, built from the same groups, and the unit test
 * checks every fact against it.
 */
export interface WhatWeStoreGroup {
  title: string;
  items: string[];
}

/** Where a question goes, named from the server's list (DECISIONS.md #90); "an AI service" until the app has asked. */
export function aiServicesItem(services: string[] | null): string {
  const several = (services?.length ?? 0) > 1;
  return `The question and those sources go to ${describeAiServices(services)}; ${several ? 'none of them sees' : 'it never sees'} your name, email or exact location.`;
}

export function whatWeStoreGroups(services: string[] | null): WhatWeStoreGroup[] {
  return [
  {
    title: 'On the server',
    items: [
      'With an account: your email, password (hashed, unreadable), display name and sign-in sessions.',
      // server/src/google-sign-in.ts (DECISIONS.md #227): Google's tokens are not kept.
      'If you choose Continue with Google: your email, name and Google account number instead of a password. Google learns that you use Birdbrain, nothing else.',
      // server/src/apple-sign-in.ts (DECISIONS.md #232): the refresh token is kept only to revoke the sign-in on deletion.
      'If you use Sign in with Apple in the iPhone app: your name, the email you share (Apple can hide yours), Apple’s number for you, and a token that only ends the sign-in when you delete your account.',
      'Sign-in codes (hashed, for minutes), reset links (hashed, 1 hour), friends, open invites, people you blocked and a daily question count.',
      'Inviting someone without an account: a hashed copy of their address, up to 30 days, so they aren’t emailed twice.',
      // DECISIONS.md #139: server/src/bird-list.ts (bird_device, device_bird).
      'As a member: your bird list, so it is the same on all your devices. Per device, each bird’s name, the last day you spotted it there, and the device’s name (such as “iPhone · Safari”).',
    ],
  },
  {
    title: 'Only on this phone',
    items: [
      'Sightings, recordings and clips never leave this phone: no times, places, counts or sounds.',
      // src/geo/geocode.ts (DECISIONS.md #73): rounded area centres only, and only from the Map tab's Places view.
      'Map › Places sends each 1 km area’s centre, rounded to ~100 m, to OpenStreetMap’s Nominatim for its name. Nothing else.',
      // src/app/status-line.ts (DECISIONS.md #108): the town for "Near …" on Listen, once per ~1 km square.
      'Listen sends your position, rounded to about 1 km, to OpenStreetMap’s Nominatim to name the nearest town. The name is kept on this phone.',
      // src/geo/place-search.ts (DECISIONS.md #105): only when someone presses Search in Species › Pick a place.
      'Species › Pick a place sends the town name you type to OpenStreetMap’s Nominatim to find it. Nothing else.',
      // Checked on the live app, Nov 13 (DECISIONS.md #125): photos from thumb.wikimedia.org set NetworkProbeLimit (1 hour)
      // and WMF-Uniq (1 year); the Wikipedia text is fetched without cookies and sets none.
      'Bird photos load from Wikimedia, which sees each request like any website and may leave its own cookies on this phone (one lasts a year). They are Wikimedia’s, not ours, and some browsers block them.',
    ],
  },
  {
    // src/app/usage-counts.ts (DECISIONS.md #120): Settings › Privacy turns them off.
    title: 'Anonymous usage counts',
    items: [
      'Unless switched off in Settings › Privacy: screens opened, listening times, how many birds were found (not which), layout, ⇅ Flip use, model speed, problems, browser, device type, screen width and time zone go to PostHog.',
      'Nothing is saved on your phone for this; PostHog makes a daily anonymous count from your IP address and browser, then throws both away.',
      USAGE_NEVER_SENT,
    ],
  },
  {
    title: 'If sharing is on',
    items: [
      'Friends see your bird list: each bird’s name and the last day you spotted it, on any of your devices. Friends see only that and your display name.',
      // DECISIONS.md #139: the list is the union of the devices' sets; sharing only decides who sees it.
      'Turning sharing off hides the list from friends; it stays for your own devices. A bird leaves the list when no device has it, or when you forget a device on My account.',
    ],
  },
  {
    title: 'When you ask about a bird',
    items: [
      'The species, your question and your state/province go to the server, which looks them up on Wikipedia, NatureServe and eBird. “Near me” questions add your position, rounded to ~10 km.',
      aiServicesItem(services),
      'Answers are kept 7 days for repeat questions, without your name or email.',
    ],
  },
  {
    title: 'Deleting your account',
    items: ['Deleting your account erases it from the server at once, and from nightly backups within 14 days.'],
  },
  ];
}

/** Every fact in one line, for the record and for the test that guards the wording. */
export function whatWeStoreText(services: string[] | null): string {
  return whatWeStoreGroups(services).flatMap((g) => g.items).join(' ');
}

/** The one-line promise on the closed row. */
export const WHAT_WE_STORE_SUMMARY = 'Sightings stay on your phone';

/**
 * The collapsed "What we store" section, closed by default: at the very bottom of
 * Settings and under the sign-up form.
 */
export function whatWeStoreFold(testId = 'what-we-store'): HTMLDetailsElement {
  const stored = storedAiServices();
  const aiText = aiServicesItem(stored);
  let aiLine: HTMLElement | null = null;
  const item = (t: string) => {
    const li = el('li', t === aiText ? { 'data-testid': 'wws-ai' } : null, t);
    if (t === aiText) aiLine = li;
    return li;
  };
  return disclosure(
    {
      title: 'What we store',
      summary: WHAT_WE_STORE_SUMMARY,
      testId,
      className: 'what-we-store',
      // The server is asked which AI services it uses only when someone opens this, not on every visit.
      onToggle: (open) => {
        if (open) void refreshAiServices().then((list) => aiLine && (aiLine.textContent = aiServicesItem(list)));
      },
    },
    ...whatWeStoreGroups(stored).map((g) => el('div', { class: 'stack wws-group' }, el('h3', { class: 'wws-title' }, g.title), el('ul', { class: 'wws-list small' }, ...g.items.map(item)))),
  );
}

/** The short line that replaces the paragraph on the sign-up form. */
export const SIGN_UP_PRIVACY_LINE = 'Your sightings stay on your phone. We store your email and a few account details.';
