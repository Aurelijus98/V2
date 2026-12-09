'use strict';
// Server-side human / bot / test tagging. Pure functions plus a small in-memory
// rate counter. One verdict per batch, written onto every row of that batch.

const CRAWLER_RE = new RegExp(
  [
    'bot\\b', 'bot/', 'crawl', 'spider', 'slurp', 'scrape', 'fetcher', 'headless', 'phantomjs',
    'puppeteer', 'playwright', 'selenium', 'lighthouse', 'pagespeed', 'chrome-lighthouse',
    'facebookexternalhit', 'curl/', 'wget/', 'python-requests', 'python-urllib', 'aiohttp',
    'go-http-client', 'node-fetch', 'undici', 'axios/', 'httpclient', 'libwww', 'java/',
    'postmanruntime', 'insomnia', 'monitor', 'uptime', 'check_http', 'pingdom', 'gtmetrix',
    'google-read-aloud', 'adsbot', 'mediapartners', 'preview', 'validator',
  ].join('|'),
  'i',
);

const RATE_LIMIT_PER_MIN = 300;

function isTestRequest({ query, headers, body }) {
  const q = query && (query.get('vm_test') === '1' || query.get('vm_test') === 'true');
  const h = headers && String(headers['x-vm-test'] || '') === '1';
  const b = body && body.test === true;
  return Boolean(q || h || b);
}

/**
 * @param {object} p
 * @param {string} p.ua           User-Agent request header
 * @param {object} p.body         the parsed batch (reads flags, input, consent)
 * @param {string|null} p.dcProvider  datacenter provider for the client IP, if any
 * @param {boolean} p.test        explicit test marker present
 * @param {number} p.eventCount   events in this batch
 * @param {number} p.ratePerMin   events/min seen recently for this anon_id
 */
function classify({ ua, body, dcProvider, test, eventCount, ratePerMin }) {
  const reasons = [];
  const flags = (body && body.flags) || {};
  if (!ua || ua.length < 8) reasons.push('no_ua');
  else if (CRAWLER_RE.test(ua)) reasons.push('crawler_ua');
  if (/HeadlessChrome/i.test(ua || '') || flags.headless === true) reasons.push('headless');
  if (flags.webdriver === true) reasons.push('webdriver');
  if (dcProvider) reasons.push(`datacenter_${dcProvider}`);
  if (ratePerMin > RATE_LIMIT_PER_MIN) reasons.push('event_rate');

  const input = body && body.input;
  const pointer = input && Number.isFinite(input.pointer) ? input.pointer : null;
  // A real person who produced a meaningful number of events has touched the screen.
  if (pointer === 0 && eventCount >= 10) reasons.push('no_input');

  const consent = body && body.consent;
  if (!consent || typeof consent !== 'object') reasons.push('no_consent_interaction');
  else if (consent.mode === 'user' && Number.isFinite(consent.ms) && consent.ms < 150) reasons.push('instant_consent');
  else if (consent.mode !== 'user') reasons.push('no_consent_interaction');

  const isBot = reasons.length > 0;
  return {
    is_bot: isBot,
    bot_reason: isBot ? reasons.join(',') : null,
    traffic_type: test ? 'test' : isBot ? 'bot' : 'human',
  };
}

/** Events/min per anon_id, in memory only. */
class EventRate {
  constructor(now = Date.now) { this.now = now; this.m = new Map(); }
  add(key, n) {
    const t = this.now();
    let r = this.m.get(key);
    if (!r || t - r.t0 >= 60000) {
      if (this.m.size > 50000) this.m.clear();
      r = { t0: t, n: 0 };
      this.m.set(key, r);
    }
    r.n += n;
    return r.n;
  }
}

module.exports = { classify, isTestRequest, EventRate, CRAWLER_RE, RATE_LIMIT_PER_MIN };
