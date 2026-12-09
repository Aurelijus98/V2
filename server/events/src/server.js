'use strict';
const http = require('http');
const path = require('path');
const { BigQuery } = require('@google-cloud/bigquery');
const { validateBatch, MAX_BODY_BYTES } = require('./validate');
const { GeoDb } = require('./geo');
const { RateLimiter } = require('./ratelimit');
const { RangeSet } = require('./ranges');
const { classify, isTestRequest, EventRate } = require('./traffic');

const ALLOWED_ORIGIN = process.env.ALLOWED_ORIGIN || 'https://aurelijus98.github.io';
const DATASET = process.env.BQ_DATASET || 'v2_analytics';
const TABLE = process.env.BQ_TABLE || 'events';
const PORT = Number(process.env.PORT || 8080);
// Local testing only: append rows to this file instead of calling BigQuery.
const DRY_RUN_FILE = process.env.DRY_RUN_FILE || '';

const geo = GeoDb.load(path.join(__dirname, '..', 'data', 'dbip-country-lite.csv.gz'));
const dcRanges = RangeSet.load(path.join(__dirname, '..', 'data', 'dc-ranges.txt'));
const eventRate = new EventRate();
const limiter = new RateLimiter({ burst: 30, perMinute: 60 });
let table = null;
const getTable = () => (table ||= new BigQuery().dataset(DATASET).table(TABLE));

// Cloud Run appends the real client address as the LAST X-Forwarded-For entry.
function clientIp(req) {
  const xff = String(req.headers['x-forwarded-for'] || '');
  const parts = xff.split(',').map((s) => s.trim()).filter(Boolean);
  return parts.length ? parts[parts.length - 1] : req.socket.remoteAddress;
}

function send(res, status, headers = {}, body) {
  res.writeHead(status, { 'Cache-Control': 'no-store', ...headers });
  res.end(body);
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    req.on('data', (c) => {
      size += c.length;
      if (size > MAX_BODY_BYTES) {
        reject(Object.assign(new Error('too large'), { status: 413 }));
        req.destroy();
        return;
      }
      chunks.push(c);
    });
    req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    req.on('error', reject);
  });
}

async function handle(req, res) {
  const url = new URL(req.url, 'http://x');
  if (req.method === 'GET' && url.pathname === '/healthz') return send(res, 200, {}, 'ok');

  const origin = req.headers.origin;
  // Browsers send Origin; native apps and curl do not. Any other origin is rejected.
  if (origin && origin !== ALLOWED_ORIGIN) return send(res, 403, {}, 'forbidden origin');
  const cors = origin
    ? {
        'Access-Control-Allow-Origin': origin,
        'Access-Control-Allow-Methods': 'POST, OPTIONS',
        'Access-Control-Allow-Headers': 'Content-Type',
        'Access-Control-Max-Age': '86400',
        Vary: 'Origin',
      }
    : {};

  if (req.method === 'OPTIONS') return send(res, 204, cors);
  if (req.method !== 'POST' || (url.pathname !== '/v1/events' && url.pathname !== '/')) {
    return send(res, 404, cors, 'not found');
  }

  const ip = clientIp(req);
  if (!limiter.allow(ip)) return send(res, 429, { ...cors, 'Retry-After': '30' }, 'rate limited');

  let body;
  try {
    const raw = await readBody(req);
    body = JSON.parse(raw);
  } catch (e) {
    return send(res, e.status || 400, cors, e.status === 413 ? 'too large' : 'bad json');
  }

  const events = Array.isArray(body && body.events) ? body.events.length : 0;
  const traffic = classify({
    ua: String(req.headers['user-agent'] || ''),
    body,
    dcProvider: dcRanges.lookup(ip),
    test: isTestRequest({ query: url.searchParams, headers: req.headers, body }),
    eventCount: events,
    ratePerMin: eventRate.add(String((body && body.anon_id) || ''), events),
  });
  const v = validateBatch(body, { country: geo.lookup(ip), traffic });
  if (!v.ok) return send(res, 400, cors, v.error);

  try {
    if (DRY_RUN_FILE) {
      require('fs').appendFileSync(DRY_RUN_FILE, v.rows.map((r) => JSON.stringify(r.json)).join('\n') + '\n');
    } else {
      await getTable().insert(v.rows, { raw: true, skipInvalidRows: true });
    }
  } catch (e) {
    const rowErrors = e && e.name === 'PartialFailureError' ? (e.errors || []).length : -1;
    if (rowErrors >= 0 && rowErrors < v.rows.length) {
      // Some rows were rejected by BigQuery (schema); the rest landed. Do not retry.
      console.error(JSON.stringify({ severity: 'WARNING', msg: 'partial insert', rejected: rowErrors, total: v.rows.length }));
      return send(res, 204, cors);
    }
    console.error(JSON.stringify({ severity: 'ERROR', msg: 'insert failed', err: String(e && e.message).slice(0, 300) }));
    return send(res, 503, { ...cors, 'Retry-After': '30' }, 'try again');
  }
  return send(res, 204, cors);
}

if (require.main === module) {
  http
    .createServer((req, res) => {
      handle(req, res).catch((e) => {
        console.error(JSON.stringify({ severity: 'ERROR', msg: 'unhandled', err: String(e && e.message).slice(0, 300) }));
        if (!res.headersSent) send(res, 500, {}, 'error');
      });
    })
    .listen(PORT, () => console.log(JSON.stringify({ msg: 'listening', port: PORT })));
}

module.exports = { handle };
