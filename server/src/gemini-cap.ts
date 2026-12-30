import type { Generator } from './ask.js';
import type { AskCostStore, CapAlertLevel } from './ask-cost.js';
import { formatUsd } from './pricing.js';
import { ProviderError } from './providers/ollama.js';

/**
 * Hard monthly Gemini spend cap (DECISIONS.md #53). Wraps the Gemini generator:
 * before a call, the month's estimated spend (every Gemini call is priced by
 * `AskCostStore.record`, unknown models at the most expensive known price) is
 * compared with the cap; at or over it the call is skipped with a
 * `ProviderError('cap')`, so the chain falls back to Ollama or, when nothing
 * is left, to the generic "busy" answer. After each call the 50 % and 100 %
 * thresholds are checked and the admin is mailed once per level per UTC
 * month. The cap is read from GEMINI_MONTHLY_CAP_USD; 0 means Gemini is never
 * called. Claude has the same guard with ANTHROPIC_MONTHLY_CAP_USD (#221). Nothing here is on the public /health endpoint.
 */
export type CappedProvider = 'gemini' | 'anthropic';

export interface CapGuardOptions {
  costs: Pick<AskCostStore, 'monthSpendMicros' | 'markAlert'>;
  /** Named on the log lines; Gemini when absent. */
  provider?: CappedProvider;
  /** USD; converted to micro-dollars. */
  capUsd: number;
  /** Sends the alert mail; failures are logged, never thrown into a member's request. */
  sendAlert?: (level: CapAlertLevel, status: { month: string; spentMicros: number; capMicros: number }) => Promise<void>;
  log?: (line: string) => void;
  now?: () => Date;
}

export const CAP_ALERT_LEVELS: readonly CapAlertLevel[] = [50, 100];

export function capMicrosOf(capUsd: number): number {
  return Math.round(capUsd * 1_000_000);
}

export function createCapGuard(generate: Generator, opts: CapGuardOptions): Generator {
  const provider = opts.provider ?? 'gemini';
  const log = opts.log ?? ((line: string) => console.info(line));
  const now = opts.now ?? (() => new Date());
  const capMicros = capMicrosOf(opts.capUsd);
  const sendOne = async (level: CapAlertLevel, status: { month: string; spentMicros: number; capMicros: number }): Promise<void> => {
    log(`[cap] ${provider} month=${status.month} spent_usd=${formatUsd(status.spentMicros)} cap_usd=${formatUsd(status.capMicros)} alert=${level}%`);
    try {
      await opts.sendAlert?.(level, status);
    } catch (err) {
      const why = err instanceof Error ? `${err.name}: ${err.message}` : 'unknown error';
      log(`[cap] alert mail failed: ${why}`);
    }
  };
  const checkAlerts = async (): Promise<void> => {
    if (capMicros <= 0) return;
    const at = now();
    const spent = opts.costs.monthSpendMicros(at);
    const status = { month: at.toISOString().slice(0, 7), spentMicros: spent, capMicros };
    // Levels reached this month and not yet announced (markAlert is the once-per-month gate).
    const due = CAP_ALERT_LEVELS.filter((level) => spent * 100 >= capMicros * level && opts.costs.markAlert(level, at));
    await Promise.all(due.map((level) => sendOne(level, status)));
  };
  return async (input) => {
    const at = now();
    const spent = opts.costs.monthSpendMicros(at);
    if (spent >= capMicros) {
      log(`[cap] ${provider} skipped month=${at.toISOString().slice(0, 7)} spent_usd=${formatUsd(spent)} cap_usd=${formatUsd(capMicros)}`);
      throw new ProviderError('cap');
    }
    try {
      return await generate(input);
    } finally {
      // Also after a failure: a refused or cut-off call is billed too.
      await checkAlerts();
    }
  };
}

export const createGeminiCapGuard = createCapGuard;

/** Subject and body of the admin alert; counts and amounts only, no questions. */
export function capAlertMail(level: CapAlertLevel, status: { month: string; spentMicros: number; capMicros: number }, provider: CappedProvider = 'gemini'): { subject: string; body: string } {
  const spent = `$${(status.spentMicros / 1_000_000).toFixed(2)}`;
  const cap = `$${(status.capMicros / 1_000_000).toFixed(2)}`;
  if (provider === 'anthropic') {
    const what = level >= 100 ? `Claude cap reached for ${status.month}` : `Claude spend at ${level}% for ${status.month}`;
    return {
      subject: `${what}: ${spent} of ${cap}`,
      body: `The estimated Claude spend for ${status.month} is ${spent} of the ${cap} monthly cap (ANTHROPIC_MONTHLY_CAP_USD).\n\n${level >= 100 ? 'Claude is now skipped for the rest of the month' : 'At the cap Claude is skipped for the rest of the month'}; bird questions then go to the next service in AI_PROVIDER_ORDER, if there is one.\n\nTo change the cap, set ANTHROPIC_MONTHLY_CAP_USD in /opt/birdbrain/.env and recreate the container.`,
    };
  }
  if (level >= 100) {
    return {
      subject: `Gemini cap reached for ${status.month}: ${spent} of ${cap}`,
      body: `The estimated Gemini spend for ${status.month} is ${spent}, at or over the ${cap} monthly cap (GEMINI_MONTHLY_CAP_USD).\n\nGemini is now skipped for the rest of the month; bird questions are answered by Ollama only. If Ollama is also unavailable, members see "Bird questions are busy right now. Please try again in a few minutes."\n\nTo raise the cap, change GEMINI_MONTHLY_CAP_USD in /opt/birdbrain/.env and recreate the container. Spend per day is in the admin view.`,
    };
  }
  return {
    subject: `Gemini spend at ${level}% for ${status.month}: ${spent} of ${cap}`,
    body: `The estimated Gemini spend for ${status.month} has reached ${spent}, ${level}% of the ${cap} monthly cap (GEMINI_MONTHLY_CAP_USD).\n\nGemini keeps answering until the cap; after that it is skipped for the rest of the month and Ollama answers alone. Spend per day is in the admin view.`,
  };
}
