import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { beforeAll, describe, expect, it } from 'vitest';

/** The public website since the web app was retired (DECISIONS.md #247). */
const file = (p: string) => new URL(`../${p}`, import.meta.url);
const read = (p: string) => readFileSync(file(p), 'utf8');
const vercel = JSON.parse(read('vercel.json')) as { buildCommand: string; outputDirectory: string; headers: Array<{ source: string; headers: Array<{ key: string; value: string }> }> };
const csp = vercel.headers.find((h) => h.source === '/(.*)')!.headers.find((h) => h.key === 'Content-Security-Policy')!.value;

describe('the website that replaced the web app', () => {
  beforeAll(() => void execFileSync(process.execPath, ['scripts/build-site.mjs'], { cwd: file('.') }));
  it('Vercel builds the small site, not the web app, and every page has what it links to', () => {
    expect(vercel).toMatchObject({ buildCommand: 'node scripts/build-site.mjs', outputDirectory: 'dist-site' });
    for (const page of ['index', 'reset', 'privacy', 'support']) {
      const html = read(`dist-site/${page}.html`);
      expect(html).not.toContain('<!-- include');
      for (const [, path] of html.matchAll(/(?:src|href)="\.\/([^"#]+)"/g)) expect(existsSync(file(`dist-site/${path}`)), `${page}: ${path}`).toBe(true);
    }
    expect(existsSync(file('dist-site/assets'))).toBe(false);
  });
  it('runs only its own files and the theme script, and talks only to the API host', () => {
    expect(csp).not.toContain('unsafe');
    expect(/connect-src ([^;]*)/.exec(csp)![1]).toBe("'self' https://bird-brain.duckdns.org");
    for (const page of ['index', 'reset']) {
      const html = read(`dist-site/${page}.html`);
      const inline = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)];
      expect(inline).toHaveLength(1);
      expect(csp).toContain(`'sha256-${createHash('sha256').update(inline[0]![1]!).digest('base64')}'`);
      expect(html).not.toMatch(/\sstyle=|<style|\son\w+=/);
    }
    expect(read('site/reset.js')).toContain("const API = 'https://bird-brain.duckdns.org'");
  });
  it('keeps the paths emails and phones already have: reset links, invites, and the old service worker’s address', () => {
    expect(read('site/home.js')).toContain("startsWith('#/reset-password')");
    expect(read('site/home.js')).toContain("startsWith('#/signup?invite=')");
    expect(read('site/sw.js')).toContain('registration.unregister()');
    expect(read('site/sw.js')).not.toMatch(/indexedDB/i);
  });
});
