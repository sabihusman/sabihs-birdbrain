import { z } from 'zod';

const envSchema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('production'),
  HOST: z.string().default('0.0.0.0'),
  PORT: z.coerce.number().int().min(1).max(65535).default(8010),
  DATABASE_PATH: z.string().default('/data/birdbrain.db'),
  LABELS_PATH: z.string().default('./data/labels.json'),
  /** BirdNET+ V3.0's species list, added to V2.4's for Ask (DECISIONS.md #136); skipped when the file is missing. */
  LABELS_V3_PATH: z.string().default('./data/labels-v3.json'),
  /** V2.4 name -> V3.0 name for renamed birds, so either name finds a bird on a member's list (DECISIONS.md #229). */
  V24_NAMES_PATH: z.string().default('./data/v24-names.json'),
  BETTER_AUTH_SECRET: z.string().min(32, 'BETTER_AUTH_SECRET must be at least 32 characters'),
  BETTER_AUTH_URL: z.string().url(),
  ALLOWED_ORIGINS: z.string().min(1),
  ADMIN_EMAIL: z.string().email(),
  MAIL_TRANSPORT: z.enum(['smtp', 'console']).default('smtp'),
  SMTP_USER: z.string().optional(),
  SMTP_APP_PASSWORD: z.string().optional(),
  /** The app's old name, still in the live `.env`, goes out as the new one (DECISIONS.md #248). */
  MAIL_FROM: z.string().optional().transform((from) => from?.replace(/(?:Sabih[’']s )?Birdbrain(?=.*<)/, 'BirdEar')),
  GEMINI_API_KEY: z.string().optional(),
  GEMINI_MODEL: z.string().default('gemini-3.8-flash'),
  /** Hard monthly Gemini spend cap in USD (UTC calendar month); 0 disables Gemini entirely (DECISIONS.md #53). */
  GEMINI_MONTHLY_CAP_USD: z.coerce.number().min(0).default(2),
  /** Optional price overrides for GEMINI_MODEL, USD per million tokens; an unknown model otherwise uses the most expensive known price. */
  GEMINI_PRICE_IN: z.coerce.number().positive().optional(),
  GEMINI_PRICE_OUT: z.coerce.number().positive().optional(),
  // Claude only (DECISIONS.md #246): Google's terms rule out Gemini in an app that under-18s are likely to use.
  // Provider chain for /v1/ask (DECISIONS.md #49): tried in this order, each one falling back to the next.
  AI_PROVIDER_ORDER: z.string().default('anthropic'),
  /** Gemini is left out of the order, whatever it says, unless this is "true" (DECISIONS.md #246). */
  ALLOW_GEMINI: z.enum(['true', 'false']).default('false'),
  OLLAMA_API_KEY: z.string().optional(),
  OLLAMA_MODEL: z.string().default('gemma4:31b'),
  OLLAMA_TIMEOUT_MS: z.coerce.number().int().min(1000).max(60_000).default(8000),
  /** Anthropic (Claude) provider (DECISIONS.md #91): the key and the model both come from .env; there is no default model. Never logged. */
  ANTHROPIC_API_KEY: z.string().trim().min(1).optional(),
  ANTHROPIC_MODEL: z.string().trim().min(1).optional(),
  ANTHROPIC_TIMEOUT_MS: z.coerce.number().int().min(1000).max(120_000).default(20_000),
  /** Hard monthly Claude spend cap in USD (UTC calendar month); 0 never calls Claude (DECISIONS.md #221). */
  ANTHROPIC_MONTHLY_CAP_USD: z.coerce.number().min(0).default(5),
  /** eBird API 2.0 key (optional): without it /v1/ask answers without eBird sightings. Never logged. */
  EBIRD_API_KEY: z.string().trim().min(1).optional(),
  /**
   * Which apps may use eBird (DECISIONS.md #237): "web", "ios", "web,ios", or empty for none. The paid iPhone app stays
   * out until the Cornell Lab gives written permission, and the website is gone (#247), so none by default.
   */
  EBIRD_FOR: z.string().default(''),
  /**
   * Admin › Usage (DECISIONS.md #121): a PostHog personal API key with read-only query access to one project, and that
   * project's id. Without both the page says it is not set up. The key is never logged or sent to the app.
   */
  POSTHOG_PERSONAL_API_KEY: z.string().trim().min(1).optional(),
  POSTHOG_PROJECT_ID: z.string().trim().regex(/^\d+$/, 'a number').optional(),
  POSTHOG_APP_HOST: z.string().trim().url().default('https://us.posthog.com'),
  /** "Continue with Google" (DECISIONS.md #227): an OAuth web client's ID and secret. Without both it is off. The secret is never logged. */
  GOOGLE_CLIENT_ID: z.string().trim().min(1).optional(),
  GOOGLE_CLIENT_SECRET: z.string().trim().min(1).optional(),
  /**
   * "Sign in with Apple" (DECISIONS.md #232): the team, the key's id and the .p8 key's text in base64. Without all three
   * it is off. The key is never logged.
   */
  APPLE_TEAM_ID: z.string().trim().regex(/^[A-Z0-9]{10}$/, 'ten letters and digits').optional(),
  APPLE_KEY_ID: z.string().trim().regex(/^[A-Z0-9]{10}$/, 'ten letters and digits').optional(),
  APPLE_PRIVATE_KEY: z.string().trim().min(1).optional(),
  APPLE_CLIENT_ID: z.string().trim().min(1).default('com.sabihusman.Birdbrain'),
  /**
   * "open": a new account is a member once its email is confirmed (DECISIONS.md #244). "approval": each one waits for the
   * admin, as before; the way back if sign-ups are ever abused.
   */
  NEW_ACCOUNTS: z.enum(['open', 'approval']).default('open'),
  /** Invite mails a day to addresses without an account, from everyone together (DECISIONS.md #244). */
  JOIN_INVITES_DAILY_GLOBAL: z.coerce.number().int().min(0).default(50),
  /** Questions a day for each member (DECISIONS.md #229); the admin has their own number. */
  ASK_DAILY_PER_USER: z.coerce.number().int().min(0).default(3),
  ASK_DAILY_ADMIN: z.coerce.number().int().min(0).default(20),
  /** Members may ask only about birds on their own list (DECISIONS.md #229); "false" lifts it. */
  ASK_OWN_BIRDS_ONLY: z.enum(['true', 'false']).default('true'),
  ASK_DAILY_GLOBAL: z.coerce.number().int().min(0).default(200),
  ASK_MAX_QUESTION_CHARS: z.coerce.number().int().min(1).max(500).default(500),
  // 30 days from the last use, renewed on use (Sabih, Dec 8, DECISIONS.md #141; it was 24 h).
  SESSION_TTL_SECONDS: z.coerce.number().int().min(300).default(30 * 24 * 60 * 60),
  SESSION_UPDATE_AGE_SECONDS: z.coerce.number().int().min(60).default(60 * 60),
  LOGIN_CODE_TTL_SECONDS: z.coerce.number().int().min(60).max(3600).default(10 * 60),
  BACKUP_DIR: z.string().default('/backups'),
  BACKUP_RETENTION_DAYS: z.coerce.number().int().min(1).default(14),
});

export type Env = z.infer<typeof envSchema>;

export const PROVIDER_NAMES = ['ollama', 'gemini', 'anthropic'] as const;
export type ProviderName = (typeof PROVIDER_NAMES)[number];

export const APP_NAMES = ['web', 'ios'] as const;
export type AppName = (typeof APP_NAMES)[number];

export interface Config extends Env {
  /** `EBIRD_FOR` parsed. */
  ebirdFor: ReadonlySet<AppName>;
  allowedOrigins: string[];
  adminEmail: string;
  /** `AI_PROVIDER_ORDER` parsed: unique, known names, in order. */
  providerOrder: ProviderName[];
}

/** Parse "ollama, gemini" into known provider names; unknown or repeated names are a configuration error. */
export function parseProviderOrder(raw: string): ProviderName[] {
  const names = raw
    .split(',')
    .map((n) => n.trim().toLowerCase())
    .filter(Boolean);
  if (names.length === 0) throw new Error('Invalid configuration: AI_PROVIDER_ORDER is empty');
  const out: ProviderName[] = [];
  for (const n of names) {
    if (!(PROVIDER_NAMES as readonly string[]).includes(n)) throw new Error(`Invalid configuration: AI_PROVIDER_ORDER has an unknown provider: ${n}`);
    if (out.includes(n as ProviderName)) throw new Error(`Invalid configuration: AI_PROVIDER_ORDER repeats ${n}`);
    out.push(n as ProviderName);
  }
  return out;
}

/** Parse "web, ios"; an unknown name is a configuration error, so a typo never switches eBird on or off unnoticed. */
export function parseEbirdFor(raw: string): Set<AppName> {
  const names = raw.split(',').map((n) => n.trim().toLowerCase()).filter(Boolean);
  for (const n of names) if (!(APP_NAMES as readonly string[]).includes(n)) throw new Error(`Invalid configuration: EBIRD_FOR has an unknown app: ${n}`);
  return new Set(names as AppName[]);
}

/** Parse and validate process.env (or a test override). Never logs values. */
export function loadConfig(source: NodeJS.ProcessEnv = process.env): Config {
  const parsed = envSchema.safeParse(source);
  if (!parsed.success) {
    const names = parsed.error.issues.map((i) => `${i.path.join('.')}: ${i.message}`).join('; ');
    throw new Error(`Invalid configuration: ${names}`);
  }
  const env = parsed.data;
  if (env.MAIL_TRANSPORT === 'smtp' && (!env.SMTP_USER || !env.SMTP_APP_PASSWORD)) {
    throw new Error('Invalid configuration: SMTP_USER and SMTP_APP_PASSWORD are required when MAIL_TRANSPORT=smtp');
  }
  const allowedOrigins = env.ALLOWED_ORIGINS.split(',')
    .map((o) => o.trim().replace(/\/+$/, ''))
    .filter(Boolean);
  for (const o of allowedOrigins) {
    if (!/^https?:\/\/[^/]+$/.test(o)) throw new Error(`Invalid configuration: ALLOWED_ORIGINS entry is not an origin: ${o}`);
  }
  if (env.ANTHROPIC_API_KEY && !env.ANTHROPIC_MODEL) throw new Error('Invalid configuration: ANTHROPIC_MODEL is required when ANTHROPIC_API_KEY is set');
  if (Boolean(env.GOOGLE_CLIENT_ID) !== Boolean(env.GOOGLE_CLIENT_SECRET)) throw new Error('Invalid configuration: GOOGLE_CLIENT_ID and GOOGLE_CLIENT_SECRET go together');
  if (new Set([env.APPLE_TEAM_ID, env.APPLE_KEY_ID, env.APPLE_PRIVATE_KEY].map(Boolean)).size > 1) throw new Error('Invalid configuration: APPLE_TEAM_ID, APPLE_KEY_ID and APPLE_PRIVATE_KEY go together');
  // The Vite dev server, only outside production (compose.yml pins NODE_ENV=production).
  const DEV_ORIGIN = 'http://localhost:5173';
  if (env.NODE_ENV !== 'production' && !allowedOrigins.includes(DEV_ORIGIN)) allowedOrigins.push(DEV_ORIGIN);
  return { ...env, allowedOrigins, adminEmail: env.ADMIN_EMAIL.toLowerCase(), providerOrder: parseProviderOrder(env.AI_PROVIDER_ORDER).filter((n) => n !== 'gemini' || env.ALLOW_GEMINI === 'true'), ebirdFor: parseEbirdFor(env.EBIRD_FOR) };
}

/** Every variable the server reads, for documentation and the .env template. */
export const ENV_VARIABLE_NAMES = Object.keys(envSchema.shape) as Array<keyof Env>;
