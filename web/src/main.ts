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
import { openSheet, closeSheet, sheetHeight, toast, esc } from './ui/sheet';
import { mountWelcome, welcomeSeen } from './pages/welcome';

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

// ---------------- Duomenys ----------------
const compact = new Intl.NumberFormat('en', { notation: 'compact', maximumFractionDigits: 1 });
let photoCount = 0;
const showCount = () => { $('count').textContent = compact.format(photoCount) + ' photos'; };

(async () => {
  const store = await storeP;
  if (store.mode === 'offline') { $('mode').hidden = false; $('mode').title = 'No server connected – your photos stay on this device'; }
  markers.setSource(await store.mapSource());
  const deep = Q.get('spot'); if (deep) showSpot(deep, true);
  photoCount = await store.count();
  showCount();
})().catch(e => toast('Could not load photos: ' + e.message));

globe.ready.then(() => { $('loader').classList.add('hide'); startSpin(); });
setTimeout(() => $('loader').classList.add('hide'), 8000); // niekada neužstrigti

// ---------------- Padding: skydelis paslenka centrą tik kol atidarytas ----------------
const NO_PAD = { top: 0, bottom: 0, left: 0, right: 0 };
function resetPadding() { const p = map.getPadding(); if (p.top || p.bottom || p.left || p.right) map.easeTo({ padding: NO_PAD, duration: 600 }); }
// toli nutolus gaublys visada centre (net jei skydelis dar atidarytas)
map.on('zoomend', () => { if (map.getZoom() < 4) resetPadding(); });

// ---------------- Nuotraukos peržiūra ----------------
const fmtTaken = (s: Spot) => { const d = new Date(s.taken_at!); const solar = new Date(d.getTime() + (s.lon / 15) * 3600e3); return d.toISOString().slice(0, 10) + ' ' + solar.toISOString().slice(11, 16); };
const fmtDate = (s: string) => { const d = new Date(s); return isNaN(+d) ? '' : d.toISOString().slice(0, 10); };
let flyWatch: (() => void) | null = null;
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
  flyWatch?.(); flyWatch = null;
  const pad = { bottom: detail ? sheetHeight() * 0.9 : 0, right: detail && innerWidth >= 760 ? 420 : 0, top: 0, left: 0 };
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

async function showSpot(id: string, fly = false, focusComments = false) {
  const store = await storeP;
  let s: Spot;
  try { s = await store.get(id); } catch { toast('Photo not found'); return; }
  markers.select({ n: s.n, thumb: s.thumb, color: s.color, lon: s.lon, lat: s.lat });
  history.replaceState(null, '', '?spot=' + encodeURIComponent(s.id) + location.hash);
  const ratio = s.width && s.height ? s.height / s.width : 0.66, c = catOf(s.category);
  const node = document.createElement('article'); node.className = 'spot';
  node.innerHTML = `
    <div class="photo" style="background-color:${esc(s.color)};background-image:url('${esc(s.thumb)}');aspect-ratio:${1 / Math.min(1.4, Math.max(0.5, ratio))}">
      <img alt="${esc(s.title)}" decoding="async" />
    </div>
    <div class="row-top"><span class="tag">${c.icon} ${c.label}</span>${s.approx ? '<span class="tag dim" title="The author hid the exact spot">≈ approx. location</span>' : ''}<span class="slot-vote"></span></div>
    <h2>${esc(s.title)}</h2>
    <p class="meta">${s.author ? '📷 ' + esc(s.author) + ' · ' : ''}${ago(s.created_at)}${s.approx ? '' : ` · ${s.lat.toFixed(4)}, ${s.lon.toFixed(4)}`}</p>
    ${s.description ? `<h3 class="sec">📜 Story & history</h3><p class="desc">${esc(s.description)}</p>` : ''}
    ${s.taken_at ? `<span class="chip phototime">🕐 ${fmtTaken(s)}</span>` : ''}
    <div class="actions">
      <button class="btn" data-a="fly">✈ Fly there</button>
      <button class="btn ghost" data-a="share">↗ Share</button>
      ${s.approx ? '' : `<a class="btn ghost" target="_blank" rel="noopener" href="https://www.google.com/maps/dir/?api=1&destination=${s.lat},${s.lon}">⌖ Directions</a>`}
      <button class="btn ghost" data-a="report" title="Report">⚑</button>
    </div>`;
  node.querySelector('.slot-vote')!.append(voteWidget(s, store));
  const cs = commentsSection(s, store); node.append(cs);
  const img = node.querySelector('img')!;
  img.onload = () => img.classList.add('in'); img.src = s.photo_m || s.photo;
  node.querySelector('[data-a=fly]')!.addEventListener('click', () => { showMap(); flyToSpot(s.lon, s.lat); });
  node.querySelector('[data-a=share]')!.addEventListener('click', () => shareSpot(s));
  node.querySelector('[data-a=report]')!.addEventListener('click', async () => {
    const reason = prompt('Why are you reporting this photo? (spam, wrong place, private property, inappropriate…)');
    if (reason) { await store.report(s.id, reason).catch(() => {}); toast('Thanks – a moderator will review it'); }
  });
  openSheet(node, () => { markers.select(null); history.replaceState(null, '', location.pathname + location.hash); resetPadding(); });
  if (focusComments) requestAnimationFrame(() => cs.scrollIntoView({ block: 'start', behavior: 'smooth' }));
  if (fly) requestAnimationFrame(() => flyToSpot(s.lon, s.lat));
}
markers.onClick((s: SpotLite) => showSpot(s.id, false));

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
  history.replaceState(null, '', (t === 'feed' ? '?view=feed' : location.pathname) + location.hash);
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
      meMarker = new maplibregl.Marker({ element: el }).setLngLat(ll).addTo(map);
    } else meMarker.setLngLat(ll);
    map.flyTo({ center: ll, zoom: Math.max(map.getZoom(), 15), pitch: 50, duration: 4000, essential: true });
  }, () => toast('Location unavailable – check the permission'), { enableHighAccuracy: true, timeout: 12000, maximumAge: 30000 });
});

// Lėtas sukimasis, kol niekas neliečia (sustoja palietus, grįžta po 25 s)
let spinning = !Q.has('nospin'), idleTimer: number | undefined;
function startSpin() {
  if (!spinning || map.getZoom() > 3.5 || document.hidden) return;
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
if (!welcomeSeen() || Q.has('welcome')) mountWelcome(enterFromWelcome);
$('brand').addEventListener('click', () => mountWelcome(enterFromWelcome));
