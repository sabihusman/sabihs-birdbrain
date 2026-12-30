import { createHash, createPrivateKey, sign, type KeyObject } from 'node:crypto';
import type { Config } from './config.js';
import type { Mail } from './mailer.js';

/**
 * "Sign in with Apple" on the iPhone (DECISIONS.md #232). iOS shows Apple's own sheet and hands the app a one-time code;
 * the server swaps it at Apple for the ID token, as with Google (#227), so the claims come straight from Apple over TLS.
 * Apple wants the authorization revoked when an account is deleted, so its refresh token is kept with the account for
 * that and nothing else; without this server's private key it is worth nothing.
 */
export const APPLE_ISSUER = 'https://appleid.apple.com';
export const APPLE_TOKEN_URL = `${APPLE_ISSUER}/auth/token`;
export const APPLE_REVOKE_URL = `${APPLE_ISSUER}/auth/revoke`;

export interface AppleIdentity {
  /** Apple's own id for the person with this developer: the key. */
  sub: string;
  email: string;
  name: string;
}

/** Apple's side; replaced in tests, which never reach Apple. */
export interface AppleService {
  exchange(code: string): Promise<{ claims: Record<string, unknown>; refreshToken: string | null }>;
  revoke(refreshToken: string): Promise<void>;
}

export class AppleSignInError extends Error {
  constructor(readonly code: 'apple_failed' | 'apple_email') {
    super(code);
  }
}

export interface AppleKeys {
  teamId: string;
  keyId: string;
  clientId: string;
  key: KeyObject;
}

/** The .p8 file's text, or that text in base64 (one line, for .env). Throws without showing any of it. */
export function applePrivateKey(value: string): KeyObject {
  try {
    const pem = value.includes('BEGIN') ? value.replace(/\\n/g, '\n') : Buffer.from(value, 'base64').toString('utf8');
    const key = createPrivateKey(pem);
    if (key.asymmetricKeyType !== 'ec' || key.asymmetricKeyDetails?.namedCurve !== 'prime256v1') throw new Error();
    return key;
  } catch {
    throw new Error('Invalid configuration: APPLE_PRIVATE_KEY is not the text of a Sign in with Apple .p8 key');
  }
}

/** All three values, or Sign in with Apple is off and the app shows no button. */
export function appleKeys(config: Pick<Config, 'APPLE_TEAM_ID' | 'APPLE_KEY_ID' | 'APPLE_PRIVATE_KEY' | 'APPLE_CLIENT_ID'>): AppleKeys | null {
  if (!config.APPLE_TEAM_ID || !config.APPLE_KEY_ID || !config.APPLE_PRIVATE_KEY) return null;
  return { teamId: config.APPLE_TEAM_ID, keyId: config.APPLE_KEY_ID, clientId: config.APPLE_CLIENT_ID, key: applePrivateKey(config.APPLE_PRIVATE_KEY) };
}

/** Apple's client secret: a short-lived token signed with the developer's key (ES256). */
export function appleClientSecret(k: AppleKeys, now = Date.now()): string {
  const part = (v: unknown) => Buffer.from(JSON.stringify(v)).toString('base64url');
  const iat = Math.floor(now / 1000);
  const body = `${part({ alg: 'ES256', kid: k.keyId })}.${part({ iss: k.teamId, iat, exp: iat + 300, aud: APPLE_ISSUER, sub: k.clientId })}`;
  return `${body}.${sign('sha256', Buffer.from(body), { key: k.key, dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;
}

export function createAppleService(k: AppleKeys, fetchFn: typeof fetch = fetch): AppleService {
  const call = async (url: string, params: Record<string, string>) => {
    const res = await fetchFn(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' },
      body: new URLSearchParams({ client_id: k.clientId, client_secret: appleClientSecret(k), ...params }).toString(),
      redirect: 'error',
      signal: AbortSignal.timeout(8000),
    });
    // Never the body: it can hold tokens.
    if (!res.ok) throw new Error(`Apple answered ${res.status}`);
    return res;
  };
  return {
    async exchange(code) {
      const got = (await (await call(APPLE_TOKEN_URL, { grant_type: 'authorization_code', code })).json()) as { id_token?: unknown; refresh_token?: unknown };
      const payload = typeof got.id_token === 'string' ? got.id_token.split('.')[1] : undefined;
      if (!payload) throw new Error('Apple sent no ID token');
      return { claims: JSON.parse(Buffer.from(payload, 'base64url').toString('utf8')) as Record<string, unknown>, refreshToken: typeof got.refresh_token === 'string' ? got.refresh_token : null };
    },
    async revoke(refreshToken) {
      await call(APPLE_REVOKE_URL, { token: refreshToken, token_type_hint: 'refresh_token' });
    },
  };
}

/**
 * Who Apple says this is. `nonce` is the app's secret; Apple signs its SHA-256 (hex) into the token. Apple gives the
 * address (the person's own, or a private one that forwards) as proven; the name comes from the app, which hears it once.
 */
export function identityFromAppleClaims(claims: Record<string, unknown>, expected: { clientId: string; nonce: string }, name: string, now = Date.now()): AppleIdentity {
  const { iss, aud, exp, nonce, sub, email, email_verified: verified } = claims;
  const ok =
    iss === APPLE_ISSUER &&
    aud === expected.clientId &&
    typeof exp === 'number' &&
    exp * 1000 > now &&
    // The code works once and comes from Apple's own sheet; the nonce is a second check, for when Apple repeats it here.
    (nonce === undefined || nonce === createHash('sha256').update(expected.nonce).digest('hex')) &&
    typeof sub === 'string' &&
    /^[\x21-\x7e]{1,255}$/.test(sub);
  if (!ok) throw new AppleSignInError('apple_failed');
  const address = typeof email === 'string' ? email.trim().toLowerCase() : '';
  if (!address || address.length > 254 || !(verified === true || verified === 'true')) throw new AppleSignInError('apple_email');
  return { sub, email: address, name };
}

/** To someone whose account can now also be opened with Apple. */
export function appleAddedMail(to: string): Mail {
  return {
    to,
    subject: 'Apple sign-in was added to your Birdbrain account',
    text: 'You can now sign in to your Sabih’s Birdbrain account with Apple. Your other ways in still work.\n\nIf you did not do this, reply to this message.',
  };
}
