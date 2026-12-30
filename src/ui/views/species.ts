import { shareBanner, shareBannerWanted } from '../components/share-banner';
import { searchSpecies, type Species } from '../../model/labels';
import { speciesColor } from '../../species/colors';
import { listSightingsForSpecies, getRecordingMeta, removeSpecies } from '../../storage/db';
import { askChoice } from '../components/choice-sheet';
import { REMOVE_SPECIES_BUTTON, speciesRemovalText } from '../remove-birds-text';
import { canonicalName } from '../../species/names';

/** A bird on the account's list from another device only (DECISIONS.md #139). `day` is YYYY-MM-DD. */
export function spottedElsewhereText(day: string): string {
  const [y, m, d] = day.split('-').map(Number);
  const when = new Date(y, m - 1, d).toLocaleDateString(undefined, { dateStyle: 'medium' });
  return `You spotted it on another of your devices, last on ${when}. Its sightings and recordings stay on that device.`;
}
import type { SightingRecord } from '../../storage/types';
import type { View, ViewContext } from '../app';
import { speciesChip } from '../components/species-chip';
import { foldHint } from '../components/rows';
import { locationRecovery } from '../components/location-recovery';
import { pageTitle } from '../components/page-title';
import { sightingsSwitch } from './sightings';
import { el, fmtDateTime, pct } from '../dom';
import { hrefFor, speciesHref } from '../router';
import { createMiniMap } from './map';
import { aboutBird } from '../components/about-bird';
import { notUsualCard } from '../components/not-usual-card';
import { openAskSheet } from '../components/ask-sheet';
import { locationBlock } from '../components/location-block';
import { speciesIdCard } from '../components/species-id-card';
import { lockedNoteEl } from '../components/member-gate';
import { isMember, memberAccess } from '../../app/access';
import { isSpotted, loadSpottedSet, type SpottedSet } from '../../species/spotted';
import { scopeSpeciesList } from '../../species/list-scope';
import { describeSpottedBy } from '../../species/friends';
import { spottedByBlock } from '../components/spotted-by';
import { sharingRow } from '../components/friends-panel';

const PAGE = 60;

export const COLOUR_NOTE = 'The square is each bird’s own colour, the same on the map.';

/** Set by the tick on the Species tab so the detail view lands on the ID card (members only). */
let focusIdCardOnOpen = false;

export function speciesListView(ctx: ViewContext): View {
  const { controller, api } = ctx;
  const settings = controller.settings;
  const input = el('input', { class: 'search', type: 'search', placeholder: 'Search species by common or scientific name', 'aria-label': 'Search species', autocomplete: 'off' });
  const list = el('div', { class: 'chip-list', 'data-testid': 'species-list' });
  const more = el('button', { class: 'btn small' }, 'Show more');
  const count = el('div', { class: 'small muted' }, '');
  // The count line opens to the rest (DECISIONS.md #100); a note that says why the list differs stays in view.
  const localLine = el('span', { class: 'stat-line', 'data-testid': 'local-count' }, '');
  const note = el('p', { class: 'small muted', 'data-testid': 'local-note' }, '');
  const totalLine = el('p', null, '');
  const offlineLine = el('p', null, 'Works offline; pages you’ve opened are saved. ✓ = you’ve spotted it (on this phone, or on any of your devices when you’re a signed-in member). Doesn’t change what Listen identifies.');
  // " · showing 60" beside the count, so the count is said once (DECISIONS.md #131).
  const showing = el('span', { 'data-testid': 'species-showing' }, '');
  const scopeFold = foldHint(el('span', null, localLine, showing), [totalLine, offlineLine], { testId: 'species-about' });
  const statusNote = el('div', { class: 'small muted' });
  // No location: one banner with the way back, in place of the note that asked for coordinates (DECISIONS.md #105).
  const recovery = locationRecovery(controller);
  const showAll = el('input', { type: 'checkbox', checked: settings.get().speciesShowAll, 'data-testid': 'show-all-species' });
  showAll.addEventListener('change', () => {
    settings.update({ speciesShowAll: showAll.checked });
    search();
  });
  const toggle = el(
    'div',
    { class: 'switch-folded' },
    el('label', { class: 'switch' }, el('span', null, 'Show all species'), showAll),
    foldHint('On: every species, worldwide', [el('p', null, 'Off: only birds found near you at any time of year.')], { testId: 'show-all-hint' }),
  );
  // "Spotted by me": species with at least one sighting on this device (DECISIONS.md #41).
  const spottedCount = el('span', { class: 'filter-chip-count' }, '');
  const spottedChip = el('button', { class: 'filter-chip', type: 'button', 'aria-pressed': String(settings.get().speciesSpottedOnly), 'data-testid': 'spotted-filter' }, el('span', { class: 'tick', 'aria-hidden': 'true' }, '✓'), el('span', { class: 'sr-only' }, 'Spotted by '), 'Me', spottedCount);
  spottedChip.addEventListener('click', () => {
    const on = !settings.get().speciesSpottedOnly;
    settings.update({ speciesSpottedOnly: on });
    spottedChip.setAttribute('aria-pressed', String(on));
    search();
  });
  // "Spotted by friends": species any accepted friend has shared (DECISIONS.md #44). Members only; the chip hides otherwise.
  let friendsOnly = false;
  const friendsCount = el('span', { class: 'filter-chip-count' }, '');
  /** Says so when friends' birds could not be refreshed, instead of quietly showing a stale list. */
  const friendsNote = el('p', { class: 'small muted', 'data-testid': 'friends-note', hidden: true }, '');
  const friendsChip = el('button', { class: 'filter-chip', type: 'button', 'aria-pressed': 'false', 'data-testid': 'friends-filter' }, el('span', { class: 'tick', 'aria-hidden': 'true' }, '👥'), el('span', { class: 'sr-only' }, 'Spotted by '), 'Friends', friendsCount);
  friendsChip.addEventListener('click', () => {
    friendsOnly = !friendsOnly;
    friendsChip.setAttribute('aria-pressed', String(friendsOnly));
    search();
  });
  let spotted: SpottedSet = new Set();
  let shown = 0;
  let results: Species[] = [];

  /** One list row: the species chip (with "Spotted by Alex, Sam" when friends shared it) plus, when spotted by me, a tick that opens the ID card (members) or says "Sign in to unlock". */
  const row = (sp: Species): HTMLElement => {
    const by = ctx.friends.spottedBy(sp.scientific);
    const chip = speciesChip(sp, by.length ? { subtitle: describeSpottedBy(by) } : {});
    if (by.length) chip.dataset.spottedByFriends = 'true';
    if (!isSpotted(sp, spotted)) return chip;
    const tick = el('button', { class: 'tick-btn', type: 'button', 'data-testid': 'spotted-tick', title: 'Spotted by you', 'aria-label': `${sp.common}: spotted by you. Open the species ID card.` }, el('span', { 'aria-hidden': 'true' }, '✓'));
    const wrap = el('div', { class: 'spotted-row', 'data-testid': 'spotted-row' }, el('div', { class: 'row' }, chip, tick));
    tick.addEventListener('click', () => {
      const access = memberAccess(api.user);
      if (access === 'member') {
        focusIdCardOnOpen = true;
        location.hash = speciesHref(sp.scientific);
        return;
      }
      const old = wrap.querySelector('.locked-note');
      if (old) old.remove();
      else wrap.appendChild(lockedNoteEl(access, 'the species ID card'));
    });
    return wrap;
  };

  const render = (reset: boolean) => {
    if (reset) {
      list.replaceChildren();
      shown = 0;
    }
    const next = results.slice(shown, shown + PAGE);
    for (const sp of next) list.appendChild(row(sp));
    shown += next.length;
    more.style.display = shown < results.length ? '' : 'none';
    const querying = input.value.trim() !== '';
    const partly = results.length > 0 && shown < results.length;
    // The heading line gives the count; a search has its own count under the box.
    showing.textContent = partly && !querying ? ` · showing ${shown}` : '';
    count.textContent = results.length ? (querying ? `${results.length.toLocaleString()} species${partly ? `, showing ${shown}` : ''}` : '') : controller.species.length ? 'No matches.' : 'Loading species list…';
    count.hidden = count.textContent === '';
  };
  const search = () => {
    const all = controller.species.filter((s) => s.isBird || settings.get().includeNonBird);
    const local = controller.getLocalSpecies();
    const scope = scopeSpeciesList({
      all,
      localIndices: local.indices,
      localNote: local.note,
      showAll: settings.get().speciesShowAll,
      spotted,
      spottedOnly: settings.get().speciesSpottedOnly,
      friendSpecies: ctx.friends.species(),
      friendsAvailable: ctx.friends.available,
      friendsOnly,
      friendCount: ctx.friends.friendCount,
    });
    friendsOnly = scope.friendsOnly;
    friendsChip.style.display = ctx.friends.available ? '' : 'none';
    friendsChip.setAttribute('aria-pressed', String(friendsOnly));
    friendsCount.textContent = scope.friendsCount;
    friendsNote.textContent = ctx.friends.available ? (ctx.friends.lastError ?? '') : '';
    friendsNote.hidden = friendsNote.textContent === '';
    spottedCount.textContent = scope.spottedCount;
    const [head, total] = scope.line.split(' · ');
    localLine.textContent = head ?? '';
    totalLine.textContent = total ? `${total.replace(/ total$/, '')} species in total.` : '';
    totalLine.hidden = !total;
    note.textContent = scope.note ?? '';
    if (scope.note && scope.noteKind === 'info') scopeFold.querySelector('.fold-hint-more')?.insertBefore(note, offlineLine);
    else statusNote.replaceChildren(...(scope.note ? [note] : []));
    // The banner already says the list is the whole world and why; the note would repeat it.
    statusNote.hidden = !controller.location.get().location && scope.note === local.note && scope.note != null && !recovery.el.hidden;
    // No local list: nothing to switch between, so the switch goes rather than sitting greyed out.
    toggle.hidden = local.indices === null;
    results = input.value.trim() ? searchSpecies(scope.shown, input.value, 500) : scope.shown;
    render(true);
  };
  const refreshSpotted = () => {
    loadSpottedSet().then(
      (set) => {
        // A member's ticks include the birds from their other devices (DECISIONS.md #139).
        for (const sci of ctx.sharing.accountBirds().keys()) set.add(canonicalName(sci));
        spotted = set;
        search();
      },
      () => undefined, // storage unavailable: no ticks, the list still works
    );
  };
  input.addEventListener('input', search);
  more.addEventListener('click', () => render(false));
  // "Share my species list" sits next to the Spotted chips for approved members (DECISIONS.md #98); it is the
  // same switch and setting as on My account, so the two always agree.
  const shareBox = el('div', { class: 'row-group species-share', 'data-testid': 'species-share' });
  let shareRow: ReturnType<typeof sharingRow> | null = null;
  const renderShare = () => {
    const member = isMember(api.user);
    if (member && !shareRow) {
      shareRow = sharingRow(ctx);
      shareBox.replaceChildren(shareRow.el);
    } else if (!member && shareRow) {
      shareRow.dispose();
      shareRow = null;
      shareBox.replaceChildren();
    }
    shareBox.hidden = !member;
  };
  renderShare();
  const unsubs = [controller.on('species-loaded', search), controller.on('local-species', search), controller.on('detections-changed', refreshSpotted), ctx.sharing.on('change', refreshSpotted), api.on('change', search), api.on('change', renderShare), ctx.friends.on('change', search)];
  search();
  refreshSpotted();
  void ctx.friends.refresh(); // when online and a member; the cached copy shows meanwhile

  // Signed out only: why an account helps (DECISIONS.md #128).
  const bannerSlot = el('div', null);
  const renderBanner = () => bannerSlot.replaceChildren(...(shareBannerWanted(api.user) ? [shareBanner(() => undefined)] : []));
  renderBanner();
  unsubs.push(api.on('change', renderBanner));
  const chipRow = el('div', { class: 'chip-row spotted-chips' }, el('span', { class: 'small muted', 'aria-hidden': 'true' }, 'Spotted by'), spottedChip, friendsChip);
  // Each bird's square is its own colour (src/species/colors.ts), not a status: say so once, above the list.
  const colourNote = el('p', { class: 'small muted colour-note', 'data-testid': 'colour-note' }, COLOUR_NOTE);
  const head = el('div', { class: 'page-head' }, pageTitle('Species'), scopeFold);
  // Species is the second view of the Sightings tab (DECISIONS.md #209).
  const root = el('div', null, head, sightingsSwitch('species'), bannerSlot, el('section', { class: 'card' }, input, chipRow, recovery.el, friendsNote, shareBox, toggle, statusNote, count), colourNote, list, el('div', { class: 'center', style: 'margin-top:12px' }, more));
  return {
    el: root,
    dispose() {
      for (const u of unsubs) u();
      shareRow?.dispose();
      recovery.dispose();
    },
  };
}

export function speciesDetailView(ctx: ViewContext, scientific: string, opts: { notUsual?: boolean } = {}): View {
  const { controller } = ctx;
  const root = el('div', null);
  const disposers: Array<() => void> = [];
  let mine: { sp: Species; box: HTMLElement } | null = null;

  const build = () => {
    const sp = controller.speciesByScientific(scientific);
    if (!sp) {
      root.replaceChildren(el('section', { class: 'card' }, controller.species.length ? `Unknown species “${scientific}”.` : 'Loading species list…'));
      return;
    }
    const color = speciesColor(sp.scientific);
    // "Ask" sits on the bird's picture and opens the chat sheet, as on Listen's cards (DECISIONS.md #208).
    const about = aboutBird(sp, { onAsk: () => openAskSheet(ctx.api, ctx.sharing, sp, () => controller.location.get().location) });
    disposers.push(about.dispose);
    const idCard = speciesIdCard(ctx, sp);
    disposers.push(idCard.dispose);
    const myBox = el('div', null, el('p', { class: 'muted' }, 'Loading your detections…'));
    const spottedBy = ctx.friends.available ? spottedByBlock(ctx, sp, () => idCard.el.querySelector<HTMLElement>('[data-testid="species-id-card"]')) : null;
    if (spottedBy) disposers.push(spottedBy.dispose);
    root.replaceChildren(
      // About this bird first (Sabih, as on the iPhone, #203 and #208); the names, sightings and the members' card follow.
      about.el,
      el('section', { class: 'card' }, el('div', { class: 'row' }, el('span', { class: 'swatch', style: `background:${color.css};width:22px;height:22px`, 'aria-hidden': 'true' }), el('div', null, el('h2', { style: 'margin:0' }, sp.common), el('div', { class: 'muted', style: 'font-style:italic' }, sp.scientific)))),
      // Opened from Listen's "Not usual here" (DECISIONS.md #140): say so, and where it usually lives.
      ...(opts.notUsual ? [notUsualCard(sp)] : []),
      ...(spottedBy ? [spottedBy.el] : []),
      idCard.el,
      el('section', { class: 'card' }, el('h2', null, 'Your sightings'), myBox),
    );
    mine = { sp, box: myBox };
    void renderMine(sp, myBox);
    if (focusIdCardOnOpen) {
      focusIdCardOnOpen = false;
      requestAnimationFrame(() => {
        const card = idCard.el.querySelector<HTMLElement>('[data-testid="species-id-card"]');
        card?.scrollIntoView({ block: 'start' });
        card?.focus({ preventScroll: true });
      });
    }
  };

  const renderMine = async (sp: Species, box: HTMLElement) => {
    let dets: SightingRecord[];
    try {
      dets = await listSightingsForSpecies(sp.scientific);
    } catch {
      box.replaceChildren(el('p', { class: 'muted' }, 'Could not read sightings.'));
      return;
    }
    if (dets.length === 0) {
      // On the account's list from another device (DECISIONS.md #139): its details stay on that device.
      const elsewhere = [...ctx.sharing.accountBirds()].find(([sci]) => canonicalName(sci) === sp.scientific)?.[1];
      box.replaceChildren(el('p', { class: 'muted', 'data-testid': 'spotted-elsewhere' }, elsewhere ? spottedElsewhereText(elsewhere) : 'You haven’t spotted it yet.'));
      return;
    }
    const first = dets[0];
    const last = dets[dets.length - 1];
    const best = dets.reduce((a, b) => (b.peakConfidence > a.peakConfidence ? b : a), dets[0]);
    const windows = dets.reduce((n, s) => n + s.hits, 0);
    const located = dets.filter((d) => d.lat != null && d.lon != null);
    const recIds = Array.from(new Set(dets.map((d) => d.recordingId).filter((x): x is string => !!x)));
    const recList = el('div', { class: 'list' });
    for (const id of recIds.slice(0, 20)) {
      const rec = await getRecordingMeta(id).catch(() => undefined);
      if (rec) recList.appendChild(el('a', { class: 'list-item', href: hrefFor({ name: 'recording', id }) }, el('div', { class: 'title' }, rec.name), el('div', { class: 'small muted' }, fmtDateTime(rec.createdAt))));
    }
    const mapBox = el('div', { class: 'map mini' });
    // Members get the latest location and map in the ID card above; free users keep them here.
    const showLocation = !isMember(ctx.api.user);
    const removeBtn = el('button', { class: 'btn danger small', type: 'button', 'data-testid': 'remove-species' }, REMOVE_SPECIES_BUTTON);
    removeBtn.addEventListener('click', () => void removeThisBird(sp));
    box.replaceChildren(el('div', null,
      el('dl', { class: 'kv' }, el('dt', null, 'Sightings'), el('dd', null, `${dets.length} (${windows} analysed window${windows === 1 ? '' : 's'})`), el('dt', null, 'First seen'), el('dd', null, fmtDateTime(first.firstTime)), el('dt', null, 'Last seen'), el('dd', null, fmtDateTime(last.lastTime)), el('dt', null, 'Best confidence'), el('dd', null, pct(best.peakConfidence))),
      !showLocation ? null : located.length ? el('div', { class: 'stack' }, el('div', { class: 'small muted' }, 'Latest located sighting'), locationBlock(located[located.length - 1].lat!, located[located.length - 1].lon!, { accuracy: located[located.length - 1].accuracy, fixTime: located[located.length - 1].fixTime ?? null, time: located[located.length - 1].firstTime }), mapBox) : el('p', { class: 'small muted' }, 'No detections with a position yet.'),
      recIds.length ? el('h3', null, 'Recordings') : null,
      recList,
      el('div', { class: 'row', style: 'margin-top:12px' }, removeBtn),
    ));
    if (showLocation && located.length) {
      requestAnimationFrame(() => disposers.push(createMiniMap(mapBox, located, controller)));
    }
  };

  /** "Remove from my birds" (DECISIONS.md #138): every sighting of it on this phone, after a question that counts them. */
  const removeThisBird = async (sp: Species) => {
    const plan = await removeSpecies(sp.scientific, true);
    const text = speciesRemovalText(sp.common, plan);
    const answer = await askChoice({ title: text.title, lines: text.lines, testid: 'remove-species-sheet', choices: [{ id: 'remove', label: text.confirm, tone: 'danger' }, { id: 'cancel', label: 'Cancel', tone: 'plain' }] });
    if (answer !== 'remove') return;
    await removeSpecies(sp.scientific);
    controller.emit('detections-changed', undefined);
    build();
  };

  build();
  disposers.push(controller.on('species-loaded', build));
  // Only "Your sightings" depends on the account's list; the rest of the page stays as it is.
  disposers.push(ctx.sharing.on('change', () => mine && void renderMine(mine.sp, mine.box)));
  disposers.push(ctx.api.on('change', build));
  void ctx.friends.refresh();
  return {
    el: root,
    dispose() {
      for (const d of disposers) d();
    },
  };
}

export { speciesChip };
