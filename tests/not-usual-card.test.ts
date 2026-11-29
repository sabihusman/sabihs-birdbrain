import { describe, expect, it } from 'vitest';
import { hrefFor, parseHash } from '../src/ui/router';
import { whereItLives } from '../src/ui/components/not-usual-card';
import { sectionsFromExtract } from '../src/species/wiki-sections';

/** The species page opened from Listen's "Not usual here" (DECISIONS.md #140). */
describe('Not usual where you are', () => {
  it('the link carries where it came from, and only that link', () => {
    expect(hrefFor({ name: 'species-detail', scientific: 'Hypsipetes amaurotis', from: 'not-usual' })).toBe('#/species/Hypsipetes%20amaurotis?from=not-usual');
    expect(parseHash('#/species/Hypsipetes%20amaurotis?from=not-usual')).toEqual({ name: 'species-detail', scientific: 'Hypsipetes amaurotis', from: 'not-usual' });
    expect(parseHash('#/species/Hypsipetes%20amaurotis')).toEqual({ name: 'species-detail', scientific: 'Hypsipetes amaurotis' });
    expect(parseHash('#/species/Hypsipetes%20amaurotis?from=elsewhere')).toEqual({ name: 'species-detail', scientific: 'Hypsipetes amaurotis' });
    expect(hrefFor({ name: 'species-detail', scientific: 'Hypsipetes amaurotis' })).toBe('#/species/Hypsipetes%20amaurotis');
  });

  it('shows the first paragraph of the range section as written (Sabih’s option A)', () => {
    const range = 'The brown-eared bulbul is common in a very large range that includes the Russian Far East (including Sakhalin), northeastern China, the Korean Peninsula, and Japan, south to Taiwan and the Babuyan and Batanes island chains in the north of the Philippines.';
    const article = `Lead text.\n\n== Description ==\nGrey.\n\n== Distribution and habitat ==\n${range}\n\nHistorically, brown-eared bulbuls were migratory birds.`;
    expect(whereItLives(sectionsFromExtract('Brown-eared bulbul', article))).toEqual({ kind: 'text', text: range, heading: 'Distribution and habitat', url: 'https://en.wikipedia.org/wiki/Brown-eared_bulbul#Distribution_and_habitat' });
  });

  it('says so plainly when the article has no such section, when there is no article, and offline', () => {
    expect(whereItLives(sectionsFromExtract('Some bird', 'Lead only.\n\n== Taxonomy ==\nNamed in 1830.'))).toEqual({ kind: 'none', pageUrl: 'https://en.wikipedia.org/wiki/Some_bird' });
    expect(whereItLives({ status: 'not-found' })).toEqual({ kind: 'none', pageUrl: null });
    expect(whereItLives({ status: 'offline' })).toEqual({ kind: 'offline' });
  });
});
