// Tikslios greičio ribos važiuojant: kelio ženklas (OpenStreetMap), sąlyginės ribos (laikas, savaitės diena, mėnuo, svoris, šlapia danga),
// o kur ženklo nėra – šalies taisyklės pagal kelio tipą (gyvenvietė, užmiestis, greitkelis, automagistralė, gyvenamoji zona)
// ir transportą (lengvasis / virš 3,5 t / virš 7,5 t), su sezoninėmis ir paros laiko taisyklėmis.
// Šalies taisyklės – tik tos, kuriomis esame tikri; kitur rodomas tik ženklas. Numatytoji riba visada pažymima kaip numatytoji.
// Grynos funkcijos be naršyklės API – testuojamos tests/limits.test.mjs.
import type { VehicleKind } from './route';

/** Vienos maršruto atkarpos duomenys (Valhalla trace_attributes + OSM žymos per Overpass). */
export interface EdgeInfo {
  cc: string;              // šalis (ISO 3166-1 alpha-2)
  roadClass: string;       // Valhalla: motorway, trunk, primary, secondary, tertiary, unclassified, residential, service_other
  use: string;             // Valhalla: road, ramp, living_street, parking_aisle, driveway, service_road, alley, …
  posted: number;          // Valhalla ženklo riba km/h (0 – nežinoma, 999 – be ribos)
  truckPosted?: number;    // Valhalla maxspeed:hgv km/h
  density?: number;        // Valhalla kelių tankis 0..15 (gyvenvietės spėjimui)
  unpaved?: boolean;
  lanes?: number;          // juostų skaičius važiavimo kryptimi
  forward?: boolean;       // važiuojam OSM kelio kryptimi (maxspeed:forward / :backward)
  tags?: Record<string, string>;
}
export interface VehicleInfo { kind: VehicleKind; weight: number }
export interface LimitInfo {
  kph: number;             // 0 – nežinoma, 999 – be ribos
  show: number;            // ką rašyti ženkle (km/h arba mph)
  mph: boolean;
  src: 'sign' | 'default';
  note: string;            // trumpas paaiškinimas po ženklu („Motorway · Nov–Mar“, „Trucks“, „06:00–19:00“)
  wet?: number;            // riba lyjant (km/h), jei skiriasi
  advisory?: number;       // rekomenduojamas greitis, kai ribos nėra (DE automagistralės – 130)
}

type Cls = 'motorway' | 'expressway' | 'dual' | 'rural' | 'urban' | 'living';
interface When { months?: [number, number]; hours?: [number, number]; note: string }
type Val = number | { v: number; when?: When }[];
interface Rules {
  mph?: boolean;
  car: Partial<Record<Cls, Val>>;
  heavy?: Partial<Record<Cls, Val>>;     // virš 3,5 t
  heavy75?: Partial<Record<Cls, Val>>;   // virš 7,5 t (jei skiriasi)
  wet?: Partial<Record<Cls, number>>;    // lengviesiems lyjant
  advisory?: Partial<Record<Cls, number>>;
  unpavedRural?: number;                 // užmiestyje žvyrkeliu
  urbanOneLane?: number;                 // gyvenvietėje, kai viena juosta kryptimi (ES)
}
const NONE = 999, WALK = 7;
const winter: When = { months: [11, 3], note: 'Nov–Mar' };
// Šalių taisyklės (km/h; GB – mph). Tik tai, kuo tikri; trūkstamos klasės – ribos nerodom (tik ženklas, jei yra).
export const COUNTRY: Record<string, Rules> = {
  LT: { car: { urban: 50, rural: 90, dual: 90, expressway: [{ v: 110, when: winter }, { v: 120 }], motorway: [{ v: 110, when: winter }, { v: 130 }], living: 20 },
        heavy: { urban: 50, expressway: 90, motorway: 90 }, unpavedRural: 70 },
  LV: { car: { urban: 50, rural: 90, dual: 90, living: 20 }, unpavedRural: 80 },
  EE: { car: { urban: 50, rural: 90, dual: 90, living: 20 } },
  PL: { car: { urban: 50, rural: 90, dual: 100, expressway: 120, motorway: 140, living: 20 },
        heavy: { urban: 50, rural: 70, dual: 70, expressway: 80, motorway: 80 } },
  DE: { car: { urban: 50, rural: 100, expressway: 100, dual: NONE, motorway: NONE, living: WALK }, advisory: { dual: 130, motorway: 130 },
        heavy: { urban: 50, rural: 80, dual: 80, expressway: 80, motorway: 80, living: WALK },
        heavy75: { urban: 50, rural: 60, dual: 60, expressway: 80, motorway: 80, living: WALK } },
  NL: { car: { urban: 50, rural: 80, dual: 80, expressway: 100, motorway: [{ v: 100, when: { hours: [6, 19], note: '06:00–19:00' } }, { v: 130 }], living: 15 },
        heavy: { urban: 50, rural: 80, dual: 80, expressway: 80, motorway: 80, living: 15 } },
  AT: { car: { urban: 50, rural: 100, dual: 100, expressway: 100, motorway: 130, living: WALK },
        heavy: { urban: 50, rural: 70, dual: 70, motorway: 80, living: WALK } },
  CH: { car: { urban: 50, rural: 80, dual: 80, expressway: 100, motorway: 120, living: 20 },
        heavy: { urban: 50, rural: 80, dual: 80, expressway: 80, motorway: 80, living: 20 } },
  FR: { car: { urban: 50, rural: 80, dual: 110, expressway: 110, motorway: 130, living: 20 }, wet: { rural: 70, dual: 100, expressway: 100, motorway: 110 } },
  IT: { car: { urban: 50, rural: 90, dual: 110, expressway: 110, motorway: 130 }, wet: { dual: 90, expressway: 90, motorway: 110 } },
  ES: { car: { urban: 50, rural: 90, dual: 90, expressway: 120, motorway: 120, living: 20 }, urbanOneLane: 30,
        heavy: { rural: 80, dual: 80, expressway: 90, motorway: 90 } },
  GB: { mph: true, car: { urban: 30, rural: 60, dual: 70, expressway: 70, motorway: 70 },
        heavy: { urban: 30, rural: 50, dual: 60, expressway: 60, motorway: 70 },
        heavy75: { urban: 30, rural: 50, dual: 60, expressway: 60, motorway: 60 } },
};
const MPH = new Set(['GB', 'US', 'LR', 'MM']);
const KPH_PER_MPH = 1.609344;
const CLS_NAME: Record<Cls, string> = { motorway: 'Motorway', expressway: 'Expressway', dual: 'Dual carriageway', rural: 'Outside built-up areas', urban: 'Built-up area', living: 'Living street' };

// ---------- OSM reikšmės ----------
/** „50“, „50 mph“, „none“, „walk“, „LT:urban“ → km/h arba numanoma kelio klasė. */
export function parseSpeed(v: string | undefined): { kph?: number; mph?: boolean; cls?: Cls; zone?: number } | null {
  if (!v) return null;
  const s = v.trim().split(';')[0].trim();
  if (s === 'none') return { kph: NONE };
  if (s === 'walk') return { kph: WALK };
  const n = s.match(/^(\d+(?:\.\d+)?)\s*(mph|km\/h|kmh|kph)?$/i);
  if (n) { const x = +n[1]; return n[2]?.toLowerCase() === 'mph' ? { kph: x * KPH_PER_MPH, mph: true } : { kph: x }; }
  const imp = s.match(/^[A-Z]{2}(?:-[A-Z0-9]+)?:(.+)$/i);
  if (imp) {
    const t = imp[1].toLowerCase();
    const z = t.match(/^zone:?(\d+)$/); if (z) return { kph: +z[1], zone: +z[1] };
    const cls: Record<string, Cls> = { urban: 'urban', rural: 'rural', motorway: 'motorway', trunk: 'expressway', motorroad: 'expressway', living_street: 'living', bicycle_road: 'urban' };
    if (cls[t]) return { cls: cls[t] };
  }
  return null; // signals, variable ir pan. – nežinoma
}

// ---------- laiko sąlygos (OSM opening_hours poaibis) ----------
const DAYS = ['su', 'mo', 'tu', 'we', 'th', 'fr', 'sa'];
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
const inRange = (x: number, a: number, b: number) => a <= b ? x >= a && x <= b : x >= a || x <= b; // b < a – per naujus metus / savaitgalį
/** Ar laikas atitinka „Mo-Fr 07:00-19:00“, „Nov-Mar“, „22:00-06:00“, „Sa,Su“, „Apr 15-Oct 15“. null – nesuprantam. */
export function matchTime(expr: string, d: Date): boolean | null {
  let any = false;
  for (const rule of expr.split(';').map(x => x.trim()).filter(Boolean)) {
    let s = rule.toLowerCase().replace(/\s*-\s*/g, '-').replace(/\s*,\s*/g, ',');
    let ok = true, understood = false;
    // mėnesiai: „nov-mar“, „apr 15-oct 15“, „dec“
    const mm = s.match(/^((?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)(?: \d{1,2})?(?:-(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)(?: \d{1,2})?)?)(?: |$)/);
    if (mm) {
      const [a, b = a] = mm[1].split('-'), pa = a.split(' '), pb = b.split(' ');
      const from = MONTHS.indexOf(pa[0]) * 100 + (+pa[1] || 1), to = MONTHS.indexOf(pb[0]) * 100 + (+pb[1] || 31);
      ok = ok && inRange(d.getMonth() * 100 + d.getDate(), from, to); understood = true;
      s = s.slice(mm[0].length);
    }
    // savaitės dienos: „mo-fr“, „sa,su“, „mo-fr,su“
    const dd = s.match(/^((?:su|mo|tu|we|th|fr|sa)(?:-(?:su|mo|tu|we|th|fr|sa))?(?:,(?:su|mo|tu|we|th|fr|sa)(?:-(?:su|mo|tu|we|th|fr|sa))?)*)(?: |$)/);
    if (dd) {
      const day = d.getDay();
      ok = ok && dd[1].split(',').some(p => { const [a, b = a] = p.split('-'); return inRange(day, DAYS.indexOf(a), DAYS.indexOf(b)); });
      understood = true; s = s.slice(dd[0].length);
    }
    // laikas: „07:00-19:00“, „07:00-09:00,16:00-18:00“, „22:00-06:00“
    const tt = s.match(/^(\d{1,2}:\d\d-\d{1,2}:\d\d(?:,\d{1,2}:\d\d-\d{1,2}:\d\d)*)$/);
    if (tt) {
      const m = d.getHours() * 60 + d.getMinutes();
      ok = ok && tt[1].split(',').some(p => {
        const [a, b] = p.split('-').map(x => { const [h, mi] = x.split(':').map(Number); return h * 60 + mi; });
        return a <= b ? m >= a && m < b : m >= a || m < b;
      });
      understood = true; s = '';
    }
    if (s.trim() || !understood) return null; // PH, sunrise, school days ir pan. – nežinoma
    any = any || ok;
  }
  return any;
}

/** Viena sąlyga iš „maxspeed:conditional“: true/false, 'wet' arba null (nežinoma – netaikom). */
function cond(c: string, v: VehicleInfo, d: Date): boolean | 'wet' | null {
  const parts = c.replace(/^\(|\)$/g, '').split(/\s+AND\s+/i).map(x => x.trim());
  let wet = false;
  for (const p of parts) {
    const l = p.toLowerCase();
    if (l === 'wet') { wet = true; continue; }
    const w = l.match(/^(weight|weightrating|maxweight)\s*([<>]=?)\s*(\d+(?:\.\d+)?)\s*t?$/);
    if (w) { const x = +w[3], ok = w[2] === '>' ? v.weight > x : w[2] === '>=' ? v.weight >= x : w[2] === '<' ? v.weight < x : v.weight <= x; if (!ok) return false; continue; }
    if (l === 'hgv' || l === 'goods') { if (!(v.kind === 'truck' && v.weight > 3.5)) return false; continue; }
    const t = matchTime(p, d);
    if (t === null) return null;
    if (!t) return false;
  }
  return wet ? 'wet' : true;
}
/** „100 @ (06:00-19:00); 80 @ wet“ → aktyvi riba ir lietaus riba. */
export function parseConditional(s: string | undefined, v: VehicleInfo, d: Date): { kph?: number; mph?: boolean; note?: string; wet?: number } {
  const out: { kph?: number; mph?: boolean; note?: string; wet?: number } = {};
  if (!s) return out;
  const items: string[] = []; let depth = 0, cur = '';
  for (const ch of s) { if (ch === '(') depth++; if (ch === ')') depth--; if (ch === ';' && depth === 0) { items.push(cur); cur = ''; } else cur += ch; }
  items.push(cur);
  for (const it of items) {
    const m = it.match(/^\s*([^@]+?)\s*@\s*(.+?)\s*$/); if (!m) continue;
    const sp = parseSpeed(m[1]); if (!sp || sp.kph == null) continue;
    const r = cond(m[2], v, d);
    if (r === 'wet') { if (out.wet == null) out.wet = sp.kph; continue; }
    if (r === true && out.kph == null) { out.kph = sp.kph; out.mph = sp.mph; out.note = timeNote(m[2]); }
  }
  return out;
}
/** Trumpas laiko paaiškinimas ženklui: „06:00–19:00“, „Nov–Mar“, „Mo–Fr 07:00–19:00“. */
function timeNote(c: string) {
  const s = c.replace(/^\(|\)$/g, '').split(/\s+AND\s+/i).filter(p => !/weight|hgv|goods/i.test(p)).join(' ');
  return s.replace(/-/g, '–').slice(0, 26);
}

// ---------- kelio klasė ----------
function classify(e: EdgeInfo): { cls: Cls | 'parking' | null } {
  const t = e.tags || {};
  // numanoma riba žymose (LT:urban, DE:rural …) – patikimiausia
  for (const k of ['maxspeed', 'maxspeed:type', 'source:maxspeed', 'zone:maxspeed', 'zone:traffic']) {
    const p = parseSpeed(t[k]); if (p?.cls) return { cls: p.cls };
  }
  const hw = t.highway || '';
  if (e.use === 'living_street' || hw === 'living_street') return { cls: 'living' };
  if (e.use === 'parking_aisle' || t.service === 'parking_aisle') return { cls: 'parking' };
  const rc = e.roadClass;
  if (rc === 'motorway' || /^motorway/.test(hw)) return { cls: 'motorway' };
  if (t.motorroad === 'yes') return { cls: 'expressway' };
  const urban = rc === 'residential' || hw === 'residential' || (e.density ?? 0) >= 9;
  if (urban) return { cls: 'urban' };
  const dual = t.dual_carriageway === 'yes' || (t.oneway === 'yes' && /^(trunk|primary)/.test(hw)) || (!e.tags && rc === 'trunk' && (e.lanes ?? 0) >= 2);
  if (rc === 'service_other' && !hw) return { cls: null };
  return { cls: dual ? 'dual' : 'rural' };
}
function pick(v: Val | undefined, d: Date): { v: number; note?: string } | null {
  if (v == null) return null;
  if (typeof v === 'number') return { v };
  for (const x of v) {
    if (!x.when) return { v: x.v };
    const w = x.when, m = d.getMonth() + 1, h = d.getHours();
    if ((!w.months || inRange(m, w.months[0], w.months[1])) && (!w.hours || (w.hours[0] <= w.hours[1] ? h >= w.hours[0] && h < w.hours[1] : h >= w.hours[0] || h < w.hours[1]))) return { v: x.v, note: w.note };
  }
  return null;
}

// ---------- pagrindinė ----------
const isHeavy = (v: VehicleInfo) => (v.kind === 'truck' || v.kind === 'camper') && v.weight > 3.5;
/** Kryptinė žyma: maxspeed:forward / :backward, kitaip bendroji. */
const dirTag = (t: Record<string, string>, key: string, fwd?: boolean) =>
  (fwd === true && t[key + ':forward']) || (fwd === false && t[key + ':backward']) || t[key];

export function limitFor(e: EdgeInfo, v: VehicleInfo, d: Date): LimitInfo {
  const t = e.tags || {}, heavy = isHeavy(v), rules = COUNTRY[e.cc];
  const mph = rules?.mph ?? MPH.has(e.cc);
  const out = (kph: number, src: LimitInfo['src'], note = '', extra: Partial<LimitInfo> = {}): LimitInfo =>
    ({ kph, show: kph >= NONE || kph === 0 ? kph : Math.round(mph ? kph / KPH_PER_MPH : kph), mph, src, note, ...extra });
  const vehNote = heavy ? (v.kind === 'truck' ? 'Trucks' : 'Over 3.5 t') : '';
  // 1) sunkiesiems – jų ženklas (maxspeed:hgv), įskaitant sąlyginį
  if (heavy) {
    const c = parseConditional(dirTag(t, 'maxspeed:hgv:conditional', e.forward), v, d);
    if (c.kph != null) return out(c.kph, 'sign', [vehNote, c.note].filter(Boolean).join(' · '));
    const h = parseSpeed(dirTag(t, 'maxspeed:hgv', e.forward));
    if (h?.kph != null) return out(h.kph, 'sign', vehNote);
    if (!h && e.truckPosted) return out(e.truckPosted, 'sign', vehNote);
  }
  // 2) sąlyginė riba (laikas, mėnuo, svoris, lietus)
  const c = parseConditional(dirTag(t, 'maxspeed:conditional', e.forward), v, d);
  const wetSign = c.wet;
  // 3) ženklas
  const sp = parseSpeed(dirTag(t, 'maxspeed', e.forward));
  let sign = c.kph ?? sp?.kph;
  if (sign == null && e.posted && !sp?.cls) sign = e.posted; // OSM žymų nėra (Overpass nepasiekiamas) – Valhalla ženklas
  // sunkiesiems ženklas negali būti didesnis už jų šalies taisyklę (pvz. 130 ženklas, bet sunkvežimiams 80)
  const k = classify(e);
  const rule = heavy ? (v.weight > 7.5 && rules?.heavy75 ? rules.heavy75 : rules?.heavy) : rules?.car;
  const def = k.cls && k.cls !== 'parking' ? pick(rule?.[k.cls], d) : null;
  const unit = rules?.mph ? KPH_PER_MPH : 1; // GB taisyklės – mph
  if (sign != null) {
    const wet = wetSign ?? (!heavy && k.cls && k.cls !== 'parking' ? rules?.wet?.[k.cls] : undefined);
    if (heavy && def && def.v * unit < sign) return out(def.v * unit, 'default', vehNote);
    return out(sign, 'sign', c.kph != null ? c.note || '' : '', wet != null && wet < sign ? { wet } : {});
  }
  // 4) šalies taisyklė pagal kelio klasę
  if (!rules || !k.cls) return out(0, 'default');
  if (k.cls === 'parking') return out(0, 'default', 'Parking area');
  if (!def) return out(0, 'default', heavy ? '' : CLS_NAME[k.cls]);
  let kph = def.v;
  if (k.cls === 'rural' && e.unpaved && rules.unpavedRural && !heavy) kph = Math.min(kph, rules.unpavedRural);
  if (k.cls === 'urban' && rules.urbanOneLane && (e.lanes ?? 2) <= 1 && !heavy) kph = rules.urbanOneLane;
  kph = kph >= NONE ? NONE : kph * unit;
  const wet = !heavy ? rules.wet?.[k.cls] : undefined;
  const note = [vehNote || CLS_NAME[k.cls], def.note].filter(Boolean).join(' · ');
  return out(kph, 'default', note, {
    ...(wet != null && wet < def.v ? { wet: wet * unit } : {}),
    ...(kph >= NONE && rules.advisory?.[k.cls] ? { advisory: rules.advisory[k.cls] } : {}),
  });
}

/** OSM žymos, kurių reikia ribai (kitas išmetam – mažiau atminties). */
export const keepTag = (k: string) => /^(maxspeed|highway$|motorroad$|oneway$|dual_carriageway$|zone:|source:maxspeed|surface$|service$|lanes)/.test(k);
