import { Emitter } from '../shared/emitter';
import type { GoogleProof } from './google';

export type UserStatus = 'pending' | 'approved' | 'rejected' | 'disabled';
export type UserRole = 'member' | 'admin';

export interface AuthUser {
  id: string;
  email: string;
  name: string;
  status: UserStatus;
  role: UserRole;
}

export interface AdminUser extends AuthUser {
  emailVerified: boolean;
  createdAt: string;
}

export interface AskAnswer {
  answer: string;
  /** The Wikipedia page (kept for older servers; `sources` lists everything used). */
  source: { title: string; url: string };
  /** Sections the answer cites ("[Wikipedia – Diet]"), with links. Absent from older servers. */
  citations?: Array<{ section: string; url: string; source?: string }>;
  /** Whether the full article sections or only the summary were available. */
  context?: 'article' | 'summary';
  /** True when the server reused an earlier answer to the same question (no model call). */
  cached?: boolean;
  /** Every source the answer drew on: Wikipedia, NatureServe Explorer, eBird (when available). */
  sources?: Array<{ name: string; url: string }>;
  /** The region code the server used. */
  region?: string;
  /** Questions left today (DECISIONS.md #229). Absent from older servers. */
  left?: number;
}

/** One UTC day of /v1/ask spend as the admin endpoint reports it (counts only, no questions). */
export interface AskCostDay {
  day: string;
  requests: number;
  promptTokens: number;
  answerTokens: number;
  thinkingTokens: number;
  cachedTokens: number;
  /** Estimated cost in micro-dollars (1,000,000 = $1). */
  costMicros: number;
  unpricedRequests: number;
  cacheHits: number;
}

/** One provider's totals over the admin window: which service answered, how often it was reached by fallback, its tokens. */
export type AskProviderName = 'ollama' | 'gemini' | 'anthropic';

export interface AskProviderTotals {
  provider: AskProviderName;
  requests: number;
  promptTokens: number;
  answerTokens: number;
  fallbacks: number;
}

/** This UTC month's estimated Gemini spend against the hard cap (admin only). */
export interface AskCostMonth {
  month: string;
  spentMicros: number;
  capMicros: number;
  percent: number;
  alertsSent: number[];
}

export interface AskCostSummary {
  model: string;
  days: AskCostDay[];
  month?: AskCostMonth;
  providerOrder?: AskProviderName[];
  models?: Partial<Record<AskProviderName, string | null>>;
  providers?: AskProviderTotals[];
  /** Estimated Claude spend over the window, micro-dollars; null when its model has no listed price (DECISIONS.md #91). */
  estimates?: { anthropic?: number | null };
}

/** What goes to the server with a question (shaped on the device by src/geo/region.ts). */
export interface AskOptions {
  region?: string;
  near?: { lat: number; lon: number };
}

/** A friend as the server lists it: id, display name, since when. */
export interface Friend {
  id: string;
  name: string;
  since: number;
  /** Whether my species list goes to this friend (DECISIONS.md #79); older servers leave it out. */
  sharing?: boolean;
}

/** Someone I blocked (DECISIONS.md #230). */
export interface BlockedPerson {
  id: string;
  name: string;
}

export type ReportReason = 'name' | 'unwanted' | 'other';

/** An invite addressed to me, pending and unexpired; only the inviter's display name travels. */
export interface FriendInvite {
  id: string;
  fromName: string;
  createdAt: number;
  expiresAt: number;
}

/** One species in a shared list: scientific name and the local calendar day it was last spotted. */
export interface SharedSpecies {
  sci: string;
  lastSeen: string;
}

/** One of the account's devices in its bird list (DECISIONS.md #139). */
export interface BirdDevice {
  id: string;
  label: string;
  count: number;
  /** Epoch ms of its last sync; null for "Earlier uploads". */
  syncedAt: number | null;
}

/** The account's bird list across devices, whether friends see it, and the devices it comes from. */
export interface BirdListView {
  /** null for an account that never chose. */
  sharing: boolean | null;
  species: SharedSpecies[];
  devices: BirdDevice[];
}

export interface FriendSpecies {
  id: string;
  displayName: string;
  species: SharedSpecies[];
}

interface StoredSession {
  token: string;
  expiresAt: string | null;
  user: AuthUser;
}

export class ApiError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
  ) {
    super(code);
  }
}

export const SESSION_KEY = 'birdbrain.auth.v1';

/** Why the admin account has no delete flow (the server answers `admin_account`). */
export const ADMIN_DELETE_MESSAGE = 'The admin account can’t be deleted here.';

/** Human-readable text for API error codes. */
export function describeApiError(e: unknown): string {
  if (!(e instanceof ApiError)) return e instanceof Error && e.name === 'TypeError' ? 'Could not reach the server. Check your connection.' : 'Something went wrong.';
  switch (e.code) {
    case 'invalid_credentials':
      return 'Email or password is wrong.';
    case 'invalid_code':
      return 'That code is wrong or has expired. Sign in again to get a new one.';
    case 'rate_limited':
      return 'Too many attempts. Wait a few minutes and try again.';
    case 'email_unavailable':
      return 'Couldn’t send your code. Try again in a minute.';
    case 'account_disabled':
      return 'This account is disabled.';
    case 'not_approved':
      return 'Your account is awaiting approval.';
    case 'user_cap':
      return 'You’ve reached today’s limit of questions. Try again tomorrow.';
    case 'not_your_bird':
      return 'You can ask only about birds you’ve found.';
    case 'report_not_sent':
      return 'They are blocked, but your report didn’t send. Please use Support in Settings instead.';
    case 'global_cap':
      return 'Today’s question limit is used up. Try tomorrow.';
    case 'no_wikipedia_summary':
      return 'There is no Wikipedia summary to answer from for this species.';
    case 'wikipedia_unavailable':
    case 'model_unavailable':
      return 'Busy right now. Try again in a few minutes.';
    case 'unauthorized':
      return 'Please sign in again.';
    case 'payload_too_large':
      return 'That request is too large.';
    case 'invalid_request':
      return 'Not accepted. Check what you typed.';
    case 'not_found':
      return 'That invite is no longer open.';
    case 'unknown_species':
      return 'The server did not recognise a species in your list. Update the app and try again.';
    case 'admin_account':
      return ADMIN_DELETE_MESSAGE;
    case 'wrong_password':
      return 'That password is wrong. Your account was not deleted.';
    case 'confirm_mismatch':
      return 'Type DELETE in capitals to confirm. Your account was not deleted.';
    case 'wrong_current_password':
      return 'Your current password is wrong. Nothing was changed.';
    case 'own_account':
      return 'You can’t reset or delete the admin account from this page.';
    case 'no_password_account':
      return 'This account has no password to reset.';
    // "Continue with Google" (DECISIONS.md #227).
    case 'google_expired':
      return 'That Google sign-in expired. Try again.';
    case 'google_failed':
      return 'Google sign-in didn’t work. Try again, or use your email and password.';
    case 'google_email':
      return 'Google can’t vouch for that address. Use a Gmail address, or your email and password.';
    case 'google_cancelled':
      return 'Google sign-in was cancelled.';
    case 'wrong_google_account':
      return 'That is a different Google account. Your account was not deleted.';
    case 'forbidden':
      return 'Only the admin can do that.';
    case 'invalid_token':
      return 'Link expired or already used. Ask for a new one.';
    default:
      return `Request failed (${e.status}).`;
  }
}

export function parseStoredSession(raw: string | null): StoredSession | null {
  if (!raw) return null;
  try {
    const s = JSON.parse(raw) as Partial<StoredSession>;
    if (typeof s.token !== 'string' || !s.user || typeof s.user.email !== 'string') return null;
    if (s.expiresAt && new Date(s.expiresAt).getTime() < Date.now()) return null;
    return { token: s.token, expiresAt: s.expiresAt ?? null, user: s.user as AuthUser };
  } catch {
    return null;
  }
}

/** Talks to the Birdbrain API with bearer tokens stored in localStorage. */
/** Admin › Usage (server/src/usage-stats.ts). */
export type UsageRange = 'today' | '7d' | '30d';
export interface UsageCount {
  value: string;
  count: number;
}
export interface UsageReport {
  configured: true;
  range: UsageRange;
  updatedAt: string;
  stale: boolean;
  tiles: { visitorsPerDay: number | null; listens: number; foundShare: number | null; medianListenSec: number | null };
  days: Array<{ day: string; visitors: number; listens: number }>;
  screens: UsageCount[];
  layouts: UsageCount[];
  backends: UsageCount[];
  devices: UsageCount[];
  timeZones: UsageCount[];
  micProblems: UsageCount[];
  modelFailures: { unsupported: number; other: number };
  load: { firstDownloadSec: number | null; cachedSec: number | null };
  failed: string[];
}

export class ApiClient extends Emitter<{ change: AuthUser | null }> {
  private session: StoredSession | null;

  constructor(
    readonly baseUrl: string,
    private storage: Storage | null = typeof localStorage !== 'undefined' ? localStorage : null,
    private fetchFn: typeof fetch = (input, init) => fetch(input, init),
  ) {
    super();
    this.session = parseStoredSession(storage?.getItem(SESSION_KEY) ?? null);
  }

  get user(): AuthUser | null {
    return this.session?.user ?? null;
  }

  get signedIn(): boolean {
    return this.session !== null;
  }

  private setSession(s: StoredSession | null): void {
    this.session = s;
    try {
      if (s) this.storage?.setItem(SESSION_KEY, JSON.stringify(s));
      else this.storage?.removeItem(SESSION_KEY);
    } catch {
      /* storage unavailable */
    }
    this.emit('change', s?.user ?? null);
  }

  private async call<T>(path: string, body?: unknown, method: 'GET' | 'POST' = body === undefined ? 'GET' : 'POST'): Promise<T> {
    const headers: Record<string, string> = { Accept: 'application/json' };
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    if (this.session) headers.Authorization = `Bearer ${this.session.token}`;
    const res = await this.fetchFn(`${this.baseUrl}${path}`, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
    let data: unknown = null;
    try {
      data = await res.json();
    } catch {
      /* no body */
    }
    if (!res.ok) {
      const code = typeof (data as { error?: unknown })?.error === 'string' ? (data as { error: string }).error : 'error';
      if (res.status === 401 && this.session) this.setSession(null);
      throw new ApiError(res.status, code);
    }
    return data as T;
  }

  /**
   * Create an account; like `login`, it answers with a challenge and the code goes by email (DECISIONS.md #77).
   * `invite` and `shareWithInviter` come from an invite link (DECISIONS.md #80).
   */
  signup(email: string, password: string, opts: { name?: string; invite?: string; shareWithInviter?: boolean } = {}): Promise<{ challenge: string; expiresInSeconds: number }> {
    const body: Record<string, unknown> = { email, password };
    if (opts.name) body.name = opts.name;
    if (opts.invite) {
      body.invite = opts.invite;
      body.shareWithInviter = opts.shareWithInviter === true;
    }
    return this.call('/v1/auth/signup', body);
  }

  /** Who sent an invite link; `not_found` for an unknown, used or expired one. */
  inviteInfo(token: string): Promise<{ fromName: string; expiresAt: number }> {
    return this.call('/v1/auth/invite-info', { token });
  }

  /**
   * Sign in. A verified member is signed in at once (DECISIONS.md #129) and gets their user back; the admin, or an
   * address never proven, gets a challenge and the code by email, as before.
   */
  async login(email: string, password: string): Promise<{ challenge: string; expiresInSeconds: number } | { user: AuthUser }> {
    const res = await this.call<{ challenge: string; expiresInSeconds: number } | StoredSession>('/v1/auth/login', { email, password });
    if ('token' in res) {
      this.setSession(res);
      return { user: res.user };
    }
    return res;
  }

  /** Finish "Continue with Google" (DECISIONS.md #227): signed in, or for the admin a challenge and the emailed code. */
  async googleFinish(proof: GoogleProof, opts: { invite?: string; shareWithInviter?: boolean } = {}): Promise<{ challenge: string; expiresInSeconds: number; email: string } | { user: AuthUser }> {
    const body: Record<string, unknown> = { ...proof };
    if (opts.invite) {
      body.invite = opts.invite;
      body.shareWithInviter = opts.shareWithInviter === true;
    }
    const res = await this.call<{ challenge: string; expiresInSeconds: number; email: string } | StoredSession>('/v1/auth/google/finish', body);
    if ('token' in res) {
      this.setSession(res);
      return { user: res.user };
    }
    return res;
  }

  /** How this account can be opened; a server from before Google sign-in only knows passwords. */
  async signInWays(): Promise<{ password: boolean; google: boolean; apple?: boolean }> {
    try {
      return await this.call('/v1/me/sign-in');
    } catch {
      return { password: true, google: false };
    }
  }

  /** "Forgot password?": the same answer for every address (DECISIONS.md #78). */
  forgotPassword(email: string): Promise<{ ok: boolean }> {
    return this.call('/v1/auth/forgot-password', { email });
  }

  /** Set a new password with the token from the emailed link. The server ends every session, this one included. */
  async resetPassword(token: string, newPassword: string): Promise<void> {
    await this.call('/v1/auth/reset-password', { token, newPassword });
    this.setSession(null);
  }

  async verify(challenge: string, code: string): Promise<AuthUser> {
    const s = await this.call<StoredSession>('/v1/auth/verify', { challenge, code });
    this.setSession(s);
    return s.user;
  }

  /** Re-validate the stored token; clears it when the server rejects it. */
  async refresh(): Promise<AuthUser | null> {
    if (!this.session) return null;
    try {
      const s = await this.call<StoredSession>('/v1/auth/refresh', {});
      this.setSession(s);
      return s.user;
    } catch (e) {
      if (e instanceof ApiError && e.status === 401) this.setSession(null);
      return this.user;
    }
  }

  async logout(): Promise<void> {
    try {
      if (this.session) await this.call('/v1/auth/logout', {});
    } finally {
      this.setSession(null);
    }
  }

  ask(species: string, question: string, opts: AskOptions = {}): Promise<AskAnswer> {
    const body: Record<string, unknown> = { species, question };
    if (opts.region) body.region = opts.region;
    if (opts.near) body.near = { lat: opts.near.lat, lon: opts.near.lon };
    return this.call('/v1/ask', body);
  }

  /** Set the display name friends see; the cached session is updated so the Account card shows it at once. */
  /** What's new memory on the account (DECISIONS.md #112): seen announcement ids and the pop-up switch. */
  async getWhatsNew(): Promise<{ seen: string[]; muted: boolean }> {
    return this.call('/v1/me/whats-new');
  }

  async postWhatsNew(patch: { seen?: string[]; muted?: boolean }): Promise<{ seen: string[]; muted: boolean }> {
    return this.call('/v1/me/whats-new', patch);
  }

  async setName(name: string): Promise<AuthUser> {
    const res = await this.call<{ ok: boolean; user: AuthUser }>('/v1/me/name', { name });
    if (this.session) this.setSession({ ...this.session, user: res.user });
    return res.user;
  }

  /**
   * Delete the account and everything the server holds for it, immediately and
   * permanently. The password (or, without one, a fresh Google sign-in) is checked again on the server and `confirm`
   * must be the word DELETE. On success the local session is dropped; on a
   * refusal (wrong password, wrong word, admin account) it stays.
   */
  async deleteAccount(proof: string | GoogleProof, confirm: string): Promise<void> {
    await this.call('/v1/me/delete', typeof proof === 'string' ? { password: proof, confirm } : { google: proof, confirm });
    this.setSession(null);
  }

  /**
   * Change my password (the server uses Better Auth's changePassword). Every
   * other session ends; the server hands back a new token for this device,
   * which replaces the cached one.
   */
  async changePassword(currentPassword: string, newPassword: string): Promise<void> {
    const s = await this.call<StoredSession>('/v1/me/password', { currentPassword, newPassword });
    this.setSession(s);
  }

  /** Always resolves with "Invite sent" (the server never says whether the address has an account). */
  /** `newAccount`: the address has no account, so a Create account link went out (DECISIONS.md #80). */
  inviteFriend(email: string): Promise<{ ok: boolean; message: string; newAccount?: boolean }> {
    return this.call('/v1/friends/invite', { email });
  }

  listFriends(): Promise<{ friends: Friend[]; invites: FriendInvite[]; blocked?: BlockedPerson[] }> {
    return this.call('/v1/friends');
  }

  respondToInvite(id: string, action: 'accept' | 'decline'): Promise<{ ok: boolean }> {
    return this.call(`/v1/friends/invites/${encodeURIComponent(id)}/${action}`, {});
  }

  /** Share my species list with one friend, or stop; their direction is theirs (DECISIONS.md #79). */
  setFriendSharing(id: string, on: boolean): Promise<{ ok: boolean; sharing: boolean }> {
    return this.call(`/v1/friends/${encodeURIComponent(id)}/share`, { on });
  }

  removeFriend(id: string): Promise<{ ok: boolean }> {
    return this.call(`/v1/friends/${encodeURIComponent(id)}/remove`, {});
  }

  /** Block a friend or the sender of an invite; with a reason, report them to the admin too (DECISIONS.md #230). */
  block(kind: 'friend' | 'invite', id: string, report?: ReportReason): Promise<{ ok: boolean }> {
    return this.call('/v1/blocks', report ? { kind, id, report } : { kind, id });
  }

  unblock(id: string): Promise<{ ok: boolean }> {
    return this.call(`/v1/blocks/${encodeURIComponent(id)}/remove`, {});
  }

  /** Each accepted friend's display name and (scientific name, last-seen day) pairs. */
  friendsSpecies(): Promise<{ friends: FriendSpecies[] }> {
    return this.call('/v1/friends/species');
  }

  /** Replace my shared list with the full current set (scientific name + last-seen day only). */
  uploadSharedSpecies(species: SharedSpecies[]): Promise<{ ok: boolean; count: number }> {
    return this.call('/v1/me/species', { species });
  }

  /** Birds deleted on this phone, taken off the shared list by name (DECISIONS.md #127). */
  removeSharedSpecies(species: string[]): Promise<{ ok: boolean; removed: number; count: number }> {
    return this.call('/v1/me/species/remove', { species });
  }

  /** The account's bird list across devices (DECISIONS.md #139). */
  birdList(): Promise<BirdListView> {
    return this.call('/v1/me/birds');
  }

  /** This device's whole set of birds, replacing what it sent before; answers with the account's list. */
  syncBirds(deviceId: string, label: string, species: SharedSpecies[]): Promise<BirdListView> {
    return this.call('/v1/me/birds/sync', { deviceId, label, species });
  }

  /** "Forget this device": its birds leave the account's list. */
  forgetDevice(id: string): Promise<BirdListView> {
    return this.call(`/v1/me/birds/devices/${encodeURIComponent(id)}/forget`, {});
  }

  /** "Share my species list" for the whole account. */
  setSpeciesSharing(on: boolean): Promise<BirdListView> {
    return this.call('/v1/me/sharing', { on });
  }

  clearSharedSpecies(): Promise<{ ok: boolean }> {
    return this.call('/v1/me/species/clear', {});
  }

  adminListUsers(): Promise<{ users: AdminUser[] }> {
    return this.call('/v1/admin/users');
  }

  adminSetStatus(id: string, action: 'approve' | 'reject' | 'disable'): Promise<{ ok: boolean; user: AuthUser; emailed?: boolean }> {
    return this.call(`/v1/admin/users/${encodeURIComponent(id)}/${action}`, {});
  }

  /** The server mails the user a reset link (DECISIONS.md #78); nothing changes until they use it. `emailed: false` means the mail failed. */
  adminResetPassword(id: string): Promise<{ ok: boolean; emailed: boolean }> {
    return this.call(`/v1/admin/users/${encodeURIComponent(id)}/reset-password`, {});
  }

  /** Delete the account and everything the server holds for it; `confirm` is the user's email typed again. */
  adminDeleteUser(id: string, confirm: string): Promise<{ ok: boolean; emailed: boolean }> {
    return this.call(`/v1/admin/users/${encodeURIComponent(id)}/delete`, { confirm });
  }

  /** The last 30 days of /v1/ask token and cost totals, newest first. */
  adminAskCosts(): Promise<AskCostSummary> {
    return this.call('/v1/admin/ask-costs');
  }

  /** Admin › Usage (DECISIONS.md #121): the anonymous usage counts, read from PostHog by the server. */
  adminUsage(range: UsageRange): Promise<UsageReport | { configured: false }> {
    return this.call(`/v1/admin/usage?range=${range}`);
  }
}
