import { API_BASE_URL } from './config';

/**
 * "Continue with Google" (DECISIONS.md #227). The browser goes to our server, on to Google, and comes back to
 * `#/google?code=…`. Nothing is loaded from Google inside the app. The `verifier` stays on this device: the code in
 * the address is worth nothing without it, so a sign-in someone else started cannot be finished here.
 */
export const GOOGLE_PENDING_KEY = 'birdbrain.google.v1';
/** Whether the server offers it, as last heard, so the button does not pop in late on the next visit. */
export const GOOGLE_OPTION_KEY = 'birdbrain.google-option.v1';
/** A little longer than the server allows for the trip. */
export const GOOGLE_PENDING_MS = 15 * 60 * 1000;

/** What the trip was for. `delete`: a Google-only account proves itself again before it is deleted. */
export type GooglePurpose = { kind: 'signin'; invite?: string; shareWithInviter?: boolean } | { kind: 'delete' };
export interface GoogleProof {
  code: string;
  verifier: string;
}
interface Pending {
  verifier: string;
  startedAt: number;
  purpose: GooglePurpose;
}

const base64url = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

/** Remember the verifier and return the address to open. */
export async function prepareGoogle(purpose: GooglePurpose, storage: Storage = localStorage, baseUrl = API_BASE_URL, now = Date.now()): Promise<string> {
  const verifier = base64url(crypto.getRandomValues(new Uint8Array(32)));
  const challenge = base64url(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))));
  // localStorage, not sessionStorage: an installed app may come back in a new window.
  storage.setItem(GOOGLE_PENDING_KEY, JSON.stringify({ verifier, startedAt: now, purpose } satisfies Pending));
  return `${baseUrl}/v1/auth/google/start?app=web&challenge=${challenge}`;
}

/** The trip this device started, once; null when there was none or it is too old. */
export function takeGooglePending(storage: Storage = localStorage, now = Date.now()): Pending | null {
  const raw = storage.getItem(GOOGLE_PENDING_KEY);
  storage.removeItem(GOOGLE_PENDING_KEY);
  if (!raw) return null;
  try {
    const p = JSON.parse(raw) as Partial<Pending>;
    if (typeof p.verifier !== 'string' || typeof p.startedAt !== 'number' || (p.purpose?.kind !== 'signin' && p.purpose?.kind !== 'delete')) return null;
    return now - p.startedAt <= GOOGLE_PENDING_MS ? (p as Pending) : null;
  } catch {
    return null;
  }
}

export function storedGoogleOption(storage: Storage | null = safeStorage()): boolean {
  try {
    return storage?.getItem(GOOGLE_OPTION_KEY) === 'yes';
  } catch {
    return false;
  }
}

/** Ask the server; with no answer, what it said last. */
export async function fetchGoogleOption(fetchFn: typeof fetch = (i, init) => fetch(i, init), storage: Storage | null = safeStorage(), baseUrl = API_BASE_URL): Promise<boolean> {
  try {
    const res = await fetchFn(`${baseUrl}/v1/auth/options`, { headers: { Accept: 'application/json' } });
    // An older server has no such page: no button.
    const on = res.ok && ((await res.json()) as { google?: unknown }).google === true;
    if (res.ok || res.status === 404) storage?.setItem(GOOGLE_OPTION_KEY, on ? 'yes' : 'no');
    return on;
  } catch {
    return storedGoogleOption(storage);
  }
}

function safeStorage(): Storage | null {
  try {
    return typeof localStorage === 'undefined' ? null : localStorage;
  } catch {
    return null;
  }
}
