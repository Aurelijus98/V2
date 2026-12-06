import maplibregl, { type Map as MLMap, type LayerSpecification, type StyleSpecification } from 'maplibre-gl';
import { layers as pmLayers, namedFlavor } from '@protomaps/basemaps';
import { Protocol } from 'pmtiles';
import * as SunCalc from 'suncalc';
import type { LightState } from '../three/landmarks';
import { subsolarPoint, sunAltAz } from './sun';
import { createDayNight } from './daynight';

const WORLD: [[number, number], [number, number], [number, number], [number, number]] =
  [[-180, 85.0511], [180, 85.0511], [180, -85.0511], [-180, -85.0511]];
const hex = (c: number[]) => '#' + c.map(v => Math.round(v).toString(16).padStart(2, '0')).join('');
const mix = (a: number[], b: number[], t: number) => a.map((v, i) => v + (b[i] - v) * t);
const clamp01 = (x: number) => Math.min(1, Math.max(0, x));
const MINOR_POI = ['garden', 'park', 'attraction', 'viewpoint', 'information', 'picnic_site', 'playground', 'fountain', 'artwork', 'statue', 'bench', 'toilets', 'drinking_water', 'waste_basket', 'entrance', 'gate', 'parking', 'bus_stop', 'platform', 'traffic_signals', 'crossing', 'street_lamp', 'survey_point', 'utility_pole', 'bollard', 'lift_gate', 'vending_machine', 'atm'];

// ---------- Bazinis žemėlapis: Protomaps ----------
// Vienas iš: VITE_PROTOMAPS_KEY (api.protomaps.com), VITE_PROTOMAPS_TILEJSON (pvz. Martin /tiles/planet),
// VITE_PMTILES_URL (savas .pmtiles R2/S3 su CORS). Nieko nenurodžius – OpenFreeMap atsarginis variantas.
const env = import.meta.env;
const PM_KEY = env.VITE_PROTOMAPS_KEY as string | undefined;
const PM_TILEJSON = env.VITE_PROTOMAPS_TILEJSON as string | undefined;
const PM_URL = env.VITE_PMTILES_URL as string | undefined;
export const basemapName = PM_KEY || PM_TILEJSON || PM_URL ? 'protomaps' : 'openfreemap';

function basemapStyle(): StyleSpecification | string {
  if (basemapName !== 'protomaps') return 'https://tiles.openfreemap.org/styles/liberty';
  if (PM_URL) maplibregl.addProtocol('pmtiles', new Protocol().tile);
  const url = PM_URL ? 'pmtiles://' + PM_URL : PM_TILEJSON || `https://api.protomaps.com/tiles/v4.json?key=${PM_KEY}`;
  // Protomaps „light“ stilius: toli – palydovas + dienos/nakties shader, arti (z12+) – vektorinis žemėlapis po pastatais
  const keep = (pmLayers('protomaps', namedFlavor('light'), { lang: 'en' }) as LayerSpecification[])
    .filter(l => l.type !== 'background' && !(l.type === 'fill' && /building/.test(l.id)));
  return {
    version: 8,
    glyphs: 'https://protomaps.github.io/basemaps-assets/fonts/{fontstack}/{range}.pbf',
    sprite: 'https://protomaps.github.io/basemaps-assets/sprites/v4/light',
    sources: { protomaps: { type: 'vector', url, attribution: '<a href="https://protomaps.com">Protomaps</a>' } },
    layers: [
      { id: 'buildings-3d', type: 'fill-extrusion', source: 'protomaps', 'source-layer': 'buildings', minzoom: 13,
        // be „building:part=no“ kontūrų (pvz. Eifelio bokšto 330 m dėžė virš tikrų dalių) ir adresų taškų
        filter: ['all', ['==', ['geometry-type'], 'Polygon'], ['!=', ['get', 'kind'], 'address'], ['!=', ['coalesce', ['get', 'kind_detail'], ''], 'no']],
        paint: { 'fill-extrusion-height': ['interpolate', ['linear'], ['zoom'], 13.5, 0, 14.5, ['coalesce', ['get', 'height'], 8]],
          'fill-extrusion-base': ['interpolate', ['linear'], ['zoom'], 13.5, 0, 14.5, ['coalesce', ['get', 'min_height'], 0]], 'fill-extrusion-color': '#e6e3dc' } },
      ...keep,
    ],
  };
}

// Naktinės juostos: geografiškai fiksuotas terminatorius (kelios minkštos juostos pagal saulės aukštį)
const BANDS = Array.from({ length: 16 }, (_, i) => 6 - i * 1.5); // +6° … -16.5° (žemė ima vėsti jau prieš saulėlydį)
function nightBands(sp: { lat: number; lon: number }) {
  const R = Math.PI / 180, d = sp.lat * R, A = Math.sin(d);
  const nightPole = sp.lat >= 0 ? -85 : 85;
  const line = (t: number) => {
    const C = Math.sin(t * R), pts: [number, number][] = [];
    for (let lon = -180; lon <= 180; lon += 2) {
      const B = Math.cos(d) * Math.cos((lon - sp.lon) * R), Rr = Math.hypot(A, B), g = Math.atan2(B, A);
      let lat: number;
      if (C / Rr >= 1) lat = -nightPole; else if (C / Rr <= -1) lat = nightPole;
      else { const a = Math.asin(C / Rr); let p = a - g; if (p < -Math.PI / 2 || p > Math.PI / 2) p = Math.PI - a - g; lat = ((p / R + 540) % 360) - 180; }
      pts.push([lon, Math.max(-85, Math.min(85, lat))]);
    }
    return pts;
  };
  // nepersidengiančios juostos (MapLibre viename sluoksnyje persidengimų nesumuoja), kiekviena su savo tamsumu
  const lines = BANDS.map(line), N = BANDS.length;
  return { type: 'FeatureCollection' as const, features: lines.map((l, i) => {
    const ring = i < N - 1 ? [...l, ...lines[i + 1].slice().reverse(), l[0]] : [...l, [180, nightPole] as [number, number], [-180, nightPole] as [number, number], l[0]];
    return { type: 'Feature' as const, properties: { o: 0.82 * Math.pow((i + 1) / N, 0.75) }, geometry: { type: 'Polygon' as const, coordinates: [ring] } };
  }) };
}

// MapLibre atmosfera: šviesos pozicija Žemės koordinatėmis (anchor 'map' sukasi kartu su gaubliu),
// todėl švytėjimas ir šešėlis lieka ten, kur tikrai yra Saulė, kad ir kaip sukiotum gaublį.
function globeLightPosition(sp: { lat: number; lon: number }): [number, number, number] {
  const R = Math.PI / 180, d = sp.lat * R, l = sp.lon * R;
  const P = [-Math.cos(d) * Math.sin(l), -Math.sin(d), -Math.cos(d) * Math.cos(l)]; // shader'is gauna -P = kryptis į Saulę
  const polar = Math.acos(P[2]) / R, az = Math.atan2(P[1], P[0]) / R - 90;
  return [1.5, (az + 360) % 360, polar];
}

export interface Globe {
  map: MLMap;
  ready: Promise<void>;
  getTime(): Date;
  setTime(d: Date): void;
  onTime(cb: (d: Date, alt: number, light: LightState) => void): void;
}

export function createGlobe(container: string): Globe {
  const dpr = innerWidth * innerHeight > 1.1e6 ? Math.min(devicePixelRatio, 1.5) : Math.min(devicePixelRatio, 2);
  const map = new maplibregl.Map({
    container,
    style: basemapStyle(),
    center: [15, 25], zoom: innerWidth < 640 ? 1.1 : 1.9, maxPitch: 80, bearingSnap: 0, hash: 'at',
    attributionControl: false,
    pixelRatio: dpr, fadeDuration: 300, maxTileCacheZoomLevels: 6,
    canvasContextAttributes: { antialias: true, powerPreference: 'high-performance' },
  });
  map.touchZoomRotate.enableRotation();
  // Atleidus pan/zoom/tilt ekranas sustoja iškart ten, kur paleista – jokio po-atleidimo slydimo ar globe inercijos trūktelėjimo
  const inertia = (map as any).handlers?._inertia;
  if (inertia) inertia._onMoveEnd = () => undefined;
  map.addControl(new maplibregl.AttributionControl({ compact: true, customAttribution: 'Imagery © Esri, Maxar · Night lights & clouds © NASA GIBS' }), 'bottom-left');
  map.once('load', () => document.querySelector('.maplibregl-ctrl-attrib')?.classList.remove('maplibregl-compact-show')); // suskleista iš pradžių
  map.addControl(new maplibregl.NavigationControl({ visualizePitch: true, showZoom: innerWidth >= 640 }), 'top-right');

  let time = new Date();
  const listeners: ((d: Date, alt: number, light: LightState) => void)[] = [];
  let moonK = 1;
  const dnCanvas = document.createElement('canvas');
  let renderDN: ((sp: { lat: number; lon: number }) => void) | null = null;
  let lastKey = '', lastLook = '', lastBandKey = '', lastBandT = 0;
  let lastBg = '', lastDusk = -1, lastNR = -1, lastRoadNk = -1;
  let roadLabels: { id: string; color: string }[] = [];
  let bgId = '';
  let resolveReady!: () => void;
  const ready = new Promise<void>(r => (resolveReady = r));

  map.on('style.load', async () => {
    map.setProjection({ type: 'globe' });
    // MapLibre v5.6 GlobeTransform.recalculateZoomAndCenter neperkelia perskaičiuoto center/zoom/elevation atgal į _helper,
    // todėl atleidus pan/zoom kitas kadras staigiai šokteli į naują reljefo aukštį („užsifiksuoja“). Pataisom per apply().
    const gp = Object.getPrototypeOf((map as any).transform);
    if (gp && !gp._fixedRecalc && typeof gp.recalculateZoomAndCenter === 'function') {
      gp._fixedRecalc = true;
      const origRecalc = gp.recalculateZoomAndCenter;
      gp.recalculateZoomAndCenter = function (terrain: any) {
        if (this._mercatorTransform && !this.isGlobeRendering) {
          this._mercatorTransform.recalculateZoomAndCenter(terrain);
          this.apply(this._mercatorTransform, false);
          return;
        }
        return origRecalc.call(this, terrain);
      };
    }
    const layers = map.getStyle().layers as LayerSpecification[];
    const firstSymbol = layers.find(l => l.type === 'symbol')?.id;

    // Palydovinis režimas: vektoriniai plotai aktyvūs tik nuo z11.5 (spėja užsikrauti prieš sat fade ties z13, bet neapkrauna GPU z0–z11)
    for (const l of layers) {
      if (l.type === 'background') { map.setLayerZoomRange(l.id, 5, 24); bgId = l.id; } // nepermatomas pagrindas nuo z5 – starfield niekada neprasišviečia pro plyteles
      else if (l.type === 'fill' && /building/.test(l.id)) map.setLayoutProperty(l.id, 'visibility', 'none');
      else if (l.type === 'fill') map.setLayerZoomRange(l.id, Math.max(l.minzoom ?? 0, 11.5), l.maxzoom ?? 24);
      if (l.type === 'line') {
        if (/road|highway|street|bridge|tunnel|rail|path|transit/.test(l.id))
          map.setPaintProperty(l.id, 'line-opacity', ['interpolate', ['linear'], ['zoom'], 10, 0, 12, 0.5, 14, 1]);
        else if (/water/.test(l.id)) map.setLayerZoomRange(l.id, Math.max(l.minzoom ?? 0, 11.5), 24);
        else if (/boundary/.test(l.id)) map.setPaintProperty(l.id, 'line-opacity', 0.35);
      }
      if (l.type === 'symbol') {
        const major = /country|continent|ocean|sea|place_city|capital/.test(l.id);
        if (!major) map.setLayerZoomRange(l.id, Math.max(l.minzoom ?? 0, 9), l.maxzoom ?? 24);
        if (/poi/.test(l.id)) {
          map.setLayerZoomRange(l.id, 17.5, 24);
          map.setLayoutProperty(l.id, 'icon-padding', 12);
          map.setLayoutProperty(l.id, 'text-padding', 10);
          map.setFilter(l.id, ['step', ['zoom'],
            ['all', ...(l.filter ? [l.filter] : []), ['!', ['match', ['get', 'kind'], MINOR_POI, true, false]]],
            18.5, l.filter ?? true] as any);
        }
        // toli (ant palydovo) – šviesus tekstas, arti (ant vektorinio žemėlapio) – originalios stiliaus spalvos
        if (!/road|street|poi|housenumber/.test(l.id)) {
          map.setPaintProperty(l.id, 'text-color', ['step', ['zoom'], '#f5f3ee', 12.5, '#3a3f4a']);
          map.setPaintProperty(l.id, 'text-halo-color', ['step', ['zoom'], 'rgba(0,0,0,0.7)', 12.5, 'rgba(255,255,255,0.9)']);
          map.setPaintProperty(l.id, 'text-halo-width', 1.2);
        }
      }
    }

    map.addSource('sat', { type: 'raster', tileSize: 256, maxzoom: 19,
      tiles: ['https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'] });
    map.addLayer({ id: 'sat', type: 'raster', source: 'sat',
      maxzoom: 15, // palydovas išlieka kol 3D pastatai išauga – tolygus perėjimas
      paint: { 'raster-saturation': 0.08, 'raster-contrast': 0.04, 'raster-fade-duration': 0,
        'raster-brightness-max': ['interpolate', ['linear'], ['zoom'], 0, 0.92, 6, 1],
        'raster-opacity': ['interpolate', ['linear'], ['zoom'], 13, 1, 14.3, 0] } }, firstSymbol);

    // 3D reljefas (AWS Terrarium, nemokamas) + subtilus šešėliavimas vektoriniam žemėlapiui
    const demTiles = ['https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png'];
    // reljefo tinklui – z12 duomenys (tolygesnis LOD, mažiau plyšių tarp plytelių pakreiptame vaizde); šešėliavimui – detalesni
    map.addSource('dem', { type: 'raster-dem', encoding: 'terrarium', tiles: demTiles, tileSize: 256, maxzoom: 12 });
    map.addSource('dem-hs', { type: 'raster-dem', encoding: 'terrarium', tiles: demTiles, tileSize: 256, maxzoom: 14 });
    map.addLayer({ id: 'hillshade', type: 'hillshade', source: 'dem-hs', minzoom: 11,
      paint: { 'hillshade-exaggeration': ['interpolate', ['linear'], ['zoom'], 11, 0, 12.5, 0.35],
        'hillshade-shadow-color': '#4a4a5a', 'hillshade-highlight-color': '#ffffff' } }, firstSymbol);
    if (!new URLSearchParams(location.search).has('noterrain')) {
      map.setTerrain({ source: 'dem', exaggeration: 1.15 });
      const terrain = (map as any).terrain;
      if (terrain) {
        // dem maxzoom=12 → z17 plytelėje tik ~8×8 DEM pikselių; numatytas meshSize=128 piešdavo 32k trikampių/plytelei (7× perteklius)
        terrain.meshSize = 48;
        // PC pelės judėjimas (mousemove 60-144Hz) kviesdavo MapMouseEvent → unproject → terrain.pointCoordinate → drawDepth+drawCoords+gl.readPixels()!
        // Hover metu praleidžiam GPU readPixels (click/drag vis tiek naudoja tikslų 3D reljefą) + kešuojam dublikatus tame pačiame kadre.
        let inHover = false, lastPcKey = '', lastPcVal: any = null;
        const mapEv = (map as any).handlers?._handlersById?.mapEvent;
        if (mapEv && !mapEv._fastHover) {
          mapEv._fastHover = true;
          for (const fn of ['mousemove', 'mouseover', 'mouseout'] as const) {
            const orig = mapEv[fn];
            if (typeof orig === 'function') mapEv[fn] = function (e: any) { inHover = true; try { return orig.call(this, e); } finally { inHover = false; } };
          }
        }
        const origPc = terrain.pointCoordinate;
        if (typeof origPc === 'function') {
          terrain.pointCoordinate = function (p: any) {
            if (inHover) return null;
            const tr: any = (map as any).transform;
            // Aktyvaus pan/zoom metu kiekvienas gl.readPixels() ant PC stabdo visą GPU konvejerį (20-80ms/kadrui).
            // Naudojam momentinį CPU spindulį į esamą reljefo aukštį tr.elevation (click/drag-start lieka tikslus 3D).
            if (!tr.isGlobeRendering && (map.isMoving() || map.isZooming()) && tr._mercatorTransform?.screenPointToMercatorCoordinateAtZ) {
              if (!tr._mercatorTransform.isPointOnMapSurface(p, null)) return null;
              const mz = tr.elevation / (40075016.686 * Math.cos(tr.center.lat * Math.PI / 180));
              return tr._mercatorTransform.screenPointToMercatorCoordinateAtZ(p, mz);
            }
            const k = `${Math.round(p.x)}|${Math.round(p.y)}|${tr.center.lng.toFixed(6)}|${tr.center.lat.toFixed(6)}|${tr.zoom.toFixed(4)}|${tr.pitch.toFixed(2)}|${tr.bearing.toFixed(2)}`;
            if (k === lastPcKey) return lastPcVal;
            lastPcKey = k;
            return (lastPcVal = origPc.call(this, p));
          };
        }
      }
      // Plačiuose PC ekranuose matosi >30 reljefo plytelių → numatytas RenderPool(30) trina visą kešą kas kadrą!
      // Padidinam limitą iki 72 ir parenkam natūralią DPR raišką (be 4× perteklinio 1024px renderio 1× monitoriuose).
      const pool = (map as any).painter?.renderToTexture?.pool;
      if (pool) {
        pool._size = 72;
        if (!pool._objects?.length) pool._tileSize = Math.round(512 * Math.max(1, dpr));
      }
    }

    map.addSource('daynight', { type: 'canvas', canvas: dnCanvas, coordinates: WORLD, animate: false });
    map.addLayer({ id: 'daynight', type: 'raster', source: 'daynight', maxzoom: 6, layout: { visibility: 'none' },
      paint: { 'raster-opacity': ['interpolate', ['linear'], ['zoom'], 3.5, 1, 5.5, 0], 'raster-fade-duration': 0 } }, firstSymbol);

    map.addSource('night', { type: 'geojson', data: nightBands(subsolarPoint(time)), tolerance: 1 });
    map.addLayer({ id: 'night-bands', type: 'fill', source: 'night', minzoom: 3,
      paint: { 'fill-color': '#040a26', 'fill-antialias': false, 'fill-opacity': ['interpolate', ['linear'], ['zoom'], 3.5, 0, 5.5, ['get', 'o']] } }, firstSymbol);

    // šiltas auksinės valandos atspalvis visam žemėlapiui (parkai/vanduo keliai) ir naktinis kelių švytėjimas
    map.addSource('dusk', { type: 'geojson', data: { type: 'Feature', properties: {}, geometry: { type: 'Polygon', coordinates: [[...WORLD, WORLD[0]]] } } as any });
    map.addLayer({ id: 'dusk-tint', type: 'fill', source: 'dusk', minzoom: 11,
      paint: { 'fill-color': '#ff9a50', 'fill-opacity': 0, 'fill-antialias': false } }, firstSymbol);
    if (map.getSource('protomaps')) map.addLayer({ id: 'night-roads', type: 'line', source: 'protomaps', 'source-layer': 'roads', minzoom: 5, maxzoom: 14,
      filter: ['in', 'kind', 'highway', 'major_road'],
      layout: { 'line-cap': 'round', 'line-join': 'round' },
      paint: { 'line-color': '#ffb066', 'line-blur': 2.5,
        'line-width': ['interpolate', ['linear'], ['zoom'], 5, 0.7, 9, 1.8, 12, 3], 'line-opacity': 0 } }, firstSymbol);
    roadLabels = [];
    for (const l of layers) if (l.type === 'symbol' && /roads_labels/.test(l.id)) {
      const tc = (l.paint as any)?.['text-color'];
      if (typeof tc === 'string' && tc.startsWith('#')) roadLabels.push({ id: l.id, color: tc });
    }

    // Pastatai VIRŠ gatvių pavadinimų / POI (kitaip tekstai matosi kiaurai pastatus),
    // virš pastatų lieka tik miestų/šalių pavadinimai ir mūsų nuotraukų markeriai.
    for (const l of layers) if (l.type === 'fill-extrusion') {
      map.setPaintProperty(l.id, 'fill-extrusion-opacity', ['interpolate', ['linear'], ['zoom'], 13.5, 0, 14.5, 1]);
      map.setPaintProperty(l.id, 'fill-extrusion-vertical-gradient', true);
      map.moveLayer(l.id); // į viršų
    }
    for (const l of layers) if (l.type === 'symbol' && /country|continent|ocean|sea|state|region|place_city|capital|places_locality|places_country|places_region/.test(l.id)) map.moveLayer(l.id);

    try {
      renderDN = await createDayNight(dnCanvas);
      map.setLayoutProperty('daynight', 'visibility', 'visible');
    } catch (e) { console.warn('day/night disabled', e); }
    update(true);
    resolveReady();
  });

  // Pastatų spalva tolygiai pagal Saulės aukštį – ta pati kreivė kaip žemėlapio naktinės juostos,
  // su šilta/prislopinta prieblandos spalva ir šiltais „langais“ tik giliai sutemus.
  const darkness = (alt: number) => clamp01(Math.pow(clamp01(((3 - alt) / 1.5 + 1) / 14), 1.1)); // 0 diena … 1 naktis (kaip juostos)
  let lastPalette = '';
  function setBuildings(alt: number) {
    const d = darkness(alt), tw = Math.max(0, 1 - Math.abs(alt + 1) / 7) * (1 - d * 0.6); // prieblanda ~ +6…-8°
    const g0 = clamp01(1 - Math.abs(alt - 4.5) / 8);                                     // auksinė valanda – švelni smoothstep kreivė
    const gold = g0 * g0 * (3 - 2 * g0) * (1 - d);
    const tint = (c: number[]) => hex(mix(mix(mix(c, [230, 176, 132], gold * 0.28), [222, 168, 128], tw * 0.4), [52, 56, 70], d * 0.8)); // diena → prislopinta terakota → prieblanda → šiferis
    const key = d.toFixed(2) + tw.toFixed(2) + gold.toFixed(2); if (key === lastPalette) return; lastPalette = key;
    const h: any = ['coalesce', ['get', 'height'], ['get', 'render_height'], 8];
    const base: any = ['interpolate', ['linear'], h, 0, tint([236, 233, 226]), 30, tint([220, 220, 224]), 80, tint([196, 202, 214]), 200, tint([168, 178, 196])];
    // naktį dalis žemų pastatų gauna prislopintą gintaro „langų“ atspalvį; pakeltos dalys (bokštai, landmarkai) – ne
    const win = d > 0.55 ? hex(mix([128, 106, 78], [150, 124, 88], (d - 0.55) / 0.45)) : null;
    const c = win ? ['case', ['all', ['<', ['%', ['*', h, 7.31], 9], 0.9], ['<', h, 100], ['==', ['coalesce', ['get', 'min_height'], 0], 0]], win, base] : base;
    for (const l of map.getStyle().layers) if (l.type === 'fill-extrusion') map.setPaintProperty(l.id, 'fill-extrusion-color', c);
  }

  function update(force = false) {
    if (!map.isStyleLoaded() && !force) return;
    const sp = subsolarPoint(time);
    const key = sp.lon.toFixed(2) + sp.lat.toFixed(2);
    if (renderDN && (force || key !== lastKey)) {
      lastKey = key; renderDN(sp);
      const src: any = map.getSource('daynight'); src?.play(); src?.pause();
    }
    if (force || key !== lastBandKey) {
      const now = performance.now();
      if (force || now - lastBandT > 120) { lastBandKey = key; lastBandT = now; (map.getSource('night') as any)?.setData(nightBands(sp)); }
    }
    const c = map.getCenter();
    const { alt, az } = sunAltAz(c.lat, c.lng, sp);
    const zz = map.getZoom();
    const gk = clamp01((8 - zz) / 2); // tolygus perėjimas į gaublį (z8→6), be spalvos šuolio
    const g0 = clamp01(1 - Math.abs(alt - 5) / 9) * (1 - gk);
    const day = clamp01((alt + 6) / 14) * (1 - gk) + gk, golden = g0 * g0 * (3 - 2 * g0);
    const lowZoom = zz < 8;
    const gkStep = Math.round(gk * 20);
    const look = (lowZoom ? 'g' + key : alt.toFixed(1) + '|' + Math.round(az / 2)) + '|' + gkStep;
    if (force || look !== lastLook) {
      lastLook = look;
      setBuildings(alt);
      const d = darkness(alt), nk = clamp01((d - 0.35) / 0.5);
      const bg = hex(mix([232, 228, 220], [16, 20, 36], d));
      if (bgId && bg !== lastBg && map.getLayer(bgId)) { lastBg = bg; map.setPaintProperty(bgId, 'background-color', bg); }
      const duskV = Math.round(0.085 * golden * (1 - d) * 200) / 200;
      if (duskV !== lastDusk && map.getLayer('dusk-tint')) { lastDusk = duskV; map.setPaintProperty('dusk-tint', 'fill-opacity', ['interpolate', ['linear'], ['zoom'], 11.5, 0, 12.8, duskV]); }
      const nrV = Math.round(nk * 20) / 20;
      if (nrV !== lastNR && map.getLayer('night-roads')) { lastNR = nrV; map.setPaintProperty('night-roads', 'line-opacity', ['interpolate', ['linear'], ['zoom'], 5, 0, 7, 0.38 * nrV, 11, 0.5 * nrV, 13, 0]); }
      if (nrV !== lastRoadNk && roadLabels.length) {
        lastRoadNk = nrV;
        const rgb = (s: string) => [parseInt(s.slice(1, 3), 16), parseInt(s.slice(3, 5), 16), parseInt(s.slice(5, 7), 16)];
        for (const rl of roadLabels) {
          map.setPaintProperty(rl.id, 'text-color', hex(mix(rgb(rl.color), [159, 176, 199], nrV)));
          map.setPaintProperty(rl.id, 'text-halo-color', hex(mix([255, 255, 255], [10, 14, 26], nrV)));
        }
      }
      // mažame mastelyje – tikra Saulės kryptis atmosferai; dideliame – vietinė (pastatų apšvietimui)
      map.setLight({ anchor: 'map', position: lowZoom ? globeLightPosition(sp) : alt > 0 ? [1.5, az, Math.min(88, Math.max(20, 90 - alt))] : [1.5, (az + 180) % 360, 35], // naktį – „mėnulio“ šviesa iš viršaus
        color: hex(mix(mix([176, 186, 214], [255, 255, 255], day), [255, 158, 96], golden)), intensity: 0.5 + 0.05 * day + 0.1 * golden });
      map.setSky({
        'sky-color': hex(mix(mix([5, 10, 30], [96, 160, 235], day), [70, 90, 170], golden * 0.4)),
        'horizon-color': hex(mix(mix([20, 30, 60], [220, 235, 255], day), [240, 140, 90], golden * 0.7)),
        'fog-color': hex(mix([15, 20, 40], [190, 205, 228], day)),
        'sky-horizon-blend': 0.6,
        'horizon-fog-blend': ['interpolate', ['linear'], ['zoom'], 4, 0.15, 7, 0.45, 9, 0.7],
        'fog-ground-blend': ['interpolate', ['linear'], ['zoom'], 4, 0.05, 7, 0.2, 9, 0.35],
        'atmosphere-blend': ['interpolate', ['linear'], ['zoom'], 0, 0.42, 3.5, 0.24, 6, 0.06, 8, 0],
      });
    }
    // Mėnulis (SunCalc): kryptis + apšviesta dalis → naktinis apšvietimas ir šiek tiek šviesesnė naktis per pilnatį
    const mp = SunCalc.getMoonPosition(time, c.lat, c.lng), mi = SunCalc.getMoonIllumination(time);
    const moonAlt = mp.altitude * 180 / Math.PI, moonAz = (mp.azimuth * 180 / Math.PI + 180 + 360) % 360;
    const moonLight = moonAlt > 0 ? mi.fraction : 0;
    const k = Math.round((1 - 0.22 * moonLight) * 20) / 20;
    if (k !== moonK && map.getLayer('night-bands')) { moonK = k; map.setPaintProperty('night-bands', 'fill-opacity', ['interpolate', ['linear'], ['zoom'], 3.5, 0, 5.5, ['*', k, ['get', 'o']]]); }
    const ls: LightState = { sunAz: az, sunAlt: alt, day: clamp01((alt + 6) / 14), moonAz, moonAlt, moonLight };
    listeners.forEach(l => l(time, alt, ls));
  }

  // --- Kamera niekada po žeme: saugom tik nuo tikro kalno šlaito, bet leidžiam pilną 80° tilt arti žemės ---
  map.setCenterClampedToGround(true);
  let clampQueued = false;
  function clampCamera() {
    clampQueued = false;
    const p = map.getPitch();
    if (!map.getTerrain() || p <= 0) return;
    // kameros padėtis apskaičiuojama patiems (globe transform getCameraAltitude grąžina NaN)
    const tr: any = (map as any).transform, c = map.getCenter(), R = Math.PI / 180;
    const mPerPx = 40075016.686 * Math.cos(c.lat * R) / (512 * Math.pow(2, map.getZoom()));
    const dist = tr.cameraToCenterDistance * mPerPx;                       // metrai nuo kameros iki centro
    if (!(dist > 0)) return;
    const centerElev = map.queryTerrainElevation(c) ?? 0;
    const horiz = dist * Math.sin(p * R), camAlt = centerElev + dist * Math.cos(p * R);
    const back = (map.getBearing() + 180) * R;                               // kamera už centro
    const camLL: [number, number] = [c.lng + (horiz * Math.sin(back)) / (111320 * Math.cos(c.lat * R)), c.lat + (horiz * Math.cos(back)) / 110540];
    // atstumas nuo žemės skalėja su dist (≤ 0.06·dist < dist·cos(80°)), todėl lygioje vietoje net z20+ leidžia pilną 80° pasvirimą;
    // jei už centro kyla tikras kalno šlaitas, pridedam papildomą near-plane atsargą, kad kamera nekirptų kiaurai šlaito
    const clearance = Math.min(12, Math.max(1, dist * 0.06));
    const camG = map.queryTerrainElevation(camLL) ?? 0;
    const slopeBuf = (e: number) => Math.min(45, Math.max(0, e - centerElev) * 0.25);
    let reqAlt = camG + clearance + slopeBuf(camG);
    for (const f of [0.3, 0.6]) {
      const q: [number, number] = [camLL[0] + (c.lng - camLL[0]) * f, camLL[1] + (c.lat - camLL[1]) * f];
      const elevQ = map.queryTerrainElevation(q) ?? 0;
      reqAlt = Math.max(reqAlt, centerElev + (elevQ - centerElev) / (1 - f) + clearance + slopeBuf(elevQ));
    }
    const need = reqAlt - camAlt;
    if (need > 0) map.setPitch(Math.max(0, p - Math.min(8, 1.5 + need / 10)));
  }
  let lastClampT = 0;
  const queueClamp = () => {
    if (clampQueued || map.getZoom() <= 11 || map.getPitch() <= 5) return;
    const now = performance.now();
    if (now - lastClampT < 80) return;
    lastClampT = now;
    clampQueued = true;
    requestAnimationFrame(clampCamera);
  };
  map.on('move', queueClamp);
  map.on('moveend', () => { lastClampT = 0; queueClamp(); });
  map.on('sourcedata', e => { if ((e as any).sourceId === 'dem' && (e as any).isSourceLoaded) queueClamp(); });
  // RTT kešą valom tik zoom-perėjimų zonose ir ne dažniau nei kas 0.14 zoom (jokių kvadratinių siūlių ir jokio 60fps perpiešimo PC)
  const inFadeBand = (z: number) => (z >= 3.4 && z <= 5.6) || (z >= 9.9 && z <= 14.5);
  let lastRttZ = -1;
  const freeRtt = (force = false) => {
    const z = map.getZoom();
    if (!force && !inFadeBand(z) && !inFadeBand(lastRttZ)) return;
    if (!force && Math.abs(z - lastRttZ) < 0.14) return;
    lastRttZ = z;
    (map as any).terrain?.tileManager?.freeRtt?.();
  };
  map.on('zoom', () => {
    const z = map.getZoom();
    // žemiau z7 tolygiai atleidžiam pitch (rūkas); aukščiau – pastovus 80, be setPitch kick atleidus pirštus
    map.setMaxPitch(z < 7 ? Math.max(0, (z - 4) / 3) * 55 : 80);
    freeRtt(false);
  });
  map.on('zoomend', () => { const z = map.getZoom(); if (inFadeBand(z) || inFadeBand(lastRttZ)) freeRtt(true); });

  // Mobilus pinch release: vienas pirštas pakyla ~30-80 ms anksčiau → MapLibre perduoda 1-piršto pan/inertia kick.
  // 2→1 perėjimo metu trumpam išjungiam dragPan, kad atleidimas sustotų lygiai be trūktelėjimo.
  let touchN = 0, pinchTimer: number | undefined;
  const cc = map.getCanvasContainer();
  cc.addEventListener('touchstart', e => { touchN = e.touches.length; }, { passive: true });
  const onTouchEnd = (e: TouchEvent) => {
    const prev = touchN; touchN = e.touches.length;
    if (prev >= 2 && touchN === 1) {
      map.dragPan.disable();
      clearTimeout(pinchTimer);
      pinchTimer = window.setTimeout(() => map.dragPan.enable(), 120);
    }
  };
  cc.addEventListener('touchend', onTouchEnd, { passive: true });
  cc.addEventListener('touchcancel', onTouchEnd, { passive: true });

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
