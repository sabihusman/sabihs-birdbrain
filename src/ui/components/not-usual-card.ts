import type { Species } from '../../model/labels';
import { getSpeciesSections, type WikiSectionsResult } from '../../species/wiki-sections';
import { el } from '../dom';

/**
 * The species page opened from Listen's "Not usual here" list (DECISIONS.md #140): it carries that on, and says where
 * the bird usually lives in Wikipedia's own words (Sabih's option A: the first paragraph of the article's
 * "Distribution and habitat" section, or whichever range or habitat section it has, as written).
 */
export const NOT_USUAL_TEXT = {
  title: 'Not usual where you are',
  why: 'BirdNET doesn’t expect it near you at this time of year, which is why Listen said “Not usual here”. A video or a recording playing nearby is a common cause.',
  where: 'Where it usually lives',
  loading: 'Looking it up on Wikipedia…',
  none: 'Wikipedia’s article doesn’t say where it lives.',
  offline: 'Couldn’t reach Wikipedia. Where it lives shows once you’re online.',
} as const;

export type WhereItLives = { kind: 'text'; text: string; heading: string; url: string } | { kind: 'none'; pageUrl: string | null } | { kind: 'offline' };

/** The first paragraph of the article's range or habitat section, as written (pure, for the tests). */
export function whereItLives(result: WikiSectionsResult): WhereItLives {
  if (result.status === 'offline') return { kind: 'offline' };
  if (result.status !== 'ok') return { kind: 'none', pageUrl: null };
  const hit = result.sections.find((s) => s.kind === 'habitat');
  const first = hit?.text.split(/\n\s*\n/)[0]?.trim();
  if (!hit || !first) return { kind: 'none', pageUrl: result.pageUrl };
  return { kind: 'text', text: first, heading: hit.heading, url: hit.url };
}

const external = (href: string, text: string) => el('a', { href, target: '_blank', rel: 'noopener' }, text);

export function notUsualCard(species: Species, load: (sp: Species) => Promise<WikiSectionsResult> = (sp) => getSpeciesSections(sp)): HTMLElement {
  const body = el('div', { class: 'stack', 'data-testid': 'not-usual-where' }, el('p', { class: 'small muted' }, NOT_USUAL_TEXT.loading));
  const card = el(
    'section',
    { class: 'card not-usual-card', 'data-testid': 'not-usual-card', 'aria-labelledby': 'not-usual-title' },
    el('h2', { id: 'not-usual-title' }, NOT_USUAL_TEXT.title),
    el('p', null, NOT_USUAL_TEXT.why),
    el('h3', null, NOT_USUAL_TEXT.where),
    body,
  );
  void load(species)
    .catch((): WikiSectionsResult => ({ status: 'offline' }))
    .then((result) => {
      const where = whereItLives(result);
      if (where.kind === 'text') body.replaceChildren(el('p', null, where.text), el('p', { class: 'small muted' }, `From Wikipedia, “${where.heading}”. `, external(where.url, 'Read more')));
      else if (where.kind === 'none') body.replaceChildren(el('p', { class: 'small muted' }, NOT_USUAL_TEXT.none, where.pageUrl ? ' ' : '', where.pageUrl ? external(where.pageUrl, 'Read the article') : null));
      else body.replaceChildren(el('p', { class: 'small muted' }, NOT_USUAL_TEXT.offline));
    });
  return card;
}
