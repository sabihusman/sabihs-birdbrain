import { createHash } from 'node:crypto';
import { describe, expect, it } from 'vitest';
import { ApiClient, ApiError, describeApiError, SESSION_KEY } from '../src/api/client';
import { fetchGoogleOption, GOOGLE_PENDING_KEY, GOOGLE_PENDING_MS, prepareGoogle, storedGoogleOption, takeGooglePending } from '../src/api/google';
import { hrefFor, parseHash, tabFor } from '../src/ui/router';
import { pageOf } from '../src/app/usage-wiring';

class MemoryStorage implements Storage {
  private m = new Map<string, string>();
  get length() { return this.m.size; }
  clear() { this.m.clear(); }
  getItem(k: string) { return this.m.get(k) ?? null; }
  key(i: number) { return [...this.m.keys()][i] ?? null; }
  removeItem(k: string) { this.m.delete(k); }
  setItem(k: string, v: string) { this.m.set(k, v); }
}
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
const user = { id: 'u1', email: 'sam@gmail.com', name: 'Sam', status: 'pending', role: 'member' };

/** "Continue with Google" in the web app (DECISIONS.md #227). */
describe('Continue with Google', () => {
  it('opens our own server with the hash of a secret that stays on this device', async () => {
    const s = new MemoryStorage();
    const url = new URL(await prepareGoogle({ kind: 'signin' }, s, 'https://api.test', 1000));
    const { verifier } = JSON.parse(s.getItem(GOOGLE_PENDING_KEY)!) as { verifier: string };
    expect(url.origin + url.pathname).toBe('https://api.test/v1/auth/google/start');
    expect(verifier).toMatch(/^[\w-]{43}$/);
    expect(url.searchParams.get('challenge')).toBe(createHash('sha256').update(verifier).digest('base64url'));
    expect(url.href).not.toContain(verifier);
  });

  it('finishes only a trip this device started, once, and not a stale one', async () => {
    const s = new MemoryStorage();
    expect(takeGooglePending(s)).toBeNull();
    await prepareGoogle({ kind: 'signin', invite: 'abc', shareWithInviter: true }, s, 'https://api.test', 1000);
    expect(takeGooglePending(s, 2000)?.purpose).toEqual({ kind: 'signin', invite: 'abc', shareWithInviter: true });
    expect(takeGooglePending(s, 2000)).toBeNull();
    await prepareGoogle({ kind: 'delete' }, s, 'https://api.test', 1000);
    expect(takeGooglePending(s, 1001 + GOOGLE_PENDING_MS)).toBeNull();
    s.setItem(GOOGLE_PENDING_KEY, '{"verifier":1}');
    expect(takeGooglePending(s)).toBeNull();
  });

  it('shows the button only when the server offers it, and remembers the answer for a visit offline', async () => {
    const s = new MemoryStorage();
    expect(storedGoogleOption(s)).toBe(false);
    expect(await fetchGoogleOption(async () => reply({ google: true }), s)).toBe(true);
    expect(await fetchGoogleOption(async () => { throw new TypeError('offline'); }, s)).toBe(true);
    expect(await fetchGoogleOption(async () => reply({ error: 'not_found' }, 404), s)).toBe(false);
    expect(storedGoogleOption(s)).toBe(false);
  });

  it('signs in, or hands back the admin’s code step with the address it went to', async () => {
    const s = new MemoryStorage();
    const sent: unknown[] = [];
    let answer: unknown = { token: 't', expiresAt: null, user };
    const api = new ApiClient('https://api.test', s, async (_u, init) => { sent.push(JSON.parse(String(init?.body))); return reply(answer); });
    expect(await api.googleFinish({ code: 'c', verifier: 'v' }, { invite: 'i' })).toEqual({ user });
    expect(sent[0]).toEqual({ code: 'c', verifier: 'v', invite: 'i', shareWithInviter: false });
    expect(JSON.parse(s.getItem(SESSION_KEY)!).token).toBe('t');
    answer = { challenge: 'x', expiresInSeconds: 600, email: 'boss@gmail.com' };
    expect(await api.googleFinish({ code: 'c', verifier: 'v' })).toEqual(answer);
    expect(sent[1]).toEqual({ code: 'c', verifier: 'v' });
  });

  it('an account without a password is deleted with a fresh Google sign-in', async () => {
    const s = new MemoryStorage();
    s.setItem(SESSION_KEY, JSON.stringify({ token: 't', expiresAt: null, user }));
    const sent: unknown[] = [];
    const api = new ApiClient('https://api.test', s, async (_u, init) => { sent.push(JSON.parse(String(init?.body))); return reply({ ok: true }); });
    await api.deleteAccount({ code: 'c', verifier: 'v' }, 'DELETE');
    expect(sent).toEqual([{ google: { code: 'c', verifier: 'v' }, confirm: 'DELETE' }]);
    expect(api.signedIn).toBe(false);
  });

  it('an older server only knows passwords', async () => {
    const s = new MemoryStorage();
    s.setItem(SESSION_KEY, JSON.stringify({ token: 't', expiresAt: null, user }));
    expect(await new ApiClient('https://api.test', s, async () => reply({ error: 'not_found' }, 404)).signInWays()).toEqual({ password: true, google: false });
  });

  it('has a page to come back to, which is never counted and drops the code from links', () => {
    expect(parseHash('#/google?code=abc_-1')).toEqual({ name: 'google', code: 'abc_-1', error: undefined });
    expect(parseHash('#/google?error=google_cancelled')).toEqual({ name: 'google', code: undefined, error: 'google_cancelled' });
    expect(hrefFor({ name: 'google', code: 'secret' })).toBe('#/google');
    expect(tabFor({ name: 'google' })).toBe('none');
    expect(pageOf('google')).toBeNull();
  });

  it('says what went wrong in plain words', () => {
    for (const code of ['google_expired', 'google_failed', 'google_email', 'google_cancelled', 'wrong_google_account']) expect(describeApiError(new ApiError(400, code))).not.toMatch(/Request failed/);
  });
});
