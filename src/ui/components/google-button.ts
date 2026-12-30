import { fetchGoogleOption, prepareGoogle, storedGoogleOption, type GooglePurpose } from '../../api/google';
import { el } from '../dom';

/** Google's button, in the colours and one of the wordings Google allows (DECISIONS.md #227). */
export function googleButton(text: 'Continue with Google', purpose: () => GooglePurpose, onError: (text: string) => void): HTMLButtonElement {
  const button = el('button', { class: 'btn block google-btn', type: 'button', 'data-testid': 'google-button' }, el('img', { src: `${import.meta.env.BASE_URL}icons/google-g.svg`, alt: '', width: '20', height: '20' }), text);
  button.addEventListener('click', async () => {
    button.disabled = true;
    try {
      location.assign(await prepareGoogle(purpose()));
    } catch {
      onError('This browser can’t open Google sign-in. Use your email and password.');
    } finally {
      // Back from Google with the browser's Back button: the page is shown again as it was left.
      setTimeout(() => (button.disabled = false), 3000);
    }
  });
  return button;
}

/** "or", then the button; hidden until the server says Google sign-in is on. Below the form, so nothing moves. */
export function googleChoice(purpose: () => GooglePurpose, onError: (text: string) => void): HTMLElement {
  const box = el('div', { class: 'stack google-choice', hidden: !storedGoogleOption() }, el('p', { class: 'google-or small muted' }, 'or'), googleButton('Continue with Google', purpose, onError));
  void fetchGoogleOption().then((on) => (box.hidden = !on));
  return box;
}
