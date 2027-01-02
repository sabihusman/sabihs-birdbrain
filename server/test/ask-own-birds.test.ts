import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../src/config.js';
import { birdNames, loadBirdNames } from '../src/labels.js';
import { ADMIN, approvedMember, bearer, buildTestApp, post, signUpAndLogin, type TestApp } from './helpers.js';

const MEMBER_RULES = { ASK_DAILY_PER_USER: undefined, ASK_OWN_BIRDS_ONLY: undefined };
const DEVICE = '11111111-2222-3333-4444-555555555555';
const sync = (t: TestApp, token: string, ...sci: string[]) => post(t.app, '/v1/me/birds/sync', { deviceId: DEVICE, label: 'iPhone', species: sci.map((s) => ({ sci: s, lastSeen: '2026-12-29' })) }, bearer(token));
const ask = (t: TestApp, token: string, species: string, question = 'What does it eat?') => post(t.app, '/v1/ask', { species, question }, bearer(token));

async function setup(opts: Parameters<typeof buildTestApp>[0] = {}) {
  const t = await buildTestApp({ env: MEMBER_RULES, ...opts });
  const admin = await signUpAndLogin(t, ADMIN);
  const sam = await approvedMember(t, admin, 'sam@example.com');
  return { t, admin, sam };
}

describe('Ask is three questions a day, about birds on your own list (DECISIONS.md #229)', () => {
  it('those are the defaults', () => {
    const c = loadConfig({ BETTER_AUTH_SECRET: 'x'.repeat(40), BETTER_AUTH_URL: 'https://a.test', ALLOWED_ORIGINS: 'https://b.test', ADMIN_EMAIL: ADMIN, MAIL_TRANSPORT: 'console' });
    expect([c.ASK_DAILY_PER_USER, c.ASK_DAILY_ADMIN, c.ASK_OWN_BIRDS_ONLY]).toEqual([3, 20, 'true']);
  });

  it('refuses a bird the member has not found, without calling the AI or using up a question', async () => {
    const { t, sam } = await setup();
    const no = await ask(t, sam.token, 'Turdus merula');
    expect(no.status).toBe(403);
    expect(await no.json()).toEqual({ error: 'not_your_bird' });
    await sync(t, sam.token, 'Parus major');
    expect((await ask(t, sam.token, 'Turdus merula')).status).toBe(403);
    expect(t.modelCalls).toHaveLength(0);
    const yes = await ask(t, sam.token, 'Parus major');
    expect(yes.status).toBe(200);
    expect(((await yes.json()) as { left: number }).left).toBe(2);
  });

  it('an answer another member already got is refused too, for a bird this one has not found', async () => {
    const { t, admin, sam } = await setup();
    const alex = await approvedMember(t, admin, 'alex@example.com');
    await sync(t, sam.token, 'Parus major');
    await ask(t, sam.token, 'Parus major');
    expect((await ask(t, alex.token, 'Parus major')).status).toBe(403);
  });

  it('stops after the third question of the day and counts down', async () => {
    const { t, sam } = await setup();
    await sync(t, sam.token, 'Parus major');
    const left: number[] = [];
    for (const q of ['What does it eat?', 'Where does it nest?', 'How big is it?']) left.push(((await (await ask(t, sam.token, 'Parus major', q)).json()) as { left: number }).left);
    expect(left).toEqual([2, 1, 0]);
    const fourth = await ask(t, sam.token, 'Parus major', 'What does its song sound like?');
    expect(fourth.status).toBe(429);
    expect(await fourth.json()).toEqual({ error: 'user_cap' });
    expect(t.modelCalls).toHaveLength(3);
  });

  it('says how many are left before a question is asked, also after signing in again (#248)', async () => {
    const { t, admin, sam } = await setup();
    const left = async (token?: string) => t.app.request('/v1/ask/left', { headers: token ? bearer(token) : {} });
    await sync(t, sam.token, 'Parus major');
    expect(await (await left(sam.token)).json()).toEqual({ left: 3 });
    await ask(t, sam.token, 'Parus major');
    expect(await (await left(sam.token)).json()).toEqual({ left: 2 });
    expect(await (await left(admin)).json()).toEqual({ left: 20 });
    expect((await left()).status).toBe(401);
  });

  it('a bird taken off the list can no longer be asked about', async () => {
    const { t, sam } = await setup();
    await sync(t, sam.token, 'Parus major');
    expect((await ask(t, sam.token, 'Parus major')).status).toBe(200);
    await sync(t, sam.token, 'Turdus merula');
    expect((await ask(t, sam.token, 'Parus major')).status).toBe(403);
  });

  it('the admin may ask about any bird, twenty a day', async () => {
    const { t, admin } = await setup();
    const res = await ask(t, admin, 'Turdus merula');
    expect(res.status).toBe(200);
    expect(((await res.json()) as { left: number }).left).toBe(19);
  });

  it('knows a renamed bird by either model\u2019s name', async () => {
    const { t, sam } = await setup({ birdNames: birdNames({ 'Parus oldus': 'Parus major' }) });
    await sync(t, sam.token, 'Turdus merula');
    expect((await ask(t, sam.token, 'Parus major')).status).toBe(403);
    t.db!.prepare('INSERT INTO shared_species (user_id, scientific, last_seen) VALUES (?, ?, ?)').run(sam.id, 'Parus oldus', '2026-12-29');
    expect((await ask(t, sam.token, 'Parus major')).status).toBe(200);
  });

  it('reads the real list of renamed birds', () => {
    const names = loadBirdNames(join(import.meta.dirname, '../../public/models/birdnet-v3.0/v24-names.json'));
    expect(names('Astur cooperii')).toContain('Accipiter cooperii');
    expect(names('Accipiter cooperii')).toContain('Astur cooperii');
    expect(names('Turdus merula')).toEqual(['Turdus merula']);
    expect(loadBirdNames('/nowhere.json')('Astur cooperii')).toEqual(['Astur cooperii']);
  });
});
