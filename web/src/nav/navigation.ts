// Navigacija programoje – be Google. Maršrutas piešiamas mūsų 3D žemėlapyje, kamera seka telefoną (GPS), viršuje – kitas posūkis,
// nurodymai balsu, nuklydus maršrutas perskaičiuojamas, atvykus – pranešimas. Maršrutai: atvirasis Valhalla (route.ts).
// Su serveriu GPS taškai keliauja į mūsų Traccar, o „Share live location“ duoda nuorodą, kuria draugas mato tave gyvai.
// Transportas: pėsčiomis / dviračiu / automobiliu, motociklu, mopedu, kemperiu, sunkvežimiu (matmenys, svoris, ko vengti).
// Važiuojant – greičio ribos ženklas (OSM), tavo transporto „lubos“ (pvz. sunkvežimio 90 km/h), įspėjimas kertant sieną.
// Jei kelio nėra (kitas žemynas, sala, per toli pėsčiomis) – paaiškinimas, tiesi linija/lėktuvo lankas ir „Fly there“.
import maplibregl from 'maplibre-gl';
import type { Globe } from '../globe/scene';
import type { GpsApi } from '../spots/store';
import { getRoute, getLimits, explain, greatCircle, countryName, compass, snap, dist, bearing, fmtDist, fmtTime, arrowFor, flag, vehicleOf, defaultProfile, vehicleCap,
  VEHICLES, BIKES, VIGNETTE, RouteError, type Route, type Mode, type LngLat, type Profile, type VehicleKind, type BikeType, type Limit, type Lane } from './route';
import { createVehicle } from './vehicle';
import { limitFor, type LimitInfo } from './limits';

export interface NavDest { lon: number; lat: number; title: string; id?: string }
export interface NavDeps {
  globe: Globe;
  server: () => boolean;
  gps: () => Promise<GpsApi | null>;
  toast(msg: string, ms?: number): void;
  onArrive?(d: NavDest): void;
  onFly?(d: NavDest): void;
  /** Būsenos pokytis (Flutter programėlė slepia savo juostas navigacijos metu). */
  onState?(s: string): void;
}
export interface Navigation { start(d: NavDest): void; stop(): void; active(): boolean }

type State = 'idle' | 'locating' | 'preview' | 'nav' | 'arrived';
const PREFS = 'vm-route-prefs';
function loadProfile(): Profile {
  const d = defaultProfile();
  try {
    const j = JSON.parse(localStorage.getItem(PREFS) || 'null');
    if (j && VEHICLES[j.vehicle?.kind as VehicleKind]) return { ...d, ...j, mode: 'pedestrian', vehicle: { ...vehicleOf(j.vehicle.kind), ...j.vehicle }, avoid: { ...d.avoid, ...j.avoid }, bike: BIKES[j.bike as BikeType] ? j.bike : d.bike };
  } catch { /* */ }
  return d;
}
const num = (v: string, lo: number, hi: number, dflt: number) => { const n = parseFloat(v.replace(',', '.')); return Number.isFinite(n) ? Math.min(hi, Math.max(lo, n)) : dflt; };
const esc = (s: string) => s.replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!));
const svg = (d: string, extra = '') => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" ${extra}>${d}</svg>`;
function maneuverIcon(type: number) {
  const a = arrowFor(type);
  if (a.kind === 'flag') return svg('<path d="M6 21V4h11l-2 4 2 4H6"/>');
  if (a.kind === 'uturn') return svg('<path d="M15 20V10a4 4 0 0 0-8 0v4"/><path d="m4 11 3 3 3-3"/>', type === 12 ? 'style="transform:scaleX(-1)"' : '');
  if (a.kind === 'ferry') return svg('<path d="M3 17c2 1.5 4 1.5 6 0 2 1.5 4 1.5 6 0 2 1.5 4 1.5 6 0"/><path d="M5 14 4 10h16l-1 4M8 10V6h8v4M12 6V3"/>');
  if (a.kind === 'round') return svg('<circle cx="12" cy="9" r="4"/><path d="M12 13v8M16 9h5M18.5 6.5 21 9l-2.5 2.5"/>');
  if (Math.abs(a.rot) === 90) return svg('<path d="M7 21v-7a4 4 0 0 1 4-4h9"/><path d="m16 6 4 4-4 4"/>', a.rot < 0 ? 'style="transform:scaleX(-1)"' : '');
  return svg('<path d="M12 21V4"/><path d="m5.5 10.5 6.5-6.5 6.5 6.5"/>', a.rot ? `style="transform:rotate(${a.rot}deg)"` : '');
}
// Juostos: kiekvienai – viena rodyklė; aktyvi (geriausia) balta, tinkama – pusiau, kitos – blankios
const LANE_ROT: [number, number][] = [[2, 0], [16, -45], [8, -90], [4, -135], [32, 45], [64, 90], [128, 135], [256, 180], [1, 0]];
function lanesHtml(lanes: Lane[]) {
  return `<div class="nt-lanes">${lanes.map(l => {
    const pick = l.active || l.valid || l.dirs || 1, rot = LANE_ROT.find(([b]) => pick & b)?.[1] ?? 0;
    return `<i class="${l.active ? 'on' : l.valid ? 'ok' : ''}">${svg('<path d="M12 21V5"/><path d="m6.5 10.5 5.5-5.5 5.5 5.5"/>', `style="transform:rotate(${rot}deg)"`)}</i>`;
  }).join('')}</div>`;
}
// Sekimo kamera važiuojant pagal greitį (km/h): greitkelyje – toliau ir stačiau, mieste – arčiau
const ZOOM: [number, number][] = [[0, 18.9], [30, 18.6], [50, 18.2], [70, 17.6], [90, 17], [110, 16.5], [130, 16.1]]; // arti – kad transportas būtų beveik tikro dydžio
const PITCH: [number, number][] = [[0, 54], [50, 58], [90, 62], [130, 65]];
const TOP: [number, number][] = [[0, 0.4], [50, 0.44], [90, 0.49], [130, 0.53]]; // dalis ekrano aukščio virš transporto (žiūrim toliau į priekį)
const table = (t: [number, number][], x: number) => {
  if (x <= t[0][0]) return t[0][1];
  for (let i = 1; i < t.length; i++) if (x <= t[i][0]) { const [a, va] = t[i - 1], [b, vb] = t[i]; return va + (vb - va) * (x - a) / (b - a); }
  return t[t.length - 1][1];
};
const angLerp = (a: number, b: number, k: number) => a + ((((b - a) % 360) + 540) % 360 - 180) * k;
const lerp = (a: number, b: number, k: number) => a + (b - a) * k;
/** Taškas `m` metrų kryptimi `brg` nuo `p` (mažiems atstumams pakanka plokščio artinio). */
const offset = (p: LngLat, brg: number, m: number): LngLat => {
  const r = brg * Math.PI / 180, dy = m * Math.cos(r) / 111320, dx = m * Math.sin(r) / (111320 * Math.cos(p[1] * Math.PI / 180));
  return [p[0] + dx, p[1] + dy];
};
type Cam = { center: LngLat; zoom: number; bearing: number; pitch: number; top: number; bottom: number };
const clock = (sec: number) => new Date(Date.now() + sec * 1000).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });

export function createNavigation(d: NavDeps): Navigation {
  const { map } = d.globe;
  let state: State = 'idle', dest: NavDest | null = null, route: Route | null = null, err = '';
  let prof = loadProfile(), mode: Mode = prof.mode, options = false;
  let fail: (ReturnType<typeof explain> & { far: number }) | null = null; // kelio nėra – rodom tiesią liniją
  let limits: Limit[] = [], limitsTo = 0, limitsBusy = false, crossed = 0;
  let pos: LngLat | null = null, acc = 999, speed = 0, gpsHeading: number | null = null, watchId = -1;
  let follow = true, lastIdx = 0, along = 0, offCount = 0, lastReroute = 0, spoken = -1, abort: AbortController | null = null;
  let voice = (() => { try { return localStorage.getItem('vm-voice') !== '0'; } catch { return true; } })();
  let wake: any = null, gps: GpsApi | null = null, share: { token: string; url: string } | null = null;
  let lastReport = 0, lastReportPos: LngLat | null = null, lastLine = 0, gotFix = false, modeChosen = false;
  let fixTime = 0, brakeOn = 0;

  // ---------- DOM ----------
  const top = Object.assign(document.createElement('div'), { id: 'nav-top', hidden: true });
  const panel = Object.assign(document.createElement('div'), { id: 'nav-panel', hidden: true });
  const recenter = Object.assign(document.createElement('button'), { id: 'nav-recenter', hidden: true, textContent: '◎  Re-center' });
  const speedo = Object.assign(document.createElement('div'), { id: 'nav-speed', hidden: true });
  const notice = Object.assign(document.createElement('div'), { id: 'nav-notice', hidden: true });
  document.body.append(top, panel, recenter, speedo, notice);
  const saveProfile = () => { try { localStorage.setItem(PREFS, JSON.stringify({ vehicle: prof.vehicle, bike: prof.bike, avoid: prof.avoid })); } catch { /* */ } };
  const puckEl = document.createElement('div'); puckEl.className = 'nav-me'; puckEl.innerHTML = '<i class="cone"></i><i class="dot"></i>';
  // opacityWhenCovered: savo vietos niekada neblukinam (MapLibre „uždengtumą“ skaičiuoja pagal reljefo gylio buferį, kuris pas mus gali būti pasenęs)
  const puck = new maplibregl.Marker({ element: puckEl, rotationAlignment: 'map', pitchAlignment: 'map', opacity: '1', opacityWhenCovered: '1' });

  // ---------- žemėlapio sluoksniai ----------
  const SRC = 'nav-route';
  const empty = { type: 'FeatureCollection', features: [] } as any;
  function ensureLayers() {
    if (map.getSource(SRC)) return;
    map.addSource(SRC, { type: 'geojson', data: empty });
    const before = map.getStyle().layers.find(l => l.type === 'symbol')?.id;
    const line = ['all', ['==', ['geometry-type'], 'LineString'], ['!=', ['get', 'k'], 'direct']] as any;
    map.addLayer({ id: 'nav-casing', type: 'line', source: SRC, filter: line, layout: { 'line-cap': 'round', 'line-join': 'round' },
      paint: { 'line-color': '#0b2a63', 'line-width': ['interpolate', ['exponential', 1.6], ['zoom'], 8, 4, 13, 8, 16, 13, 19, 30] } }, before);
    map.addLayer({ id: 'nav-line', type: 'line', source: SRC, filter: line, layout: { 'line-cap': 'round', 'line-join': 'round' },
      paint: { 'line-color': '#3b8cff', 'line-width': ['interpolate', ['exponential', 1.6], ['zoom'], 8, 2.5, 13, 5, 16, 8.5, 19, 21] } }, before);
    // kelio nėra: tiesi linija / lėktuvo lankas – brūkšninė, šilta spalva
    map.addLayer({ id: 'nav-direct', type: 'line', source: SRC, filter: ['==', ['get', 'k'], 'direct'] as any, layout: { 'line-cap': 'round', 'line-join': 'round' },
      paint: { 'line-color': '#ffb454', 'line-width': ['interpolate', ['linear'], ['zoom'], 2, 2.5, 12, 4, 18, 7], 'line-dasharray': [2, 1.6] } }, before);
    map.addLayer({ id: 'nav-end', type: 'circle', source: SRC, filter: ['==', ['geometry-type'], 'Point'] as any,
      paint: { 'circle-radius': 7, 'circle-color': '#ffffff', 'circle-stroke-color': '#0b2a63', 'circle-stroke-width': 3.5, 'circle-pitch-alignment': 'map' } });
    d.globe.addRttSource(SRC);
  }
  function styleForMode() {
    if (!map.getLayer('nav-line')) return;
    const walk = mode === 'pedestrian';
    // pėsčiomis – taškinė linija (kaip Apple/Google), kitaip – ištisinė su kraštu
    map.setPaintProperty('nav-line', 'line-dasharray', walk ? [0.01, 2] : [1, 0]);
    map.setPaintProperty('nav-casing', 'line-opacity', walk ? 0 : 1);
    map.setPaintProperty('nav-line', 'line-width', walk
      ? ['interpolate', ['exponential', 1.6], ['zoom'], 8, 4, 13, 7, 16, 11, 19, 26]
      : ['interpolate', ['exponential', 1.6], ['zoom'], 8, 2.5, 13, 5, 16, 8.5, 19, 21]);
  }
  function drawDirect() {
    if (!pos || !dest) return;
    const arc = greatCircle(pos, [dest.lon, dest.lat], fail && fail.far > 50e3 ? 160 : 24);
    (map.getSource(SRC) as any)?.setData({ type: 'FeatureCollection', features: [
      { type: 'Feature', properties: { k: 'direct' }, geometry: { type: 'LineString', coordinates: arc } },
      { type: 'Feature', properties: {}, geometry: { type: 'Point', coordinates: arc[arc.length - 1] } }] });
    return arc;
  }
  function fitDirect(arc: LngLat[]) {
    map.setPadding({ top: 0, bottom: 0, left: 0, right: 0 });
    const ph = panel.getBoundingClientRect().height || 260, far = fail?.far ?? 0;
    if (far > 1500e3) { // per pusę gaublio – rodom visą lanką iš toli (fitBounds gaublyje per dideliems atstumams netinka)
      // gaublio spindulys ekrane = 512·2^z / (2π·cos φ) (MapLibre globe); lanko styga = 2R·sin(θ/2) turi tilpti į laisvą plotą
      const mid = arc[Math.floor(arc.length / 2)], th = Math.min(far / 6371008.8, 2.6);
      const W = Math.min(innerWidth, innerHeight - ph - 70) * 0.82, Rpx = W / (2 * Math.sin(th / 2));
      const z = Math.log2(Rpx * 2 * Math.PI * Math.cos(Math.min(80, Math.abs(mid[1])) * Math.PI / 180) / 512);
      map.easeTo({ center: [((mid[0] + 540) % 360) - 180, mid[1]], zoom: Math.max(0, Math.min(5, z)), pitch: 0, bearing: 0,
        padding: { top: 50, bottom: ph + 20, left: 0, right: 0 }, duration: 1600 });
      return;
    }
    const b = new maplibregl.LngLatBounds(arc[0], arc[0]); for (const c of arc) b.extend(c);
    map.fitBounds(b, { padding: { top: 90, bottom: ph + 40, left: 50, right: 50 }, pitch: 0, bearing: 0, maxZoom: 16, duration: 1200 });
  }
  function drawRoute(force = false) {
    if (!route) { if (!fail) (map.getSource(SRC) as any)?.setData(empty); return; }
    const now = performance.now();
    if (!force && now - lastLine < 4000) return; // GeoJSON perpjaustymas + reljefo RTT – ne dažniau nei kas 4 s
    lastLine = now;
    const sn = pos ? snap(route, pos, lastIdx) : null;
    const rest = state === 'nav' && along > 0 && sn ? [sn.pt, ...route.coords.slice(lastIdx + 1)] : route.coords;
    // stoviu toliau nuo kelio (namie, aikštelėje) – punktyras nuo manęs iki maršruto, kad būtų aišku, kur eiti
    const link = pos && sn && sn.off > 15 && sn.off < 3000 ? [{ type: 'Feature', properties: { k: 'direct' }, geometry: { type: 'LineString', coordinates: [pos, sn.pt] } }] : [];
    (map.getSource(SRC) as any)?.setData({ type: 'FeatureCollection', features: [
      ...link,
      { type: 'Feature', properties: {}, geometry: { type: 'LineString', coordinates: rest.length > 1 ? rest : route.coords.slice(-2) } },
      { type: 'Feature', properties: {}, geometry: { type: 'Point', coordinates: route.coords[route.coords.length - 1] } }] });
  }
  function fitRoute() {
    if (!route) return;
    const b = new maplibregl.LngLatBounds(route.coords[0], route.coords[0]);
    for (const c of route.coords) b.extend(c);
    const ph = panel.getBoundingClientRect().height || 220;
    map.setPadding({ top: 0, bottom: 0, left: 0, right: 0 }); // kortelės paslinktas centras kitaip prisidėtų prie fitBounds atitraukimo
    map.fitBounds(b, { padding: { top: 90, bottom: ph + 40, left: 40, right: 40 }, pitch: 30, bearing: 0, maxZoom: 17, duration: 1200 });
  }

  // ---------- UI ----------
  let lastState = '';
  function render() {
    if (state !== lastState) { lastState = state; d.onState?.(state); }
    document.body.classList.toggle('nav-on', state !== 'idle');
    document.body.classList.toggle('nav-driving', state === 'nav');
    top.hidden = state !== 'nav';
    panel.hidden = state === 'idle';
    recenter.hidden = !(state === 'nav' && !follow);
    if (state !== 'nav') { speedo.hidden = true; notice.hidden = true; }
    if (state === 'idle') return;
    const total = route ? route.cum[route.cum.length - 1] : 0, left = Math.max(0, total - along);
    const secLeft = route ? route.time * (total ? left / total : 0) : 0;
    const shareBtn = gps ? `<button class="np-btn${share ? ' live' : ''}" data-a="share">${share ? '● Sharing live' : '📡 Share live location'}</button>` : '';
    if (state === 'arrived') {
      panel.innerHTML = `<div class="np-arrived"><span>🎉</span><div><b>You've arrived</b><small>${esc(dest!.title)}</small></div></div>
        <button class="btn wide" data-a="done">Done</button>`;
      return;
    }
    if (state === 'nav') {
      panel.innerHTML = `<div class="np-sum"><div><b>${fmtTime(secLeft)}</b><small>${fmtDist(left)} · arrive ${clock(secLeft)}</small></div>
        <button class="np-ico" data-a="voice" aria-label="Voice guidance">${voice ? '🔊' : '🔇'}</button>
        <button class="np-end" data-a="end">End</button></div>${shareBtn ? `<div class="np-row">${shareBtn}</div>` : ''}`;
      panelH = panel.getBoundingClientRect().height || 120;
      renderTop();
      return;
    }
    // locating / preview
    const v = VEHICLES[prof.vehicle.kind];
    const modes = [{ id: 'pedestrian' as Mode, icon: '🚶', label: 'Walk' }, { id: 'bicycle' as Mode, icon: '🚲', label: prof.bike === 'ebike' ? 'E-bike' : 'Bike' }, { id: 'auto' as Mode, icon: v.icon, label: v.label }];
    const head = `<div class="np-head"><div><small>Directions to</small><b>${esc(dest!.title)}</b></div><button class="np-x" data-a="end" aria-label="Close">✕</button></div>
      <div class="np-modes">${modes.map(m => `<button data-mode="${m.id}" class="${m.id === mode ? 'on' : ''}"><span>${m.icon}</span>${m.label}</button>`).join('')}</div>`;
    if (options) {
      const a = document.activeElement as HTMLElement | null;
      if (a?.tagName === 'INPUT' && panel.contains(a) && panel.querySelector('.np-opts')) return; // neperpiešiam, kol žmogus veda skaičių
      panel.innerHTML = head + optionsHtml(); return;
    }
    let sum: string;
    if (fail) {
      sum = `<div class="np-fail"><b>${esc(fail.title)}</b><p>${esc(fail.text)}</p>${fail.direct ? `<small>${directHint()}</small>` : ''}</div>`;
    } else if (err) sum = `<div class="np-err">${esc(err)}</div>`;
    else if (state === 'locating' || !route) sum = `<div class="np-wait"><i class="spin"></i>${gotFix || state !== 'locating' ? 'Finding the best route…' : 'Finding your location…'}</div>`;
    else sum = `<div class="np-sum"><div><b>${fmtTime(route.time)}</b><small>${fmtDist(route.dist)} · arrive ${clock(route.time)}</small></div>
        <button class="np-opt" data-a="options" aria-label="Route options">${svg('<path d="M4 7h10M18 7h2M4 17h4M12 17h8"/><circle cx="16" cy="7" r="2"/><circle cx="10" cy="17" r="2"/>')}</button></div>${chips(route)}`;
    const actions = fail
      ? `<div class="np-row split">${fail.offerDrive ? `<button class="np-btn" data-a="drive">${v.icon} Try ${v.label.toLowerCase()}</button>` : ''}<button class="btn wide" data-a="fly">✈ Fly there</button></div>`
      : `<div class="np-row"><button class="btn wide" data-a="go" ${route && !err ? '' : 'disabled'}>Start</button></div>`;
    panel.innerHTML = head + sum + actions + (shareBtn && route && !fail ? `<div class="np-row">${shareBtn}</div>` : '');
  }
  // tiesi linija: lėktuvu (~800 km/h + 40 min) arba kryptis pėsčiam („1.2 km to the northwest“)
  function directHint() {
    if (!fail || !pos || !dest) return '';
    const far = dist(pos, [dest.lon, dest.lat]);
    return far > 300e3 ? `✈ About ${fmtTime(far / 222 + 2400)} by plane` : `${fmtDist(far)} in a straight line, to the ${compass(bearing(pos, [dest.lon, dest.lat]))}`;
  }
  // Ką maršrutas apima: mokami keliai, keltas, greitkeliai, sienos (vinjetė), laiko apribojimai, transporto matmenys
  function chips(r: Route) {
    const c: string[] = [];
    if (r.crossings.length) {
      const seq = [r.crossings[0].from, ...r.crossings.map(x => x.to)].map(a => flag(a.code)), shown = seq.length > 5 ? [...seq.slice(0, 2), '…', ...seq.slice(-2)] : seq;
      c.push(`<span class="chip">${shown.join(' → ')} ${r.crossings.length === 1 ? 'Border crossing' : r.crossings.length + ' borders'}</span>`);
    }
    if (r.ferry) c.push('<span class="chip warn">⛴ Ferry – check times</span>');
    if (r.tolls) c.push('<span class="chip">💰 Tolls</span>');
    const light = r.mode === 'auto' && (prof.vehicle.kind !== 'truck') && prof.vehicle.weight <= 3.5;
    const vig = light && r.highways ? r.admins.filter(a => VIGNETTE.has(a.code)) : [];
    if (vig.length) c.push(`<span class="chip warn">🎫 Vignette: ${vig.map(a => esc(countryName(a))).join(', ')}</span>`);
    else if (r.highways && r.mode === 'auto') c.push('<span class="chip">🛣 Motorways</span>');
    if (r.restricted) c.push('<span class="chip">⏱ Time-restricted roads</span>');
    if (r.mode !== 'auto' && r.time > 9 * 3600) c.push(`<span class="chip">🗓 About ${Math.max(2, Math.round(r.time / (6 * 3600)))} days at 6 h a day</span>`);
    if (r.stages > 1) c.push(`<span class="chip dim">Planned in ${r.stages} stages</span>`);
    if (r.mode === 'auto' && VEHICLES[prof.vehicle.kind].dims) { const x = prof.vehicle; c.push(`<span class="chip ok">✓ Fits ${x.height} m · ${x.weight} t · ${x.length} m${x.hazmat ? ' · hazmat' : ''}</span>`); }
    const avoided = [prof.avoid.tolls && 'tolls', prof.avoid.highways && 'motorways', prof.avoid.ferries && 'ferries', prof.avoid.unpaved && r.mode === 'auto' && 'unpaved'].filter(Boolean);
    if (avoided.length) c.push(`<span class="chip dim">Avoiding ${avoided.join(', ')}</span>`);
    return c.length ? `<div class="np-chips">${c.join('')}</div>` : '';
  }
  function optionsHtml() {
    const x = prof.vehicle, field = (k: string, label: string, unit: string, val: number, step = 0.1) =>
      `<label class="np-f"><span>${label}</span><input inputmode="decimal" type="number" step="${step}" data-f="${k}" value="${val}"/><i>${unit}</i></label>`;
    const tog = (k: keyof Profile['avoid'], label: string) => `<button class="np-tog${prof.avoid[k] ? ' on' : ''}" data-avoid="${k}">${label}</button>`;
    let body = '';
    if (mode === 'auto') {
      body += `<div class="np-sec">Vehicle</div><div class="np-veh">${(Object.keys(VEHICLES) as VehicleKind[]).map(k => `<button data-veh="${k}" class="${k === x.kind ? 'on' : ''}"><span>${VEHICLES[k].icon}</span>${VEHICLES[k].label}</button>`).join('')}</div>`;
      if (VEHICLES[x.kind].dims) body += `<div class="np-grid">${field('height', 'Height', 'm', x.height)}${field('width', 'Width', 'm', x.width)}${field('length', 'Length', 'm', x.length)}${field('weight', 'Weight', 't', x.weight)}
        ${x.kind === 'truck' ? field('axleLoad', 'Axle load', 't', x.axleLoad) : ''}${field('maxSpeed', 'Max speed', 'km/h', x.maxSpeed, 5)}</div>
        ${x.kind === 'truck' ? `<button class="np-tog wide${x.hazmat ? ' on' : ''}" data-a="hazmat">☢ Hazardous goods (ADR)</button>` : ''}
        <p class="np-note">Low bridges, weight limits and roads closed to ${x.kind === 'truck' ? 'trucks' : 'large vehicles'} are avoided.</p>`;
      if (x.kind === 'moped') body += `<div class="np-grid">${field('maxSpeed', 'Max speed', 'km/h', x.maxSpeed, 5)}</div>`;
      body += `<div class="np-sec">Avoid</div><div class="np-togs">${tog('tolls', '💰 Tolls')}${tog('highways', '🛣 Motorways')}${tog('ferries', '⛴ Ferries')}${tog('unpaved', '🪨 Unpaved')}</div>`;
    } else if (mode === 'bicycle') {
      body += `<div class="np-sec">Bike</div><div class="np-veh">${(Object.keys(BIKES) as BikeType[]).map(k => `<button data-bike="${k}" class="${k === prof.bike ? 'on' : ''}">${BIKES[k].label}</button>`).join('')}</div>
        <div class="np-sec">Avoid</div><div class="np-togs">${tog('ferries', '⛴ Ferries')}</div>`;
    } else body += `<div class="np-sec">Avoid</div><div class="np-togs">${tog('ferries', '⛴ Ferries')}</div>`;
    return `<div class="np-opts">${body}</div><div class="np-row"><button class="btn wide" data-a="opts-done">Done</button></div>`;
  }
  function renderTop() {
    if (!route) return;
    const k = route.steps.findIndex(s => route!.cum[s.at] > along + 3);
    const step = k >= 0 ? route.steps[k] : route.steps[route.steps.length - 1];
    const toStep = k >= 0 ? route.cum[step.at] - along : 0;
    const then = k >= 0 && route.steps[k + 1] && route.cum[route.steps[k + 1].at] - route.cum[step.at] < 120 ? route.steps[k + 1] : null;
    const lanes = k >= 0 && step.lanes && toStep < 600 ? lanesHtml(step.lanes) : '';
    top.innerHTML = `<div class="nt-ico">${maneuverIcon(step.type)}</div><div class="nt-txt"><b>${k >= 0 ? fmtDist(toStep) : 'Arriving'}</b><span>${esc(step.text.replace(/\.$/, ''))}</span></div>
      ${lanes || (then ? `<div class="nt-then">Then ${maneuverIcon(then.type)}</div>` : '')}`;
    top.classList.toggle('has-lanes', !!lanes);
    // balsas: šiek tiek prieš manevrą (pėsčiomis ~25 m, dviračiu ~60 m, mašina – pagal greitį)
    const near = mode === 'pedestrian' ? 25 : mode === 'bicycle' ? 60 : Math.max(120, speed * 9);
    renderSpeed();
    if (k >= 0 && k !== spoken && toStep < near) { spoken = k; say(step.verbal); }
  }
  panel.addEventListener('click', e => {
    const t = (e.target as HTMLElement).closest('button'); if (!t) return;
    const m = t.dataset.mode as Mode | undefined;
    if (m) {
      if (m === mode && state === 'preview' && !options) { options = true; render(); return; } // dar kartą – nustatymai (transportas, ko vengti)
      if (m !== mode) setMode(m);
      return;
    }
    const replan = () => { saveProfile(); route = null; fail = null; err = ''; if (!options) render(); if (pos) plan('new'); };
    if (t.dataset.veh) { const k = t.dataset.veh as VehicleKind; if (k !== prof.vehicle.kind) { prof.vehicle = vehicleOf(k); render(); replan(); } return; }
    if (t.dataset.bike) { prof.bike = t.dataset.bike as BikeType; render(); replan(); return; }
    if (t.dataset.avoid) { const k = t.dataset.avoid as keyof Profile['avoid']; prof.avoid[k] = !prof.avoid[k]; render(); replan(); return; }
    switch (t.dataset.a) {
      case 'options': options = true; render(); break;
      case 'opts-done': options = false; render(); if (route) fitRoute(); break;
      case 'hazmat': prof.vehicle.hazmat = !prof.vehicle.hazmat; render(); replan(); break;
      case 'drive': setMode('auto'); break;
      case 'fly': { const dd = dest; stop(); if (dd) d.onFly?.(dd); break; }
      case 'go': go(); break;
      case 'end': stop(); break;
      case 'done': { const dd = dest; stop(); if (dd) d.onArrive?.(dd); break; }
      case 'voice': voice = !voice; try { localStorage.setItem('vm-voice', voice ? '1' : '0'); } catch { /* */ } if (!voice) speechSynthesis?.cancel(); render(); break;
      case 'share': share ? stopShare(true) : startShare(); break;
    }
  });
  // matmenų laukai: perskaičiuojam, kai baigia vesti
  panel.addEventListener('change', e => {
    const inp = e.target as HTMLInputElement, f = inp.dataset?.f as keyof Profile['vehicle'] | undefined; if (!f) return;
    const lim: Record<string, [number, number]> = { height: [1, 5], width: [1, 3.5], length: [2, 30], weight: [0.5, 60], axleLoad: [1, 20], maxSpeed: [20, 180] };
    (prof.vehicle as any)[f] = num(inp.value, ...lim[f], (prof.vehicle as any)[f]); inp.value = String((prof.vehicle as any)[f]);
    saveProfile(); route = null; fail = null; err = ''; if (pos) plan('new');
  });
  function setMode(m: Mode) {
    mode = prof.mode = m; modeChosen = true; route = null; fail = null; err = ''; options = false; styleForMode(); render(); if (pos) plan('new');
  }
  recenter.addEventListener('click', () => { follow = true; render(); startFollow(900); });

  function say(text: string) {
    if (!voice || !text || !('speechSynthesis' in window)) return;
    try { speechSynthesis.cancel(); const u = new SpeechSynthesisUtterance(text); u.lang = 'en-US'; u.rate = 1.02; speechSynthesis.speak(u); } catch { /* */ }
  }

  // ---------- maršrutas ----------
  async function plan(why: 'new' | 'reroute') {
    if (!pos || !dest) return;
    abort?.abort(); abort = new AbortController();
    if (why === 'new') { state = state === 'nav' ? 'nav' : 'locating'; if (state !== 'nav') (map.getSource(SRC) as any)?.setData(empty); render(); }
    try {
      prof.mode = mode;
      const r = await getRoute(pos, [dest.lon, dest.lat], { ...prof, avoid: { ...prof.avoid }, vehicle: { ...prof.vehicle } }, { server: d.server(), heading: why === 'reroute' ? gpsHeading : null, signal: abort.signal });
      route = r; lastIdx = 0; along = 0; offCount = 0; spoken = -1; err = ''; fail = null; limits = []; limitsTo = 0; crossed = 0;
      if (state === 'locating') state = 'preview';
      ensureLayers(); styleForMode(); drawRoute(true);
      if (state === 'preview') { if (!options) fitRoute(); } else { hintI = 0; resync = true; progress(); } // naujas maršrutas: vieta perskaičiuojama, kamera tęsia
      render();
    } catch (e: any) {
      if (e?.name === 'AbortError') return;
      if (state === 'locating') state = 'preview';
      if (e instanceof RouteError && e.code && dest) {
        // kelio nėra: paaiškinam kodėl ir parodom tiesią liniją (lėktuvo lanką), siūlom skristi gaublyje ar važiuoti
        if (state === 'nav') { d.toast('No route from here – ' + (e.message || ''), 4000); return; }
        route = null; err = '';
        const far = dist(pos, [dest.lon, dest.lat]);
        fail = { ...explain(e, prof, far), far };
        ensureLayers(); render();
        const arc = drawDirect(); if (arc && !options) fitDirect(arc);
      } else { err = e?.message || 'No route'; render(); }
    }
  }
  function go() {
    if (!route) return;
    state = 'nav'; follow = true; spoken = -1;
    if (!map.getLayer('nav-line')) ensureLayers();
    requestWake();
    hintI = 0; progress(); initFollow(); drawRoute(true); render();
    if (driving()) { puck.remove(); vehicle.show(prof.vehicle.kind); } // važiuojant – 3D transportas vietoj taško
    startFollow(1400);
    say(route.steps[0]?.verbal || '');
    report(true);
    loadLimits();
  }

  // ---------- kelių taisyklės važiuojant: greičio ribos ir sienos ----------
  async function loadLimits() {
    if (!route || mode !== 'auto' || limitsBusy || (limitsTo && along < limitsTo - 15000) || limitsTo >= route.cum[route.cum.length - 1]) return;
    limitsBusy = true; const r = route, from = Math.max(0, along - 200);
    try { const got = await getLimits(r, from, 60000); if (r === route) { limits = [...limits.filter(l => l.to <= from), ...got]; limitsTo = got.length ? got[got.length - 1].to : from + 60000; } }
    catch { if (r === route) limitsTo = from + 60000; } // nėra paslaugos – ženklo nerodom
    finally { limitsBusy = false; renderSpeed(); }
  }
  /** Riba čia ir dabar: ženklas, sąlyginė (laikas/sezonas/svoris) arba šalies taisyklė – perskaičiuojama kiekvieną kartą. */
  function limitNow(): (LimitInfo & { cc: string }) | null {
    const l = limits.find(x => along >= x.from && along < x.to);
    return l ? { ...limitFor(l.edge, { kind: prof.vehicle.kind, weight: prof.vehicle.weight }, new Date()), cc: l.edge.cc } : null;
  }
  function renderSpeed() {
    if (state !== 'nav' || mode !== 'auto') { speedo.hidden = true; return; }
    const L = limitNow(), cap = vehicleCap(prof), mph = L?.mph ?? false;
    const conv = (kph: number) => Math.round(mph ? kph / 1.609344 : kph), unit = mph ? 'mph' : 'km/h';
    // transporto „lubos“ (sunkvežimis 90, mopedas 45 …), jei mažesnės už kelio ribą
    const capped = !!cap && (!L?.kph || L.kph > cap);
    const lim = capped ? cap : L?.kph ?? 0;
    const kmh = Math.round(speed * 3.6), park = !lim && L?.note === 'Parking area';
    if (!lim && !park && kmh < 3) { speedo.hidden = true; return; }
    speedo.hidden = false;
    speedo.style.setProperty('--np-h', (panel.getBoundingClientRect().height || 120) + 'px');
    const over = lim > 0 && lim < 999 && kmh > lim + Math.max(3, lim * 0.05);
    speedo.className = over ? 'over' : '';
    let sign = '', why = '';
    if (capped) { sign = `<div class="sl cap" title="Your vehicle's top speed"><b>${conv(cap)}</b><small>${VEHICLES[prof.vehicle.kind].icon}</small></div>`; why = 'Your max'; }
    else if (lim >= 999) { sign = '<div class="sl end" title="No speed limit"><b>∞</b></div>'; why = L?.advisory ? `${conv(L.advisory)} advised` : ''; }
    else if (lim && L) {
      sign = `<div class="sl${L.src === 'default' ? ' def' : ''}" title="${L.src === 'default' ? 'Default limit for this road (no sign in the map data)' : 'Speed limit'}"><b>${L.show}</b>${mph ? '<i>mph</i>' : ''}</div>`;
      why = (L.src === 'default' ? flag(L.cc) + ' ' : '') + L.note;
    } else if (park) { sign = '<div class="sl park" title="Parking area"><b>P</b></div>'; why = 'Parking area'; }
    const wet = !capped && L?.wet ? ` · 🌧 ${conv(L.wet)}` : '';
    speedo.innerHTML = `${sign}${why || wet ? `<small class="why">${esc(why.trim())}${wet}</small>` : ''}${kmh >= 3 ? `<div class="cur"><b>${conv(kmh)}</b><small>${unit}</small></div>` : ''}`;
  }
  function checkBorder() {
    if (!route || !route.crossings.length) return;
    while (crossed < route.crossings.length && route.cum[route.crossings[crossed].at] <= along + 10) {
      const x = route.crossings[crossed++], light = prof.vehicle.kind !== 'truck' && prof.vehicle.weight <= 3.5;
      const vig = mode === 'auto' && light && VIGNETTE.has(x.to.code) ? ' Motorways need a vignette here.' : '';
      showNotice(`${flag(x.to.code)} Welcome to ${esc(countryName(x.to))}`, `Traffic rules and speed limits change – follow the road signs.${vig}`);
      say(`You are entering ${countryName(x.to)}.`);
    }
  }
  let noticeT = 0;
  function showNotice(title: string, text: string) {
    notice.innerHTML = `<b>${title}</b><span>${text}</span>`; notice.hidden = false;
    clearTimeout(noticeT); noticeT = window.setTimeout(() => { notice.hidden = true; }, 9000);
  }

  // ---------- GPS ----------
  function onFix(p: GeolocationPosition) {
    const c = p.coords;
    const prev = pos, prevSpeed = speed, prevTime = fixTime;
    pos = [c.longitude, c.latitude]; acc = c.accuracy || 999; fixTime = p.timestamp || Date.now();
    const dtFix = (fixTime - prevTime) / 1000;
    if (c.speed != null && !isNaN(c.speed)) speed = c.speed;
    else if (prev && prevTime && dtFix > 0.2 && dtFix < 6) { const v = dist(prev, pos) / dtFix; if (v < 70) speed = speed * 0.4 + v * 0.6; } // naršyklė greičio neduoda – iš dviejų taškų
    else speed = 0;
    brakeOn = dtFix > 0 && dtFix < 6 && (prevSpeed - speed) / dtFix > 1.1 && speed > 0.5 ? 1 : 0; // stabdo (> 1.1 m/s²) – galiniai žibintai ryškėja
    gpsHeading = c.heading != null && !isNaN(c.heading) && (c.speed ?? 0) > 0.7 ? c.heading : (prev && dist(prev, pos) > 4 ? bearing(prev, pos) : gpsHeading);
    if (!gotFix) {
      gotFix = true; err = ''; puck.setLngLat(pos).addTo(map);
      // numatytas būdas pagal tikrą atstumą: iki 3 km – pėsčiomis, toliau – automobiliu (galima perjungti)
      if (!modeChosen && dest) { mode = prof.mode = dist(pos, [dest.lon, dest.lat]) > 3000 ? 'auto' : 'pedestrian'; styleForMode(); }
      if (state === 'locating') plan('new');
    }
    if (state === 'nav') { progress(); drawRoute(); renderTop(); updateSummary(); checkBorder(); loadLimits(); checkOffRoute(); checkArrival(); }
    else puck.setLngLat(pos);
    if (fail && state === 'preview' && prev && dist(prev, pos) > 15) { drawDirect(); const sm = panel.querySelector('.np-fail small'); if (sm) sm.textContent = directHint(); }
    report(false);
  }
  function onGpsError(e: GeolocationPositionError) {
    if (e.code === 1) { d.toast('Allow location access to get directions', 5000); stop(); return; }
    if (!gotFix) { err = 'Waiting for GPS signal…'; render(); }
  }
  function progress() {
    if (!route || !pos) return;
    const s = snap(route, pos, lastIdx);
    if (s.off < Math.max(40, acc)) { lastIdx = s.i; along = Math.max(along - 20, s.along); } // atgal šokinėjimo nedaug toleruojam
    fixOn = s.off < 25; fixAlong = along; fixPos = fixOn ? s.pt : pos; fixT = performance.now();
    if (!raf) raf = requestAnimationFrame(frame);
  }

  // ---------- sklandus judėjimas (kas kadrą) ir sekimo kamera ----------
  // GPS ateina ~1 k/s, todėl tarp taškų transportas juda maršrutu pagal greitį (ne daugiau 2 s į priekį) ir švelniai pasitaiso.
  // Kamera kas kadrą centruojama ant to paties taško – transportas stovi vietoje ekrane, juda pasaulis (kaip Tesla).
  const vehicle = createVehicle(map);
  let raf = 0, lastT = 0, fixT = 0, fixAlong = 0, fixOn = false, fixPos: LngLat | null = null, resync = true, wasOn = false;
  let dAlong = 0, dVel = 0, dPos: LngLat | null = null, shown: LngLat | null = null, dBrg = 0, hintI = 0, brake = 0;
  let cBrg = 0, cZoom = 17, cPitch = 56, cTop = 0.42, cKmh = 0, blend: { t0: number; dur: number; from: Cam } | null = null;
  let lastCam: Cam | null = null, lastFlagged = false, lastFull = 0, panelH = 120;
  const pointers = new Set<number>(); let downT = 0;
  const driving = () => mode === 'auto';
  /** Taškas maršrute `d` metrų nuo pradžios (indeksas prisimenamas – kas kadrą nereikia ieškoti nuo pradžių). */
  function alongPt(d: number): LngLat {
    const r = route!, c = r.cum;
    let i = Math.min(hintI, c.length - 2);
    while (i < c.length - 2 && c[i + 1] < d) i++;
    while (i > 0 && c[i] > d) i--;
    hintI = i;
    const a = r.coords[i], b = r.coords[i + 1], t = Math.max(0, Math.min(1, (d - c[i]) / (c[i + 1] - c[i] || 1)));
    return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
  }
  function routeBrg(d: number) {
    const a = alongPt(d - 3), b = alongPt(d + 9);
    return a[0] === b[0] && a[1] === b[1] ? null : bearing(a, b);
  }
  function frame(t: number) {
    raf = 0;
    if (state !== 'nav' || !route || !fixPos) { lastT = 0; return; }
    const dt = lastT ? Math.min(0.1, (t - lastT) / 1000) : 1 / 60; lastT = t;
    const k = (tau: number) => 1 - Math.exp(-dt / tau);
    const v = speed > 0.5 ? speed : 0, since = Math.min(2, (t - fixT) / 1000);
    if (fixOn) {
      const total = route.cum[route.cum.length - 1], pred = Math.min(total, fixAlong + v * since), err = pred - dAlong;
      if (resync || !wasOn || Math.abs(err) > 80) { dAlong = pred; dVel = v; resync = false; }
      else { dVel += (Math.max(0, v + err / 0.8) - dVel) * k(0.3); dAlong = Math.min(total, dAlong + dVel * dt); } // atgal nevažiuojam – tik sulėtėjam
      dPos = alongPt(dAlong);
      const b = routeBrg(dAlong); if (b != null) dBrg = angLerp(dBrg, b, k(0.12));
    } else {
      const h = gpsHeading ?? dBrg, target = v * since > 0.3 ? offset(fixPos, h, v * since) : fixPos;
      dPos = dPos && !resync ? [lerp(dPos[0], target[0], k(0.35)), lerp(dPos[1], target[1], k(0.35))] : target; resync = false;
      if (gpsHeading != null && v > 1) dBrg = angLerp(dBrg, gpsHeading, k(0.3));
      dVel = v;
    }
    wasOn = fixOn;
    // galutinis švelninimas: perėjimai (nuo kelio į maršrutą, naujas maršrutas) tampa trumpu slinkimu, ne šuoliu
    shown = !shown || dist(shown, dPos) > 150 ? dPos : [lerp(shown[0], dPos[0], k(0.08)), lerp(shown[1], dPos[1], k(0.08))];
    brake += (brakeOn - brake) * k(0.25);
    if (driving()) vehicle.set(shown, dBrg, brake); else puck.setLngLat(shown).setRotation(dBrg);
    if (pointers.size && performance.now() - downT > 15000) pointers.clear(); // dingęs pointerup (programa nuėjo į foną ir pan.)
    if (follow && !pointers.size) followCam(t, dt, v);
    raf = requestAnimationFrame(frame);
  }
  /** Artėjant prie posūkio (ar finišo) – 0..1: kamera priartėja ir pakyla, kad matytųsi sankryža. */
  function turnNear(v: number) {
    if (!route) return 0;
    const st = route.steps.find(x => route!.cum[x.at] > dAlong + 3);
    if (!st) return 0;
    const a = arrowFor(st.type);
    if (a.kind === 'arrow' && Math.abs(a.rot) < 40 || a.kind === 'ferry') return 0;
    const d = route.cum[st.at] - dAlong, near = Math.min(260, Math.max(90, v * 9));
    return d < near ? 1 - d / near : 0;
  }
  function camTargets(v: number) {
    if (!driving()) return mode === 'bicycle' ? { zoom: 17.3, pitch: 56, top: 0.42 } : { zoom: 17.8, pitch: 55, top: 0.4 };
    const big = prof.vehicle.kind === 'truck' ? 0.35 : prof.vehicle.kind === 'camper' ? 0.15 : 0;
    return { zoom: table(ZOOM, cKmh) - big, pitch: table(PITCH, cKmh), top: table(TOP, cKmh) };
  }
  function followCam(t: number, dt: number, v: number) {
    const k = (tau: number) => 1 - Math.exp(-dt / tau);
    // greitkelyje kamera lieka atitraukta ir spūstyje (pagal leistiną greitį), kad matytųsi nuvažiavimai
    const kmh = v * 3.6, posted = limitNow()?.kph ?? 0;
    const want = driving() && kmh > 8 && posted ? Math.max(kmh, 0.7 * (posted >= 999 ? 130 : posted)) : kmh;
    cKmh += (want - cKmh) * k(3);
    const g = camTargets(v), tn = turnNear(v);
    cZoom += (Math.min(19.2, g.zoom + 0.55 * tn) - cZoom) * k(1.2);
    cPitch += (g.pitch - 7 * tn - cPitch) * k(1.2);
    cTop += (g.top - cTop) * k(1.5);
    cBrg = angLerp(cBrg, dBrg, k(0.45));
    let cam: Cam = { center: shown!, zoom: cZoom, bearing: cBrg, pitch: cPitch, top: innerHeight * cTop, bottom: panelH + 16 };
    if (blend) {
      const b = Math.min(1, (t - blend.t0) / blend.dur), e = b * b * (3 - 2 * b), f = blend.from;
      cam = { center: [lerp(f.center[0], cam.center[0], e), lerp(f.center[1], cam.center[1], e)], zoom: lerp(f.zoom, cam.zoom, e), bearing: angLerp(f.bearing, cam.bearing, e),
        pitch: lerp(f.pitch, cam.pitch, e), top: lerp(f.top, cam.top, e), bottom: lerp(f.bottom, cam.bottom, e) };
      if (b >= 1) blend = null;
    }
    applyCam(cam, t);
  }
  // Kamera kas kadrą (jumpTo). Sunkūs „moveend“ klausytojai (šešėliai, 3D modeliai, programėlės tiltas) kadrus su navFrame praleidžia,
  // o kartą per sekundę gauna įprastą moveend. Kai niekas nesikeičia – nejudinam (žemėlapis ilsisi, taupoma baterija).
  function applyCam(c: Cam, t: number) {
    const l = lastCam;
    if (l && Math.abs(l.center[0] - c.center[0]) < 1e-7 && Math.abs(l.center[1] - c.center[1]) < 1e-7 && Math.abs(l.zoom - c.zoom) < 1e-3
      && Math.abs(l.bearing - c.bearing) < 0.02 && Math.abs(l.pitch - c.pitch) < 0.02 && Math.abs(l.top - c.top) < 0.5 && Math.abs(l.bottom - c.bottom) < 0.5) {
      if (lastFlagged) { lastFlagged = false; jump(l, false); }
      return;
    }
    const full = t - lastFull > 1000; if (full) lastFull = t;
    lastCam = c; lastFlagged = !full;
    jump(c, !full);
  }
  function jump(c: Cam, flagged: boolean) {
    map.jumpTo({ center: c.center, zoom: c.zoom, bearing: c.bearing, pitch: c.pitch, padding: { top: Math.round(c.top), bottom: Math.round(c.bottom), left: 0, right: 0 } },
      flagged ? { navFrame: true } : undefined);
  }
  function currentCam(): Cam {
    const c = map.getCenter(), p = map.getPadding();
    return { center: [c.lng, c.lat], zoom: map.getZoom(), bearing: map.getBearing(), pitch: map.getPitch(), top: p.top ?? 0, bottom: p.bottom ?? 0 };
  }
  /** Pradėti sekti (Start, Re-center, paleidus pirštą): švelniai nuo dabartinio vaizdo iki sekimo kameros. */
  function startFollow(dur: number) {
    blend = { t0: performance.now(), dur, from: currentCam() }; lastCam = null;
    if (!raf && state === 'nav') raf = requestAnimationFrame(frame);
  }
  function initFollow() {
    cKmh = speed * 3.6; const g = camTargets(speed); cZoom = g.zoom; cPitch = g.pitch; cTop = g.top;
    resync = true; shown = null; dBrg = cBrg = route && fixOn ? (routeBrg(fixAlong) ?? gpsHeading ?? map.getBearing()) : gpsHeading ?? map.getBearing();
  }
  function stopFrames() { if (raf) cancelAnimationFrame(raf); raf = 0; lastT = 0; blend = null; lastCam = null; vehicle.show(null); }
  // pirštas ant žemėlapio – kameros nejudinam (kitaip jumpTo nutrauktų tempimą); patempus – sekimas išsijungia (dragstart)
  const cc = map.getCanvasContainer();
  cc.addEventListener('pointerdown', e => { pointers.add(e.pointerId); downT = performance.now(); }, { passive: true });
  const up = (e: PointerEvent) => { if (pointers.delete(e.pointerId) && !pointers.size && state === 'nav' && follow) startFollow(500); };
  addEventListener('pointerup', up, { passive: true }); addEventListener('pointercancel', up, { passive: true });
  cc.addEventListener('wheel', () => { if (state === 'nav' && follow) { follow = false; render(); } }, { passive: true });
  addEventListener('resize', () => { if (state === 'nav') panelH = panel.getBoundingClientRect().height || 120; });
  function updateSummary() {
    if (!route) return;
    const total = route.cum[route.cum.length - 1], left = Math.max(0, total - along), sec = route.time * (total ? left / total : 0);
    const b = panel.querySelector('.np-sum b'), sm = panel.querySelector('.np-sum small');
    if (b) b.textContent = fmtTime(sec);
    if (sm) sm.textContent = `${fmtDist(left)} · arrive ${clock(sec)}`;
  }
  function checkOffRoute() {
    if (!route || !pos || acc > 60) return;
    const s = snap(route, pos, lastIdx);
    offCount = s.off > Math.max(35, acc * 1.5) ? offCount + 1 : 0;
    if (offCount >= 3 && Date.now() - lastReroute > 10000) {
      lastReroute = Date.now(); offCount = 0;
      d.toast('Rerouting…', 1500);
      plan('reroute');
    }
  }
  function checkArrival() {
    if (!route || !pos || !dest) return;
    const total = route.cum[route.cum.length - 1];
    if (dist(pos, [dest.lon, dest.lat]) < (mode === 'auto' ? 40 : 22) || total - along < 12) {
      state = 'arrived'; releaseWake(); stopFrames(); puck.setLngLat(pos).addTo(map);
      say(`You have arrived at ${dest.title}`);
      (map.getSource(SRC) as any)?.setData(empty);
      map.easeTo({ center: [dest.lon, dest.lat], zoom: 17.5, pitch: 55, padding: { top: 0, bottom: 200, left: 0, right: 0 }, duration: 1500 });
      if (!share) stopWatch();
      render();
    }
  }
  // naudotojas pats pajudino žemėlapį – nebesekam, kol nepaspaus „Re-center“
  for (const ev of ['dragstart', 'pitchstart', 'rotatestart'] as const) map.on(ev, (e: any) => { if (state === 'nav' && e.originalEvent) { follow = false; render(); } });
  map.on('zoomstart', (e: any) => { if (state === 'nav' && e.originalEvent && (e.originalEvent.type === 'wheel' || e.originalEvent.touches?.length > 1)) { follow = false; render(); } });

  function startWatch() {
    if (watchId >= 0) return;
    if (!navigator.geolocation) { d.toast('Location is not available on this device'); stop(); return; }
    watchId = navigator.geolocation.watchPosition(onFix, onGpsError, { enableHighAccuracy: true, maximumAge: 1000, timeout: 20000 });
  }
  function stopWatch() { if (watchId >= 0) navigator.geolocation.clearWatch(watchId); watchId = -1; }

  // ---------- ekranas neužgęsta navigacijos metu ----------
  async function requestWake() { try { wake = await (navigator as any).wakeLock?.request('screen'); } catch { wake = null; } }
  function releaseWake() { try { wake?.release(); } catch { /* */ } wake = null; }
  document.addEventListener('visibilitychange', () => { if (!document.hidden && state === 'nav' && !wake) requestWake(); });

  // ---------- Traccar: mūsų GPS serveris ----------
  async function report(force: boolean) {
    if (!gps || !pos || (state !== 'nav' && !share)) return;
    const now = Date.now();
    if (!force && now - lastReport < 4000 && lastReportPos && dist(lastReportPos, pos) < 20) return;
    lastReport = now; lastReportPos = pos;
    gps.report({ lat: pos[1], lon: pos[0], accuracy: acc, speed, heading: gpsHeading, t: new Date().toISOString() }).catch(() => {});
  }
  async function startShare() {
    if (!gps) return;
    try {
      const r = await gps.share(120);
      share = { token: r.token, url: location.origin + location.pathname + '?follow=' + r.token };
      startWatch(); report(true); render();
      const text = dest ? `I'm on my way to ${dest.title} – follow me live on VeroMaps` : 'Follow me live on VeroMaps';
      try { if (navigator.share) await navigator.share({ title: 'My live location', text, url: share.url }); else { await navigator.clipboard.writeText(share.url); d.toast('Live location link copied'); } }
      catch { /* atšaukta – nuoroda vis tiek galioja */ }
    } catch (e: any) { d.toast(e.message || 'Could not start sharing'); }
  }
  function stopShare(announce: boolean) {
    if (!share) return;
    gps?.unshare(share.token).catch(() => {});
    share = null; if (announce) d.toast('Stopped sharing your location');
    if (state === 'arrived' || state === 'idle') stopWatch();
    render();
  }

  // ---------- viešas API ----------
  async function start(dd: NavDest) {
    if (state !== 'idle') stop();
    dest = dd; route = null; err = ''; fail = null; options = false; gotFix = false; along = 0; lastIdx = 0; follow = true; modeChosen = false;
    limits = []; limitsTo = 0; crossed = 0;
    ensureLayers();
    state = 'locating'; render();
    styleForMode();
    startWatch();
    gps = d.server() ? await d.gps().catch(() => null) : null;
    if (gps && !(await gps.enabled())) gps = null;
    render();
  }
  function stop() {
    abort?.abort(); stopWatch(); releaseWake(); stopShare(false); stopFrames();
    if ('speechSynthesis' in window) speechSynthesis.cancel();
    const was = state;
    state = 'idle'; route = null; dest = null; err = ''; fail = null; options = false; pos = null; gotFix = false;
    (map.getSource(SRC) as any)?.setData(empty);
    puck.remove();
    render();
    if (was === 'nav' || was === 'arrived') map.easeTo({ padding: { top: 0, bottom: 0, left: 0, right: 0 }, pitch: Math.min(map.getPitch(), 50), duration: 800 });
  }
  return { start, stop, active: () => state !== 'idle' };
}
