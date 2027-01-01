/**
 * The yes someone gives before their questions go to an AI company (DECISIONS.md #229; Apple's guideline 5.1.2(i)).
 * Kept on this phone per account, with the companies it was given for: when the server starts using another one, the
 * question is asked again. Settings › Privacy takes it back.
 */
/** v2: the yes also says the person is 18 or over (DECISIONS.md #246), so everyone is asked once more. Only the yes is kept, no age. */
const KEY_PREFIX = 'birdbrain.ask-consent.v2:';

function store(): Storage | null {
  try {
    return typeof localStorage === 'undefined' ? null : localStorage;
  } catch {
    return null;
  }
}

/** The companies this account said yes to; null for none. */
export function askConsent(userId: string, storage: Storage | null = store()): string[] | null {
  try {
    const list = JSON.parse(storage?.getItem(KEY_PREFIX + userId) ?? 'null') as unknown;
    return Array.isArray(list) && list.length > 0 && list.every((s) => typeof s === 'string') ? (list as string[]) : null;
  } catch {
    return null;
  }
}

/** Whether to ask before sending: no yes yet, or a company it did not name. `services`: null when the server did not say. */
export function needsAskConsent(userId: string, services: string[] | null, storage: Storage | null = store()): boolean {
  const given = askConsent(userId, storage);
  return !given || (services ?? []).some((s) => !given.includes(s));
}

export function giveAskConsent(userId: string, services: string[], storage: Storage | null = store()): void {
  try {
    storage?.setItem(KEY_PREFIX + userId, JSON.stringify(services));
  } catch {
    /* storage unavailable: asked again next time */
  }
}

export function withdrawAskConsent(userId: string, storage: Storage | null = store()): void {
  try {
    storage?.removeItem(KEY_PREFIX + userId);
  } catch {
    /* storage unavailable: nothing was kept */
  }
}
