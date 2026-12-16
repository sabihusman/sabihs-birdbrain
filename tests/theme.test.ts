import { describe, expect, it } from 'vitest';
import { DEFAULT_THEME, isTheme, otherTheme, readStoredTheme, storedChoice, storeTheme, systemTheme, THEME_KEY } from '../src/theme/theme';
import { MemoryStorage } from './helpers/memory-storage';

describe('theme choice', () => {
  it('follows the phone until a choice is made, then remembers the choice (DECISIONS.md #145)', () => {
    const s = new MemoryStorage();
    expect(readStoredTheme(s, () => 'light')).toBe('light');
    expect(readStoredTheme(s, () => 'dark')).toBe('dark');
    expect(storedChoice(s)).toBeNull();
    expect(systemTheme((q) => ({ matches: q === '(prefers-color-scheme: light)' }))).toBe('light');
    expect(systemTheme(() => ({ matches: false }))).toBe('dark');
    expect(systemTheme(null)).toBe('dark');
    expect(systemTheme(() => { throw new Error('no media queries'); })).toBe('dark');
    expect(readStoredTheme(s, () => 'dark')).toBe('dark');
    expect(DEFAULT_THEME).toBe('dark');
    expect(storeTheme('light', s)).toBe(true);
    expect(readStoredTheme(s, () => 'dark')).toBe('light');
    expect(s.getItem(THEME_KEY)).toBe('light');
    s.setItem(THEME_KEY, 'neon');
    expect(readStoredTheme(s, () => 'dark')).toBe('dark');
    expect(readStoredTheme(null, () => 'light')).toBe('light');
  });

  it('treats storage that throws as no choice', () => {
    const broken = {
      getItem() {
        throw new Error('blocked');
      },
      setItem() {
        throw new Error('blocked');
      },
    };
    expect(readStoredTheme(broken, () => 'dark')).toBe('dark');
    expect(readStoredTheme(broken, () => 'light')).toBe('light');
    expect(storeTheme('light', broken)).toBe(false);
    expect(isTheme('light')).toBe(true);
    expect(otherTheme('dark')).toBe('light');
  });
});
