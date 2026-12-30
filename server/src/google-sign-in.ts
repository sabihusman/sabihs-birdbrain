import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import type { Config } from './config.js';
import type { Mail } from './mailer.js';

/**
 * "Continue with Google" (DECISIONS.md #227): OpenID Connect's authorization code flow, run by the server for both apps,
 * so neither loads anything from Google.
 *
 * 1. The app makes a random `verifier`, keeps it, and opens `/v1/auth/google/start` with its SHA-256 (`challenge`).
 * 2. The server sends the browser to Google with its own state, nonce and PKCE pair, and gets the answer back on
 *    `/v1/auth/google/callback`, where it swaps Google's code for the ID token over TLS with the client secret.
 * 3. The browser returns to the app with a one-time code. Only the app that holds the verifier can use it, once,
 *    on `/v1/auth/google/finish`: a code seen by another app, or a sign-in started by someone else, is worth nothing.
 *
 * Everything in between lives in memory for minutes; a restart only means trying again. Google's tokens are not kept.
 */
export const GOOGLE_AUTH_URL = 'https://accounts.google.com/o/oauth2/v2/auth';
export const GOOGLE_TOKEN_URL = 'https://oauth2.googleapis.com/token';
export const GOOGLE_CALLBACK_PATH = '/v1/auth/google/callback';
/** Time to choose an account at Google, and then to come back to the app. */
export const GOOGLE_START_TTL_MS = 10 * 60 * 1000;
export const GOOGLE_FINISH_TTL_MS = 2 * 60 * 1000;
/** Sign-ins under way at once; far above what this app sees, so memory stays bounded. */
export const MAX_GOOGLE_FLOWS = 1000;

export type GoogleApp = 'web' | 'iphone';

export interface GoogleIdentity {
  /** Google's own id for the person: the key; an address can change hands. */
  sub: string;
  email: string;
  name: string;
}

/** Swaps Google's code for the ID token's claims. Replaced in tests, which never reach Google. */
export type GoogleExchange = (input: { code: string; codeVerifier: string; redirectUri: string }) => Promise<Record<string, unknown>>;

export class GoogleSignInError extends Error {
  constructor(readonly code: 'google_failed' | 'google_email') {
    super(code);
  }
}

const sha256 = (v: string) => createHash('sha256').update(v).digest('base64url');
const token = () => randomBytes(32).toString('base64url');

/** The real exchange. The answer comes straight from Google over TLS, which is what Google asks for in place of checking the signature. */
export function createGoogleExchange(clientId: string, clientSecret: string, fetchFn: typeof fetch = fetch): GoogleExchange {
  return async ({ code, codeVerifier, redirectUri }) => {
    const res = await fetchFn(GOOGLE_TOKEN_URL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' },
      body: new URLSearchParams({ grant_type: 'authorization_code', code, code_verifier: codeVerifier, redirect_uri: redirectUri, client_id: clientId, client_secret: clientSecret }).toString(),
      redirect: 'error',
      signal: AbortSignal.timeout(8000),
    });
    // Never the body: it can hold tokens.
    if (!res.ok) throw new Error(`Google token endpoint answered ${res.status}`);
    const idToken = ((await res.json()) as { id_token?: unknown }).id_token;
    const payload = typeof idToken === 'string' ? idToken.split('.')[1] : undefined;
    if (!payload) throw new Error('Google sent no ID token');
    return JSON.parse(Buffer.from(payload, 'base64url').toString('utf8')) as Record<string, unknown>;
  };
}

/**
 * Who Google says this is. Only an address Google itself manages proves who owns it: gmail.com, or a Workspace domain
 * (`hd`). For any other address on a Google account, Google's own advice is another check; those people use a password.
 */
export function identityFromClaims(claims: Record<string, unknown>, expected: { clientId: string; nonce: string }, now = Date.now()): GoogleIdentity {
  const { iss, aud, exp, nonce, sub, email, email_verified: verified, hd, name } = claims;
  const ok =
    (iss === 'https://accounts.google.com' || iss === 'accounts.google.com') &&
    aud === expected.clientId &&
    typeof exp === 'number' &&
    exp * 1000 > now &&
    nonce === expected.nonce &&
    typeof sub === 'string' &&
    /^[\x21-\x7e]{1,255}$/.test(sub);
  if (!ok) throw new GoogleSignInError('google_failed');
  const address = typeof email === 'string' ? email.trim().toLowerCase() : '';
  const googlesOwn = address.endsWith('@gmail.com') || (typeof hd === 'string' && hd !== '');
  if (!address || address.length > 254 || verified !== true || !googlesOwn) throw new GoogleSignInError('google_email');
  return { sub, email: address, name: typeof name === 'string' ? name : '' };
}

interface Started {
  app: GoogleApp;
  challenge: string;
  nonce: string;
  codeVerifier: string;
  expiresAt: number;
}
interface Finished {
  challenge: string;
  identity: GoogleIdentity;
  expiresAt: number;
}

/** Sign-ins under way, by the hash of their one-time value. */
export class GoogleFlows {
  private started = new Map<string, Started>();
  private finished = new Map<string, Finished>();

  constructor(private now: () => number = Date.now) {}

  private put<T extends { expiresAt: number }>(map: Map<string, T>, value: T): string | null {
    if (map.size >= MAX_GOOGLE_FLOWS) for (const [k, v] of map) if (v.expiresAt <= this.now()) map.delete(k);
    if (map.size >= MAX_GOOGLE_FLOWS) return null;
    const id = token();
    map.set(sha256(id), value);
    return id;
  }

  /** Once only: taken whether or not it is still good. */
  private take<T extends { expiresAt: number }>(map: Map<string, T>, id: string): T | null {
    const key = sha256(id);
    const v = map.get(key);
    map.delete(key);
    return v && v.expiresAt > this.now() ? v : null;
  }

  /** The address at Google to open; null when too many sign-ins are under way. */
  start(app: GoogleApp, challenge: string, client: { id: string; redirectUri: string }): string | null {
    const nonce = token();
    const codeVerifier = token();
    const state = this.put(this.started, { app, challenge, nonce, codeVerifier, expiresAt: this.now() + GOOGLE_START_TTL_MS });
    if (!state) return null;
    const q = new URLSearchParams({
      client_id: client.id,
      redirect_uri: client.redirectUri,
      response_type: 'code',
      scope: 'openid email profile',
      state,
      nonce,
      code_challenge: sha256(codeVerifier),
      code_challenge_method: 'S256',
      prompt: 'select_account',
    });
    return `${GOOGLE_AUTH_URL}?${q}`;
  }

  returned(state: string): Started | null {
    return this.take(this.started, state);
  }

  /** The one-time code that goes back to the app. */
  finish(challenge: string, identity: GoogleIdentity): string | null {
    return this.put(this.finished, { challenge, identity, expiresAt: this.now() + GOOGLE_FINISH_TTL_MS });
  }

  /** Who signed in, for the app that started it: the verifier must match what `start` was given. */
  redeem(code: string, verifier: string): GoogleIdentity | null {
    const f = this.take(this.finished, code);
    if (!f) return null;
    const given = Buffer.from(sha256(verifier));
    const expected = Buffer.from(f.challenge);
    return given.length === expected.length && timingSafeEqual(given, expected) ? f.identity : null;
  }
}

/** Both the ID and the secret, or Google sign-in is off and the apps show no button. */
export function googleClient(config: Pick<Config, 'GOOGLE_CLIENT_ID' | 'GOOGLE_CLIENT_SECRET' | 'BETTER_AUTH_URL'>): { id: string; secret: string; redirectUri: string } | null {
  if (!config.GOOGLE_CLIENT_ID || !config.GOOGLE_CLIENT_SECRET) return null;
  return { id: config.GOOGLE_CLIENT_ID, secret: config.GOOGLE_CLIENT_SECRET, redirectUri: `${config.BETTER_AUTH_URL.replace(/\/+$/, '')}${GOOGLE_CALLBACK_PATH}` };
}

/** Back into the app that asked: the web app's page (in the fragment, which no server sees), or the iPhone app's own scheme. */
export function backToApp(app: GoogleApp, webOrigin: string, params: { code: string } | { error: string }): string {
  const q = new URLSearchParams(params);
  return app === 'iphone' ? `birdbrain://google?${q}` : `${webOrigin}/#/google?${q}`;
}

/** To someone whose account can now also be opened with Google. */
export function googleAddedMail(to: string): Mail {
  return {
    to,
    subject: 'Google sign-in was added to your Birdbrain account',
    text: 'You can now sign in to your Sabih’s Birdbrain account with Google. Your password still works.\n\nIf you did not do this, reply to this message.',
  };
}
