// Feed: vertikalus slinkimas (reels stiliumi) – rūšiavimas, kategorijos, begalinis krovimas, dvigubas bakstelėjimas = ▲
import type { Store, Spot, Sort } from '../spots/store';
import { CATEGORIES, catOf } from '../spots/store';
import { voteWidget, shareSpot, ago, fmtDist, fmtNum, emitVote } from './social';
import { esc } from './sheet';

export interface FeedOpts { store: Promise<Store>; getLocation(): Promise<{ lat: number; lon: number } | null>; onMap(s: Spot): void; onOpen(s: Spot, comments: boolean): void }

export function createFeed(root: HTMLElement, o: FeedOpts) {
  root.innerHTML = `<div class="feed-head">
      <div class="chips sort">${[['foryou', '✨ For you'], ['hot', '🔥 Hot'], ['new', '🆕 New'], ['top', '🏆 Top'], ['near', '📍 Near me']].map(([k, l]) => `<button data-sort="${k}">${l}</button>`).join('')}</div>
      <div class="chips cats"><button data-cat="" class="on">All</button>${CATEGORIES.map(c => `<button data-cat="${c.id}">${c.icon} ${c.label}</button>`).join('')}</div>
    </div><div class="feed-list" tabindex="0"></div>`;
  const list = root.querySelector('.feed-list') as HTMLElement;
  let store!: Store;
  let sort: Sort = 'foryou', category = '', next: string | null = '', busy = false, loc: { lat: number; lon: number } | null = null, gen = 0;
  const sentinel = document.createElement('div'); sentinel.className = 'feed-sentinel';
  // Kiek sekundžių kortelė buvo ekrane (≥60 %) – „read“ signalas rekomendacijoms (Gorse)
  const shownAt = new Map<Element, number>(), watched = new Map<string, number>();
  const flushRead = (el: Element) => {
    const t0 = shownAt.get(el); if (t0 == null) return; shownAt.delete(el);
    const id = (el as HTMLElement).dataset.id!, sec = Math.round((performance.now() - t0) / 1000), tot = (watched.get(id) || 0) + sec;
    watched.set(id, tot);
    if (tot >= 1) store?.track({ type: 'read', id, value: tot });
  };
  const dwell = new IntersectionObserver(es => { for (const e of es) { if (e.isIntersecting && e.intersectionRatio >= 0.6) { if (!shownAt.has(e.target)) shownAt.set(e.target, performance.now()); } else flushRead(e.target); } }, { root: list, threshold: [0, 0.6] });
  document.addEventListener('visibilitychange', () => { if (document.hidden) { [...shownAt.keys()].forEach(flushRead); (store as any)?.flushEvents?.(); } });

  const setOn = (sel: string, attr: string, v: string) => root.querySelectorAll<HTMLButtonElement>(sel).forEach(b => b.classList.toggle('on', b.dataset[attr] === v));
  root.querySelectorAll<HTMLButtonElement>('[data-sort]').forEach(b => b.onclick = async () => {
    sort = b.dataset.sort as Sort; setOn('[data-sort]', 'sort', sort);
    if (sort === 'near' && !loc) loc = await o.getLocation();
    reset();
  });
  root.querySelectorAll<HTMLButtonElement>('[data-cat]').forEach(b => b.onclick = () => { category = b.dataset.cat!; setOn('[data-cat]', 'cat', category); reset(); });
  setOn('[data-sort]', 'sort', sort);

  function card(s: Spot, eager: boolean) {
    const c = catOf(s.category), el = document.createElement('article'); el.className = 'card'; el.dataset.id = s.id;
    el.innerHTML = `
      <div class="bg" style="background-image:url('${esc(s.thumb)}')"></div>
      <div class="media" style="background-color:${esc(s.color)};background-image:url('${esc(s.thumb)}')">
        <img alt="${esc(s.title)}" decoding="async" ${eager ? 'fetchpriority="high"' : 'loading="lazy"'} src="${esc(s.photo_m || s.photo)}" />
        <div class="burst">▲</div>
      </div>
      <div class="info">
        <div class="tags"><span class="tag">${c.icon} ${c.label}</span>${s.approx ? '<span class="tag dim">≈ approx. location</span>' : ''}${s.distance != null ? `<span class="tag dim">${fmtDist(s.distance)}</span>` : ''}</div>
        <h2>${esc(s.title)}</h2>
        <p class="by">${s.author ? esc(s.author) + ' · ' : ''}${ago(s.created_at)}</p>
        ${s.description ? `<p class="story">${esc(s.description)}</p>` : ''}
      </div>
      <div class="rail">
        <div class="slot-vote"></div>
        <button data-a="comments" aria-label="Comments"><span>💬</span><b>${fmtNum(s.comments_count)}</b></button>
        <button data-a="share" aria-label="Share"><span>↗</span><b>Share</b></button>
        <button data-a="map" aria-label="Show on map"><span>🌍</span><b>Map</b></button>
      </div>`;
    const img = el.querySelector('img')!; img.onload = () => img.classList.add('in'); if (img.complete) img.classList.add('in');
    const vote = voteWidget(s, store, true); el.querySelector('.slot-vote')!.append(vote);
    el.querySelector('[data-a=comments]')!.addEventListener('click', () => o.onOpen(s, true));
    el.querySelector('[data-a=share]')!.addEventListener('click', () => { shareSpot(s); store.track({ type: 'share', id: s.id }); });
    el.querySelector('[data-a=map]')!.addEventListener('click', () => o.onMap(s));
    el.querySelector('h2')!.addEventListener('click', () => o.onOpen(s, false));
    const story = el.querySelector('.story'); story?.addEventListener('click', () => story.classList.toggle('open'));
    // dvigubas bakstelėjimas ant nuotraukos = ▲
    let lastTap = 0; const media = el.querySelector('.media') as HTMLElement;
    media.addEventListener('click', () => {
      const t = Date.now();
      if (t - lastTap < 320) { vote.upvote(); media.classList.remove('pop'); void media.offsetWidth; media.classList.add('pop'); lastTap = 0; }
      else lastTap = t;
    });
    dwell.observe(el);
    return el;
  }

  async function more() {
    if (busy || next == null) return; busy = true; const my = gen;
    try {
      store ||= await o.store;
      const r = await store.feed({ sort, category: category || undefined, lat: loc?.lat, lon: loc?.lon, cursor: next || null, limit: 8 });
      if (my !== gen) return;
      // the page itself is public and cached; my own votes arrive right after and light up the arrows
      store.myVotes?.(r.items.map(s => s.id)).then(v => { for (const s of r.items) if (v[s.id]) emitVote(s.id, s.score, v[s.id]); });
      const first = list.children.length <= 1;
      const top = list.scrollTop;
      r.items.forEach((s, i) => list.insertBefore(card(s, first && i < 2), sentinel));
      list.scrollTop = first ? 0 : top; // neleidžiam naršyklei „prilipti“ prie apačios
      next = r.next;
      if (!list.querySelector('.card')) list.insertAdjacentHTML('afterbegin', '<div class="feed-empty">No places here yet.<br/>Be the first to add one with ＋</div>');
      sentinel.textContent = next == null && list.querySelector('.card') ? 'You reached the end · add your own place ＋' : '';
    } finally { busy = false; }
  }
  function reset() {
    gen++; next = ''; busy = false;
    [...shownAt.keys()].forEach(flushRead); dwell.disconnect();
    list.querySelectorAll('.vote').forEach(v => (v as any)._cleanup?.());
    list.replaceChildren(sentinel); list.scrollTop = 0; more();
  }
  new IntersectionObserver(es => { if (es.some(e => e.isIntersecting)) more(); }, { root: list, rootMargin: '150% 0px' }).observe(sentinel);

  let started = false;
  return {
    show() { root.hidden = false; if (!started) { started = true; reset(); } list.focus({ preventScroll: true }); },
    hide() { root.hidden = true; },
    refresh: reset,
  };
}
