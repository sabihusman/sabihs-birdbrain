import { describe, expect, it } from 'vitest';
import { answerCacheKey } from '../src/answer-cache.js';
import type { EbirdSource } from '../src/ebird.js';
import { ADMIN, approvedMember, bearer, buildTestApp, ORIGIN, post, signUpAndLogin, testConfig } from './helpers.js';

/** Which apps may use eBird (DECISIONS.md #237). The website sends its Origin; the iPhone app sends none. */

const SPECIES = 'Turdus merula';

async function setup(ebirdFor?: string) {
  let calls = 0;
  const ebird: EbirdSource = {
    speciesCode: async () => (calls++, 'eurbla'),
    recentInRegion: async () => (calls++, [{ locality: 'Big Creek', date: '2026-12-20', count: 2 }]),
    recentNearby: async () => (calls++, [{ locality: 'Big Creek', date: '2026-12-20', count: 2 }]),
  };
  const t = await buildTestApp({ ebird, env: ebirdFor === undefined ? {} : { EBIRD_FOR: ebirdFor }, limits: { ipPerWindow: 10_000, emailPerWindow: 10_000 } });
  const { token } = await approvedMember(t, await signUpAndLogin(t, ADMIN), 'alex@example.com');
  const iphone = (path: string, body?: unknown) =>
    t.app.request(path, { method: body ? 'POST' : 'GET', headers: { 'content-type': 'application/json', ...bearer(token) }, body: body ? JSON.stringify(body) : undefined });
  return { t, token, iphone, calls: () => calls };
}

const question = { species: SPECIES, question: 'Is it common near me?', region: 'US-IA', near: { lat: 41.7, lon: -93.7 } };

describe('the eBird switch', () => {
  it('is off everywhere unless told otherwise (DECISIONS.md #247)', () => {
    expect([...testConfig().ebirdFor]).toEqual([]);
  });

  it('can be on for the website alone', async () => {
    const { t, token, iphone, calls } = await setup('web');
    expect(await (await iphone('/v1/ai-services')).json()).toMatchObject({ ebird: false });
    expect(await (await t.app.request('/v1/ai-services', { headers: { origin: ORIGIN } })).json()).toMatchObject({ ebird: true });
    expect((await iphone('/v1/nearby-reports', { species: SPECIES, lat: 41.7, lon: -93.7 })).status).toBe(503);

    // The website first, so its answer is in the cache when the iPhone asks the same thing.
    const web = (await (await post(t.app, '/v1/ask', question, bearer(token))).json()) as { sources: Array<{ name: string }> };
    expect(web.sources.map((s) => s.name)).toContain('eBird');
    const before = calls();
    const phone = (await (await iphone('/v1/ask', question)).json()) as { cached?: boolean; sources: Array<{ name: string }> };
    expect(phone.cached).toBeUndefined();
    expect(phone.sources.map((s) => s.name)).not.toContain('eBird');
    expect(calls()).toBe(before);
    expect(t.modelCalls.length).toBe(2);
    expect(JSON.stringify(t.modelCalls[0])).toContain('Big Creek');
    expect(JSON.stringify(t.modelCalls[1])).not.toContain('Big Creek');
  });

  it('can be turned on for the iPhone app, and off for both', async () => {
    const on = await setup('web, ios');
    expect(await (await on.iphone('/v1/ai-services')).json()).toMatchObject({ ebird: true });
    expect((await on.iphone('/v1/nearby-reports', { species: SPECIES, lat: 41.7, lon: -93.7 })).status).toBe(200);
    const off = await setup('');
    const web = (await (await post(off.t.app, '/v1/ask', question, bearer(off.token))).json()) as { sources: Array<{ name: string }> };
    expect(web.sources.map((s) => s.name)).not.toContain('eBird');
    expect(off.calls()).toBe(0);
  });

  it('refuses a typo, and keeps answers with and without eBird apart', () => {
    expect(() => testConfig({ EBIRD_FOR: 'iphone' })).toThrow(/EBIRD_FOR/);
    expect(answerCacheKey(SPECIES, 'Hi there', { ebird: false })).not.toBe(answerCacheKey(SPECIES, 'Hi there', { ebird: true }));
    expect(answerCacheKey(SPECIES, 'Hi there', { ebird: true })).toBe(answerCacheKey(SPECIES, 'Hi there')); // answers kept before the switch still count
  });
});
