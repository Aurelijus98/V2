// Navigacija programoje – be Google. Maršrutas piešiamas mūsų 3D žemėlapyje, kamera seka telefoną (GPS), viršuje – kitas posūkis,
// nurodymai balsu, nuklydus maršrutas perskaičiuojamas, atvykus – pranešimas. Maršrutai: atvirasis Valhalla (route.ts).
// Su serveriu GPS taškai keliauja į mūsų Traccar, o „Share live location“ duoda nuorodą, kuria draugas mato tave gyvai.
import maplibregl from 'maplibre-gl';
import type { Globe } from '../globe/scene';
import type { GpsApi } from '../spots/store';
import { getRoute, snap, dist, bearing, fmtDist, fmtTime, arrowFor, type Route, type Mode, type LngLat } from './route';

export interface NavDest { lon: number; lat: number; title: string; id?: string }
export interface NavDeps {
  globe: Globe;
  server: () => boolean;
  gps: () => Promise<GpsApi | null>;
  toast(msg: string, ms?: number): void;
  onArrive?(d: NavDest): void;
}
export interface Navigation { start(d: NavDest): void; stop(): void; active(): boolean }

type State = 'idle' | 'locating' | 'preview' | 'nav' | 'arrived';
const MODES: { id: Mode; icon: string; label: string }[] = [
  { id: 'pedestrian', icon: '🚶', label: 'Walk' }, { id: 'bicycle', icon: '🚲', label: 'Bike' }, { id: 'auto', icon: '🚗', label: 'Drive' }];
const esc = (s: string) => s.replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!));
const svg = (d: string, extra = '') => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" ${extra}>${d}</svg>`;
function maneuverIcon(type: number) {
  const a = arrowFor(type);
  if (a.kind === 'flag') return svg('<path d="M6 21V4h11l-2 4 2 4H6"/>');
  if (a.kind === 'uturn') return svg('<path d="M15 20V10a4 4 0 0 0-8 0v4"/><path d="m4 11 3 3 3-3"/>', type === 12 ? 'style="transform:scaleX(-1)"' : '');
  if (a.kind === 'round') return svg('<circle cx="12" cy="9" r="4"/><path d="M12 13v8M16 9h5M18.5 6.5 21 9l-2.5 2.5"/>');
  if (Math.abs(a.rot) === 90) return svg('<path d="M7 21v-7a4 4 0 0 1 4-4h9"/><path d="m16 6 4 4-4 4"/>', a.rot < 0 ? 'style="transform:scaleX(-1)"' : '');
  return svg('<path d="M12 21V4"/><path d="m5.5 10.5 6.5-6.5 6.5 6.5"/>', a.rot ? `style="transform:rotate(${a.rot}deg)"` : '');
}
const clock = (sec: number) => new Date(Date.now() + sec * 1000).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' });

export function createNavigation(d: NavDeps): Navigation {
  const { map } = d.globe;
  let state: State = 'idle', dest: NavDest | null = null, mode: Mode = 'pedestrian', route: Route | null = null, err = '';
  let pos: LngLat | null = null, acc = 999, speed = 0, gpsHeading: number | null = null, watchId = -1;
  let follow = true, lastIdx = 0, along = 0, offCount = 0, lastReroute = 0, spoken = -1, abort: AbortController | null = null;
  let voice = (() => { try { return localStorage.getItem('vm-voice') !== '0'; } catch { return true; } })();
  let wake: any = null, gps: GpsApi | null = null, share: { token: string; url: string } | null = null;
  let lastReport = 0, lastReportPos: LngLat | null = null, lastLine = 0, gotFix = false, modeChosen = false;

  // ---------- DOM ----------
  const top = Object.assign(document.createElement('div'), { id: 'nav-top', hidden: true });
  const panel = Object.assign(document.createElement('div'), { id: 'nav-panel', hidden: true });
  const recenter = Object.assign(document.createElement('button'), { id: 'nav-recenter', hidden: true, textContent: '◎  Re-center' });
  document.body.append(top, panel, recenter);
  const puckEl = document.createElement('div'); puckEl.className = 'nav-me'; puckEl.innerHTML = '<i class="cone"></i><i class="dot"></i>';
  const puck = new maplibregl.Marker({ element: puckEl, rotationAlignment: 'map', pitchAlignment: 'map' });

  // ---------- žemėlapio sluoksniai ----------
  const SRC = 'nav-route';
  const empty = { type: 'FeatureCollection', features: [] } as any;
  function ensureLayers() {
    if (map.getSource(SRC)) return;
    map.addSource(SRC, { type: 'geojson', data: empty });
    const before = map.getStyle().layers.find(l => l.type === 'symbol')?.id;
    const line = ['==', ['geometry-type'], 'LineString'] as any;
    map.addLayer({ id: 'nav-casing', type: 'line', source: SRC, filter: line, layout: { 'line-cap': 'round', 'line-join': 'round' },
      paint: { 'line-color': '#0b2a63', 'line-width': ['interpolate', ['exponential', 1.6], ['zoom'], 8, 4, 13, 8, 16, 13, 19, 30] } }, before);
    map.addLayer({ id: 'nav-line', type: 'line', source: SRC, filter: line, layout: { 'line-cap': 'round', 'line-join': 'round' },
      paint: { 'line-color': '#3b8cff', 'line-width': ['interpolate', ['exponential', 1.6], ['zoom'], 8, 2.5, 13, 5, 16, 8.5, 19, 21] } }, before);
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
  function drawRoute(force = false) {
    if (!route) { (map.getSource(SRC) as any)?.setData(empty); return; }
    const now = performance.now();
    if (!force && now - lastLine < 4000) return; // GeoJSON perpjaustymas + reljefo RTT – ne dažniau nei kas 4 s
    lastLine = now;
    const rest = state === 'nav' && along > 0 ? [snap(route, pos!, lastIdx).pt, ...route.coords.slice(lastIdx + 1)] : route.coords;
    (map.getSource(SRC) as any)?.setData({ type: 'FeatureCollection', features: [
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
  function render() {
    document.body.classList.toggle('nav-on', state !== 'idle');
    document.body.classList.toggle('nav-driving', state === 'nav');
    top.hidden = state !== 'nav';
    panel.hidden = state === 'idle';
    recenter.hidden = !(state === 'nav' && !follow);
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
      renderTop();
      return;
    }
    // locating / preview
    const sum = err ? `<div class="np-err">${esc(err)}</div>`
      : state === 'locating' ? `<div class="np-wait"><i class="spin"></i>${gotFix ? 'Finding the best route…' : 'Finding your location…'}</div>`
      : route ? `<div class="np-sum"><div><b>${fmtTime(route.time)}</b><small>${fmtDist(route.dist)} · arrive ${clock(route.time)}</small></div></div>`
      : `<div class="np-wait"><i class="spin"></i>Finding the best route…</div>`;
    panel.innerHTML = `<div class="np-head"><div><small>Directions to</small><b>${esc(dest!.title)}</b></div><button class="np-x" data-a="end" aria-label="Close">✕</button></div>
      <div class="np-modes">${MODES.map(m => `<button data-mode="${m.id}" class="${m.id === mode ? 'on' : ''}"><span>${m.icon}</span>${m.label}</button>`).join('')}</div>
      ${sum}
      <div class="np-row"><button class="btn wide" data-a="go" ${route && !err ? '' : 'disabled'}>Start</button></div>
      ${shareBtn && route ? `<div class="np-row">${shareBtn}</div>` : ''}`;
  }
  function renderTop() {
    if (!route) return;
    const k = route.steps.findIndex(s => route!.cum[s.at] > along + 3);
    const step = k >= 0 ? route.steps[k] : route.steps[route.steps.length - 1];
    const toStep = k >= 0 ? route.cum[step.at] - along : 0;
    const then = k >= 0 && route.steps[k + 1] && route.cum[route.steps[k + 1].at] - route.cum[step.at] < 120 ? route.steps[k + 1] : null;
    top.innerHTML = `<div class="nt-ico">${maneuverIcon(step.type)}</div><div class="nt-txt"><b>${k >= 0 ? fmtDist(toStep) : 'Arriving'}</b><span>${esc(step.text.replace(/\.$/, ''))}</span></div>
      ${then ? `<div class="nt-then">Then ${maneuverIcon(then.type)}</div>` : ''}`;
    // balsas: šiek tiek prieš manevrą (pėsčiomis ~25 m, dviračiu ~60 m, mašina – pagal greitį)
    const near = mode === 'pedestrian' ? 25 : mode === 'bicycle' ? 60 : Math.max(120, speed * 9);
    if (k >= 0 && k !== spoken && toStep < near) { spoken = k; say(step.verbal); }
  }
  panel.addEventListener('click', e => {
    const t = (e.target as HTMLElement).closest('button'); if (!t) return;
    const m = t.dataset.mode as Mode | undefined;
    if (m && m !== mode) { mode = m; modeChosen = true; route = null; err = ''; styleForMode(); render(); if (pos) plan('new'); return; }
    switch (t.dataset.a) {
      case 'go': go(); break;
      case 'end': stop(); break;
      case 'done': { const dd = dest; stop(); if (dd) d.onArrive?.(dd); break; }
      case 'voice': voice = !voice; try { localStorage.setItem('vm-voice', voice ? '1' : '0'); } catch { /* */ } if (!voice) speechSynthesis?.cancel(); render(); break;
      case 'share': share ? stopShare(true) : startShare(); break;
    }
  });
  recenter.addEventListener('click', () => { follow = true; render(); camera(true); });

  function say(text: string) {
    if (!voice || !text || !('speechSynthesis' in window)) return;
    try { speechSynthesis.cancel(); const u = new SpeechSynthesisUtterance(text); u.lang = 'en-US'; u.rate = 1.02; speechSynthesis.speak(u); } catch { /* */ }
  }

  // ---------- maršrutas ----------
  async function plan(why: 'new' | 'reroute') {
    if (!pos || !dest) return;
    abort?.abort(); abort = new AbortController();
    if (why === 'new') { state = state === 'nav' ? 'nav' : 'locating'; render(); }
    try {
      const r = await getRoute(pos, [dest.lon, dest.lat], mode, { server: d.server(), heading: why === 'reroute' ? gpsHeading : null, signal: abort.signal });
      route = r; lastIdx = 0; along = 0; offCount = 0; spoken = -1; err = '';
      if (state === 'locating') state = 'preview';
      ensureLayers(); styleForMode(); drawRoute(true);
      if (state === 'preview') fitRoute(); else { progress(); camera(true); }
      render();
    } catch (e: any) {
      if (e?.name === 'AbortError') return;
      err = e?.message || 'No route'; if (state === 'locating') state = 'preview';
      render();
    }
  }
  function go() {
    if (!route) return;
    state = 'nav'; follow = true; spoken = -1;
    if (!map.getLayer('nav-line')) ensureLayers();
    requestWake();
    progress(); drawRoute(true); render(); camera(true);
    say(route.steps[0]?.verbal || '');
    report(true);
  }

  // ---------- GPS ----------
  function onFix(p: GeolocationPosition) {
    const c = p.coords;
    const prev = pos;
    pos = [c.longitude, c.latitude]; acc = c.accuracy || 999; speed = c.speed ?? speed;
    gpsHeading = c.heading != null && !isNaN(c.heading) && (c.speed ?? 0) > 0.7 ? c.heading : (prev && dist(prev, pos) > 4 ? bearing(prev, pos) : gpsHeading);
    if (!gotFix) {
      gotFix = true; err = ''; puck.setLngLat(pos).addTo(map);
      // numatytas būdas pagal tikrą atstumą: iki 3 km – pėsčiomis, toliau – automobiliu (galima perjungti)
      if (!modeChosen && dest) { mode = dist(pos, [dest.lon, dest.lat]) > 3000 ? 'auto' : 'pedestrian'; styleForMode(); }
      if (state === 'locating') plan('new');
    }
    if (state === 'nav') { progress(); camera(false); drawRoute(); renderTop(); updateSummary(); checkOffRoute(); checkArrival(); }
    else if (state === 'arrived') puck.setLngLat(pos);
    else puck.setLngLat(pos);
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
    const onLine = s.off < 25 ? s.pt : pos;
    puck.setLngLat(onLine).setRotation(heading(s.i));
  }
  function heading(i: number) {
    if (gpsHeading != null && speed > 1.5) return gpsHeading;
    if (route && route.coords[i + 1]) return bearing(route.coords[i], route.coords[Math.min(route.coords.length - 1, i + 1)]);
    return gpsHeading ?? map.getBearing();
  }
  function camera(force: boolean) {
    if (state !== 'nav' || !follow || !pos || !route) return;
    const s = snap(route, pos, lastIdx), center = s.off < 25 ? s.pt : pos;
    const z = mode === 'auto' ? (speed > 20 ? 15.6 : speed > 11 ? 16.2 : 16.8) : mode === 'bicycle' ? 17.2 : 17.8;
    const ph = panel.getBoundingClientRect().height || 120;
    map.easeTo({ center, bearing: heading(s.i), pitch: 58, zoom: z, padding: { top: Math.round(innerHeight * 0.42), bottom: ph + 16, left: 0, right: 0 },
      duration: force ? 900 : 1000, easing: (t: number) => t, essential: true });
  }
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
      state = 'arrived'; releaseWake();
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
    dest = dd; route = null; err = ''; gotFix = false; along = 0; lastIdx = 0; follow = true; modeChosen = false;
    ensureLayers();
    state = 'locating'; render();
    styleForMode();
    startWatch();
    gps = d.server() ? await d.gps().catch(() => null) : null;
    if (gps && !(await gps.enabled())) gps = null;
    render();
  }
  function stop() {
    abort?.abort(); stopWatch(); releaseWake(); stopShare(false);
    if ('speechSynthesis' in window) speechSynthesis.cancel();
    const was = state;
    state = 'idle'; route = null; dest = null; err = ''; pos = null; gotFix = false;
    (map.getSource(SRC) as any)?.setData(empty);
    puck.remove();
    render();
    if (was === 'nav' || was === 'arrived') map.easeTo({ padding: { top: 0, bottom: 0, left: 0, right: 0 }, pitch: Math.min(map.getPitch(), 50), duration: 800 });
  }
  return { start, stop, active: () => state !== 'idle' };
}
