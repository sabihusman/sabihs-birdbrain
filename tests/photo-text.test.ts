import { describe, expect, it } from 'vitest';
import { largerPicture, licenceAddress, photoCredit } from '../src/ui/photo-text';

/** The same cases as the iPhone's WikiTests (DECISIONS.md #233). */
const credit = { fileName: 'a.jpg', filePageUrl: 'https://commons.wikimedia.org/wiki/File:a.jpg', artist: 'Ann', credit: null, license: 'CC BY-SA 4.0', licenseUrl: 'https://creativecommons.org/licenses/by-sa/4.0' };

describe('a bird photo and its credit (DECISIONS.md #233)', () => {
  it('names the photographer, the licence and the source', () => {
    expect(photoCredit(credit)).toBe('Image: Ann, CC BY-SA 4.0 · Wikimedia Commons');
    expect(photoCredit({ ...credit, artist: null, license: null })).toBe('Image: licence on Wikimedia Commons');
    expect(licenceAddress(credit)).toBe('creativecommons.org/licenses/by-sa/4.0');
    expect(licenceAddress({ ...credit, licenseUrl: null })).toBeNull();
  });
  it('asks for a larger copy only of a small one', () => {
    const at = (w: number) => `https://thumb.wikimedia.org/wikipedia/commons/thumb/9/98/A.jpg/${w}px-A.jpg?utm_source=x`;
    expect(largerPicture(at(330))).toBe(at(1280));
    for (const other of [at(1280), at(1920), 'https://upload.wikimedia.org/wikipedia/commons/9/98/A.jpg']) expect(largerPicture(other)).toBeNull();
  });
});
