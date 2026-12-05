// Nuotraukų markeriai kaip GPU simboliai (be DOM): apskritos miniatiūros, klasteriai su naujausia nuotrauka ir skaičiumi
import type { Map as MLMap, GeoJSONSource, MapLayerMouseEvent } from 'maplibre-gl';
import type { FeatureCollection, Point } from 'geojson';
import type { SpotLite } from './store';
import { basemapName } from '../globe/scene';
const basemapFont = basemapName === 'protomaps' ? 'Noto Sans Medium' : 'Noto Sans Bold';

const PX = 2, SIZE = 60, R = 25; // css px; piešiama 2× raiška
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

async function loadThumb(url: string): Promise<ImageBitmap | null> {
  try { const r = await fetch(url, { mode: 'cors' }); if (!r.ok) return null; return await createImageBitmap(await r.blob()); }
  catch { return null; }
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

  map.on('styleimagemissing', e => {
    const id = e.id; if (!/^p[s]?:/.test(id) || loading.has(id)) return;
    const sel = id.startsWith('ps:'), n = +id.split(':')[1], spot = registry.get(n);
    if (!spot) return;
    loading.add(id);
    map.addImage(id, drawMarker(null, spot.color, sel), { pixelRatio: PX }); // iškart – spalvos placeholder
    loadThumb(spot.thumb).then(bmp => { if (bmp && map.hasImage(id)) { map.updateImage(id, drawMarker(bmp, spot.color, sel)); bmp.close(); } });
  });

  const addLayers = () => {
    if (map.getSource('spots')) return;
    map.addSource('spots', { type: 'geojson', data, cluster: true, clusterRadius: 56, clusterMaxZoom: 15,
      clusterProperties: { top: ['max', ['get', 'n']] } });
    const size = (k: any = 1) => ['interpolate', ['linear'], ['zoom'], 0, ['*', 0.62, k], 4, ['*', 0.8, k], 12, k] as any; // zoom – tik viršutiniame lygyje
    map.addLayer({ id: 'spot-clusters', type: 'symbol', source: 'spots', filter: ['has', 'point_count'],
      layout: { 'icon-image': ['concat', 'p:', ['to-string', ['get', 'top']]], 'icon-allow-overlap': true, 'icon-ignore-placement': true,
        'icon-size': size(['interpolate', ['linear'], ['get', 'point_count'], 2, 1.05, 50, 1.3]) } });
    map.addLayer({ id: 'spot-cluster-badge', type: 'circle', source: 'spots', filter: ['has', 'point_count'],
      paint: { 'circle-radius': 10.5, 'circle-color': '#ff4d6d', 'circle-stroke-color': '#fff', 'circle-stroke-width': 2,
        'circle-translate': [17, -19], 'circle-pitch-alignment': 'viewport' } });
    map.addLayer({ id: 'spot-cluster-count', type: 'symbol', source: 'spots', filter: ['has', 'point_count'],
      layout: { 'text-field': ['get', 'point_count_abbreviated'], 'text-font': [basemapFont], 'text-size': 11,
        'text-allow-overlap': true, 'text-ignore-placement': true },
      paint: { 'text-color': '#fff', 'text-translate': [17, -19] } });
    map.addLayer({ id: 'spot-points', type: 'symbol', source: 'spots', filter: ['!', ['has', 'point_count']],
      layout: { 'icon-image': ['concat', 'p:', ['to-string', ['get', 'n']]], 'icon-allow-overlap': true, 'icon-size': size(),
        'icon-anchor': 'center' } });
    map.addLayer({ id: 'spot-selected', type: 'symbol', source: 'spots', filter: ['==', ['get', 'n'], -1],
      layout: { 'icon-image': ['concat', 'ps:', ['to-string', ['get', 'n']]], 'icon-allow-overlap': true, 'icon-ignore-placement': true,
        'icon-size': size(1.25) } });

    for (const id of ['spot-points', 'spot-selected']) map.on('click', id, (e: MapLayerMouseEvent) => {
      const f = e.features![0]; const p = f.properties as any;
      clickCb(registry.get(+p.n) ?? p, (f.geometry as Point).coordinates as [number, number]);
    });
    map.on('click', 'spot-clusters', async (e: MapLayerMouseEvent) => {
      const f = e.features![0], src = map.getSource('spots') as GeoJSONSource;
      const z = await src.getClusterExpansionZoom(f.properties!.cluster_id);
      map.easeTo({ center: (f.geometry as Point).coordinates as [number, number], zoom: Math.min(z + 0.3, 16), duration: 900 });
    });
    for (const id of ['spot-points', 'spot-clusters', 'spot-selected']) {
      map.on('mouseenter', id, () => (map.getCanvas().style.cursor = 'pointer'));
      map.on('mouseleave', id, () => (map.getCanvas().style.cursor = ''));
    }
  };
  if (map.isStyleLoaded()) addLayers(); else map.once('style.load', addLayers);
  map.on('style.load', addLayers);

  const push = () => (map.getSource('spots') as GeoJSONSource | undefined)?.setData(data);
  return {
    setData(fc) { data = fc; for (const f of fc.features) registry.set(f.properties.n, f.properties); push(); },
    add(s, lon, lat) {
      registry.set(s.n, s);
      data = { ...data, features: [...data.features, { type: 'Feature', id: s.n, geometry: { type: 'Point', coordinates: [lon, lat] }, properties: s }] };
      push();
    },
    select(n) { if (map.getLayer('spot-selected')) map.setFilter('spot-selected', ['==', ['get', 'n'], n ?? -1]); },
    onClick(cb) { clickCb = cb; },
  };
}
