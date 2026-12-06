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
initStars($('stars') as HTMLCanvasElement);

const globe = createGlobe('map');
const { map } = globe;
if (Q.get('t')) globe.setTime(new Date(Q.get('t')!));
const markers = createMarkers(map);
const landmarks = createLandmarks(map);
const shadows = createShadows(map);
(window as any).__terra = { map, globe, landmarks }; // derinimui konsolėje
const storeP = connectStore();

// ---------------- Duomenys ----------------
(async () => {
  const store = await storeP;
  if (store.mode === 'demo') { $('mode').hidden = false; $('mode').title = 'No server connected – your photos stay on this device'; }
  const fc = await store.list();
  markers.setData(fc);
  $('count').textContent = fc.features.length + ' photos';
  const deep = Q.get('spot'); if (deep) showSpot(deep, true);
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
function flyToSpot(lon: number, lat: number, detail = true) {
  const z = Math.max(map.getZoom(), 14.5);
  map.flyTo({ center: [lon, lat], zoom: z, pitch: 55, bearing: map.getBearing(), essential: true,
    padding: { bottom: detail ? sheetHeight() * 0.9 : 0, right: detail && innerWidth >= 760 ? 420 : 0, top: 0, left: 0 },
    duration: Math.min(6000, 1500 + map.getCenter().distanceTo(new maplibregl.LngLat(lon, lat)) / 2500) });
}

async function showSpot(id: string, fly = false, focusComments = false) {
  const store = await storeP;
  let s: Spot;
  try { s = await store.get(id); } catch { toast('Photo not found'); return; }
  markers.select(s.n);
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
    ${s.taken_at ? `<button class="chip phototime" data-a="time">🕐 See the light as when taken · ${fmtTaken(s)}</button>` : ''}
    <div class="actions">
      <button class="btn" data-a="fly">✈ Fly there</button>
      <button class="btn ghost" data-a="share">↗ Share</button>
      ${s.approx ? '' : `<a class="btn ghost" target="_blank" rel="noopener" href="https://www.google.com/maps/dir/?api=1&destination=${s.lat},${s.lon}">⌖ Directions</a>`}
      <button class="btn ghost" data-a="report" title="Report">⚑</button>
    </div>`;
  node.querySelector('.slot-vote')!.append(voteWidget(s, store));
  const cs = commentsSection(s, store); node.append(cs);
  const img = node.querySelector('img')!;
  img.onload = () => img.classList.add('in'); img.src = s.photo;
  node.querySelector('[data-a=fly]')!.addEventListener('click', () => { showMap(); flyToSpot(s.lon, s.lat); });
  node.querySelector('[data-a=time]')?.addEventListener('click', () => { showMap(); live = false; globe.setTime(new Date(s.taken_at!)); flyToSpot(s.lon, s.lat); toast('Time set to when the photo was taken'); });
  node.querySelector('[data-a=share]')!.addEventListener('click', () => shareSpot(s));
  node.querySelector('[data-a=report]')!.addEventListener('click', async () => {
    const reason = prompt('Why are you reporting this photo? (spam, wrong place, private property, inappropriate…)');
    if (reason) { await store.report(s.id, reason).catch(() => {}); toast('Thanks – a moderator will review it'); }
  });
  setPhotoTick(s.taken_at ? new Date(s.taken_at) : null);
  openSheet(node, () => { setPhotoTick(null); markers.select(null); history.replaceState(null, '', location.pathname + location.hash); resetPadding(); });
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
      $('count').textContent = (parseInt($('count').textContent || '0') + 1) + ' photos';
      toast(store.mode === 'demo' ? 'Saved on this device (demo mode)' : 'Published! 🎉');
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

// ---------------- Laikas (diena/naktis) ----------------
const slider = $('t-slider') as HTMLInputElement;
let playing = false, last = 0, live = !Q.get('t');
// nuotraukos laiko žymė ant laiko juostos
const tick = document.createElement('i'); tick.className = 'photo-tick'; tick.hidden = true; slider.parentElement!.insertBefore(tick, slider.nextSibling);
// Laiko juosta ir etiketė – TA PATI zona: vietinis Saulės laikas žemėlapio centre (00:00 kairėje, 23:59 dešinėje)
// Tikrasis vietos laikas (laiko zona pagal žemėlapio centrą, tz-lookup kraunamas tingiai); kol neįkelta – Saulės laikas
let tzLookup: ((lat: number, lon: number) => string) | null = null, tzKey = '', tzName = '';
import('tz-lookup').then(mod => { tzLookup = (mod as any).default ?? mod; globe.setTime(globe.getTime()); }).catch(() => {});
function offMin(d: Date = globe.getTime()) {
  const c = map.getCenter();
  if (!tzLookup) return Math.round(c.lng * 4);
  const k = c.lat.toFixed(1) + ',' + c.lng.toFixed(1);
  if (k !== tzKey) { tzKey = k; try { tzName = tzLookup(c.lat, c.lng); } catch { tzName = ''; } }
  if (!tzName) return Math.round(c.lng * 4);
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-US', { timeZone: tzName, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' })
    .formatToParts(d).map(x => [x.type, x.value]));
  return Math.round((Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute) - (d.getTime() - d.getUTCSeconds() * 1000 - d.getUTCMilliseconds())) / 60000);
}
const localMin = (d: Date) => (((d.getUTCHours() * 60 + d.getUTCMinutes() + offMin(d)) % 1440) + 1440) % 1440;
let tickDate: Date | null = null;
function setPhotoTick(d: Date | null) {
  tickDate = d;
  if (!d) { tick.hidden = true; return; }
  const m = localMin(d);
  tick.hidden = false; tick.style.left = `calc(${slider.offsetLeft}px + ${(m / 1439) * slider.offsetWidth}px)`;
  tick.title = 'Photo taken (local time)';
}
globe.onTime((d, alt, light) => {
  landmarks.setLight(light);
  shadows.setSun(light);
  const m = localMin(d);
  if (document.activeElement !== slider) slider.value = String(m);
  // ☀ kol Saulės centras virš horizonto (aukštis > 0°), tada ☾
  $('t-label').textContent = String(Math.floor(m / 60)).padStart(2, '0') + ':' + String(m % 60).padStart(2, '0') + (alt > 0 ? ' ☀' : ' ☾');
  $('t-label').title = tzName ? 'Local time · ' + tzName : 'Local solar time';
  if (tickDate) setPhotoTick(tickDate);
});
slider.addEventListener('input', () => {
  live = false;
  // pasirinktas vietinis laikas → UTC tą pačią vietinę dieną
  const cur = globe.getTime(), curLocal = localMin(cur), delta = +slider.value - curLocal;
  globe.setTime(new Date(cur.getTime() + delta * 60000 - cur.getUTCSeconds() * 1000));
});
$('t-now').addEventListener('click', () => { live = true; globe.setTime(new Date()); });
$('t-play').addEventListener('click', () => { playing = !playing; live = false; $('t-play').textContent = playing ? '❚❚' : '▶'; last = 0; if (playing) requestAnimationFrame(step); });
function step(t: number) {
  if (!playing) return;
  if (last) globe.setTime(new Date(globe.getTime().getTime() + (t - last) * 3600)); // 1 val./s
  last = t; requestAnimationFrame(step);
}
setInterval(() => { if (!playing && live) globe.setTime(new Date()); }, 60000);

// ---------------- Navigacija ----------------
$('b-globe').addEventListener('click', () => { closeSheet(); map.flyTo({ center: [map.getCenter().lng, 20], zoom: innerWidth < 640 ? 1.1 : 1.9, pitch: 0, bearing: 0, padding: NO_PAD, duration: 3500 }); });
$('b-locate').addEventListener('click', () => navigator.geolocation?.getCurrentPosition(
  p => map.flyTo({ center: [p.coords.longitude, p.coords.latitude], zoom: 13, pitch: 45, duration: 4000 }),
  () => toast('Location unavailable'), { enableHighAccuracy: false, timeout: 8000 }));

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
document.addEventListener('visibilitychange', () => { if (!document.hidden) startSpin(); });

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
