import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { DEFAULT_RETENTION_DAYS } from '../server/src/backup-lib';
import { INVITE_TTL_DAYS } from '../server/src/friends';
import { USAGE_NEVER_SENT } from '../src/ui/components/privacy-card';

const read = (p: string) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8');
const words = (html: string) => html.replace(/<(script|style)[\s\S]*?<\/\1>/g, '').replace(/<!--[\s\S]*?-->/g, '').replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ');

describe('privacy.html and support.html (DECISIONS.md #228)', () => {
  const csp = read('vercel.json');
  for (const page of ['privacy', 'support']) {
    const html = read(`public/${page}.html`);
    it(`${page}: runs only the theme script the CSP allows, and styles nothing inline`, () => {
      const scripts = [...html.matchAll(/<script([^>]*)>([\s\S]*?)<\/script>/g)];
      expect(scripts).toHaveLength(1);
      expect(scripts[0]![1]).toBe('');
      expect(csp).toContain(`'sha256-${createHash('sha256').update(scripts[0]![2]!).digest('base64')}'`);
      expect(html).not.toMatch(/\sstyle=|<style/);
    });
    it(`${page}: has one heading, a title and the way to the other page`, () => {
      expect(html.match(/<h1>/g)).toHaveLength(1);
      expect(html).toMatch(/<title>[^<]+ · Sabih’s Birdbrain<\/title>/);
      expect(html).toContain(`./${page === 'privacy' ? 'support' : 'privacy'}.html`);
    });
  }

  const policy = words(read('public/privacy.html'));

  it('both pages give the contact address (DECISIONS.md #242)', () => {
    for (const page of ['support', 'privacy']) expect(read(`public/${page}.html`)).toContain('href="mailto:birdbrain.alerts@gmail.com"');
  });
  it('the periods are the ones the server keeps', () => {
    expect(policy).toContain(`nightly backups within ${DEFAULT_RETENTION_DAYS} days`);
    expect(policy).toContain(`for up to ${INVITE_TTL_DAYS} days`);
  });
  it('names everyone who receives something', () => {
    for (const who of ['Anthropic (Claude)', '18 and over', 'Wikipedia', 'NatureServe', 'eBird', 'Apple', 'OpenStreetMap', 'PostHog', 'Vercel', 'Hetzner', 'Gmail']) expect(policy).toContain(who);
    expect(policy).not.toContain('Gemini'); // DECISIONS.md #246
  });
  it('makes the same promise about usage counts as Settings', () => {
    expect(USAGE_NEVER_SENT).toBe('Never sent: audio, GPS position, bird names, your email or what members ask.');
    expect(policy).toContain('never sent audio, position, bird names, your email or your questions');
  });
});
