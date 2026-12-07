// Photo markers as GPU symbols (no DOM): single spots are round photo thumbnails, clusters are one bubble with the count inside.
// Clustering never runs on the main thread:
//  • API mode: vector tiles clustered by PostGIS (/tiles/spots/{z}/{x}/{y}); the phone loads only what is on screen.
//  • Offline mode: MapLibre's GeoJSON clustering (Supercluster in a web worker).
import type { Map as MLMap, GeoJSONSource, ExpressionSpecification, MapGeoJSONFeature } from 'maplibre-gl';
import type { Feature, FeatureCollection, Point } from 'geojson';
import type { SpotLite } from './store';

export type MapSource = { kind: 'tiles'; url: string } | { kind: 'geojson'; data: FeatureCollection<Point, SpotLite> };
export type Selected = { n: number; id: string; thumb: string; color: string; lon: number; lat: number };

const PX = 2, SIZE = 60, R = 25; // css px; drawn at 2× resolution
const MAX_IMAGES = 500;           // marker bitmaps kept in the GPU sprite atlas (~57 KB each)
const TILE_MAX_Z = 16;            // must match spots_tile max_z: from here every spot is its own feature

function drawMarker(img: CanvasImageSource | null, color: string, selected = false) {
  const s = SIZE * PX, c = document.createElement('canvas'); c.width = c.height = s;
  const g = c.getContext('2d')!, cx = s / 2, cy = s / 2 - 2 * PX, r = R * PX;
  g.shadowColor = 'rgba(0,0,0,.55)'; g.shadowBlur = 8 * PX; g.shadowOffsetY = 3 * PX;
  g.fillStyle = selected ? '#ffcf5a' : '#fff';
  g.beginPath(); g.arc(cx, cy, r, 0, Math.PI * 2); g.fill();
  g.shadowColor = 'transparent';
  g.save(); g.beginPath(); g.arc(cx, cy, r - 3 * PX, 0, Math.PI * 2); g.clip();
  g.fillStyle = color || '#888'; g.fillRect(0, 0, s, s);
  if (img) {
    const iw = (img as any).width, ih = (img as any).height, k = Math.max((2 * r) / iw, (2 * r) / ih);
    g.drawImage(img, cx - (iw * k) / 2, cy - (ih * k) / 2, iw * k, ih * k);
  }
  g.restore();
  return g.getImageData(0, 0, s, s);
}

// Cluster label, identical to the CLUSTER_LABEL expression below (it names the sprite image): 7 · 42 · 1.2k · 35k
export const clusterLabel = (c: number) => c >= 10000 ? Math.round(c / 1000) + 'k' : c >= 1000 ? Math.round(c / 100) / 10 + 'k' : String(c);

// One bubble with the number inside (no photo + separate badge): warm accent like the + button, size grows with the count.
function drawCluster(label: string) {
  const digits = label.length, d = digits <= 1 ? 34 : digits === 2 ? 38 : digits === 3 ? 44 : 50; // css px
  const halo = 5, s = (d + halo * 2 + 6) * PX, c = document.createElement('canvas'); c.width = c.height = s;
  const g = c.getContext('2d')!; g.scale(PX, PX);
  const cx = s / PX / 2, cy = cx - 1, r = d / 2;
  // soft outer ring: separates bubbles from busy satellite imagery and the night globe alike
  g.beginPath(); g.arc(cx, cy, r + halo, 0, Math.PI * 2); g.fillStyle = 'rgba(255,170,90,.28)'; g.fill();
  g.save();
  g.shadowColor = 'rgba(0,0,0,.45)'; g.shadowBlur = 6; g.shadowOffsetY = 2;
  const grad = g.createLinearGradient(cx - r, cy - r, cx + r, cy + r);
  grad.addColorStop(0, '#ffd76e'); grad.addColorStop(1, '#ff8a5b');
  g.beginPath(); g.arc(cx, cy, r, 0, Math.PI * 2); g.fillStyle = grad; g.fill();
  g.restore();
  g.lineWidth = 2; g.strokeStyle = 'rgba(255,255,255,.95)'; g.stroke();
  g.font = `700 ${digits >= 4 ? 13 : 15}px Inter, system-ui, sans-serif`;
  g.fillStyle = '#1b1206'; g.textAlign = 'center'; g.textBaseline = 'middle';
  g.fillText(label, cx, cy + 0.5);
  return g.getImageData(0, 0, c.width, c.height);
}

async function loadThumb(url: string): Promise<ImageBitmap | null> {
  try { const r = await fetch(url, { mode: 'cors' }); if (!r.ok) return null; return await createImageBitmap(await r.blob()); }
  catch { return null; }
}

// Cluster size: tiles carry `count`, GeoJSON clusters carry `point_count`; single spots have neither.
const COUNT: ExpressionSpecification = ['coalesce', ['get', 'count'], ['get', 'point_count'], 1];
// The image id carries everything needed to draw it (n | colour | thumbnail URL), so no global registry of all spots is needed.
const IMG = (pre: string): ExpressionSpecification =>
  ['concat', pre, ['to-string', ['get', 'n']], '|', ['coalesce', ['get', 'color'], ''], '|', ['coalesce', ['get', 'thumb'], '']];
const imgId = (pre: string, p: any) => `${pre}${p.n}|${p.color ?? ''}|${p.thumb ?? ''}`;
const CLUSTER_LABEL: ExpressionSpecification = ['case',
  ['>=', COUNT, 10000], ['concat', ['to-string', ['round', ['/', COUNT, 1000]]], 'k'],
  ['>=', COUNT, 1000], ['concat', ['to-string', ['/', ['round', ['/', COUNT, 100]], 10]], 'k'],
  ['to-string', COUNT]];
const countOf = (p: any) => +(p.count ?? p.point_count ?? 1);
const fc = (features: Feature<Point>[] = []): FeatureCollection<Point> => ({ type: 'FeatureCollection', features });

export interface MarkerLayer {
  setSource(src: MapSource): void;
  add(f: SpotLite, lon: number, lat: number): void;
  select(s: Selected | null): void;
  onClick(cb: (s: SpotLite, lngLat: [number, number]) => void): void;
}

export function createMarkers(map: MLMap): MarkerLayer {
  let source: MapSource | null = null;
  let clickCb: (s: SpotLite, ll: [number, number]) => void = () => {};
  const local: Feature<Point>[] = [];   // spots added in this session (tiles are cached for up to a minute)
  let selected: Feature<Point> | null = null;
  const images = new Map<string, number>(); // our sprite images → last time they were requested (LRU)
  const loading = new Set<string>();

  map.on('styleimagemissing', e => {
    const id = e.id;
    if (id.startsWith('cc:')) { map.addImage(id, drawCluster(id.slice(3)), { pixelRatio: PX }); images.set(id, performance.now()); return; }
    const pre = id.startsWith('ps:') ? 'ps:' : id.startsWith('p:') ? 'p:' : '';
    if (!pre || loading.has(id) || map.hasImage(id)) return;
    const [, colorRaw, ...rest] = id.slice(pre.length).split('|'); // n | colour | thumbnail URL
    const thumb = rest.join('|'), color = colorRaw || '#556677';
    loading.add(id);
    images.set(id, performance.now());
    map.addImage(id, drawMarker(null, color, pre === 'ps:'), { pixelRatio: PX }); // colour placeholder at once
    if (thumb) loadThumb(thumb).then(bmp => {
      loading.delete(id);
      if (bmp && map.hasImage(id)) map.updateImage(id, drawMarker(bmp, color, pre === 'ps:'));
      bmp?.close();
    }); else loading.delete(id);
  });

  // Drop sprite images that are off screen once there are too many, so GPU memory stays flat however far you browse.
  const LAYERS = ['spot-clusters', 'spot-points', 'spot-local', 'spot-selected'];
  let lastTrim = 0;
  map.on('idle', () => {
    if (images.size <= MAX_IMAGES || performance.now() - lastTrim < 2000) return;
    lastTrim = performance.now();
    const visible = new Set<string>();
    for (const f of map.queryRenderedFeatures({ layers: LAYERS.filter(l => map.getLayer(l)) }) as MapGeoJSONFeature[]) {
      const p = f.properties, c = countOf(p);
      if (f.layer.id === 'spot-clusters') visible.add('cc:' + clusterLabel(c));
      else visible.add(imgId(f.layer.id === 'spot-selected' ? 'ps:' : 'p:', p));
    }
    const old = [...images.entries()].filter(([id]) => !visible.has(id)).sort((a, b) => a[1] - b[1]);
    for (const [id] of old.slice(0, images.size - Math.floor(MAX_IMAGES * 0.8))) {
      images.delete(id); loading.delete(id);
      if (map.hasImage(id)) map.removeImage(id);
    }
  });

  const size = (k: any = 1) => ['interpolate', ['linear'], ['zoom'], 0, ['*', 0.62, k], 4, ['*', 0.8, k], 12, k] as any; // zoom only at the top level

  const addLayers = () => {
    if (!source || !styleReady || map.getSource('spots')) return;
    if (source.kind === 'tiles') {
      map.addSource('spots', { type: 'vector', tiles: [source.url], minzoom: 0, maxzoom: TILE_MAX_Z });
    } else {
      map.addSource('spots', { type: 'geojson', data: source.data, cluster: true, clusterRadius: 56, clusterMaxZoom: 15 });
    }
    map.addSource('spot-local', { type: 'geojson', data: fc(local) });
    map.addSource('spot-sel', { type: 'geojson', data: fc(selected ? [selected] : []) });
    const sl = source.kind === 'tiles' ? { 'source-layer': 'spots' } : {};
    map.addLayer({ id: 'spot-clusters', type: 'symbol', source: 'spots', ...sl, filter: ['>', COUNT, 1],
      layout: { 'icon-image': ['concat', 'cc:', CLUSTER_LABEL], 'icon-allow-overlap': true, 'icon-ignore-placement': true,
        // numbers must stay readable on the globe, so clusters shrink less than photos when zoomed out
        'icon-size': ['interpolate', ['linear'], ['zoom'], 0, 0.82, 4, 0.92, 12, 1], 'symbol-sort-key': COUNT } } as any); // bigger clusters on top
    map.addLayer({ id: 'spot-points', type: 'symbol', source: 'spots', ...sl, filter: ['==', COUNT, 1],
      layout: { 'icon-image': IMG('p:'), 'icon-allow-overlap': true, 'icon-size': size(), 'icon-anchor': 'center' } } as any);
    map.addLayer({ id: 'spot-local', type: 'symbol', source: 'spot-local',
      layout: { 'icon-image': IMG('p:'), 'icon-allow-overlap': true, 'icon-ignore-placement': true, 'icon-size': size() } });
    map.addLayer({ id: 'spot-selected', type: 'symbol', source: 'spot-sel',
      layout: { 'icon-image': IMG('ps:'), 'icon-allow-overlap': true, 'icon-ignore-placement': true, 'icon-size': size(1.25) } });

  };

  // One click handler for all marker layers: the topmost marker wins (no double open when a selected pin overlaps its tile copy).
  const CLICK_ORDER = ['spot-selected', 'spot-local', 'spot-points', 'spot-clusters'];
  map.on('click', async e => {
    const layers = CLICK_ORDER.filter(l => map.getLayer(l));
    const f = layers.length ? map.queryRenderedFeatures(e.point, { layers })[0] : undefined;
    if (!f) return;
    const p = f.properties as any, center = (f.geometry as Point).coordinates as [number, number];
    if (countOf(p) === 1 && f.layer.id !== 'spot-clusters') {
      clickCb({ n: +p.n, id: p.id, thumb: p.thumb, color: p.color }, center);
      return;
    }
    let zoom = p.ez != null ? +p.ez + 0.3 : map.getZoom() + 2;
    if (p.cluster_id != null) zoom = await (map.getSource('spots') as GeoJSONSource).getClusterExpansionZoom(p.cluster_id).then(z => z + 0.3, () => zoom);
    map.easeTo({ center, zoom: Math.min(zoom, TILE_MAX_Z + 0.3), duration: 900 });
  });
  let hoverT = 0, hovered = false;
  map.on('mousemove', e => {
    if (map.isMoving() || map.isZooming() || e.originalEvent.buttons) return;
    const now = performance.now();
    if (now - hoverT < 80) return;
    hoverT = now;
    const layers = LAYERS.filter(l => map.getLayer(l));
    const hit = layers.length > 0 && map.queryRenderedFeatures(e.point, { layers }).length > 0;
    if (hit !== hovered) { hovered = hit; map.getCanvas().style.cursor = hit ? 'pointer' : ''; }
  });
  // style.load may fire before the store answers, and isStyleLoaded() is false while tiles stream in, so track it ourselves
  let styleReady = !!(map as any).style?._loaded;
  map.on('style.load', () => { styleReady = true; addLayers(); });

  const point = (p: object, lon: number, lat: number): Feature<Point> => ({ type: 'Feature', geometry: { type: 'Point', coordinates: [lon, lat] }, properties: p as any });

  return {
    setSource(src) { source = src; addLayers(); },
    add(s, lon, lat) {
      if (source?.kind === 'geojson') {
        source.data = { ...source.data, features: [...source.data.features, point(s, lon, lat) as Feature<Point, SpotLite>] };
        (map.getSource('spots') as GeoJSONSource | undefined)?.setData(source.data);
      } else {
        local.push(point({ n: s.n, id: s.id, thumb: s.thumb, color: s.color }, lon, lat));
        (map.getSource('spot-local') as GeoJSONSource | undefined)?.setData(fc(local));
      }
    },
    select(s) {
      selected = s ? point({ n: s.n, id: s.id, thumb: s.thumb, color: s.color }, s.lon, s.lat) : null; // be id paspaudus ant pažymėto burbulo būdavo „Photo not found“
      (map.getSource('spot-sel') as GeoJSONSource | undefined)?.setData(fc(selected ? [selected] : []));
    },
    onClick(cb) { clickCb = cb; },
  };
}
