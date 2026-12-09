'use strict';
// Schema + size validation. Pure functions, no I/O (unit-tested).

const MAX_EVENTS = 200;
const MAX_BODY_BYTES = 256 * 1024;
const MAX_PROPS_BYTES = 8 * 1024;
const NAME_RE = /^[a-z][a-z0-9_]{0,63}$/;
const ID_RE = /^[A-Za-z0-9_-]{8,64}$/;
const PLATFORMS = new Set(['web', 'android', 'ios', 'other']);

const str = (v, max) =>
  typeof v === 'string' && v.length > 0 ? v.slice(0, max) : null;
const int = (v, lo, hi) =>
  Number.isFinite(v) && v >= lo && v <= hi ? Math.round(v) : null;
const num = (v, lo, hi) =>
  Number.isFinite(v) && v >= lo && v <= hi ? v : null;

function parseTime(v, nowMs) {
  let ms = null;
  if (typeof v === 'number' && Number.isFinite(v)) ms = v;
  else if (typeof v === 'string') ms = Date.parse(v);
  if (ms === null || !Number.isFinite(ms)) return nowMs;
  // Offline queue: accept up to 7 days old; never from the future (> 5 min).
  if (ms < nowMs - 7 * 864e5 || ms > nowMs + 5 * 60e3) return nowMs;
  return ms;
}

/**
 * @returns {{ok:true, rows:object[]} | {ok:false, error:string}}
 * `country` is supplied by the caller (derived from the IP, which is not kept).
 */
function validateBatch(body, { nowMs = Date.now(), country = null, traffic = null } = {}) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    return { ok: false, error: 'body must be an object' };
  }
  const events = body.events;
  if (!Array.isArray(events) || events.length === 0) {
    return { ok: false, error: 'events must be a non-empty array' };
  }
  if (events.length > MAX_EVENTS) {
    return { ok: false, error: `max ${MAX_EVENTS} events per batch` };
  }
  const anon = str(body.anon_id, 64);
  if (!anon || !ID_RE.test(anon)) return { ok: false, error: 'bad anon_id' };
  const installId = body.install_id == null ? null : str(body.install_id, 64);
  if (installId && !ID_RE.test(installId)) {
    return { ok: false, error: 'bad install_id' };
  }
  const platform = PLATFORMS.has(body.platform) ? body.platform : 'other';
  const screen = body.screen && typeof body.screen === 'object' ? body.screen : {};
  const device = body.device && typeof body.device === 'object' ? body.device : {};
  const receivedAt = new Date(nowMs).toISOString();
  const installMs = body.install_time == null ? null : parseTime(body.install_time, nowMs);
  const envelope = {
    received_at: receivedAt,
    anon_id: anon,
    install_id: installId,
    install_time: installMs == null ? null : new Date(installMs).toISOString(),
    platform,
    app_version: str(body.app_version, 32),
    screen_w: int(screen.w, 0, 20000),
    screen_h: int(screen.h, 0, 20000),
    density: num(screen.dpr, 0, 20),
    locale: str(body.locale, 35),
    tz: str(body.tz, 64),
    country: country && /^[A-Z]{2}$/.test(country) ? country : null,
    device_manufacturer: str(device.manufacturer, 64),
    device_model: str(device.model, 96),
    os_name: str(device.os, 48),
    os_version: str(device.os_version, 48),
    browser: str(device.browser, 64),
    is_bot: traffic ? traffic.is_bot : null,
    bot_reason: traffic ? traffic.bot_reason : null,
    traffic_type: traffic ? traffic.traffic_type : null,
  };

  const rows = [];
  const seen = new Set();
  for (let i = 0; i < events.length; i++) {
    const e = events[i];
    if (!e || typeof e !== 'object') return { ok: false, error: `event ${i} invalid` };
    if (!ID_RE.test(e.event_id || '')) return { ok: false, error: `event ${i}: bad event_id` };
    if (!NAME_RE.test(e.name || '')) return { ok: false, error: `event ${i}: bad name` };
    if (seen.has(e.event_id)) continue; // duplicate inside the batch
    seen.add(e.event_id);
    let props = null;
    if (e.props != null) {
      if (typeof e.props !== 'object' || Array.isArray(e.props)) {
        return { ok: false, error: `event ${i}: props must be an object` };
      }
      props = JSON.stringify(e.props);
      if (Buffer.byteLength(props) > MAX_PROPS_BYTES) {
        return { ok: false, error: `event ${i}: props too large` };
      }
    }
    const sid = e.session_id == null ? null : str(e.session_id, 64);
    if (sid && !ID_RE.test(sid)) return { ok: false, error: `event ${i}: bad session_id` };
    rows.push({
      insertId: e.event_id,
      json: {
        event_id: e.event_id,
        ts: new Date(parseTime(e.ts, nowMs)).toISOString(),
        session_id: sid,
        name: e.name,
        props,
        ...envelope,
      },
    });
  }
  return { ok: true, rows };
}

module.exports = { validateBatch, MAX_EVENTS, MAX_BODY_BYTES };
