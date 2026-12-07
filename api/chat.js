// Susirašinėjimas per mūsų Matrix serverį (Synapse, https://matrix.org) – tik:
//  • asmeninės žinutės (DM) tarp dviejų žmonių;
//  • oficialūs serverio kanalai – miestai ir temos (juos kuria tik šis API per „veromaps“ botą);
//  • draugų grupės, kurias kuria patys žmonės (privačios, tik su kvietimu).
// Atskirų grupių kiekvienai nuotraukai nėra – po vietomis lieka komentarai.
// Prisijungimas: API išduoda trumpalaikį JWT (Synapse jwt_config), naršyklė su juo jungiasi tiesiai prie Synapse (/_matrix per nginx).
// Matrix ID – maiša nuo vartotojo ID (kaip ir Traccar), todėl mūsų vidiniai ID niekur neatskleidžiami.
import { createHash, createHmac } from 'node:crypto';
import { readFileSync } from 'node:fs';

const { MATRIX_URL, MATRIX_SERVER_NAME, MATRIX_JWT_SECRET, CHAT_SALT = 'veromaps-chat', MATRIX_BOT = 'veromaps' } = process.env;
export const chatEnabled = !!(MATRIX_URL && MATRIX_SERVER_NAME && MATRIX_JWT_SECRET);

const b64 = o => Buffer.from(JSON.stringify(o)).toString('base64url');
function jwt(sub, ttl = 300) {
  const now = Math.floor(Date.now() / 1000), h = b64({ alg: 'HS256', typ: 'JWT' }), p = b64({ sub, iss: 'veromaps', iat: now, exp: now + ttl });
  return `${h}.${p}.${createHmac('sha256', MATRIX_JWT_SECRET).update(`${h}.${p}`).digest('base64url')}`;
}
export const localpart = userId => 'vm' + createHash('sha256').update(CHAT_SALT + ':' + userId).digest('hex').slice(0, 20);
const mxid = local => `@${local}:${MATRIX_SERVER_NAME}`;

async function mx(path, { token, method = 'GET', body, timeout = 8000 } = {}, tries = 3) {
  const r = await fetch(MATRIX_URL + '/_matrix/client/v3' + path, { method, signal: AbortSignal.timeout(timeout),
    headers: { ...(token ? { authorization: 'Bearer ' + token } : {}), ...(body ? { 'content-type': 'application/json' } : {}) }, body: body && JSON.stringify(body) });
  const j = await r.json().catch(() => ({}));
  if (r.status === 429 && tries > 1 && (j.retry_after_ms ?? 1000) <= 15000) { // Synapse riboja dažnį – palaukiam, kiek prašo
    await new Promise(res => setTimeout(res, (j.retry_after_ms ?? 1000) + 100));
    return mx(path, { token, method, body, timeout }, tries - 1);
  }
  if (!r.ok) throw Object.assign(new Error(`matrix ${path.split('?')[0]} ${r.status} ${j.errcode || ''}`), { status: r.status, errcode: j.errcode });
  return j;
}
// fiksuotas įrenginio ID: pakartotinis prisijungimas pakeičia seną raktą, o ne kaupia „įrenginius“
const login = (local, device = 'VEROMAPS_API') => mx('/login', { method: 'POST', body: { type: 'org.matrix.login.jwt', token: jwt(local), device_id: device, initial_device_display_name: 'VeroMaps API' } });

// Oficialūs kanalai: api/chat-channels.json (arba CHAT_CHANNELS – kelias į kitą failą)
function loadChannels() {
  try { return JSON.parse(readFileSync(process.env.CHAT_CHANNELS || new URL('./chat-channels.json', import.meta.url), 'utf8')); }
  catch { return []; }
}

export function registerChat(app, db, { needUser }) {
  const log = app.log;
  let ready = false, bot = null, channels = [];

  // Botas sukuria trūkstamus kanalus (pagal #alias) – vieną kartą, saugu paleisti kelis kartus ir su keliais API egzemplioriais
  async function ensureChannels() {
    bot = await login(MATRIX_BOT);
    await mx(`/profile/${encodeURIComponent(bot.user_id)}/displayname`, { token: bot.access_token, method: 'PUT', body: { displayname: 'VeroMaps' } }).catch(() => {});
    const out = [];
    for (const c of loadChannels()) {
      const alias = `#${c.slug}:${MATRIX_SERVER_NAME}`;
      let roomId = await mx('/directory/room/' + encodeURIComponent(alias), { token: bot.access_token }).then(r => r.room_id, e => { if (e.status === 404) return null; throw e; });
      // Self-healing: a channel whose creation was cut short (alias exists, room has no join rules) cannot be joined → recreate it
      if (roomId && !(await mx(`/rooms/${encodeURIComponent(roomId)}/state/m.room.join_rules`, { token: bot.access_token }).then(r => r.join_rule === 'public', () => false))) {
        log.warn(`chat: channel ${alias} is broken, recreating it`);
        await mx('/directory/room/' + encodeURIComponent(alias), { token: bot.access_token, method: 'DELETE' }).catch(() => {});
        roomId = null;
      }
      if (!roomId) {
        roomId = (await mx('/createRoom', { token: bot.access_token, method: 'POST', body: {
          preset: 'public_chat', visibility: 'public', room_alias_name: c.slug, name: c.name, topic: c.topic,
          initial_state: [{ type: 'm.room.history_visibility', state_key: '', content: { history_visibility: 'world_readable' } },
            { type: 'm.room.guest_access', state_key: '', content: { guest_access: 'forbidden' } }],
          // visi gali rašyti; nustatymus (pavadinimą, temą, teises) keičia tik botas
          power_level_content_override: { users_default: 0, // kūrėjas (botas) nuo 12 kambario versijos turi visas teises savaime
            events_default: 0, state_default: 100, invite: 0, redact: 50, kick: 50, ban: 50,
            events: { 'm.room.name': 100, 'm.room.topic': 100, 'm.room.avatar': 100, 'm.room.power_levels': 100, 'm.room.canonical_alias': 100, 'm.room.encryption': 100 } },
        } })).room_id;
        log.info(`chat: created channel ${alias}`);
      }
      out.push({ room_id: roomId, alias, slug: c.slug, kind: c.kind, name: c.name, topic: c.topic, icon: c.icon });
    }
    channels = out;
  }
  if (chatEnabled) (async () => {
    for (let attempt = 0; ; attempt++) {
      try { await ensureChannels(); ready = true; log.info(`chat: connected, ${channels.length} channels`); return; }
      catch (e) { if (attempt === 15) log.warn('chat: Matrix not reachable at ' + MATRIX_URL + ' – retrying in the background (' + e.message + ')'); }
      await new Promise(r => setTimeout(r, attempt < 15 ? 2000 : 15000));
    }
  })();

  // Paskyra Matrix'e atsiranda per pirmą JWT prisijungimą; vardas – tas pats, kaip programėlėje
  const provisioned = new Map();
  async function provision(userId, name) {
    const local = localpart(userId);
    if (provisioned.get(local) === name) return mxid(local);
    const s = await login(local, 'VEROMAPS_SETUP');
    await mx(`/profile/${encodeURIComponent(s.user_id)}/displayname`, { token: s.access_token, method: 'PUT', body: { displayname: name || 'Explorer' } }).catch(() => {});
    await mx('/logout', { token: s.access_token, method: 'POST', body: {} }).catch(() => {});
    provisioned.set(local, name); if (provisioned.size > 50_000) provisioned.delete(provisioned.keys().next().value);
    return s.user_id;
  }

  app.get('/api/chat/status', async (req, reply) => { reply.header('cache-control', 'no-store'); return { enabled: chatEnabled && ready, server: chatEnabled ? MATRIX_SERVER_NAME : null }; });

  // Prisijungimas: trumpalaikis JWT → naršyklė pati jungiasi prie /_matrix/client/v3/login
  app.post('/api/chat/login', { config: { rateLimit: { max: 120, timeWindow: '1 hour' } } }, async (req, reply) => {
    if (!needUser(req, reply)) return;
    if (!ready) return reply.code(503).send({ error: 'Chat server is not available' });
    reply.header('cache-control', 'no-store');
    const local = localpart(req.user.id);
    // homeserver: where the app talks to Matrix. Empty = the same address as the API (nginx forwards /_matrix/).
    return { jwt: jwt(local, 120), user_id: mxid(local), server: MATRIX_SERVER_NAME, homeserver: process.env.MATRIX_PUBLIC_URL || '', name: req.user.display_name || 'Explorer' };
  });

  app.get('/api/chat/channels', async (req, reply) => {
    if (!ready) return reply.code(503).send({ error: 'Chat server is not available' });
    reply.header('cache-control', 'public, max-age=300');
    return channels;
  });

  // „Parašyk“ komentaro autoriui: randam jo Matrix ID (be vidinio ID atskleidimo) ir paruošiam paskyrą, kad kvietimas jį pasiektų
  app.post('/api/chat/contact', { config: { rateLimit: { max: 120, timeWindow: '1 hour' } } }, async (req, reply) => {
    if (!needUser(req, reply)) return;
    if (!ready) return reply.code(503).send({ error: 'Chat server is not available' });
    const cid = String(req.body?.comment_id || '');
    if (!/^[0-9a-f-]{36}$/.test(cid)) return reply.code(400).send({ error: 'Bad comment' });
    const { rows } = await db.query(`SELECT u.id, COALESCE(NULLIF(u.display_name, ''), 'Explorer') AS name FROM comments c JOIN users u ON u.id = c.user_id WHERE c.id = $1 AND NOT c.hidden`, [cid]);
    if (!rows[0]) return reply.code(404).send({ error: 'This person can no longer be messaged' });
    if (rows[0].id === req.user.id) return reply.code(400).send({ error: 'That is you' });
    return { user_id: await provision(rows[0].id, rows[0].name), name: rows[0].name };
  });

  // Vardo pakeitimas programėlėje → ir Matrix'e (jei paskyra jau yra)
  return {
    async rename(userId, name) {
      if (!chatEnabled || !ready) return;
      const id = mxid(localpart(userId));
      const exists = await mx('/profile/' + encodeURIComponent(id), { token: bot.access_token }).then(() => true, () => false); // nesinaudojusiems pokalbiais paskyros nekuriam
      if (!exists) return;
      provisioned.delete(localpart(userId));
      await provision(userId, name).catch(e => log.warn('chat: rename – ' + e.message));
    },
  };
}
