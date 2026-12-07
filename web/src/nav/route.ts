// Maršrutai be Google: atvirasis Valhalla maršrutizatorius (OpenStreetMap duomenys).
// Eilė: VITE_ROUTING_URL → mūsų serverio /route (docker compose profilis „routing“) → viešas FOSSGIS Valhalla
// (tas pats, kurį naudoja openstreetmap.org; tinka demo/nedideliam srautui). Pirmas veikiantis įsimenamas.
// Transporto profiliai: pėsčiomis, dviračiu (miesto / plento / kalnų / el.), automobiliu, motociklu, mopedu,
// kemperiu ir sunkvežimiu – su aukščiu, pločiu, ilgiu, svoriu, ašies apkrova ir pavojingais kroviniais (žemi tiltai,
// svorio ribos ir draudimai sunkvežimiams apvažiuojami). Greičio ribos (limits.ts) ir valstybių sienos – iš tų pačių OSM duomenų.
import { keepTag, type EdgeInfo } from './limits';

export type Mode = 'pedestrian' | 'bicycle' | 'auto';
export type LngLat = [number, number];
export type VehicleKind = 'car' | 'motorcycle' | 'moped' | 'camper' | 'truck';
export type BikeType = 'hybrid' | 'road' | 'mountain' | 'ebike';
export interface Vehicle { kind: VehicleKind; height: number; width: number; length: number; weight: number; axleLoad: number; hazmat: boolean; maxSpeed: number }
export interface Avoid { tolls: boolean; highways: boolean; ferries: boolean; unpaved: boolean }
export interface Profile { mode: Mode; vehicle: Vehicle; bike: BikeType; avoid: Avoid }

export const VEHICLES: Record<VehicleKind, { icon: string; label: string; dims: boolean; base: Omit<Vehicle, 'kind'> }> = {
  car:        { icon: '🚗', label: 'Car',        dims: false, base: { height: 1.6, width: 1.9, length: 4.5, weight: 1.6, axleLoad: 0, hazmat: false, maxSpeed: 0 } },
  motorcycle: { icon: '🏍️', label: 'Motorcycle', dims: false, base: { height: 1.4, width: 0.9, length: 2.2, weight: 0.3, axleLoad: 0, hazmat: false, maxSpeed: 0 } },
  moped:      { icon: '🛵', label: 'Moped',      dims: false, base: { height: 1.3, width: 0.8, length: 1.9, weight: 0.15, axleLoad: 0, hazmat: false, maxSpeed: 45 } },
  camper:     { icon: '🚐', label: 'Camper',     dims: true,  base: { height: 3.2, width: 2.35, length: 7.5, weight: 3.5, axleLoad: 0, hazmat: false, maxSpeed: 100 } },
  truck:      { icon: '🚚', label: 'Truck',      dims: true,  base: { height: 4.0, width: 2.55, length: 16.5, weight: 40, axleLoad: 11.5, hazmat: false, maxSpeed: 90 } },
};
export const BIKES: Record<BikeType, { label: string }> = { hybrid: { label: 'City' }, road: { label: 'Road' }, mountain: { label: 'Mountain' }, ebike: { label: 'E-bike' } };
export const vehicleOf = (kind: VehicleKind): Vehicle => ({ kind, ...VEHICLES[kind].base });
export const defaultProfile = (): Profile => ({ mode: 'pedestrian', vehicle: vehicleOf('car'), bike: 'hybrid', avoid: { tolls: false, highways: false, ferries: false, unpaved: false } });
/** Važiuojančiųjų „lubos“: sunkvežimio greičio ribotuvas, kemperio ar mopedo didžiausias greitis (0 – nėra). */
export const vehicleCap = (p: Profile) => p.mode === 'auto' && ['moped', 'camper', 'truck'].includes(p.vehicle.kind) ? p.vehicle.maxSpeed || 0 : 0;

export interface Lane { dirs: number; valid: number; active: number }
export interface Step {
  type: number;          // Valhalla manevro tipas (žr. arrowFor)
  text: string;          // „Turn left onto Via Sacra.“
  verbal: string;        // balsui prieš manevrą
  street: string;
  at: number;            // koordinatės indeksas, kur manevras prasideda
  dist: number;          // m iki kito manevro
  ferry?: boolean;
  toll?: boolean;
  lanes?: Lane[];
}
export interface Admin { code: string; name: string }
export interface Crossing { at: number; from: Admin; to: Admin } // at – koordinatės indeksas
export interface Route {
  coords: LngLat[]; cum: number[]; dist: number; time: number; steps: Step[]; mode: Mode; profile: Profile;
  tolls: boolean; highways: boolean; ferry: boolean; restricted: boolean; admins: Admin[]; crossings: Crossing[]; router: string;
  stages: number; // >1 – ilga kelionė dviračiu/pėsčiomis, suplanuota etapais (serverio vienos užklausos riba)
}
export interface Limit { from: number; to: number; edge: EdgeInfo } // m nuo maršruto pradžios; riba – limitFor(edge, transportas, laikas)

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

function costingFor(p: Profile): { costing: string; costing_options: any } {
  const ferry = { use_ferry: p.avoid.ferries ? 0 : 0.5 };
  if (p.mode === 'pedestrian') return { costing: 'pedestrian', costing_options: { pedestrian: ferry } };
  if (p.mode === 'bicycle') {
    const e = p.bike === 'ebike';
    return { costing: 'bicycle', costing_options: { bicycle: { ...ferry, bicycle_type: e ? 'hybrid' : p.bike, ...(e ? { cycling_speed: 23, use_hills: 0.9 } : {}) } } };
  }
  const v = p.vehicle, a = p.avoid;
  const road: any = { ...ferry, use_tolls: a.tolls ? 0 : 0.5, use_highways: a.highways ? 0 : 0.5 };
  if (a.unpaved) road.exclude_unpaved = true;
  const dims = { height: v.height, width: v.width, length: v.length, weight: v.weight };
  switch (v.kind) {
    case 'motorcycle': return { costing: 'motorcycle', costing_options: { motorcycle: road } };
    case 'moped': return { costing: 'motor_scooter', costing_options: { motor_scooter: { ...ferry, top_speed: Math.max(20, Math.min(120, v.maxSpeed || 45)) } } };
    // kemperis iki ~7,5 t teisiškai nėra krovininis (HGV) – važiuoja kaip automobilis, bet su savo aukščiu, pločiu, ilgiu ir svoriu
    case 'camper': return { costing: 'auto', costing_options: { auto: { ...road, ...dims, ...(v.maxSpeed ? { top_speed: v.maxSpeed } : {}) } } };
    case 'truck': return { costing: 'truck', costing_options: { truck: { ...road, ...dims, axle_load: v.axleLoad, hazmat: v.hazmat, ...(v.maxSpeed ? { top_speed: v.maxSpeed } : {}) } } };
    default: return { costing: 'auto', costing_options: { auto: road } };
  }
}

type Opts = { server: boolean; heading?: number | null; signal?: AbortSignal };

export async function getRoute(from: LngLat, to: LngLat, p: Profile, opts: Opts): Promise<Route> {
  try { return await routeOnce([from, to], p, opts); }
  catch (e) {
    // Maršrutizatorius vienoje užklausoje dviračiui/pėsčiomis leidžia tik kelis šimtus km (viešame serveryje ~200–300).
    // Žmonės tūkstančius km numina – tad planuojam etapais per kelių koridorių ir sujungiam į vieną maršrutą.
    if (e instanceof RouteError && e.code === 154 && p.mode !== 'auto') return staged(from, to, p, opts, e);
    throw e;
  }
}

async function routeOnce(points: LngLat[], p: Profile, opts: Opts): Promise<Route> {
  const locs: any[] = points.map(([lon, lat]) => ({ lat, lon }));
  if (opts.heading != null && p.mode !== 'pedestrian') { locs[0].heading = Math.round(opts.heading); locs[0].heading_tolerance = 60; }
  const q = { locations: locs, ...costingFor(p), admin_crossings: true, turn_lanes: p.mode === 'auto',
    directions_options: { units: 'kilometers', language: 'en-US' } };
  const qs = '?json=' + encodeURIComponent(JSON.stringify(q)); // GET – be CORS „preflight“ užklausos
  let last: Error = new RouteError('Routing service unavailable');
  for (const base of candidates(opts.server)) {
    let r: Response;
    try { r = await fetch(base + qs, { signal: opts.signal ?? AbortSignal.timeout(25000) }); }
    catch (e: any) { if (e?.name === 'AbortError' && opts.signal?.aborted) throw e; last = new RouteError('Routing service unavailable'); continue; }
    const j: any = await r.json().catch(() => null);
    if (r.ok && j?.trip?.legs?.length) { preferred = base; return parse(j.trip, p, base); }
    // tikra maršrutizatoriaus klaida (nėra kelio, per toli) – kito serverio nebandom
    if (j?.error_code) throw new RouteError(j.error || 'No route', +j.error_code);
    last = new RouteError(`Routing service error (${r.status})`);
  }
  throw last;
}

const MAX_STAGED = 6000e3; // tiesia linija; toliau – tikrai kitas žemynas
async function staged(from: LngLat, to: LngLat, p: Profile, opts: Opts, e: RouteError): Promise<Route> {
  if (dist(from, to) > MAX_STAGED) throw e;
  // riba iš klaidos teksto („…max distance limit: 250000 meters“); jos tikrinamas atstumas – tiesiomis tarp taškų
  const lim = +(e.message.match(/(\d+)\s*m/)?.[1] || 0) || (p.mode === 'pedestrian' ? 100e3 : 200e3);
  const step = lim * 0.8;
  // koridorius: automobilio maršrutas be greitkelių (panašus į dviračio/pėsčiojo kryptį); jo nėra → kelio išvis nėra
  const corridor = await routeOnce([from, to], { ...p, mode: 'auto', vehicle: vehicleOf('car'), avoid: { ...p.avoid, highways: true, tolls: true } }, opts);
  const total = corridor.cum[corridor.cum.length - 1], pts: LngLat[] = [from];
  for (let d = step; d < total - step * 0.3; d += step) pts.push(pointAt(corridor, d));
  pts.push(to);
  if (pts.length > 40) throw e;
  // etapai lygiagrečiai (po 2 – neapkraunam viešo serverio)
  const legs: Route[] = new Array(pts.length - 1);
  let next = 0;
  await Promise.all([0, 1].map(async () => {
    while (next < legs.length) { const i = next++; legs[i] = await routeOnce([pts[i], pts[i + 1]], p, { ...opts, heading: i === 0 ? opts.heading : null }); }
  }));
  return merge(legs, p);
}
function pointAt(r: Route, d: number): LngLat {
  let i = 0; while (i < r.cum.length - 2 && r.cum[i + 1] < d) i++;
  const a = r.coords[i], b = r.coords[i + 1], seg = r.cum[i + 1] - r.cum[i] || 1, t = Math.max(0, Math.min(1, (d - r.cum[i]) / seg));
  return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
}
/** Etapai → vienas maršrutas: tarpiniai „atvykote“ išmetami, kito etapo „pradėkite“ tampa „tęskite“. */
function merge(legs: Route[], p: Profile): Route {
  const coords: LngLat[] = [], steps: Step[] = [], admins: Admin[] = [], crossings: Crossing[] = [];
  let time = 0, dst = 0;
  legs.forEach((l, k) => {
    const off = coords.length ? coords.length - 1 : 0;
    coords.push(...(coords.length ? l.coords.slice(1) : l.coords));
    l.steps.forEach((st, j) => {
      const last = j === l.steps.length - 1, first = j === 0;
      if (last && k < legs.length - 1 && st.type >= 4 && st.type <= 6) return;
      const s2 = { ...st, at: off + st.at };
      if (first && k > 0 && st.type >= 1 && st.type <= 3) { s2.type = 8; s2.text = s2.verbal = st.street ? `Continue on ${st.street}.` : 'Continue straight.'; }
      steps.push(s2);
    });
    for (const a of l.admins) if (!admins.some(b => b.code === a.code)) admins.push(a);
    for (const x of l.crossings) { const prev = crossings[crossings.length - 1]; if (!prev || prev.to.code !== x.to.code) crossings.push({ ...x, at: off + x.at }); } // ta pati siena dviejuose etapuose – vieną kartą
    time += l.time; dst += l.dist;
  });
  const cum = [0];
  for (let i = 1; i < coords.length; i++) cum.push(cum[i - 1] + dist(coords[i - 1], coords[i]));
  return { coords, cum, dist: dst, time, steps, mode: p.mode, profile: p, tolls: legs.some(l => l.tolls), highways: legs.some(l => l.highways), ferry: legs.some(l => l.ferry),
    restricted: legs.some(l => l.restricted), admins, crossings, router: legs[0].router, stages: legs.length };
}

function parse(trip: any, p: Profile, router: string): Route {
  const coords: LngLat[] = [], steps: Step[] = [], admins: Admin[] = [], crossings: Crossing[] = [];
  let tolls = false, highways = false, ferry = false, restricted = false;
  for (const leg of trip.legs) {
    const off = coords.length ? coords.length - 1 : 0;
    const c = decode6(leg.shape);
    coords.push(...(coords.length ? c.slice(1) : c));
    for (const m of leg.maneuvers) steps.push({ type: m.type, text: m.instruction || '', verbal: m.verbal_pre_transition_instruction || m.instruction || '',
      street: (m.street_names || m.begin_street_names || [])[0] || '', at: off + m.begin_shape_index, dist: (m.length || 0) * 1000,
      ferry: m.type === 28 || !!m.ferry || undefined, toll: !!m.toll || undefined,
      lanes: Array.isArray(m.lanes) && m.lanes.length > 1 ? m.lanes.map((l: any) => ({ dirs: +l.directions || 0, valid: +l.valid || 0, active: +l.active || 0 })) : undefined });
    const sm = leg.summary || {};
    tolls ||= !!sm.has_toll; highways ||= !!sm.has_highway; ferry ||= !!sm.has_ferry; restricted ||= !!sm.has_time_restrictions;
    const la: Admin[] = (sm.admins || []).map((a: any) => ({ code: String(a.country_code || '').toUpperCase(), name: a.country_text || a.country_code || '' }));
    for (const a of la) if (a.code && !admins.some(b => b.code === a.code)) admins.push(a);
    for (const x of sm.admin_crossings || []) {
      const f = la[x.from_admin_index], t = la[x.to_admin_index];
      if (f && t && f.code !== t.code) crossings.push({ at: off + (x.end_shape_index ?? x.begin_shape_index ?? 0), from: f, to: t });
    }
  }
  const cum = [0];
  for (let i = 1; i < coords.length; i++) cum.push(cum[i - 1] + dist(coords[i - 1], coords[i]));
  const ts = trip.summary || {};
  return { coords, cum, dist: (ts.length ?? cum[cum.length - 1] / 1000) * 1000, time: ts.time ?? 0, steps, mode: p.mode, profile: p,
    tolls: tolls || !!ts.has_toll, highways: highways || !!ts.has_highway, ferry: ferry || !!ts.has_ferry, restricted: restricted || !!ts.has_time_restrictions,
    admins, crossings, router, stages: 1 };
}

/** Kodėl maršruto nėra – žmonių kalba ir ką siūlyti (kitas žemynas, per toli pėsčiomis, šalia nėra kelių…). */
export function explain(e: RouteError, p: Profile, beeline: number): { title: string; text: string; offerDrive: boolean; direct: boolean } {
  const far = fmtDist(beeline), drive = p.mode !== 'auto';
  switch (e.code) {
    case 154: // tam transportui per toli (viešas serveris: pėsčiomis ~250 km, dviračiu ~500 km, mašina ~5000 km)
      return { title: 'Too far for road directions', text: `It's ${far} away, likely on another continent. Fly there on the globe instead.`, offerDrive: false, direct: true };
    case 170: case 442: case 443:
      return { title: 'No road leads there', text: beeline > 300e3 ? `It's ${far} away across the sea – no road connects you with this place.`
        : 'No road connects these places – it may be on an island or behind private roads.', offerDrive: drive, direct: true };
    case 171:
      return { title: 'No roads near the destination', text: 'This spot is off the road network – wilderness, water or private land. Follow the dashed straight line.', offerDrive: false, direct: true };
    default:
      return { title: 'No route', text: e.message || 'The route could not be calculated.', offerDrive: false, direct: e.code > 0 };
  }
}

/** Greičio ribų duomenys maršruto atkarpai [from, from+len] (m): Valhalla trace_attributes ant to paties maršruto („edge_walk“) –
 *  ženklas, kelio klasė, šalis, tankis, OSM kelio ID; tada tų kelių OSM žymos (sąlyginės ribos, sunkiesiems, „LT:urban“) per Overpass.
 *  Pati riba skaičiuojama važiuojant (limits.ts limitFor) – priklauso nuo laiko, sezono ir transporto. */
export async function getLimits(r: Route, from: number, len = 60000, signal?: AbortSignal): Promise<Limit[]> {
  let i0 = 0; while (i0 < r.cum.length - 1 && r.cum[i0 + 1] < from - 30) i0++;
  let i1 = i0; while (i1 < r.cum.length - 1 && r.cum[i1 + 1] <= from + len) i1++;
  if (i1 < r.cum.length - 1 && i1 - i0 < 2) i1 = Math.min(r.cum.length - 1, i0 + 2);
  if (i1 <= i0) return [];
  const url = r.router.replace(/\/route(\?.*)?$/, '/trace_attributes');
  const ask = async (attributes: string[]) => {
    const body = JSON.stringify({ encoded_polyline: encode6(r.coords.slice(i0, i1 + 1)), ...costingFor(r.profile), shape_match: 'edge_walk', filters: { attributes, action: 'include' } });
    // text/plain – „paprasta“ užklausa be CORS preflight; Valhalla JSON skaito nepriklausomai nuo tipo
    const res = await fetch(url, { method: 'POST', body, headers: { 'content-type': 'text/plain' }, signal: signal ?? AbortSignal.timeout(15000) });
    const j: any = await res.json().catch(() => null);
    return res.ok && Array.isArray(j?.edges) ? j : null;
  };
  // senesnis Valhalla gali nežinoti kai kurių laukų – tada tik ženklas ir ilgis
  const j = await ask(TRACE_FULL) ?? await ask(['edge.speed_limit', 'edge.length']);
  if (!j) throw new Error('no speed limits');
  const ids = [...new Set<number>(j.edges.map((e: any) => +e.way_id).filter((x: number) => x > 0))];
  if (ids.length) await fetchWayTags(ids, signal).catch(() => {}); // be žymų – Valhalla ženklas ir numatytosios taisyklės
  const span = r.cum[i1] - r.cum[i0], total = j.edges.reduce((s: number, e: any) => s + (+e.length || 0), 0) * 1000 || span;
  const k = span / total, out: Limit[] = [], admins: any[] = j.admins || [];
  let a = r.cum[i0], cc = countryAt(r, a);
  for (const e of j.edges) {
    const L = (+e.length || 0) * 1000 * k;
    const ai = e.end_node?.admin_index;
    cc = (ai != null && admins[ai]?.country_code ? String(admins[ai].country_code).toUpperCase() : '') || countryAt(r, a + L / 2) || cc;
    const edge: EdgeInfo = {
      cc, roadClass: e.road_class || '', use: e.use || 'road',
      posted: e.speed_limit === 'unlimited' ? 999 : +e.speed_limit || 0, truckPosted: +e.truck_speed || undefined,
      density: e.density, unpaved: !!e.unpaved, lanes: e.lane_count, forward: e.forward,
      tags: e.way_id ? wayTags.get(+e.way_id) : undefined,
    };
    const prev = out[out.length - 1];
    if (prev && sameEdge(prev.edge, edge)) prev.to = a + L; else out.push({ from: a, to: a + L, edge });
    a += L;
  }
  return out;
}
const TRACE_FULL = ['edge.speed_limit', 'edge.length', 'edge.way_id', 'edge.road_class', 'edge.use', 'edge.density', 'edge.unpaved', 'edge.lane_count',
  'edge.truck_speed', 'edge.forward', 'node.admin_index', 'admin.country_code'];
const sameEdge = (a: EdgeInfo, b: EdgeInfo) => a.tags === b.tags && a.cc === b.cc && a.posted === b.posted && a.truckPosted === b.truckPosted && a.roadClass === b.roadClass
  && a.use === b.use && a.unpaved === b.unpaved && a.lanes === b.lanes && a.forward === b.forward && (a.density ?? 0) >= 9 === (b.density ?? 0) >= 9;
/** Šalis maršruto vietoje (pagal sienų kirtimus), kai Valhalla jos atkarpai nenurodė. */
function countryAt(r: Route, along: number): string {
  let cc = r.crossings[0]?.from.code || r.admins[0]?.code || '';
  for (const x of r.crossings) if (r.cum[x.at] <= along) cc = x.to.code; else break;
  return cc;
}

// OSM kelių žymos (Overpass API): tik greičio ribai reikalingos, atmintyje visai sesijai
const OVERPASS = (import.meta.env.VITE_OVERPASS_URL as string | undefined) || 'https://overpass-api.de/api/interpreter';
const wayTags = new Map<number, Record<string, string>>();
async function fetchWayTags(ids: number[], signal?: AbortSignal) {
  const need = ids.filter(id => !wayTags.has(id));
  for (let i = 0; i < need.length; i += 400) {
    const part = need.slice(i, i + 400);
    // x-www-form-urlencoded – paprasta užklausa (be preflight); Overpass leidžia CORS
    const res = await fetch(OVERPASS, { method: 'POST', body: 'data=' + encodeURIComponent(`[out:json][timeout:25];way(id:${part.join(',')});out tags;`),
      headers: { 'content-type': 'application/x-www-form-urlencoded' }, signal: signal ?? AbortSignal.timeout(20000) });
    if (!res.ok) throw new Error('overpass ' + res.status);
    const j: any = await res.json();
    for (const el of j.elements || []) if (el.type === 'way') wayTags.set(el.id, Object.fromEntries(Object.entries(el.tags || {}).filter(([k]) => keepTag(k))) as Record<string, string>);
    for (const id of part) if (!wayTags.has(id)) wayTags.set(id, {});
  }
}

export function encode6(pts: LngLat[]): string {
  let out = '', plat = 0, plon = 0;
  const enc = (v: number) => { v = v < 0 ? ~(v << 1) : v << 1; while (v >= 0x20) { out += String.fromCharCode((0x20 | (v & 0x1f)) + 63); v >>= 5; } out += String.fromCharCode(v + 63); };
  for (const [lon, lat] of pts) { const la = Math.round(lat * 1e6), lo = Math.round(lon * 1e6); enc(la - plat); enc(lo - plon); plat = la; plon = lo; }
  return out;
}

/** Didžiojo apskritimo lankas (lėktuvo kelias) – kai kelio nėra. Ilgumos „neperšoka“ per 180° dienovidinį. */
export function greatCircle(a: LngLat, b: LngLat, n = 128): LngLat[] {
  const toV = ([lo, la]: LngLat) => [Math.cos(la * rad) * Math.cos(lo * rad), Math.cos(la * rad) * Math.sin(lo * rad), Math.sin(la * rad)];
  const A = toV(a), B = toV(b), d = Math.acos(Math.max(-1, Math.min(1, A[0] * B[0] + A[1] * B[1] + A[2] * B[2])));
  if (d < 1e-9) return [a, b];
  const out: LngLat[] = [];
  for (let i = 0; i <= n; i++) {
    const t = i / n, s1 = Math.sin((1 - t) * d) / Math.sin(d), s2 = Math.sin(t * d) / Math.sin(d);
    const x = s1 * A[0] + s2 * B[0], y = s1 * A[1] + s2 * B[1], z = s1 * A[2] + s2 * B[2];
    let lon = Math.atan2(y, x) / rad; const lat = Math.atan2(z, Math.hypot(x, y)) / rad;
    if (out.length) { const pl = out[out.length - 1][0]; while (lon - pl > 180) lon -= 360; while (lon - pl < -180) lon += 360; }
    out.push([lon, lat]);
  }
  return out;
}

const regionNames = (() => { try { return new Intl.DisplayNames(['en'], { type: 'region' }); } catch { return null; } })();
/** Šalies pavadinimas angliškai (Valhalla duoda vietinį: „Österreich“) */
export const countryName = (a: Admin) => { try { return (a.code && regionNames?.of(a.code)) || a.name; } catch { return a.name; } };
export const compass = (deg: number) => ['north', 'northeast', 'east', 'southeast', 'south', 'southwest', 'west', 'northwest'][Math.round(((deg % 360) + 360) % 360 / 45) % 8];
export const flag = (cc: string) => /^[A-Z]{2}$/.test(cc) ? String.fromCodePoint(...[...cc].map(c => 0x1f1a5 + c.charCodeAt(0))) : '🏳️';
// Lengviesiems (iki 3,5 t) greitkeliuose reikia vinjetės (ne kelio mokesčio pagal atstumą)
export const VIGNETTE = new Set(['AT', 'CH', 'CZ', 'SK', 'SI', 'HU', 'BG', 'RO', 'MD']);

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

export const fmtDist = (m: number) => m < 950 ? `${Math.max(10, Math.round(m / 10) * 10)} m` : m < 9500 ? `${(m / 1000).toFixed(1)} km` : `${Math.round(m / 1000).toLocaleString('en')} km`;
export const fmtTime = (s: number) => {
  const m = Math.max(1, Math.round(s / 60));
  if (m >= 48 * 60) { const h = Math.round(m / 60); return `${Math.floor(h / 24)} d ${h % 24 ? (h % 24) + ' h' : ''}`.trim(); }
  return m < 60 ? `${m} min` : `${Math.floor(m / 60)} h ${m % 60 ? (m % 60) + ' min' : ''}`.trim();
};

/** Manevro rodyklės pasukimas laipsniais (0 – tiesiai), arba specialūs ženklai. */
export function arrowFor(type: number): { rot: number; kind: 'arrow' | 'uturn' | 'flag' | 'round' | 'ferry' } {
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
    case 28: case 29: return { rot: 0, kind: 'ferry' };
    default: return { rot: 0, kind: 'arrow' };
  }
}
