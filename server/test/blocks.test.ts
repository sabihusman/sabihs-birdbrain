import { describe, expect, it } from 'vitest';
import type { Mailer } from '../src/mailer.js';
import { ADMIN, approvedMember, bearer, buildTestApp, get, post, rowsReferencing, signUpAndLogin, type TestApp } from './helpers.js';

type List = { friends: Array<{ id: string; name: string }>; invites: Array<{ id: string }>; blocked: Array<{ id: string; name: string }> };
const list = async (t: TestApp, token: string) => (await (await get(t.app, '/v1/friends', bearer(token))).json()) as List;
const invite = (t: TestApp, token: string, email: string) => post(t.app, '/v1/friends/invite', { email }, bearer(token));
const block = (t: TestApp, token: string, body: unknown) => post(t.app, '/v1/blocks', body, bearer(token));

async function setup() {
  const t = await buildTestApp();
  const admin = await signUpAndLogin(t, ADMIN);
  const sam = await approvedMember(t, admin, 'sam@example.com');
  const alex = await approvedMember(t, admin, 'alex@example.com');
  return { t, sam, alex };
}

describe('blocking and reporting (DECISIONS.md #230)', () => {
  it('ends a friendship both ways, stops new invites both ways, and tells the blocked person nothing', async () => {
    const { t, sam, alex } = await setup();
    await invite(t, sam.token, 'alex@example.com');
    await post(t.app, `/v1/friends/invites/${(await list(t, alex.token)).invites[0]!.id}/accept`, {}, bearer(alex.token));
    t.mailer.sent.length = 0;
    expect((await block(t, alex.token, { kind: 'friend', id: sam.id })).status).toBe(200);
    expect((await list(t, alex.token)).blocked.map((b) => b.id)).toEqual([sam.id]);
    expect(await list(t, sam.token)).toMatchObject({ friends: [], blocked: [] });
    for (const [from, to] of [[sam, 'alex@example.com'], [alex, 'sam@example.com']] as const) {
      const res = await invite(t, from.token, to);
      expect(await res.json()).toMatchObject({ message: 'Invite sent' });
    }
    expect((await list(t, alex.token)).invites).toEqual([]);
    expect((await list(t, sam.token)).invites).toEqual([]);
    expect(t.mailer.sent).toHaveLength(0);
    // Only the person who blocked can lift it.
    await post(t.app, `/v1/blocks/${alex.id}/remove`, {}, bearer(sam.token));
    expect((await list(t, alex.token)).blocked).toHaveLength(1);
    await post(t.app, `/v1/blocks/${sam.id}/remove`, {}, bearer(alex.token));
    expect((await list(t, alex.token)).blocked).toEqual([]);
    await invite(t, sam.token, 'alex@example.com');
    expect((await list(t, alex.token)).invites).toHaveLength(1);
  });

  it('a report from an invite blocks its sender and mails only the admin', async () => {
    const { t, sam, alex } = await setup();
    await invite(t, sam.token, 'alex@example.com');
    const id = (await list(t, alex.token)).invites[0]!.id;
    t.mailer.sent.length = 0;
    expect((await block(t, alex.token, { kind: 'invite', id, report: 'name' })).status).toBe(200);
    expect(t.mailer.sent.map((m) => m.to)).toEqual([ADMIN]);
    expect(t.mailer.sent[0]!.text).toContain('sam@example.com');
    expect(t.mailer.sent[0]!.text).toContain('an offensive name');
    expect((await list(t, alex.token)).invites).toEqual([]);
  });

  it('refuses strangers, other people\u2019s invites, unknown reasons and anyone signed out', async () => {
    const { t, sam, alex } = await setup();
    await invite(t, sam.token, 'alex@example.com');
    const id = (await list(t, alex.token)).invites[0]!.id;
    expect((await block(t, alex.token, { kind: 'friend', id: sam.id })).status).toBe(404);
    expect((await block(t, sam.token, { kind: 'invite', id })).status).toBe(404);
    expect((await block(t, alex.token, { kind: 'invite', id, report: 'spite' })).status).toBe(400);
    expect((await post(t.app, '/v1/blocks', { kind: 'invite', id })).status).toBe(401);
  });

  it('keeps the block when the report\u2019s mail fails, and says so', async () => {
    const { t, sam, alex } = await setup();
    await invite(t, sam.token, 'alex@example.com');
    const id = (await list(t, alex.token)).invites[0]!.id;
    (t.mailer as unknown as Mailer).send = async () => {
      throw new Error('smtp down');
    };
    const res = await block(t, alex.token, { kind: 'invite', id, report: 'other' });
    expect(res.status).toBe(502);
    expect(await res.json()).toEqual({ error: 'report_not_sent' });
    expect((await list(t, alex.token)).blocked).toHaveLength(1);
  });

  it('deleting either account removes the block', async () => {
    const { t, sam, alex } = await setup();
    await invite(t, sam.token, 'alex@example.com');
    await block(t, alex.token, { kind: 'invite', id: (await list(t, alex.token)).invites[0]!.id });
    await post(t.app, '/v1/me/delete', { password: 'correct horse battery staple', confirm: 'DELETE' }, bearer(sam.token));
    expect(rowsReferencing(t.db!, sam.id, 'sam@example.com')).toEqual([]);
    expect((await list(t, alex.token)).blocked).toEqual([]);
  });
});
