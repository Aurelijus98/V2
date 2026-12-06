// Pastatų šešėliai ant žemės (MapLibre neturi cast-shadows fill-extrusion'ams).
// Lengvas sprendimas: iš matomų pastatų pėdsakų suskaičiuojam Saulės projekcijos šešėlių poligonus
// (pastumtas pėdsakas + tik „nugarinių“ kraštų keturkampiai) ir piešiam vienu fill sluoksniu PO pastatais.
// Vienas sluoksnis = persidengimai nesusumuojami → tolygus šešėlis. Perskaičiuojama tik po judėjimo / pakitus Saulei.
import type { Map as MLMap } from 'maplibre-gl';
import type { LightState } from '../three/landmarks';

const MIN_ZOOM = 14.6, MAX_FEATURES = 5000, MAX_LEN = 220; // m – ilgio riba žemoje Saulėje
type Ring = [number, number][];

export function createShadows(map: MLMap) {
  let sun = { az: 180, alt: 45 }, lastKey = '', timer: number | undefined;
  const empty = { type: 'FeatureCollection' as const, features: [] as any[] };

  const ensureLayer = () => {
    if (map.getLayer('building-shadows')) return true;
    const ext = map.getStyle().layers.find(l => l.type === 'fill-extrusion');
    if (!ext) return false;
    if (!map.getSource('shadows')) map.addSource('shadows', { type: 'geojson', data: empty, tolerance: 0.3, buffer: 16 });
    map.addLayer({ id: 'building-shadows', type: 'fill', source: 'shadows', minzoom: MIN_ZOOM - 0.4,
      paint: { 'fill-color': '#141a2c', 'fill-opacity': 0, 'fill-antialias': true } }, ext.id); // po pastatais
    return true;
  };

  function compute() {
    if (!ensureLayer()) return;
    const src = map.getSource('shadows') as any;
    const z = map.getZoom();
    if (z < MIN_ZOOM - 0.4 || sun.alt <= 0.3) { src.setData(empty); lastKey = ''; return; }
    const ext = map.getStyle().layers.find(l => l.type === 'fill-extrusion') as any;
    const feats: any[] = map.querySourceFeatures(ext.source, { sourceLayer: ext['source-layer'], filter: ext.filter });
    const R = Math.PI / 180, lat0 = map.getCenter().lat;
    const kLon = 1 / (111320 * Math.cos(lat0 * R)), kLat = 1 / 110540;
    const tanAlt = Math.tan(Math.max(sun.alt, 1) * R);
    // šešėlio kryptis – priešinga Saulei
    const ux = -Math.sin(sun.az * R), uy = -Math.cos(sun.az * R);
    const polys: Ring[][] = [];
    let n = 0;
    for (const f of feats) {
      if (n++ > MAX_FEATURES) break;
      const p = f.properties as any;
      const h = +(p.height ?? p.render_height ?? 8), h0 = +(p.min_height ?? p.render_min_height ?? 0);
      if (!(h > 1) || h0 >= h) continue;
      const L = Math.min(h / tanAlt, MAX_LEN), L0 = Math.min(h0 / tanAlt, MAX_LEN);
      const dx = ux * L * kLon, dy = uy * L * kLat, dx0 = ux * L0 * kLon, dy0 = uy * L0 * kLat;
      const g = f.geometry as any;
      const rings: Ring[] = g.type === 'Polygon' ? [g.coordinates[0]] : g.type === 'MultiPolygon' ? g.coordinates.map((c: any) => c[0]) : [];
      for (const ring of rings) {
        if (ring.length < 4) continue;
        polys.push([ring.map(([x, y]) => [x + dx, y + dy] as [number, number])]);           // stogo projekcija
        if (h0 > 0) polys.push([ring.map(([x, y]) => [x + dx0, y + dy0] as [number, number])]);
        for (let i = 0; i < ring.length - 1; i++) {                                           // šoninės sienos
          const [ax, ay] = ring[i], [bx, by] = ring[i + 1];
          polys.push([[[ax + dx0, ay + dy0], [bx + dx0, by + dy0], [bx + dx, by + dy], [ax + dx, ay + dy], [ax + dx0, ay + dy0]]]);
        }
      }
    }
    src.setData({ type: 'Feature', properties: {}, geometry: { type: 'MultiPolygon', coordinates: polys } });
  }

  function paint() {
    if (!map.getLayer('building-shadows')) return;
    // švelnėja auksinę valandą, išnyksta Saulei leidžiantis
    const a = sun.alt, fadeIn = Math.min(1, Math.max(0, (a - 0.3) / 5)), golden = Math.max(0, 1 - Math.abs(a - 5) / 7);
    const op = 0.34 * fadeIn * (1 - 0.35 * golden);
    map.setPaintProperty('building-shadows', 'fill-opacity', ['interpolate', ['linear'], ['zoom'], MIN_ZOOM - 0.4, 0, MIN_ZOOM + 0.4, op]);
    map.setPaintProperty('building-shadows', 'fill-color', golden > 0.3 ? '#2a1e2e' : '#141a2c'); // šiltesnis šešėlis saulėlydyje
  }

  const schedule = (delay = 120) => { clearTimeout(timer); timer = window.setTimeout(compute, delay); };
  map.on('moveend', () => schedule());
  map.on('sourcedata', e => { if ((e as any).isSourceLoaded && (e as any).sourceDataType !== 'metadata' && (e as any).sourceId !== 'shadows' && map.getZoom() >= MIN_ZOOM - 0.4) schedule(400); });
  map.on('style.load', () => { lastKey = ''; schedule(500); });

  return {
    setSun(l: LightState) {
      sun = { az: l.sunAz, alt: l.sunAlt };
      paint();
      const key = Math.round(l.sunAz) + ':' + Math.round(l.sunAlt * 2);   // ~0.5° žingsnis
      if (key !== lastKey) { lastKey = key; schedule(60); }
    },
  };
}
