import { describe, expect, it } from 'vitest';
import { createProviderChain } from '../src/providers/index.js';
import { buildTestApp, get, testConfig } from './helpers.js';

const keys = { ANTHROPIC_API_KEY: 'k', ANTHROPIC_MODEL: 'm', GEMINI_API_KEY: 'g' };

describe('Ask never uses Gemini (DECISIONS.md #246)', () => {
  it('leaves it out of an order that names it, as the live server\u2019s does', async () => {
    const env = { ...keys, AI_PROVIDER_ORDER: 'anthropic,gemini', ALLOW_GEMINI: undefined };
    expect(testConfig(env).providerOrder).toEqual(['anthropic']);
    const t = await buildTestApp({ env });
    expect(await (await get(t.app, '/v1/ai-services')).json()).toMatchObject({ services: ['Anthropic Claude'] });
  });
  it('is Claude when nothing is set, and no AI at all when only Gemini is named', () => {
    expect(testConfig({ ...keys, AI_PROVIDER_ORDER: undefined, ALLOW_GEMINI: undefined }).providerOrder).toEqual(['anthropic']);
    expect(createProviderChain(testConfig({ ...keys, AI_PROVIDER_ORDER: 'gemini', ALLOW_GEMINI: undefined }), { log: () => undefined })).toBeNull();
  });
  it('comes back only with ALLOW_GEMINI=true', () => {
    expect(testConfig({ ...keys, AI_PROVIDER_ORDER: 'anthropic,gemini', ALLOW_GEMINI: 'true' }).providerOrder).toEqual(['anthropic', 'gemini']);
  });
});
