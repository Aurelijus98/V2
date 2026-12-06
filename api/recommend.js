// „For you“ srautas su Gorse (https://gorse.io) – atviro kodo rekomendacijų sistema, veikia mūsų serveryje.
//  • Kiekviena vieta Gorse'e yra „item“: kategorija + žymos (kategorija, regiono langeliai), kad būtų „panašios vietos“.
//  • Ką žmogus daro, keliauja kaip „feedback“: like (▲), comment, share, open (atidarė), navigate (Directions / Fly),
//    read (matė sraute; reikšmė – sekundės ekrane). Iš to Gorse mokosi (matricų faktorizacija + FM reitingavimas).
//  • Prisijungusiam – asmeninės rekomendacijos; anonimui – pagal šios sesijos veiksmus (session recommend).
//  • Gorse neveikia ar dar nieko nežino → tas pats srautas iš mūsų DB („hot“), naudotojas skirtumo nemato.
import { createHash } from 'node:crypto';

const { GORSE_URL, GORSE_API_KEY = '' } = process.env;
export const gorseEnabled = !!GORSE_URL;

const TYPES = new Set(['read', 'open', 'share', 'navigate']); // iš kliento; like ir comment – serverio pusėje (balsai, komentarai)
const isId = s => /^[0-9a-f-]{36}$/.test(String(s));

async function gorse(path, init = {}, timeout = 4000) {
  const r = await fetch(GORSE_URL + path, { ...init, signal: AbortSignal.timeout(timeout),
    headers: { 'x-api-key': GORSE_API_KEY, accept: 'application/json', ...(init.body ? { 'content-type': 'application/json' } : {}) } });
  if (!r.ok) throw Object.assign(new Error(`gorse ${path.split('?')[0]} ${r.status}`), { status: r.status });
  return r.json();
}

// geohash – regiono „langeliai“ panašumui (5 ženklai ≈ 5 km, 3 ≈ 150 km)
const B32 = '0123456789bcdefghjkmnpqrstuvwxyz';
function geohash(lat, lon, len) {
  let latR = [-90, 90], lonR = [-180, 180], even = true, bit = 0, ch = 0, out = '';
  while (out.length < len) {
    const r = even ? lonR : latR, v = even ? lon : lat, mid = (r[0] + r[1]) / 2;
    if (v >= mid) { ch = (ch << 1) | 1; r[0] = mid; } else { ch <<= 1; r[1] = mid; }
    even = !even;
    if (++bit === 5) { out += B32[ch]; bit = 0; ch = 0; }
  }
  return out;
}
const toItem = s => ({
  ItemId: s.id, IsHidden: !!s.hidden, Categories: [s.category || 'other'], Timestamp: new Date(s.created_at).toISOString(), Comment: String(s.title || '').slice(0, 200),
  Labels: { tags: [s.category || 'other', ...(Number.isFinite(+s.lat) ? ['g3:' + geohash(+s.lat, +s.lon, 3), 'g5:' + geohash(+s.lat, +s.lon, 5)] : [])] },
});

export function registerRecommend(app, db, { feedPage, spotsByIds }) {
  let ready = false;
  const log = app.log;

  // ---------- sinchronizacija į Gorse ----------
  const queue = []; let flushing = false;
  const send = (fb, overwrite = false) => { if (!gorseEnabled) return; queue.push({ fb, overwrite }); if (queue.length > 20000) queue.shift(); flush(); };
  async function flush() {
    if (flushing || !ready || !queue.length) return;
    flushing = true;
    try {
      while (queue.length) {
        const batch = queue.splice(0, 200), put = batch.filter(b => b.overwrite).map(b => b.fb), post = batch.filter(b => !b.overwrite).map(b => b.fb);
        if (post.length) await gorse('/api/feedback', { method: 'POST', body: JSON.stringify(post) });
        if (put.length) await gorse('/api/feedback', { method: 'PUT', body: JSON.stringify(put) });
      }
    } catch (e) { log.warn('gorse: feedback not sent – ' + e.message); }
    finally { flushing = false; }
  }
  const fb = (type, userId, itemId, value = 1) => ({ FeedbackType: type, UserId: String(userId), ItemId: String(itemId), Value: value, Timestamp: new Date().toISOString() });

  const hooks = {
    item(s) { if (gorseEnabled && ready) gorse('/api/item', { method: 'POST', body: JSON.stringify(toItem(s)) }).catch(e => log.warn('gorse: item – ' + e.message)); },
    async vote(userId, spotId, value) {
      if (!gorseEnabled || !ready) return;
      if (value === 1) send(fb('like', userId, spotId), true);
      else await gorse(`/api/feedback/like/${encodeURIComponent(userId)}/${encodeURIComponent(spotId)}`, { method: 'DELETE' }).catch(() => {});
      if (value === -1) send(fb('read', userId, spotId, 0), true); // ▼ – „neįdomu“: matė, bet nepatiko
    },
    comment(userId, spotId) { send(fb('comment', userId, spotId)); },
  };

  // Pirmas paleidimas: visos esamos vietos, balsai ir komentarai → Gorse (vieną kartą; app_state įsimena)
  async function backfill() {
    const done = await db.query(`SELECT value FROM app_state WHERE key = 'gorse_backfill'`).then(r => r.rows[0]?.value, () => null);
    if (done === 'v1') return;
    log.info('gorse: first sync of places and feedback…');
    let last = -1, items = 0;
    for (;;) {
      const { rows } = await db.query(`SELECT id, n, title, category, created_at, hidden, ST_Y(public_geom) AS lat, ST_X(public_geom) AS lon
        FROM spots WHERE n > $1 ORDER BY n LIMIT 1000`, [last]);
      if (!rows.length) break;
      await gorse('/api/items', { method: 'POST', body: JSON.stringify(rows.map(toItem)) }, 30000);
      last = rows[rows.length - 1].n; items += rows.length;
    }
    for (const [sql, type] of [[`SELECT user_id, spot_id, created_at FROM votes WHERE value = 1`, 'like'], [`SELECT DISTINCT ON (user_id, spot_id) user_id, spot_id, created_at FROM comments WHERE user_id IS NOT NULL`, 'comment']]) {
      const { rows } = await db.query(sql).catch(() => ({ rows: [] }));
      for (let i = 0; i < rows.length; i += 1000)
        await gorse('/api/feedback', { method: 'POST', body: JSON.stringify(rows.slice(i, i + 1000).map(r => ({ FeedbackType: type, UserId: r.user_id, ItemId: r.spot_id, Value: 1,
          Timestamp: new Date(r.created_at || Date.now()).toISOString() }))) }, 30000);
    }
    await db.query(`INSERT INTO app_state (key, value) VALUES ('gorse_backfill', 'v1') ON CONFLICT (key) DO UPDATE SET value = 'v1', updated_at = now()`);
    log.info(`gorse: synced ${items} places`);
  }
  if (gorseEnabled) (async () => {
    for (let attempt = 0; ; attempt++) {
      try { const h = await gorse('/api/health/ready'); if (h.Ready) break; } catch { /* dar kyla */ }
      if (attempt === 15) log.warn('gorse: not reachable at ' + GORSE_URL + ' – retrying in the background (feed uses "hot" meanwhile)');
      await new Promise(r => setTimeout(r, attempt < 15 ? 2000 : 15000));
    }
    try { await backfill(); ready = true; log.info('gorse: connected'); flush(); }
    catch (e) { log.error('gorse: first sync failed – ' + e.message); setTimeout(() => backfill().then(() => { ready = true; flush(); }, () => {}), 60000); }
  })();

  // ---------- įvykiai iš kliento (matė / atidarė / dalinosi / važiavo) ----------
  app.post('/api/feed/events', { config: { rateLimit: { max: 600, timeWindow: '1 hour' } } }, async (req, reply) => {
    if (!req.user) return reply.code(204).send(); // anonimas: įvykiai lieka telefone (sesijos rekomendacijoms)
    const evs = Array.isArray(req.body?.events) ? req.body.events.slice(0, 60) : [];
    for (const e of evs) {
      if (!TYPES.has(e?.type) || !isId(e.id)) continue;
      if (e.type === 'read') send(fb('read', req.user.id, e.id, Math.max(0, Math.min(600, Math.round(+e.value || 0)))), true);
      else send(fb(e.type, req.user.id, e.id));
    }
    return reply.code(204).send();
  });

  // ---------- „For you“ ----------
  // Rekomenduotų ID sąrašas (iki 200) laikomas 15 min., kad puslapiavimas būtų stabilus; pasibaigus – tęsiam „hot“ srautu.
  const lists = new Map();
  async function ranked(key, user, session, category) {
    const hit = lists.get(key);
    if (hit && hit.exp > Date.now()) return hit.ids;
    let ids = [];
    if (ready) {
      try {
        const cat = category ? '&category=' + encodeURIComponent(category) : '';
        if (user) ids = await gorse(`/api/recommend/${encodeURIComponent(user)}?n=200${cat}`) || [];
        else if (session.length) {
          const seen = new Set(session.map(s => s.id));
          const r = await gorse(`/api/session/recommend?n=200${cat}`, { method: 'POST', body: JSON.stringify(session.map(s => ({ FeedbackType: s.type === 'read' ? 'read' : 'like', UserId: '', ItemId: s.id, Value: 1, Timestamp: new Date().toISOString() }))) }) || [];
          ids = r.map(x => x.Id).filter(id => !seen.has(id));
        }
        if (!ids.length) ids = (await gorse(`/api/non-personalized/trending?n=200${cat}`) || []).map(x => x.Id);
      } catch (e) { log.warn('gorse: ' + e.message); ids = []; }
    }
    ids = ids.filter(isId);
    lists.set(key, { ids, exp: Date.now() + 15 * 60e3 });
    if (lists.size > 20000) lists.delete(lists.keys().next().value);
    return ids;
  }

  app.post('/api/feed/foryou', { config: { rateLimit: { max: 600, timeWindow: '1 hour' } } }, async (req, reply) => {
    reply.header('cache-control', 'private, no-store');
    const b = req.body || {}, limit = Math.min(30, Math.max(1, +b.limit || 10));
    const category = typeof b.category === 'string' && /^[a-z]{2,20}$/.test(b.category) ? b.category : null;
    const session = (Array.isArray(b.session) ? b.session : []).filter(s => s && isId(s.id) && ['like', 'open', 'share', 'navigate', 'comment', 'read'].includes(s.type)).slice(-40);
    const cursor = String(b.cursor || '');
    const user = req.user?.id || null;
    const key = (user ? 'u:' + user : 's:' + createHash('sha1').update(session.map(s => s.id).join(',')).digest('base64url')) + '|' + (category || '');
    // tęsinys „hot“ srautu (be jau parodytų rekomendacijų)
    if (cursor.startsWith('h:')) {
      const shown = new Set(lists.get(key)?.ids || []);
      const page = await feedPage({ sort: 'hot', category, cursor: cursor.slice(2) || null, limit });
      return { items: page.items.filter(s => !shown.has(s.id)), next: page.next == null ? null : 'h:' + page.next, source: 'hot' };
    }
    if (cursor && !lists.has(key)) return { items: [], next: 'h:', source: 'hot' }; // sąrašas paseno – tęsiam hot
    const ids = cursor ? lists.get(key).ids : await ranked(key, user, session, category);
    const off = Math.max(0, parseInt(cursor) || 0);
    const slice = ids.slice(off, off + limit);
    const items = slice.length ? await spotsByIds(slice) : [];
    const end = off + limit >= ids.length;
    if (!items.length && end) { // Gorse nieko neturi – iš karto hot
      const page = await feedPage({ sort: 'hot', category, cursor: null, limit });
      return { items: page.items, next: page.next == null ? null : 'h:' + page.next, source: 'hot' };
    }
    return { items, next: end ? 'h:' : String(off + limit), source: 'gorse' };
  });

  app.get('/api/feed/status', async () => ({ gorse: gorseEnabled && ready }));
  return hooks;
}
