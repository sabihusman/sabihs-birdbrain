/**
 * The iPhone app's home-screen icon from the web app's public/icons/icon.svg (DECISIONS.md #156), drawn the way
 * scripts/make-icons.ts draws the web icons. iOS rounds the corners itself, so the artwork goes edge to edge.
 *
 *   npx tsx scripts/make-ios-icon.mts
 */
import { chromium } from '@playwright/test';
import * as fs from 'node:fs';
import * as path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
const svg = fs
  .readFileSync(path.join(root, 'public/icons/icon.svg'), 'utf8')
  .replace('rx="112"', 'rx="0"')
  .replace(/width="512" height="512"/, 'width="1024" height="1024"');
const out = path.join(root, 'ios/Birdbrain/Birdbrain/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png');
// Uses the Mac's own Google Chrome when Playwright's Chromium is not installed.
const browser = await chromium.launch().catch(() => chromium.launch({ channel: 'chrome' }));
const page = await browser.newPage({ viewport: { width: 1024, height: 1024 }, deviceScaleFactor: 1 });
await page.setContent(`<html><body style="margin:0;background:#0f1a14">${svg}</body></html>`);
await page.screenshot({ path: out, type: 'png' });
await browser.close();
console.log('wrote', out);
