// Duomenų sluoksnis: API (PostGIS) arba demo režimas (Wikimedia pavyzdžiai + IndexedDB šiame įrenginyje)
import type { FeatureCollection, Point } from 'geojson';

export interface SpotLite { n: number; id: string; title: string; thumb: string; color: string }
export interface Spot extends SpotLite {
  description: string; author: string; photo: string; width?: number; height?: number;
  created_at: string; taken_at?: string | null; lon: number; lat: number; local?: boolean;
}
export interface NewSpot { title: string; description: string; author: string; lat: number; lon: number; taken_at?: string | null; photo: Blob; thumb: Blob; color: string; width: number; height: number }
export interface Store {
  mode: 'api' | 'demo';
  list(): Promise<FeatureCollection<Point, SpotLite>>;
  get(id: string): Promise<Spot>;
  create(s: NewSpot): Promise<Spot>;
}

const toFC = (spots: Spot[]): FeatureCollection<Point, SpotLite> => ({
  type: 'FeatureCollection',
  features: spots.map(s => ({ type: 'Feature', id: s.n, geometry: { type: 'Point', coordinates: [s.lon, s.lat] },
    properties: { n: s.n, id: s.id, title: s.title, thumb: s.thumb, color: s.color } })),
});

class ApiStore implements Store {
  mode = 'api' as const;
  async list() { const r = await fetch('./api/spots'); if (!r.ok) throw new Error('list'); return r.json(); }
  async get(id: string) { const r = await fetch('./api/spots/' + id); if (!r.ok) throw new Error('Not found'); return r.json(); }
  async create(s: NewSpot) {
    const fd = new FormData();
    for (const k of ['title', 'description', 'author', 'lat', 'lon'] as const) fd.append(k, String(s[k]));
    if (s.taken_at) fd.append('taken_at', s.taken_at);
    fd.append('photo', s.photo, 'photo.jpg');
    const r = await fetch('./api/spots', { method: 'POST', body: fd });
    const j = await r.json(); if (!r.ok) throw new Error(j.error || 'Upload failed'); return j;
  }
}

// --- IndexedDB pagalbininkai ---
function idb(): Promise<IDBDatabase> {
  return new Promise((res, rej) => {
    const q = indexedDB.open('terra', 1);
    q.onupgradeneeded = () => q.result.createObjectStore('spots', { keyPath: 'id' });
    q.onsuccess = () => res(q.result); q.onerror = () => rej(q.error);
  });
}
const tx = <T>(mode: IDBTransactionMode, fn: (s: IDBObjectStore) => IDBRequest<T>) =>
  idb().then(db => new Promise<T>((res, rej) => { const r = fn(db.transaction('spots', mode).objectStore('spots')); r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error); }));

class DemoStore implements Store {
  mode = 'demo' as const;
  private spots: Spot[] = [];
  async list() {
    if (!this.spots.length) {
      const seed = await fetch('./seed-spots.json').then(r => r.json());
      this.spots = seed.map((s: any, i: number) => ({ ...s, n: i + 1, id: 'seed-' + (i + 1), color: '#556677',
        photo: s.image, thumb: s.image.replace('/1280px-', '/250px-'), created_at: '2025-01-01T00:00:00Z' }));
      const local: any[] = await tx('readonly', s => s.getAll()).catch(() => []);
      for (const l of local) this.spots.push(this.hydrate(l));
    }
    return toFC(this.spots);
  }
  private hydrate(l: any): Spot {
    return { ...l, photo: URL.createObjectURL(l.photoBlob), thumb: URL.createObjectURL(l.thumbBlob), local: true };
  }
  async get(id: string) { await this.list(); const s = this.spots.find(s => s.id === id); if (!s) throw new Error('Not found'); return s; }
  async create(s: NewSpot) {
    const n = 100000 + Date.now() % 1e8;
    const rec = { id: crypto.randomUUID?.() ?? String(n), n, title: s.title, description: s.description, author: s.author,
      lat: s.lat, lon: s.lon, taken_at: s.taken_at ?? null, color: s.color, width: s.width, height: s.height, created_at: new Date().toISOString(),
      photoBlob: s.photo, thumbBlob: s.thumb };
    await tx('readwrite', st => st.put(rec));
    const spot = this.hydrate(rec); this.spots.push(spot); return spot;
  }
}

export async function connectStore(): Promise<Store> {
  try {
    const ctl = new AbortController(); const t = setTimeout(() => ctl.abort(), 2500);
    const r = await fetch('./api/health', { signal: ctl.signal }); clearTimeout(t);
    if (r.ok && (await r.json()).ok) return new ApiStore();
  } catch { /* nėra API → demo */ }
  return new DemoStore();
}
