import { describe, expect, it } from 'vitest';
import { MAX_OBSERVATIONS, taxonomyMap, type EbirdObservation, type EbirdSource } from '../src/ebird.js';
import { ADMIN, approvedMember, bearer, buildTestApp, post, signUpAndLogin } from './helpers.js';

/** `/v1/nearby-reports` (DECISIONS.md #220): a count and a day from eBird, for "How sure is it?". */

const ROBINISH = 'Turdus merula';
const at = { lat: 41.7, lon: -93.7 };
const seen = (date: string): EbirdObservation => ({ locality: 'Secret Creek', date, count: 2 });

async function setup(over: Partial<EbirdSource> = {}, limits = {}) {
  const asked: unknown[] = [];
  const ebird: EbirdSource = {
    speciesCode: async (name) => (name === ROBINISH ? 'eurbla' : name === 'Great Tit' ? 'gretit1' : null),
    recentInRegion: async () => [],
    recentNearby: async (...a) => (asked.push(a.slice(0, 3)), [seen('2026-12-03'), seen('2026-12-20'), { ...seen('unknown date') }]),
    ...over,
  };
  const t = await buildTestApp({ env: { EBIRD_FOR: 'web,ios' }, ebird, limits: { ipPerWindow: 10_000, emailPerWindow: 10_000, ...limits } });
  const admin = await signUpAndLogin(t, ADMIN);
  const alex = await approvedMember(t, admin, 'alex@example.com');
  return { t, asked, token: alex.token };
}

describe('nearby reports', () => {
  it('answers with how many places and the latest day, never where', async () => {
    const { t, asked, token } = await setup();
    const r = await post(t.app, '/v1/nearby-reports', { species: ROBINISH, ...at }, bearer(token));
    expect(r.status).toBe(200);
    const text = await r.text();
    expect(JSON.parse(text)).toEqual({ listed: true, places: 3, more: false, latest: '2026-12-20', days: 30, km: 50, url: 'https://ebird.org/species/eurbla' });
    expect(text).not.toContain('Secret');
    expect(asked).toEqual([['eurbla', 41.7, -93.7]]);
  });

  it('finds a renamed bird by its English name, and says when eBird does not know a name', async () => {
    const { t, token } = await setup();
    expect(await (await post(t.app, '/v1/nearby-reports', { species: 'Parus major', ...at }, bearer(token))).json()).toMatchObject({ listed: true, url: 'https://ebird.org/species/gretit1' });
    expect(await (await post(t.app, '/v1/nearby-reports', { species: 'Haemorhous mexicanus', ...at }, bearer(token))).json()).toMatchObject({ listed: false, places: 0 });
    expect(taxonomyMap([{ sciName: 'Troglodytes hiemalis', comName: 'Winter Wren', speciesCode: 'winwre3', category: 'species' }])).toEqual({ 'troglodytes hiemalis': 'winwre3', 'winter wren': 'winwre3' });
  });

  it('says there may be more when the list is full, and none is an answer too', async () => {
    const full = await setup({ recentNearby: async () => Array.from({ length: MAX_OBSERVATIONS }, () => seen('2026-12-01')) });
    expect(await (await post(full.t.app, '/v1/nearby-reports', { species: ROBINISH, ...at }, bearer(full.token))).json()).toMatchObject({ places: MAX_OBSERVATIONS, more: true });
    const none = await setup({ recentNearby: async () => [] });
    expect(await (await post(none.t.app, '/v1/nearby-reports', { species: ROBINISH, ...at }, bearer(none.token))).json()).toMatchObject({ listed: true, places: 0, latest: null });
  });

  it('is for members, takes only a rounded place and a known bird, and is limited', async () => {
    const { t, asked, token } = await setup({}, { reportsPerMinute: 6 });
    expect((await post(t.app, '/v1/nearby-reports', { species: ROBINISH, ...at })).status).toBe(401);
    const pending = await signUpAndLogin(t, 'wait@example.com');
    expect((await post(t.app, '/v1/nearby-reports', { species: ROBINISH, ...at }, bearer(pending))).status).toBe(403);
    for (const bad of [{ species: ROBINISH, lat: 41.6731, lon: -93.7 }, { species: ROBINISH, lat: 91, lon: 0 }, { species: 'Nope nope', ...at }, { species: ROBINISH, ...at, note: 'x' }, { species: ROBINISH }]) {
      expect((await post(t.app, '/v1/nearby-reports', bad, bearer(token))).status).toBe(400);
    }
    expect(asked).toEqual([]);
    expect((await post(t.app, '/v1/nearby-reports', { species: ROBINISH, ...at }, bearer(token))).status).toBe(200);
    expect((await post(t.app, '/v1/nearby-reports', { species: ROBINISH, ...at }, bearer(token))).status).toBe(429);
  });

  it('says so when eBird is down or not set up', async () => {
    const down = await setup({ recentNearby: async () => { throw new Error('eBird responded 503'); } });
    expect((await post(down.t.app, '/v1/nearby-reports', { species: ROBINISH, ...at }, bearer(down.token))).status).toBe(502);
    const t = await buildTestApp();
    const admin = await signUpAndLogin(t, ADMIN);
    const sam = await approvedMember(t, admin, 'sam@example.com');
    expect((await post(t.app, '/v1/nearby-reports', { species: ROBINISH, ...at }, bearer(sam.token))).status).toBe(503);
  });
});
