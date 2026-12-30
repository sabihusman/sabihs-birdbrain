import type { WikiSummary } from '../../species/wiki';
import { el } from '../dom';
import { largerPicture, licenceAddress, photoCredit } from '../photo-text';

/**
 * A bird's picture on the whole screen (DECISIONS.md #233), opened by a tap on it; pinch to look closer. "Close",
 * Escape or a tap beside the picture goes back. The credit stays under it, as plain text.
 */
export function openPhoto(title: string, source: string, credit: WikiSummary['image']): void {
  const returnTo = document.activeElement instanceof HTMLElement ? document.activeElement : null;
  const img = el('img', { src: source, alt: `${title} (Wikipedia image)` });
  // The page's own picture at once, then the sharper one when it has arrived.
  const large = largerPicture(source);
  if (large) {
    const sharp = new Image();
    sharp.onload = () => (img.src = large);
    sharp.src = large;
  }
  const close = el('button', { class: 'btn', type: 'button' }, 'Close');
  const address = credit ? licenceAddress(credit) : null;
  const root = el(
    'div',
    { class: 'photo-viewer', role: 'dialog', 'aria-modal': 'true', 'aria-label': `Picture of ${title}`, 'data-testid': 'photo-viewer' },
    el('div', { class: 'photo-viewer-top' }, el('strong', null, title), close),
    img,
    credit ? el('p', { class: 'small' }, photoCredit(credit), address ? el('br') : null, address) : null,
  );
  const done = () => {
    root.remove();
    window.removeEventListener('hashchange', done);
    if (returnTo?.isConnected) returnTo.focus();
  };
  close.addEventListener('click', done);
  root.addEventListener('click', (e) => {
    if (e.target === root) done();
  });
  root.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') done();
    // "Close" is the only stop: keep Tab on it.
    if (e.key === 'Escape' || e.key === 'Tab') e.preventDefault();
  });
  window.addEventListener('hashchange', done);
  document.body.append(root);
  close.focus();
}
