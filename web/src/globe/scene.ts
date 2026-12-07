import maplibregl, { type Map as MLMap, type LayerSpecification, type StyleSpecification } from 'maplibre-gl';
import { layers as pmLayers, namedFlavor } from '@protomaps/basemaps';
import { Protocol } from 'pmtiles';
import * as SunCalc from 'suncalc';
import type { LightState } from '../three/landmarks';
import { subsolarPoint, sunAltAz } from './sun';
import { createDayNight } from './daynight';
import { createNightStyle, type NightStyle } from './nightstyle';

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
      { id: 'buildings-3d', type: 'fill-extrusion', source: 'protomaps', 'source-layer': 'buildings', minzoom: 13.5,
        // be „building:part=no“ kontūrų (pvz. Eifelio bokšto 330 m dėžė virš tikrų dalių) ir adresų taškų
        filter: ['all', ['==', ['geometry-type'], 'Polygon'], ['!=', ['get', 'kind'], 'address'], ['!=', ['coalesce', ['get', 'kind_detail'], ''], 'no']],
        paint: { 'fill-extrusion-height': ['interpolate', ['linear'], ['zoom'], 13.5, 0, 14.5, ['coalesce', ['get', 'height'], 8]],
          'fill-extrusion-base': ['interpolate', ['linear'], ['zoom'], 13.5, 0, 14.5, ['coalesce', ['get', 'min_height'], 0]], 'fill-extrusion-color': '#e6e3dc' } },
      ...keep,
    ],
  };
}

// virš z12.9 naktį tamsina ne uždanga, o pats palydovas (raster-brightness-max, žr. satB): uždanga perduoda tamsinimą per z12.9–13.3
// Juostos tamsumas – spalvos alfa (objekto savybė be zoom), o permatomumas – grynai zoom išraiška. NE ['*', zoom…, ['get','o']]:
// tokią sudėtinę išraišką MapLibre apskaičiuoja pagal PLYTELĖS zoom; pakreipus GeoJSON plytelė būna z15+ → permatomumas 0 →
// pakreiptame vaizde naktis dingdavo (šviesūs laukai prie kameros, šviesios Alpės).
const NIGHT_BAND_COLOR: any = ['rgba', 4, 10, 38, ['get', 'o']];
// z12.9–13.3 uždanga nyksta, o palydovas tuo pat tamsėja (satB): kreivės parinktos, kad bendras tamsumas nešokinėtų
const nightBandsOpacity = (k: number): any => ['interpolate', ['linear'], ['zoom'], 3.5, 0, 5.5, k, 12.9, k, 13.1, 0.85 * k, 13.3, 0];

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
  /** Priartinus: palydovas po keliais/pastatais (hibridas) arba švarus vektorinis žemėlapis */
  isSatellite(): boolean;
  setSatellite(on: boolean): void;
  /** Naujas GeoJSON/vektorinis šaltinis, piešiamas į reljefo RTT (pvz. maršruto linija): jo pakeitimai perpiešia reljefo plyteles. */
  addRttSource(id: string): void;
}

export function createGlobe(container: string): Globe {
  // Drobė piešiama tikra ekrano raiška (Retina / 4K / Windows 125–150 % – ryškus tekstas ir linijos), iki 2× ir ~8.3M px (4K).
  // Jei GPU nespėja (judinant žemėlapį kadrai lėti), adaptivePixelRatio() žingsniais mažina raišką ir įsimena ją šiam ekranui.
  const area = innerWidth * innerHeight, isDesktop = area > 1.1e6;
  const nativeDpr = Math.min(devicePixelRatio || 1, 2, Math.max(1, Math.sqrt(8.3e6 / area)));
  const prFloor = Math.min(nativeDpr, isDesktop ? 1 : 1.5);
  const prKey = `vm-pr:${devicePixelRatio}:${screen.width}x${screen.height}`;
  const dpr = (() => {
    try {
      const s = JSON.parse(localStorage.getItem(prKey) || 'null');
      if (s && Date.now() - s.t < 7 * 864e5 && s.pr >= prFloor) return Math.min(nativeDpr, s.pr); // po savaitės patikrinam iš naujo
    } catch { /* privatus režimas */ }
    return nativeDpr;
  })();
  // Reljefo RTT: plytelė dengia (1024 >> rttShift)…2× tiek CSS px; tekstūra = mažiausia skalė × dpr → ≥1 tekselis/ekrano px.
  // Kiekis – pagal VRAM biudžetą (RGBA + gylio buferis ≈ 8 B/tekselį): mobilus ~150 MB, PC ~360 MB.
  const rttShift = isDesktop && dpr <= 1.25 ? 1 : 2;
  const rttSize = Math.min(isDesktop ? 1024 : 2048, Math.ceil((1024 >> rttShift) * dpr / 128) * 128 * 2);
  const rttPool = Math.max(16, Math.min(isDesktop ? 64 : 40, Math.floor((isDesktop ? 360 : 150) * 1048576 / (rttSize * rttSize * 8))));
  const rttLimit = rttPool - 2; // daugiau matomų plytelių nei telpa į RenderPool → kiekvieną kadrą viskas perpiešiama iš naujo
  const setRttShift = (ttm: any, shift: number) => {
    ttm._rttShift = shift;
    ttm.tileSize = 1024 >> shift;   // MapLibre: 512px DEM × 2^deltaZoom(1) = 1024
    ttm.deltaZoom = 1 + shift;      // DEM zoom = floor(zoom) − 2, kaip MapLibre numatytai
    // Protomaps maxzoom=15, DEM maxzoom=12 → virš z18 nebėra naujų duomenų, o RTT kitu atveju perpiešia FBO ties z19/z20
    ttm.maxzoom = 17 + shift;      // ≤ z19: žr. RTT_SRC_MINZ (GeoJSON sluoksniai turi būti ne daugiau kaip 13 zoom lygių žemiau)
    ttm._sourceTileCache = {};
  };
  // MapLibre Chrome/Android pagal nutylėjimą naudoja tik 1 Web Worker giją → išskaidom vektoriaus/DEM dekodavimą per 2–4 branduolius
  const cores = typeof navigator !== 'undefined' ? (navigator.hardwareConcurrency || 4) : 4;
  if (typeof (maplibregl as any).setWorkerCount === 'function')
    (maplibregl as any).setWorkerCount(Math.min(4, Math.max(2, Math.floor(cores / 2))));
  if (typeof (maplibregl as any).setMaxParallelImageRequests === 'function')
    (maplibregl as any).setMaxParallelImageRequests(isDesktop ? 16 : 12);
  const map = new maplibregl.Map({
    container,
    style: basemapStyle(),
    center: [15, 25], zoom: innerWidth < 640 ? 1.1 : 1.9, maxPitch: 80, bearingSnap: 0, hash: 'at',
    attributionControl: false,
    pixelRatio: dpr, fadeDuration: 300, maxTileCacheZoomLevels: 6, refreshExpiredTiles: false,
    canvasContextAttributes: { antialias: true, powerPreference: 'high-performance' },
  });
  map.touchZoomRotate.enableRotation();
  // Adaptyvi raiška: kadrų intervalai matuojami tik kol žemėlapis juda (ramus žemėlapis nepiešiamas). Jei judant mediana > 40 ms
  // (< 25 kadrų/s; ne 33 ms – iOS taupymo režimas ir Chrome Energy saver riboja iki 30 k/s), raiška mažinama po 0.25 iki prFloor
  // ir įsimenama šiam ekranui – stiprūs GPU lieka ryškūs, silpni – sklandūs.
  {
    let pr = dpr, samples: number[] = [], sum = 0, last = 0, quietUntil = performance.now() + 6000; // pirmos sek. – plytelių dekodavimas
    map.on('render', () => {
      const now = performance.now();
      if (pr <= prFloor || now < quietUntil || !map.isMoving()) { last = 0; return; }
      if (last && now - last < 1500) { samples.push(now - last); sum += now - last; } // ilgesnė pauzė – pirštas stovi, ne lėtas kadras
      last = now;
      if (samples.length < 90 && (sum < 3000 || samples.length < 8)) return; // 90 kadrų arba ≥3 s judėjimo (labai lėti GPU)
      samples.sort((a, b) => a - b);
      const med = samples[samples.length >> 1];
      samples = []; sum = 0;
      if (med <= 40) return;
      pr = Math.max(prFloor, Math.round((pr - 0.25) * 4) / 4);
      map.setPixelRatio(pr);
      quietUntil = now + 2000;
      try { localStorage.setItem(prKey, JSON.stringify({ pr, t: Date.now() })); } catch { /* privatus režimas */ }
    });
  }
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
  let dnStarted = false;
  let lastKey = '', lastLook = '', lastBandKey = '', lastBandT = 0;
  let lastBg = '', lastDusk = -1, lastNR = -1, lastNightVis = true;
  let lastSatB = -1;
  const hybridIds: string[] = []; // sluoksniai, rodomi tik palydovo (hibrido) režimu
  const vectorOnlyIds: string[] = []; // ir atvirkščiai: tik vektoriniu (keliai kaip linijų tinklas, takai, bėgiai, rodyklės, 2D pastatai)
  let glow: { id: string; day: number; night: number; color: number[] }[] = [];
  let lastGlow = -1, lastHill = -1;
  let satHybrid = (() => { try { return localStorage.getItem('vm-sat') === '1'; } catch { return false; } })();
  const applyHybrid = () => {
    for (const id of hybridIds) if (map.getLayer(id)) map.setLayoutProperty(id, 'visibility', satHybrid ? 'visible' : 'none');
    for (const id of vectorOnlyIds) if (map.getLayer(id)) map.setLayoutProperty(id, 'visibility', satHybrid ? 'none' : 'visible');
    // reljefo šešėliai skirti tik vektoriniam žemėlapiui: ant palydovo jie piešdavo baltą „miglą“ ant šlaitų (palydovas jau turi tikrus šešėlius)
    if (map.getLayer('hillshade')) map.setLayoutProperty('hillshade', 'visibility', satHybrid ? 'none' : 'visible');
    rttStyleDirty = true;
  };
  let rttStyleDirty = true, spriteDone = false;
  const rttSources = new Set<string>();
  let nightStyle: NightStyle | null = null;
  let bgId = '';
  let resolveReady!: () => void;
  const ready = new Promise<void>(r => (resolveReady = r));

  const starsEl = document.getElementById('stars');
  let starsHidden = false;
  const syncStars = (z: number) => {
    const hide = z >= 5.2;
    if (starsEl && hide !== starsHidden) {
      starsHidden = hide;
      starsEl.style.visibility = hide ? 'hidden' : '';
      if (!hide) starsEl.dispatchEvent(new Event('show'));
    }
  };
  // Dienos/nakties drobė: terminatorius piešiamas iškart, NASA GIBS mozaika (128 plytelės, ~48 MB VRAM) kraunasi fone ir tik kai
  // matomas gaublys (z < 6.5) – atidarius nuorodą arti miesto ar kalnų neblokuoja paleidimo ir nenaudoja tinklo/RAM.
  // Drobės šaltinis pats nepraneša apie pasikeitimą, todėl pažymim _dnDirty: jo prepare() įkelia tekstūrą ir išvalo reljefo RTT kešą
  // (anksčiau RTT plytelės rodė seną dieną/naktį tol, kol pajudindavai žemėlapį).
  const drawDN = (sp = subsolarPoint(time)) => {
    if (!renderDN) return;
    renderDN(sp);
    const src: any = map.getSource('daynight');
    if (src) { src._dnDirty = true; map.triggerRepaint(); }
  };
  const ensureDayNight = () => {
    if (dnStarted || map.getZoom() >= 6.5) return;
    dnStarted = true;
    try { renderDN = createDayNight(dnCanvas, () => drawDN()); }
    catch (e) { console.warn('day/night disabled', e); return; }
    lastKey = '';
    if (map.getLayer('daynight')) {
      rttStyleDirty = true;
      map.setLayoutProperty('daynight', 'visibility', 'visible');
    }
    update(true);
  };

  map.on('style.load', () => {
    syncStars(map.getZoom());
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
    const RTT_TYPES = new Set(['background', 'fill', 'line', 'raster', 'hillshade', 'color-relief']);
    const layers = map.getStyle().layers as LayerSpecification[];
    // Užtikrinam vieną RTT sluoksnių bloką (MapLibre RenderPool turi klaidą: jei tarp fill/line įsiterpia symbol, kešas visiškai neveikia)
    let lastRttIdx = -1;
    for (let i = 0; i < layers.length; i++) if (RTT_TYPES.has(layers[i].type)) lastRttIdx = i;
    const midSymbols: string[] = [];
    for (let i = 0; i < lastRttIdx; i++) if (layers[i].type === 'symbol') midSymbols.push(layers[i].id);
    const afterLastRtt = layers[lastRttIdx + 1]?.id;
    for (const id of midSymbols) map.moveLayer(id, afterLastRtt);

    // Vienpusio eismo rodyklės: simboliai piešiami virš 3D pastatų, todėl gatvių po/už pastatais rodyklės matėsi kiaurai stogus.
    // Žemėlapyje nuotraukoms jos nereikalingos (Apple Maps jų irgi nerodo) → išmetam.
    for (const l of map.getStyle().layers) if (l.type === 'symbol' && /one_?way|oneway/.test(l.id)) map.removeLayer(l.id);
    // Požeminių kelių ir takų (layer < 0, pvz. „Commodus passage“ po Koliziejumi) užrašai guli pastatų viduje: 3D sienos juos
    // uždengdavo per pusę ir raidės atrodė sulūžusios. Po žeme esančių gatvių pavadinimai žemėlapyje nuotraukoms nereikalingi.
    for (const l of map.getStyle().layers as any[]) {
      if (l.type !== 'symbol' || l['source-layer'] !== 'transportation_name') continue;
      const f = map.getFilter(l.id), above = ['>=', ['coalesce', ['get', 'layer'], 0], 0];
      map.setFilter(l.id, (f ? ['all', f, above] : above) as any);
    }
    const curLayers = map.getStyle().layers as LayerSpecification[];
    const firstSymbol = curLayers.find(l => l.type === 'symbol')?.id;

    // Palydovinis režimas: vektoriniai plotai aktyvūs tik nuo z11.5 (spėja užsikrauti prieš sat fade ties z13, bet neapkrauna GPU z0–z11)
    for (const l of curLayers) {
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
        const lay = (l.layout ?? {}) as any;
        if (lay['symbol-placement'] === 'line' || lay['symbol-placement'] === 'line-center') {
          // pakreiptame 3D vaizde gatvių pavadinimai seka gatvę, bet lieka stati ir neišsikraipę (nebeguli plokščiai ant žemės)
          map.setLayoutProperty(l.id, 'text-pitch-alignment', 'viewport');
          map.setLayoutProperty(l.id, 'text-max-angle', 30);
          map.setLayoutProperty(l.id, 'symbol-spacing', 420); // pakreipus tas pats pavadinimas nesikartoja kas kelis pastatus
        } else if (lay['text-field'] !== undefined && !/poi/.test(l.id)) {
          map.setLayoutProperty(l.id, 'text-padding', 4); // rajonų/vietovių užrašai nesigrūda vienas ant kito pakreipus
        }
        // toli (ant palydovo) – šviesus tekstas, arti (ant vektorinio žemėlapio) – originalios stiliaus spalvos
        if (!/road|street|poi|housenumber/.test(l.id)) {
          map.setPaintProperty(l.id, 'text-color', ['step', ['zoom'], '#f5f3ee', 12.5, '#3a3f4a']);
          map.setPaintProperty(l.id, 'text-halo-color', ['step', ['zoom'], 'rgba(0,0,0,0.7)', 12.5, 'rgba(255,255,255,0.9)']);
          map.setPaintProperty(l.id, 'text-halo-width', 1.2);
        }
      }
    }

    // Stiliaus rastrai (OpenFreeMap „natural_earth“ reljefo šešėliai) guli po nepermatomu palydovu: niekada nesimato,
    // bet kas paleidimą kraudavo ~33 plyteles ir kiekvieną kadrą piešdavo į RTT → išmetam.
    for (const l of curLayers) if (l.type === 'raster') map.removeLayer(l.id);

    // Gamtinis žemėlapis (kaip Apple Maps): visa žemės danga natūraliomis spalvomis – miškas, pievos, krūmynai, laukai, sodai, uolos,
    // nuobirynai, ledynai. Liberty ją piešė vos matomą (~30 %), o laukų ir uolų – visai, todėl laukai ir kalnai atrodė tušti.
    // Aišku, kas yra kas (ne kaip nuotraukoje), bet tikroviška ir be tuščių vietų; reljefą duoda 3D + šešėliai (hillshade).
    const naturalLayers: LayerSpecification[] = [];
    if (map.getSource('openmaptiles')) {
      const setP = (id: string, prop: string, v: any) => { if (map.getLayer(id)) map.setPaintProperty(id, prop as any, v); };
      const op = (far: number): any => ['interpolate', ['linear'], ['zoom'], 9, far, 13, 1]; // toli – švelniau (po palydovu vis tiek)
      setP('park', 'fill-color', '#cbe3b4'); setP('park', 'fill-opacity', op(0.6)); setP('park', 'fill-outline-color', 'rgba(110,160,95,0.45)');
      setP('landuse_residential', 'fill-color', '#ebe5dc');
      setP('landcover_wood', 'fill-color', ['match', ['get', 'subclass'], 'forest', '#a7c992', '#b0cf9b']); setP('landcover_wood', 'fill-opacity', op(0.6));
      setP('landcover_grass', 'fill-color', ['match', ['get', 'subclass'], ['scrub', 'shrubbery', 'heath'], '#c3d5a4', ['meadow', 'grassland', 'fell'], '#d6e7bf', '#cde4b6']);
      setP('landcover_grass', 'fill-opacity', op(0.5));
      setP('landcover_ice', 'fill-color', '#f3f7fa'); setP('landcover_ice', 'fill-opacity', 1);
      setP('landcover_sand', 'fill-color', '#f1e6c6');
      setP('water', 'fill-color', '#a3cbe8');
      const under = map.getLayer('landcover_wood') ? 'landcover_wood' : undefined; // miškas piešiamas virš laukų
      const extra: any[] = [
        { id: 'landcover_farmland', type: 'fill', source: 'openmaptiles', 'source-layer': 'landcover', filter: ['==', ['get', 'class'], 'farmland'],
          paint: { 'fill-color': ['match', ['get', 'subclass'], ['orchard', 'vineyard', 'plant_nursery'], '#dde4b3', '#ece6ca'], 'fill-opacity': op(0.5), 'fill-antialias': false } },
        { id: 'landcover_rock', type: 'fill', source: 'openmaptiles', 'source-layer': 'landcover', filter: ['==', ['get', 'class'], 'rock'],
          paint: { 'fill-color': ['match', ['get', 'subclass'], 'scree', '#d8d3ca', '#dfdbd4'], 'fill-opacity': op(0.5), 'fill-antialias': false } },
      ];
      for (const l of extra) { map.addLayer(l, under); naturalLayers.push(l); }
      // kalnų viršūnės su aukščiu – reljefas tampa „skaitomas“ (kas ten per kalnas, kiek aukštas)
      const peaks: any = { id: 'peaks', type: 'symbol', source: 'openmaptiles', 'source-layer': 'mountain_peak', minzoom: 11,
        filter: ['in', ['get', 'class'], ['literal', ['peak', 'volcano']]],
        layout: { 'icon-image': ['match', ['get', 'class'], 'volcano', 'volcano_11', 'mountain_11'], 'icon-size': 0.9,
          'text-field': ['case', ['has', 'ele'], ['concat', ['coalesce', ['get', 'name:latin'], ['get', 'name']], '\n', ['to-string', ['get', 'ele']], ' m'],
            ['coalesce', ['get', 'name:latin'], ['get', 'name']]],
          'text-font': ['Noto Sans Regular'], 'text-size': 11, 'text-anchor': 'top', 'text-offset': [0, 0.7], 'text-padding': 6,
          'symbol-sort-key': ['-', 0, ['coalesce', ['get', 'ele'], 0]] },
        paint: { 'text-color': '#5b4a3a', 'text-halo-color': 'rgba(255,255,255,0.9)', 'text-halo-width': 1.4 } };
      map.addLayer(peaks);
      naturalLayers.push(peaks);
    }

    const satTiles = ['https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'];
    const satPaint = (opacity: any) => ({ 'raster-saturation': 0.08, 'raster-contrast': 0.04, 'raster-fade-duration': 0,
      'raster-brightness-max': ['interpolate', ['linear'], ['zoom'], 0, 0.92, 6, 1], 'raster-opacity': opacity } as any);
    // Retina telefonai (drobė ≥1.5×): gaublio/žemyno mastelyje Esri 256px plytelės būdavo ištemptos 2×. Iki z6 naudojam tas pačias
    // plyteles vienu zoom detalesnes (128 CSS px = 2× ryškiau); toliau – įprastas (4× mažiau užklausų gatvių mastelyje).
    // z5–6 abu sluoksniai persidengia, todėl perjungiant niekada neprasišviečia tuščios vietos.
    const sat2x = dpr >= 1.5;
    // maxzoom 18 (~0.6 m/px): Esri z19 kaimo vietovėse dažnai grąžina pilką „Map data not yet available“ plytelę
    map.addSource('sat', { type: 'raster', tileSize: 256, maxzoom: 18, tiles: satTiles });
    map.addLayer({ id: 'sat', type: 'raster', source: 'sat', minzoom: sat2x ? 5 : 0,
      maxzoom: 14.35, // palydovas išsijungia iškart pasiekus opacity 0 – nebepumpuoja nematomų z15 plytelių ir nevalo RTT kešo
      paint: satPaint(['interpolate', ['linear'], ['zoom'], 13, 1, 14.3, 0]) }, firstSymbol);
    // Hibridas: tas pats palydovo vaizdas dar kartą – PO keliais, pastatais ir užrašais, ir nebeišnyksta. Viršutinis 'sat' z13–14.3
    // išnyksta ir atidengia kelius ant palydovo, o ne tuščią vektorinį žemėlapį (laukai, kalnai, miškai išlaiko tikrą tekstūrą).
    // Tas pats šaltinis → tos pačios plytelės, jokių papildomų užklausų iki z14. Vektoriniai plotai lieka apačioje kaip fonas, kol kraunasi.
    const hybridLayers: LayerSpecification[] = [];
    const firstRoad = curLayers.find(l => l.type === 'line' && /road|tunnel|bridge|highway|transport|rail|runway|taxiway|path/.test(l.id)
      && !/water|boundary|admin/.test(l.id))?.id ?? firstSymbol;
    map.addLayer({ id: 'sat-hi', type: 'raster', source: 'sat', minzoom: 12.9, layout: { visibility: satHybrid ? 'visible' : 'none' },
      paint: satPaint(1) }, firstRoad);
    hybridIds.length = 0; hybridIds.push('sat-hi');
    // Vanduo ant palydovo: tikra ežerų/upių tekstūra lieka, o plonas gilios mėlynos atspalvis (~30 %) paverčia drumstą, rudą ar saulės
    // atspindžių pilną vandenį švariu ir aiškiai atpažįstamu; upeliai – plona permatoma linija (matosi ir po medžiais). Naktį – naktinė paletė.
    for (const l of curLayers as any[]) {
      const fill = l.type === 'fill' && /^water$|water_?(area|polygon|body)|ocean|lake/.test(l.id) && !/pattern|shadow|label/.test(l.id);
      const line = l.type === 'line' && /waterway|river|stream|canal|water_line/.test(l.id) && !/tunnel|label|casing/.test(l.id);
      if ((!fill && !line) || !map.getLayer(l.id)) continue;
      const spec = { ...l, id: l.id + '-hi', minzoom: Math.max(12.9, l.minzoom ?? 0), layout: { ...l.layout, visibility: satHybrid ? 'visible' : 'none' },
        paint: fill ? { 'fill-color': '#2a6a98', 'fill-opacity': 0.3 } : { ...l.paint, 'line-color': '#3f86bf', 'line-opacity': 0.55, 'line-blur': 0.6 } };
      delete spec.metadata;
      map.addLayer(spec, firstRoad);
      hybridIds.push(spec.id);
      hybridLayers.push(spec);
    }
    // Foto režime viskas, kas fizinis (takai, bėgiai, stogai, vanduo), matosi pačioje nuotraukoje – vektorinis linijų tinklas ant jos
    // atrodė kaip vielinis karkasas. Vietoj jo – kaip tikroje aerofotografijoje: dieną vos matomos pagrindinės gatvės, naktį šviečia
    // gatvių žibintai (šiltos linijos, didesnės gatvės – ryškiau). Ryškumas/spalva keičiasi pagal tamsumą (update → glow).
    vectorOnlyIds.length = 0; glow = [];
    let afterRoad = false;
    for (const l of curLayers as any[]) {
      if (l.id === firstRoad) afterRoad = true;
      if (!afterRoad || l.type === 'fill-extrusion' || /boundary|admin|water/.test(l.id) || (l.layout?.visibility === 'none')) continue;
      if (l.type === 'line' || l.type === 'fill' || (l.type === 'symbol' && /arrow|oneway|one_way/.test(l.id))) vectorOnlyIds.push(l.id);
      if (l.type !== 'line' || !/road|bridge|highway|street/.test(l.id) || /casing|path|pedestrian|rail|track|service|tunnel|arrow|area|ferry|aeroway/.test(l.id)) continue;
      const major = /motorway|trunk|primary/.test(l.id), mid = /secondary|tertiary|major/.test(l.id);
      const spec: any = { id: l.id + '-glow', type: 'line', source: l.source, 'source-layer': l['source-layer'], filter: l.filter,
        minzoom: Math.max(12.9, l.minzoom ?? 0), ...(l.maxzoom != null ? { maxzoom: l.maxzoom } : {}),
        layout: { 'line-cap': 'round', 'line-join': 'round', visibility: satHybrid ? 'visible' : 'none' },
        paint: { 'line-color': '#fff6e8', 'line-opacity': 0, 'line-width': l.paint?.['line-width'] ?? 2,
          'line-blur': ['interpolate', ['linear'], ['zoom'], 13, 0.6, 16, 2, 19, 5] } };
      if (!spec['source-layer']) delete spec['source-layer'];
      if (!spec.filter) delete spec.filter;
      map.addLayer(spec, firstRoad);
      hybridIds.push(spec.id);
      glow.push({ id: spec.id, day: major ? 0.4 : mid ? 0.22 : 0, night: major ? 0.85 : mid ? 0.7 : 0.5,
        color: major ? [255, 212, 150] : mid ? [255, 196, 120] : [255, 178, 98] });
    }
    if (sat2x) {
      map.addSource('sat2x', { type: 'raster', tileSize: 128, maxzoom: 8, tiles: satTiles });
      map.addLayer({ id: 'sat2x', type: 'raster', source: 'sat2x', maxzoom: 6, paint: satPaint(1) }, firstSymbol);
    }

    // 3D reljefas (Mapterhorn: Copernicus GLO-30 + nacionaliniai LiDAR DTM, 512px WebP) + subtilus šešėliavimas vektoriniam žemėlapiui
    const demTiles = ['https://tiles.mapterhorn.com/{z}/{x}/{y}.webp'];
    const demAttr = '<a href="https://mapterhorn.com/attribution">© Mapterhorn</a>';
    // abu šaltiniai maxzoom=12, tileSize=512 → tie patys URL dalinasi naršyklės/SW kešu (4× mažiau užklausų nei 256px PNG, 2× ryškiau ir be dirbtinių SRTM „kalvų“ ant pastatų)
    map.addSource('dem', { type: 'raster-dem', encoding: 'terrarium', tiles: demTiles, tileSize: 512, maxzoom: 12, attribution: demAttr });
    map.addSource('dem-hs', { type: 'raster-dem', encoding: 'terrarium', tiles: demTiles, tileSize: 512, maxzoom: 12, attribution: demAttr });
    // po keliais (ne virš jų), spalvos keičiasi pagal paros laiką (update): dieną šilta šviesa/vėsūs šešėliai, naktį – be baltų „bangų“
    map.addLayer({ id: 'hillshade', type: 'hillshade', source: 'dem-hs', minzoom: 10,
      paint: { 'hillshade-exaggeration': ['interpolate', ['linear'], ['zoom'], 10, 0, 12, 0.5, 16, 0.4],
        'hillshade-shadow-color': '#565e72', 'hillshade-highlight-color': '#fffbf0', 'hillshade-accent-color': '#787c87' } }, firstRoad);
    if (!new URLSearchParams(location.search).has('noterrain')) {
      // exaggeration=1 (realus 1:1 aukštis): kalnai išlieka tikroviški, o lygumose/miestuose nebeišpučiami maži šlaitai ar krantai
      map.setTerrain({ source: 'dem', exaggeration: 1 });
      const terrain = (map as any).terrain;
      if (terrain) {
        // Ryškumas: MapLibre viena reljefo (RTT) plytelė dengia 1024–2048 CSS px – z1.8 gaublyje VISAS pasaulis buvo vienoje 640px
        // tekstūroje (≈6× ištemptas palydovas ir miestų šviesos). Smulkinam iki 256–512 (mobilus) / 512–1024 CSS px (PC), o tekstūrą
        // parenkam ≈1 tekselis ekrano pikseliui (žr. RenderPool žemiau). deltaZoom kompensuoja → DEM kraunamas iš to paties zoom kaip
        // anksčiau: 0 papildomų tinklo užklausų, tas pats DEM tikslumas tinklelio langelyje.
        if (terrain.tileManager) setRttShift(terrain.tileManager, rttShift);
        // 512px DEM: tinklelio langelis ≈4 DEM px (PC, kaip anksčiau) / 4–8 DEM px (mobilus, anksčiau 8) – plytelės mažesnės, tankis tas pats ar didesnis
        terrain.meshSize = isDesktop ? 32 : 16;
        // PC pelės judėjimas/drag/wheel: nenaudojam GPU drawCoords + gl.readPixels() (stabdo GPU konvejerį 20–80ms);
        // vietoj to akimirksniu randam tašką ant 3D reljefo CPU spinduliu (0.02ms), o tikslų GPU readPixels paliekam tik click'ui.
        let inHover = false, inClick = false, lastPcKey = '', lastPcVal: any = null;
        const mapEv = (map as any).handlers?._handlersById?.mapEvent;
        if (mapEv && !mapEv._fastHover) {
          mapEv._fastHover = true;
          for (const fn of ['mousemove', 'mouseover', 'mouseout'] as const) {
            const orig = mapEv[fn];
            if (typeof orig === 'function') mapEv[fn] = function (...a: any[]) { inHover = true; try { return orig.apply(this, a); } finally { inHover = false; } };
          }
          if (typeof mapEv.click === 'function') {
            const origClick = mapEv.click;
            mapEv.click = function (...a: any[]) { inClick = true; try { return origClick.apply(this, a); } finally { inClick = false; } };
          }
        }
        const origPc = terrain.pointCoordinate;
        if (typeof origPc === 'function') {
          terrain.pointCoordinate = function (p: any) {
            if (inHover) return null;
            const tr: any = (map as any).transform;
            const mt = tr._mercatorTransform;
            if (!inClick && !tr.isGlobeRendering && mt?.screenPointToMercatorCoordinateAtZ) {
              if (!mt.isPointOnMapSurface(p, null)) return null;
              let dz = 0;
              let mc = mt.screenPointToMercatorCoordinateAtZ(p, 0);
              if (!isFinite(mc.x) || !isFinite(mc.y) || mc.y <= 0 || mc.y >= 1) return null;
              const tz = tr.tileZoom;
              for (let i = 0; i < 3; i++) {
                const ev = this.getElevationForLngLatZoom(mc.toLngLat(), tz);
                if (typeof ev !== 'number' || !isFinite(ev)) break;
                const ndz = Math.max(-2000, Math.min(2000, ev - tr.elevation));
                if (Math.abs(ndz - dz) < 1) { dz = ndz; break; }
                dz += (ndz - dz) * 0.65;
                const next = mt.screenPointToMercatorCoordinateAtZ(p, dz);
                if (!isFinite(next.x) || !isFinite(next.y) || next.y <= 0 || next.y >= 1) break;
                mc = next;
              }
              mc.z = tr.elevation + dz;
              return mc;
            }
            const k = `${Math.round(p.x)}|${Math.round(p.y)}|${tr.center.lng.toFixed(6)}|${tr.center.lat.toFixed(6)}|${tr.zoom.toFixed(4)}|${tr.pitch.toFixed(2)}|${tr.bearing.toFixed(2)}`;
            if (k === lastPcKey) return lastPcVal;
            lastPcKey = k;
            return (lastPcVal = origPc.call(this, p));
          };
        }
      }
      // 1) TerrainTileManager LRU kešas: MapLibre ištrina iš kadro išėjusias plyteles iškart, nors jų RTT tekstūros vis dar gyvos VRAM'e.
      // Laikom paskutines 64 (PC) / 32 (mobilus) plyteles → slenkant atgal ar zoominant pirmyn/atgal gaunam 0ms VRAM kešo pataikymus!
      const tm = terrain?.tileManager;
      if (tm && !tm._lruPatched && typeof tm.update === 'function') {
        tm._lruPatched = true;
        const lru = new Map<string, any>();
        const maxKeep = rttPool;
        const origUpd = tm.update.bind(tm);
        const releaseTileRtt = (tile: any) => {
          const poolObj = (map as any).painter?.renderToTexture?.pool;
          if (poolObj && tile?.rtt?.length) {
            for (const r of tile.rtt) {
              const o = poolObj._objects?.[r?.id];
              if (o && o.stamp === r.stamp) o.stamp = -1;
            }
          }
        };
        tm.update = function (transform: any, ter: any) {
          for (const [k, tile] of lru) if (!this._tiles[k]) this._tiles[k] = tile;
          const snap = { ...this._tiles };
          origUpd(transform, ter);
          // Visos matomos plytelės turi tilpti į RenderPool. Gaublys z2–3 (matosi visas pusrutulis) ir stiprus pakreipimas telefone
          // duoda iki ~34 smulkių plytelių → tada 2× stambesnės; kai vėl tilptų – grįžtam prie smulkių (bandom ne dažniau kaip kas 0.5 s).
          // Ta pati z/x/y plytelė abiem režimais atrodo vienodai, todėl jos RTT kešas lieka galioti.
          const sh = this._rttShift, n = this._renderableTilesKeys.length, now = performance.now();
          if (n > rttLimit && sh > 0) {
            setRttShift(this, sh - 1); origUpd(transform, ter); this._rttRetry = now + 500;
          } else if (sh < rttShift && n * 3 <= rttLimit && now > (this._rttRetry || 0)) {
            setRttShift(this, sh + 1); origUpd(transform, ter);
            if (this._renderableTilesKeys.length > rttLimit) { setRttShift(this, sh); origUpd(transform, ter); }
            this._rttRetry = now + 500;
          }
          for (const k of this._renderableTilesKeys) {
            const tile = this._tiles[k];
            if (tile) { lru.delete(k); lru.set(k, tile); }
          }
          for (const k in snap) {
            if (!this._tiles[k] && snap[k]?.rtt?.length && !lru.has(k)) lru.set(k, snap[k]);
          }
          while (lru.size > maxKeep) {
            const oldest = lru.keys().next().value;
            if (oldest === undefined) break;
            const oldTile = lru.get(oldest);
            lru.delete(oldest);
            if (!this._tiles[oldest]) releaseTileRtt(oldTile);
          }
        };
        const origFreeRtt = tm.freeRtt.bind(tm);
        tm.freeRtt = function (tileID?: any) {
          for (const k in this._tiles) {
            const tile = this._tiles[k];
            if (!tileID || tile.tileID.equals(tileID) || tile.tileID.isChildOf(tileID) || tileID.isChildOf(tile.tileID)) releaseTileRtt(tile);
          }
          origFreeRtt(tileID);
          for (const tile of lru.values()) {
            if (!tileID || tile.tileID.equals(tileID) || tile.tileID.isChildOf(tileID) || tileID.isChildOf(tile.tileID)) {
              releaseTileRtt(tile);
              tile.rtt = [];
            }
          }
        };
      }
      // 2) Pusės raiškos reljefo gylio FBO (4× mažiau pikselių kas kadrą Android ir PC) + visiškas praleidimas plokščiame/gaublio vaizde.
      // u_depth shaderis skaito normalizuotomis UV (frag.xy*0.5+0.5), o skirtas tik simbolių paslėpimui už kalnų → vizualiai 100% identiška.
      const painter = (map as any).painter;
      if (terrain && painter?.drawFunctions?.terrainDepth && !painter._halfDepthPatched) {
        painter._halfDepthPatched = true;
        const origDepth = painter.drawFunctions.terrainDepth;
        const origGetFbo = terrain.getFramebuffer;
        const origDestroy = terrain.destroy;
        let inHalfDepth = false, depthCleared = false;
        terrain.destroy = function () {
          this._halfDepthFbo?.destroy();
          this._halfDepthTex?.destroy();
          this._halfDepthFbo = this._halfDepthTex = null;
          return origDestroy?.call(this);
        };
        terrain.getFramebuffer = function (type: string) {
          if (type === 'depth' && inHalfDepth) {
            // būtinai window.devicePixelRatio, ne map.getPixelRatio(): MapLibre drawDepth tuo pačiu dydžiu nustato viewport'ą.
            // Kitaip (telefone 2.625 ≠ 2) gylis užpildo tik dalį tekstūros ir žymekliai klaidingai slepiami „už reljefo“.
            const dw = Math.max(1, Math.round(painter.width / devicePixelRatio));
            const dh = Math.max(1, Math.round(painter.height / devicePixelRatio));
            if (this._halfDepthFbo && (this._halfDepthFbo.width !== dw || this._halfDepthFbo.height !== dh)) {
              this._halfDepthFbo.destroy();
              this._halfDepthTex?.destroy();
              this._halfDepthFbo = this._halfDepthTex = null;
            }
            if (!this._halfDepthFbo || this._fboDepthTexture !== this._halfDepthTex) {
              const ctx = painter.context, gl = ctx.gl;
              if (!this._halfDepthFbo) {
                const tex = gl.createTexture();
                ctx.activeTexture.set(gl.TEXTURE0);
                gl.bindTexture(gl.TEXTURE_2D, tex);
                gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
                gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
                gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
                gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
                gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, dw, dh, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
                const fbo = ctx.createFramebuffer(dw, dh, true, false);
                fbo.depthAttachment.set(ctx.createRenderbuffer(gl.DEPTH_COMPONENT16, dw, dh));
                fbo.colorAttachment.set(tex);
                this._halfDepthTex = { texture: tex, destroy() { gl.deleteTexture(tex); } };
                this._halfDepthFbo = fbo;
              }
              this._fboDepthTexture = this._halfDepthTex;
            }
            return this._halfDepthFbo;
          }
          return origGetFbo.call(this, type);
        };
        painter.drawFunctions.terrainDepth = function (p: any, ter: any) {
          if (ter !== terrain) return origDepth(p, ter);
          const tr = p.transform;
          const ow = p.width, oh = p.height;
          if (tr.pitch < 10 || tr.isGlobeRendering) {
            if (!depthCleared) {
              inHalfDepth = true;
              p.width = Math.max(1, Math.round(ow * 0.5));
              p.height = Math.max(1, Math.round(oh * 0.5));
              try {
                const fbo = ter.getFramebuffer('depth');
                p.context.bindFramebuffer.set(fbo.framebuffer);
                p.context.viewport.set([0, 0, fbo.width, fbo.height]);
                p.context.clear({ color: { r: 1, g: 1, b: 1, a: 1 }, depth: 1 });
                depthCleared = true;
              } finally {
                inHalfDepth = false;
                p.width = ow; p.height = oh;
                p.context.bindFramebuffer.set(null);
                p.context.viewport.set([0, 0, ow, oh]);
              }
            }
            return;
          }
          depthCleared = false;
          inHalfDepth = true;
          p.width = Math.max(1, Math.round(ow * 0.5));
          p.height = Math.max(1, Math.round(oh * 0.5));
          try { return origDepth(p, ter); }
          finally {
            inHalfDepth = false;
            p.width = ow; p.height = oh;
            p.context.viewport.set([0, 0, ow, oh]);
          }
        };
      }
      // 3) RenderPool: tekstūros dydis ir kiekis pagal VRAM biudžetą (žr. rttSize/rttPool); pernaudojam jau išvalytus (stamp<0) FBO,
      // tada auginam iki _size, ir tik užpildžius išstumiam seniausią LRU → 0 bereikalingų FBO alokacijų ir 0ms VRAM pataikymai!
      const pool = painter?.renderToTexture?.pool;
      if (pool) {
        pool._size = rttPool;
        if (!pool._objects?.length) pool._tileSize = Math.min(rttSize, painter.context.maxTextureSize || 2048);
        if (!pool._lruGrow && typeof pool._createObject === 'function') {
          pool._lruGrow = true;
          pool.getOrCreateFreeObject = function () {
            for (const o of this._objects) if (!o.inUse && o.stamp < 0) return o;
            if (this._objects.length < this._size) {
              const obj = this._createObject(this._objects.length);
              this._objects.push(obj);
              return obj;
            }
            for (const id of this._recentlyUsed) if (!this._objects[id].inUse) return this._objects[id];
            throw new Error('No free RenderPool available, call freeAllObjects() required!');
          };
        }
      }
      // MapLibre _terrainDataCallback valo RTT kešą dėl KIEKVIENO style/source įvykio – net simbolių (spots), dem, setLight/setSky/addImage!
      // Pakeičiam išmaniu filtru: RTT valom TIK kai pasikeičia realūs RTT sluoksniai ar jų šaltiniai.
      const mAny = map as any;
      if (mAny._terrainDataCallback && mAny.style) {
        mAny.style.off('data', mAny._terrainDataCallback);
        mAny._terrainDataCallback = (e: any) => {
          if (!mAny.terrain) return;
          if (e.dataType === 'style') {
            if (!spriteDone && mAny.style.imageManager?.isLoaded?.()) { spriteDone = true; rttStyleDirty = true; }
            if (rttStyleDirty) { rttStyleDirty = false; mAny.terrain.tileManager.freeRtt(); }
          } else if (e.dataType === 'source' && e.tile) {
            if (e.sourceId === 'dem' && !mAny._elevationFreeze) {
              mAny.transform.setMinElevationForCurrentTile(mAny.terrain.getMinTileElevationForLngLatZoom(mAny.transform.center, mAny.transform.tileZoom));
              if (mAny._centerClampedToGround)
                mAny.transform.setElevation(mAny.terrain.getElevationForLngLatZoom(mAny.transform.center, mAny.transform.tileZoom));
            }
            if (!rttSources.has(e.sourceId)) return;
            if (e.source?.type === 'image' || e.source?.type === 'canvas') mAny.terrain.tileManager.freeRtt();
            else {
              // „Ištemptos“ plytelės (GeoJSON naktis/sutemos, vektorinis žemėlapis virš z14) turi overscaledZ > canonical.z, o isChildOf
              // lygina overscaledZ – to paties ar žemesnio lygio reljefo plytelės nebūdavo išvalomos ir likdavo senos (pvz. pakreiptos
              // Alpės naktį be šešėlio, kol pajudini). Normalizuojam iki canonical lygio → išvalomos visos plytelės, kurias ji dengia.
              const id = e.tile.tileID;
              mAny.terrain.tileManager.freeRtt(id.overscaledZ > id.canonical.z ? id.scaledTo(id.canonical.z) : id);
            }
          }
        };
        mAny.style.on('data', mAny._terrainDataCallback);
      }
    }

    map.addSource('daynight', { type: 'canvas', canvas: dnCanvas, coordinates: WORLD, animate: false });
    const dnSrc: any = map.getSource('daynight');
    if (dnSrc && typeof dnSrc.prepare === 'function') {
      const origPrepare = dnSrc.prepare.bind(dnSrc);
      dnSrc.prepare = function () {
        const dirty = this._dnDirty && Object.keys(this.tiles || {}).length > 0;
        if (dirty) this._playing = true; // MapLibre tada perkelia drobę į tekstūrą
        origPrepare();
        if (dirty) { this._playing = false; this._dnDirty = false; (map as any).terrain?.tileManager?.freeRtt(); }
      };
    }
    map.addLayer({ id: 'daynight', type: 'raster', source: 'daynight', maxzoom: 6, layout: { visibility: 'none' },
      paint: { 'raster-opacity': ['interpolate', ['linear'], ['zoom'], 3.5, 1, 5.5, 0], 'raster-fade-duration': 0 } }, firstSymbol);

    // maxzoom ribos: be jų MapLibre kas kartą zoominant z14→z18 iš naujo pjausto pasaulinius GeoJSON į šimtus plytelių ir trina RTT kešą!
    // Bet ne žemiau RTT_SRC_MINZ: MapLibre šaltinio plytelę į reljefo plytelę perskaičiuoja per EXTENT(8192) >> Δz, tad kai reljefo plytelė
    // >13 zoom lygių detalesnė (iki z19), sluoksnis joje tiesiog nepiešiamas (pakreipus – artimos plytelės be nakties šešėlio).
    const RTT_SRC_MINZ = 19 - 13;
    map.addSource('night', { type: 'geojson', data: nightBands(subsolarPoint(time)), tolerance: 1, maxzoom: RTT_SRC_MINZ });
    map.addLayer({ id: 'night-bands', type: 'fill', source: 'night', minzoom: 3,
      // virš z13 (palydovas išnyksta) tamsumą perima vektorinio žemėlapio naktinė paletė – be uždangos keliai ir užrašai išlieka kontrastingi
      paint: { 'fill-color': NIGHT_BAND_COLOR, 'fill-antialias': false, 'fill-opacity': nightBandsOpacity(1) } }, firstSymbol);
    applyHybrid();

    // šiltas auksinės valandos atspalvis visam žemėlapiui (parkai/vanduo/keliai) ir naktinis kelių švytėjimas
    map.addSource('dusk', { type: 'geojson', maxzoom: RTT_SRC_MINZ, data: { type: 'Feature', properties: {}, geometry: { type: 'Polygon', coordinates: [[...WORLD, WORLD[0]]] } } as any });
    map.addLayer({ id: 'dusk-tint', type: 'fill', source: 'dusk', minzoom: 11, layout: { visibility: 'none' },
      paint: { 'fill-color': '#ff9a50', 'fill-opacity': 0, 'fill-antialias': false } }, firstSymbol);
    if (map.getSource('protomaps')) map.addLayer({ id: 'night-roads', type: 'line', source: 'protomaps', 'source-layer': 'roads', minzoom: 5, maxzoom: 14,
      filter: ['in', 'kind', 'highway', 'major_road'],
      layout: { 'line-cap': 'round', 'line-join': 'round', visibility: 'none' },
      paint: { 'line-color': '#ffb066', 'line-blur': 2.5,
        'line-width': ['interpolate', ['linear'], ['zoom'], 5, 0.7, 9, 1.8, 12, 3], 'line-opacity': 0 } }, firstSymbol);

    // Užregistruojam tik tuos šaltinius, kurie realiai piešiami į reljefo RTT tekstūras (ne spots/spot-clusters-src/dem)
    rttSources.clear();
    for (const l of map.getStyle().layers as LayerSpecification[]) {
      if (RTT_TYPES.has(l.type) && 'source' in l && typeof l.source === 'string') rttSources.add(l.source);
    }

    // Visi užrašai VIRŠ 3D pastatų (kaip Google/Apple 3D): po pastatais pakreiptame vaizde gatvių ir rajonų pavadinimus
    // dalinai uždengdavo priekiniai pastatai („Gl…uss…aat“), o POI taškas guli pastato viduje ir būdavo visai nematomas.
    // Opacity=1 (vieno praėjimo piešimas vietoje dviejų per z13.5–14.5 – aukštis ir taip tolygiai išauga nuo 0)
    for (const l of curLayers) if (l.type === 'fill-extrusion') {
      map.setPaintProperty(l.id, 'fill-extrusion-opacity', 1);
      map.setPaintProperty(l.id, 'fill-extrusion-vertical-gradient', true);
      map.moveLayer(l.id); // į viršų
    }
    for (const l of curLayers) if (l.type === 'symbol') map.moveLayer(l.id);
    for (const l of curLayers) if (l.type === 'symbol' && /country|continent|ocean|sea|state|region|place_city|capital|label_city|places_locality|places_country|places_region/.test(l.id)) map.moveLayer(l.id);

    // Naktinė paletė: dienos spalvos užfiksuojamos dabar (po visų pakeitimų aukščiau), naktį maišomos su tamsia kontrastinga palete
    nightStyle = createNightStyle(map, [...curLayers, ...hybridLayers, ...naturalLayers]);

    // Neblokuojam paleidimo NASA mozaika – žemėlapis paruoštas akimirksniu, o daynight kraunasi fone tik kai z < 6.5
    update(true);
    resolveReady();
    ensureDayNight();
  });

  // Pastatų spalva tolygiai pagal Saulės aukštį – ta pati kreivė kaip žemėlapio naktinės juostos, su šilta prieblandos spalva.
  // Naktį – tamsus „slate“, aukštesni pastatai šiek tiek šviesesni (kvartalai nesilieja į vieną siluetą); stogus išryškina mėnulio šviesa.
  // (Anksčiau ~10 % žemų pastatų atsitiktinai gaudavo rudą „langų“ spalvą – atrodė kaip klaida, pašalinta.)
  const darkness = (alt: number) => clamp01(Math.pow(clamp01(((3 - alt) / 1.5 + 1) / 14), 1.1)); // 0 diena … 1 naktis (kaip juostos)
  let lastPalette = '';
  function setBuildings(alt: number) {
    const d = darkness(alt), tw = Math.max(0, 1 - Math.abs(alt + 1) / 7) * (1 - d * 0.6); // prieblanda ~ +6…-8°
    const g0 = clamp01(1 - Math.abs(alt - 4.5) / 8);                                     // auksinė valanda – švelni smoothstep kreivė
    const gold = g0 * g0 * (3 - 2 * g0) * (1 - d);
    const tint = (c: number[], n: number[]) => hex(mix(mix(mix(c, [230, 176, 132], gold * 0.28), [222, 168, 128], tw * 0.4), n, d)); // diena → auksinė valanda → prieblanda → naktis
    const key = d.toFixed(2) + tw.toFixed(2) + gold.toFixed(2) + satHybrid; if (key === lastPalette) return; lastPalette = key;
    const h: any = ['coalesce', ['get', 'height'], ['get', 'render_height'], 8];
    // naktis: vektoriniame žemėlapyje – „slate“ mėlyna (dera su palete), ant palydovo – neutralūs tamsūs siluetai, kad nešauktų mėlyna
    const N = satHybrid ? [[26, 29, 36], [32, 36, 45], [40, 45, 56], [50, 56, 69]] : [[36, 43, 60], [43, 51, 71], [53, 62, 85], [66, 78, 104]];
    const c: any = ['interpolate', ['linear'], h, 0, tint([236, 233, 226], N[0]), 30, tint([220, 220, 224], N[1]),
      80, tint([196, 202, 214], N[2]), 200, tint([168, 178, 196], N[3])];
    for (const l of map.getStyle().layers) if (l.type === 'fill-extrusion') map.setPaintProperty(l.id, 'fill-extrusion-color', c);
  }

  function update(force = false) {
    if (!map.isStyleLoaded() && !force) return;
    const sp = subsolarPoint(time);
    // 0.1° ilgumos ≈ 24 s laiko ir < 1 ekrano px gaublyje: dienos/nakties drobė (ir visos RTT plytelės) perpiešiama kas ~24 s, ne kas 2.4 s
    const key = sp.lon.toFixed(1) + sp.lat.toFixed(2);
    if (renderDN && (force || key !== lastKey)) { lastKey = key; drawDN(sp); }
    if (force || key !== lastBandKey) {
      const now = performance.now();
      if (force || now - lastBandT > 120) { lastBandKey = key; lastBandT = now; (map.getSource('night') as any)?.setData(nightBands(sp)); }
    }
    const c = map.getCenter();
    const { alt, az } = sunAltAz(c.lat, c.lng, sp);
    const zz = map.getZoom();
    syncStars(zz);
    const gk = clamp01((8 - zz) / 2); // tolygus perėjimas į gaublį (z8→6), be spalvos šuolio
    const g0 = clamp01(1 - Math.abs(alt - 5) / 9) * (1 - gk);
    const day = clamp01((alt + 6) / 14) * (1 - gk) + gk, golden = g0 * g0 * (3 - 2 * g0);
    const lowZoom = zz < 8;
    const gkStep = Math.round(gk * 20);
    const look = (lowZoom ? 'g' + key : Math.round(alt * 2) + '|' + Math.round(az / 3)) + '|' + gkStep;
    const nightVis = !(zz > 9 && alt > 8);
    if (nightVis !== lastNightVis && map.getLayer('night-bands')) {
      lastNightVis = nightVis;
      rttStyleDirty = true;
      map.setLayoutProperty('night-bands', 'visibility', nightVis ? 'visible' : 'none');
    }
    if (force || look !== lastLook) {
      lastLook = look;
      setBuildings(alt);
      const d = darkness(alt), nk = clamp01((d - 0.35) / 0.5);
      const bg = hex(mix([232, 228, 220], [16, 20, 36], d));
      if (bgId && bg !== lastBg && map.getLayer(bgId)) { lastBg = bg; rttStyleDirty = true; map.setPaintProperty(bgId, 'background-color', bg); }
      const duskV = Math.round(0.085 * golden * (1 - d) * 200) / 200;
      if (duskV !== lastDusk && map.getLayer('dusk-tint')) {
        lastDusk = duskV;
        rttStyleDirty = true;
        map.setLayoutProperty('dusk-tint', 'visibility', duskV > 0 ? 'visible' : 'none');
        if (duskV > 0) map.setPaintProperty('dusk-tint', 'fill-opacity', ['interpolate', ['linear'], ['zoom'], 11.5, 0, 12.8, duskV]);
      }
      const nrV = Math.round(nk * 20) / 20;
      if (nrV !== lastNR && map.getLayer('night-roads')) {
        lastNR = nrV;
        rttStyleDirty = true;
        map.setLayoutProperty('night-roads', 'visibility', nrV > 0 ? 'visible' : 'none');
        if (nrV > 0) map.setPaintProperty('night-roads', 'line-opacity', ['interpolate', ['linear'], ['zoom'], 5, 0, 7, 0.38 * nrV, 11, 0.5 * nrV, 13, 0]);
      }
      // vektorinio žemėlapio naktinė paletė (keliai su kraštais, vanduo, parkai, ryškūs užrašai su tamsiu kontūru)
      if (nightStyle?.apply(clamp01((d - 0.2) / 0.6))) rttStyleDirty = true;
      // hibrido naktis: pats palydovas patamsinamas ir šiek tiek išblukinamas (mėnulio šviesa) – tekstūra lieka matoma, o keliai,
      // pastatai ir užrašai virš jo lieka ryškūs naktinės paletės spalvomis. Be papildomo užpildo sluoksnio (pigiau RTT plytelėms).
      const moonLit = (1 - moonK) / 0.22, satB = Math.round((1 - d * (0.7 - 0.1 * moonLit)) * 50) / 50;
      const hk = Math.round(d * 10) / 10;
      if (hk !== lastHill && map.getLayer('hillshade')) {
        lastHill = hk;
        rttStyleDirty = true;
        map.setPaintProperty('hillshade', 'hillshade-highlight-color', hex(mix([255, 251, 240], [34, 42, 60], hk)));
        map.setPaintProperty('hillshade', 'hillshade-shadow-color', hex(mix([86, 94, 114], [0, 0, 0], hk)));
        map.setPaintProperty('hillshade', 'hillshade-accent-color', hex(mix([120, 124, 135], [8, 10, 16], hk)));
      }
      const gk2 = satHybrid ? Math.round(clamp01((d - 0.25) / 0.5) * 20) / 20 : -2;
      if (gk2 !== lastGlow && satHybrid) {
        lastGlow = gk2;
        rttStyleDirty = true;
        for (const g of glow) if (map.getLayer(g.id)) {
          map.setPaintProperty(g.id, 'line-opacity', Math.round((g.day + (g.night - g.day) * gk2) * 100) / 100);
          map.setPaintProperty(g.id, 'line-color', hex(mix([255, 250, 240], g.color, gk2)));
        }
      }
      if (satB !== lastSatB && map.getLayer('sat-hi')) {
        lastSatB = satB;
        rttStyleDirty = true;
        map.setPaintProperty('sat-hi', 'raster-brightness-max', satB);
        map.setPaintProperty('sat-hi', 'raster-saturation', Math.round((0.08 - 0.4 * d) * 50) / 50);
        // viršutinis palydovas z13–14.3 dar matomas (išnyksta) – jis tamsinamas tiek pat, kitaip perėjimo juostoje naktis „pašviesėdavo“
        map.setPaintProperty('sat', 'raster-brightness-max', ['interpolate', ['linear'], ['zoom'], 0, 0.92, 6, 1, 12.9, 1, 13.1, 0.2 + 0.8 * satB, 13.3, satB]);
      }
      // mažame mastelyje – tikra Saulės kryptis atmosferai; dideliame – vietinė (pastatų apšvietimui)
      map.setLight({ anchor: 'map', position: lowZoom ? globeLightPosition(sp) : alt > 0 ? [1.5, az, Math.min(88, Math.max(20, 90 - alt))] : [1.5, (az + 180) % 360, 28], // naktį – „mėnulio“ šviesa iš viršaus
        // naktį šiek tiek stipresnė, labiau iš viršaus krentanti šviesa: stogai šviesesni už sienas → aiškios pastatų briaunos
        color: hex(mix(mix([176, 190, 224], [255, 255, 255], day), [255, 158, 96], golden)), intensity: 0.5 + 0.05 * day + 0.1 * golden + 0.14 * (1 - day) });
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
    if (k !== moonK && map.getLayer('night-bands')) { moonK = k; rttStyleDirty = true; map.setPaintProperty('night-bands', 'fill-opacity', nightBandsOpacity(k)); }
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
  map.on('moveend', e => { if ((e as any).navFrame) return; lastClampT = 0; queueClamp(); }); // navigacijos kadrams užtenka „move“ ritmo
  map.on('sourcedata', e => { if ((e as any).sourceId === 'dem' && (e as any).isSourceLoaded) queueClamp(); });
  // RTT kešą valom tik tikrose palydovo/daynight crossfade juostose (be 30× perpiešimo zoominant)
  const inFadeBand = (z: number) => (z >= 3.5 && z <= 5.5) || (z >= 12.85 && z <= 14.35);
  let lastRttZ = -1;
  const freeRtt = (force = false) => {
    const z = map.getZoom();
    if (!force && !inFadeBand(z) && !inFadeBand(lastRttZ)) return;
    if (!force && Math.abs(z - lastRttZ) < 0.35) return;
    lastRttZ = z;
    (map as any).terrain?.tileManager?.freeRtt?.();
  };
  map.on('zoom', () => {
    const z = map.getZoom();
    syncStars(z);
    if (z < 6.5) ensureDayNight();
    // žemiau z7 tolygiai atleidžiam pitch (rūkas); aukščiau – pastovus 80, be setPitch kick atleidus pirštus
    // Animacijos metu ribos nekerpam: tada setMaxPitch iššauna moveend, MapLibre ištrina skrydžio kameros būseną ir
    // flyTo iš gaublio „užstringa“ ~z1 (pvz. giliosios nuorodos ?spot= programėlėje). Kitaip – iškart; likusi – per moveend.
    const maxP = z < 7 ? Math.max(0, (z - 4) / 3) * 55 : 80;
    if (!map.isEasing() || map.getPitch() <= maxP) map.setMaxPitch(maxP);
    freeRtt(false);
  });
  map.on('moveend', () => { if (!map.isEasing()) { const z = map.getZoom(); map.setMaxPitch(z < 7 ? Math.max(0, (z - 4) / 3) * 55 : 80); } });
  map.on('zoomend', () => { const z = map.getZoom(); syncStars(z); if (z < 6.5) ensureDayNight(); if (inFadeBand(z) || inFadeBand(lastRttZ)) freeRtt(true); });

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

  let queued = false, lastMoveUpd = 0;
  const schedule = () => { if (queued) return; queued = true; requestAnimationFrame(() => { queued = false; update(); }); };
  map.on('moveend', e => { if (!(e as any).navFrame) schedule(); });
  map.on('move', () => {
    if (map.getZoom() <= 3.5) return;
    const now = performance.now();
    if (now - lastMoveUpd < 250) return;
    lastMoveUpd = now;
    schedule();
  });

  return {
    map, ready,
    getTime: () => time,
    setTime: d => { time = d; schedule(); },
    onTime: cb => listeners.push(cb),
    isSatellite: () => satHybrid,
    setSatellite: on => {
      satHybrid = on;
      try { localStorage.setItem('vm-sat', on ? '1' : '0'); } catch { /* privatus režimas */ }
      applyHybrid();
      lastLook = ''; lastGlow = -1; schedule(); // pastatų paletė ir gatvių šviesos priklauso nuo režimo
      map.triggerRepaint();
    },
    addRttSource: id => {
      rttSources.add(id);
      (map as any).terrain?.tileManager?.freeRtt();
      map.triggerRepaint();
    },
  };
}
