/**
 * Builds the public website into dist-site/ (DECISIONS.md #247): site/ plus the privacy and support pages and the
 * icons they share with the web app. Plain copies, with `<!-- include x -->` lines filled in from site/x; no packages. Vercel runs it; the web app is not deployed.
 */
import { cpSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';

const root = join(import.meta.dirname, '..');
const out = join(root, 'dist-site');
const SHARED = ['privacy.html', 'support.html', 'pages.css', 'favicon.png', 'apple-touch-icon.png', 'og-image.png', 'icons/icon-192.png'];

rmSync(out, { recursive: true, force: true });
cpSync(join(root, 'site'), out, { recursive: true, filter: (from) => !/shared-[\w-]+\.html$/.test(from) });
for (const page of ['index.html', 'reset.html']) {
  const html = readFileSync(join(root, 'site', page), 'utf8');
  writeFileSync(join(out, page), html.replace(/^ *<!-- include ([\w-]+\.html) -->\n/gm, (_, part) => readFileSync(join(root, 'site', part), 'utf8')));
}
for (const file of SHARED) {
  mkdirSync(dirname(join(out, file)), { recursive: true });
  cpSync(join(root, 'public', file), join(out, file));
}
console.log('dist-site is ready');
