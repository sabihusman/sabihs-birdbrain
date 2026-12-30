import { createHash, randomBytes } from 'node:crypto';
import { describe, expect, it, vi } from 'vitest';
import { loadConfig } from '../src/config.js';
import { createGoogleExchange, GOOGLE_TOKEN_URL, GoogleFlows, identityFromClaims, MAX_GOOGLE_FLOWS } from '../src/google-sign-in.js';
import { ADMIN, approvedMember, bearer, buildTestApp, codeFrom, get, ORIGIN, post, rowsReferencing, signUpAndLogin, type TestApp } from './helpers.js';

/** "Continue with Google" (DECISIONS.md #227). Google is played by `person` below: nothing here reaches the network. */
const CLIENT = 'test-client.apps.googleusercontent.com';
const ENV = { GOOGLE_CLIENT_ID: CLIENT, GOOGLE_CLIENT_SECRET: 'test-google-secret' };
const PASSWORD = 'correct horse battery staple';
const hash = (v: string) => createHash('sha256').update(v).digest('base64url');

type Claims = Record<string, unknown>;
interface GoogleApp extends TestApp {
  /** What Google answers next, over the right claims; `nonce` is the one the browser carried to Google. */
  google: { claims: Claims; nonce: string; calls: Array<{ code: string; codeVerifier: string; redirectUri: string }>; fail?: boolean };
}

async function googleTestApp(opts: Parameters<typeof buildTestApp>[0] = {}): Promise<GoogleApp> {
  const google: GoogleApp['google'] = { claims: {}, nonce: '', calls: [] };
  const t = await buildTestApp({
    ...opts,
    env: { ...ENV, ...opts.env },
    googleExchange: async (input) => {
      google.calls.push(input);
      if (google.fail) throw new Error('secret detail that must not be logged');
      const now = Math.floor((opts.now?.() ?? Date.now()) / 1000);
      return { iss: 'https://accounts.google.com', aud: CLIENT, exp: now + 3600, nonce: google.nonce, email_verified: true, ...google.claims };
    },
  });
  return { ...t, google };
}

const sam = { sub: '1001', email: 'sam@gmail.com', name: 'Sam Rivers' };

/** The browser's trip: start, Google, callback. Returns where the callback sends the browser. */
async function visitGoogle(t: GoogleApp, claims: Claims, verifier: string, app: 'web' | 'iphone' = 'web'): Promise<URL> {
  const start = await t.app.request(`/v1/auth/google/start?app=${app}&challenge=${hash(verifier)}`);
  expect(start.status).toBe(302);
  const at = new URL(start.headers.get('location')!);
  t.google.claims = claims;
  t.google.nonce = at.searchParams.get('nonce')!;
  const back = await t.app.request(`/v1/auth/google/callback?code=from-google&state=${at.searchParams.get('state')}`);
  expect(back.status).toBe(302);
  return new URL(back.headers.get('location')!);
}

const paramsOf = (u: URL) => new URLSearchParams(u.protocol === 'birdbrain:' ? u.search : u.hash.slice(u.hash.indexOf('?')));

async function googleCode(t: GoogleApp, claims: Claims) {
  const verifier = randomBytes(32).toString('base64url');
  const code = paramsOf(await visitGoogle(t, claims, verifier)).get('code');
  expect(code).toMatch(/^[\w-]{43}$/);
  return { code: code!, verifier };
}

async function signInWithGoogle(t: GoogleApp, claims: Claims, extra: Record<string, unknown> = {}): Promise<Response> {
  return post(t.app, '/v1/auth/google/finish', { ...(await googleCode(t, claims)), ...extra });
}

type Session = { token: string; expiresAt: string; user: { id: string; email: string; name: string; status: string; role: string } };

describe('Continue with Google: switched on by the server', () => {
  it('off without an ID and a secret: the apps hide the button and nothing starts', async () => {
    const t = await buildTestApp();
    expect(await (await get(t.app, '/v1/auth/options')).json()).toEqual({ google: false, apple: false });
    expect((await t.app.request(`/v1/auth/google/start?app=web&challenge=${hash('x')}`)).status).toBe(404);
    const cb = await t.app.request('/v1/auth/google/callback?code=a&state=b');
    expect(cb.headers.get('location')).toBe(`${ORIGIN}/#/google?error=google_expired`);
    expect(() => loadConfig({ BETTER_AUTH_SECRET: 'x'.repeat(40), BETTER_AUTH_URL: 'https://a.test', ALLOWED_ORIGINS: ORIGIN, ADMIN_EMAIL: ADMIN, MAIL_TRANSPORT: 'console', GOOGLE_CLIENT_ID: 'only-half' })).toThrow(/go together/);
  });

  it('on: sends the browser to Google with its own state, nonce and PKCE, asking for name and email only', async () => {
    const t = await googleTestApp();
    expect(await (await get(t.app, '/v1/auth/options')).json()).toEqual({ google: true, apple: false });
    const res = await t.app.request(`/v1/auth/google/start?app=web&challenge=${hash('x')}`);
    const url = new URL(res.headers.get('location')!);
    expect(url.origin + url.pathname).toBe('https://accounts.google.com/o/oauth2/v2/auth');
    const q = Object.fromEntries(url.searchParams);
    expect(q).toMatchObject({ client_id: CLIENT, redirect_uri: 'https://api.test.local/v1/auth/google/callback', response_type: 'code', scope: 'openid email profile', code_challenge_method: 'S256', prompt: 'select_account' });
    for (const k of ['state', 'nonce', 'code_challenge']) expect(q[k]).toMatch(/^[\w-]{43}$/);
    expect(url.href).not.toContain('test-google-secret');
    expect(q.code_challenge).not.toBe(hash('x'));
  });

  it('refuses a malformed start', async () => {
    const t = await googleTestApp();
    for (const q of ['', '?app=web', `?app=elsewhere&challenge=${hash('x')}`, '?app=web&challenge=short']) expect((await t.app.request(`/v1/auth/google/start${q}`)).status).toBe(400);
  });
});

describe('Continue with Google: accounts', () => {
  it('a new person gets a pending account, and Sabih is told once', async () => {
    const t = await googleTestApp();
    const res = await signInWithGoogle(t, sam);
    expect(res.status).toBe(200);
    const s = (await res.json()) as Session;
    expect(s.user).toMatchObject({ email: 'sam@gmail.com', name: 'Sam Rivers', status: 'pending', role: 'member' });
    expect((await get(t.app, '/v1/me', bearer(s.token))).status).toBe(200);
    expect((await get(t.app, '/v1/friends', bearer(s.token))).status).toBe(403);
    expect(t.mailer.sent.map((m) => m.to).sort()).toEqual([ADMIN, 'sam@gmail.com']);
    expect(await (await get(t.app, '/v1/me/sign-in', bearer(s.token))).json()).toEqual({ password: false, google: true, apple: false });
    const again = (await (await signInWithGoogle(t, sam)).json()) as Session;
    expect(again.user.id).toBe(s.user.id);
    expect(t.mailer.sent).toHaveLength(2);
  });

  it('an existing member keeps their account and password, and is told', async () => {
    const t = await googleTestApp();
    const admin = await signUpAndLogin(t, ADMIN);
    const member = await approvedMember(t, admin, 'sam@gmail.com');
    t.mailer.sent.length = 0;
    const s = (await (await signInWithGoogle(t, { ...sam, email: 'Sam@Gmail.com' })).json()) as Session;
    expect(s.user).toMatchObject({ id: member.id, status: 'approved' });
    expect(t.mailer.sent.map((m) => m.subject)).toEqual(['Google sign-in was added to your Birdbrain account']);
    expect((await post(t.app, '/v1/auth/login', { email: 'sam@gmail.com', password: PASSWORD })).status).toBe(200);
    expect(await (await get(t.app, '/v1/me/sign-in', bearer(s.token))).json()).toEqual({ password: true, google: true, apple: false });
  });

  it('follows Google’s id, not the address: a changed address still opens the same account', async () => {
    const t = await googleTestApp();
    const first = (await (await signInWithGoogle(t, sam)).json()) as Session;
    const later = (await (await signInWithGoogle(t, { ...sam, email: 'sam.new@gmail.com' })).json()) as Session;
    expect(later.user.id).toBe(first.user.id);
    expect(later.user.email).toBe('sam@gmail.com');
  });

  it('a password someone else set on an address they never proved stops working', async () => {
    const t = await googleTestApp();
    await post(t.app, '/v1/auth/signup', { email: 'sam@gmail.com', password: 'the squatter’s password', name: 'Squatter' });
    const oldCode = codeFrom(t.mailer, 'sam@gmail.com');
    const login = (await (await post(t.app, '/v1/auth/login', { email: 'sam@gmail.com', password: 'the squatter’s password' })).json()) as { challenge: string };
    const s = (await (await signInWithGoogle(t, sam)).json()) as Session;
    expect(s.user).toMatchObject({ name: 'Sam Rivers', status: 'pending' });
    expect((await post(t.app, '/v1/auth/login', { email: 'sam@gmail.com', password: 'the squatter’s password' })).status).toBe(401);
    expect((await post(t.app, '/v1/auth/verify', { challenge: login.challenge, code: oldCode })).status).toBe(401);
    expect(await (await get(t.app, '/v1/me/sign-in', bearer(s.token))).json()).toEqual({ password: false, google: true, apple: false });
  });

  it('the admin still needs the emailed code, whether or not the account exists yet', async () => {
    for (const exists of [true, false]) {
      const boss = 'boss@gmail.com';
      const t = await googleTestApp({ env: { ADMIN_EMAIL: boss } });
      if (exists) await signUpAndLogin(t, boss);
      t.mailer.sent.length = 0;
      const body = (await (await signInWithGoogle(t, { sub: '7', email: boss, name: 'Boss' })).json()) as { token?: string; challenge: string; email: string };
      expect(body.token).toBeUndefined();
      expect(body.email).toBe(boss);
      const ve = await post(t.app, '/v1/auth/verify', { challenge: body.challenge, code: codeFrom(t.mailer, boss) });
      expect(((await ve.json()) as Session).user).toMatchObject({ role: 'admin', status: 'approved' });
    }
  });

  it('a disabled account stays closed, linked or not', async () => {
    const t = await googleTestApp();
    const admin = await signUpAndLogin(t, ADMIN);
    const a = await approvedMember(t, admin, 'sam@gmail.com');
    await post(t.app, `/v1/admin/users/${a.id}/disable`, {}, bearer(admin));
    expect((await signInWithGoogle(t, sam)).status).toBe(403);
    const b = (await (await signInWithGoogle(t, { sub: '2', email: 'kit@gmail.com', name: 'Kit' })).json()) as Session;
    await post(t.app, `/v1/admin/users/${b.user.id}/reject`, {}, bearer(admin));
    expect((await signInWithGoogle(t, { sub: '2', email: 'kit@gmail.com', name: 'Kit' })).status).toBe(403);
  });

  it('an invite link works with Google too', async () => {
    const t = await googleTestApp();
    const admin = await signUpAndLogin(t, ADMIN);
    const kit = await approvedMember(t, admin, 'kit@example.com');
    await post(t.app, '/v1/friends/invite', { email: 'sam@gmail.com' }, bearer(kit.token));
    const invite = decodeURIComponent(t.mailer.last('sam@gmail.com')!.text.match(/invite=([^\s]+)/)![1]);
    const s = (await (await signInWithGoogle(t, sam, { invite, shareWithInviter: true })).json()) as Session;
    await post(t.app, `/v1/admin/users/${s.user.id}/approve`, {}, bearer(admin));
    const friends = (await (await get(t.app, '/v1/friends', bearer(kit.token))).json()) as { friends: Array<{ id: string }> };
    expect(friends.friends.map((f) => f.id)).toEqual([s.user.id]);
  });

  it('a Google-only account can set a password by email, then uses both', async () => {
    const t = await googleTestApp();
    await signInWithGoogle(t, sam);
    await post(t.app, '/v1/auth/forgot-password', { email: 'sam@gmail.com' });
    await vi.waitFor(() => expect(t.mailer.last('sam@gmail.com')!.text).toContain('reset-password?token='));
    const token = decodeURIComponent(t.mailer.last('sam@gmail.com')!.text.match(/token=([^\s]+)/)![1]);
    expect((await post(t.app, '/v1/auth/reset-password', { token, newPassword: PASSWORD })).status).toBe(200);
    expect((await post(t.app, '/v1/auth/login', { email: 'sam@gmail.com', password: PASSWORD })).status).toBe(200);
    const s = (await (await signInWithGoogle(t, sam)).json()) as Session;
    expect(await (await get(t.app, '/v1/me/sign-in', bearer(s.token))).json()).toEqual({ password: true, google: true, apple: false });
  });

  it('deleting a Google-only account asks for Google again, from the same person', async () => {
    const t = await googleTestApp();
    const s = (await (await signInWithGoogle(t, sam)).json()) as Session;
    const other = await googleCode(t, { sub: '2', email: 'kit@gmail.com' });
    const wrong = await post(t.app, '/v1/me/delete', { google: other, confirm: 'DELETE' }, bearer(s.token));
    expect([wrong.status, await wrong.json()]).toEqual([400, { error: 'wrong_google_account' }]);
    expect((await post(t.app, '/v1/me/delete', { google: other, confirm: 'DELETE' }, bearer(s.token))).status).toBe(400);
    expect((await post(t.app, '/v1/me/delete', { confirm: 'DELETE' }, bearer(s.token))).status).toBe(400);
    const proof = await googleCode(t, sam);
    expect((await post(t.app, '/v1/me/delete', { google: proof, confirm: 'DELETE' }, bearer(s.token))).status).toBe(200);
    expect(rowsReferencing(t.db!, s.user.id, 'sam@gmail.com')).toEqual([]);
    expect(((await (await signInWithGoogle(t, sam)).json()) as Session).user.id).not.toBe(s.user.id);
  });
});

describe('Continue with Google: misuse', () => {
  it('the code works once, only with the verifier that started it, and only for two minutes', async () => {
    let now = Date.now();
    const t = await googleTestApp({ now: () => now });
    const stolen = await googleCode(t, sam);
    expect((await post(t.app, '/v1/auth/google/finish', { code: stolen.code, verifier: randomBytes(32).toString('base64url') })).status).toBe(400);
    expect((await post(t.app, '/v1/auth/google/finish', stolen)).status).toBe(400);
    const used = await googleCode(t, sam);
    expect((await post(t.app, '/v1/auth/google/finish', used)).status).toBe(200);
    expect(await (await post(t.app, '/v1/auth/google/finish', used)).json()).toEqual({ error: 'google_expired' });
    const late = await googleCode(t, sam);
    now += 2 * 60 * 1000 + 1;
    expect((await post(t.app, '/v1/auth/google/finish', late)).status).toBe(400);
  });

  it('an unknown, repeated or old state never reaches Google', async () => {
    let now = Date.now();
    const t = await googleTestApp({ now: () => now });
    const start = async () => new URL((await t.app.request(`/v1/auth/google/start?app=iphone&challenge=${hash('v')}`)).headers.get('location')!).searchParams.get('state');
    const callback = async (state: string | null) => (await t.app.request(`/v1/auth/google/callback?code=c&state=${state}`)).headers.get('location');
    expect(await callback('made-up')).toBe(`${ORIGIN}/#/google?error=google_expired`);
    const state = await start();
    await callback(state);
    expect(t.google.calls).toHaveLength(1);
    expect(await callback(state)).toBe(`${ORIGIN}/#/google?error=google_expired`);
    const old = await start();
    now += 10 * 60 * 1000 + 1;
    expect(await callback(old)).toBe(`${ORIGIN}/#/google?error=google_expired`);
    expect(t.google.calls).toHaveLength(1);
  });

  it('comes back only to the web app or the iPhone app, with no session in the address', async () => {
    const t = await googleTestApp();
    const web = await visitGoogle(t, sam, 'a');
    expect(web.href.startsWith(`${ORIGIN}/#/google?code=`)).toBe(true);
    const phone = await visitGoogle(t, sam, 'a', 'iphone');
    expect(phone.href).toMatch(/^birdbrain:\/\/google\?code=[\w-]{43}$/);
    expect(t.db!.prepare('SELECT count(*) AS n FROM session').get()).toEqual({ n: 0 });
  });

  it('cancelling, or a failure at Google, says so and logs no detail', async () => {
    const t = await googleTestApp();
    const state = new URL((await t.app.request(`/v1/auth/google/start?app=iphone&challenge=${hash('v')}`)).headers.get('location')!).searchParams.get('state');
    expect((await t.app.request(`/v1/auth/google/callback?error=access_denied&state=${state}`)).headers.get('location')).toBe('birdbrain://google?error=google_cancelled');
    const log = vi.spyOn(console, 'error').mockImplementation(() => {});
    t.google.fail = true;
    expect(paramsOf(await visitGoogle(t, sam, 'v')).get('error')).toBe('google_failed');
    expect(log.mock.calls.flat().join(' ')).toBe('[error] Google sign-in failed: Error');
    log.mockRestore();
  });

  it('believes only Google’s answer for this app and this sign-in', () => {
    const now = Date.now();
    const good = { iss: 'accounts.google.com', aud: CLIENT, exp: now / 1000 + 60, nonce: 'n', sub: '1', email: 'a@gmail.com', email_verified: true };
    const who = (c: Claims) => identityFromClaims({ ...good, ...c }, { clientId: CLIENT, nonce: 'n' }, now);
    expect(who({})).toEqual({ sub: '1', email: 'a@gmail.com', name: '' });
    expect(who({ email: 'a@school.edu', hd: 'school.edu' }).email).toBe('a@school.edu');
    for (const c of [{ iss: 'https://evil.test' }, { aud: 'other' }, { aud: [CLIENT] }, { exp: now / 1000 - 1 }, { exp: undefined }, { nonce: 'other' }, { nonce: undefined }, { sub: '' }, { sub: 5 }]) expect(() => who(c)).toThrow('google_failed');
    // An address Google does not manage, or has not checked, proves nothing about its owner today.
    for (const c of [{ email: 'a@example.com' }, { email: 'a@notgmail.com' }, { email_verified: false }, { email_verified: 'true' }, { email: undefined }, { email: 'a@example.com', hd: '' }]) expect(() => who(c)).toThrow('google_email');
  });

  it('memory stays bounded, and old sign-ins make room', () => {
    let now = 0;
    const flows = new GoogleFlows(() => now);
    const client = { id: CLIENT, redirectUri: 'https://a.test/cb' };
    for (let i = 0; i < MAX_GOOGLE_FLOWS; i++) expect(flows.start('web', 'c', client)).toBeTruthy();
    expect(flows.start('web', 'c', client)).toBeNull();
    now = 11 * 60 * 1000;
    expect(flows.start('web', 'c', client)).toBeTruthy();
  });

  it('the exchange posts the secret to Google’s token address only, and never repeats its answer', async () => {
    const claims = Buffer.from(JSON.stringify({ sub: '1' })).toString('base64url');
    const fetchFn = vi.fn(async () => new Response(JSON.stringify({ id_token: `h.${claims}.s` })));
    const exchange = createGoogleExchange(CLIENT, 'shh', fetchFn as unknown as typeof fetch);
    expect(await exchange({ code: 'c', codeVerifier: 'v', redirectUri: 'https://a.test/cb' })).toEqual({ sub: '1' });
    const [url, init] = fetchFn.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toBe(GOOGLE_TOKEN_URL);
    expect(init.redirect).toBe('error');
    expect(Object.fromEntries(new URLSearchParams(init.body as string))).toEqual({ grant_type: 'authorization_code', code: 'c', code_verifier: 'v', redirect_uri: 'https://a.test/cb', client_id: CLIENT, client_secret: 'shh' });
    fetchFn.mockResolvedValueOnce(new Response('{"error":"shh"}', { status: 400 }));
    await expect(exchange({ code: 'c', codeVerifier: 'v', redirectUri: 'x' })).rejects.toThrow('Google token endpoint answered 400');
  });
});
