// „?follow=…“ nuoroda: draugo gyva vieta iš mūsų Traccar serverio (per API). Žymeklis su vardu, nueitas kelias, „Navigate there“.
import maplibregl from 'maplibre-gl';
import type { Globe } from '../globe/scene';
import type { GpsApi } from '../spots/store';

export function followLive(globe: Globe, gps: GpsApi, token: string, o: { toast(m: string, ms?: number): void; navigate(lon: number, lat: number, title: string): void }) {
  const { map } = globe;
  const esc = (s: string) => s.replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!));
  const card = Object.assign(document.createElement('div'), { id: 'live-card' });
  document.body.append(card);
  const el = document.createElement('div'); el.className = 'live-me';
  const marker = new maplibregl.Marker({ element: el, anchor: 'center', opacity: '1', opacityWhenCovered: '1' });
  let first = true, added = false, timer = 0, last: { lat: number; lon: number; t: string } | null = null, name = '', active = true, stopped = false;

  const SRC = 'live-trail';
  const addLayer = () => {
    if (map.getSource(SRC)) return;
    map.addSource(SRC, { type: 'geojson', data: { type: 'FeatureCollection', features: [] } });
    map.addLayer({ id: 'live-trail', type: 'line', source: SRC, layout: { 'line-cap': 'round', 'line-join': 'round' },
      paint: { 'line-color': '#ff8a5b', 'line-opacity': 0.85, 'line-width': ['interpolate', ['linear'], ['zoom'], 10, 2, 16, 5, 19, 9] } },
      map.getStyle().layers.find(l => l.type === 'symbol')?.id);
    globe.addRttSource(SRC);
  };
  if (map.isStyleLoaded()) addLayer(); else map.once('load', addLayer);

  const ago = (t: string) => { const s = Math.max(0, (Date.now() - +new Date(t)) / 1000); return s < 15 ? 'just now' : s < 90 ? Math.round(s) + ' s ago' : Math.round(s / 60) + ' min ago'; };
  function render() {
    card.innerHTML = `<span class="lv-av">${esc([...(name || '?')][0].toUpperCase())}</span>
      <div class="lv-txt"><b>${esc(name || 'Live location')}</b><small>${!active ? 'Stopped sharing' : last ? `<i class="lv-dot"></i>Live · updated ${ago(last.t)}` : 'Waiting for the first position…'}</small></div>
      ${last ? `<button class="lv-btn" data-a="center" aria-label="Show">◎</button><button class="lv-btn pri" data-a="nav">Navigate</button>` : ''}
      <button class="lv-x" data-a="x" aria-label="Close">✕</button>`;
  }
  card.addEventListener('click', e => {
    const a = (e.target as HTMLElement).closest('button')?.dataset.a;
    if (a === 'x') stop();
    if (a === 'center' && last) map.flyTo({ center: [last.lon, last.lat], zoom: Math.max(map.getZoom(), 16), duration: 1200 });
    if (a === 'nav' && last) o.navigate(last.lon, last.lat, name);
  });
  async function poll() {
    if (stopped) return;
    try {
      const r = await gps.live(token);
      name = r.name; active = r.active;
      if (r.last) {
        last = r.last;
        el.textContent = [...(name || '?')][0].toUpperCase();
        marker.setLngLat([r.last.lon, r.last.lat]);
        if (!added) { added = true; marker.addTo(map); }
        if (first) { first = false; map.flyTo({ center: [r.last.lon, r.last.lat], zoom: 16, pitch: 45, duration: 2500 }); }
      }
      (map.getSource(SRC) as any)?.setData({ type: 'FeatureCollection', features: r.trail.length > 1 ? [{ type: 'Feature', properties: {}, geometry: { type: 'LineString', coordinates: r.trail } }] : [] });
      el.classList.toggle('off', !active);
      render();
      if (!active) return; // baigė dalintis – nebeklausinėjam
    } catch (e: any) { render(); if (/exist/.test(e.message)) { o.toast(e.message, 5000); stop(); return; } }
    timer = window.setTimeout(poll, 4000);
  }
  function stop() {
    stopped = true; clearTimeout(timer); marker.remove(); card.remove();
    (map.getSource(SRC) as any)?.setData({ type: 'FeatureCollection', features: [] });
    history.replaceState(null, '', location.pathname + location.hash);
  }
  render(); poll();
  return { stop };
}
