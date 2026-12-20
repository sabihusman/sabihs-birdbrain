/**
 * Reference values for the iPhone app's tests (DECISIONS.md #147): the web app's own species colours and BirdNET weeks,
 * so the Swift ports can be checked against what the TypeScript really gives.
 *
 *   npx tsx scripts/export-ios-fixtures.mts
 *
 * Writes ios/Birdbrain/BirdbrainTests/Fixtures/species-colors.tsv (every scientific name in V2.4's and V3.0's lists)
 * and birdnet-weeks.tsv (every day of 2024, a leap year, and 2026). Run it again whenever colors.ts or geo.ts change.
 * Also wiki-extract-redpoll.json (the web app's own Wikipedia test fixture) and wiki-sections-redpoll.json: what
 * wiki-sections.ts makes of it (DECISIONS.md #154).
 */
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { hashString, speciesColor } from '../src/species/colors';
import { weekOfYear48 } from '../src/model/geo';
import { parseSections, pickSections, truncateAtSentence } from '../src/species/wiki-sections';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const out = join(root, 'ios/Birdbrain/BirdbrainTests/Fixtures');
mkdirSync(out, { recursive: true });

const v24 = JSON.parse(readFileSync(join(root, 'public/models/birdnet-v2.4/labels.json'), 'utf8')) as string[];
const v30 = JSON.parse(readFileSync(join(root, 'public/models/birdnet-v3.0/labels.json'), 'utf8')) as { classes: [string, ...unknown[]][] };
const names = [...new Set([...v24.map((l) => l.slice(0, l.indexOf('_'))), ...v30.classes.map((c) => c[0])])].sort();

const colorRows = names.map((name) => {
  const c = speciesColor(name);
  // String(hue) is the shortest text that reads back as the same double, so Swift can compare exactly.
  return [name, hashString(name), String(c.hue), ...c.rgb].join('\t');
});
writeFileSync(join(out, 'species-colors.tsv'), ['# name\thash\thue\tr\tg\tb', ...colorRows].join('\n') + '\n');

const weekRows: string[] = [];
for (const year of [2024, 2026]) {
  for (let d = new Date(year, 0, 1); d.getFullYear() === year; d = new Date(year, d.getMonth(), d.getDate() + 1)) {
    const iso = `${year}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    weekRows.push(`${iso}\t${weekOfYear48(d)}`);
  }
}
writeFileSync(join(out, 'birdnet-weeks.tsv'), ['# date\tweek', ...weekRows].join('\n') + '\n');

const wikiFixture = readFileSync(join(root, 'tests/fixtures/wiki-extract-redpoll.json'), 'utf8');
writeFileSync(join(out, 'wiki-extract-redpoll.json'), wikiFixture);
const extract = (JSON.parse(wikiFixture) as { query: { pages: Array<{ extract: string }> } }).query.pages[0].extract;
const pageUrl = 'https://en.wikipedia.org/wiki/Lesser_redpoll';
const long = 'First sentence is here. Second sentence follows it. Third one is cut.';
writeFileSync(
  join(out, 'wiki-sections-redpoll.json'),
  JSON.stringify(
    {
      pageUrl,
      parsed: parseSections(extract),
      picked: pickSections(parseSections(extract), pageUrl),
      truncations: [
        [long, 52, truncateAtSentence(long, 52)],
        ['word '.repeat(40).trim(), 32, truncateAtSentence('word '.repeat(40).trim(), 32)],
        ['A bird. Another bird.', 100, truncateAtSentence('A bird. Another bird.', 100)],
      ],
    },
    null,
    1,
  ) + '\n',
);

console.log(`species-colors.tsv: ${colorRows.length} names; birdnet-weeks.tsv: ${weekRows.length} days`);
