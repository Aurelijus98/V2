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
const clean = (s, max) => String(s ?? '').replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, max);

async function insertSpot(f, img) {
  const lat = Number(f.lat), lon = Number(f.lon);
  if (!Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 85 || Math.abs(lon) > 180) throw new Error('Bad coordinates');
  const title = clean(f.title, 120); if (!title) throw new Error('Title required');
  const { rows } = await db.query(
    `INSERT INTO spots (title, description, author, geom, photo, thumb, width, height, color, taken_at)
     VALUES ($1,$2,$3, ST_SetSRID(ST_MakePoint($4,$5),4326), $6,$7,$8,$9,$10,$11)
     RETURNING id, n::int AS n, title, description, author, photo, thumb, width, height, color, created_at, taken_at, ST_X(geom) lon, ST_Y(geom) lat`,
    [title, clean(f.description, 2000), clean(f.author, 60), lon, lat, img.photo, img.thumb, img.width, img.height, img.color, takenAt(f.taken_at)]);
  bumpVersion();
  return rows[0];
}

// --- GeoJSON visiems taškams (klasterizuoja klientas); ETag kešavimas ---
let version = Date.now(), cache = null;
const bumpVersion = () => { version = Date.now(); cache = null; };

// dev režimui be nginx: SERVE_UPLOADS=1
if (process.env.SERVE_UPLOADS === '1') {
  const { createReadStream } = await import('node:fs');
  app.get(PUBLIC_UPLOAD_URL + '/:file', (req, reply) => {
    const f = path.basename(req.params.file); if (!/^[\w-]+\.webp$/.test(f)) return reply.code(404).send();
    reply.type('image/webp').header('Cache-Control', 'public, max-age=31536000, immutable').send(createReadStream(path.join(UPLOAD_DIR, f)));
  });
}

app.get('/api/health', async () => ({ ok: true }));

app.get('/api/spots', async (req, reply) => {
  const etag = `"v${version}"`;
  reply.header('ETag', etag).header('Cache-Control', 'public, max-age=10');
  if (req.headers['if-none-match'] === etag) return reply.code(304).send();
  if (!cache) {
    const { rows } = await db.query(`SELECT json_build_object('type','FeatureCollection','features', COALESCE(json_agg(json_build_object(
      'type','Feature','id',n,'geometry',json_build_object('type','Point','coordinates',json_build_array(round(ST_X(geom)::numeric,5),round(ST_Y(geom)::numeric,5))),
      'properties',json_build_object('n',n,'id',id,'title',title,'thumb',thumb,'color',color)) ORDER BY n), '[]'::json)) fc FROM spots WHERE NOT hidden`);
    cache = JSON.stringify(rows[0].fc);
  }
  reply.type('application/json').send(cache);
});

app.get('/api/spots/:id', async (req, reply) => {
  if (!/^[0-9a-f-]{36}$/.test(req.params.id)) return reply.code(400).send({ error: 'bad id' });
  const { rows } = await db.query(`SELECT id, n::int AS n, title, description, author, photo, thumb, width, height, color, created_at, taken_at,
    ST_X(geom) lon, ST_Y(geom) lat FROM spots WHERE id = $1 AND NOT hidden`, [req.params.id]);
  if (!rows[0]) return reply.code(404).send({ error: 'not found' });
  return rows[0];
});

app.post('/api/spots', { config: { rateLimit: { max: 20, timeWindow: '1 hour' } } }, async (req, reply) => {
  const fields = {}; let buf = null;
  for await (const part of req.parts()) {
    if (part.type === 'file') {
      if (!/^image\//.test(part.mimetype)) return reply.code(415).send({ error: 'Only images' });
      buf = await part.toBuffer();
    } else fields[part.fieldname] = part.value;
  }
  if (!buf) return reply.code(400).send({ error: 'Photo required' });
  try {
    const img = await processImage(buf);
    return reply.code(201).send(await insertSpot(fields, img));
  } catch (e) { return reply.code(400).send({ error: e.message }); }
});

// --- pradiniai duomenys (Wikimedia Commons nuotraukos) ---
async function seed() {
  const { rows } = await db.query('SELECT count(*)::int c FROM spots');
  if (rows[0].c > 0) return;
  const list = JSON.parse(await readFile(new URL('./seed-spots.json', import.meta.url)));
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
