import { randomBytes } from 'node:crypto';
import { Hono, type Context } from 'hono';
import { cors } from 'hono/cors';
import { bodyLimit } from 'hono/body-limit';
import { z } from 'zod';
import type { DatabaseSync } from 'node:sqlite';
import { APIError } from 'better-auth/api';
import { answerQuestion, type AnswerModel, type CapConfig, roundedCoordinate } from './ask.js';
import { publicUser, toAppUser, type AppUser, type Auth, type UserStatus } from './auth.js';
import { deleteUserCompletely, deletionMail } from './account-deletion.js';
import { existingAccountMail, pendingApprovalMail, signupCodeMail } from './account-mail.js';
import { passwordChangedMail } from './admin-users.js';
import { createResetToken, dropLoginChallenges, resetLink, resetLinkMail, resetTokenUser } from './password-reset.js';
import type { Config } from './config.js';
import { backToApp, createGoogleExchange, googleAddedMail, googleClient, GoogleFlows, GoogleSignInError, identityFromClaims, type GoogleExchange, type GoogleIdentity } from './google-sign-in.js';
import { aiServiceLabels } from './providers/index.js';
import { anthropicCostMicros } from './pricing.js';
import { createProviderUsageStore, PROVIDER_SUMMARY_DAYS, type ProviderUsageStore } from './provider-usage.js';
import { createAnswerCache, type AnswerCache } from './answer-cache.js';
import { createUsageStats, USAGE_RANGES, usageConfigFrom, UsageUnavailableError, type UsageStats } from './usage-stats.js';
import type { AnswerBody } from './ask.js';
import { COST_SUMMARY_DAYS, createAskCostStore, type AskCostStore, type SpendStore } from './ask-cost.js';
import { createUsageStore } from './db.js';
import { EmailInvites, friendJoinedMail, joinInviteMail, type JoinedFriend } from './email-invites.js';
import { BirdListStore, EARLIER_DEVICE_ID, TooManyDevicesError } from './bird-list.js';
import { FriendsStore, INVITES_PER_DAY, INVITE_TTL_DAYS, MAX_SHARED_SPECIES, isCalendarDay } from './friends.js';
import { clientIp, emailSchema, passwordSchema, readJson } from './http.js';
import type { BirdNames, SpeciesLabels } from './labels.js';
import { appleAddedMail, appleKeys, AppleSignInError, createAppleService, identityFromAppleClaims, type AppleIdentity, type AppleService } from './apple-sign-in.js';
import { BlockStore, REPORT_REASONS, reportMail } from './blocks.js';
import { LoginChallenges } from './login-codes.js';
import { MailError, type Mail, type Mailer } from './mailer.js';
import { RateLimiter } from './rate-limit.js';
import { SignupNotifier } from './signup-notify.js';
import { Users, type Provider } from './users.js';
import { WhatsNewStore, whatsNewSchema } from './whats-new.js';
import type { WikiFetcher } from './wiki.js';
import type { ArticleFetcher } from './wiki-article.js';
import { nearbyReports, type EbirdSource } from './ebird.js';
import type { NatureServeFetcher } from './natureserve.js';

export interface AppDeps {
  config: Config;
  db: DatabaseSync;
  auth: Auth;
  mailer: Mailer;
  labels: SpeciesLabels;
  /** Every name a bird goes by in either model's list (DECISIONS.md #229). */
  birdNames?: BirdNames;
  wiki: WikiFetcher;
  /** Full-article context (cached); the summary is the fallback. */
  article?: ArticleFetcher;
  /** NatureServe status (cached); optional. */
  natureserve?: NatureServeFetcher;
  /** eBird sightings (cached); null when EBIRD_API_KEY is not set. */
  ebird?: EbirdSource | null;
  model: AnswerModel | null;
  /** Daily ask cost totals; main.ts shares one store with createGeminiModel. Created here when absent. */
  costs?: AskCostStore;
  /** Claude's spend this month, for the admin's cost summary (#221). */
  anthropicSpend?: SpendStore;
  /** Per-provider daily totals (DECISIONS.md #49); main.ts shares one store with the provider chain. Created here when absent. */
  providerUsage?: ProviderUsageStore;
  /** Answer cache; created here when absent. */
  answers?: AnswerCache<AnswerBody>;
  /** Admin › Usage from PostHog (DECISIONS.md #121); created from the config when absent. */
  usage?: UsageStats;
  /** Google's token endpoint (DECISIONS.md #227); tests replace it. */
  googleExchange?: GoogleExchange;
  /** Apple's token endpoints (DECISIONS.md #232); tests replace them. */
  apple?: AppleService;
  /** Override limits in tests. */
  limits?: { ipPerWindow?: number; emailPerWindow?: number; windowMs?: number; askPerMinute?: number; reportsPerMinute?: number; signupNotifyWindowMs?: number; invitesPerDay?: number };
  /** Clock for the sign-up notifier (tests). */
  now?: () => number;
}

export const BODY_LIMIT_BYTES = 16 * 1024;
/** The shared species list is the one body that can be large: 2,000 entries of ~60 bytes. */
export const SPECIES_BODY_LIMIT_BYTES = 256 * 1024;
const SPECIES_UPLOAD_PATH = '/v1/me/species';
const SPECIES_REMOVE_PATH = '/v1/me/species/remove';
const BIRDS_SYNC_PATH = '/v1/me/birds/sync';


const loginSchema = z.object({ email: emailSchema, password: passwordSchema }).strict();
const forgotSchema = z.object({ email: emailSchema }).strict();
const resetSchema = z.object({ token: z.string().min(16).max(128), newPassword: passwordSchema }).strict();
const verifySchema = z.object({ challenge: z.string().min(16).max(64), code: z.string().regex(/^\d{6}$/) }).strict();
const idParam = z.string().min(1).max(64);
/** Display name: trimmed, 1–40 characters, no control or format characters (bidi overrides, zero-width marks). */
/** Counted under this name in `invite_usage`, so deleting an account does not lower it. */
const JOIN_INVITES_SCOPE = '*join-invites';
export const displayNameSchema = z
  .string()
  .trim()
  .min(1)
  .max(40)
  .refine((v) => !/[\p{Cc}\p{Cf}]/u.test(v), 'control characters are not allowed');
const nameSchema = z.object({ name: displayNameSchema }).strict();
/** One bird and the position the app rounded to 0.1° (about 10 km), nothing else (DECISIONS.md #220). */
const nearbyReportsSchema = z.object({ species: z.string().min(1).max(80), lat: roundedCoordinate(90), lon: roundedCoordinate(180) }).strict();
const inviteTokenSchema = z.string().min(16).max(128);
const signupSchema = z.object({ email: emailSchema, password: passwordSchema, name: displayNameSchema.optional(), invite: inviteTokenSchema.optional(), shareWithInviter: z.boolean().optional() }).strict();
const inviteInfoSchema = z.object({ token: inviteTokenSchema }).strict();
const inviteSchema = z.object({ email: emailSchema }).strict();
/** Block a friend or the sender of an invite, with a reason when it is also a report (DECISIONS.md #230). */
const blockSchema = z.object({ kind: z.enum(['friend', 'invite']), id: z.string().min(1).max(64), report: z.enum(REPORT_REASONS).optional() }).strict();
const shareSchema = z.object({ on: z.boolean() }).strict();
const sharedSpeciesSchema = z
  .object({
    species: z.array(z.object({ sci: z.string().min(1).max(80), lastSeen: z.string().length(10).refine(isCalendarDay, 'not a calendar day') }).strict()).max(MAX_SHARED_SPECIES),
  })
  .strict();
const removeSpeciesSchema = z.object({ species: z.array(z.string().min(1).max(80)).max(MAX_SHARED_SPECIES) }).strict();
/** A device's id is made on the device (a UUID); "earlier-uploads" is the server's own name for the older list. */
const deviceIdSchema = z.string().regex(/^[A-Za-z0-9-]{8,64}$/).refine((v) => v !== EARLIER_DEVICE_ID, 'reserved');
/** One device's whole set of birds (DECISIONS.md #139): its id, a name such as "iPhone · Safari", and the birds. */
const birdSyncSchema = z.object({ deviceId: deviceIdSchema, label: displayNameSchema, species: sharedSpeciesSchema.shape.species }).strict();
/** 32 random bytes in base64url: the app's verifier, its SHA-256, and the one-time code (DECISIONS.md #227). */
const key43 = z.string().regex(/^[A-Za-z0-9_-]{43}$/);
const googleStartSchema = z.object({ app: z.enum(['web', 'iphone']), challenge: key43 });
const googleProofSchema = z.object({ code: key43, verifier: key43 }).strict();
const googleFinishSchema = googleProofSchema.extend({ invite: inviteTokenSchema.optional(), shareWithInviter: z.boolean().optional() }).strict();
/** Apple's one-time code, and the secret whose hash Apple signed (DECISIONS.md #232). */
const appleProofSchema = z.object({ code: z.string().min(1).max(2048), nonce: key43 }).strict();
const appleFinishSchema = appleProofSchema.extend({ name: z.string().max(200).optional() }).strict();
/** Account deletion: the word DELETE and the password again; without a password, a fresh Google or Apple sign-in. */
const deleteSchema = z.union([z.object({ password: z.string().min(1).max(128), confirm: z.string().max(16) }).strict(), z.object({ google: googleProofSchema, confirm: z.string().max(16) }).strict(), z.object({ apple: appleProofSchema, confirm: z.string().max(16) }).strict()]);
/** Change my password: the current one (any length, older rules) and a new one within today's bounds. */
const changePasswordSchema = z.object({ currentPassword: z.string().min(1).max(128), newPassword: passwordSchema }).strict();
/** Admin deletes a user: the user's address typed again, nothing else. */
const adminDeleteSchema = z.object({ confirm: z.string().max(254) }).strict();

/** Who still gets the emailed code at sign-in (DECISIONS.md #129): the admin always; anyone whose address was never proven. */
export function needsSignInCode(user: Pick<AppUser, 'role' | 'emailVerified'>): boolean {
  return user.role === 'admin' || !user.emailVerified;
}

const json = (c: Context, status: 200 | 400 | 401 | 403 | 404 | 409 | 413 | 429 | 500 | 502 | 503, body: unknown) => c.json(body, status);

/** Where the admin manages members: in the iPhone app (DECISIONS.md #247). */
const ADMIN_USERS_PLACE = 'in the app, Settings › Account › Manage users';

export function createApp(deps: AppDeps) {
  const { config, db, auth, mailer, labels } = deps;
  const users = new Users(db);
  const challenges = new LoginChallenges(db, config.BETTER_AUTH_SECRET, config.LOGIN_CODE_TTL_SECONDS);
  const usage = createUsageStore(db);
  const costs = deps.costs ?? createAskCostStore(db);
  const providerUsage = deps.providerUsage ?? createProviderUsageStore(db);
  const answers = deps.answers ?? createAnswerCache<AnswerBody>(db);
  const usageStats = deps.usage ?? createUsageStats(usageConfigFrom(config));
  const friends = new FriendsStore(db);
  const birdList = new BirdListStore(db);
  const blocks = new BlockStore(db);
  const whatsNew = new WhatsNewStore(db);
  const emailInvites = new EmailInvites(db, config.BETTER_AUTH_SECRET);
  const invitesPerDay = deps.limits?.invitesPerDay ?? INVITES_PER_DAY;
  const caps: CapConfig = { perUserDaily: config.ASK_DAILY_PER_USER, globalDaily: config.ASK_DAILY_GLOBAL };
  const adminCaps: CapConfig = { ...caps, perUserDaily: config.ASK_DAILY_ADMIN };
  const namesOf = deps.birdNames ?? ((s: string) => [s]);
  const windowMs = deps.limits?.windowMs ?? 10 * 60 * 1000;
  const authByIp = new RateLimiter(deps.limits?.ipPerWindow ?? 20, windowMs);
  const loginByEmail = new RateLimiter(deps.limits?.emailPerWindow ?? 6, windowMs);
  const askByIp = new RateLimiter(deps.limits?.askPerMinute ?? 10, 60 * 1000);
  const askByUser = new RateLimiter(deps.limits?.askPerMinute ?? 10, 60 * 1000);
  const blocksByUser = new RateLimiter(20, 60 * 60 * 1000);
  const reportsByUser = new RateLimiter(deps.limits?.reportsPerMinute ?? 20, 60 * 1000);
  // Admin page lives on the first allowed origin (the production front end).
  const signups = new SignupNotifier(mailer, config.adminEmail, ADMIN_USERS_PLACE, deps.limits?.signupNotifyWindowMs, deps.now, config.NEW_ACCOUNTS);

  const google = googleClient(config);
  const googleExchange = google ? (deps.googleExchange ?? createGoogleExchange(google.id, google.secret)) : null;
  const googleFlows = new GoogleFlows(deps.now);
  const appleKey = appleKeys(config);
  const apple = appleKey ? (deps.apple ?? createAppleService(appleKey)) : null;

  const app = new Hono();

  app.use('*', async (c, next) => {
    await next();
    c.header('X-Content-Type-Options', 'nosniff');
    c.header('Cache-Control', 'no-store');
    c.header('Referrer-Policy', 'no-referrer');
  });

  // CORS lives here, not in Nginx: exactly the configured origins, no credentials.
  app.use(
    '/v1/*',
    cors({
      origin: (origin) => (config.allowedOrigins.includes(origin) ? origin : null),
      allowMethods: ['GET', 'POST', 'OPTIONS'],
      allowHeaders: ['Authorization', 'Content-Type'],
      credentials: false,
      maxAge: 600,
    }),
  );
  const tooLarge = (c: Context) => c.json({ error: 'payload_too_large' }, 413);
  const smallBody = bodyLimit({ maxSize: BODY_LIMIT_BYTES, onError: tooLarge });
  const speciesBody = bodyLimit({ maxSize: SPECIES_BODY_LIMIT_BYTES, onError: tooLarge });
  app.use('/v1/*', (c, next) => (c.req.path === SPECIES_UPLOAD_PATH || c.req.path === SPECIES_REMOVE_PATH || c.req.path === BIRDS_SYNC_PATH ? speciesBody(c, next) : smallBody(c, next)));

  app.onError((err, c) => {
    console.error(`[error] ${c.req.method} ${c.req.path}: ${err.name}: ${err.message}`);
    return json(c, 500, { error: 'internal_error' });
  });
  app.notFound((c) => json(c, 404, { error: 'not_found' }));

  /**
   * Turn the invites this account claimed into friendships and tell each inviter by mail
   * (`name` null: the account was approved already, so the name comes from the database).
   */
  async function befriendInviters(userId: string, name: string | null): Promise<JoinedFriend[]> {
    const joined = emailInvites.applyClaimed(userId, friends);
    const member = users.get(userId);
    // Joined in the app, not through a link: the invites sent to this proven address wait on My account (#247).
    if (member?.emailVerified && member.status === 'approved') {
      for (const from of emailInvites.takeForAddress(userId, member.email)) {
        if (!blocks.between(from, userId) && !friends.areFriends(from, userId) && !friends.openInviteBetween(from, userId)) friends.createInvite(from, userId);
      }
    }
    const who = name ?? member?.name ?? 'Your friend';
    for (const j of joined) {
      try {
        await mailer.send(friendJoinedMail(j.inviterEmail, who));
      } catch (err) {
        console.error(`[error] friend-joined mail failed: ${describeMailError(err)}`);
      }
    }
    return joined;
  }

  /** One safe line for the log: the error kind, never the recipient or the code. */
  function describeMailError(err: unknown): string {
    if (err instanceof MailError) return `${err.code}: ${err.message}`;
    return err instanceof Error ? `${err.name}: ${err.message}` : 'unknown error';
  }

  app.get('/health', (c) => c.json({ ok: true }));

  // Which AI services a question can go to, in order, for the app's privacy text and How it works. Public and
  // fixed until the next restart (it follows .env); company names only, never model names. The app keeps its own copy.
  const aiServices = aiServiceLabels(config);
  app.get('/v1/ai-services', (c) => c.json({ services: aiServices, ebird: ebirdFor(c) !== null }));

  /**
   * eBird for the app that asks, or null (DECISIONS.md #237). A browser always sends the website's Origin with these
   * calls; the iPhone app sends none, in every version, so older ones follow the switch too.
   */
  function ebirdFor(c: Context): EbirdSource | null {
    const app = config.allowedOrigins.includes(c.req.header('origin') ?? '') ? 'web' : 'ios';
    return config.ebirdFor.has(app) ? (deps.ebird ?? null) : null;
  }

  // ---- helpers --------------------------------------------------------------

  async function sessionUser(c: Context): Promise<{ user: AppUser; token: string } | null> {
    const header = c.req.header('authorization') ?? '';
    const token = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
    if (!token) return null;
    const s = await auth.api.getSession({ headers: c.req.raw.headers });
    if (!s) return null;
    return { user: toAppUser(s.user as unknown as Record<string, unknown>), token };
  }

  function requireAuthRate(c: Context): boolean {
    return authByIp.allow(`ip:${clientIp(c)}`);
  }

  /** A proven address waits for Sabih: tell him (rate-limited, address only) and the person (DECISIONS.md #77). */
  async function announcePending(user: AppUser): Promise<void> {
    await signups.notify(user.email);
    try {
      await mailer.send(pendingApprovalMail(user.email));
    } catch (err) {
      console.error(`[error] pending mail failed: ${describeMailError(err)}`);
    }
  }

  /**
   * An account whose email is confirmed: a member from now on, and the admin hears of it (DECISIONS.md #244). With
   * `NEW_ACCOUNTS=approval` it waits instead, and `first` says whether to announce that.
   */
  async function admit(user: AppUser, first = false): Promise<AppUser> {
    if (user.status !== 'pending' || !user.emailVerified) return user;
    if (config.NEW_ACCOUNTS === 'approval') {
      if (first) await announcePending(user);
      return user;
    }
    if (users.approveWaiting(user.id)) {
      await signups.notify(user.email);
      await befriendInviters(user.id, null);
    }
    return users.get(user.id) ?? user;
  }

  /**
   * A finished first step (password or Google): the session, or for the admin and unproven addresses the emailed code
   * (DECISIONS.md #129). Role and emailVerified as stored, and the admin address counts as admin too.
   */
  async function openSession(c: Context, account: AppUser, token: string) {
    const stored = await admit(account);
    if (!needsSignInCode(stored) && stored.email.toLowerCase() !== config.adminEmail) {
      const expiresAt = users.sessionExpiry(token);
      if (!expiresAt) return json(c, 401, { error: 'invalid_credentials' });
      if (stored.status === 'approved') await befriendInviters(stored.id, null);
      return json(c, 200, { token, expiresAt: expiresAt.toISOString(), user: publicUser(stored) });
    }
    const challenge = challenges.create(stored.id, stored.email, token);
    try {
      await mailer.send({
        to: stored.email,
        subject: 'Your Birdbrain sign-in code',
        text: `Your sign-in code is ${challenge.code}\n\nIt expires in ${Math.round(config.LOGIN_CODE_TTL_SECONDS / 60)} minutes. If you did not try to sign in to Sabih’s Birdbrain, ignore this message.`,
      });
    } catch (err) {
      // A hanging or failing SMTP path must not stall the request into the proxy timeout:
      // answer quickly and clearly. Never log the address or the code.
      console.error(`[error] login mail failed: ${describeMailError(err)}`);
      return json(c, 503, { error: 'email_unavailable' });
    }
    // The address too: after Google nobody typed it. Whoever gets here has just proven it, or its password.
    return json(c, 200, { challenge: challenge.id, expiresInSeconds: config.LOGIN_CODE_TTL_SECONDS, email: stored.email });
  }

  // ---- auth -----------------------------------------------------------------

  /**
   * Create an account and email a 6-digit code to finish it (DECISIONS.md #77). The answer is
   * always a challenge, so no one can tell which addresses have accounts:
   * - new address: the account is created (pending) and the code is mailed;
   * - existing address with its password: the code is mailed, as for sign-in;
   * - existing address, other password: the owner gets "you already have an account" and the
   *   challenge matches nothing, so any code is "wrong or expired".
   */
  app.post('/v1/auth/signup', async (c) => {
    if (!requireAuthRate(c)) return json(c, 429, { error: 'rate_limited' });
    const body = await readJson(c, signupSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    if (!loginByEmail.allow(`email:${body.email}`)) return json(c, 429, { error: 'rate_limited' });
    challenges.purgeExpired();
    try {
      await auth.api.signUpEmail({ body: { email: body.email, password: body.password, name: body.name ?? body.email.split('@')[0] } });
    } catch (err) {
      if (!(err instanceof APIError)) throw err; // existing address: carry on and try its password
    }
    let session: { token: string; user: AppUser } | null = null;
    try {
      const res = await auth.api.signInEmail({ body: { email: body.email, password: body.password } });
      session = { token: res.token, user: toAppUser(res.user as unknown as Record<string, unknown>) };
    } catch (err) {
      if (!(err instanceof APIError)) throw err;
    }
    const ttlMinutes = Math.round(config.LOGIN_CODE_TTL_SECONDS / 60);
    const blocked = session && (session.user.status === 'disabled' || session.user.status === 'rejected');
    if (blocked) users.revokeSessions(session!.user.id);
    let challenge: string;
    let mail: Mail;
    if (session && !blocked) {
      // An invite link (DECISIONS.md #80) is claimed silently: the answer must stay the same for every address.
      if (body.invite) emailInvites.claim(body.invite, session.user.id, body.shareWithInviter === true);
      const ch = challenges.create(session.user.id, session.user.email, session.token);
      challenge = ch.id;
      mail = signupCodeMail(session.user.email, ch.code, ttlMinutes);
    } else {
      challenge = randomBytes(24).toString('base64url');
      mail = existingAccountMail(body.email);
    }
    try {
      await mailer.send(mail);
    } catch (err) {
      console.error(`[error] signup mail failed: ${describeMailError(err)}`);
      return json(c, 503, { error: 'email_unavailable' });
    }
    return json(c, 200, { challenge, expiresInSeconds: config.LOGIN_CODE_TTL_SECONDS });
  });

  app.post('/v1/auth/login', async (c) => {
    if (!requireAuthRate(c)) return json(c, 429, { error: 'rate_limited' });
    const body = await readJson(c, loginSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    if (!loginByEmail.allow(`email:${body.email}`)) return json(c, 429, { error: 'rate_limited' });
    challenges.purgeExpired();
    let token: string;
    let user: AppUser;
    try {
      const res = await auth.api.signInEmail({ body: { email: body.email, password: body.password } });
      token = res.token;
      user = toAppUser(res.user as unknown as Record<string, unknown>);
    } catch (err) {
      if (err instanceof APIError) return json(c, 401, { error: 'invalid_credentials' });
      throw err;
    }
    if (user.status === 'disabled' || user.status === 'rejected') {
      users.revokeSessions(user.id);
      return json(c, 403, { error: 'account_disabled' });
    }
    // Sabih, Nov 20 (DECISIONS.md #129): password only for a verified member; the emailed code stays for the admin
    // and for an address that was never proven (sign-up, where the code is still asked, is the proof).
    return openSession(c, users.get(user.id) ?? user, token);
  });

  // ---- Continue with Google (DECISIONS.md #227) -------------------------------

  /** Whether the apps show "Continue with Google" and "Sign in with Apple". Public; follows .env. */
  app.get('/v1/auth/options', (c) => c.json({ google: google !== null, apple: apple !== null }));

  app.get('/v1/auth/google/start', (c) => {
    if (!google) return json(c, 404, { error: 'not_found' });
    const q = googleStartSchema.safeParse(c.req.query());
    if (!q.success) return json(c, 400, { error: 'invalid_request' });
    // A page is open here, not the app: send every answer back to the app.
    const url = requireAuthRate(c) ? googleFlows.start(q.data.app, q.data.challenge, google) : null;
    return c.redirect(url ?? backToApp(q.data.app, config.allowedOrigins[0], { error: 'rate_limited' }), 302);
  });

  app.get('/v1/auth/google/callback', async (c) => {
    const started = google ? googleFlows.returned(c.req.query('state') ?? '') : null;
    // Unknown or old: nobody to send it back to but the web app, which says to try again.
    if (!google || !googleExchange || !started) return c.redirect(backToApp('web', config.allowedOrigins[0], { error: 'google_expired' }), 302);
    const back = (params: { code: string } | { error: string }) => c.redirect(backToApp(started.app, config.allowedOrigins[0], params), 302);
    if (c.req.query('error')) return back({ error: 'google_cancelled' });
    const code = c.req.query('code') ?? '';
    if (!code || code.length > 2048) return back({ error: 'google_failed' });
    try {
      const claims = await googleExchange({ code, codeVerifier: started.codeVerifier, redirectUri: google.redirectUri });
      const done = googleFlows.finish(started.challenge, identityFromClaims(claims, { clientId: google.id, nonce: started.nonce }, deps.now?.() ?? Date.now()));
      return back(done ? { code: done } : { error: 'rate_limited' });
    } catch (err) {
      if (err instanceof GoogleSignInError) return back({ error: err.code });
      // The kind only: a message could carry part of the request.
      console.error(`[error] Google sign-in failed: ${err instanceof Error ? err.name : 'unknown'}`);
      return back({ error: 'google_failed' });
    }
  });

  /** The Birdbrain account for a person from Google or Apple: theirs already, one with the same proven address, or a new one. */
  async function accountFor(provider: Provider, who: GoogleIdentity | AppleIdentity): Promise<AppUser> {
    const linked = users.getByProvider(provider, who.sub);
    if (linked) return linked;
    const ctx = await auth.$context;
    const given = displayNameSchema.safeParse(who.name.trim().slice(0, 40).trim());
    const givenName = given.success ? given.data : who.email.split('@')[0].slice(0, 40);
    const existing = users.getByEmail(who.email);
    if (existing) {
      if (existing.status === 'disabled' || existing.status === 'rejected') return existing;
      const isAdmin = existing.role === 'admin' || existing.email.toLowerCase() === config.adminEmail;
      if (existing.emailVerified || isAdmin) {
        await ctx.internalAdapter.linkAccount({ userId: existing.id, providerId: provider, accountId: who.sub });
        try {
          await mailer.send(provider === 'google' ? googleAddedMail(existing.email) : appleAddedMail(existing.email));
        } catch (err) {
          console.error(`[error] ${provider}-added mail failed: ${describeMailError(err)}`);
        }
        return existing;
      }
      // Someone typed this address and a password but never proved it was theirs. Google or Apple just proved whose it is, so
      // nothing they set may open or colour the owner's account: password, half sign-ins, name and claimed invite go.
      await ctx.internalAdapter.deleteAccounts(existing.id);
      users.revokeSessions(existing.id);
      dropLoginChallenges(db, existing.id);
      emailInvites.release(existing.id);
      users.setName(existing.id, givenName);
      users.markEmailVerified(existing.id);
      await ctx.internalAdapter.linkAccount({ userId: existing.id, providerId: provider, accountId: who.sub });
      return admit(users.get(existing.id)!, true);
    }
    const made = await ctx.internalAdapter.createOAuthUser(
      { email: who.email, name: givenName, emailVerified: true },
      { providerId: provider, accountId: who.sub },
    );
    return admit(users.get(made.user.id)!, true);
  }

  app.post('/v1/auth/google/finish', async (c) => {
    if (!requireAuthRate(c)) return json(c, 429, { error: 'rate_limited' });
    const body = await readJson(c, googleFinishSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    const who = googleFlows.redeem(body.code, body.verifier);
    if (!who) return json(c, 400, { error: 'google_expired' });
    challenges.purgeExpired();
    const user = await accountFor('google', who);
    if (user.status === 'disabled' || user.status === 'rejected') return json(c, 403, { error: 'account_disabled' });
    if (body.invite) emailInvites.claim(body.invite, user.id, body.shareWithInviter === true);
    const session = await (await auth.$context).internalAdapter.createSession(user.id);
    return openSession(c, user, session.token);
  });

  // ---- Sign in with Apple (DECISIONS.md #232) ---------------------------------

  /** Apple asks for this when an account is deleted. The account is gone either way, so a failure is only logged. */
  async function revokeApple(token: string | null): Promise<void> {
    if (!apple || !token) return;
    try {
      await apple.revoke(token);
    } catch (err) {
      console.error(`[error] Apple revoke failed: ${err instanceof Error ? err.name : 'unknown'}`);
    }
  }

  /** Swaps the app's one-time code for who it is; the error code to answer otherwise. */
  async function fromApple(proof: { code: string; nonce: string }, name = ''): Promise<{ who: AppleIdentity; refreshToken: string | null } | { error: string }> {
    if (!apple || !appleKey) return { error: 'apple_failed' };
    try {
      const { claims, refreshToken } = await apple.exchange(proof.code);
      return { who: identityFromAppleClaims(claims, { clientId: appleKey.clientId, nonce: proof.nonce }, name, deps.now?.() ?? Date.now()), refreshToken };
    } catch (err) {
      if (err instanceof AppleSignInError) return { error: err.code };
      console.error(`[error] Apple sign-in failed: ${err instanceof Error ? err.name : 'unknown'}`);
      return { error: 'apple_failed' };
    }
  }

  app.post('/v1/auth/apple/finish', async (c) => {
    if (!apple) return json(c, 404, { error: 'not_found' });
    if (!requireAuthRate(c)) return json(c, 429, { error: 'rate_limited' });
    const body = await readJson(c, appleFinishSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    const got = await fromApple(body, body.name);
    if ('error' in got) return json(c, 400, { error: got.error });
    challenges.purgeExpired();
    const user = await accountFor('apple', got.who);
    if (user.status === 'disabled' || user.status === 'rejected') return json(c, 403, { error: 'account_disabled' });
    if (got.refreshToken) users.setAppleToken(user.id, got.refreshToken);
    const session = await (await auth.$context).internalAdapter.createSession(user.id);
    return openSession(c, user, session.token);
  });

  app.post('/v1/auth/verify', async (c) => {
    if (!requireAuthRate(c)) return json(c, 429, { error: 'rate_limited' });
    const body = await readJson(c, verifySchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    const ch = challenges.verify(body.challenge, body.code);
    if (!ch) return json(c, 401, { error: 'invalid_code' });
    const before = users.get(ch.user_id);
    users.markEmailVerified(ch.user_id);
    const proven = users.get(ch.user_id);
    const expiresAt = users.sessionExpiry(ch.session_token);
    if (!proven || !expiresAt) return json(c, 401, { error: 'invalid_code' });
    // The code proves the address, so a new account is a member from here (DECISIONS.md #244).
    const user = await admit(proven, before?.emailVerified === false);
    // An invite claimed by an account that is already approved becomes a friendship now (DECISIONS.md #80).
    if (user.status === 'approved') await befriendInviters(user.id, null);
    return json(c, 200, { token: ch.session_token, expiresAt: expiresAt.toISOString(), user: publicUser(user) });
  });

  /**
   * "Forgot password?" (DECISIONS.md #78): always the same answer, so it reveals nothing. A link
   * goes out only for an account that can sign in (not disabled or rejected) and has a password.
   */
  app.post('/v1/auth/forgot-password', async (c) => {
    if (!requireAuthRate(c)) return json(c, 429, { error: 'rate_limited' });
    const body = await readJson(c, forgotSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    if (!loginByEmail.allow(`email:${body.email}`)) return json(c, 429, { error: 'rate_limited' });
    const user = users.getByEmail(body.email);
    // Someone who only uses Google or Apple sets a first password this way (DECISIONS.md #227, #232).
    const ways = user ? users.signInWays(user.id) : null;
    if (user && user.status !== 'disabled' && user.status !== 'rejected' && (ways?.password || ways?.google || ways?.apple)) {
      const token = await createResetToken(auth, user.id);
      try {
        await mailer.send(resetLinkMail(user.email, resetLink(config.allowedOrigins[0], token), 'self'));
      } catch (err) {
        // Answering differently would say the address exists; the person can ask again.
        console.error(`[error] reset mail failed: ${describeMailError(err)}`);
      }
    }
    return json(c, 200, { ok: true });
  });

  /**
   * Choose a new password with the link's token. Better Auth's `resetPassword` checks the length,
   * consumes the token once and (revokeSessionsOnPasswordReset) ends every session; we also drop
   * half-finished sign-ins and send the "password changed" notice.
   */
  app.post('/v1/auth/reset-password', async (c) => {
    if (!requireAuthRate(c)) return json(c, 429, { error: 'rate_limited' });
    const body = await readJson(c, resetSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    const userId = await resetTokenUser(auth, body.token);
    if (!userId) return json(c, 400, { error: 'invalid_token' });
    try {
      await auth.api.resetPassword({ body: { token: body.token, newPassword: body.newPassword } });
    } catch (err) {
      if (err instanceof APIError) return json(c, 400, { error: 'invalid_token' });
      throw err;
    }
    dropLoginChallenges(db, userId);
    const user = users.get(userId);
    if (user) {
      try {
        await mailer.send(passwordChangedMail(user.email, 'reset'));
      } catch (err) {
        console.error(`[error] password-changed mail failed: ${describeMailError(err)}`);
      }
    }
    return json(c, 200, { ok: true });
  });

  app.post('/v1/auth/refresh', async (c) => {
    const s = await sessionUser(c);
    if (!s) return json(c, 401, { error: 'unauthorized' });
    const expiresAt = users.sessionExpiry(s.token);
    return json(c, 200, { token: s.token, expiresAt: expiresAt?.toISOString() ?? null, user: publicUser(s.user) });
  });

  app.post('/v1/auth/logout', async (c) => {
    const s = await sessionUser(c);
    if (!s) return json(c, 401, { error: 'unauthorized' });
    await auth.api.signOut({ headers: c.req.raw.headers });
    return json(c, 200, { ok: true });
  });

  app.get('/v1/me', async (c) => {
    const s = await sessionUser(c);
    if (!s) return json(c, 401, { error: 'unauthorized' });
    // Also lets in someone who was still waiting when DECISIONS.md #244 came.
    return json(c, 200, { user: publicUser(await admit(s.user)) });
  });

  /** The ways into this account, for My account: "Change password" or "Set a password", and how deleting it is confirmed (#227). */
  app.get('/v1/me/sign-in', async (c) => {
    const s = await sessionUser(c);
    if (!s) return json(c, 401, { error: 'unauthorized' });
    return json(c, 200, users.signInWays(s.user.id));
  });

  // What's new memory (DECISIONS.md #112): any signed-in account, approved or not.
  app.get('/v1/me/whats-new', async (c) => {
    const s = await sessionUser(c);
    if (!s) return json(c, 401, { error: 'unauthorized' });
    return json(c, 200, whatsNew.get(s.user.id));
  });

  app.post('/v1/me/whats-new', async (c) => {
    const s = await sessionUser(c);
    if (!s) return json(c, 401, { error: 'unauthorized' });
    const body = await readJson(c, whatsNewSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    return json(c, 200, whatsNew.merge(s.user.id, body));
  });

  app.post('/v1/me/name', async (c) => {
    const s = await sessionUser(c);
    if (!s) return json(c, 401, { error: 'unauthorized' });
    const body = await readJson(c, nameSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    users.setName(s.user.id, body.name);
    return json(c, 200, { ok: true, user: publicUser({ ...s.user, name: body.name }) });
  });

  /**
   * Change my own password with Better Auth's `changePassword` (it checks the
   * current password and hashes the new one). Every other session ends; the
   * caller gets a fresh token. A short notice mail follows; its failure is logged only.
   */
  app.post('/v1/me/password', async (c) => {
    if (!requireAuthRate(c)) return json(c, 429, { error: 'rate_limited' });
    const s = await sessionUser(c);
    if (!s) return json(c, 401, { error: 'unauthorized' });
    const body = await readJson(c, changePasswordSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    let token: string | null;
    try {
      const res = await auth.api.changePassword({ body: { currentPassword: body.currentPassword, newPassword: body.newPassword, revokeOtherSessions: true }, headers: c.req.raw.headers });
      token = res.token;
    } catch (err) {
      if (err instanceof APIError) return json(c, 400, { error: 'wrong_current_password' });
      throw err;
    }
    const expiresAt = token ? users.sessionExpiry(token) : null;
    if (!token || !expiresAt) return json(c, 401, { error: 'unauthorized' });
    try {
      await mailer.send(passwordChangedMail(s.user.email));
    } catch (err) {
      console.error(`[error] password-changed mail failed: ${describeMailError(err)}`);
    }
    return json(c, 200, { token, expiresAt: expiresAt.toISOString(), user: publicUser(s.user) });
  });

  /**
   * Delete the account and everything the server holds for it, immediately
   * and permanently (server/src/account-deletion.ts). The caller must give the
   * password again and type DELETE. The admin account is refused: it is the
   * only one that can approve people. The confirmation mail goes out after the
   * commit; a mail failure is logged and does not change the answer.
   */
  app.post('/v1/me/delete', async (c) => {
    const s = await sessionUser(c);
    if (!s) return json(c, 401, { error: 'unauthorized' });
    if (s.user.role === 'admin') return json(c, 400, { error: 'admin_account' });
    const body = await readJson(c, deleteSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    if (body.confirm !== 'DELETE') return json(c, 400, { error: 'confirm_mismatch' });
    if ('google' in body) {
      const who = googleFlows.redeem(body.google.code, body.google.verifier);
      if (!who) return json(c, 400, { error: 'google_expired' });
      if (users.getByProvider('google', who.sub)?.id !== s.user.id) return json(c, 400, { error: 'wrong_google_account' });
    } else if ('apple' in body) {
      const got = await fromApple(body.apple);
      if ('error' in got) return json(c, 400, { error: got.error });
      if (users.getByProvider('apple', got.who.sub)?.id !== s.user.id) return json(c, 400, { error: 'wrong_apple_account' });
      if (got.refreshToken) users.setAppleToken(s.user.id, got.refreshToken);
    } else {
      try {
        // Better Auth checks the password; the session it creates is deleted with the rest.
        await auth.api.signInEmail({ body: { email: s.user.email, password: body.password } });
      } catch (err) {
        if (err instanceof APIError) return json(c, 400, { error: 'wrong_password' });
        throw err;
      }
    }
    const appleToken = users.appleToken(s.user.id);
    deleteUserCompletely(db, s.user.id, s.user.email);
    await revokeApple(appleToken);
    try {
      await mailer.send(deletionMail(s.user.email));
    } catch (err) {
      console.error(`[error] deletion mail failed: ${describeMailError(err)}`);
    }
    return json(c, 200, { ok: true });
  });

  // ---- friends (approved members only; DECISIONS.md #44) ---------------------

  /** 401 for no session, 403 `not_approved` for pending/rejected/disabled, else the member. */
  async function requireMember(c: Context): Promise<{ user: AppUser } | { error: Response }> {
    const s = await sessionUser(c);
    if (!s) return { error: json(c, 401, { error: 'unauthorized' }) };
    if (s.user.status !== 'approved') return { error: json(c, 403, { error: 'not_approved' }) };
    return { user: s.user };
  }

  const INVITE_SENT = { ok: true, message: 'Invite sent', newAccount: false };
  /** Sabih's choice (DECISIONS.md #80): the sender is told when the address has no account yet. */
  const INVITE_NEW = { ok: true, message: 'They don’t have an account yet, so we emailed them an invite. They can accept it once they join with that address.', newAccount: true };

  /**
   * An address with an account answers "Invite sent" (a mail goes out only when it is an approved
   * member, not the caller, not already a friend and with no open invite). An address with no
   * account gets a Create account link (DECISIONS.md #80) and the answer says so. 429 only for the
   * caller's own daily cap, which counts every attempt.
   */
  app.post('/v1/friends/invite', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    const body = await readJson(c, inviteSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    const now = Date.now();
    if (friends.invitesToday(m.user.id, now) >= invitesPerDay) return json(c, 429, { error: 'rate_limited' });
    friends.recordInviteAttempt(m.user.id, now);
    friends.purgeExpired(now);
    emailInvites.purgeExpired(now);
    const target = users.getByEmail(body.email);
    if (!target) {
      if (!emailInvites.openFor(m.user.id, body.email, now)) {
        // Anyone can have an account, so these mails to strangers are also counted for everyone together (#244).
        if (friends.invitesToday(JOIN_INVITES_SCOPE, now) >= config.JOIN_INVITES_DAILY_GLOBAL) return json(c, 429, { error: 'rate_limited' });
        friends.recordInviteAttempt(JOIN_INVITES_SCOPE, now);
        const token = emailInvites.create(m.user.id, body.email, now);
        try {
          await mailer.send(joinInviteMail(body.email, m.user.name, `${config.allowedOrigins[0]}/#/signup?invite=${encodeURIComponent(token)}`));
        } catch (err) {
          console.error(`[error] join invite mail failed: ${describeMailError(err)}`);
        }
      }
      return json(c, 200, INVITE_NEW);
    }
    const sendable = target.id !== m.user.id && target.status === 'approved' && !blocks.between(m.user.id, target.id) && !friends.areFriends(m.user.id, target.id) && !friends.openInviteBetween(m.user.id, target.id, now);
    if (sendable) {
      friends.createInvite(m.user.id, target.id, now);
      try {
        await mailer.send({
          to: target.email,
          subject: 'A friend invite on Birdbrain',
          text: `${m.user.name} invited you to be friends on Sabih’s Birdbrain.\n\nTo accept or decline, open Birdbrain on your iPhone and go to Settings › Account › Friends and sharing.\n\nFriends can share which birds they have spotted and the date they last spotted each one, and nothing else, and only if they turn sharing on. The invite expires in ${INVITE_TTL_DAYS} days. If you do not know this person, ignore this message.`,
        });
      } catch (err) {
        // The invite is stored and shows up in the app; the mail is only a nudge.
        console.error(`[error] invite mail failed: ${describeMailError(err)}`);
      }
    }
    return json(c, 200, INVITE_SENT);
  });

  /** Who sent an invite link, for the Create account page; 404 for an unknown, used or expired link. */
  app.post('/v1/auth/invite-info', async (c) => {
    if (!requireAuthRate(c)) return json(c, 429, { error: 'rate_limited' });
    const body = await readJson(c, inviteInfoSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    const info = emailInvites.info(body.token);
    return info ? json(c, 200, info) : json(c, 404, { error: 'not_found' });
  });

  app.get('/v1/friends', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    const now = Date.now();
    friends.purgeExpired(now);
    return json(c, 200, { friends: friends.friendsOf(m.user.id), invites: friends.incomingInvites(m.user.id, now), blocked: blocks.blockedBy(m.user.id) });
  });

  app.post('/v1/friends/invites/:id/:action', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    const id = idParam.safeParse(c.req.param('id'));
    const action = c.req.param('action');
    if (!id.success || (action !== 'accept' && action !== 'decline')) return json(c, 400, { error: 'invalid_request' });
    const ok = action === 'accept' ? friends.accept(id.data, m.user.id) : friends.decline(id.data, m.user.id);
    if (!ok) return json(c, 404, { error: 'not_found' });
    return json(c, 200, { ok: true });
  });

  /** Idempotent: 200 whether or not the pair was friends, so ids cannot be probed. */
  app.post('/v1/friends/:id/remove', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    const id = idParam.safeParse(c.req.param('id'));
    if (!id.success) return json(c, 400, { error: 'invalid_request' });
    friends.removeFriend(m.user.id, id.data);
    return json(c, 200, { ok: true });
  });

  /**
   * Block a friend or whoever sent me an invite, and with a reason report them to the admin too (DECISIONS.md #230).
   * The block holds even when the report's mail fails; then the answer says so.
   */
  app.post('/v1/blocks', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    if (!blocksByUser.allow(m.user.id)) return json(c, 429, { error: 'rate_limited' });
    const body = await readJson(c, blockSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    const otherId = blocks.target(m.user.id, body.kind, body.id);
    const other = otherId ? users.get(otherId) : null;
    if (!other) return json(c, 404, { error: 'not_found' });
    blocks.block(m.user.id, other.id);
    if (body.report) {
      try {
        await mailer.send(reportMail(config.adminEmail, m.user, other, body.report, ADMIN_USERS_PLACE));
      } catch (err) {
        console.error(`[error] report mail failed: ${describeMailError(err)}`);
        return json(c, 502, { error: 'report_not_sent' });
      }
    }
    return json(c, 200, { ok: true });
  });

  /** Lift a block. Idempotent, so ids cannot be probed. */
  app.post('/v1/blocks/:id/remove', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    const id = idParam.safeParse(c.req.param('id'));
    if (!id.success) return json(c, 400, { error: 'invalid_request' });
    blocks.unblock(m.user.id, id.data);
    return json(c, 200, { ok: true });
  });

  /**
   * Share my species list with one friend, or stop (DECISIONS.md #79). Only my direction changes;
   * 404 when we are not friends, so ids cannot be probed beyond what the friends list shows.
   */
  app.post('/v1/friends/:id/share', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    const id = idParam.safeParse(c.req.param('id'));
    const body = await readJson(c, shareSchema);
    if (!id.success || !body) return json(c, 400, { error: 'invalid_request' });
    if (!friends.setSharing(m.user.id, id.data, body.on)) return json(c, 404, { error: 'not_found' });
    return json(c, 200, { ok: true, sharing: body.on });
  });

  /** Each friend who shares with me: display name and (scientific name, last-seen day) pairs; nothing else. */
  app.get('/v1/friends/species', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    // Each friend's account list across their devices, while their "Share my species list" is on (DECISIONS.md #139).
    return json(c, 200, { friends: friends.friendsSpecies(m.user.id, (id) => birdList.sharedWithFriends(id)) });
  });

  /** A list's problem, if any: an unknown scientific name, or the same bird twice. */
  const listProblem = (species: Array<{ sci: string }>): 'unknown_species' | 'invalid_request' | null => {
    if (species.some((s) => !labels.has(s.sci))) return 'unknown_species';
    return new Set(species.map((s) => s.sci)).size === species.length ? null : 'invalid_request';
  };

  /**
   * The account's bird list across devices (DECISIONS.md #139): the union of every device's set, the devices, and
   * whether it is shared with friends. Members only, like sharing.
   */
  app.get('/v1/me/birds', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    return json(c, 200, birdList.view(m.user.id));
  });

  /** One device's whole set replaces what it sent before; the answer is the account's list as above. */
  app.post(BIRDS_SYNC_PATH, async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    const body = await readJson(c, birdSyncSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    const problem = listProblem(body.species);
    if (problem) return json(c, 400, { error: problem });
    try {
      birdList.sync(m.user.id, body.deviceId, body.label, body.species);
    } catch (e) {
      if (e instanceof TooManyDevicesError) return json(c, 409, { error: 'too_many_devices' });
      throw e;
    }
    return json(c, 200, birdList.view(m.user.id));
  });

  /** "Forget this device" on My account: its birds leave the account's list (another device's copy of a bird stays). */
  app.post('/v1/me/birds/devices/:id/forget', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    const id = z.string().regex(/^[A-Za-z0-9-]{8,64}$/).safeParse(c.req.param('id'));
    if (!id.success) return json(c, 400, { error: 'invalid_request' });
    if (!birdList.forget(m.user.id, id.data)) return json(c, 404, { error: 'not_found' });
    return json(c, 200, birdList.view(m.user.id));
  });

  /** "Share my species list" for the whole account: friends see the list, or nothing; the list itself stays. */
  app.post('/v1/me/sharing', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    const body = await readJson(c, shareSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    birdList.setSharing(m.user.id, body.on);
    return json(c, 200, birdList.view(m.user.id));
  });

  /**
   * From apps before DECISIONS.md #139, which upload only while sharing is on: merged into "Earlier uploads" (new
   * birds are added, last-seen days only move later, nothing is removed; #127) and the account counts as sharing.
   */
  app.post(SPECIES_UPLOAD_PATH, async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    const body = await readJson(c, sharedSpeciesSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    const problem = listProblem(body.species);
    if (problem) return json(c, 400, { error: problem });
    friends.mergeSharedSpecies(m.user.id, body.species);
    birdList.setSharing(m.user.id, true);
    return json(c, 200, { ok: true, count: friends.sharedSpeciesCount(m.user.id) });
  });

  /** Birds the person deleted in the app (all their sightings of it are gone), taken off the shared list. */
  app.post(SPECIES_REMOVE_PATH, async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    const body = await readJson(c, removeSpeciesSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    const removed = friends.removeSharedSpecies(m.user.id, [...new Set(body.species)]);
    return json(c, 200, { ok: true, removed, count: friends.sharedSpeciesCount(m.user.id) });
  });

  /** From apps before DECISIONS.md #139: sharing off, and "Earlier uploads" goes as it used to. */
  app.post('/v1/me/species/clear', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    friends.clearSharedSpecies(m.user.id);
    birdList.setSharing(m.user.id, false);
    return json(c, 200, { ok: true });
  });

  // ---- admin ----------------------------------------------------------------

  async function requireAdmin(c: Context): Promise<AppUser | null> {
    const s = await sessionUser(c);
    if (!s || s.user.role !== 'admin' || s.user.status !== 'approved') return null;
    return s.user;
  }

  app.get('/v1/admin/users', async (c) => {
    if (!(await requireAdmin(c))) return json(c, 403, { error: 'forbidden' });
    return json(c, 200, { users: users.list().map((u) => ({ ...publicUser(u), emailVerified: u.emailVerified, createdAt: u.createdAt.toISOString() })) });
  });

  /** Admin › Usage (DECISIONS.md #121): the anonymous usage counts read back from PostHog, cached 15 minutes. */
  app.get('/v1/admin/usage', async (c) => {
    if (!(await requireAdmin(c))) return json(c, 403, { error: 'forbidden' });
    const parsed = z.enum(USAGE_RANGES).safeParse(c.req.query('range') ?? '7d');
    if (!parsed.success) return json(c, 400, { error: 'invalid_range' });
    try {
      return json(c, 200, await usageStats.report(parsed.data));
    } catch (e) {
      if (e instanceof UsageUnavailableError) return json(c, 502, { error: 'usage_unavailable' });
      throw e;
    }
  });

  /** Per-day token and cost totals for /v1/ask (DECISIONS.md #48): numbers only, no questions. */
  app.get('/v1/admin/ask-costs', async (c) => {
    if (!(await requireAdmin(c))) return json(c, 403, { error: 'forbidden' });
    return json(c, 200, {
      model: config.GEMINI_MODEL,
      days: costs.summary(COST_SUMMARY_DAYS),
      // Monthly Gemini cap (#53): admin-only, never on /health.
      month: costs.monthStatus(Math.round(config.GEMINI_MONTHLY_CAP_USD * 1_000_000)),
      anthropicMonth: deps.anthropicSpend?.monthStatus(Math.round(config.ANTHROPIC_MONTHLY_CAP_USD * 1_000_000)) ?? null,
      // Which provider answered (DECISIONS.md #49): one row per provider over the same window, with the configured model names.
      providerOrder: config.providerOrder,
      models: { ollama: config.OLLAMA_MODEL, gemini: config.GEMINI_MODEL, anthropic: config.ANTHROPIC_MODEL ?? null },
      providers: providerUsage.totals(PROVIDER_SUMMARY_DAYS),
      // Estimated Claude spend over the same window from its token totals and list price (DECISIONS.md #91); null without a price.
      estimates: {
        anthropic: (() => {
          const t = providerUsage.totals(PROVIDER_SUMMARY_DAYS).find((x) => x.provider === 'anthropic');
          return t ? anthropicCostMicros(config.ANTHROPIC_MODEL, t.promptTokens, t.answerTokens) : 0;
        })(),
      },
    });
  });

  /** The target of an admin action on another account: 400 for the admin's own (or any admin) account, 404 if unknown. */
  async function adminTarget(c: Context): Promise<{ target: AppUser } | { error: Response }> {
    const admin = await requireAdmin(c);
    if (!admin) return { error: json(c, 403, { error: 'forbidden' }) };
    const id = idParam.safeParse(c.req.param('id'));
    if (!id.success) return { error: json(c, 400, { error: 'invalid_request' }) };
    const target = users.get(id.data);
    if (id.data === admin.id || target?.role === 'admin') return { error: json(c, 400, { error: 'own_account' }) };
    if (!target) return { error: json(c, 404, { error: 'not_found' }) };
    return { target };
  }

  /**
   * Send a user the same reset link as "Forgot password?" (DECISIONS.md #61, #78). Nothing changes
   * until they use it; the admin never sees a password. `emailed: false` means the mail failed.
   */
  app.post('/v1/admin/users/:id/reset-password', async (c) => {
    const t = await adminTarget(c);
    if ('error' in t) return t.error;
    const ways = users.signInWays(t.target.id);
    if (!ways.password && !ways.google && !ways.apple) return json(c, 400, { error: 'no_password_account' });
    const token = await createResetToken(auth, t.target.id);
    let emailed = false;
    try {
      await mailer.send(resetLinkMail(t.target.email, resetLink(config.allowedOrigins[0], token), 'admin'));
      emailed = true;
    } catch (err) {
      console.error(`[error] reset mail failed: ${describeMailError(err)}`);
    }
    return json(c, 200, { ok: true, emailed });
  });

  /** Delete a user with the same one-transaction wipe as /v1/me/delete; the body must repeat the address. */
  app.post('/v1/admin/users/:id/delete', async (c) => {
    const t = await adminTarget(c);
    if ('error' in t) return t.error;
    const body = await readJson(c, adminDeleteSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    if (body.confirm.trim().toLowerCase() !== t.target.email.toLowerCase()) return json(c, 400, { error: 'confirm_mismatch' });
    const appleToken = users.appleToken(t.target.id);
    deleteUserCompletely(db, t.target.id, t.target.email);
    await revokeApple(appleToken);
    let emailed = false;
    try {
      await mailer.send(deletionMail(t.target.email));
      emailed = true;
    } catch (err) {
      console.error(`[error] deletion mail failed: ${describeMailError(err)}`);
    }
    return json(c, 200, { ok: true, emailed });
  });

  const transitions: Record<string, UserStatus> = { approve: 'approved', reject: 'rejected', disable: 'disabled' };
  app.post('/v1/admin/users/:id/:action', async (c) => {
    const admin = await requireAdmin(c);
    if (!admin) return json(c, 403, { error: 'forbidden' });
    const id = idParam.safeParse(c.req.param('id'));
    const status = transitions[c.req.param('action')];
    if (!id.success || !status) return json(c, 400, { error: 'invalid_request' });
    if (id.data === admin.id) return json(c, 400, { error: 'cannot_change_own_status' });
    const target = users.get(id.data);
    if (!target) return json(c, 404, { error: 'not_found' });
    users.setStatus(id.data, status);
    let emailed = false;
    if (status === 'approved' && target.status !== 'approved') {
      // Claimed invites become friendships first, so the approval mail can name them (DECISIONS.md #80).
      const joined = await befriendInviters(target.id, target.name || target.email.split('@')[0]);
      const names = joined.map((j) => j.inviterName);
      const friendsLine = names.length ? `\n\nYou and ${names.join(', ')} are now friends on Birdbrain. Manage what you share in the app, under Settings › Account › Friends and sharing.` : '';
      // The approval itself is already saved; a mail failure must not undo or hide it.
      try {
        await mailer.send({ to: target.email, subject: 'Your Birdbrain account is approved', text: `Sabih approved your account. Sign in again to use member features.${friendsLine}` });
        emailed = true;
      } catch (err) {
        console.error(`[error] approval mail failed: ${describeMailError(err)}`);
      }
    }
    return json(c, 200, { ok: true, user: publicUser({ ...target, status }), emailed });
  });

  /**
   * "How sure is it?" (DECISIONS.md #220): has anyone reported this bird to eBird near the phone in the last 30 days?
   * A count and a day, never where or by whom. Members only; nothing is kept but the hourly eBird cache.
   */
  app.post('/v1/nearby-reports', async (c) => {
    const m = await requireMember(c);
    if ('error' in m) return m.error;
    if (!reportsByUser.allow(m.user.id)) return json(c, 429, { error: 'rate_limited' });
    const body = await readJson(c, nearbyReportsSchema);
    if (!body) return json(c, 400, { error: 'invalid_request' });
    if (!labels.has(body.species)) return json(c, 400, { error: 'unknown_species' });
    const ebird = ebirdFor(c);
    if (!ebird) return json(c, 503, { error: 'ebird_unavailable' });
    try {
      return json(c, 200, await nearbyReports(ebird, body.species, labels.byScientific.get(body.species), body.lat, body.lon));
    } catch (e) {
      console.warn(`[nearby-reports] ${e instanceof Error ? e.message : 'failed'}`);
      return json(c, 502, { error: 'ebird_unavailable' });
    }
  });

  // ---- ask ------------------------------------------------------------------

  // How many questions are left today, for the line above the box before the first one (#248).
  app.get('/v1/ask/left', async (c) => {
    const s = await sessionUser(c);
    if (!s) return json(c, 401, { error: 'unauthorized' });
    return json(c, 200, { left: Math.max(0, (s.user.role === 'admin' ? adminCaps : caps).perUserDaily - usage.get(`user:${s.user.id}`)) });
  });

  app.post('/v1/ask', async (c) => {
    if (!askByIp.allow(`ip:${clientIp(c)}`)) return json(c, 429, { error: 'rate_limited' });
    const s = await sessionUser(c);
    if (!s) return json(c, 401, { error: 'unauthorized' });
    // Per account too, so changing networks does not raise the pace (#221).
    if (!askByUser.allow(s.user.id)) return json(c, 429, { error: 'rate_limited' });
    if (!deps.model) return json(c, 502, { error: 'model_unavailable' });
    let raw: unknown;
    try {
      raw = (c.req.header('content-type') ?? '').toLowerCase().startsWith('application/json') ? await c.req.json() : null;
    } catch {
      raw = null;
    }
    if (raw === null) return json(c, 400, { error: 'invalid_request' });
    // Three a day about birds they have found, so opening the app to everyone cannot run up the AI bill (#229).
    const admin = s.user.role === 'admin';
    const mine = admin ? adminCaps : caps;
    const ownsBird = admin || config.ASK_OWN_BIRDS_ONLY === 'false' ? undefined : (id: string, species: string) => birdList.has(id, namesOf(species));
    const out = await answerQuestion({ labels, wiki: deps.wiki, article: deps.article, natureserve: deps.natureserve, ebird: ebirdFor(c), model: deps.model, usage, caps: mine, maxQuestionChars: config.ASK_MAX_QUESTION_CHARS, ownsBird, answers, costs, log: (line) => console.info(line) }, s.user, raw);
    // How many are left today, so the apps can say so before the last one is gone.
    if (out.status === 200) return json(c, 200, { ...out.body, left: Math.max(0, mine.perUserDaily - usage.get(`user:${s.user.id}`)) });
    return json(c, out.status, out.body);
  });

  return app;
}

export type App = ReturnType<typeof createApp>;
