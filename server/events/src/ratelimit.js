'use strict';
// In-memory token bucket per client key. Keys are hashed with a per-process
// random salt and live only in RAM, so no IP is persisted anywhere.
const crypto = require('crypto');

class RateLimiter {
  constructor({ burst = 30, perMinute = 60, maxKeys = 50000, now = Date.now } = {}) {
    this.burst = burst;
    this.refillPerMs = perMinute / 60000;
    this.maxKeys = maxKeys;
    this.now = now;
    this.salt = crypto.randomBytes(16);
    this.buckets = new Map();
  }

  allow(ip) {
    const key = crypto.createHash('sha1').update(this.salt).update(String(ip)).digest('base64');
    const t = this.now();
    let b = this.buckets.get(key);
    if (!b) {
      if (this.buckets.size >= this.maxKeys) this.buckets.clear();
      b = { tokens: this.burst, t };
      this.buckets.set(key, b);
    }
    b.tokens = Math.min(this.burst, b.tokens + (t - b.t) * this.refillPerMs);
    b.t = t;
    if (b.tokens < 1) return false;
    b.tokens -= 1;
    return true;
  }
}

module.exports = { RateLimiter };
