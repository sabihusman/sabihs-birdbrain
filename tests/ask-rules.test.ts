import { readFileSync } from 'node:fs';
import { describe, expect, it, vi } from 'vitest';
import { ApiError, type ApiClient } from '../src/api/client';
import { askConsent, giveAskConsent, needsAskConsent, withdrawAskConsent } from '../src/app/ask-consent';
import { ASK_PER_DAY, askLeftText, askNotFoundText, CONSENT_ALLOW, consentLines, sendQuestion } from '../src/ui/components/ask-common';
import { blockLines } from '../src/ui/components/friends-panel';

const memory = () => {
  const m = new Map<string, string>();
  return { getItem: (k: string) => m.get(k) ?? null, setItem: (k: string, v: string) => void m.set(k, v), removeItem: (k: string) => void m.delete(k) } as unknown as Storage;
};
const bird = { scientific: 'Turdus merula', common: 'Eurasian Blackbird' } as Parameters<typeof sendQuestion>[2];

describe('permission before a question goes to an AI company (DECISIONS.md #229)', () => {
  it('is asked once per account, again for a company not named before, and can be taken back', () => {
    const s = memory();
    const two = ['Anthropic Claude', 'Google Gemini'];
    expect(needsAskConsent('a', two, s)).toBe(true);
    giveAskConsent('a', two, s);
    expect(needsAskConsent('a', two, s)).toBe(false);
    expect(needsAskConsent('a', ['Google Gemini'], s)).toBe(false);
    expect(needsAskConsent('a', null, s)).toBe(false); // offline: the yes still stands
    expect(needsAskConsent('b', two, s)).toBe(true);
    expect(needsAskConsent('a', [...two, 'Ollama Cloud'], s)).toBe(true);
    withdrawAskConsent('a', s);
    expect(askConsent('a', s)).toBeNull();
    expect(needsAskConsent('a', two, s)).toBe(true);
  });
  it('names the companies and what they do and do not get', () => {
    const text = consentLines(['Anthropic Claude', 'Google Gemini']).join(' ');
    for (const part of ['Anthropic Claude', 'Google Gemini', 'your question', 'state or province', 'don’t get your name, email, recordings or exact position']) expect(text).toContain(part);
    // One tap says both: 18 or over, and yes (DECISIONS.md #246).
    expect(text).toContain('Asking is for people 18 and over.');
    expect(CONSENT_ALLOW).toBe('I’m 18 or over. Allow');
  });
  it('a yes from before the age was asked no longer counts (DECISIONS.md #246)', () => {
    const s = memory();
    s.setItem('birdbrain.ask-consent.v1:a', JSON.stringify(['Anthropic Claude']));
    expect(needsAskConsent('a', ['Anthropic Claude'], s)).toBe(true);
  });
});

describe('three questions a day about your own birds (DECISIONS.md #229)', () => {
  it('the number in the app is the server\u2019s', () => {
    // Read as text: the web app's checks run without the server's packages.
    const config = readFileSync(new URL('../server/src/config.ts', import.meta.url), 'utf8');
    expect(/ASK_DAILY_PER_USER: .*default\((\d+)\)/.exec(config)?.[1]).toBe(String(ASK_PER_DAY));
  });
  it('counts down in words', () => {
    expect([undefined, 19, 2, 1, 0].map(askLeftText)).toEqual([null, null, '2 questions left today.', '1 question left today.', 'That was your last question for today.']);
    expect(askNotFoundText('Dovekie')).toContain('Once Birdbrain hears a Dovekie for you');
  });
  it('sends the list and tries once more for a bird found a moment ago; other refusals stand', async () => {
    const ask = vi.fn().mockRejectedValueOnce(new ApiError(403, 'not_your_bird')).mockResolvedValueOnce({ answer: 'Worms.' });
    const syncNow = vi.fn(async () => undefined);
    const api = { ask } as unknown as ApiClient;
    expect((await sendQuestion(api, { syncNow }, bird, 'What does it eat?', null)).answer).toBe('Worms.');
    expect(syncNow).toHaveBeenCalledTimes(1);
    ask.mockReset().mockRejectedValue(new ApiError(403, 'not_your_bird'));
    await expect(sendQuestion(api, { syncNow }, bird, 'What does it eat?', null)).rejects.toThrow();
    expect(ask).toHaveBeenCalledTimes(2);
    ask.mockReset().mockRejectedValue(new ApiError(429, 'user_cap'));
    await expect(sendQuestion(api, { syncNow }, bird, 'What does it eat?', null)).rejects.toThrow();
    expect(ask).toHaveBeenCalledTimes(1);
  });
});

it('blocking says what it does before it is done (DECISIONS.md #230)', () => {
  expect(blockLines('Robin').join(' ')).toMatch(/Robin won’t be your friend.*They aren’t told.*both names and email addresses/);
});
