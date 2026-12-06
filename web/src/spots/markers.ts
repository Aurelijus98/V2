// Nuotraukų markeriai kaip GPU simboliai (be DOM): apskritos miniatiūros, klasteriai su naujausia nuotrauka ir skaičiumi
import type { Map as MLMap, GeoJSONSource, MapLayerMouseEvent } from 'maplibre-gl';
import type { Feature, FeatureCollection, Point } from 'geojson';
import type { SpotLite } from './store';

const PX = 2, SIZE = 60, R = 25; // css px; piešiama 2× raiška
const CLUSTER_PX = 56, CLUSTER_MAX_Z = 15;
const registry = new Map<number, SpotLite>();
const loading = new Set<string>();

function drawMarker(img: CanvasImageSource | null, color: string, selected = false) {
  const s = SIZE * PX, c = document.createElement('canvas'); c.width = c.height = s;
  const g = c.getContext('2d')!, cx = s / 2, cy = s / 2 - 2 * PX, r = R * PX;
  g.shadowColor = 'rgba(0,0,0,.55)'; g.shadowBlur = 8 * PX; g.shadowOffsetY = 3 * PX;
  g.fillStyle = selected ? '#ffcf5a' : '#fff';
  g.beginPath(); g.arc(cx, cy, r, 0, Math.PI * 2); g.fill();
  g.shadowColor = 'transparent';
  g.save(); g.beginPath(); g.arc(cx, cy, r - 3 * PX, 0, Math.PI * 2); g.clip();
  g.fillStyle = color; g.fillRect(0, 0, s, s);
  if (img) {
    const iw = (img as any).width, ih = (img as any).height, k = Math.max((2 * r) / iw, (2 * r) / ih);
    g.drawImage(img, cx - (iw * k) / 2, cy - (ih * k) / 2, iw * k, ih * k);
  }
  g.restore();
  return g.getImageData(0, 0, s, s);
}

function drawBadge(count: number) {
  const label = count >= 1000 ? (count / 1000).toFixed(1).replace(/\.0$/, '') + 'k' : String(count);
  const font = `600 ${11 * PX}px Inter, system-ui, sans-serif`;
  const meas = document.createElement('canvas').getContext('2d')!; meas.font = font;
  const w = Math.max(21, Math.ceil(meas.measureText(label).width / PX + 12)), h = 21, pad = 2;
  const c = document.createElement('canvas'); c.width = (w + pad * 2) * PX; c.height = (h + pad * 2) * PX;
  const g = c.getContext('2d')!; g.scale(PX, PX); g.translate(pad, pad);
  const r = h / 2;
  g.beginPath(); g.moveTo(r, 0); g.lineTo(w - r, 0); g.arc(w - r, r, r, -Math.PI / 2, Math.PI / 2);
  g.lineTo(r, h); g.arc(r, r, r, Math.PI / 2, Math.PI * 1.5); g.closePath();
  g.fillStyle = '#ff4d6d'; g.fill(); g.lineWidth = 2; g.strokeStyle = '#fff'; g.stroke();
  g.font = font; g.fillStyle = '#fff'; g.textAlign = 'center'; g.textBaseline = 'middle';
  g.fillText(label, w / 2, h / 2 + .5);
  return g.getImageData(0, 0, c.width, c.height);
}

async function loadThumb(url: string): Promise<ImageBitmap | null> {
  try { const r = await fetch(url, { mode: 'cors' }); if (!r.ok) return null; return await createImageBitmap(await r.blob()); }
  catch { return null; }
}

type Vec = [number, number, number];
const toVec = (lon: number, lat: number): Vec => {
  const a = lon * Math.PI / 180, b = lat * Math.PI / 180;
  return [Math.cos(b) * Math.cos(a), Math.cos(b) * Math.sin(a), Math.sin(b)];
};
const norm = (v: Vec): Vec => { const l = Math.hypot(v[0], v[1], v[2]) || 1; return [v[0] / l, v[1] / l, v[2] / l]; };
const ang = (a: Vec, b: Vec) => Math.atan2(
  Math.hypot(a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]),
  a[0] * b[0] + a[1] * b[1] + a[2] * b[2]);
const toLngLat = (v: Vec): [number, number] =>
  [Math.atan2(v[1], v[0]) * 180 / Math.PI, Math.asin(Math.max(-1, Math.min(1, v[2]))) * 180 / Math.PI];
const thetaDeg = (z: number) => (360 * CLUSTER_PX) / (512 * Math.pow(2, z));

function buildClusters(fc: FeatureCollection<Point, SpotLite>, z: number) {
  const th = thetaDeg(z) * Math.PI / 180;
  const groups: { sum: Vec; vecs: Vec[]; ns: number[]; top: number }[] = [];
  const feats = [...fc.features].sort((a, b) => a.properties.n - b.properties.n);
  for (const f of feats) {
    const [lon, lat] = f.geometry.coordinates, v = toVec(lon, lat), n = f.properties.n;
    let hit: (typeof groups)[number] | null = null;
    for (const g of groups) if (ang(v, norm(g.sum)) < th) { hit = g; break; }
    if (hit) { hit.sum = [hit.sum[0] + v[0], hit.sum[1] + v[1], hit.sum[2] + v[2]]; hit.vecs.push(v); hit.ns.push(n); hit.top = Math.max(hit.top, n); }
    else groups.push({ sum: v, vecs: [v], ns: [n], top: n });
  }
  const out: Feature<Point>[] = [], hidden = new Set<number>();
  for (const g of groups) {
    if (g.ns.length < 2) continue;
    const cen = norm(g.sum);
    let maxAng = 0; for (const v of g.vecs) maxAng = Math.max(maxAng, ang(v, cen));
    const ez = Math.max(z + 1, Math.min(16, Math.ceil(Math.log2(thetaDeg(0) / Math.max(maxAng * 180 / Math.PI, .01)))));
    out.push({ type: 'Feature', geometry: { type: 'Point', coordinates: toLngLat(cen) },
      properties: { count: g.ns.length, top: g.top, ez, key: Math.min(...g.ns) } });
    for (const n of g.ns) hidden.add(n);
  }
  return { out, hidden };
}

export interface MarkerLayer {
  setData(fc: FeatureCollection<Point, SpotLite>): void;
  add(f: SpotLite, lon: number, lat: number): void;
  select(n: number | null): void;
  onClick(cb: (s: SpotLite, lngLat: [number, number]) => void): void;
}

export function createMarkers(map: MLMap): MarkerLayer {
  let data: FeatureCollection<Point, SpotLite> = { type: 'FeatureCollection', features: [] };
  let clickCb: (s: SpotLite, ll: [number, number]) => void = () => {};
  let bucket = -1;

  map.on('styleimagemissing', e => {
    const id = e.id;
    if (id.startsWith('cb:')) { map.addImage(id, drawBadge(+id.slice(3)), { pixelRatio: PX }); return; }
    if (!/^p[s]?:/.test(id) || loading.has(id)) return;
    const sel = id.startsWith('ps:'), n = +id.split(':')[1], spot = registry.get(n);
    if (!spot) return;
    loading.add(id);
    map.addImage(id, drawMarker(null, spot.color, sel), { pixelRatio: PX }); // iškart – spalvos placeholder
    loadThumb(spot.thumb).then(bmp => { if (bmp && map.hasImage(id)) { map.updateImage(id, drawMarker(bmp, spot.color, sel)); bmp.close(); } });
  });

  const recluster = (force = false) => {
    const src = map.getSource('spots') as GeoJSONSource | undefined;
    const csrc = map.getSource('spot-clusters-src') as GeoJSONSource | undefined;
    if (!src || !csrc) return;
    const z = Math.min(CLUSTER_MAX_Z, Math.max(0, Math.floor(map.getZoom())));
    if (!force && z === bucket) return;
    bucket = z;
    const { out, hidden } = buildClusters(data, z);
    csrc.setData({ type: 'FeatureCollection', features: out });
    src.setData({ type: 'FeatureCollection', features: data.features.map(f =>
      ({ ...f, properties: { ...f.properties, cl: hidden.has(f.properties.n) ? 1 : 0 } })) });
  };

  const addLayers = () => {
    if (map.getSource('spots')) return;
    map.addSource('spots', { type: 'geojson', data: { type: 'FeatureCollection', features: [] } });
    map.addSource('spot-clusters-src', { type: 'geojson', data: { type: 'FeatureCollection', features: [] } });
    const size = (k: any = 1) => ['interpolate', ['linear'], ['zoom'], 0, ['*', 0.62, k], 4, ['*', 0.8, k], 12, k] as any; // zoom – tik viršutiniame lygyje
    map.addLayer({ id: 'spot-clusters', type: 'symbol', source: 'spot-clusters-src',
      layout: { 'icon-image': ['concat', 'p:', ['to-string', ['get', 'top']]], 'icon-allow-overlap': true, 'icon-ignore-placement': true,
        'icon-size': size(['interpolate', ['linear'], ['get', 'count'], 2, 1.05, 50, 1.3]) } });
    map.addLayer({ id: 'spot-cluster-badge', type: 'symbol', source: 'spot-clusters-src',
      layout: { 'icon-image': ['concat', 'cb:', ['to-string', ['get', 'count']]], 'icon-offset': [17, -19],
        'icon-allow-overlap': true, 'icon-ignore-placement': true } });
    map.addLayer({ id: 'spot-points', type: 'symbol', source: 'spots', filter: ['==', ['get', 'cl'], 0],
      layout: { 'icon-image': ['concat', 'p:', ['to-string', ['get', 'n']]], 'icon-allow-overlap': true, 'icon-size': size(),
        'icon-anchor': 'center' } });
    map.addLayer({ id: 'spot-selected', type: 'symbol', source: 'spots', filter: ['==', ['get', 'n'], -1],
      layout: { 'icon-image': ['concat', 'ps:', ['to-string', ['get', 'n']]], 'icon-allow-overlap': true, 'icon-ignore-placement': true,
        'icon-size': size(1.25) } });

    for (const id of ['spot-points', 'spot-selected']) map.on('click', id, (e: MapLayerMouseEvent) => {
      const f = e.features![0]; const p = f.properties as any;
      clickCb(registry.get(+p.n) ?? p, (f.geometry as Point).coordinates as [number, number]);
    });
    const expand = (e: MapLayerMouseEvent) => {
      const f = e.features![0];
      map.easeTo({ center: (f.geometry as Point).coordinates as [number, number], zoom: Math.min(+f.properties!.ez + 0.3, 16), duration: 900 });
    };
    map.on('click', 'spot-clusters', expand);
    map.on('click', 'spot-cluster-badge', expand);
    const hitLayers = ['spot-points', 'spot-clusters', 'spot-cluster-badge', 'spot-selected'];
    let hoverT = 0, hovered = false;
    map.on('mousemove', e => {
      if (map.isMoving() || map.isZooming() || e.originalEvent.buttons) return;
      const now = performance.now();
      if (now - hoverT < 80) return;
      hoverT = now;
      const hit = map.queryRenderedFeatures(e.point, { layers: hitLayers }).length > 0;
      if (hit !== hovered) { hovered = hit; map.getCanvas().style.cursor = hit ? 'pointer' : ''; }
    });
    recluster(true);
  };
  if (map.isStyleLoaded()) addLayers(); else map.once('style.load', addLayers);
  map.on('style.load', addLayers);
  map.on('zoomend', () => recluster());

  return {
    setData(fc) { data = fc; for (const f of fc.features) registry.set(f.properties.n, f.properties); recluster(true); },
    add(s, lon, lat) {
      registry.set(s.n, s);
      data = { ...data, features: [...data.features, { type: 'Feature', id: s.n, geometry: { type: 'Point', coordinates: [lon, lat] }, properties: s }] };
      recluster(true);
    },
    select(n) { if (map.getLayer('spot-selected')) map.setFilter('spot-selected', ['==', ['get', 'n'], n ?? -1]); },
    onClick(cb) { clickCb = cb; },
  };
}
