import type { WikiSummary } from '../species/wiki';

type Credit = NonNullable<WikiSummary['image']>;

/** A bird photo's credit as plain text: a tap near a picture must not leave the app (DECISIONS.md #233). */
export function photoCredit(c: Credit): string {
  const by = c.artist ? `${c.artist}, ` : '';
  return c.license ? `Image: ${by}${c.license} · Wikimedia Commons` : `Image: ${by}licence on Wikimedia Commons`;
}

/** The licence's address to read, which the Creative Commons licences ask for; shown under the large picture. */
export function licenceAddress(c: Credit): string | null {
  return c.licenseUrl ? c.licenseUrl.replace(/^https?:\/\//, '') : null;
}

/** The same picture 1280 px wide, a size Wikimedia keeps ready; null when the address is not of a smaller one. */
export function largerPicture(source: string): string | null {
  const width = source.includes('/thumb/') ? /\/(\d+)px-/.exec(source)?.[1] : undefined;
  return width && Number(width) < 1280 ? source.replace(/\/\d+px-/, '/1280px-') : null;
}
