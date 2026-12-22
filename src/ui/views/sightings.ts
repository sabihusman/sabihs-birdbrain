import { speciesColor } from '../../species/colors';
import {
  dayRange,
  dayTitle,
  DELETE_DAY_CONFIRM,
  DELETE_SIGHTING_TITLE,
  deleteDayText,
  deleteDayTitle,
  deleteSightingText,
  groupByDay,
  heardText,
  NO_SIGHTINGS_TEXT,
  NO_SIGHTINGS_TITLE,
  SIGHTINGS_FOOT,
  sightingSubtitle,
} from '../../species/sighting-days';
import { SOUND_ONLY_NOTE } from '../../species/sound-only';
import { dayContents, deleteDay, deleteSighting, getRecording, getSighting, listSightings } from '../../storage/db';
import type { SightingRecord } from '../../storage/types';
import type { View, ViewContext } from '../app';
import { askChoice } from '../components/choice-sheet';
import { locationBlock } from '../components/location-block';
import { mapPreview } from '../components/map-preview';
import { pageTitle } from '../components/page-title';
import { el, fmtDuration, pct } from '../dom';
import { hrefFor, speciesHref, type SightingsView } from '../router';

/**
 * The switch at the top of the Sightings tab's two views (DECISIONS.md #209): links, so each view keeps its own
 * address and Back works; the tab remembers the one used last.
 */
export function sightingsSwitch(active: SightingsView): HTMLElement {
  const link = (view: SightingsView, label: string) => el('a', { href: hrefFor({ name: view }), 'aria-current': view === active ? 'page' : false, 'data-testid': `sightings-switch-${view}` }, label);
  return el('nav', { class: 'segmented segmented-links', 'aria-label': 'Show', 'data-testid': 'sightings-switch' }, link('sightings', 'Sightings'), link('species', 'Species'));
}

const TRASH = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 7h16M10 11v6M14 11v6M6 7l1 12a2 2 0 0 0 2 2h6a2 2 0 0 0 2-2l1-12M9 7V4h6v3"/></svg>';

/** A day's heading with its delete button, for Sightings and Recordings. */
export function dayHeading(day: number, onDelete: () => void): HTMLElement {
  const title = dayTitle(day);
  const trash = el('button', { class: 'day-delete', type: 'button', 'aria-label': `Delete everything from ${title}`, 'data-testid': 'day-delete' });
  trash.innerHTML = TRASH;
  trash.addEventListener('click', onDelete);
  return el('div', { class: 'day-heading', 'data-testid': 'day-heading' }, el('h2', null, title), trash);
}

/** Asks, counting what goes, then deletes the day. Resolves true when it was deleted. */
export async function confirmDeleteDay(ctx: ViewContext, day: number): Promise<boolean> {
  const range = dayRange(day);
  const contents = await dayContents(range).catch(() => null);
  if (!contents) return false;
  const answer = await askChoice({ title: deleteDayTitle(day), lines: [deleteDayText(contents)], testid: 'delete-day-sheet', choices: [{ id: 'delete', label: DELETE_DAY_CONFIRM, tone: 'danger' }, { id: 'cancel', label: 'Cancel', tone: 'plain' }] });
  if (answer !== 'delete') return false;
  try {
    await deleteDay(range);
  } catch (e) {
    ctx.notify({ kind: 'error', text: `That day could not be deleted: ${(e as Error).message}` });
    return false;
  }
  ctx.controller.emit('detections-changed', undefined);
  return true;
}

export function sightingsListView(ctx: ViewContext): View {
  const { controller } = ctx;
  const list = el('div', { 'data-testid': 'sightings-list' });

  const row = (s: SightingRecord) =>
    el(
      'a',
      { class: 'list-item sighting-row', href: hrefFor({ name: 'sighting', id: s.id }), 'data-testid': 'sighting-row' },
      el('span', { class: 'swatch round', style: `background:${speciesColor(s.scientific).css}`, 'aria-hidden': 'true' }),
      el('span', { class: 'sighting-names' }, el('span', { class: 'title' }, s.common), el('span', { class: 'small muted' }, sightingSubtitle(s))),
      el('span', { class: 'sighting-conf tabular' }, pct(s.peakConfidence)),
    );

  let drawn = 0;
  const render = async () => {
    const turn = ++drawn;
    const all = await listSightings().catch(() => [] as SightingRecord[]);
    if (turn !== drawn) return;
    if (all.length === 0) {
      list.replaceChildren(el('section', { class: 'card empty-state', 'data-testid': 'sightings-empty' }, el('h2', null, NO_SIGHTINGS_TITLE), el('p', { class: 'muted' }, NO_SIGHTINGS_TEXT)));
      return;
    }
    list.replaceChildren(
      ...groupByDay(all).flatMap((g) => [dayHeading(g.day, () => void confirmDeleteDay(ctx, g.day)), el('section', { class: 'card list day-card', 'data-testid': 'sightings-day' }, ...g.items.map(row))]),
      el('p', { class: 'small muted' }, SIGHTINGS_FOOT),
    );
  };
  void render();
  const off = controller.on('detections-changed', () => void render());
  return {
    el: el('div', null, pageTitle('Sightings'), sightingsSwitch('sightings'), list),
    dispose: off,
  };
}

/** One sighting: when, how sure, where, its saved window to play, and delete. */
export function sightingDetailView(ctx: ViewContext, id: string): View {
  const { controller } = ctx;
  const root = el('div', null, el('section', { class: 'card' }, el('p', { class: 'muted' }, 'Loading sighting…')));
  const disposers: Array<() => void> = [];
  let alive = true;

  void (async () => {
    const s = await getSighting(id).catch(() => undefined);
    if (!alive) return;
    if (!s) {
      root.replaceChildren(el('section', { class: 'card' }, el('p', null, 'This sighting is no longer on this phone.'), el('p', null, el('a', { href: hrefFor({ name: 'sightings' }) }, 'All sightings'))));
      return;
    }
    const color = speciesColor(s.scientific).css;
    const facts = el('dl', { class: 'kv' }, el('dt', null, 'Confidence'), el('dd', null, pct(s.peakConfidence)), el('dt', null, 'Heard'), el('dd', null, heardText(s)), ...(s.hits > 1 ? [el('dt', null, 'Windows'), el('dd', null, String(s.hits))] : []));
    const head = el(
      'section',
      { class: 'card', 'data-testid': 'sighting-card' },
      el('div', { class: 'row' }, el('span', { class: 'swatch round', style: `background:${color};width:18px;height:18px`, 'aria-hidden': 'true' }), el('div', null, el('h1', { class: 'sighting-title', 'data-testid': 'sighting-title' }, s.common), el('div', { class: 'muted', style: 'font-style:italic' }, s.scientific))),
      facts,
      s.soundOnly ? el('p', { class: 'small muted' }, SOUND_ONLY_NOTE) : null,
      el('p', null, el('a', { class: 'btn small', href: speciesHref(s.scientific), 'data-testid': 'sighting-about' }, 'About this bird')),
    );

    // Its saved window: play it here, or open the recording for the spectrogram and "Why this ID".
    let soundPart: HTMLElement | null = null;
    const rec = s.recordingId ? await getRecording(s.recordingId).catch(() => undefined) : undefined;
    if (!alive) return;
    if (rec) {
      const url = URL.createObjectURL(rec.blob);
      const audio = new Audio(url);
      audio.preload = 'metadata';
      const playLabel = `▶ Play the ${fmtDuration(rec.durationSec)} recording`;
      const play = el('button', { class: 'btn small primary', type: 'button', 'data-testid': 'sighting-play' }, playLabel);
      const update = () => (play.textContent = audio.paused ? playLabel : '■ Stop');
      play.addEventListener('click', () => {
        if (audio.paused) {
          // From the window that identified it, when the recording is longer than that.
          audio.currentTime = s.offsetSec ?? 0;
          void audio.play().catch(() => undefined);
        } else audio.pause();
      });
      for (const ev of ['play', 'pause', 'ended'] as const) audio.addEventListener(ev, update);
      disposers.push(() => {
        audio.pause();
        audio.src = '';
        URL.revokeObjectURL(url);
      });
      soundPart = el('section', { class: 'card', 'data-testid': 'sighting-sound' }, el('h2', null, 'Sound'), el('div', { class: 'row' }, play, el('a', { class: 'btn small', href: hrefFor({ name: 'recording', id: rec.id }) }, 'Open recording')));
    }

    let wherePart: HTMLElement | null = null;
    if (s.lat != null && s.lon != null) {
      const preview = mapPreview(s.lat, s.lon, { color, label: 'this sighting' });
      disposers.push(preview.dispose);
      wherePart = el('section', { class: 'card stack', 'data-testid': 'sighting-location' }, el('h2', null, 'Where'), preview.el, locationBlock(s.lat, s.lon, { accuracy: s.accuracy, fixTime: s.fixTime ?? null, time: s.firstTime }));
    }

    const del = el('button', { class: 'btn danger', type: 'button', 'data-testid': 'sighting-delete' }, 'Delete this sighting');
    del.addEventListener('click', async () => {
      const answer = await askChoice({ title: DELETE_SIGHTING_TITLE, lines: [deleteSightingText(s.hits)], testid: 'delete-sighting-sheet', choices: [{ id: 'delete', label: 'Delete', tone: 'danger' }, { id: 'cancel', label: 'Cancel', tone: 'plain' }] });
      if (answer !== 'delete') return;
      try {
        await deleteSighting(s.id);
      } catch (e) {
        ctx.notify({ kind: 'error', text: `Could not delete it: ${(e as Error).message}` });
        return;
      }
      controller.emit('detections-changed', undefined);
      location.hash = hrefFor({ name: 'sightings' });
    });
    root.replaceChildren(head, ...(soundPart ? [soundPart] : []), ...(wherePart ? [wherePart] : []), el('section', { class: 'card' }, del));
  })();

  return {
    el: root,
    dispose() {
      alive = false;
      for (const d of disposers) d();
    },
  };
}
