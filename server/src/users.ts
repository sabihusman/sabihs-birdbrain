import type { DatabaseSync } from 'node:sqlite';
import type { AppUser, UserStatus } from './auth.js';
import { toAppUser } from './auth.js';

export type Provider = 'google' | 'apple';

/** Direct reads and writes on Better Auth's user/session tables for admin and status work. */
export class Users {
  constructor(private db: DatabaseSync) {}

  list(): AppUser[] {
    const rows = this.db.prepare('SELECT id, email, name, emailVerified, status, role, createdAt FROM user ORDER BY createdAt DESC').all() as Record<string, unknown>[];
    return rows.map(toAppUser);
  }

  get(id: string): AppUser | null {
    const row = this.db.prepare('SELECT id, email, name, emailVerified, status, role, createdAt FROM user WHERE id = ?').get(id) as Record<string, unknown> | undefined;
    return row ? toAppUser(row) : null;
  }

  /** Case-insensitive lookup; signup stores the lower-cased address, older rows may not. */
  getByEmail(email: string): AppUser | null {
    const row = this.db.prepare('SELECT id, email, name, emailVerified, status, role, createdAt FROM user WHERE lower(email) = lower(?)').get(email) as Record<string, unknown> | undefined;
    return row ? toAppUser(row) : null;
  }

  /** The account a Google person signs in to, by Google's own id (DECISIONS.md #227). */
  /** The account opened by this person at Google or Apple. */
  getByProvider(provider: Provider, sub: string): AppUser | null {
    const row = this.db.prepare('SELECT userId FROM account WHERE providerId = ? AND accountId = ?').get(provider, sub) as { userId: string } | undefined;
    return row ? this.get(row.userId) : null;
  }

  /** Apple's refresh token, kept only to revoke the sign-in when the account is deleted (DECISIONS.md #232). */
  setAppleToken(userId: string, token: string): void {
    this.db.prepare("UPDATE account SET refreshToken = ? WHERE userId = ? AND providerId = 'apple'").run(token, userId);
  }

  appleToken(userId: string): string | null {
    const row = this.db.prepare("SELECT refreshToken FROM account WHERE userId = ? AND providerId = 'apple'").get(userId) as { refreshToken: string | null } | undefined;
    return row?.refreshToken ?? null;
  }

  /** The ways into an account: a password, Google, Apple, or several. */
  signInWays(id: string): { password: boolean; google: boolean; apple: boolean } {
    const ways = (this.db.prepare('SELECT providerId FROM account WHERE userId = ?').all(id) as Array<{ providerId: string }>).map((r) => r.providerId);
    return { password: ways.includes('credential'), google: ways.includes('google'), apple: ways.includes('apple') };
  }

  setName(id: string, name: string): boolean {
    return this.db.prepare('UPDATE user SET name = ?, updatedAt = ? WHERE id = ?').run(name, new Date().toISOString(), id).changes > 0;
  }

  setStatus(id: string, status: UserStatus): boolean {
    const r = this.db.prepare('UPDATE user SET status = ?, updatedAt = ? WHERE id = ?').run(status, new Date().toISOString(), id);
    if (status !== 'approved') this.revokeSessions(id);
    return r.changes > 0;
  }

  /** Lets in an account with a confirmed email that was waiting; never one that was rejected or disabled. */
  approveWaiting(id: string): boolean {
    return this.db.prepare("UPDATE user SET status = 'approved', updatedAt = ? WHERE id = ? AND status = 'pending' AND emailVerified = 1").run(new Date().toISOString(), id).changes > 0;
  }

  markEmailVerified(id: string): void {
    this.db.prepare('UPDATE user SET emailVerified = 1 WHERE id = ?').run(id);
  }

  revokeSessions(userId: string): void {
    this.db.prepare('DELETE FROM session WHERE userId = ?').run(userId);
  }

  sessionExpiry(token: string): Date | null {
    const row = this.db.prepare('SELECT expiresAt FROM session WHERE token = ?').get(token) as { expiresAt: unknown } | undefined;
    if (!row) return null;
    const v = row.expiresAt;
    return typeof v === 'number' ? new Date(v) : new Date(String(v));
  }
}
