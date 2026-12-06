// GPS be Google: pozicijos keliauja į mūsų pačių Traccar serverį (https://www.traccar.org, atviro kodo GPS sekimo platforma).
//  • Telefonas (naršyklė) navigacijos / dalinimosi metu siunčia savo GPS tašką čia → mes perduodam Traccar'ui OsmAnd protokolu.
//  • Kiekvienas naudotojas Traccar'e yra „įrenginys“; jo identifikatorius – maiša nuo vartotojo ID (jokių asmens duomenų).
//  • Gyvos vietos nuoroda (?follow=…) skaito paskutines pozicijas iš Traccar REST API.
//  • Tą patį įrenginio ID galima įvesti į nemokamą „Traccar Client“ programėlę – tada vieta siunčiama ir fone.
import { createHash, randomBytes } from 'node:crypto';

const { TRACCAR_URL, TRACCAR_OSMAND_URL, TRACCAR_USER, TRACCAR_PASSWORD, GPS_SALT = 'veromaps-gps' } = process.env;
export const gpsEnabled = !!(TRACCAR_URL && TRACCAR_OSMAND_URL && TRACCAR_USER && TRACCAR_PASSWORD);

const auth = 'Basic ' + Buffer.from(`${TRACCAR_USER}:${TRACCAR_PASSWORD}`).toString('base64');
const deviceUid = userId => 'vm-' + createHash('sha256').update(GPS_SALT + ':' + userId).digest('hex').slice(0, 16);

async function traccar(path, init = {}) {
  const r = await fetch(TRACCAR_URL + path, { ...init, headers: { authorization: auth, accept: 'application/json', ...(init.body ? { 'content-type': 'application/json' } : {}), ...init.headers },
    signal: AbortSignal.timeout(8000) });
  if (!r.ok) throw Object.assign(new Error(`traccar ${path.split('?')[0]} ${r.status}`), { status: r.status });
  return r.status === 204 ? null : r.json();
}

// Pirmas paleidimas: tuščiame Traccar pirmas užregistruotas naudotojas tampa administratoriumi → juo jungiasi mūsų API.
// Traccar (Java + DB migracijos) pirmą kartą kyla iki minutės – bandom tol, kol pavyks (API veikia ir be jo, tik be GPS).
async function bootstrap(log, onReady) {
  for (let attempt = 0; ; attempt++) {
    try { await traccar('/api/devices?limit=1'); onReady(); log.info('traccar: connected'); return; }
    catch (e) {
      if (e.status === 401) {
        const r = await fetch(TRACCAR_URL + '/api/users', { method: 'POST', headers: { 'content-type': 'application/json' }, signal: AbortSignal.timeout(8000),
          body: JSON.stringify({ name: 'VeroMaps', email: TRACCAR_USER, password: TRACCAR_PASSWORD }) }).catch(() => null);
        if (r?.ok) { log.info('traccar: created admin account ' + TRACCAR_USER); continue; }
        log.error('traccar: login failed – TRACCAR_USER / TRACCAR_PASSWORD do not match the Traccar admin account'); return;
      }
      if (attempt === 15) log.warn('traccar: still not reachable at ' + TRACCAR_URL + ' – retrying in the background');
      await new Promise(res => setTimeout(res, attempt < 15 ? 2000 : 15000));
    }
  }
}

const devices = new Map(); // uniqueId -> Traccar device id
async function ensureDevice(user) {
  const uid = deviceUid(user.id);
  if (devices.has(uid)) return { uid, id: devices.get(uid) };
  let [d] = await traccar('/api/devices?uniqueId=' + encodeURIComponent(uid));
  if (!d) d = await traccar('/api/devices', { method: 'POST', body: JSON.stringify({ name: user.display_name || 'Guest', uniqueId: uid, category: 'person' }) });
  devices.set(uid, d.id);
  if (devices.size > 100_000) devices.delete(devices.keys().next().value);
  return { uid, id: d.id };
}

const num = (v, lo, hi) => { const n = Number(v); return Number.isFinite(n) && n >= lo && n <= hi ? n : null; };

export function registerGps(app, db, { needUser }) {
  let ready = false;
  if (gpsEnabled) bootstrap(app.log, () => { ready = true; });

  app.get('/api/gps/status', async (req, reply) => { reply.header('cache-control', 'no-store'); return { enabled: gpsEnabled && ready }; });

  // Vienas GPS taškas iš telefono → Traccar (OsmAnd protokolas). Navigacijos metu ~kas 3–5 s.
  app.post('/api/gps/position', { config: { rateLimit: { max: 2400, timeWindow: '1 hour' } } }, async (req, reply) => {
    if (!needUser(req, reply)) return;
    if (!ready) return reply.code(503).send({ error: 'GPS server is not available' });
    const b = req.body || {}, lat = num(b.lat, -90, 90), lon = num(b.lon, -180, 180);
    if (lat == null || lon == null) return reply.code(400).send({ error: 'Bad position' });
    const t = num(Date.parse(b.t), Date.now() - 864e5, Date.now() + 60e3) ?? Date.now();
    const { uid } = await ensureDevice(req.user);
    const q = new URLSearchParams({ id: uid, lat: String(lat), lon: String(lon), timestamp: String(Math.round(t / 1000)) });
    const speed = num(b.speed, 0, 150), heading = num(b.heading, 0, 360), alt = num(b.altitude, -500, 9000), acc = num(b.accuracy, 0, 5000);
    if (speed != null) q.set('speed', (speed * 1.943844).toFixed(2)); // m/s → mazgai (OsmAnd protokolo vienetai)
    if (heading != null) q.set('bearing', heading.toFixed(0));
    if (alt != null) q.set('altitude', alt.toFixed(0));
    if (acc != null) q.set('accuracy', acc.toFixed(0));
    const r = await fetch(TRACCAR_OSMAND_URL + '/?' + q, { signal: AbortSignal.timeout(5000) }).catch(() => null);
    if (!r?.ok) { devices.delete(uid); return reply.code(502).send({ error: 'GPS server rejected the position' }); }
    return reply.code(204).send();
  });

  // Gyvos vietos nuoroda (15 min – 8 h)
  app.post('/api/gps/share', { config: { rateLimit: { max: 60, timeWindow: '1 hour' } } }, async (req, reply) => {
    if (!needUser(req, reply)) return;
    if (!ready) return reply.code(503).send({ error: 'GPS server is not available' });
    const minutes = Math.round(num(req.body?.minutes, 15, 480) ?? 60);
    const { uid } = await ensureDevice(req.user);
    const token = randomBytes(12).toString('base64url');
    const { rows } = await db.query(`INSERT INTO gps_shares (token, user_id, expires_at) VALUES ($1, $2, now() + make_interval(mins => $3)) RETURNING expires_at`,
      [token, req.user.id, minutes]);
    return { token, expires: rows[0].expires_at, device: uid };
  });
  app.delete('/api/gps/share/:token', async (req, reply) => {
    if (!needUser(req, reply)) return;
    await db.query('UPDATE gps_shares SET expires_at = LEAST(expires_at, now()) WHERE token = $1 AND user_id = $2', [req.params.token, req.user.id]);
    return reply.code(204).send();
  });

  // Viešas: ką mato nuorodą gavęs draugas. Taškai – iš Traccar (tik nuo dalinimosi pradžios, ne senesni nei 2 h).
  const liveCache = new Map();
  app.get('/api/gps/live/:token', async (req, reply) => {
    reply.header('cache-control', 'no-store');
    const token = String(req.params.token).slice(0, 40), hit = liveCache.get(token);
    if (hit && hit.exp > Date.now()) return hit.body;
    const { rows } = await db.query(`SELECT s.user_id, s.created_at, s.expires_at, s.expires_at > now() AS active, u.display_name
      FROM gps_shares s JOIN users u ON u.id = s.user_id WHERE s.token = $1`, [token]);
    if (!rows[0]) return reply.code(404).send({ error: 'This live location link does not exist' });
    const s = rows[0];
    let body = { name: s.display_name || 'Guest', expires: s.expires_at, active: s.active, last: null, trail: [] };
    if (s.active && ready) {
      const { id } = await ensureDevice({ id: s.user_id, display_name: s.display_name });
      const from = new Date(Math.max(+new Date(s.created_at) - 120e3, Date.now() - 2 * 36e5)).toISOString(); // 2 min paklaida telefono laikrodžiui
      const pos = await traccar(`/api/positions?deviceId=${id}&from=${from}&to=${new Date(Date.now() + 60e3).toISOString()}`).catch(() => []);
      const step = Math.max(1, Math.ceil(pos.length / 400));
      const last = pos[pos.length - 1];
      body = { ...body, trail: pos.filter((_, i) => i % step === 0 || i === pos.length - 1).map(p => [+p.longitude.toFixed(6), +p.latitude.toFixed(6)]),
        last: last ? { lat: last.latitude, lon: last.longitude, t: last.fixTime, speed: last.speed / 1.943844, heading: last.course, accuracy: last.accuracy || null } : null };
    }
    liveCache.set(token, { exp: Date.now() + 2500, body });
    if (liveCache.size > 5000) liveCache.delete(liveCache.keys().next().value);
    return body;
  });
}
