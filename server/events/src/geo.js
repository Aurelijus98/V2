'use strict';
// IP -> ISO country using the DB-IP "IP to Country Lite" CSV (CC BY 4.0,
// https://db-ip.com). The whole table lives in memory; the IP address is only
// used for this lookup and is never stored or logged.
const fs = require('fs');
const zlib = require('zlib');

function ip4ToInt(s) {
  const p = s.split('.');
  if (p.length !== 4) return null;
  let n = 0;
  for (const x of p) {
    const v = Number(x);
    if (!Number.isInteger(v) || v < 0 || v > 255) return null;
    n = n * 256 + v;
  }
  return n;
}

// Expands "::" and returns the top 64 bits as BigInt (ranges are >= /48).
function ip6Top64(s) {
  s = s.split('%')[0];
  const m = s.match(/^::ffff:(\d+\.\d+\.\d+\.\d+)$/i);
  if (m) return { v4: ip4ToInt(m[1]) };
  let [head, tail] = s.split('::');
  const h = head ? head.split(':') : [];
  const t = tail === undefined ? [] : tail ? tail.split(':') : [];
  if (tail === undefined && h.length !== 8) return null;
  const fill = 8 - h.length - t.length;
  if (fill < 0) return null;
  const groups = [...h, ...Array(tail === undefined ? 0 : fill).fill('0'), ...t];
  if (groups.length !== 8) return null;
  let r = 0n;
  for (let i = 0; i < 4; i++) {
    const v = parseInt(groups[i] || '0', 16);
    if (!Number.isFinite(v) || v < 0 || v > 0xffff) return null;
    r = (r << 16n) | BigInt(v);
  }
  return { v6: r };
}

class GeoDb {
  constructor() {
    this.v4s = new Uint32Array(0); this.v4e = new Uint32Array(0); this.v4c = [];
    this.v6s = new BigUint64Array(0); this.v6e = new BigUint64Array(0); this.v6c = [];
  }

  static load(file) {
    const db = new GeoDb();
    if (!file || !fs.existsSync(file)) return db;
    let text = fs.readFileSync(file);
    if (file.endsWith('.gz')) text = zlib.gunzipSync(text);
    const a4 = [], a6 = [];
    for (const line of text.toString('utf8').split('\n')) {
      const [s, e, cc] = line.trim().split(',');
      if (!cc || cc.length !== 2) continue;
      (s.includes(':') ? a6 : a4).push([s, e, cc]);
    }
    db.v4s = new Uint32Array(a4.length); db.v4e = new Uint32Array(a4.length);
    a4.forEach(([s, e, cc], i) => { db.v4s[i] = ip4ToInt(s); db.v4e[i] = ip4ToInt(e); db.v4c.push(cc); });
    db.v6s = new BigUint64Array(a6.length); db.v6e = new BigUint64Array(a6.length);
    a6.forEach(([s, e, cc], i) => {
      db.v6s[i] = ip6Top64(s).v6; db.v6e[i] = ip6Top64(e).v6; db.v6c.push(cc);
    });
    return db;
  }

  lookup(ip) {
    if (!ip) return null;
    if (ip.includes(':')) {
      const p = ip6Top64(ip);
      if (!p) return null;
      if (p.v4 != null) return this._find(this.v4s, this.v4e, this.v4c, p.v4);
      return this._find(this.v6s, this.v6e, this.v6c, p.v6);
    }
    const n = ip4ToInt(ip);
    return n == null ? null : this._find(this.v4s, this.v4e, this.v4c, n);
  }

  _find(starts, ends, codes, x) {
    let lo = 0, hi = starts.length - 1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      if (x < starts[mid]) hi = mid - 1;
      else if (x > ends[mid]) lo = mid + 1;
      else { const c = codes[mid]; return c === 'ZZ' ? null : c; }
    }
    return null;
  }
}

module.exports = { GeoDb, ip4ToInt, ip6Top64 };
