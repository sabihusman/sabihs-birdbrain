import { createHash, generateKeyPairSync, randomBytes, verify } from 'node:crypto';
import { describe, expect, it, vi } from 'vitest';
import { APPLE_REVOKE_URL, APPLE_TOKEN_URL, appleClientSecret, appleKeys, applePrivateKey, createAppleService, identityFromAppleClaims, type AppleService } from '../src/apple-sign-in.js';
import { loadConfig } from '../src/config.js';
import { ADMIN, approvedMember, bearer, buildTestApp, get, post, rowsReferencing, signUpAndLogin, type TestApp } from './helpers.js';

/** "Sign in with Apple" (DECISIONS.md #232). Apple is played by `fake` below: nothing here reaches the network. */
const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const PEM = privateKey.export({ type: 'pkcs8', format: 'pem' }) as string;
const CLIENT = 'com.sabihusman.Birdbrain';
const ENV = { APPLE_TEAM_ID: 'TEAM123456', APPLE_KEY_ID: 'KEY1234567', APPLE_PRIVATE_KEY: Buffer.from(PEM).toString('base64') };
const hash = (v: string) => createHash('sha256').update(v).digest('hex');
type Claims = Record<string, unknown>;

async function setup(opts: Parameters<typeof buildTestApp>[0] = {}) {
  const fake = { claims: {} as Claims, nonce: '', refreshToken: 'refresh-1' as string | null, revoked: [] as string[], fail: false };
  const apple: AppleService = {
    exchange: async () => {
      if (fake.fail) throw new Error('secret detail that must not be logged');
      return { claims: { iss: 'https://appleid.apple.com', aud: CLIENT, exp: Date.now() / 1000 + 600, nonce: hash(fake.nonce), email_verified: 'true', ...fake.claims }, refreshToken: fake.refreshToken };
    },
    revoke: async (t) => {
      if (fake.fail) throw new Error('down');
      fake.revoked.push(t);
    },
  };
  const t = await buildTestApp({ ...opts, env: { ...ENV, ...opts.env }, apple });
  return { t, fake };
}
type Fake = Awaited<ReturnType<typeof setup>>['fake'];
const proof = (fake: Fake, claims: Claims) => {
  fake.claims = claims;
  fake.nonce = randomBytes(32).toString('base64url');
  return { code: 'from-apple', nonce: fake.nonce };
};
const finish = (t: TestApp, fake: Fake, claims: Claims, name?: string) => post(t.app, '/v1/auth/apple/finish', { ...proof(fake, claims), ...(name ? { name } : {}) });
const sam = { sub: '000123.abc', email: 'x7k2@privaterelay.appleid.com' };

describe('Apple keys and tokens', () => {
  it('signs a short-lived secret Apple can check, from the file or its base64, and never shows a bad key', () => {
    const k = appleKeys(loadConfig({ BETTER_AUTH_SECRET: 'x'.repeat(40), BETTER_AUTH_URL: 'https://a.test', ALLOWED_ORIGINS: 'https://b.test', ADMIN_EMAIL: ADMIN, MAIL_TRANSPORT: 'console', ...ENV }))!;
    const [h, p, s] = appleClientSecret(k, 1_000_000).split('.');
    const read = (v: string) => JSON.parse(Buffer.from(v, 'base64url').toString()) as Claims;
    expect(read(h!)).toEqual({ alg: 'ES256', kid: 'KEY1234567' });
    expect(read(p!)).toEqual({ iss: 'TEAM123456', iat: 1000, exp: 1300, aud: 'https://appleid.apple.com', sub: CLIENT });
    expect(verify('sha256', Buffer.from(`${h}.${p}`), { key: publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(s!, 'base64url'))).toBe(true);
    expect(applePrivateKey(PEM).type).toBe('private');
    expect(() => applePrivateKey('hunter2')).toThrow(/^Invalid configuration: APPLE_PRIVATE_KEY is not/);
  });

  it('needs all three values', () => {
    const base = { BETTER_AUTH_SECRET: 'x'.repeat(40), BETTER_AUTH_URL: 'https://a.test', ALLOWED_ORIGINS: 'https://b.test', ADMIN_EMAIL: ADMIN, MAIL_TRANSPORT: 'console' };
    expect(appleKeys(loadConfig(base))).toBeNull();
    expect(() => loadConfig({ ...base, APPLE_TEAM_ID: 'TEAM123456' })).toThrow(/go together/);
  });

  it('asks Apple the way its documentation says, and keeps answers out of errors', async () => {
    const calls: Array<{ url: string; body: URLSearchParams }> = [];
    const idToken = `h.${Buffer.from(JSON.stringify({ sub: 'a' })).toString('base64url')}.s`;
    const k = { teamId: 'TEAM123456', keyId: 'KEY1234567', clientId: CLIENT, key: privateKey };
    const svc = createAppleService(k, async (url, init) => {
      calls.push({ url: String(url), body: new URLSearchParams(String(init?.body)) });
      return new Response(JSON.stringify({ id_token: idToken, refresh_token: 'r' }));
    });
    expect(await svc.exchange('c')).toEqual({ claims: { sub: 'a' }, refreshToken: 'r' });
    await svc.revoke('r');
    expect(calls.map((c) => c.url)).toEqual([APPLE_TOKEN_URL, APPLE_REVOKE_URL]);
    expect(Object.fromEntries(calls[0]!.body)).toMatchObject({ client_id: CLIENT, code: 'c', grant_type: 'authorization_code' });
    expect(Object.fromEntries(calls[1]!.body)).toMatchObject({ token: 'r', token_type_hint: 'refresh_token' });
    await expect(createAppleService(k, async () => new Response('token=secret', { status: 400 })).exchange('c')).rejects.toThrow('Apple answered 400');
  });

  it('believes only a fresh token for this app with a proven address', () => {
    const good = { iss: 'https://appleid.apple.com', aud: CLIENT, exp: 2000, nonce: hash('n'), sub: 's', email: 'A@B.test', email_verified: true };
    const read = (c: Claims) => identityFromAppleClaims({ ...good, ...c }, { clientId: CLIENT, nonce: 'n' }, 'Sam', 1_000_000);
    expect(read({})).toEqual({ sub: 's', email: 'a@b.test', name: 'Sam' });
    for (const bad of [{ iss: 'https://evil.test' }, { aud: 'com.other' }, { exp: 1000 }, { nonce: 'other' }, { sub: '' }]) expect(() => read(bad), JSON.stringify(bad)).toThrow('apple_failed');
    for (const bad of [{ email: undefined }, { email_verified: 'false' }]) expect(() => read(bad)).toThrow('apple_email');
  });
});

describe('Sign in with Apple', () => {
  it('is off, with no button, until the key is set', async () => {
    const t = await buildTestApp();
    expect(await (await get(t.app, '/v1/auth/options')).json()).toEqual({ google: false, apple: false });
    expect((await post(t.app, '/v1/auth/apple/finish', { code: 'c', nonce: 'a'.repeat(43) })).status).toBe(404);
    const { t: on } = await setup();
    expect(await (await get(on.app, '/v1/auth/options')).json()).toEqual({ google: false, apple: true });
  });

  it('makes one account per person, also with a hidden address, and opens it again later', async () => {
    const { t, fake } = await setup();
    await signUpAndLogin(t, ADMIN);
    const first = (await (await finish(t, fake, sam, 'Sam Rivers')).json()) as { token: string; user: { id: string; name: string; email: string } };
    expect(first.user).toMatchObject({ name: 'Sam Rivers', email: sam.email, status: 'pending' });
    // Apple gives the name only once; it stays.
    const again = (await (await finish(t, fake, sam)).json()) as typeof first;
    expect(again.user).toMatchObject({ id: first.user.id, name: 'Sam Rivers' });
    expect(await (await get(t.app, '/v1/me/sign-in', bearer(again.token))).json()).toEqual({ password: false, google: false, apple: true });
  });

  it('opens an existing account with the same proven address and tells its owner', async () => {
    const { t, fake } = await setup();
    const admin = await signUpAndLogin(t, ADMIN);
    const alex = await approvedMember(t, admin, 'alex@example.com');
    t.mailer.sent.length = 0;
    const res = (await (await finish(t, fake, { sub: 'a1', email: 'alex@example.com' })).json()) as { user: { id: string; status: string } };
    expect(res.user).toMatchObject({ id: alex.id, status: 'approved' });
    expect(t.mailer.sent.map((m) => m.subject)).toEqual(['Apple sign-in was added to your Birdbrain account']);
  });

  it('still asks the admin for the emailed code', async () => {
    const { t, fake } = await setup();
    await signUpAndLogin(t, ADMIN);
    expect(await (await finish(t, fake, { sub: 'boss', email: ADMIN })).json()).toMatchObject({ email: ADMIN, challenge: expect.any(String) });
  });

  it('refuses a wrong nonce or a failure at Apple, and logs no detail', async () => {
    const { t, fake } = await setup();
    const log = vi.spyOn(console, 'error').mockImplementation(() => undefined);
    const p = proof(fake, sam);
    fake.nonce = 'someone else';
    expect(await (await post(t.app, '/v1/auth/apple/finish', p)).json()).toEqual({ error: 'apple_failed' });
    fake.fail = true;
    expect((await finish(t, fake, sam)).status).toBe(400);
    expect(log.mock.calls.flat().join(' ')).not.toContain('secret detail');
    log.mockRestore();
  });

  it('deletes the account after a fresh Apple sign-in and revokes it at Apple, even when that fails', async () => {
    const { t, fake } = await setup();
    await signUpAndLogin(t, ADMIN);
    const { token, user } = (await (await finish(t, fake, sam, 'Sam')).json()) as { token: string; user: { id: string } };
    expect(await (await post(t.app, '/v1/me/delete', { apple: proof(fake, { ...sam, sub: 'other' }), confirm: 'DELETE' }, bearer(token))).json()).toEqual({ error: 'wrong_apple_account' });
    fake.refreshToken = 'refresh-2';
    expect((await post(t.app, '/v1/me/delete', { apple: proof(fake, sam), confirm: 'DELETE' }, bearer(token))).status).toBe(200);
    expect(fake.revoked).toEqual(['refresh-2']);
    expect(rowsReferencing(t.db!, user.id, sam.email)).toEqual([]);
  });

  it('revokes it too when the admin deletes the user', async () => {
    const { t, fake } = await setup();
    const admin = await signUpAndLogin(t, ADMIN);
    const { user } = (await (await finish(t, fake, sam, 'Sam')).json()) as { user: { id: string } };
    expect((await post(t.app, `/v1/admin/users/${user.id}/delete`, { confirm: sam.email }, bearer(admin))).status).toBe(200);
    expect(fake.revoked).toEqual(['refresh-1']);
  });
});
