import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { ASK_INTRO, ASK_SMALL_PRINT, ASK_SUGGESTIONS, askLockedText, askSentNote, askSheetTitle } from '../src/ui/components/ask-sheet';

describe('the Ask chat sheet (DECISIONS.md #208)', () => {
  it('says what leaves the phone before a question is sent', () => {
    const iowa = { lat: 41.6611, lon: -91.5302 };
    expect(askSentNote('What does it eat?', iowa)).toBe('Sends: species, question, region Iowa (US-IA). “Near me” questions add your position (~10 km) when location is on.');
    expect(askSentNote('Is it common near me?', iowa)).toBe('Sends: species, question, region Iowa (US-IA) and your position to ~10 km. Nothing else.');
    expect(askSentNote('Is it common near me?', null)).toContain('region none (outside Iowa, Illinois, Washington, Alberta and Ontario) (location off)');
    expect(askSentNote('x', iowa)).not.toContain('41.66');
  });

  it('tells anyone who cannot ask why', () => {
    expect(askLockedText(undefined)).toBe('Asking is for members.');
    expect(askLockedText('pending')).toBe('Questions unlock once Sabih approves your account.');
    expect(askLockedText('blocked')).toBe('Your account cannot use member features.');
  });

  it('uses the iPhone app’s words', () => {
    const swift = readFileSync(new URL('../ios/Birdbrain/Birdbrain/Account/AskSheet.swift', import.meta.url), 'utf8');
    for (const q of ASK_SUGGESTIONS) expect(swift, q).toContain(`"${q}"`);
    // The iPhone names eBird only while the server's switch is on (DECISIONS.md #237); then the sentence is the same.
    const rules = readFileSync(new URL('../ios/Birdbrain/Birdbrain/Account/AskRules.swift', import.meta.url), 'utf8');
    const withEbird = /static func sources\(_ on: Bool\) -> String \{ on \? "([^"]+)"/.exec(rules)?.[1];
    expect(withEbird).toBeDefined();
    expect(swift.replace('\\(EbirdSwitch.sources(ebird))', withEbird!)).toContain(`"${ASK_INTRO}"`);
    expect(swift).toContain('AI answers can be wrong; check the sources. Each question is answered on its own. ');
    expect(ASK_SMALL_PRINT).toBe('AI answers can be wrong; check the sources. Each question is answered on its own.');
    expect(swift).toContain('"Ask about the \\(species.common)"');
    expect(askSheetTitle('Redpoll')).toBe('Ask about the Redpoll');
  });
});
