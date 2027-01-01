import type { UsageStats } from '../src/usage-stats.js';
import type { DatabaseSync } from 'node:sqlite';
import type { SpendStore } from '../src/ask-cost.js';
import type { EbirdSource } from '../src/ebird.js';
import { createApp, type App } from '../src/app.js';
import type { AnswerModel } from '../src/ask.js';
import { createAuth, migrateAuth } from '../src/auth.js';
import { loadConfig, type Config } from '../src/config.js';
import { openDatabase } from '../src/db.js';
import type { AppleService } from '../src/apple-sign-in.js';
import { parseLabels, type BirdNames } from '../src/labels.js';
import { FakeMailer, type Mailer } from '../src/mailer.js';
import type { ProviderUsageStore } from '../src/provider-usage.js';
import type { GoogleExchange } from '../src/google-sign-in.js';
import type { WikiFetcher } from '../src/wiki.js';

export const ORIGIN = 'https://birdbrain-test.vercel.app';
export const ADMIN = 'sabih@example.com';

export const LABELS = parseLabels(['Turdus merula_Eurasian Blackbird', 'Parus major_Great Tit', 'Dog_Dog', 'Haemorhous mexicanus_House Finch']);

export function testConfig(overrides: Partial<NodeJS.ProcessEnv> = {}): Config {
  return loadConfig({
    NODE_ENV: 'test',
    BETTER_AUTH_SECRET: 'test-secret-test-secret-test-secret-0123456789',
    BETTER_AUTH_URL: 'https://api.test.local',
    ALLOWED_ORIGINS: ORIGIN,
    ADMIN_EMAIL: ADMIN,
    MAIL_TRANSPORT: 'console',
    DATABASE_PATH: ':memory:',
    // The rules for members (3 a day, own birds only; #229) have their own tests, which set them back.
    ASK_DAILY_PER_USER: '20',
    ASK_OWN_BIRDS_ONLY: 'false',
    // Most tests check what a waiting account may not do; test/open-accounts.test.ts has the default (#244).
    NEW_ACCOUNTS: 'approval',
    // The chain tests use these two; the server's own default is Claude alone (#246).
    AI_PROVIDER_ORDER: 'ollama,gemini',
    ALLOW_GEMINI: 'true',
    ...overrides,
  });
}

export interface TestApp {
  app: App;
  mailer: FakeMailer;
  config: Config;
  modelCalls: Array<{ systemInstruction: string; prompt: string }>;
  /** The app's database, for tests that check what is stored. */
  db?: DatabaseSync;
}

export async function buildTestApp(opts: { wiki?: WikiFetcher; model?: AnswerModel | null; env?: Partial<NodeJS.ProcessEnv>; limits?: NonNullable<Parameters<typeof createApp>[0]['limits']>; mailer?: Mailer; now?: () => number; providerUsage?: ProviderUsageStore; usage?: UsageStats; ebird?: EbirdSource; anthropicSpend?: SpendStore; googleExchange?: GoogleExchange; apple?: AppleService; birdNames?: BirdNames } = {}): Promise<TestApp> {
  const config = testConfig(opts.env);
  const db = openDatabase(':memory:');
  await migrateAuth(db, config);
  const auth = createAuth(db, config);
  const mailer = new FakeMailer();
  const modelCalls: TestApp['modelCalls'] = [];
  const model: AnswerModel | null =
    opts.model === null
      ? null
      : (opts.model ??
        (async (input) => {
          modelCalls.push(input);
          return 'A plain answer from the source text.';
        }));
  const wiki: WikiFetcher = opts.wiki ?? (async (sci) => ({ title: sci, extract: `${sci} is a bird. It eats seeds.`, url: `https://en.wikipedia.org/wiki/${sci.replace(' ', '_')}` }));
  const app = createApp({ config, db, auth, mailer: opts.mailer ?? mailer, labels: LABELS, birdNames: opts.birdNames, wiki, model, limits: opts.limits, now: opts.now, providerUsage: opts.providerUsage, usage: opts.usage, ebird: opts.ebird, anthropicSpend: opts.anthropicSpend, googleExchange: opts.googleExchange, apple: opts.apple });
  return { app, mailer, config, modelCalls, db };
}

export async function post(app: App, path: string, body: unknown, headers: Record<string, string> = {}): Promise<Response> {
  return app.request(path, { method: 'POST', headers: { 'content-type': 'application/json', origin: ORIGIN, ...headers }, body: JSON.stringify(body) });
}

export async function get(app: App, path: string, headers: Record<string, string> = {}): Promise<Response> {
  return app.request(path, { method: 'GET', headers: { origin: ORIGIN, ...headers } });
}

export function codeFrom(mailer: FakeMailer, to: string): string {
  const mail = mailer.last(to);
  if (!mail) throw new Error(`no mail sent to ${to}`);
  const m = mail.text.match(/\b(\d{6})\b/);
  if (!m) throw new Error('no code in mail');
  return m[1];
}

/** Create the account (or, when it exists, give its password) and enter the emailed code; returns a bearer token. */
export async function signUpAndLogin(t: TestApp, email: string, password = 'correct horse battery staple'): Promise<string> {
  const su = await post(t.app, '/v1/auth/signup', { email, password });
  if (su.status !== 200) throw new Error(`signup ${su.status}`);
  const { challenge } = (await su.json()) as { challenge: string };
  const ve = await post(t.app, '/v1/auth/verify', { challenge, code: codeFrom(t.mailer, email) });
  if (ve.status !== 200) throw new Error(`verify ${ve.status}`);
  return ((await ve.json()) as { token: string }).token;
}

export const bearer = (token: string) => ({ authorization: `Bearer ${token}` });

/** Approve `email` through the admin endpoint; returns the member's id. */
export async function approveByEmail(t: TestApp, adminToken: string, email: string): Promise<string> {
  const list = (await (await get(t.app, '/v1/admin/users', bearer(adminToken))).json()) as { users: Array<{ id: string; email: string }> };
  const u = list.users.find((x) => x.email === email);
  if (!u) throw new Error(`no user ${email}`);
  const res = await post(t.app, `/v1/admin/users/${u.id}/approve`, {}, bearer(adminToken));
  if (res.status !== 200) throw new Error(`approve ${res.status}`);
  return u.id;
}

/** Sign up, log in and approve: an approved member ready for member endpoints. */
export async function approvedMember(t: TestApp, adminToken: string, email: string): Promise<{ token: string; id: string }> {
  const token = await signUpAndLogin(t, email);
  const id = await approveByEmail(t, adminToken, email);
  return { token, id };
}

/** Every (table, column) pair whose value equals the id or address, plus the ask counter scope. */
export function rowsReferencing(db: DatabaseSync, userId: string, email: string): string[] {
  const tables = (db.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'").all() as Array<{ name: string }>).map((r) => r.name);
  const hits: string[] = [];
  for (const table of tables) {
    const cols = (db.prepare(`PRAGMA table_info("${table}")`).all() as Array<{ name: string }>).map((c) => c.name);
    for (const col of cols) {
      const n = db.prepare(`SELECT count(*) AS n FROM "${table}" WHERE "${col}" = ? OR lower("${col}") = lower(?) OR "${col}" = ?`).get(userId, email, `user:${userId}`) as { n: number };
      if (Number(n.n) > 0) hits.push(`${table}.${col}=${n.n}`);
    }
  }
  return hits;
}
