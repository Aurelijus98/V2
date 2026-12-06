import Fastify from 'fastify';
import multipart from '@fastify/multipart';
import rateLimit from '@fastify/rate-limit';
import pg from 'pg';
import sharp from 'sharp';
import { mkdir, writeFile, readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import path from 'node:path';

const { DATABASE_URL, UPLOAD_DIR = './uploads', PUBLIC_UPLOAD_URL = '/uploads', PORT = 3001 } = process.env;
const db = new pg.Pool({ connectionString: DATABASE_URL, max: 10 });
await mkdir(UPLOAD_DIR, { recursive: true });

const app = Fastify({ logger: { level: 'info' }, bodyLimit: 1e6, trustProxy: true });
await app.register(rateLimit, { global: false });
await app.register(multipart, { limits: { fileSize: 20 * 1024 * 1024, files: 1, fields: 10 } });

// --- vaizdo apdorojimas: EXIF orientacija, metaduomenys (GPS!) pašalinami, webp ---
async function processImage(buf) {
  const base = sharp(buf, { failOn: 'error' }).rotate();
  const meta = await base.metadata();
  if (!meta.width || meta.width < 200 || meta.height < 200) throw new Error('Image too small');
  const id = randomUUID();
  const full = await base.clone().resize(2048, 2048, { fit: 'inside', withoutEnlargement: true }).webp({ quality: 82 }).toBuffer({ resolveWithObject: true });
  const thumb = await base.clone().resize(256, 256, { fit: 'cover', position: 'attention' }).webp({ quality: 78 }).toBuffer();
  const { dominant } = await sharp(thumb).stats();
  await writeFile(path.join(UPLOAD_DIR, id + '.webp'), full.data);
  await writeFile(path.join(UPLOAD_DIR, id + '_t.webp'), thumb);
  const hex = '#' + [dominant.r, dominant.g, dominant.b].map(v => v.toString(16).padStart(2, '0')).join('');
  return { photo: `${PUBLIC_UPLOAD_URL}/${id}.webp`, thumb: `${PUBLIC_UPLOAD_URL}/${id}_t.webp`, width: full.info.width, height: full.info.height, color: hex };
}

const takenAt = v => { const d = new Date(String(v ?? '')); return isNaN(+d) || +d > Date.now() + 864e5 || d.getUTCFullYear() < 1990 ? null : d.toISOString(); };
const clean = (s, max) => String(s ?? '').replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, ' ').trim().slice(0, max);
const CATEGORIES = ['secret', 'history', 'nature', 'urban', 'viewpoint', 'abandoned', 'water', 'other'];
const isId = s => /^[0-9a-f-]{36}$/.test(String(s));

// ---------------- Autentifikacija ----------------
// MVP: „guest“ paskyra įrenginyje (bearer tokenas). Vėliau ta pati users lentelė pririšama prie passkeys/OAuth.
import { createHash, randomBytes } from 'node:crypto';
const sha = t => createHash('sha256').update(t).digest();
app.decorateRequest('user', null);
app.addHook('preHandler', async req => {
  const h = req.headers.authorization;
  if (h?.startsWith('Bearer ')) {
    const { rows } = await db.query('SELECT id, display_name FROM users WHERE token_hash = $1', [sha(h.slice(7).trim())]);
    req.user = rows[0] || null;
  }
});
const needUser = (req, reply) => { if (!req.user) { reply.code(401).send({ error: 'Sign in required' }); return false; } return true; };

app.post('/api/auth/guest', { config: { rateLimit: { max: 10, timeWindow: '1 hour' } } }, async req => {
  const token = randomBytes(32).toString('base64url');
  const { rows } = await db.query('INSERT INTO users (display_name, token_hash) VALUES ($1, $2) RETURNING id, display_name',
    [clean(req.body?.display_name, 40), sha(token)]);
  return { token, user: rows[0] };
});
app.get('/api/me', async (req, reply) => needUser(req, reply) && req.user);
app.patch('/api/me', async (req, reply) => {
  if (!needUser(req, reply)) return;
  const { rows } = await db.query('UPDATE users SET display_name = $2 WHERE id = $1 RETURNING id, display_name', [req.user.id, clean(req.body?.display_name, 40)]);
  return rows[0];
});

// ---------------- Vietos ----------------
// viešai – apytikslės (public_geom) koordinatės; tikslias mato tik autorius
const SPOT_COLS = (uid) => `s.id, s.n::int AS n, s.title, s.description, s.category, s.score, s.comments_count, s.approx,
  COALESCE(NULLIF(u.display_name, ''), s.author) AS author, s.photo, s.thumb, s.width, s.height, s.color, s.created_at, s.taken_at,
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
  // apytikslė vieta: atsitiktinis poslinkis 150–400 m
  const r = (150 + Math.random() * 250) / 111320, a = Math.random() * 2 * Math.PI;
  const plat = approx ? lat + r * Math.sin(a) : lat, plon = approx ? lon + (r * Math.cos(a)) / Math.cos(lat * Math.PI / 180) : lon;
  const { rows } = await db.query(
    `INSERT INTO spots (title, description, author, geom, public_geom, photo, thumb, width, height, color, taken_at, category, approx, user_id)
     VALUES ($1,$2,$3, ST_SetSRID(ST_MakePoint($4,$5),4326), ST_SetSRID(ST_MakePoint($6,$7),4326), $8,$9,$10,$11,$12,$13,$14,$15,$16)
     RETURNING id`,
    [title, clean(f.description, 5000), clean(f.author, 60), lon, lat, plon, plat, img.photo, img.thumb, img.width, img.height, img.color,
     takenAt(f.taken_at), category, approx, userId]);
  bumpVersion();
  return getSpot(rows[0].id, userId);
}
async function getSpot(id, uid) {
  const { rows } = await db.query(`SELECT ${SPOT_COLS('$2::uuid')} FROM spots s LEFT JOIN users u ON u.id = s.user_id WHERE s.id = $1 AND NOT s.hidden`, [id, uid]);
  return rows[0];
}

let version = Date.now(), cache = null;
const bumpVersion = () => { version = Date.now(); cache = null; };

if (process.env.SERVE_UPLOADS === '1') {
  const { createReadStream } = await import('node:fs');
  app.get(PUBLIC_UPLOAD_URL + '/:file', (req, reply) => {
    const f = path.basename(req.params.file); if (!/^[\w-]+\.webp$/.test(f)) return reply.code(404).send();
    reply.type('image/webp').header('Cache-Control', 'public, max-age=31536000, immutable').send(createReadStream(path.join(UPLOAD_DIR, f)));
  });
}

app.get('/api/health', async () => ({ ok: true, version: 2 }));

// žemėlapiui: visi taškai (klasterizuoja klientas), ETag
app.get('/api/spots', async (req, reply) => {
  const etag = `"v${version}"`;
  reply.header('ETag', etag).header('Cache-Control', 'public, max-age=10');
  if (req.headers['if-none-match'] === etag) return reply.code(304).send();
  if (!cache) {
    const { rows } = await db.query(`SELECT json_build_object('type','FeatureCollection','features', COALESCE(json_agg(json_build_object(
      'type','Feature','id',n,'geometry',json_build_object('type','Point','coordinates',json_build_array(round(ST_X(public_geom)::numeric,5),round(ST_Y(public_geom)::numeric,5))),
      'properties',json_build_object('n',n,'id',id,'title',title,'thumb',thumb,'color',color,'category',category,'score',score)) ORDER BY n), '[]'::json)) fc FROM spots WHERE NOT hidden`);
    cache = JSON.stringify(rows[0].fc);
  }
  reply.type('application/json').send(cache);
});

// Feed: hot | new | top | near (+ kategorija), puslapiavimas offset/limit
app.get('/api/feed', async req => {
  const q = req.query, limit = Math.min(30, Math.max(1, +q.limit || 10)), offset = Math.max(0, +q.offset || 0);
  const lat = Number(q.lat), lon = Number(q.lon), hasLoc = Number.isFinite(lat) && Number.isFinite(lon);
  const params = [req.user?.id ?? null, limit, offset];
  let where = 'NOT s.hidden', dist = 'NULL::float';
  if (CATEGORIES.includes(q.category)) { params.push(q.category); where += ` AND s.category = $${params.length}`; }
  if (hasLoc) { params.push(lon, lat); dist = `ST_DistanceSphere(s.public_geom, ST_SetSRID(ST_MakePoint($${params.length - 1}, $${params.length}), 4326))`; }
  const order = q.sort === 'new' ? 's.created_at DESC'
    : q.sort === 'top' ? 's.score DESC, s.created_at DESC'
    : q.sort === 'near' && hasLoc ? `s.public_geom <-> ST_SetSRID(ST_MakePoint($${params.length - 1}, $${params.length}), 4326)`
    : `(s.score + s.comments_count * 0.5 + 1) / power(extract(epoch FROM now() - s.created_at) / 3600 + 2, 1.5) DESC`; // hot
  const { rows } = await db.query(`SELECT ${SPOT_COLS('$1::uuid')}, ${dist} AS distance FROM spots s LEFT JOIN users u ON u.id = s.user_id
    WHERE ${where} ORDER BY ${order} LIMIT $2 OFFSET $3`, params);
  return { items: rows, next: rows.length === limit ? offset + limit : null };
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

// balsavimas: value 1 | -1 | 0 (atšaukti)
app.post('/api/spots/:id/vote', { config: { rateLimit: { max: 300, timeWindow: '1 hour' } } }, async (req, reply) => {
  if (!needUser(req, reply) || !isId(req.params.id)) return;
  const v = Number(req.body?.value);
  if (v === 0) await db.query('DELETE FROM votes WHERE user_id = $1 AND spot_id = $2', [req.user.id, req.params.id]);
  else if (v === 1 || v === -1) await db.query(`INSERT INTO votes (user_id, spot_id, value) VALUES ($1,$2,$3)
    ON CONFLICT (user_id, spot_id) DO UPDATE SET value = EXCLUDED.value`, [req.user.id, req.params.id, v]);
  else return reply.code(400).send({ error: 'value must be -1, 0 or 1' });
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
  if (!needUser(req, reply) || !isId(req.params.id)) return;
  const body = clean(req.body?.body, 1000); if (!body) return reply.code(400).send({ error: 'Empty comment' });
  const { rows } = await db.query(`INSERT INTO comments (spot_id, user_id, body) VALUES ($1,$2,$3)
    RETURNING id, body, created_at, true AS mine`, [req.params.id, req.user.id, body]);
  return reply.code(201).send({ ...rows[0], author: req.user.display_name || 'Explorer' });
});

app.post('/api/report', { config: { rateLimit: { max: 30, timeWindow: '1 hour' } } }, async req => {
  const b = req.body || {};
  await db.query('INSERT INTO reports (spot_id, comment_id, user_id, reason) VALUES ($1,$2,$3,$4)',
    [isId(b.spot_id) ? b.spot_id : null, isId(b.comment_id) ? b.comment_id : null, req.user?.id ?? null, clean(b.reason, 300)]);
  return { ok: true };
});

// ---------------- Pradiniai duomenys ----------------
async function seed() {
  const { rows } = await db.query('SELECT count(*)::int c FROM spots');
  const list = JSON.parse(await readFile(new URL('./seed-spots.json', import.meta.url)));
  if (rows[0].c > 0) { // atnaujinam esamų pavyzdžių istoriją/kategoriją
    for (const s of list) await db.query('UPDATE spots SET description = $2, category = $3 WHERE title = $1 AND user_id IS NULL', [s.title, s.description, s.category || 'other']);
    bumpVersion(); return;
  }
  for (const s of list) {
    try {
      const r = await fetch(s.image, { headers: { 'User-Agent': 'TerraGlobe/1.0 (seed)' } });
      if (!r.ok) throw new Error(r.status);
      await insertSpot(s, await processImage(Buffer.from(await r.arrayBuffer())));
      app.log.info('seeded ' + s.title);
    } catch (e) { app.log.warn('seed failed ' + s.title + ': ' + e.message); }
  }
}

await app.listen({ port: +PORT, host: '0.0.0.0' });
if (process.env.SEED === '1') seed().catch(e => app.log.error(e));
