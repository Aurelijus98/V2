// Naktinis vektorinio žemėlapio stilius. Anksčiau naktį dienos žemėlapis buvo tiesiog uždengtas 82 % tamsiu sluoksniu: keliai, vanduo,
// parkai ir užrašai susiliedavo į vieną tamsią masę. Dabar kiekvieno sluoksnio dienos spalvos (užfiksuotos po mūsų pakeitimų)
// tolygiai maišomos su kontrastinga tamsia „slate“ palete pagal tamsumą t (0 diena … 1 naktis). Veikia su OpenFreeMap ir Protomaps.
import type { Map as MLMap, LayerSpecification } from 'maplibre-gl';

// --- spalvos: bet kokią CSS spalvą (hex, rgb[a], hsl[a], vardą) normalizuoja pati naršyklė ---
const ctx = document.createElement('canvas').getContext('2d')!;
const parsed = new Map<string, number[] | null>();
function rgba(s: string): number[] | null {
  let v = parsed.get(s);
  if (v !== undefined) return v;
  v = null;
  if (s.length <= 40 && !/^[a-z-]+$/.test(s) || /^(white|black|transparent|gray|grey)$/.test(s)) {
    ctx.fillStyle = '#010203'; ctx.fillStyle = s;
    const n = ctx.fillStyle as string;
    if (n !== '#010203' || /^#010203$/i.test(s)) {
      if (n[0] === '#') v = [parseInt(n.slice(1, 3), 16), parseInt(n.slice(3, 5), 16), parseInt(n.slice(5, 7), 16), 1];
      else { const m = n.match(/[\d.]+/g); if (m) v = [+m[0], +m[1], +m[2], m[3] != null ? +m[3] : 1]; }
    }
  }
  parsed.set(s, v);
  return v;
}
const css = (c: number[]) => `rgba(${Math.round(c[0])},${Math.round(c[1])},${Math.round(c[2])},${+c[3].toFixed(3)})`;

// Dienos reikšmėje (spalva arba zoom/match išraiška) kiekvieną spalvą pastumiam link nakties spalvos; skaičiai (zoom ribos) nekeičiami.
function mixColors(day: any, night: string, t: number): any {
  if (typeof day === 'string') {
    const a = rgba(day), b = rgba(night);
    if (!a || !b) return day;
    return css([a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] * a[3] - a[3]) * t]);
  }
  if (Array.isArray(day)) return day.map((x, i) => (i === 0 ? x : mixColors(x, night, t)));
  return day;
}
const mixNumber = (day: any, night: number, t: number) => (typeof day === 'number' ? day + (night - day) * t : t < 0.5 ? day : night);

// --- naktinė paletė (Tailwind „slate“ šeima, dera su programos stiklo UI) ---
const N = {
  bg: '#0b1020', land: '#101727', rock: '#171b24', farmland: '#121a1d', residential: '#121a2b', green: '#0d1f1a', ice: '#1a2333', sand: '#17181c',
  water: '#0a2440', waterLine: '#123352', aeroway: '#151c2c', runway: '#2a3446',
  casing: '#05080f', motorway: '#8d7452', primary: '#5f7190', secondary: '#4f5f7a', minor: '#3b4862', service: '#303b50',
  path: '#44516b', rail: '#3b4659', boundary: '#5a6984',
  textRoadMajor: '#E2E8F0', textRoad: '#CBD5E1', textPlace: '#F1F5F9', textArea: '#E2E8F0', textPoi: '#CBD5E1',
  textWater: '#8fbbe3', halo: '#0F172A', haloWater: '#061424',
};

type Target = { prop: string; night: string | number };
function targets(l: LayerSpecification): Target[] {
  const id = l.id.toLowerCase();
  if (l.type === 'background') return [{ prop: 'background-color', night: N.bg }];
  if (l.type === 'fill') {
    if (/building/.test(id)) return [];
    // raštu (sprite pattern) užpildyti plotai – pvz. pėsčiųjų aikštės – naktį būtų balti dryžiai: paliekam vos juntamą tekstūrą
    if ((l.paint as any)?.['fill-pattern'] !== undefined) return [{ prop: 'fill-opacity', night: 0.08 }];
    const c = /water|ocean|sea\b|lake|river/.test(id) ? N.water
      : /rock|scree|bare/.test(id) ? N.rock : /farmland|orchard|vineyard/.test(id) ? N.farmland
      : /park|wood|forest|grass|garden|cemetery|pitch|golf|scrub|wetland|green|nature|landcover_(?!ice|sand)|vegetation/.test(id) ? N.green
      : /ice|glacier/.test(id) ? N.ice : /sand|beach/.test(id) ? N.sand
      : /aeroway|airport|runway/.test(id) ? N.aeroway : /residential/.test(id) ? N.residential : N.land;
    return [{ prop: 'fill-color', night: c }, { prop: 'fill-outline-color', night: c }];
  }
  if (l.type === 'line') {
    const c = /water|river|stream|canal|ditch/.test(id) ? N.waterLine
      : /boundary|admin/.test(id) ? N.boundary
      : /park_outline/.test(id) ? N.green
      : /runway|taxiway|aeroway/.test(id) ? N.runway
      : /casing|outline/.test(id) ? N.casing
      : /rail|transit|train|subway/.test(id) ? N.rail
      : /motorway|highway/.test(id) ? N.motorway
      : /trunk|primary/.test(id) ? N.primary
      : /secondary|tertiary|major/.test(id) ? N.secondary
      : /path|pedestrian|foot|cycle|steps|bridleway|track/.test(id) ? N.path
      : /service/.test(id) ? N.service
      : /road|street|minor|link|bridge|tunnel/.test(id) ? N.minor : null;
    return c ? [{ prop: 'line-color', night: c }] : [];
  }
  // kelių numerių skydai: tekstas tamsus ant balto ženklo – jo nekeičiam, tik prislopinam patį ženklą
  if (l.type === 'symbol' && /shield/.test(id)) return [{ prop: 'icon-opacity', night: 0.78 }];
  if (l.type === 'symbol' && (l.layout as any)?.['text-field'] !== undefined) {
    const water = /water|ocean|sea|lake|river|marine/.test(id);
    const road = /highway-name|road|street/.test(id);
    const place = /country|continent|state|city|capital|town|village|place|label_/.test(id);
    const text = water ? N.textWater : road ? (/major|primary|trunk|motorway/.test(id) ? N.textRoadMajor : N.textRoad)
      : /label_other|neighbourhood|suburb|quarter|locality/.test(id) ? N.textArea : place ? N.textPlace : N.textPoi;
    return [{ prop: 'text-color', night: text }, { prop: 'text-halo-color', night: water ? N.haloWater : N.halo },
      { prop: 'text-halo-width', night: place && !road ? 2 : road ? 1.75 : 1.5 }, { prop: 'text-halo-blur', night: 0.4 }];
  }
  return [];
}

const DEFAULTS: Record<string, any> = { 'fill-opacity': 1, 'icon-opacity': 1, 'text-color': '#000000', 'text-halo-color': 'rgba(0,0,0,0)', 'text-halo-width': 0, 'text-halo-blur': 0,
  'line-color': '#000000', 'fill-color': '#000000', 'background-color': '#000000' };

export interface NightStyle { apply(t: number): boolean }

export function createNightStyle(map: MLMap, layers: LayerSpecification[]): NightStyle {
  const items: { id: string; prop: string; day: any; night: string | number }[] = [];
  for (const l of layers) {
    if (!map.getLayer(l.id)) continue;
    for (const tg of targets(l)) {
      let day = map.getPaintProperty(l.id, tg.prop as any);
      if (day === undefined) {
        // fill-outline-color pagal nutylėjimą = fill-color: jo nekeičiam, kitaip naktį atsirastų kontūrai
        if (tg.prop === 'fill-outline-color') continue;
        day = DEFAULTS[tg.prop];
      }
      items.push({ id: l.id, prop: tg.prop, day, night: tg.night });
    }
  }
  let last = -1;
  return {
    apply(t) {
      t = Math.round(Math.max(0, Math.min(1, t)) * 20) / 20;
      if (t === last) return false;
      last = t;
      for (const it of items) {
        if (!map.getLayer(it.id)) continue;
        const v = typeof it.night === 'number' ? mixNumber(it.day, it.night, t) : t === 0 ? it.day : mixColors(it.day, it.night, t);
        map.setPaintProperty(it.id, it.prop as any, v);
      }
      return true;
    },
  };
}
