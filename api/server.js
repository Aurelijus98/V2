import Fastify from 'fastify';
import multipart from '@fastify/multipart';
import rateLimit from '@fastify/rate-limit';
import pg from 'pg';
import sharp from 'sharp';
import { mkdir, writeFile, readFile, readdir } from 'node:fs/promises';
import { randomUUID, createHash, randomBytes } from 'node:crypto';
import path from 'node:path';
import { registerGps } from './gps.js';
import { registerChat } from './chat.js';
import { registerRecommend } from './recommend.js';

const { DATABASE_URL, UPLOAD_DIR = './uploads', PUBLIC_UPLOAD_URL = '/uploads', PORT = 3001 } = process.env;
const db = new pg.Pool({ connectionString: DATABASE_URL, max: +(process.env.PG_POOL_MAX || 20), idleTimeoutMillis: 30_000 });
await mkdir(UPLOAD_DIR, { recursive: true });

const app = Fastify({ logger: { level: process.env.LOG_LEVEL || 'info' }, bodyLimit: 1e6, trustProxy: true });
await app.register(rateLimit, { global: false });
await app.register(multipart, { limits: { fileSize: 20 * 1024 * 1024, files: 1, fields: 10 } });

// ---------------- Migrations ----------------
// api/migrations/NNN_name.sql, applied once each, in order, inside a transaction.
// The advisory lock lets several API instances start at the same time safely.
async function migrate() {
  const dir = new URL('./migrations/', import.meta.url);
  const files = (await readdir(dir)).filter(f => /^\d+_[\w-]+\.sql$/.test(f)).sort();
  const c = await db.connect();
  try {
    await c.query('SELECT pg_advisory_lock(72787234)');
    await c.query('CREATE TABLE IF NOT EXISTS schema_migrations (name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())');
    const done = new Set((await c.query('SELECT name FROM schema_migrations')).rows.map(r => r.name));
    for (const f of files) {
      if (done.has(f)) continue;
      const sql = await readFile(new URL(f, dir), 'utf8');
      await c.query('BEGIN');
      try {
        await c.query(sql);
        await c.query('INSERT INTO schema_migrations (name) VALUES ($1)', [f]);
        await c.query('COMMIT');
        app.log.info('migrated ' + f);
      } catch (e) { await c.query('ROLLBACK'); throw new Error(`migration ${f} failed: ${e.message}`); }
    }
  } finally {
    await c.query('SELECT pg_advisory_unlock(72787234)').catch(() => {});
    c.release();
  }
}

// ---------------- Small in-memory cache ----------------
// Serves a fresh value for `ttl` ms, then a stale one for up to 10×ttl while one request refreshes it in the background.
// Concurrent misses share one database query (no thundering herd when a popular tile expires).
function memo(max) {
  const m = new Map();
  const load = (key, ttl, fn, old) => {
    const p = fn().then(v => {
      m.delete(key); m.set(key, { v, exp: Date.now() + ttl, ttl });
      if (m.size > max) m.delete(m.keys().next().value);
      return v;
    }, e => { if (old) m.set(key, old); else m.delete(key); throw e; });
    m.set(key, { ...old, p });
    return p;
  };
  return (key, ttl, fn) => {
    const e = m.get(key), now = Date.now();
    if (!e) return load(key, ttl, fn);
    if (!('v' in e)) return e.p;                                   // first load still running
    if (e.exp > now) return Promise.resolve(e.v);
    if (e.exp + 10 * e.ttl < now && !e.p) return load(key, ttl, fn, e); // too old to serve
    if (!e.p) load(key, ttl, fn, e).catch(err => app.log.warn(err)); // refresh, serve stale meanwhile
    return Promise.resolve(e.v);
  };
}
const tileCache = memo(5000), feedCache = memo(2000), statCache = memo(10);
let rec = null, chat = null; // Gorse hooks (recommend.js), set below

// ---------------- Images ----------------
// EXIF rotation applied, all metadata (GPS!) stripped. Three WebP sizes, encoded in parallel on libuv threads:
// 2048 px (full screen), 1080 px (feed and detail panel), 256 px square (map marker).
async function processImage(buf) {
  const base = sharp(buf, { failOn: 'error' }).rotate();
  const meta = await base.metadata();
  if (!meta.width || meta.width < 200 || meta.height < 200) throw new Error('Image too small');
  const id = randomUUID();
  const [full, medium, thumb] = await Promise.all([
    base.clone().resize(2048, 2048, { fit: 'inside', withoutEnlargement: true }).webp({ quality: 82 }).toBuffer({ resolveWithObject: true }),
    base.clone().resize(1080, 1080, { fit: 'inside', withoutEnlargement: true }).webp({ quality: 80 }).toBuffer(),
    base.clone().resize(256, 256, { fit: 'cover', position: 'attention' }).webp({ quality: 78 }).toBuffer(),
  ]);
  const { dominant } = await sharp(thumb).stats();
  await Promise.all([
    writeFile(path.join(UPLOAD_DIR, id + '.webp'), full.data),
    writeFile(path.join(UPLOAD_DIR, id + '_m.webp'), medium),
    writeFile(path.join(UPLOAD_DIR, id + '_t.webp'), thumb),
  ]);
  const hex = '#' + [dominant.r, dominant.g, dominant.b].map(v => v.toString(16).padStart(2, '0')).join('');
  return { photo: `${PUBLIC_UPLOAD_URL}/${id}.webp`, photo_m: `${PUBLIC_UPLOAD_URL}/${id}_m.webp`, thumb: `${PUBLIC_UPLOAD_URL}/${id}_t.webp`,
    width: full.info.width, height: full.info.height, color: hex };
}

const takenAt = v => { const d = new Date(String(v ?? '')); return isNaN(+d) || +d > Date.now() + 864e5 || d.getUTCFullYear() < 1990 ? null : d.toISOString(); };
const clean = (s, max) => String(s ?? '').replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, ' ').trim().slice(0, max);
const CATEGORIES = ['secret', 'history', 'nature', 'urban', 'viewpoint', 'abandoned', 'water', 'other'];
const isId = s => /^[0-9a-f-]{36}$/.test(String(s));
const PUBLIC = 'public, max-age=15, s-maxage=30, stale-while-revalidate=120';

// ---------------- Authentication ----------------
// MVP: a guest account per device (bearer token). Only sha256(token) is stored. Later the same users table links to passkeys/OAuth.
// Token lookups are cached in memory, so signed-in requests do not each cost a database round trip.
const sha = t => createHash('sha256').update(t).digest();
const tokens = new Map(); // sha hex -> { user, exp }
const rememberToken = (key, user) => {
  tokens.delete(key); tokens.set(key, { user, exp: Date.now() + (user ? 600_000 : 60_000) });
  if (tokens.size > 50_000) tokens.delete(tokens.keys().next().value);
};
app.decorateRequest('user', null);
app.addHook('preHandler', async req => {
  const h = req.headers.authorization;
  if (!h?.startsWith('Bearer ')) return;
  const hash = sha(h.slice(7).trim()), key = hash.toString('hex'), hit = tokens.get(key);
  if (hit && hit.exp > Date.now()) { req.user = hit.user; return; }
  const { rows } = await db.query('SELECT id, display_name FROM users WHERE token_hash = $1', [hash]);
  req.user = rows[0] || null;
  rememberToken(key, req.user);
});
const needUser = (req, reply) => { if (!req.user) { reply.code(401).send({ error: 'Sign in required' }); return false; } return true; };

app.post('/api/auth/guest', { config: { rateLimit: { max: 10, timeWindow: '1 hour' } } }, async req => {
  const token = randomBytes(32).toString('base64url'), hash = sha(token);
  const { rows } = await db.query('INSERT INTO users (display_name, token_hash) VALUES ($1, $2) RETURNING id, display_name',
    [clean(req.body?.display_name, 40), hash]);
  rememberToken(hash.toString('hex'), rows[0]);
  return { token, user: rows[0] };
});
app.get('/api/me', async (req, reply) => needUser(req, reply) && req.user);
app.patch('/api/me', async (req, reply) => {
  if (!needUser(req, reply)) return;
  const { rows } = await db.query('UPDATE users SET display_name = $2 WHERE id = $1 RETURNING id, display_name', [req.user.id, clean(req.body?.display_name, 40)]);
  Object.assign(req.user, rows[0]); // the cached object is shared, so the new name is seen at once
  chat?.rename(req.user.id, rows[0].display_name);
  return rows[0];
});
// My votes for a batch of spots: keeps the feed itself public and cacheable.
app.get('/api/me/votes', async (req, reply) => {
  if (!needUser(req, reply)) return;
  const ids = String(req.query.ids || '').split(',').filter(isId).slice(0, 60);
  reply.header('Cache-Control', 'private, no-store');
  if (!ids.length) return {};
  const { rows } = await db.query('SELECT spot_id, value FROM votes WHERE user_id = $1 AND spot_id = ANY($2::uuid[])', [req.user.id, ids]);
  return Object.fromEntries(rows.map(r => [r.spot_id, r.value]));
});

// ---------------- Spots ----------------
// The public sees approximate coordinates (public_geom); only the author sees the exact ones.
const PUBLIC_COLS = `s.id, s.n::int AS n, s.title, s.description, s.category, s.score, s.comments_count, s.approx,
  COALESCE(NULLIF(u.display_name, ''), s.author) AS author, s.photo, s.photo_m, s.thumb, s.width, s.height, s.color, s.created_at, s.taken_at`;
const SPOT_COLS = (uid) => `${PUBLIC_COLS},
  CASE WHEN s.user_id = ${uid} THEN ST_X(s.geom) ELSE ST_X(s.public_geom) END AS lon,
  CASE WHEN s.user_id = ${uid} THEN ST_Y(s.geom) ELSE ST_Y(s.public_geom) END AS lat,
  (s.user_id = ${uid}) AS mine,
  COALESCE((SELECT value FROM votes v WHERE v.spot_id = s.id AND v.user_id = ${uid}), 0) AS my_vote`;

async function insertSpot(f, img, userId = null) {
  const lat = Number(f.lat), lon = Number(f.lon);
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 85 || Math.abs(lon) > 180) throw new Error('Bad coordinates');
  const title = clean(f.title, 120); if (!title) throw new Error('Title required');
  const category = CATEGORIES.includes(f.category) ? f.category : 'other';
  const approx = f.approx === true || f.approx === 'true' || f.approx === '1' || category === 'secret';
  // approximate location: random shift of 150–400 m
  const r = (150 + Math.random() * 250) / 111320, a = Math.random() * 2 * Math.PI;
  const plat = approx ? lat + r * Math.sin(a) : lat, plon = approx ? lon + (r * Math.cos(a)) / Math.cos(lat * Math.PI / 180) : lon;
  const { rows } = await db.query(
    `INSERT INTO spots (title, description, author, geom, public_geom, photo, photo_m, thumb, width, height, color, taken_at, category, approx, user_id)
     VALUES ($1,$2,$3, ST_SetSRID(ST_MakePoint($4,$5),4326), ST_SetSRID(ST_MakePoint($6,$7),4326), $8,$9,$10,$11,$12,$13,$14,$15,$16,$17)
     RETURNING id`,
    [title, clean(f.description, 5000), clean(f.author, 60), lon, lat, plon, plat, img.photo, img.photo_m ?? null, img.thumb, img.width, img.height, img.color,
     takenAt(f.taken_at), category, approx, userId]);
  const spot = await getSpot(rows[0].id, userId);
  rec?.item({ ...spot, lat: plat, lon: plon, hidden: false });
  return spot;
}
async function getSpot(id, uid) {
  const { rows } = await db.query(`SELECT ${SPOT_COLS('$2::uuid')} FROM spots s LEFT JOIN users u ON u.id = s.user_id WHERE s.id = $1 AND NOT s.hidden`, [id, uid]);
  return rows[0];
}

if (process.env.SERVE_UPLOADS === '1') {
  const { createReadStream } = await import('node:fs');
  app.get(PUBLIC_UPLOAD_URL + '/:file', (req, reply) => {
    const f = path.basename(req.params.file); if (!/^[\w-]+\.webp$/.test(f)) return reply.code(404).send();
    reply.type('image/webp').header('Cache-Control', 'public, max-age=31536000, immutable').send(createReadStream(path.join(UPLOAD_DIR, f)));
  });
}

app.get('/api/health', async () => { await db.query('SELECT 1'); return { ok: true, version: 3 }; });

app.get('/api/stats', async (req, reply) => {
  const stats = await statCache('stats', 60_000, async () => {
    const { rows } = await db.query('SELECT category, count(*)::int AS n FROM spots WHERE NOT hidden GROUP BY category');
    const categories = Object.fromEntries(rows.map(r => [r.category, r.n]));
    return { spots: rows.reduce((a, r) => a + r.n, 0), categories };
  });
  reply.header('Cache-Control', 'public, max-age=60, stale-while-revalidate=600');
  return stats;
});

// Map: vector tiles with server-side clustering (see spots_tile in migrations/003).
// The phone downloads only what is on screen, a few KB per tile, whatever the total number of spots.
const MVT = 'application/vnd.mapbox-vector-tile';
app.get('/tiles/spots/:z/:x/:y', async (req, reply) => {
  const z = Number(req.params.z), x = Number(req.params.x), y = Number(String(req.params.y).replace(/\.(mvt|pbf)$/, ''));
  if (![z, x, y].every(Number.isInteger) || z < 0 || z > 22 || x < 0 || y < 0 || x >= 2 ** z || y >= 2 ** z) return reply.code(400).send({ error: 'bad tile' });
  const tile = await tileCache(`${z}/${x}/${y}`, 30_000, async () => {
    const { rows } = await db.query('SELECT spots_tile($1, $2, $3) AS t', [z, x, y]);
    return rows[0].t ?? Buffer.alloc(0);
  });
  reply.type(MVT).header('Cache-Control', 'public, max-age=60, s-maxage=60, stale-while-revalidate=600');
  return reply.send(tile);
});

// Feed: hot | new | top | near (+ category). Keyset pagination: every page is an index range scan,
// as fast at page 500 as at page 1. The response has no per-user fields, so nginx and a CDN can cache it;
// the client fetches its own votes for the page with /api/me/votes.
async function feedPage(q) {
  const limit = Math.min(30, Math.max(1, +q.limit || 10));
  const sort = ['hot', 'new', 'top', 'near'].includes(q.sort) ? q.sort : 'hot';
  const category = CATEGORIES.includes(q.category) ? q.category : null;
  // near: position rounded to ~100 m, so nearby people share cache entries
  const lat = Math.round(Number(q.lat) * 1000) / 1000, lon = Math.round(Number(q.lon) * 1000) / 1000;
  const hasLoc = Number.isFinite(lat) && Number.isFinite(lon) && Math.abs(lat) <= 90 && Math.abs(lon) <= 180;
  const effSort = sort === 'near' && !hasLoc ? 'hot' : sort;
  const curStr = String(q.cursor ?? '');
  const cur = /^-?[\d.eE+-]+(_\d+)?$/.test(curStr) ? curStr.split('_').map(Number) : [];
  const curOk = cur.length > 0 && cur.every(Number.isFinite);
  const key = [effSort, category, hasLoc ? lat + ',' + lon : '', curOk ? curStr : '', limit].join('|');
  return feedCache(key, 5_000, async () => {
    const params = [limit];
    const p = v => { params.push(v); return '$' + params.length; };
    const where = ['NOT s.hidden'];
    if (category) where.push(`s.category = ${p(category)}`);
    let order, dist = 'NULL::float8', offset = 0;
    if (hasLoc) dist = `(s.public_geom::geography <-> ST_SetSRID(ST_MakePoint(${p(lon)}, ${p(lat)}), 4326)::geography)`;
    if (effSort === 'near') {
      order = dist;
      offset = curOk ? Math.min(Math.max(0, Math.floor(cur[0])), 5000) : 0;
    } else if (effSort === 'new') {
      order = 's.n DESC';
      if (curOk) where.push(`s.n < ${p(cur[0])}`);
    } else {
      const col = effSort === 'top' ? 's.score' : 's.hot';
      order = `${col} DESC, s.n DESC`;
      if (curOk && cur.length === 2) where.push(`(${col}, s.n) < (${p(cur[0])}::${effSort === 'top' ? 'int' : 'float8'}, ${p(cur[1])}::bigint)`);
    }
    const { rows } = await db.query(`SELECT ${PUBLIC_COLS}, ST_X(s.public_geom) AS lon, ST_Y(s.public_geom) AS lat,
      ${dist} AS distance, s.hot FROM spots s LEFT JOIN users u ON u.id = s.user_id
      WHERE ${where.join(' AND ')} ORDER BY ${order} LIMIT $1 OFFSET ${offset}`, params);
    const last = rows[rows.length - 1];
    const next = rows.length < limit ? null
      : effSort === 'near' ? String(offset + limit)
      : effSort === 'new' ? String(last.n)
      : `${effSort === 'top' ? last.score : last.hot}_${last.n}`;
    for (const r of rows) delete r.hot;
    return { items: rows, next };
  });
}
// Feed: hot | new | top | near (+ category). Keyset pagination: every page is an index range scan,
// as fast at page 500 as at page 1. The response has no per-user fields, so nginx and a CDN can cache it;
// the client fetches its own votes for the page with /api/me/votes. ("For you" – personal, see recommend.js.)
app.get('/api/feed', async (req, reply) => {
  const page = await feedPage(req.query);
  reply.header('Cache-Control', PUBLIC);
  return page;
});
// Spots by id, in the given order (recommendations)
async function spotsByIds(ids) {
  const { rows } = await db.query(`SELECT ${PUBLIC_COLS}, ST_X(s.public_geom) AS lon, ST_Y(s.public_geom) AS lat, NULL::float8 AS distance
    FROM spots s LEFT JOIN users u ON u.id = s.user_id WHERE s.id = ANY($1::uuid[]) AND NOT s.hidden`, [ids]);
  const by = new Map(rows.map(r => [r.id, r]));
  return ids.map(id => by.get(id)).filter(Boolean);
}

// Search by name: prefix matches first, then the closest spellings, then the most liked. Public, cacheable.
app.get('/api/search', { config: { rateLimit: { max: 600, timeWindow: '1 hour' } } }, async (req, reply) => {
  const q = String(req.query.q ?? '').trim().toLowerCase().slice(0, 80);
  const limit = Math.min(Math.max(1, Number(req.query.limit) || 8), 20);
  if (q.length < 2) return { items: [] };
  const like = q.replace(/[\\%_]/g, '\\$&');
  const { rows } = await db.query(`SELECT ${PUBLIC_COLS}, ST_X(s.public_geom) AS lon, ST_Y(s.public_geom) AS lat, NULL::float8 AS distance
    FROM spots s LEFT JOIN users u ON u.id = s.user_id
    WHERE NOT s.hidden AND lower(s.title) LIKE $1
    ORDER BY (lower(s.title) LIKE $2) DESC, similarity(lower(s.title), $3) DESC, s.score DESC LIMIT $4`, ['%' + like + '%', like + '%', q, limit]);
  reply.header('Cache-Control', PUBLIC);
  return { items: rows };
});

app.get('/api/spots/:id', async (req, reply) => {
  if (!isId(req.params.id)) return reply.code(400).send({ error: 'bad id' });
  const s = await getSpot(req.params.id, req.user?.id ?? null);
  return s || reply.code(404).send({ error: 'not found' });
});

app.post('/api/spots', { config: { rateLimit: { max: 20, timeWindow: '1 hour' } } }, async (req, reply) => {
  if (!needUser(req, reply)) return;
  const fields = {}; let buf = null;
  for await (const part of req.parts()) {
    if (part.type === 'file') {
      if (!/^image\//.test(part.mimetype)) return reply.code(415).send({ error: 'Only images' });
      buf = await part.toBuffer();
    } else fields[part.fieldname] = part.value;
  }
  if (!buf) return reply.code(400).send({ error: 'Photo required' });
  try { return reply.code(201).send(await insertSpot(fields, await processImage(buf), req.user.id)); }
  catch (e) { return reply.code(400).send({ error: e.message }); }
});

// vote: value 1 | -1 | 0 (undo)
app.post('/api/spots/:id/vote', { config: { rateLimit: { max: 300, timeWindow: '1 hour' } } }, async (req, reply) => {
  if (!needUser(req, reply)) return;
  if (!isId(req.params.id)) return reply.code(400).send({ error: 'bad id' });
  const v = Number(req.body?.value);
  if (v === 0) await db.query('DELETE FROM votes WHERE user_id = $1 AND spot_id = $2', [req.user.id, req.params.id]);
  else if (v === 1 || v === -1) await db.query(`INSERT INTO votes (user_id, spot_id, value) VALUES ($1,$2,$3)
    ON CONFLICT (user_id, spot_id) DO UPDATE SET value = EXCLUDED.value WHERE votes.value <> EXCLUDED.value`, [req.user.id, req.params.id, v]);
  else return reply.code(400).send({ error: 'value must be -1, 0 or 1' });
  rec?.vote(req.user.id, req.params.id, v);
  const { rows } = await db.query('SELECT score FROM spots WHERE id = $1', [req.params.id]);
  return { score: rows[0]?.score ?? 0, my_vote: v };
});

app.get('/api/spots/:id/comments', async (req, reply) => {
  if (!isId(req.params.id)) return reply.code(400).send({ error: 'bad id' });
  const { rows } = await db.query(`SELECT c.id, c.body, c.created_at, COALESCE(NULLIF(u.display_name,''), 'Explorer') AS author, (c.user_id = $2::uuid) AS mine
    FROM comments c LEFT JOIN users u ON u.id = c.user_id WHERE c.spot_id = $1 AND NOT c.hidden ORDER BY c.created_at LIMIT 200`, [req.params.id, req.user?.id ?? null]);
  return rows;
});
app.post('/api/spots/:id/comments', { config: { rateLimit: { max: 60, timeWindow: '1 hour' } } }, async (req, reply) => {
  if (!needUser(req, reply)) return;
  if (!isId(req.params.id)) return reply.code(400).send({ error: 'bad id' });
  const body = clean(req.body?.body, 1000); if (!body) return reply.code(400).send({ error: 'Empty comment' });
  const { rows } = await db.query(`INSERT INTO comments (spot_id, user_id, body) VALUES ($1,$2,$3)
    RETURNING id, body, created_at, true AS mine`, [req.params.id, req.user.id, body]);
  rec?.comment(req.user.id, req.params.id);
  return reply.code(201).send({ ...rows[0], author: req.user.display_name || 'Explorer' });
});

app.post('/api/report', { config: { rateLimit: { max: 30, timeWindow: '1 hour' } } }, async req => {
  const b = req.body || {};
  await db.query('INSERT INTO reports (spot_id, comment_id, user_id, reason) VALUES ($1,$2,$3,$4)',
    [isId(b.spot_id) ? b.spot_id : null, isId(b.comment_id) ? b.comment_id : null, req.user?.id ?? null, clean(b.reason, 300)]);
  return { ok: true };
});

// Žemėlapio klaida arba trūkstama vieta – vieta, tema ir aprašymas moderatoriui
app.post('/api/map-report', { config: { rateLimit: { max: 30, timeWindow: '1 hour' } } }, async (req, reply) => {
  const b = req.body || {};
  const lat = Number(b.lat), lon = Number(b.lon);
  if (!['error', 'place'].includes(b.kind) || !Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180)
    return reply.code(400).send({ error: 'bad report' });
  const name = clean(b.name, 120), note = clean(b.note, 1000);
  if (b.kind === 'place' ? !name : !note) return reply.code(400).send({ error: b.kind === 'place' ? 'Name required' : 'Description required' });
  await db.query('INSERT INTO map_reports (kind, topic, name, note, geom, user_id) VALUES ($1,$2,$3,$4,ST_SetSRID(ST_MakePoint($5,$6),4326),$7)',
    [b.kind, clean(b.topic, 40), name, note, lon, lat, req.user?.id ?? null]);
  return { ok: true };
});

// ---------------- Sample data ----------------
async function seed() {
  const { rows } = await db.query('SELECT count(*)::int c FROM spots');
  const list = JSON.parse(await readFile(new URL('./seed-spots.json', import.meta.url)));
  if (rows[0].c > 0) { // refresh the stories/categories of existing samples
    for (const s of list) await db.query('UPDATE spots SET description = $2, category = $3 WHERE title = $1 AND user_id IS NULL', [s.title, s.description, s.category || 'other']);
    return;
  }
  for (const s of list) {
    try {
      // Wikimedia riboja greitį (429): siunčiam po vieną ir laukiam kiek prašo (Retry-After) arba vis ilgiau
      const url = s.image.replace('//thumb.wikimedia.org/', '//upload.wikimedia.org/');
      let r;
      for (let attempt = 0; attempt < 6; attempt++) {
        r = await fetch(url, { headers: { 'User-Agent': 'TerraGlobe/1.0 (seed)' } });
        if (r.status !== 429) break;
        await new Promise(res => setTimeout(res, (+r.headers.get('retry-after') || 8 * 2 ** attempt) * 1000));
      }
      if (!r.ok) throw new Error(r.status);
      await insertSpot(s, await processImage(Buffer.from(await r.arrayBuffer())));
      app.log.info('seeded ' + s.title);
    } catch (e) { app.log.warn('seed failed ' + s.title + ': ' + e.message); }
  }
}

// ---------------- GPS (Traccar) ----------------
registerGps(app, db, { needUser });

// ---------------- "For you" feed (Gorse recommender) ----------------
rec = registerRecommend(app, db, { feedPage, spotsByIds });
chat = registerChat(app, db, { needUser });

// ---------------- Start / stop ----------------
await migrate();
await app.listen({ port: +PORT, host: '0.0.0.0' });
if (process.env.SEED === '1') seed().catch(e => app.log.error(e));
for (const sig of ['SIGTERM', 'SIGINT']) process.once(sig, async () => {
  app.log.info(sig + ': shutting down');
  await app.close().catch(() => {});  // finishes requests in flight
  await db.end().catch(() => {});
  process.exit(0);
});
