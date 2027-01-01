import { describe, expect, it } from 'vitest';
import { loadConfig } from '../src/config.js';
import { ADMIN, approveByEmail, bearer, buildTestApp, codeFrom, get, post, signUpAndLogin, type TestApp } from './helpers.js';

const limits = { ipPerWindow: 10_000, emailPerWindow: 10_000 };
const open = (env: Record<string, string> = {}) => buildTestApp({ limits, env: { NEW_ACCOUNTS: 'open', ...env } });
const statusOf = async (t: TestApp, token: string) => ((await (await get(t.app, '/v1/me', bearer(token))).json()) as { user: { status: string } }).user.status;
const idOf = (t: TestApp, email: string) => (t.db!.prepare('SELECT id FROM user WHERE email = ?').get(email) as { id: string }).id;

describe('new accounts open once their email is confirmed (DECISIONS.md #244)', () => {
  it('is what the server does unless told otherwise', () => {
    const base = { BETTER_AUTH_SECRET: 'x'.repeat(40), BETTER_AUTH_URL: 'https://a.test', ALLOWED_ORIGINS: 'https://b.test', ADMIN_EMAIL: ADMIN, MAIL_TRANSPORT: 'console' };
    expect(loadConfig(base).NEW_ACCOUNTS).toBe('open');
    expect(() => loadConfig({ ...base, NEW_ACCOUNTS: 'closed' })).toThrow(/NEW_ACCOUNTS/);
  });

  it('not before the code: the account waits and member features stay shut', async () => {
    const t = await open();
    const { challenge } = (await (await post(t.app, '/v1/auth/signup', { email: 'new@example.com', password: 'correct horse battery staple' })).json()) as { challenge: string };
    const stored = () => t.db!.prepare("SELECT status, emailVerified FROM user WHERE email = 'new@example.com'").get() as { status: string; emailVerified: number };
    expect(stored().status).toBe('pending');
    const wrong = codeFrom(t.mailer, 'new@example.com') === '000000' ? '000001' : '000000';
    expect((await post(t.app, '/v1/auth/verify', { challenge, code: wrong })).status).toBe(401);
    expect(stored().status).toBe('pending');

    const ok = await post(t.app, '/v1/auth/verify', { challenge, code: codeFrom(t.mailer, 'new@example.com') });
    const body = (await ok.json()) as { token: string; user: { status: string; role: string } };
    expect(body.user).toMatchObject({ status: 'approved', role: 'member' });
    expect((await get(t.app, '/v1/me/birds', bearer(body.token))).status).toBe(200);
    expect((await get(t.app, '/v1/admin/users', bearer(body.token))).status).toBe(403);
  });

  it('tells the admin, and sends the person no "waiting" mail', async () => {
    const t = await open();
    await signUpAndLogin(t, 'new@example.com');
    expect(t.mailer.last(ADMIN)).toMatchObject({ subject: 'New Birdbrain member' });
    expect(t.mailer.last(ADMIN)!.text).toContain('new@example.com confirmed their email');
    expect(t.mailer.sent.filter((m) => m.to === 'new@example.com').map((m) => m.subject).join()).not.toMatch(/waiting/);
  });

  it('lets in someone who was already waiting, the next time the app asks', async () => {
    const t = await open();
    const token = await signUpAndLogin(t, 'early@example.com');
    t.db!.prepare("UPDATE user SET status = 'pending' WHERE email = 'early@example.com'").run();
    expect(await statusOf(t, token)).toBe('approved');
  });

  it('a disabled or rejected account stays out, whatever it tries', async () => {
    const t = await open();
    const admin = await signUpAndLogin(t, ADMIN);
    for (const [email, action] of [['a@example.com', 'disable'], ['b@example.com', 'reject']] as const) {
      const token = await signUpAndLogin(t, email);
      await post(t.app, `/v1/admin/users/${idOf(t, email)}/${action}`, {}, bearer(admin));
      expect((await get(t.app, '/v1/me', bearer(token))).status).toBe(401);
      expect((await post(t.app, '/v1/auth/login', { email, password: 'correct horse battery staple' })).status).not.toBe(200);
      const row = t.db!.prepare('SELECT status FROM user WHERE email = ?').get(email) as { status: string };
      expect(row.status).toBe(action === 'disable' ? 'disabled' : 'rejected');
    }
  });

  it('an invited person is a friend as soon as their email is confirmed', async () => {
    const t = await open();
    const alex = await signUpAndLogin(t, 'alex@example.com');
    await post(t.app, '/v1/friends/invite', { email: 'robin@example.com' }, bearer(alex));
    const invite = decodeURIComponent(t.mailer.last('robin@example.com')!.text.match(/invite=([A-Za-z0-9_%-]+)/)![1]);
    const { challenge } = (await (await post(t.app, '/v1/auth/signup', { email: 'robin@example.com', password: 'correct horse battery staple', name: 'Robin', invite, shareWithInviter: false })).json()) as { challenge: string };
    await post(t.app, '/v1/auth/verify', { challenge, code: codeFrom(t.mailer, 'robin@example.com') });
    const { friends } = (await (await get(t.app, '/v1/friends', bearer(alex))).json()) as { friends: Array<{ name: string }> };
    expect(friends.map((f) => f.name)).toEqual(['Robin']);
  });

  it('invite mails to strangers stop at the day’s number for everyone together, even after an account is deleted', async () => {
    const t = await open({ JOIN_INVITES_DAILY_GLOBAL: '2' });
    const one = await signUpAndLogin(t, 'one@example.com');
    const two = await signUpAndLogin(t, 'two@example.com');
    expect((await post(t.app, '/v1/friends/invite', { email: 's1@example.com' }, bearer(one))).status).toBe(200);
    expect((await post(t.app, '/v1/friends/invite', { email: 's2@example.com' }, bearer(one))).status).toBe(200);
    expect((await post(t.app, '/v1/me/delete', { confirm: 'DELETE', password: 'correct horse battery staple' }, bearer(one))).status).toBe(200);
    expect((await post(t.app, '/v1/friends/invite', { email: 's3@example.com' }, bearer(two))).status).toBe(429);
    expect(t.mailer.last('s3@example.com')).toBeFalsy();
  });

  it('NEW_ACCOUNTS=approval brings approval by hand back', async () => {
    const t = await open({ NEW_ACCOUNTS: 'approval' });
    const admin = await signUpAndLogin(t, ADMIN);
    const token = await signUpAndLogin(t, 'new@example.com');
    expect(await statusOf(t, token)).toBe('pending');
    expect((await get(t.app, '/v1/me/birds', bearer(token))).status).toBe(403);
    await approveByEmail(t, admin, 'new@example.com');
    expect(t.mailer.last('new@example.com')!.subject).toBe('Your Birdbrain account is approved');
  });
});
