'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { validateBatch } = require('../src/validate');
const { GeoDb, ip6Top64 } = require('../src/geo');
const { RateLimiter } = require('../src/ratelimit');

const ev = (i, extra = {}) => ({ event_id: `evt-${String(i).padStart(8, '0')}`, ts: Date.now(), name: 'map_tap', ...extra });
const base = (events) => ({ anon_id: 'anon-12345678', platform: 'web', events });

test('accepts a valid batch and maps envelope fields', () => {
  const r = validateBatch({ ...base([ev(1, { props: { lat: 1.5 } })]), install_id: 'inst-12345678', device: { model: 'Pixel 8', os: 'Android' }, screen: { w: 390, h: 844, dpr: 3 } }, { country: 'NL' });
  assert.ok(r.ok);
  assert.equal(r.rows[0].json.country, 'NL');
  assert.equal(r.rows[0].json.device_model, 'Pixel 8');
  assert.equal(r.rows[0].insertId, 'evt-00000001');
  assert.equal(r.rows[0].json.props, '{"lat":1.5}');
});
test('rejects bad shapes and sizes', () => {
  assert.equal(validateBatch(null).ok, false);
  assert.equal(validateBatch(base([])).ok, false);
  assert.equal(validateBatch(base(Array.from({ length: 201 }, (_, i) => ev(i)))).ok, false);
  assert.equal(validateBatch(base(Array.from({ length: 200 }, (_, i) => ev(i)))).ok, true);
  assert.equal(validateBatch(base([ev(1, { name: 'Bad Name' })])).ok, false);
  assert.equal(validateBatch(base([ev(1, { event_id: 'x' })])).ok, false);
  assert.equal(validateBatch({ ...base([ev(1)]), anon_id: '' }).ok, false);
  assert.equal(validateBatch(base([ev(1, { props: { a: 'x'.repeat(9000) } })])).ok, false);
  assert.equal(validateBatch(base([ev(1, { props: [1] })])).ok, false);
});
test('dedupes within a batch and clamps implausible timestamps', () => {
  const now = Date.now();
  const r = validateBatch(base([ev(1), ev(1), ev(2, { ts: now + 3600e3 }), ev(3, { ts: now - 30 * 864e5 })]), { nowMs: now });
  assert.equal(r.rows.length, 3);
  assert.equal(Date.parse(r.rows[1].json.ts), now);
  assert.equal(Date.parse(r.rows[2].json.ts), now);
});
test('country must be ISO alpha-2', () => {
  assert.equal(validateBatch(base([ev(1)]), { country: 'nl' }).rows[0].json.country, null);
});
test('geo lookup v4 and v6 (in-memory table)', () => {
  const fs = require('fs'), os = require('os'), path = require('path');
  const f = path.join(os.tmpdir(), 'geo-test.csv');
  fs.writeFileSync(f, '1.0.0.0,1.0.0.255,AU\n2.0.0.0,2.255.255.255,FR\n2001:db8::,2001:db8:ffff:ffff:ffff:ffff:ffff:ffff,DE\n');
  const g = GeoDb.load(f);
  assert.equal(g.lookup('1.0.0.7'), 'AU');
  assert.equal(g.lookup('2.10.1.1'), 'FR');
  assert.equal(g.lookup('3.0.0.1'), null);
  assert.equal(g.lookup('2001:db8:1::5'), 'DE');
  assert.equal(g.lookup('::ffff:2.1.1.1'), 'FR');
  assert.equal(g.lookup('garbage'), null);
  assert.ok(ip6Top64('::1'));
});
test('rate limiter refills', () => {
  let t = 0;
  const l = new RateLimiter({ burst: 2, perMinute: 60, now: () => t });
  assert.ok(l.allow('a') && l.allow('a'));
  assert.equal(l.allow('a'), false);
  assert.ok(l.allow('b'));
  t += 1000;
  assert.ok(l.allow('a'));
});

const { classify, isTestRequest, EventRate } = require('../src/traffic');
const { RangeSet } = require('../src/ranges');
const human = { ua: 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/131 Mobile Safari/537.36', dcProvider: null, test: false, eventCount: 12, ratePerMin: 10,
  body: { input: { pointer: 40 }, consent: { mode: 'user', ms: 2400 }, flags: { webdriver: false } } };
test('traffic: human passes, each signal flags a bot', () => {
  assert.deepEqual(classify(human), { is_bot: false, bot_reason: null, traffic_type: 'human' });
  const bot = (o) => classify({ ...human, ...o });
  assert.match(bot({ ua: 'curl/8.5.0' }).bot_reason, /crawler_ua/);
  assert.match(bot({ ua: 'Mozilla/5.0 HeadlessChrome/131' }).bot_reason, /headless/);
  assert.match(bot({ ua: 'Mozilla/5.0 (compatible; Googlebot/2.1)' }).bot_reason, /crawler_ua/);
  assert.match(bot({ body: { ...human.body, flags: { webdriver: true } } }).bot_reason, /webdriver/);
  assert.match(bot({ dcProvider: 'aws' }).bot_reason, /datacenter_aws/);
  assert.match(bot({ ratePerMin: 301 }).bot_reason, /event_rate/);
  assert.match(bot({ body: { ...human.body, input: { pointer: 0 } } }).bot_reason, /no_input/);
  assert.equal(bot({ eventCount: 3, body: { ...human.body, input: { pointer: 0 } } }).is_bot, false);
  assert.match(bot({ body: { input: { pointer: 5 } } }).bot_reason, /no_consent_interaction/);
  assert.match(bot({ body: { ...human.body, consent: { mode: 'user', ms: 20 } } }).bot_reason, /instant_consent/);
  assert.equal(bot({ dcProvider: 'aws', test: true }).traffic_type, 'test');
  assert.equal(bot({ dcProvider: 'aws', test: true }).is_bot, true);
});
test('test marker via query, header or body', () => {
  assert.ok(isTestRequest({ query: new URLSearchParams('vm_test=1'), headers: {}, body: {} }));
  assert.ok(isTestRequest({ query: new URLSearchParams(''), headers: { 'x-vm-test': '1' }, body: {} }));
  assert.ok(isTestRequest({ query: new URLSearchParams(''), headers: {}, body: { test: true } }));
  assert.equal(isTestRequest({ query: new URLSearchParams(''), headers: {}, body: {} }), false);
});
test('event rate counter is per minute', () => {
  let t = 0; const r = new EventRate(() => t);
  assert.equal(r.add('a', 200), 200); assert.equal(r.add('a', 150), 350);
  t += 61000; assert.equal(r.add('a', 5), 5);
});
test('datacenter ranges v4/v6, nested ranges merged', () => {
  const s = RangeSet.fromLines('3.0.0.0/9 aws\n3.5.0.0/16 aws\n2a01:4f8::/32 hetzner\n10.0.0.0/8 x');
  assert.equal(s.lookup('3.5.6.7'), 'aws');
  assert.equal(s.lookup('3.200.0.1'), null);
  assert.equal(s.lookup('2a01:4f8:1:2::9'), 'hetzner');
  assert.equal(s.lookup('::ffff:10.1.1.1'), 'x');
  assert.equal(s.lookup('8.8.8.8'), null);
});
