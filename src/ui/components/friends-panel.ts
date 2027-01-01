import { describeApiError, type BlockedPerson, type Friend, type FriendInvite, type ReportReason } from '../../api/client';
import { SHARING_CONSENT_TEXT } from '../../species/sharing';
import type { ViewContext } from '../app';
import { el, fmtDate } from '../dom';
import { askChoice } from './choice-sheet';
import { switchRow } from './rows';

/**
 * Friends and sharing, on the My account page for approved members (DECISIONS.md #79)
 * (DECISIONS.md #44): invites for me (accept / decline), my friends
 * (remove), add a friend by email, and the "Share my species list with
 * friends" switch with its consent text. Everything goes through the API
 * client; the list is fetched when the panel opens and after each action.
 */
/** One line under the sharing switch. */
export function shareStatusText(enabled: boolean, lastError: string | null): string {
  // The list itself is kept for the account either way (DECISIONS.md #139); the switch is who sees it.
  if (lastError) return `${enabled ? 'Sharing is on' : 'Sharing is off'}, but the last update of your bird list failed (${lastError}). Retrying soon.`;
  if (!enabled) return 'Sharing is off. Friends don’t see your list. Birdbrain keeps a copy for your account.';
  return 'Sharing is on. Updated after each sighting, from all your devices.';
}

/**
 * Under the invite form (DECISIONS.md #80): sending an invite is the sender's yes to sharing with that
 * person, but only while "Share my species list" is on; it never turns that switch on by itself,
 * because that would also share with every other friend.
 */
export function inviteShareNote(sharingOn: boolean): string {
  return sharingOn
    ? 'Once you’re friends they see your list; their switch stops it.'
    : 'Your list isn’t shared. Turn on sharing above for friends to see it.';
}

/** What a per-friend switch did, in plain words (DECISIONS.md #79). */
export function friendShareNotice(name: string, on: boolean): string {
  return on ? `${name} can see your species list again.` : `${name} no longer sees your list (you still see theirs).`;
}

/** What blocking does, before it is done (DECISIONS.md #230). */
export function blockLines(name: string): string[] {
  return [`${name} won’t be your friend, and neither of you can invite the other or see the other’s birds. They aren’t told.`, 'A report also goes to Sabih, who can close the account. It includes both names and email addresses, and the reason.'];
}

const REPORTS: ReadonlyArray<{ id: ReportReason; label: string }> = [
  { id: 'name', label: 'Block and report: offensive name' },
  { id: 'unwanted', label: 'Block and report: unwanted contact' },
  { id: 'other', label: 'Block and report: something else' },
];

export function friendsPanel(ctx: ViewContext): { el: HTMLElement; consent: HTMLElement[]; dispose: () => void; sharingChanged: () => void } {
  const { api, friends: cache, notify } = ctx;
  const root = el('div', { class: 'stack friends-panel', 'data-testid': 'friends' });
  const invitesBox = el('div', { class: 'stack', 'data-testid': 'friend-invites' });
  const friendsBox = el('div', { class: 'stack', 'data-testid': 'friend-list' });
  const blockedBox = el('div', { class: 'stack', 'data-testid': 'blocked-list' });
  const status = el('div', { class: 'small muted', role: 'status' }, '');

  /** "Block or report" beside a friend or an invite: asks which, then does it. */
  const blockButton = (kind: 'friend' | 'invite', id: string, name: string) => {
    const b = el('button', { class: 'btn small', type: 'button', 'aria-label': `Block or report ${name}`, 'data-testid': 'friend-block' }, 'Block or report');
    b.addEventListener('click', () =>
      void run(async () => {
        const choice = await askChoice({ title: `Block ${name}?`, lines: blockLines(name), choices: [{ id: 'block', label: 'Block', tone: 'danger' }, ...REPORTS.map((r) => ({ ...r, tone: 'danger' as const })), { id: 'cancel', label: 'Cancel', tone: 'plain' }], testid: 'block-sheet' });
        if (choice === null || choice === 'cancel') return;
        const report = REPORTS.find((r) => r.id === choice)?.id;
        try {
          await api.block(kind, id, report);
          notify({ kind: 'info', text: report ? `${name} is blocked, and your report was sent.` : `${name} is blocked.` });
        } finally {
          await load();
          void cache.refresh();
        }
      }),
    );
    return b;
  };

  const renderBlocked = (list: BlockedPerson[]) => {
    blockedBox.replaceChildren();
    if (list.length === 0) return;
    blockedBox.append(el('h3', null, 'Blocked'));
    for (const p of list) {
      const unblock = el('button', { class: 'btn small', type: 'button', 'aria-label': `Unblock ${p.name}`, 'data-testid': 'friend-unblock' }, 'Unblock');
      unblock.addEventListener('click', () =>
        void run(async () => {
          await api.unblock(p.id);
          notify({ kind: 'info', text: `${p.name} is unblocked. To be friends again, one of you sends an invite.` });
          await load();
        }),
      );
      blockedBox.append(el('div', { class: 'friend-row', 'data-testid': 'blocked' }, el('div', { class: 'friend-name' }, el('strong', null, p.name)), unblock));
    }
  };
  let busy = false;

  const run = async (fn: () => Promise<void>) => {
    if (busy) return;
    busy = true;
    try {
      await fn();
    } catch (e) {
      notify({ kind: 'error', text: describeApiError(e) });
    } finally {
      busy = false;
    }
  };

  const renderInvites = (invites: FriendInvite[]) => {
    invitesBox.replaceChildren();
    if (invites.length === 0) return;
    invitesBox.append(el('h3', null, 'Invites for you'));
    for (const inv of invites) {
      const accept = el('button', { class: 'btn small primary', type: 'button' }, 'Accept');
      const decline = el('button', { class: 'btn small', type: 'button' }, 'Decline');
      const row = el('div', { class: 'friend-row', 'data-testid': 'friend-invite' }, el('div', { class: 'friend-name' }, el('strong', null, inv.fromName), el('div', { class: 'small muted' }, `invited you · expires ${fmtDate(inv.expiresAt)}`)), el('div', { class: 'row' }, accept, decline, blockButton('invite', inv.id, inv.fromName)));
      const respond = (action: 'accept' | 'decline') =>
        run(async () => {
          accept.disabled = decline.disabled = true;
          await api.respondToInvite(inv.id, action);
          notify({ kind: 'info', text: action === 'accept' ? `You and ${inv.fromName} are now friends.` : 'Invite declined.' });
          await load();
          if (action === 'accept') void cache.refresh();
        });
      accept.addEventListener('click', () => void respond('accept'));
      decline.addEventListener('click', () => void respond('decline'));
      invitesBox.append(row);
    }
  };

  const renderFriends = (list: Friend[]) => {
    friendsBox.replaceChildren(el('h3', null, 'Friends'));
    if (list.length === 0) {
      friendsBox.append(el('p', { class: 'small muted' }, 'No friends yet. Invite someone by email below.'));
      return;
    }
    for (const f of list) {
      const shareOn = f.sharing !== false;
      const share = el('input', { type: 'checkbox', checked: shareOn, 'aria-label': `Share my species list with ${f.name}`, 'data-testid': 'friend-share' });
      const remove = el('button', { class: 'btn small', type: 'button', 'aria-label': `Remove ${f.name} from your friends`, 'data-testid': 'friend-remove' }, 'Remove');
      share.addEventListener('change', () => {
        const on = share.checked;
        share.disabled = true;
        void run(async () => {
          try {
            await api.setFriendSharing(f.id, on);
            notify({ kind: 'info', text: friendShareNotice(f.name, on) });
          } catch (e) {
            share.checked = !on;
            throw e;
          } finally {
            share.disabled = false;
          }
        });
      });
      remove.addEventListener('click', () =>
        void run(async () => {
          remove.disabled = true;
          await api.removeFriend(f.id);
          notify({ kind: 'info', text: `${f.name} removed. You no longer see each other’s lists.` });
          await load();
          void cache.refresh();
        }),
      );
      friendsBox.append(
        el(
          'div',
          { class: 'friend-row', 'data-testid': 'friend' },
          el('div', { class: 'friend-name' }, el('strong', null, f.name), el('div', { class: 'small muted' }, `friends since ${fmtDate(f.since)}`)),
          el('label', { class: 'friend-share' }, el('span', { class: 'small' }, `Share with ${f.name}`), share),
          el('div', { class: 'row' }, remove, blockButton('friend', f.id, f.name)),
        ),
      );
    }
  };

  const load = async () => {
    try {
      const res = await api.listFriends();
      renderInvites(res.invites);
      renderFriends(res.friends);
      renderBlocked(res.blocked ?? []);
      status.textContent = '';
    } catch (e) {
      status.textContent = `Could not load your friends: ${describeApiError(e)}`;
    }
  };

  // Add a friend
  const shareNote = el('p', { class: 'small muted', 'data-testid': 'invite-share-note' }, inviteShareNote(ctx.sharing.enabled));
  const email = el('input', { type: 'email', autocomplete: 'off', placeholder: 'Friend’s email', required: true, 'aria-label': 'Friend’s email', 'data-testid': 'invite-email' });
  const send = el('button', { class: 'btn small', type: 'submit', 'data-testid': 'invite-send' }, 'Send invite');
  const inviteForm = el('form', { class: 'stack' }, el('h3', null, 'Add a friend'), el('div', { class: 'row' }, el('div', { class: 'field', style: 'flex:1;margin:0' }, email), send), shareNote, el('p', { class: 'small muted' }, 'Members accept on My account. Others get a sign-up link; you’re friends once they confirm their email. Friends see your name, never your email. 10 invites a day, valid 30 days.'));
  inviteForm.addEventListener('submit', (e) => {
    e.preventDefault();
    if (!inviteForm.reportValidity()) return;
    void run(async () => {
      send.disabled = true;
      try {
        const res = await api.inviteFriend(email.value.trim());
        email.value = '';
        notify({ kind: 'info', text: res.message });
      } finally {
        send.disabled = false;
      }
    });
  });

  // The consent text goes in the fold under "Share my species list" (DECISIONS.md #100), not above the friends.
  const consent = [
    el('p', { 'data-testid': 'share-consent' }, SHARING_CONSENT_TEXT),
    el('p', null, 'Friends’ birds show as “Spotted by” on Species. Nothing of yours is shared until you turn on sharing; each friend’s switch controls just them.'),
  ];
  root.append(
    invitesBox,
    friendsBox,
    blockedBox,
    inviteForm,
    status,
  );
  void load();
  return { el: root, consent, dispose: () => undefined, sharingChanged: () => (shareNote.textContent = inviteShareNote(ctx.sharing.enabled)) };
}

/**
 * The "Share my species list" switch as a Settings row, with the status line under it
 * (DECISIONS.md #44). The long consent text stays in the friends panel, which the
 * Account screen keeps behind a collapsed row.
 */
export function sharingRow(ctx: ViewContext, onChange?: () => void, moreText: Node[] = []): { el: HTMLElement; dispose: () => void } {
  const { sharing, notify } = ctx;
  const input = el('input', { type: 'checkbox', checked: sharing.enabled, 'data-testid': 'share-species' });
  // The status sits inside the fold; a failed upload comes out of it and stays in view (DECISIONS.md #100).
  const note = el('p', { class: 'share-status', 'data-testid': 'share-status' });
  const problem = el('div', { class: 'row-item row-static small share-problem' });
  const row = switchRow('Share my species list', input, { hint: 'Friends see species and dates only', more: [note], foldTestId: 'share-fold' });
  const showStatus = () => {
    const text = shareStatusText(sharing.enabled, sharing.lastError);
    note.textContent = text;
    const more = row.querySelector('.fold-hint-more');
    if (sharing.lastError) {
      problem.replaceChildren(note);
      more?.replaceChildren(...moreText);
    } else more?.replaceChildren(note, ...moreText);
    problem.hidden = !sharing.lastError;
  };
  showStatus();
  let busy = false;
  input.addEventListener('change', () => {
    if (busy) return;
    const on = input.checked;
    busy = true;
    input.disabled = true;
    void (async () => {
      try {
        await sharing.setEnabled(on);
        notify({ kind: 'info', text: on ? 'Sharing is on. Friends see your bird list.' : 'Sharing is off. Friends no longer see your list.' });
      } catch (e) {
        input.checked = sharing.enabled;
        notify({ kind: 'error', text: describeApiError(e) });
      } finally {
        busy = false;
        input.disabled = false;
        showStatus();
        onChange?.();
      }
    })();
  });
  // The account's choice arrives with the first sync (DECISIONS.md #139) and can change on another device.
  const off = sharing.on('change', () => {
    if (busy) return;
    input.checked = sharing.enabled;
    showStatus();
    onChange?.();
  });
  return {
    el: el('div', { class: 'contents-row' }, row, problem),
    dispose: off,
  };
}
