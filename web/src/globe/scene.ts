import maplibregl, { type Map as MLMap, type LayerSpecification } from 'maplibre-gl';
import { subsolarPoint, sunAltAz } from './sun';
import { createDayNight } from './daynight';

const WORLD: [[number, number], [number, number], [number, number], [number, number]] =
  [[-180, 85.0511], [180, 85.0511], [180, -85.0511], [-180, -85.0511]];
const hex = (c: number[]) => '#' + c.map(v => Math.round(v).toString(16).padStart(2, '0')).join('');
const mix = (a: number[], b: number[], t: number) => a.map((v, i) => v + (b[i] - v) * t);
const clamp01 = (x: number) => Math.min(1, Math.max(0, x));

export interface Globe {
  map: MLMap;
  ready: Promise<void>;
  getTime(): Date;
  setTime(d: Date): void;
  onTime(cb: (d: Date, alt: number) => void): void;
}

export function createGlobe(container: string): Globe {
  const map = new maplibregl.Map({
    container,
    style: 'https://tiles.openfreemap.org/styles/liberty',
    center: [15, 25], zoom: innerWidth < 640 ? 1.1 : 1.9, maxPitch: 80, hash: 'at',
    attributionControl: false,
    pixelRatio: Math.min(devicePixelRatio, 2), fadeDuration: 150, maxTileCacheZoomLevels: 3,
    canvasContextAttributes: { antialias: true, powerPreference: 'high-performance' },
  });
  map.touchZoomRotate.enableRotation();
  map.addControl(new maplibregl.AttributionControl({ compact: true, customAttribution: 'Imagery © Esri, Maxar · Night lights & clouds © NASA GIBS' }), 'bottom-left');
  map.once('load', () => document.querySelector('.maplibregl-ctrl-attrib')?.classList.remove('maplibregl-compact-show')); // suskleista iš pradžių
  map.addControl(new maplibregl.NavigationControl({ visualizePitch: true, showZoom: innerWidth >= 640 }), 'top-right');

  let time = new Date();
  const listeners: ((d: Date, alt: number) => void)[] = [];
  const dnCanvas = document.createElement('canvas');
  let renderDN: ((sp: { lat: number; lon: number }) => void) | null = null;
  let lastKey = '', lastLook = '', lastNight = -1;
  let resolveReady!: () => void;
  const ready = new Promise<void>(r => (resolveReady = r));

  map.on('style.load', async () => {
    map.setProjection({ type: 'globe' });
    const layers = map.getStyle().layers as LayerSpecification[];
    const firstSymbol = layers.find(l => l.type === 'symbol')?.id;

    // Palydovinis režimas: vektoriniai plotai paslepiami, keliai subtilūs, žymės tik reikalingos
    for (const l of layers) {
      if (l.type === 'fill' || l.type === 'background') map.setLayoutProperty(l.id, 'visibility', 'none');
      if (l.type === 'line') {
        if (/road|highway|street|bridge|tunnel|rail|path|transit/.test(l.id))
          map.setPaintProperty(l.id, 'line-opacity', ['interpolate', ['linear'], ['zoom'], 11, 0, 14, 0.35]);
        else if (/water/.test(l.id)) map.setLayoutProperty(l.id, 'visibility', 'none');
        else if (/boundary/.test(l.id)) map.setPaintProperty(l.id, 'line-opacity', 0.35);
      }
      if (l.type === 'symbol') {
        const major = /country|continent|ocean|sea|place_city|capital/.test(l.id);
        if (!major) map.setLayerZoomRange(l.id, Math.max(l.minzoom ?? 0, 9), l.maxzoom ?? 24);
        if (/poi/.test(l.id)) map.setLayerZoomRange(l.id, 16, 24);
        map.setPaintProperty(l.id, 'text-color', '#f5f3ee');
        map.setPaintProperty(l.id, 'text-halo-color', 'rgba(0,0,0,0.7)');
        map.setPaintProperty(l.id, 'text-halo-width', 1.2);
      }
    }

    map.addSource('sat', { type: 'raster', tileSize: 256, maxzoom: 19,
      tiles: ['https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'] });
    map.addLayer({ id: 'sat', type: 'raster', source: 'sat',
      paint: { 'raster-saturation': 0.08, 'raster-contrast': 0.06, 'raster-fade-duration': 200 } }, firstSymbol);

    map.addSource('daynight', { type: 'canvas', canvas: dnCanvas, coordinates: WORLD, animate: false });
    map.addLayer({ id: 'daynight', type: 'raster', source: 'daynight', layout: { visibility: 'none' },
      paint: { 'raster-opacity': ['interpolate', ['linear'], ['zoom'], 3.5, 1, 5, 0], 'raster-fade-duration': 0 } }, firstSymbol);

    map.addSource('world', { type: 'geojson', data: { type: 'Feature', properties: {}, geometry: { type: 'Polygon',
      coordinates: [[[-180, -85], [180, -85], [180, 85], [-180, 85], [-180, -85]]] } } });
    map.addLayer({ id: 'night-shade', type: 'fill', source: 'world', minzoom: 3.5,
      paint: { 'fill-color': '#0a1030', 'fill-opacity': 0, 'fill-antialias': false } }, firstSymbol);

    for (const l of layers) if (l.type === 'fill-extrusion') {
      map.setPaintProperty(l.id, 'fill-extrusion-opacity', 0.94);
      map.setPaintProperty(l.id, 'fill-extrusion-vertical-gradient', true);
      map.moveLayer(l.id, firstSymbol);
    }

    try {
      renderDN = await createDayNight(dnCanvas);
      map.setLayoutProperty('daynight', 'visibility', 'visible');
      map.setLayerZoomRange('sat', 3, 24); // žemiau – kompozitas, palydovinių plytelių nereikia
    } catch (e) { console.warn('day/night disabled', e); }
    update(true);
    resolveReady();
  });

  function setBuildings(day: number) {
    const h: any = ['coalesce', ['get', 'render_height'], 5];
    const c = day > 0.5
      ? ['interpolate', ['linear'], h, 0, '#ece9e2', 30, '#dcdcde', 80, '#c3c9d4', 200, '#a5b0c2']
      : ['case', ['<', ['%', ['*', h, 7.31], 9], 0.9], '#b98a48', ['<', ['%', ['*', h, 3.17], 5], 1.2], '#2e2c45', '#161b2c'];
    for (const l of map.getStyle().layers) if (l.type === 'fill-extrusion') map.setPaintProperty(l.id, 'fill-extrusion-color', c as any);
  }

  function update(force = false) {
    if (!map.isStyleLoaded() && !force) return;
    const sp = subsolarPoint(time);
    const key = sp.lon.toFixed(2) + sp.lat.toFixed(2);
    if (renderDN && (force || key !== lastKey)) {
      lastKey = key; renderDN(sp);
      const src: any = map.getSource('daynight'); src?.play(); src?.pause();
    }
    const c = map.getCenter();
    const { alt, az } = sunAltAz(c.lat, c.lng, sp);
    const day = clamp01((alt + 6) / 14), golden = Math.max(0, 1 - Math.abs(alt - 3) / 9);
    const look = alt.toFixed(1) + '|' + Math.round(az / 2) + '|' + Math.round(map.getZoom());
    if (force || look !== lastLook) {
      lastLook = look;
      if (map.getLayer('night-shade')) map.setPaintProperty('night-shade', 'fill-opacity', (1 - day) * 0.62);
      const nightState = day > 0.5 ? 1 : 0;
      if (nightState !== lastNight) { lastNight = nightState; setBuildings(day); }
      map.setLight({ anchor: 'map', position: [1.5, az, Math.min(88, Math.max(20, 90 - Math.max(alt, 2)))],
        color: hex(mix(mix([120, 140, 220], [255, 255, 255], day), [255, 170, 110], golden * 0.8)), intensity: 0.25 + 0.3 * day });
      map.setSky({
        'sky-color': hex(mix(mix([5, 10, 30], [96, 160, 235], day), [70, 90, 170], golden * 0.4)),
        'horizon-color': hex(mix(mix([20, 30, 60], [220, 235, 255], day), [240, 140, 90], golden * 0.7)),
        'fog-color': hex(mix([15, 20, 40], [235, 240, 250], day)),
        'sky-horizon-blend': 0.6, 'horizon-fog-blend': 0.7, 'fog-ground-blend': 0.35,
        'atmosphere-blend': ['interpolate', ['linear'], ['zoom'], 0, 0.4 + 0.6 * day, 5, 0.4 + 0.6 * day, 9, 0],
      });
    }
    listeners.forEach(l => l(time, alt));
  }

  let queued = false;
  const schedule = () => { if (queued) return; queued = true; requestAnimationFrame(() => { queued = false; update(); }); };
  map.on('moveend', schedule);
  map.on('move', () => { if (map.getZoom() > 3.5) schedule(); });

  return {
    map, ready,
    getTime: () => time,
    setTime: d => { time = d; schedule(); },
    onTime: cb => listeners.push(cb),
  };
}
