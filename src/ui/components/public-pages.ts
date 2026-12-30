import { el } from '../dom';

/**
 * The privacy policy and support pages (public/*.html, DECISIONS.md #228): plain pages at their own addresses, which
 * the App Store listing and Google's sign-in setup also point to. Each opens beside the app, so a listen goes on.
 */
export const PRIVACY_PAGE = 'privacy.html';
export const SUPPORT_PAGE = 'support.html';

const pageLink = (page: string, text: string, testId: string) =>
  el('a', { class: 'tap-link', href: `./${page}`, target: '_blank', rel: 'noopener', 'data-testid': testId }, text);

export const privacyLink = (testId = 'privacy-link') => pageLink(PRIVACY_PAGE, 'Privacy policy', testId);
export const supportLink = () => pageLink(SUPPORT_PAGE, 'Support', 'support-link');
