'use strict';
// In-memory CIDR sets for datacenter / cloud ranges. The client IP is only used
// for a lookup and is never stored or logged.
const fs = require('fs');
const { ip4ToInt, ip6Top64 } = require('./geo');

function parseCidr(cidr) {
  const [addr, lenStr] = cidr.split('/');
  const len = Number(lenStr);
  if (addr.includes(':')) {
    const p = ip6Top64(addr);
    if (!p || p.v6 == null || !Number.isInteger(len) || len < 16 || len > 64) return null;
    const hostBits = BigInt(64 - len);
    const start = (p.v6 >> hostBits) << hostBits;
    return { v6: true, start, end: start + ((1n << hostBits) - 1n) };
  }
  const n = ip4ToInt(addr);
  if (n == null || !Number.isInteger(len) || len < 0 || len > 32) return null;
  const size = 2 ** (32 - len);
  const start = Math.floor(n / size) * size;
  return { v6: false, start, end: start + size - 1 };
}

function merge(items) {
  items.sort((a, b) => (a.start < b.start ? -1 : a.start > b.start ? 1 : 0));
  const out = [];
  for (const it of items) {
    const last = out[out.length - 1];
    if (last && it.start <= last.end) {
      if (it.end > last.end) last.end = it.end;
    } else out.push({ ...it });
  }
  return out;
}

class RangeSet {
  constructor() { this.v4 = { s: new Float64Array(0), e: new Float64Array(0), l: [] }; this.v6 = { s: new BigUint64Array(0), e: new BigUint64Array(0), l: [] }; }

  static fromLines(text) {
    const a4 = [], a6 = [];
    for (const line of text.split('\n')) {
      const [cidr, label] = line.trim().split(' ');
      if (!cidr) continue;
      const r = parseCidr(cidr);
      if (!r) continue;
      (r.v6 ? a6 : a4).push({ start: r.start, end: r.end, label });
    }
    const set = new RangeSet();
    const pack = (arr, S, E) => {
      const m = merge(arr);
      return { s: S.from(m.map((x) => x.start)), e: E.from(m.map((x) => x.end)), l: m.map((x) => x.label) };
    };
    set.v4 = pack(a4, Float64Array, Float64Array);
    set.v6 = pack(a6, BigUint64Array, BigUint64Array);
    return set;
  }

  static load(file) {
    return file && fs.existsSync(file) ? RangeSet.fromLines(fs.readFileSync(file, 'utf8')) : new RangeSet();
  }

  /** @returns {string|null} provider label if the IP is inside a listed range. */
  lookup(ip) {
    if (!ip) return null;
    let t, x;
    if (ip.includes(':')) {
      const p = ip6Top64(ip);
      if (!p) return null;
      if (p.v4 != null) { t = this.v4; x = p.v4; } else { t = this.v6; x = p.v6; }
    } else {
      x = ip4ToInt(ip);
      if (x == null) return null;
      t = this.v4;
    }
    let lo = 0, hi = t.s.length - 1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      if (x < t.s[mid]) hi = mid - 1;
      else if (x > t.e[mid]) lo = mid + 1;
      else return t.l[mid];
    }
    return null;
  }
}

module.exports = { RangeSet, parseCidr };
