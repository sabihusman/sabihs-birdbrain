import { describeApiError, type ApiClient } from '../../api/client';
import { canManageUsers } from '../../app/access';
import { describeRegion, isNearbyQuestion, regionFor } from '../../geo/region';
import type { GeoLocation } from '../../model/geo';
import type { Species } from '../../model/labels';
import { creditsFor } from '../credits';
import { el } from '../dom';
import { ASK_LIMIT_TEXT, askLeftText, askNotFoundText, mayAskAbout, sendQuestion, withAskConsent, type AskBirds } from './ask-common';
import { birdPlaceholder, speciesThumbnail } from './bird-thumb';
import { answerCredits } from './source-credit';

/**
 * "Ask about this bird" as a chat sheet, opened from the translucent "Ask" on a bird's picture (the iPhone app's
 * AskSheet, DECISIONS.md #175; here #208). Members only: anyone else is told why in the sheet. Answers are shown as
 * text, never HTML. Only the region code worked out on the phone, and for a "near me" question the position rounded
 * to 0.1°, ever leave it (src/geo/region.ts).
 */
export const MAX_QUESTION = 500;
export const ASK_BUTTON = 'Ask';
export const ASK_INTRO = 'Ask anything about this bird. Answers come from Wikipedia, NatureServe and eBird, and name their sources.';
/** The questions to tap before the first one: they show what kind of thing to ask. */
export const ASK_SUGGESTIONS = ['What does its song sound like?', 'Is it common near me this time of year?', 'How do I tell it apart from similar birds?', 'What does it eat?'] as const;
export const ASK_SMALL_PRINT = 'AI answers can be wrong; check the sources. Each question is answered on its own.';

export function askSheetTitle(common: string): string {
  return `Ask about the ${common}`;
}

/** Why someone who is not an approved member cannot ask. */
export function askLockedText(status: string | undefined): string {
  if (status === undefined) return 'Asking is for members.';
  return status === 'pending' ? 'Questions unlock once Sabih approves your account.' : 'Your account cannot use member features.';
}

/** What leaves the phone with this question, in words, before it is sent. */
export function askSentNote(question: string, location: Pick<GeoLocation, 'lat' | 'lon'> | null): string {
  const region = location ? regionFor(location.lat, location.lon) : 'none';
  const nearby = location && isNearbyQuestion(question);
  return `Sends: species, question, region ${describeRegion(region)}${location ? '' : ' (location off)'}${nearby ? ' and your position to ~10 km. Nothing else.' : '. “Near me” questions add your position (~10 km) when location is on.'}`;
}

/** The translucent "Ask" for the corner of a bird's picture. */
export function askPill(common: string, onClick: () => void): HTMLButtonElement {
  const b = el('button', { class: 'ask-pill', type: 'button', 'data-testid': 'ask-pill', 'aria-label': `Ask about the ${common}` });
  b.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 5h11a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H9l-4 3v-3H4a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2z"/><path d="M19 9h1a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-1v2l-3-2h-3"/></svg>';
  b.append(ASK_BUTTON);
  b.addEventListener('click', (e) => {
    // The picture often sits inside a link to the bird's page: Ask opens the sheet and nothing else.
    e.preventDefault();
    e.stopPropagation();
    onClick();
  });
  return b;
}

let sheetCount = 0;

export function openAskSheet(api: ApiClient, birds: AskBirds, species: Species, location: () => GeoLocation | null = () => null): void {
  // One sheet at a time (a second tap while it opens).
  if (document.querySelector('.ask-sheet')) return;
  const titleId = `ask-sheet-title-${++sheetCount}`;
  const returnTo = document.activeElement instanceof HTMLElement ? document.activeElement : null;
  const user = api.user;
  const canAsk = user?.status === 'approved';
  let busy = false;
  let open = true;

  const placeholder = birdPlaceholder('ask-sheet-thumb');
  const photo = el('img', { class: 'ask-sheet-thumb', alt: '', style: 'display:none' });
  void speciesThumbnail(species).then((src) => {
    if (!src) return;
    photo.src = src;
    photo.style.display = '';
    placeholder.style.display = 'none';
  });
  const closeBtn = el('button', { class: 'layout-sheet-close', type: 'button', 'aria-label': 'Close', 'data-testid': 'ask-sheet-close' }, el('span', { 'aria-hidden': 'true' }, '✕'));
  const head = el(
    'div',
    { class: 'ask-sheet-head' },
    placeholder,
    photo,
    el('div', { class: 'ask-sheet-names' }, el('h2', { class: 'ask-sheet-title', id: titleId }, askSheetTitle(species.common)), el('div', { class: 'ask-sheet-sci' }, species.scientific)),
    closeBtn,
  );
  const thread = el('div', { class: 'ask-sheet-thread', 'data-testid': 'ask-thread', 'aria-live': 'polite' });
  const sheet = el('div', { class: 'layout-sheet ask-sheet', role: 'dialog', 'aria-modal': 'true', 'aria-labelledby': titleId, 'data-testid': 'ask-sheet' }, el('div', { class: 'layout-sheet-grab', 'aria-hidden': 'true' }), head, thread);
  const backdrop = el('div', { class: 'layout-sheet-backdrop' }, sheet);

  // Escape closes it wherever the focus is: sending a question disables the send button, which drops the focus.
  const onEscape = (e: KeyboardEvent) => {
    if (e.key !== 'Escape') return;
    e.preventDefault();
    close();
  };
  document.addEventListener('keydown', onEscape);
  function close() {
    if (!open) return;
    open = false;
    document.removeEventListener('keydown', onEscape);
    backdrop.remove();
    if (returnTo?.isConnected) returnTo.focus();
  }
  closeBtn.addEventListener('click', close);
  backdrop.addEventListener('click', (e) => {
    if (e.target === backdrop) close();
  });
  sheet.addEventListener('keydown', (e) => {
    if (e.key !== 'Tab') return;
    // Keep Tab inside the sheet while it is open.
    const stops = Array.from(sheet.querySelectorAll<HTMLElement>('button:not([disabled]), a[href], textarea'));
    const first = stops[0];
    const last = stops[stops.length - 1];
    if (e.shiftKey && document.activeElement === first) {
      e.preventDefault();
      last?.focus();
    } else if (!e.shiftKey && document.activeElement === last) {
      e.preventDefault();
      first?.focus();
    }
  });

  if (!canAsk) {
    // The same words as the Ask box, with the way in.
    const locked = el('p', { class: 'locked-note ask-sheet-locked', 'data-testid': 'ask-locked' }, askLockedText(user?.status));
    if (!user) {
      const signIn = el('a', { href: '#/signin' }, 'Sign in or create an account.');
      signIn.addEventListener('click', close);
      locked.append(' ', signIn);
    }
    thread.append(locked);
    document.body.appendChild(backdrop);
    closeBtn.focus();
    return;
  }

  const input = el('textarea', { class: 'ask-sheet-input', rows: '1', maxlength: String(MAX_QUESTION), placeholder: askSheetTitle(species.common), 'aria-label': 'Your question' });
  const send = el('button', { class: 'ask-sheet-send', type: 'submit', 'aria-label': ASK_BUTTON, disabled: true });
  send.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 19V5M6 11l6-6 6 6"/></svg>';
  const sent = el('span', { 'data-testid': 'ask-sent-note' });
  const refresh = () => {
    send.disabled = busy || input.value.trim().length < 3;
    sent.textContent = askSentNote(input.value, location());
    // Grows with the text, up to four lines.
    input.style.cssText = 'height:auto';
    input.style.cssText = `height:${Math.min(input.scrollHeight, 112)}px`;
  };

  const intro = el(
    'div',
    { class: 'ask-sheet-intro', 'data-testid': 'ask-intro' },
    el('p', { class: 'muted' }, ASK_INTRO),
    canManageUsers(user) ? null : el('p', { class: 'muted', 'data-testid': 'ask-limit' }, ASK_LIMIT_TEXT),
    ...ASK_SUGGESTIONS.map((q) => {
      const b = el('button', { class: 'ask-suggestion', type: 'button', 'data-testid': 'ask-suggestion' }, q);
      b.addEventListener('click', () => void ask(q));
      return b;
    }),
  );

  async function ask(text: string) {
    const q = text.trim();
    if (q.length < 3 || busy) return;
    busy = true;
    input.value = '';
    intro.remove();
    const answer = el('div', { class: 'ask-answer', 'data-testid': 'ask-answer' }, el('p', { class: 'muted' }, 'Thinking…'));
    const turn = el('div', { class: 'ask-turn', 'data-testid': 'ask-turn' }, el('p', { class: 'ask-question' }, q), answer);
    thread.append(turn);
    refresh();
    turn.scrollIntoView({ block: 'start' });
    try {
      const res = await sendQuestion(api, birds, species, q, location());
      const p = el('p', null);
      p.textContent = res.answer; // plain text only
      const cites = res.citations ?? [];
      const citeLine = cites.length ? el('p', { class: 'small', 'data-testid': 'ask-citations' }, 'Sections cited: ', ...cites.flatMap((c, i) => [i ? ' · ' : '', el('a', { href: c.url, target: '_blank', rel: 'noopener noreferrer' }, c.section)])) : null;
      const sources = res.sources?.length ? res.sources : [{ name: res.source.title || 'Wikipedia', url: res.source.url }];
      const sourceLine = el('p', { class: 'small', 'data-testid': 'ask-sources' }, 'Sources: ', ...sources.flatMap((s, i) => [i ? ' · ' : '', el('a', { href: s.url, target: '_blank', rel: 'noopener noreferrer' }, s.name)]), res.context === 'summary' ? ' (Wikipedia summary only; the full article was unavailable)' : '');
      // Credit eBird and NatureServe only when this answer used them (DECISIONS.md #66); Wikipedia keeps its link above.
      const credit = answerCredits(creditsFor(res.sources));
      answer.replaceChildren(p, ...(citeLine ? [citeLine] : []), sourceLine, ...(credit ? [credit] : []));
      const left = askLeftText(res.left);
      if (left) answer.append(el('p', { class: 'small', 'data-testid': 'ask-left' }, left));
    } catch (err) {
      answer.replaceChildren(el('p', { class: 'notice error' }, describeApiError(err)));
    } finally {
      busy = false;
      if (open) refresh();
    }
  }

  const form = el('form', { class: 'ask-sheet-composer' }, el('div', { class: 'ask-sheet-row' }, input, send), el('p', { class: 'ask-sheet-print' }, `${ASK_SMALL_PRINT} `, sent));
  form.addEventListener('submit', (e) => {
    e.preventDefault();
    void ask(input.value);
  });
  input.addEventListener('input', refresh);
  input.addEventListener('keydown', (e) => {
    // Enter sends, Shift+Enter starts a new line (and never while a phone's word suggestion is being chosen).
    if (e.key !== 'Enter' || e.shiftKey || e.isComposing) return;
    e.preventDefault();
    void ask(input.value);
  });
  document.body.appendChild(backdrop);
  closeBtn.focus();
  // The question box comes only for a bird on their list, and after the yes to the AI company (DECISIONS.md #229).
  void (async () => {
    if (!(await mayAskAbout(api, birds, species))) {
      thread.replaceChildren(el('p', { class: 'locked-note ask-sheet-locked', 'data-testid': 'ask-not-found' }, askNotFoundText(species.common)));
      return;
    }
    await withAskConsent(
      api,
      thread,
      () => {
        thread.replaceChildren(intro);
        sheet.append(form);
        refresh();
        // Focus on the sheet's first question, not the text box: on a phone the keyboard would cover the questions.
        if (open) (intro.querySelector<HTMLElement>('.ask-suggestion') ?? closeBtn).focus();
      },
      close,
    );
  })();
}
