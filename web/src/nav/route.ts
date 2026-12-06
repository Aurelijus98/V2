// Maršrutai be Google: atvirasis Valhalla maršrutizatorius (OpenStreetMap duomenys).
// Eilė: VITE_ROUTING_URL → mūsų serverio /route (docker compose profilis „routing“) → viešas FOSSGIS Valhalla
// (tas pats, kurį naudoja openstreetmap.org; tinka demo/nedideliam srautui). Pirmas veikiantis įsimenamas.
export type Mode = 'pedestrian' | 'bicycle' | 'auto';
export type LngLat = [number, number];
export interface Step {
  type: number;          // Valhalla manevro tipas (žr. arrowFor)
  text: string;          // „Turn left onto Via Sacra.“
  verbal: string;        // balsui prieš manevrą
  street: string;
  at: number;            // koordinatės indeksas, kur manevras prasideda
  dist: number;          // m iki kito manevro
}
export interface Route { coords: LngLat[]; cum: number[]; dist: number; time: number; steps: Step[]; mode: Mode }

const PUBLIC = 'https://valhalla1.openstreetmap.de/route';
let preferred: string | null = null;

function candidates(server: boolean): string[] {
  const env = (import.meta.env.VITE_ROUTING_URL as string | undefined) || '';
  const list = [env, server ? new URL('./route', location.href).href : '', PUBLIC].filter(Boolean);
  if (preferred && list.includes(preferred)) return [preferred, ...list.filter(u => u !== preferred)];
  return list;
}

// Valhalla „polyline6“ (Google polyline algoritmas, 6 skaitmenų tikslumas)
export function decode6(s: string): LngLat[] {
  const out: LngLat[] = [];
  let i = 0, lat = 0, lon = 0;
  while (i < s.length) {
    for (const k of [0, 1]) {
      let shift = 0, res = 0, b: number;
      do { b = s.charCodeAt(i++) - 63; res |= (b & 0x1f) << shift; shift += 5; } while (b >= 0x20);
      const d = res & 1 ? ~(res >> 1) : res >> 1;
      if (k === 0) lat += d; else lon += d;
    }
    out.push([lon / 1e6, lat / 1e6]);
  }
  return out;
}

const R = 6371008.8, rad = Math.PI / 180;
export function dist(a: LngLat, b: LngLat) {
  const dLat = (b[1] - a[1]) * rad, dLon = (b[0] - a[0]) * rad;
  const x = Math.sin(dLat / 2) ** 2 + Math.cos(a[1] * rad) * Math.cos(b[1] * rad) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(x)));
}
export function bearing(a: LngLat, b: LngLat) {
  const y = Math.sin((b[0] - a[0]) * rad) * Math.cos(b[1] * rad);
  const x = Math.cos(a[1] * rad) * Math.sin(b[1] * rad) - Math.sin(a[1] * rad) * Math.cos(b[1] * rad) * Math.cos((b[0] - a[0]) * rad);
  return (Math.atan2(y, x) / rad + 360) % 360;
}

export class RouteError extends Error { constructor(msg: string, public code = 0) { super(msg); } }

export async function getRoute(from: LngLat, to: LngLat, mode: Mode, opts: { server: boolean; heading?: number | null; signal?: AbortSignal }): Promise<Route> {
  const start: any = { lat: from[1], lon: from[0] };
  if (opts.heading != null && mode !== 'pedestrian') { start.heading = Math.round(opts.heading); start.heading_tolerance = 60; }
  const q = { locations: [start, { lat: to[1], lon: to[0] }], costing: mode,
    costing_options: mode === 'bicycle' ? { bicycle: { bicycle_type: 'hybrid' } } : undefined,
    directions_options: { units: 'kilometers', language: 'en-US' } };
  const qs = '?json=' + encodeURIComponent(JSON.stringify(q)); // GET – be CORS „preflight“ užklausos
  let last: Error = new RouteError('Routing service unavailable');
  for (const base of candidates(opts.server)) {
    let r: Response;
    try { r = await fetch(base + qs, { signal: opts.signal ?? AbortSignal.timeout(15000) }); }
    catch (e: any) { if (e?.name === 'AbortError' && opts.signal?.aborted) throw e; last = new RouteError('Routing service unavailable'); continue; }
    const j: any = await r.json().catch(() => null);
    if (r.ok && j?.trip?.legs?.length) { preferred = base; return parse(j.trip, mode); }
    // tikra maršrutizatoriaus klaida (nėra kelio, per toli) – kito serverio nebandom
    if (j?.error_code) {
      const code = +j.error_code;
      throw new RouteError(code === 154 || code === 155 ? 'Too far for this travel mode' : code === 171 || code === 442 || code === 443 ? 'No route found between these points' : (j.error || 'No route'), code);
    }
    last = new RouteError(`Routing service error (${r.status})`);
  }
  throw last;
}

function parse(trip: any, mode: Mode): Route {
  const coords: LngLat[] = [], steps: Step[] = [];
  for (const leg of trip.legs) {
    const off = coords.length ? coords.length - 1 : 0;
    const c = decode6(leg.shape);
    coords.push(...(coords.length ? c.slice(1) : c));
    for (const m of leg.maneuvers) steps.push({ type: m.type, text: m.instruction || '', verbal: m.verbal_pre_transition_instruction || m.instruction || '',
      street: (m.street_names || m.begin_street_names || [])[0] || '', at: off + m.begin_shape_index, dist: (m.length || 0) * 1000 });
  }
  const cum = [0];
  for (let i = 1; i < coords.length; i++) cum.push(cum[i - 1] + dist(coords[i - 1], coords[i]));
  return { coords, cum, dist: (trip.summary?.length ?? cum[cum.length - 1] / 1000) * 1000, time: trip.summary?.time ?? 0, steps, mode };
}

/** Artimiausias maršruto taškas: segmento indeksas, atstumas iki linijos (m) ir nueitas atstumas maršrutu (m). */
export function snap(r: Route, p: LngLat, from = 0): { i: number; off: number; along: number; pt: LngLat } {
  const kx = Math.cos(p[1] * rad) * R * rad, ky = R * rad; // vietinė plokščia projekcija (m) – greita ir pakankamai tiksli
  let best = { i: 0, off: Infinity, along: 0, pt: r.coords[0] };
  const lo = Math.max(0, from - 5);
  for (let i = lo; i < r.coords.length - 1; i++) {
    const a = r.coords[i], b = r.coords[i + 1];
    const ax = (a[0] - p[0]) * kx, ay = (a[1] - p[1]) * ky, bx = (b[0] - p[0]) * kx, by = (b[1] - p[1]) * ky;
    const dx = bx - ax, dy = by - ay, L = dx * dx + dy * dy;
    const t = L ? Math.max(0, Math.min(1, -(ax * dx + ay * dy) / L)) : 0;
    const x = ax + t * dx, y = ay + t * dy, d = Math.hypot(x, y);
    if (d < best.off) best = { i, off: d, along: r.cum[i] + t * (r.cum[i + 1] - r.cum[i]), pt: [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])] };
    if (from && i > from + 400 && best.off < 30) break; // toliau tikrai ne mes
  }
  return best;
}

export const fmtDist = (m: number) => m < 950 ? `${Math.max(10, Math.round(m / 10) * 10)} m` : m < 9500 ? `${(m / 1000).toFixed(1)} km` : `${Math.round(m / 1000)} km`;
export const fmtTime = (s: number) => { const m = Math.max(1, Math.round(s / 60)); return m < 60 ? `${m} min` : `${Math.floor(m / 60)} h ${m % 60 ? (m % 60) + ' min' : ''}`.trim(); };

/** Manevro rodyklės pasukimas laipsniais (0 – tiesiai), arba specialūs ženklai. */
export function arrowFor(type: number): { rot: number; kind: 'arrow' | 'uturn' | 'flag' | 'round' } {
  switch (type) {
    case 4: case 5: case 6: return { rot: 0, kind: 'flag' };
    case 9: case 18: case 20: case 23: case 37: return { rot: 40, kind: 'arrow' };
    case 10: case 2: return { rot: 90, kind: 'arrow' };
    case 11: return { rot: 135, kind: 'arrow' };
    case 12: return { rot: 0, kind: 'uturn' };
    case 13: return { rot: 0, kind: 'uturn' };
    case 14: return { rot: -135, kind: 'arrow' };
    case 15: case 3: return { rot: -90, kind: 'arrow' };
    case 16: case 19: case 21: case 24: case 38: return { rot: -40, kind: 'arrow' };
    case 26: case 27: return { rot: 0, kind: 'round' };
    default: return { rot: 0, kind: 'arrow' };
  }
}
