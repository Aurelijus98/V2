import 'maplibre-gl/dist/maplibre-gl.css';
import './style.css';
import maplibregl from 'maplibre-gl';
import { initStars } from './globe/stars';
import { createGlobe } from './globe/scene';
import { connectStore, type Spot, type SpotLite } from './spots/store';
import { createMarkers } from './spots/markers';
import { readGps, readTakenAt, preparePhoto } from './spots/image';
import { createLandmarks } from './three/landmarks';
import { PHOTOREAL_KEY, enablePhotoreal } from './three/photoreal';
import { openSheet, closeSheet, sheetHeight, toast, esc } from './ui/sheet';

const $ = <T extends HTMLElement = HTMLElement>(id: string) => document.getElementById(id) as T;
const Q = new URLSearchParams(location.search);
initStars($('stars') as HTMLCanvasElement);

const globe = createGlobe('map');
const { map } = globe;
if (Q.get('t')) globe.setTime(new Date(Q.get('t')!));
const markers = createMarkers(map);
const landmarks = createLandmarks(map);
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

async function showSpot(id: string, fly = false) {
  const store = await storeP;
  let s: Spot;
  try { s = await store.get(id); } catch { toast('Photo not found'); return; }
  markers.select(s.n);
  history.replaceState(null, '', '?spot=' + encodeURIComponent(s.id) + location.hash);
  const ratio = s.width && s.height ? s.height / s.width : 0.66;
  const node = document.createElement('article'); node.className = 'spot';
  node.innerHTML = `
    <div class="photo" style="background-color:${esc(s.color)};background-image:url('${esc(s.thumb)}');aspect-ratio:${1 / Math.min(1.4, Math.max(0.5, ratio))}">
      <img alt="${esc(s.title)}" decoding="async" />
    </div>
    <h2>${esc(s.title)}</h2>
    <p class="meta">${s.author ? '📷 ' + esc(s.author) + ' · ' : ''}${fmtDate(s.created_at)} · ${s.lat.toFixed(4)}, ${s.lon.toFixed(4)}</p>
    ${s.description ? `<p class="desc">${esc(s.description)}</p>` : ''}
    ${s.taken_at ? `<button class="chip phototime" data-a="time">🕐 See the light as when taken · ${fmtTaken(s)}</button>` : ''}
    <div class="actions">
      <button class="btn" data-a="fly">✈ Fly there</button>
      <button class="btn ghost" data-a="share">↗ Share</button>
      <a class="btn ghost" target="_blank" rel="noopener" href="https://www.google.com/maps/dir/?api=1&destination=${s.lat},${s.lon}">⌖ Directions</a>
    </div>`;
  const img = node.querySelector('img')!;
  img.onload = () => img.classList.add('in'); img.src = s.photo;
  node.querySelector('[data-a=fly]')!.addEventListener('click', () => flyToSpot(s.lon, s.lat));
  node.querySelector('[data-a=time]')?.addEventListener('click', () => { live = false; globe.setTime(new Date(s.taken_at!)); flyToSpot(s.lon, s.lat); toast('Time set to when the photo was taken'); });
  setPhotoTick(s.taken_at ? new Date(s.taken_at) : null);
  node.querySelector('[data-a=share]')!.addEventListener('click', async () => {
    const url = location.origin + location.pathname + '?spot=' + encodeURIComponent(s.id);
    try { if (navigator.share) await navigator.share({ title: s.title, url }); else { await navigator.clipboard.writeText(url); toast('Link copied'); } } catch { /* atšaukta */ }
  });
  openSheet(node, () => { setPhotoTick(null); markers.select(null); history.replaceState(null, '', location.pathname + location.hash); resetPadding(); });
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
    <label>Story <span class="muted">(optional)</span><textarea name="description" maxlength="2000" rows="3" placeholder="What makes this place special?"></textarea></label>
    <label>Your name <span class="muted">(optional)</span><input name="author" maxlength="60" autocomplete="nickname" value="${esc(localStorage.getItem('terra:author') || '')}" /></label>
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
    localStorage.setItem('terra:author', String(fd.get('author') || ''));
    try {
      const store = await storeP;
      const s = await store.create({ title: String(fd.get('title')), description: String(fd.get('description') || ''),
        author: String(fd.get('author') || ''), lat: loc.lat, lon: loc.lon, taken_at: takenAt, ...prep });
      placeMarker?.remove(); placeMarker = null;
      markers.add({ n: s.n, id: s.id, title: s.title, thumb: s.thumb, color: s.color }, s.lon, s.lat);
      $('count').textContent = (parseInt($('count').textContent || '0') + 1) + ' photos';
      toast(store.mode === 'demo' ? 'Saved on this device (demo mode)' : 'Published! 🎉');
      showSpot(s.id);
    } catch (e: any) { toast(e.message || 'Upload failed'); btn.disabled = false; btn.textContent = 'Publish to the globe'; }
  });
  openSheet(form, cleanup);
  if (!pos) toast('No GPS in this photo – set the location on the globe');
});

// ---------------- Laikas (diena/naktis) ----------------
const slider = $('t-slider') as HTMLInputElement;
let playing = false, last = 0, live = !Q.get('t');
// nuotraukos laiko žymė ant laiko juostos
const tick = document.createElement('i'); tick.className = 'photo-tick'; tick.hidden = true; slider.parentElement!.insertBefore(tick, slider.nextSibling);
function setPhotoTick(d: Date | null) {
  if (!d) { tick.hidden = true; return; }
  const m = d.getUTCHours() * 60 + d.getUTCMinutes();
  tick.hidden = false; tick.style.left = `calc(${slider.offsetLeft}px + ${(m / 1439) * slider.offsetWidth}px)`;
  tick.title = 'Photo taken ' + d.toISOString().slice(11, 16) + ' UTC';
}
globe.onTime((d, alt, light) => {
  landmarks.setLight(light);
  const m = d.getUTCHours() * 60 + d.getUTCMinutes();
  if (document.activeElement !== slider) slider.value = String(m);
  const c = map.getCenter(), solar = new Date(d.getTime() + (c.lng / 15) * 3600e3);
  $('t-label').textContent = solar.toISOString().slice(11, 16) + (alt > 0 ? ' ☀' : ' ☾');
});
slider.addEventListener('input', () => { live = false; const d = new Date(globe.getTime()); d.setUTCHours(0, +slider.value, 0, 0); globe.setTime(d); });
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
