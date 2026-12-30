import type { DatabaseSync } from 'node:sqlite';
import type { Mail } from './mailer.js';

/**
 * Blocking and reporting another member (DECISIONS.md #230; Apple asks for both wherever people meet in an app).
 * A block ends the friendship and any invite between the two, and neither can invite the other until it is lifted.
 * The blocked person is not told. A report also mails the admin, who can close the account.
 */
export type ReportReason = 'name' | 'unwanted' | 'other';
export const REPORT_REASONS = ['name', 'unwanted', 'other'] as const satisfies readonly ReportReason[];
const REASON_TEXT: Record<ReportReason, string> = { name: 'an offensive name', unwanted: 'unwanted invites or contact', other: 'something else' };

export interface BlockedPerson {
  id: string;
  name: string;
}

export class BlockStore {
  constructor(private readonly db: DatabaseSync) {}

  /**
   * Who `userId` means: a friend by their id, or the sender of an invite addressed to them. Null for anyone else, so
   * ids cannot be probed. An expired or declined invite still names its sender while the row is there.
   */
  target(userId: string, kind: 'friend' | 'invite', id: string): string | null {
    const row =
      kind === 'friend'
        ? this.db.prepare('SELECT CASE WHEN user_a = ? THEN user_b ELSE user_a END AS other FROM friendship WHERE (user_a = ? AND user_b = ?) OR (user_a = ? AND user_b = ?)').get(userId, userId, id, id, userId)
        : this.db.prepare('SELECT from_user_id AS other FROM friend_invite WHERE id = ? AND to_user_id = ?').get(id, userId);
    return row ? String((row as { other: string }).other) : null;
  }

  block(userId: string, otherId: string, now = Date.now()): void {
    this.db.exec('BEGIN IMMEDIATE');
    try {
      this.db.prepare('INSERT OR IGNORE INTO user_block (user_id, blocked_id, created_at) VALUES (?, ?, ?)').run(userId, otherId, now);
      this.db.prepare('DELETE FROM friendship WHERE (user_a = ? AND user_b = ?) OR (user_a = ? AND user_b = ?)').run(userId, otherId, otherId, userId);
      this.db.prepare('DELETE FROM friend_invite WHERE (from_user_id = ? AND to_user_id = ?) OR (from_user_id = ? AND to_user_id = ?)').run(userId, otherId, otherId, userId);
      this.db.exec('COMMIT');
    } catch (err) {
      this.db.exec('ROLLBACK');
      throw err;
    }
  }

  /** Lift my own block; someone else's block of me is theirs. */
  unblock(userId: string, otherId: string): boolean {
    return Number(this.db.prepare('DELETE FROM user_block WHERE user_id = ? AND blocked_id = ?').run(userId, otherId).changes) > 0;
  }

  /** Either of the two blocked the other. */
  between(a: string, b: string): boolean {
    return this.db.prepare('SELECT 1 FROM user_block WHERE (user_id = ? AND blocked_id = ?) OR (user_id = ? AND blocked_id = ?)').get(a, b, b, a) !== undefined;
  }

  blockedBy(userId: string): BlockedPerson[] {
    const rows = this.db.prepare('SELECT u.id, u.name FROM user_block b JOIN user u ON u.id = b.blocked_id WHERE b.user_id = ? ORDER BY lower(u.name), u.id').all(userId) as Array<{ id: string; name: string }>;
    return rows.map((r) => ({ id: r.id, name: String(r.name ?? '') }));
  }
}

const oneLine = (s: string) => s.replace(/[\r\n]+/g, ' ').slice(0, 120);

/** To the admin only: who, whom and why, and where to act on it. */
export function reportMail(admin: string, reporter: { name: string; email: string }, reported: { name: string; email: string }, reason: ReportReason, usersUrl: string): Mail {
  return {
    to: admin,
    subject: '[Birdbrain] A member was reported',
    text: `${oneLine(reporter.name)} (${reporter.email}) reported ${oneLine(reported.name)} (${reported.email}) for ${REASON_TEXT[reason]}, and blocked them.\n\nLook at the account on User management: ${usersUrl}`,
  };
}
