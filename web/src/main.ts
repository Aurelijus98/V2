import 'maplibre-gl/dist/maplibre-gl.css';
import './style.css';
import maplibregl from 'maplibre-gl';
import { initStars } from './globe/stars';
import { createGlobe } from './globe/scene';
import { connectStore, CATEGORIES, catOf, myName, setMyName, type Spot, type SpotLite } from './spots/store';
import { voteWidget, commentsSection, shareSpot, ago, ensureName } from './ui/social';
import { createFeed } from './ui/feed';
import { createMarkers } from './spots/markers';
import { readGps, readTakenAt, preparePhoto } from './spots/image';
import { createLandmarks } from './three/landmarks';
import { createShadows } from './globe/shadows';
import { PHOTOREAL_KEY, enablePhotoreal } from './three/photoreal';
import { openSheet, closeSheet, sheetHeight, expandSheet, openLightbox, toast, esc } from './ui/sheet';
import { mountWelcome, welcomeSeen } from './pages/welcome';
import { createNavigation } from './nav/navigation';
import { followLive } from './nav/live';
import { EMBED, post, onCommand } from './embed';

const $ = <T extends HTMLElement = HTMLElement>(id: string) => document.getElementById(id) as T;
const Q = new URLSearchParams(location.search);
const globe = createGlobe('map');
const { map } = globe;
initStars($('stars') as HTMLCanvasElement);
const markers = createMarkers(map);
const landmarks = createLandmarks(map);
const shadows = createShadows(map);
(window as any).__terra = { map, globe, landmarks }; // derinimui konsolėje
const storeP = connectStore();
if (EMBED) document.body.classList.add('embed'); // Flutter programėlės viduje: tik gaublys + navigacija
let embedPad = { bottom: 0, right: 0 }; // Flutter vietos kortelės dydis (kad žymeklis neliktų po ja)

// ---------------- Duomenys ----------------
const compact = new Intl.NumberFormat('en', { notation: 'compact', maximumFractionDigits: 1 });
let photoCount = 0;
const showCount = () => { $('count').textContent = compact.format(photoCount) + ' photos'; };

(async () => {
  const store = await storeP;
  if (store.mode === 'offline') { $('mode').hidden = false; $('mode').title = 'No server connected – your photos stay on this device'; }
  post({ type: 'mode', mode: store.mode });
  markers.setSource(await store.mapSource());
  const deep = Q.get('spot'); if (deep) showSpot(deep, true);
  photoCount = await store.count();
  showCount(); post({ type: 'count', n: photoCount });
})().catch(e => toast('Could not load photos: ' + e.message));

// Kamera judinama tik paruošus stilių: jį įkėlus įjungiama globe projekcija ir MapLibre pakeičia transformaciją –
// anksčiau pradėtas skrydis toliau „skristų“ sena transformacija ir žemėlapis liktų vietoje (giliųjų nuorodų ?spot= klaida)
let mapReady = false;
globe.ready.then(() => { mapReady = true; $('loader').classList.add('hide'); startSpin(); post({ type: 'ready' }); });
setTimeout(() => $('loader').classList.add('hide'), 8000); // niekada neužstrigti

// ---------------- Padding: skydelis paslenka centrą tik kol atidarytas ----------------
const NO_PAD = { top: 0, bottom: 0, left: 0, right: 0 };
function resetPadding() { const p = map.getPadding(); if (p.top || p.bottom || p.left || p.right) map.easeTo({ padding: NO_PAD, duration: 600 }); }
// toli nutolus gaublys visada centre (net jei skydelis dar atidarytas)
// (navigacijos metu ne – ji pati valdo kamerą, pvz. rodo lėktuvo lanką į kitą žemyną)
// (atidėta: zoomend ateina ir nutraukus ankstesnį judesį naujam skrydžiui – tada skrydis jau vyksta ir jo neliečiam)
map.on('zoomend', () => setTimeout(() => {
  let navOn = false; try { navOn = nav.active(); } catch { /* dar nesukurta */ }
  if (map.getZoom() < 4 && !navOn && !map.isMoving()) resetPadding();
}, 0));

// ---------------- Nuotraukos peržiūra ----------------
const fmtTaken = (s: Spot) => { const d = new Date(s.taken_at!); const solar = new Date(d.getTime() + (s.lon / 15) * 3600e3); return d.toISOString().slice(0, 10) + ' ' + solar.toISOString().slice(11, 16); };
const fmtDate = (s: string) => { const d = new Date(s); return isNaN(+d) ? '' : d.toISOString().slice(0, 10); };
let flyWatch: (() => void) | null = null, flyingAway = false;
function terrainRelief(lon: number, lat: number): number {
  if (!map.getTerrain()) return 0;
  const c = map.queryTerrainElevation([lon, lat]);
  if (c == null) return -1;
  const dLat = 0.0036, dLon = dLat / Math.max(0.2, Math.cos(lat * Math.PI / 180));
  let lo = c, hi = c;
  for (const [dx, dy] of [[1, 0], [-1, 0], [0, 1], [0, -1], [0.7, 0.7], [-0.7, 0.7], [0.7, -0.7], [-0.7, -0.7]]) {
    const e = map.queryTerrainElevation([lon + dx * dLon, lat + dy * dLat]);
    if (e != null) { if (e < lo) lo = e; if (e > hi) hi = e; }
  }
  return hi - lo;
}
function flyToSpot(lon: number, lat: number, detail = true) {
  if (!mapReady) { globe.ready.then(() => flyToSpot(lon, lat, detail)); return; }
  stopSpin();
  flyWatch?.(); flyWatch = null;
  const pad = EMBED ? { bottom: detail ? embedPad.bottom * 0.9 : 0, right: detail ? embedPad.right : 0, top: 0, left: 0 }
    : { bottom: detail ? sheetHeight() * 0.9 : 0, right: detail && innerWidth >= 760 ? 420 : 0, top: 0, left: 0 };
  const targetFor = (rel: number) => {
    const k = Math.min(1, Math.max(0, (rel - 60) / 340));
    return { z: 14.5 - k * 1.8, p: 55 - k * 11 }; // 14.5/55° lygumoje → 12.7/44° stačiuose kalnuose
  };
  const rel0 = terrainRelief(lon, lat);
  const near = map.getCenter().distanceTo(new maplibregl.LngLat(lon, lat)) < 600;
  const base = rel0 >= 0 ? targetFor(rel0) : { z: 14.3, p: 52 };
  const z = near ? Math.min(Math.max(map.getZoom(), base.z), base.z + 1) : base.z;
  map.flyTo({ center: [lon, lat], zoom: z, pitch: base.p, bearing: map.getBearing(), essential: true, padding: pad,
    duration: Math.min(6000, 1500 + map.getCenter().distanceTo(new maplibregl.LngLat(lon, lat)) / 2500) });

  // Jei skrendant iš toli DEM dar nebuvo įkeltas – vos gavus reljefą (skrydžio metu arba nusileidus) kalnuose atitraukiam
  if (rel0 < 0) {
    let settled = false;
    const cancel = () => {
      if (flyWatch === cancel) flyWatch = null;
      map.off('moveend', onEnd); map.off('sourcedata', onDem);
      for (const ev of ['pointerdown', 'wheel', 'touchstart']) map.getCanvasContainer().removeEventListener(ev, cancel);
    };
    const adjust = () => {
      if (!settled && (map.getZoom() < 11 || map.getCenter().distanceTo(new maplibregl.LngLat(lon, lat)) > 5000)) return;
      const r = terrainRelief(lon, lat);
      if (r < 0) return;
      cancel();
      const t = targetFor(r);
      if (r > 90 && (settled ? map.getZoom() > t.z + 0.2 : true))
        map.easeTo({ center: [lon, lat], zoom: t.z, pitch: t.p, padding: pad, duration: settled ? 700 : 1200 });
    };
    const onEnd = () => { settled = true; adjust(); };
    const onDem = (e: any) => { if (e.sourceId === 'dem' && e.isSourceLoaded) adjust(); };
    flyWatch = cancel;
    map.on('moveend', onEnd);
    map.on('sourcedata', onDem);
    for (const ev of ['pointerdown', 'wheel', 'touchstart']) map.getCanvasContainer().addEventListener(ev, cancel, { passive: true });
  }
}

// Linijinės ikonos (vienodos visose platformose – emoji/unikodo rodyklės kiekviename telefone atrodė skirtingai)
const I = (d: string) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d}</svg>`;
const ICO = {
  dir: I('<path d="M3.5 10.5 20 4l-6.5 16.5-2.2-7.3z"/>'),
  fly: I('<path d="M17.8 19.2 16 11l3.5-3.5C21 6 21.5 4 21 3c-1-.5-3 0-4.5 1.5L13 8 4.8 6.2c-.5-.1-.9.1-1.1.5l-.3.5c-.2.5-.1 1 .3 1.3L9 12l-2 3H4l-1 1 3 2 2 3 1-1v-3l3-2 3.5 5.3c.3.4.8.5 1.3.3l.5-.2c.4-.3.6-.7.5-1.2z"/>'),
  share: I('<path d="M12 3v12M7.5 7.5 12 3l4.5 4.5"/><path d="M5 12.5V19a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-6.5"/>'),
  chat: I('<path d="M20.5 11.5a8.5 8.5 0 0 1-12.4 7.6L3.5 20.5l1.4-4.4A8.5 8.5 0 1 1 20.5 11.5z"/>'),
  pin: I('<circle cx="12" cy="12" r="8.5"/><path d="M12 3.5v3M12 17.5v3M3.5 12h3M17.5 12h3"/><circle cx="12" cy="12" r="1.6"/>'),
  copy: I('<rect x="9" y="9" width="11" height="11" rx="2.2"/><path d="M5.5 15H5a1.5 1.5 0 0 1-1.5-1.5V5A1.5 1.5 0 0 1 5 3.5h8.5A1.5 1.5 0 0 1 15 5v.5"/>'),
  ext: I('<path d="M14 4h6v6M20 4l-8.5 8.5"/><path d="M18 14v4.5a1.5 1.5 0 0 1-1.5 1.5h-11A1.5 1.5 0 0 1 4 18.5v-11A1.5 1.5 0 0 1 5.5 6H10"/>'),
  cam: I('<path d="M4 8.5h3l1.8-2.5h6.4L17 8.5h3a1 1 0 0 1 1 1V18a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V9.5a1 1 0 0 1 1-1z"/><circle cx="12" cy="13.2" r="3.4"/>'),
  clock: I('<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>'),
  flag: I('<path d="M5.5 21V4M5.5 4.5h11l-2.2 4 2.2 4h-11"/>'),
  eye: I('<path d="M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12z"/><circle cx="12" cy="12" r="2.8"/>'),
};
// Vikipedijos tarimo skliaustai („( KOL-ə-SEE-əm; Italian: Colosseo [kolosˈsɛːo])“) – skaitytojui tik triukšmas
const IPA = /\s*\((?=[^()]*[ˈˌəɛɔʊʃʒθðŋɪæɑːɐʁ])[^()]*\)/g;
const tidy = (t: string) => t.replace(IPA, '').replace(IPA, '').replace(/[ \t]{2,}/g, ' ').replace(/ ([,.;:])/g, '$1').trim();
const fmtCoord = (lat: number, lon: number) => `${Math.abs(lat).toFixed(4)}° ${lat >= 0 ? 'N' : 'S'}, ${Math.abs(lon).toFixed(4)}° ${lon >= 0 ? 'E' : 'W'}`;
const fmtWhen = (iso: string) => {
  const d = new Date(iso); if (isNaN(+d)) return '';
  if (Date.now() - +d < 30 * 864e5) { const a = ago(iso); return a === 'now' ? 'just now' : a + ' ago'; }
  return d.toLocaleDateString('en', { month: 'short', year: 'numeric' });
};
const sourceName = (u: string) => { try { const h = new URL(u).hostname.replace(/^www\./, ''); return /wikimedia|wikipedia/.test(h) ? 'Wikimedia Commons' : h; } catch { return ''; } };

async function showSpot(id: string, fly = false, focusComments = false) {
  const store = await storeP;
  let s: Spot;
  try { s = await store.get(id); } catch { toast('Photo not found'); return; }
  markers.select({ n: s.n, id: s.id, thumb: s.thumb, color: s.color, lon: s.lon, lat: s.lat });
  // programėlėje kortelę piešia Flutter – čia tik paryškinam žymeklį (ir nuskrendam, jei paprašė)
  if (EMBED) { post({ type: 'spot', id: s.id, lon: s.lon, lat: s.lat }); if (fly) requestAnimationFrame(() => flyToSpot(s.lon, s.lat)); return; }
  history.replaceState(null, '', '?spot=' + encodeURIComponent(s.id) + location.hash);
  store.track({ type: 'open', id: s.id });
  const ratio = s.width && s.height ? s.height / s.width : 0.66, c = catOf(s.category);
  const src = s.source && /^https:\/\//.test(s.source) ? s.source : '', story = s.description ? tidy(s.description) : '';
  const node = document.createElement('article'); node.className = 'spot';
  node.innerHTML = `
    <div class="hero" role="button" aria-label="View photo" style="background-color:${esc(s.color)};background-image:url('${esc(s.thumb)}');aspect-ratio:${1 / Math.min(1.25, Math.max(0.5, ratio))}">
      <img alt="${esc(s.title)}" decoding="async" />
    </div>
    <div class="body">
      <div class="tags"><span class="tag cat cat-${esc(c.id)}">${c.icon} ${c.label}</span>${s.approx ? `<span class="tag dim">${ICO.eye} Approx. location</span>` : ''}</div>
      <div class="head"><h2>${esc(s.title)}</h2><span class="slot-vote"></span></div>
      <p class="meta">${s.author ? `by <b>${esc(s.author)}</b> · ` : ''}${fmtWhen(s.created_at)}</p>
      <div class="acts">
        ${s.approx ? '' : `<button class="act primary" data-a="dir">${ICO.dir}<span>Directions</span></button>`}
        <button class="act${s.approx ? ' primary' : ''}" data-a="fly">${ICO.fly}<span>Fly there</span></button>
        <button class="act" data-a="share">${ICO.share}<span>Share</span></button>
        <button class="act" data-a="talk">${ICO.chat}<span>Comment</span></button>
      </div>
      ${story ? `<section class="about"><h3 class="sec">Story &amp; history</h3><p class="desc clamp">${esc(story)}</p><button class="more" hidden>Read more</button></section>` : ''}
      <div class="list">
        ${s.approx ? `<div class="li">${ICO.eye}<span><small>Location</small>Approximate – the author keeps the exact spot secret</span></div>`
          : `<button class="li" data-a="copy">${ICO.pin}<span><small>Coordinates</small>${fmtCoord(s.lat, s.lon)}</span><i>${ICO.copy}</i></button>`}
        ${s.taken_at ? `<div class="li">${ICO.clock}<span><small>Taken</small>${fmtTaken(s)} <span class="muted">local solar time</span></span></div>` : ''}
        ${src ? `<a class="li" href="${esc(src)}" target="_blank" rel="noopener">${ICO.cam}<span><small>Photo source</small>${esc(sourceName(src))}</span><i>${ICO.ext}</i></a>` : ''}
        <button class="li warn" data-a="report">${ICO.flag}<span>Report this photo</span></button>
      </div>
    </div>`;
  const body = node.querySelector('.body')!;
  node.querySelector('.slot-vote')!.append(voteWidget(s, store));
  const cs = commentsSection(s, store); body.append(cs);
  const img = node.querySelector('img')!, full = s.photo || s.photo_m || s.thumb;
  img.onload = () => img.classList.add('in'); img.src = s.photo_m || s.photo;
  node.querySelector('.hero')!.addEventListener('click', () => openLightbox(full, s.title));
  const on = (a: string, f: () => void) => node.querySelector(`[data-a=${a}]`)?.addEventListener('click', f);
  // Skrydis: kortelė užsidaro, kad būtų matyti visas skrydis ir nusileidimas (žymeklis lieka paryškintas – aišku, kur atskridai)
  on('fly', () => { store.track({ type: 'navigate', id: s.id }); flyingAway = true; closeSheet(); flyingAway = false; showMap(); flyToSpot(s.lon, s.lat, false); });
  on('share', () => { store.track({ type: 'share', id: s.id }); shareSpot(s); });
  // Navigacija mūsų žemėlapyje (be Google): kortelė užsidaro, maršrutas ir nurodymai – programoje
  on('dir', () => { store.track({ type: 'navigate', id: s.id }); flyingAway = true; closeSheet(); flyingAway = false; showMap(); nav.start({ lon: s.lon, lat: s.lat, title: s.title, id: s.id }); });
  on('talk', () => { expandSheet(); setTimeout(() => { cs.scrollIntoView({ block: 'start', behavior: 'smooth' }); cs.querySelector('input')?.focus({ preventScroll: true }); }, 380); });
  on('copy', async () => { try { await navigator.clipboard.writeText(`${s.lat.toFixed(5)}, ${s.lon.toFixed(5)}`); toast('Coordinates copied'); } catch { toast(`${s.lat.toFixed(5)}, ${s.lon.toFixed(5)}`); } });
  on('report', async () => {
    const reason = prompt('Why are you reporting this photo? (spam, wrong place, private property, inappropriate…)');
    if (reason) { await store.report(s.id, reason).catch(() => {}); toast('Thanks – a moderator will review it'); }
  });
  openSheet(node, () => {
    if (!EMBED) history.replaceState(null, '', location.pathname + location.hash);
    if (!flyingAway) { markers.select(null); resetPadding(); } // resetPadding (easeTo) nutrauktų ką tik pradėtą skrydį
  });
  // ilgą istoriją rodom 5 eilutėmis + „Read more“ (išskleidžia ir patį skydelį)
  const desc = node.querySelector<HTMLElement>('.desc'), more = node.querySelector<HTMLButtonElement>('.more');
  if (desc && more) {
    if (desc.scrollHeight > desc.clientHeight + 4) more.hidden = false; else desc.classList.remove('clamp');
    more.onclick = () => { desc.classList.remove('clamp'); more.remove(); expandSheet(); };
  }
  if (focusComments) { expandSheet(); setTimeout(() => cs.scrollIntoView({ block: 'start', behavior: 'smooth' }), 380); }
  if (fly) requestAnimationFrame(() => flyToSpot(s.lon, s.lat));
}
markers.onClick((s: SpotLite) => showSpot(s.id, false));
// po skrydžio paryškintas žymeklis nuimamas bakstelėjus tuščią žemėlapio vietą
map.on('click', e => {
  if (document.body.classList.contains('sheet-open')) return;
  const layers = ['spot-selected', 'spot-local', 'spot-points', 'spot-clusters'].filter(l => map.getLayer(l));
  if (!layers.length || !map.queryRenderedFeatures(e.point, { layers }).length) { markers.select(null); post({ type: 'deselect' }); }
});

// ---------------- Navigacija + gyva vieta (mūsų Traccar) ----------------
let storeMode: 'api' | 'offline' = 'offline';
storeP.then(st => { storeMode = st.mode; });
const nav = createNavigation({
  globe, toast,
  server: () => storeMode === 'api',
  gps: async () => (await storeP).gps ?? null,
  onArrive: dd => { if (dd.id) showSpot(dd.id); },
  onState: st => { document.body.dataset.nav = st; post({ type: 'nav', state: st }); },
});
(window as any).__terra.nav = nav;
if (Q.get('follow')) storeP.then(async st => {
  if (!st.gps || !(await st.gps.enabled())) { toast('Live location needs the VeroMaps server', 5000); return; }
  showMap();
  followLive(globe, st.gps, Q.get('follow')!, { toast, navigate: (lon, lat, title) => nav.start({ lon, lat, title }) });
});

// ---------------- Nuotraukos įkėlimas ----------------
const fileInput = $('file') as HTMLInputElement;
$('b-add').addEventListener('click', () => { fileInput.value = ''; fileInput.click(); });
let placeMarker: maplibregl.Marker | null = null;

fileInput.addEventListener('change', async () => {
  const file = fileInput.files?.[0]; if (!file) return;
  if (!file.type.startsWith('image/')) return toast('Please choose an image');
  const [pos, takenAt, prep] = await Promise.all([readGps(file), readTakenAt(file), preparePhoto(file).catch(() => null)]);
  if (!prep) return toast('This image format is not supported');
  let loc = pos;
  const form = document.createElement('form'); form.className = 'add';
  form.innerHTML = `
    <h2 class="ftitle">New photo</h2>
    <div class="photo" style="background-image:url('${prep.preview}');aspect-ratio:${prep.width / prep.height}"></div>
    <p class="loc"></p>
    <label>Title<input name="title" required maxlength="120" placeholder="Sunrise over the old town" /></label>
    <label>Category</label>
    <div class="chips pick">${CATEGORIES.map((c, i) => `<label><input type="radio" name="category" value="${c.id}" ${c.id === 'other' ? 'checked' : ''}/><span>${c.icon} ${c.label}</span></label>`).join('')}</div>
    <label>Story & history <span class="muted">(what should people know or learn?)</span><textarea name="description" maxlength="5000" rows="5" placeholder="How did you find it? What happened here? Tips for visiting…"></textarea></label>
    <label class="switch"><input type="checkbox" name="approx" /><span>🤫 Secret spot – show only an approximate location (~300 m)</span></label>
    <label>Your name<input name="author" maxlength="40" autocomplete="nickname" required value="${esc(myName())}" /></label>
    <button class="btn wide" type="submit">Publish to the globe</button>`;
  const locEl = form.querySelector('.loc') as HTMLElement;
  const setLoc = (l: { lat: number; lon: number } | null, src: string) => {
    loc = l;
    locEl.innerHTML = l ? `📍 ${l.lat.toFixed(4)}, ${l.lon.toFixed(4)} <span class="muted">(${src})</span> · <button type="button" class="chip" data-a="move">Move</button>`
      : '📍 <button type="button" class="chip" data-a="move">Set location on the globe</button>';
    locEl.querySelector('[data-a=move]')!.addEventListener('click', startPlacing);
    placeMarker?.remove(); placeMarker = null;
    if (l) {
      placeMarker = new maplibregl.Marker({ color: '#ffcf5a', draggable: true }).setLngLat([l.lon, l.lat]).addTo(map);
      placeMarker.on('dragend', () => { const p = placeMarker!.getLngLat(); setLoc({ lat: p.lat, lon: p.lng }, 'adjusted'); });
      flyToSpot(l.lon, l.lat);
    }
  };
  const startPlacing = () => {
    closeSheet(); $('placehint').hidden = false;
    map.getCanvas().style.cursor = 'crosshair';
    const done = (ll?: maplibregl.LngLat) => {
      $('placehint').hidden = true; map.getCanvas().style.cursor = '';
      openSheet(form, cleanup);
      if (ll) setLoc({ lat: ll.lat, lon: ll.lng }, 'picked');
    };
    map.once('click', e => done(e.lngLat));
    $('place-cancel').onclick = () => { map.off('click', done as any); done(); };
  };
  const cleanup = () => { if ($('placehint').hidden) { placeMarker?.remove(); placeMarker = null; resetPadding(); } };
  setLoc(pos, 'from photo');
  form.addEventListener('submit', async ev => {
    ev.preventDefault();
    if (!loc) return startPlacing();
    const fd = new FormData(form), btn = form.querySelector('button[type=submit]') as HTMLButtonElement;
    btn.disabled = true; btn.textContent = 'Uploading…';
    setMyName(String(fd.get('author') || ''));
    const category = String(fd.get('category') || 'other'), approx = fd.get('approx') === 'on' || category === 'secret';
    try {
      const store = await storeP;
      const s = await store.create({ title: String(fd.get('title')), description: String(fd.get('description') || ''),
        author: String(fd.get('author') || ''), lat: loc.lat, lon: loc.lon, taken_at: takenAt, category, approx, ...prep });
      placeMarker?.remove(); placeMarker = null;
      markers.add({ n: s.n, id: s.id, title: s.title, thumb: s.thumb, color: s.color, category: s.category }, s.lon, s.lat);
      feed.refresh();
      photoCount++; showCount();
      toast(store.mode === 'offline' ? 'Saved on this device (offline mode)' : 'Published! 🎉');
      showSpot(s.id);
    } catch (e: any) { toast(e.message || 'Upload failed'); btn.disabled = false; btn.textContent = 'Publish to the globe'; }
  });
  const approxBox = form.querySelector('input[name=approx]') as HTMLInputElement;
  form.querySelectorAll<HTMLInputElement>('input[name=category]').forEach(r => r.onchange = () => { if (r.value === 'secret') approxBox.checked = true; });
  showMap();
  openSheet(form, cleanup);
  if (!pos) toast('No GPS in this photo – set the location on the globe');
});

// ---------------- Feed + skirtukai ----------------
const feed = createFeed($('feed'), {
  store: storeP,
  getLocation: () => new Promise(res => navigator.geolocation
    ? navigator.geolocation.getCurrentPosition(p => res({ lat: p.coords.latitude, lon: p.coords.longitude }), () => { const c = map.getCenter(); toast('Using map centre as your location'); res({ lat: c.lat, lon: c.lng }); }, { timeout: 8000 })
    : res(null)),
  onMap: s => { showMap(); showSpot(s.id, true); },
  onOpen: (s, comments) => showSpot(s.id, false, comments),
});
function setTab(t: 'map' | 'feed') {
  document.body.dataset.tab = t;
  document.querySelectorAll<HTMLButtonElement>('#tabs [data-tab]').forEach(b => b.classList.toggle('on', b.dataset.tab === t));
  if (t === 'feed') { closeSheet(); spinning = false; feed.show(); } else feed.hide();
  if (!EMBED) history.replaceState(null, '', (t === 'feed' ? '?view=feed' : location.pathname) + location.hash); // programėlėje ?embed=1 turi likti (WebView perkrovimui)
}
function showMap() { if (document.body.dataset.tab === 'feed') setTab('map'); }
document.querySelectorAll<HTMLButtonElement>('#tabs [data-tab]').forEach(b => b.onclick = () => setTab(b.dataset.tab as any));

// ---------------- Laikas: visada tikras (pasaulinis laikas + reali Saulės padėtis) ----------------
// Etiketė – vietinis laikas žemėlapio centre (tz-lookup kraunamas tingiai); kol neįkelta – Saulės laikas
let tzLookup: ((lat: number, lon: number) => string) | null = null, tzKey = '', tzName = '';
const tzFmt = new Map<string, Intl.DateTimeFormat>();
let offCacheKey = '', offCacheVal = 0, lastLabel = '', lastTitle = '';
import('tz-lookup').then(mod => { tzLookup = (mod as any).default ?? mod; globe.setTime(globe.getTime()); }).catch(() => {});
function offMin(d: Date = globe.getTime()) {
  const c = map.getCenter();
  if (!tzLookup) return Math.round(c.lng * 4);
  const k = c.lat.toFixed(1) + ',' + c.lng.toFixed(1);
  // žemiau z5 (gaublys) užšaldom laiko juostą – kitaip zoom-out metu centras kerta juostas ir laikrodis šoka
  if (k !== tzKey && map.getZoom() >= 5) { tzKey = k; try { tzName = tzLookup(c.lat, c.lng); } catch { tzName = ''; } }
  if (!tzName) return Math.round(c.lng * 4);
  const minKey = tzName + '|' + Math.floor(d.getTime() / 60000);
  if (minKey === offCacheKey) return offCacheVal;
  let fmt = tzFmt.get(tzName);
  if (!fmt) {
    fmt = new Intl.DateTimeFormat('en-US', { timeZone: tzName, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' });
    tzFmt.set(tzName, fmt);
  }
  const p = Object.fromEntries(fmt.formatToParts(d).map(x => [x.type, x.value]));
  offCacheKey = minKey;
  return (offCacheVal = Math.round((Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute) - (d.getTime() - d.getUTCSeconds() * 1000 - d.getUTCMilliseconds())) / 60000));
}
const localMin = (d: Date) => (((d.getUTCHours() * 60 + d.getUTCMinutes() + offMin(d)) % 1440) + 1440) % 1440;
globe.onTime((d, alt, light) => {
  landmarks.setLight(light);
  shadows.setSun(light);
  const m = localMin(d);
  const txt = String(Math.floor(m / 60)).padStart(2, '0') + ':' + String(m % 60).padStart(2, '0') + (alt > 0 ? ' ☀' : ' ☾');
  const title = tzName ? 'Local time · ' + tzName : 'Local solar time';
  if (txt !== lastLabel) { lastLabel = txt; $('t-label').textContent = txt; }
  if (title !== lastTitle) { lastTitle = title; $('t-label').title = title; }
});
setInterval(() => globe.setTime(new Date()), 60000);

// ---------------- Navigacija ----------------
// Palydovas / žemėlapis priartinus (toliau visada palydovas, todėl mygtukas rodomas tik nuo z12.5)
const bSat = $('b-sat') as HTMLButtonElement;
const syncSat = () => {
  const sat = globe.isSatellite();
  bSat.textContent = sat ? '🗺️' : '🛰️';
  bSat.title = bSat.ariaLabel = sat ? 'Map view' : 'Satellite view';
};
const syncSatVis = () => { const h = map.getZoom() < 12.5; if (bSat.hidden !== h) bSat.hidden = h; };
bSat.addEventListener('click', () => { globe.setSatellite(!globe.isSatellite()); syncSat(); toast(globe.isSatellite() ? 'Satellite' : 'Map'); });
map.on('zoom', syncSatVis); map.on('load', syncSatVis); syncSat();
$('b-globe').addEventListener('click', () => { closeSheet(); map.flyTo({ center: [map.getCenter().lng, 20], zoom: innerWidth < 640 ? 1.1 : 1.9, pitch: 0, bearing: 0, padding: NO_PAD, duration: 3500 }); });
let meMarker: maplibregl.Marker | null = null;
$('b-locate').addEventListener('click', () => {
  if (!navigator.geolocation) return toast('Location unavailable');
  toast('Finding you…');
  navigator.geolocation.getCurrentPosition(p => {
    const ll: [number, number] = [p.coords.longitude, p.coords.latitude];
    if (!meMarker) {
      const el = document.createElement('div'); el.className = 'me-dot';
      meMarker = new maplibregl.Marker({ element: el, opacity: '1', opacityWhenCovered: '1' }).setLngLat(ll).addTo(map);
    } else meMarker.setLngLat(ll);
    map.flyTo({ center: ll, zoom: Math.max(map.getZoom(), 15), pitch: 50, duration: 4000, essential: true });
  }, () => toast('Location unavailable – check the permission'), { enableHighAccuracy: true, timeout: 12000, maximumAge: 30000 });
});

// Lėtas sukimasis, kol niekas neliečia (sustoja palietus, grįžta po 25 s)
let spinning = !Q.has('nospin'), idleTimer: number | undefined;
function startSpin() {
  if (!spinning || map.getZoom() > 3.5 || document.hidden || nav.active()) return; // navigacijos metu (ir „skrisk“ lanko peržiūroje) – nesukam
  const c = map.getCenter(); c.lng -= 4;
  map.easeTo({ center: c, duration: 1500, easing: n => n });
}
map.on('moveend', () => { if (spinning) startSpin(); });
const stopSpin = () => { spinning = false; clearTimeout(idleTimer); if (!Q.has('nospin')) idleTimer = window.setTimeout(() => { spinning = true; startSpin(); }, 25000); };
for (const ev of ['pointerdown', 'wheel', 'touchstart']) map.getCanvasContainer().addEventListener(ev, stopSpin, { passive: true });
document.addEventListener('visibilitychange', () => { if (!document.hidden) { globe.setTime(new Date()); startSpin(); } });

// ---------------- Photorealistic 3D (neprivaloma) ----------------
if (PHOTOREAL_KEY) {
  const b = document.createElement('button'); b.className = 'fab sm glass'; b.textContent = '3D'; b.title = 'Photorealistic 3D';
  let on = false; b.onclick = async () => { on = !on; b.classList.toggle('on', on); await enablePhotoreal(map, on); };
  $('fabs').prepend(b);
}

// ---------------- WebGL konteksto praradimas ----------------
// Telefonas, perjungus programą ar užrakinus ekraną, gali atimti iš naršyklės GPU atmintį (webglcontextlost). Grąžinus
// MapLibre bando atkurti stilių pats, bet mūsų reljefo RTT, naktis, 3D modeliai ir žymekliai to neišgyvena – likdavo tik žvaigždės.
// Patikimiausia: kai puslapis vėl matomas, jis tyliai persikrauna (vieta išlieka adrese: #at=…, ?spot=…).
{
  let lost = false;
  const KEY = 'vm-ctx-reload';
  const recover = () => {
    if (!lost || document.hidden) return;
    // pradėtos pildyti įkėlimo formos neprarandam – perkraunam, kai ji uždaroma
    if (document.querySelector('#sheet.open form.add')) { setTimeout(recover, 1000); return; }
    let last = 0; try { last = +(sessionStorage.getItem(KEY) || 0); } catch { /* */ }
    if (Date.now() - last < 15000) { toast('3D graphics were reset by the browser – reload the page', 8000); lost = false; return; } // jokių ciklų
    try { sessionStorage.setItem(KEY, String(Date.now())); } catch { /* */ }
    location.reload();
  };
  map.on('webglcontextlost', () => { lost = true; spinning = false; });
  map.on('webglcontextrestored', recover);
  document.addEventListener('visibilitychange', recover);
}

// ---------------- PWA ----------------
if ('serviceWorker' in navigator && import.meta.env.PROD) addEventListener('load', () => navigator.serviceWorker.register('./sw.js').catch(() => {}));

// pradinis skirtukas (failo gale – visi kintamieji jau inicializuoti)
setTab(Q.get('view') === 'feed' ? 'feed' : 'map');

// ---------------- Sveikinimo puslapis (pirmas apsilankymas; vėl atveriamas paspaudus logo) ----------------
const enterFromWelcome = (a?: 'feed' | 'add' | { fly: [number, number] }) => {
  if (a === 'feed') setTab('feed');
  else if (a === 'add') { showMap(); $('b-add').click(); }
  else if (a && typeof a === 'object') { showMap(); flyToSpot(a.fly[0], a.fly[1], false); }
};
if (!EMBED && (!welcomeSeen() || Q.has('welcome'))) mountWelcome(enterFromWelcome);
$('brand').addEventListener('click', () => mountWelcome(enterFromWelcome));

// ---------------- Flutter programėlė (?embed=1): komandos iš programėlės ----------------
const CAMERA_CMDS = new Set(['deselect', 'view', 'fit', 'tilt']);
onCommand(function handle(c) {
  if (!mapReady && CAMERA_CMDS.has(c.cmd)) { globe.ready.then(() => handle(c)); return; }
  switch (c.cmd) {
    case 'open': showSpot(String(c.id), !!c.fly); break;
    case 'deselect': markers.select(null); embedPad = { bottom: 0, right: 0 }; resetPadding(); break;
    case 'fly': flyToSpot(+c.lon, +c.lat, false); break;
    case 'directions': nav.start({ lon: +c.lon, lat: +c.lat, title: String(c.title || ''), id: c.id ? String(c.id) : undefined }); break;
    case 'locate': $('b-locate').click(); break;
    case 'globe': $('b-globe').click(); break;
    case 'satellite': bSat.click(); break;
    case 'sheet': embedPad = { bottom: Math.max(0, +c.bottom || 0), right: Math.max(0, +c.right || 0) }; break;
    case 'view': map.flyTo({ center: [+c.lon, +c.lat], zoom: +c.zoom || 14, pitch: Math.min(map.getPitch(), 45), duration: 3000, essential: true,
      padding: c.pad ? { top: 0, left: 0, bottom: embedPad.bottom * 0.9, right: embedPad.right } : NO_PAD }); break;
    case 'fit': map.fitBounds(c.bbox, { padding: 60, maxZoom: 15, duration: 2500 }); break;
    case 'pins': setPins(Array.isArray(c.items) ? c.items : []); break;
    case 'tilt': map.easeTo({ pitch: Math.max(0, Math.min(70, +c.pitch || 0)), duration: 900 }); break;
    case 'photos': photosHidden = !c.show; showPhotos(); break;
    case 'refresh': storeP.then(async st => { markers.setSource(await st.mapSource()); photoCount = await st.count(); showCount(); post({ type: 'count', n: photoCount }); }); break;
  }
});
if (EMBED) {
  const cam = () => { const c = map.getCenter(); post({ type: 'camera', zoom: Math.round(map.getZoom() * 10) / 10, sat: globe.isSatellite(), lon: +c.lng.toFixed(5), lat: +c.lat.toFixed(5), pitch: Math.round(map.getPitch()) }); };
  map.on('moveend', e => { if (!(e as any).navFrame) cam(); }); map.on('load', cam); // navigacijos metu – kartą per sekundę
}

// Programėlės „akis“: nuotraukų žymekliai paslepiami, kad matytųsi švarus žemėlapis
let photosHidden = false;
function showPhotos() {
  for (const l of ['spot-clusters', 'spot-points', 'spot-local']) if (map.getLayer(l)) map.setLayoutProperty(l, 'visibility', photosHidden ? 'none' : 'visible');
}
map.on('styledata', () => { if (photosHidden) showPhotos(); });

// Programėlės asmeniniai taškai (Add Pin, Park Car, telefone pridėtos vietos): paprasti žymekliai su ženkliuku
const pinMarkers = new Map<string, maplibregl.Marker>();
function setPins(items: { id: string; lon: number; lat: number; icon?: string; label?: string; img?: string }[]) {
  const keep = new Set(items.map(p => String(p.id)));
  for (const [id, m] of pinMarkers) if (!keep.has(id)) { m.remove(); pinMarkers.delete(id); }
  for (const p of items) {
    const id = String(p.id); pinMarkers.get(id)?.remove();
    const el = document.createElement('button'); el.className = 'app-pin'; el.type = 'button';
    el.innerHTML = `${p.img ? `<i style="background-image:url('${esc(p.img)}')"></i>` : `<b>${esc(p.icon || '📌')}</b>`}${p.label ? `<span>${esc(p.label)}</span>` : ''}`;
    el.addEventListener('click', e => { e.stopPropagation(); post({ type: 'pin', id }); });
    pinMarkers.set(id, new maplibregl.Marker({ element: el, anchor: 'bottom', opacity: '1', opacityWhenCovered: '1' }).setLngLat([+p.lon, +p.lat]).addTo(map));
  }
}
