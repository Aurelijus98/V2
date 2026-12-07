// Duomenų sluoksnis: API (PostGIS) arba offline režimas (Wikimedia pavyzdžiai + IndexedDB/localStorage šiame įrenginyje)
import type { FeatureCollection, Point } from 'geojson';
import type { MapSource } from './markers';

export const CATEGORIES = [
  { id: 'secret', label: 'Secret', icon: '🤫' }, { id: 'history', label: 'History', icon: '🏛' },
  { id: 'nature', label: 'Nature', icon: '🌲' }, { id: 'viewpoint', label: 'Viewpoint', icon: '🌄' },
  { id: 'abandoned', label: 'Abandoned', icon: '🏚' }, { id: 'water', label: 'Water', icon: '💧' },
  { id: 'urban', label: 'Urban', icon: '🏙' }, { id: 'other', label: 'Other', icon: '📍' },
] as const;
export const catOf = (id?: string) => CATEGORIES.find(c => c.id === id) ?? CATEGORIES[CATEGORIES.length - 1];

export interface SpotLite { n: number; id: string; title?: string; thumb: string; color: string; category?: string; score?: number }
export interface Spot extends SpotLite {
  title: string; description: string; author: string; photo: string; photo_m?: string | null; width?: number; height?: number;
  created_at: string; taken_at?: string | null; lon: number; lat: number;
  score: number; comments_count: number; my_vote: number; approx?: boolean; mine?: boolean; distance?: number | null; local?: boolean;
  /** Original photo page (e.g. Wikimedia Commons) for attribution. */
  source?: string | null;
}
export interface Comment { id: string; body: string; author: string; created_at: string; mine?: boolean }
export interface NewSpot { title: string; description: string; author: string; lat: number; lon: number; taken_at?: string | null;
  category: string; approx: boolean; photo: Blob; thumb: Blob; color: string; width: number; height: number }
export type Sort = 'foryou' | 'hot' | 'new' | 'top' | 'near';
/** Ką žmogus darė su vieta – rekomendacijoms (Gorse). read: matė sraute (value – sekundės ekrane). */
export type FeedEvent = { type: 'read' | 'open' | 'share' | 'navigate' | 'like' | 'comment'; id: string; value?: number };
export interface FeedQuery { sort: Sort; category?: string; lat?: number; lon?: number; cursor?: string | null; limit?: number }
export interface Store {
  mode: 'api' | 'offline';
  /** Where the map gets its markers: clustered vector tiles (API) or a small GeoJSON set (offline). */
  mapSource(): Promise<MapSource>;
  count(): Promise<number>;
  feed(q: FeedQuery): Promise<{ items: Spot[]; next: string | null }>;
  /** Veiksmai „For you“ srautui: serveryje → Gorse; be serverio – rikiavimas telefone. */
  track(e: FeedEvent): void;
  /** My votes for a page of spots (API: the feed itself is public and cached, so votes come separately). */
  myVotes?(ids: string[]): Promise<Record<string, number>>;
  get(id: string): Promise<Spot>;
  create(s: NewSpot): Promise<Spot>;
  vote(id: string, value: -1 | 0 | 1): Promise<{ score: number; my_vote: number }>;
  comments(id: string): Promise<Comment[]>;
  comment(id: string, body: string): Promise<Comment>;
  report(spotId: string, reason: string): Promise<void>;
  /** Mūsų GPS serveris (Traccar per API). Tik su serveriu; offline režime nėra. */
  gps?: GpsApi;
}
export interface LivePos { lat: number; lon: number; t: string; speed?: number | null; heading?: number | null; accuracy?: number | null }
export interface GpsApi {
  enabled(): Promise<boolean>;
  report(p: { lat: number; lon: number; accuracy?: number | null; speed?: number | null; heading?: number | null; altitude?: number | null; t: string }): Promise<void>;
  share(minutes: number): Promise<{ token: string; expires: string; device: string }>;
  unshare(token: string): Promise<void>;
  live(token: string): Promise<{ name: string; expires: string; active: boolean; last: LivePos | null; trail: [number, number][] }>;
}

// ---- vardas / tapatybė ----
export const myName = () => localStorage.getItem('terra:author') || '';
export const setMyName = (n: string) => localStorage.setItem('terra:author', n.trim().slice(0, 40));

const toFC = (spots: Spot[]): FeatureCollection<Point, SpotLite> => ({
  type: 'FeatureCollection',
  features: spots.map(s => ({ type: 'Feature', id: s.n, geometry: { type: 'Point', coordinates: [s.lon, s.lat] },
    properties: { n: s.n, id: s.id, title: s.title, thumb: s.thumb, color: s.color, category: s.category, score: s.score } })),
});
const hav = (a: number, b: number, c: number, d: number) => {
  const R = Math.PI / 180, x = Math.sin((c - a) * R / 2) ** 2 + Math.cos(a * R) * Math.cos(c * R) * Math.sin((d - b) * R / 2) ** 2;
  return 12742000 * Math.asin(Math.sqrt(x));
};

// ---- „For you“: šios sesijos / telefono veiksmai (anonimui – sesijos rekomendacijoms, offline – rikiavimui) ----
const SESSION = 'vm-feed-session';
type Logged = FeedEvent & { t: number };
const sessionLog = (): Logged[] => { try { return JSON.parse(localStorage.getItem(SESSION) || '[]'); } catch { return []; } };
function logEvent(e: FeedEvent) {
  if (e.type === 'read' && (e.value ?? 0) < 6) return; // trumpas žvilgsnis – ne signalas „patinka“
  const l = sessionLog().filter(x => !(x.id === e.id && x.type === e.type)); l.push({ ...e, t: Date.now() });
  try { localStorage.setItem(SESSION, JSON.stringify(l.slice(-60))); } catch { /* */ }
}

// ================= API =================
class ApiStore implements Store {
  mode = 'api' as const;
  private token = localStorage.getItem('terra:token');
  private async auth() {
    if (this.token) return this.token;
    const r = await fetch('./api/auth/guest', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ display_name: myName() }) });
    const j = await r.json(); if (!r.ok) throw new Error(j.error || 'auth');
    this.token = j.token; localStorage.setItem('terra:token', j.token); return j.token as string;
  }
  private async req(path: string, init: RequestInit = {}, needAuth = false) {
    const headers: Record<string, string> = { ...(init.headers as any) };
    const tok = needAuth ? await this.auth() : this.token; if (tok) headers.authorization = 'Bearer ' + tok;
    if (init.body && typeof init.body === 'string') headers['content-type'] = 'application/json';
    let r = await fetch('./api' + path, { ...init, headers });
    if (r.status === 401 && needAuth) { this.token = null; localStorage.removeItem('terra:token'); headers.authorization = 'Bearer ' + await this.auth(); r = await fetch('./api' + path, { ...init, headers }); }
    const j = r.status === 204 ? null : await r.json(); if (!r.ok) throw new Error(j?.error || 'Request failed'); return j;
  }
  private gpsOn: Promise<boolean> | null = null;
  gps: GpsApi = {
    enabled: () => (this.gpsOn ??= this.req('/gps/status').then(j => !!j.enabled, () => { this.gpsOn = null; return false; })),
    report: p => this.req('/gps/position', { method: 'POST', body: JSON.stringify(p) }, true),
    share: minutes => this.req('/gps/share', { method: 'POST', body: JSON.stringify({ minutes }) }, true),
    unshare: token => this.req('/gps/share/' + encodeURIComponent(token), { method: 'DELETE' }, true),
    live: token => this.req('/gps/live/' + encodeURIComponent(token)),
  };
  async syncName() { if (this.token) await this.req('/me', { method: 'PATCH', body: JSON.stringify({ display_name: myName() }) }, true).catch(() => {}); }
  async mapSource(): Promise<MapSource> {
    // absolute URL (tiles are fetched in MapLibre workers); built by hand because new URL() would escape the {z} placeholders
    return { kind: 'tiles', url: new URL('./tiles/spots/', location.href).href + '{z}/{x}/{y}' };
  }
  async count() { return (await this.req('/stats')).spots as number; }
  private evq: FeedEvent[] = []; private evT = 0;
  track(e: FeedEvent) {
    logEvent(e);
    if (!this.token || e.type === 'like' || e.type === 'comment') return; // balsai ir komentarai Gorse pasiekia per serverį
    this.evq.push(e);
    clearTimeout(this.evT); this.evT = window.setTimeout(() => this.flushEvents(), 4000);
  }
  flushEvents() {
    if (!this.evq.length || !this.token) return;
    const events = this.evq.splice(0, 60);
    fetch('./api/feed/events', { method: 'POST', keepalive: true, headers: { 'content-type': 'application/json', authorization: 'Bearer ' + this.token }, body: JSON.stringify({ events }) }).catch(() => {});
  }
  async feed(q: FeedQuery) {
    if (q.sort === 'foryou') {
      const session = sessionLog().slice(-40).map(({ type, id }) => ({ type, id }));
      const r = await this.req('/feed/foryou', { method: 'POST', body: JSON.stringify({ cursor: q.cursor || '', limit: q.limit ?? 8, category: q.category || undefined, session }) }) as { items: Spot[]; next: string | null };
      for (const s of r.items) s.my_vote = 0;
      return r;
    }
    const p = new URLSearchParams({ sort: q.sort, limit: String(q.limit ?? 8) });
    if (q.cursor) p.set('cursor', q.cursor);
    if (q.category) p.set('category', q.category);
    if (q.lat != null) { p.set('lat', q.lat.toFixed(3)); p.set('lon', q.lon!.toFixed(3)); }
    const r = await this.req('/feed?' + p) as { items: Spot[]; next: string | null };
    for (const s of r.items) s.my_vote = 0;
    return r;
  }
  async myVotes(ids: string[]) {
    if (!this.token || !ids.length) return {};
    return this.req('/me/votes?ids=' + ids.join(',')).catch(() => ({}));
  }
  get(id: string) { return this.req('/spots/' + id); }
  async create(s: NewSpot) {
    const fd = new FormData();
    for (const k of ['title', 'description', 'author', 'lat', 'lon', 'category', 'approx'] as const) fd.append(k, String(s[k]));
    if (s.taken_at) fd.append('taken_at', s.taken_at);
    fd.append('photo', s.photo, 'photo.jpg');
    return this.req('/spots', { method: 'POST', body: fd }, true);
  }
  vote(id: string, value: -1 | 0 | 1) { return this.req(`/spots/${id}/vote`, { method: 'POST', body: JSON.stringify({ value }) }, true); }
  comments(id: string) { return this.req(`/spots/${id}/comments`); }
  async comment(id: string, body: string) { await this.syncName(); return this.req(`/spots/${id}/comments`, { method: 'POST', body: JSON.stringify({ body }) }, true); }
  async report(spot_id: string, reason: string) { await this.req('/report', { method: 'POST', body: JSON.stringify({ spot_id, reason }) }); }
}

// ================= OFFLINE (be serverio) =================
function idb(): Promise<IDBDatabase> {
  return new Promise((res, rej) => {
    const q = indexedDB.open('terra', 1);
    q.onupgradeneeded = () => q.result.createObjectStore('spots', { keyPath: 'id' });
    q.onsuccess = () => res(q.result); q.onerror = () => rej(q.error);
  });
}
const tx = <T>(mode: IDBTransactionMode, fn: (s: IDBObjectStore) => IDBRequest<T>) =>
  idb().then(db => new Promise<T>((res, rej) => { const r = fn(db.transaction('spots', mode).objectStore('spots')); r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error); }));
const ls = <T>(k: string, d: T): T => { try { return JSON.parse(localStorage.getItem(k) || '') ?? d; } catch { return d; } };

class OfflineStore implements Store {
  mode = 'offline' as const;
  private spots: Spot[] = [];
  private votes = ls<Record<string, number>>('terra:votes', {});
  private cmts = ls<Record<string, Comment[]>>('terra:comments', {});
  private async load() {
    if (this.spots.length) return;
    const seed = await fetch('./seed-spots.json').then(r => r.json());
    this.spots = seed.map((s: any, i: number) => {
      const base = 4 + ((s.title.length * 37 + i * 13) % 60); // pavyzdiniai balsai, kad offline feed nebūtų tuščias
      const day = new Date(Date.UTC(2025, 0, 1) + ((i * 7919) % 300) * 864e5).toISOString();
      // nuotraukos laikomos pačioje svetainėje (public/seed): Wikimedia tiesioginiams įkėlimams grąžina 429 → būdavo pilki žymekliai
      return { ...s, n: i + 1, id: 'seed-' + (i + 1), color: s.color || '#556677', photo: s.image, thumb: s.thumb || s.image,
        created_at: day, score: base, comments_count: 0, my_vote: 0, category: s.category || 'other' } as Spot;
    });
    const local: any[] = await tx('readonly', s => s.getAll()).catch(() => []);
    for (const l of local) this.spots.push(this.hydrate(l));
    for (const s of this.spots) this.apply(s);
  }
  private apply(s: Spot) {
    const v = this.votes[s.id] || 0, base = (s as any)._base ?? s.score;
    (s as any)._base = base; s.my_vote = v; s.score = base + v; s.comments_count = (this.cmts[s.id] || []).length;
  }
  private hydrate(l: any): Spot {
    return { ...l, photo: URL.createObjectURL(l.photoBlob), thumb: URL.createObjectURL(l.thumbBlob), local: true, mine: true, score: 0, comments_count: 0, my_vote: 0 };
  }
  async mapSource(): Promise<MapSource> { await this.load(); return { kind: 'geojson', data: toFC(this.spots) }; }
  async count() { await this.load(); return this.spots.length; }
  track(e: FeedEvent) { logEvent(e); }
  // „For you“ be serverio: patikę / ilgai žiūrėti / atidaryti → mėgstamos kategorijos ir regionai; jau matytos – gale
  private forYou(arr: Spot[]) {
    const log = sessionLog(), W: Record<string, number> = { like: 3, comment: 3, share: 3, navigate: 2.5, open: 2, read: 1 };
    const cat: Record<string, number> = {}, near: Spot[] = [], seen = new Set<string>();
    for (const e of log) { const s = this.spots.find(x => x.id === e.id); if (!s) continue; seen.add(s.id); cat[s.category || "other"] = (cat[s.category || "other"] || 0) + (W[e.type] || 1); if (W[e.type] >= 2) near.push(s); }
    for (const [id, v] of Object.entries(this.votes)) { const s = this.spots.find(x => x.id === id); if (s) { seen.add(id); cat[s.category || "other"] = (cat[s.category || "other"] || 0) + (v > 0 ? 3 : -3); if (v > 0) near.push(s); } }
    const tot = Object.values(cat).reduce((a, b) => a + Math.max(0, b), 0) || 1, now = Date.now();
    const day = Math.floor(now / 864e5); // stabilu per dieną, bet ne visada ta pati tvarka
    const jitter = (id: string) => { let h = day; for (const c of id) h = (h * 31 + c.charCodeAt(0)) | 0; return ((h >>> 0) % 1000) / 1000; };
    const score = (s: Spot) => {
      const pop = Math.log1p(Math.max(0, s.score)) / 4, age = (now - +new Date(s.created_at)) / 864e5;
      const pref = Math.max(0, cat[s.category || "other"] || 0) / tot * 2.2;
      const geo = near.length ? Math.max(0, ...near.map(n => 1 - Math.min(1, hav(n.lat, n.lon, s.lat, s.lon) / 800e3))) * 0.8 : 0;
      return pop + pref + geo + 0.3 / (1 + age / 30) + jitter(s.id) * 0.6 - (seen.has(s.id) ? 3 : 0);
    };
    return arr.map(s => [score(s), s] as const).sort((a, b) => b[0] - a[0]).map(x => x[1]);
  }
  async feed(q: FeedQuery) {
    await this.load();
    let arr = this.spots.filter(s => !q.category || s.category === q.category);
    if (q.sort === 'foryou') {
      if (!q.cursor) (this as any)._fy = this.forYou(arr); // tvarka fiksuojama visam slinkimui
      const list: Spot[] = (this as any)._fy || this.forYou(arr), off = Math.max(0, parseInt(q.cursor || '0') || 0), lim = q.limit ?? 8;
      return { items: list.slice(off, off + lim), next: off + lim < list.length ? String(off + lim) : null };
    }
    const now = Date.now(), age = (s: Spot) => (now - +new Date(s.created_at)) / 36e5;
    if (q.lat != null) for (const s of arr) s.distance = hav(q.lat, q.lon!, s.lat, s.lon);
    arr = arr.slice().sort(q.sort === 'new' ? (a, b) => +new Date(b.created_at) - +new Date(a.created_at)
      : q.sort === 'top' ? (a, b) => b.score - a.score
      : q.sort === 'near' && q.lat != null ? (a, b) => a.distance! - b.distance!
      : (a, b) => (b.score + 1) / Math.pow(age(b) + 2, 0.4) - (a.score + 1) / Math.pow(age(a) + 2, 0.4));
    const off = Math.max(0, parseInt(q.cursor || '0') || 0), lim = q.limit ?? 8, items = arr.slice(off, off + lim);
    return { items, next: off + lim < arr.length ? String(off + lim) : null };
  }
  async get(id: string) { await this.load(); const s = this.spots.find(s => s.id === id); if (!s) throw new Error('Not found'); return s; }
  async create(s: NewSpot) {
    await this.load();
    const n = 100000 + Date.now() % 1e8;
    const rec = { id: crypto.randomUUID?.() ?? String(n), n, title: s.title, description: s.description, author: s.author,
      lat: s.lat, lon: s.lon, taken_at: s.taken_at ?? null, category: s.category, approx: s.approx, color: s.color, width: s.width, height: s.height,
      created_at: new Date().toISOString(), photoBlob: s.photo, thumbBlob: s.thumb };
    await tx('readwrite', st => st.put(rec));
    const spot = this.hydrate(rec); this.apply(spot); this.spots.push(spot); return spot;
  }
  async vote(id: string, value: -1 | 0 | 1) {
    const s = await this.get(id); if (value) this.votes[id] = value; else delete this.votes[id];
    localStorage.setItem('terra:votes', JSON.stringify(this.votes)); this.apply(s); return { score: s.score, my_vote: s.my_vote };
  }
  async comments(id: string) { return this.cmts[id] || []; }
  async comment(id: string, body: string) {
    const c: Comment = { id: String(Date.now()), body: body.trim().slice(0, 1000), author: myName() || 'Explorer', created_at: new Date().toISOString(), mine: true };
    (this.cmts[id] ||= []).push(c); localStorage.setItem('terra:comments', JSON.stringify(this.cmts));
    const s = await this.get(id); this.apply(s); return c;
  }
  async report() { /* offline: nėra serverio */ }
}

export async function connectStore(): Promise<Store> {
  if (location.hostname.endsWith('.github.io')) return new OfflineStore();
  try {
    const ctl = new AbortController(); const t = setTimeout(() => ctl.abort(), 2500);
    const r = await fetch('./api/health', { signal: ctl.signal }); clearTimeout(t);
    if (r.ok && (await r.json()).ok) return new ApiStore();
  } catch { /* nėra API → offline */ }
  return new OfflineStore();
}
