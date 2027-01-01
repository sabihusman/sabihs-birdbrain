import { describeAiServices, refreshAiServices, storedAiServices } from '../../api/ai-services';
import { ApiError, type ApiClient, type AskAnswer } from '../../api/client';
import { canManageUsers, isMember } from '../../app/access';
import { askConsent, giveAskConsent, needsAskConsent, withdrawAskConsent } from '../../app/ask-consent';
import { shapeAskRequest } from '../../geo/region';
import type { GeoLocation } from '../../model/geo';
import type { Species } from '../../model/labels';
import type { SpeciesSharer } from '../../species/sharing';
import { el } from '../dom';
import { askChoice } from './choice-sheet';
import { privacyLink } from './public-pages';
import { switchRow } from './rows';

/**
 * What the Ask sheet and the Ask box share (DECISIONS.md #229): the permission before a question goes to an AI
 * company, and the member rules (three questions a day, about birds on your own list). The server decides both rules;
 * the words here only spare someone typing a question it would refuse.
 */
export type AskBirds = Pick<SpeciesSharer, 'hasBird' | 'syncNow'>;

/** ASK_DAILY_PER_USER on the server. */
export const ASK_PER_DAY = 3;
export const ASK_LIMIT_TEXT = `You can ask ${ASK_PER_DAY} questions a day, about birds you’ve found.`;

export function askNotFoundText(common: string): string {
  return `You can ask about birds you’ve found. Once Birdbrain hears a ${common} for you, you can ask about it here.`;
}

/** Under an answer. Nothing from an older server, or while plenty are left (the admin). */
export function askLeftText(left: number | undefined): string | null {
  if (left === undefined || left > ASK_PER_DAY) return null;
  if (left === 0) return 'That was your last question for today.';
  return `${left} question${left === 1 ? '' : 's'} left today.`;
}

/** Whether to open the question box for this bird: the admin may ask about any. */
export async function mayAskAbout(api: ApiClient, birds: AskBirds, species: Species): Promise<boolean> {
  return canManageUsers(api.user) || birds.hasBird(species.scientific);
}

/** Send the question. A bird found a moment ago may not be on the account's list yet: send the list, then try once more. */
export async function sendQuestion(api: ApiClient, birds: Pick<AskBirds, 'syncNow'>, species: Species, question: string, location: GeoLocation | null): Promise<AskAnswer> {
  const req = shapeAskRequest(species.scientific, question, location);
  const send = () => api.ask(req.species, req.question, { region: req.region, near: req.near });
  try {
    return await send();
  } catch (e) {
    if (!(e instanceof ApiError) || e.code !== 'not_your_bird') throw e;
    await birds.syncNow();
    return send();
  }
}

export const CONSENT_TITLE = 'Before you ask';
/** The yes and the age in one tap (DECISIONS.md #246). */
export const CONSENT_ALLOW = 'I’m 18 or over. Allow';
export function consentLines(services: string[]): string[] {
  return [
    `Your question is answered by an AI company: ${describeAiServices(services)}.`,
    'They get the bird’s name, your question and what Birdbrain looked up about the bird, which can show your state or province.',
    'They don’t get your name, email, recordings or exact position.',
    'Asking is for people 18 and over.',
  ];
}

/**
 * Show the permission card in `host` when it is needed, then call `ready`. Nothing is sent before "Allow".
 * `onRefuse` runs on "Not now".
 */
export async function withAskConsent(api: ApiClient, host: HTMLElement, ready: () => void, onRefuse?: () => void): Promise<void> {
  const user = api.user;
  if (!user) return;
  const services = await refreshAiServices();
  if (!needsAskConsent(user.id, services)) return ready();
  if (!services?.length) {
    host.replaceChildren(el('p', { class: 'notice error', 'data-testid': 'ask-consent-offline' }, 'Couldn’t check which AI company answers questions. Check your connection and try again.'));
    return;
  }
  const allow = el('button', { class: 'btn primary block', type: 'button', 'data-testid': 'ask-consent-allow' }, CONSENT_ALLOW);
  const refuse = el('button', { class: 'btn block', type: 'button', 'data-testid': 'ask-consent-refuse' }, 'Not now');
  const card = el(
    'div',
    { class: 'stack ask-consent', 'data-testid': 'ask-consent' },
    el('h3', null, CONSENT_TITLE),
    ...consentLines(services).map((t) => el('p', null, t)),
    el('p', { class: 'small' }, 'You can change this in Settings › Privacy. ', privacyLink('ask-consent-policy')),
    allow,
    refuse,
  );
  allow.addEventListener('click', () => {
    giveAskConsent(user.id, services);
    card.remove();
    ready();
  });
  refuse.addEventListener('click', () => {
    if (onRefuse) onRefuse();
    else card.replaceChildren(el('p', { class: 'small muted' }, 'Nothing was sent. Questions stay off until you allow them.'));
  });
  host.replaceChildren(card);
}

/** Settings › Privacy, for members: the same permission as a switch, off until a yes, so it can be taken back (DECISIONS.md #229). */
export function askConsentRow(api: ApiClient, onError: (text: string) => void): HTMLElement | null {
  const user = api.user;
  if (!isMember(user) || !user) return null;
  const input = el('input', { type: 'checkbox', checked: askConsent(user.id) !== null, 'data-testid': 'ask-consent-switch' });
  input.addEventListener('change', () => {
    if (!input.checked) return withdrawAskConsent(user.id);
    // Off until the same notice as before a question has been answered with a yes.
    input.checked = false;
    void refreshAiServices().then(async (services) => {
      if (!services?.length) return onError('Couldn’t check which AI company answers questions. Try again when you’re online.');
      const answer = await askChoice({ title: CONSENT_TITLE, lines: consentLines(services), link: privacyLink('ask-consent-policy'), testid: 'ask-consent-sheet', choices: [{ id: 'allow', label: CONSENT_ALLOW }, { id: 'cancel', label: 'Not now', tone: 'plain' }] });
      if (answer !== 'allow') return;
      giveAskConsent(user.id, services);
      input.checked = true;
    });
  });
  const lines = consentLines(storedAiServices() ?? []);
  return switchRow('Answer my questions with AI', input, { hint: 'Needed for “Ask about this bird”', more: lines.map((t) => el('p', null, t)), foldTestId: 'ask-consent-more' });
}
