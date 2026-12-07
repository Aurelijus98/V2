// Greičio ribų taisyklių testai: node --experimental-strip-types --test tests/   (npm test)
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseSpeed, matchTime, parseConditional, limitFor } from '../src/nav/limits.ts';

const car = { kind: 'car', weight: 1.6 }, truck = { kind: 'truck', weight: 40 }, van5 = { kind: 'truck', weight: 5 };
const camperLight = { kind: 'camper', weight: 3.0 }, camperHeavy = { kind: 'camper', weight: 4.5 };
const at = (s) => new Date(s); // vietinis laikas
const MON_10 = at('2026-07-06T10:00'), MON_21 = at('2026-07-06T21:00'), SAT_10 = at('2026-07-11T10:00'), JAN = at('2026-01-14T12:00');
const edge = (o) => ({ cc: 'LT', roadClass: 'primary', use: 'road', posted: 0, ...o });

test('parseSpeed', () => {
  assert.deepEqual(parseSpeed('50'), { kph: 50 });
  assert.equal(Math.round(parseSpeed('30 mph').kph * 100) / 100, 48.28);
  assert.equal(parseSpeed('none').kph, 999);
  assert.equal(parseSpeed('walk').kph, 7);
  assert.equal(parseSpeed('LT:urban').cls, 'urban');
  assert.equal(parseSpeed('DE:rural').cls, 'rural');
  assert.equal(parseSpeed('RU:living_street').cls, 'living');
  assert.equal(parseSpeed('DE:zone30').kph, 30);
  assert.equal(parseSpeed('signals'), null);
  assert.equal(parseSpeed(undefined), null);
});

test('matchTime', () => {
  assert.equal(matchTime('Mo-Fr 07:00-19:00', MON_10), true);
  assert.equal(matchTime('Mo-Fr 07:00-19:00', SAT_10), false);
  assert.equal(matchTime('Mo-Fr 07:00-19:00', MON_21), false);
  assert.equal(matchTime('22:00-06:00', at('2026-07-06T23:30')), true);
  assert.equal(matchTime('22:00-06:00', at('2026-07-06T05:59')), true);
  assert.equal(matchTime('22:00-06:00', MON_10), false);
  assert.equal(matchTime('Nov-Mar', at('2026-12-20T12:00')), true);
  assert.equal(matchTime('Nov-Mar', JAN), true);
  assert.equal(matchTime('Nov-Mar', MON_10), false);
  assert.equal(matchTime('Apr 15-Oct 15', at('2026-04-10T12:00')), false);
  assert.equal(matchTime('Apr 15-Oct 15', at('2026-05-01T12:00')), true);
  assert.equal(matchTime('Sa,Su', SAT_10), true);
  assert.equal(matchTime('07:00-09:00,16:00-18:00', at('2026-07-06T17:00')), true);
  assert.equal(matchTime('Mo-Fr 07:00-09:00; Sa 08:00-12:00', SAT_10), true);
  assert.equal(matchTime('PH', MON_10), null);
  assert.equal(matchTime('sunrise-sunset', MON_10), null);
});

test('parseConditional', () => {
  assert.deepEqual(parseConditional('100 @ (06:00-19:00)', car, MON_10), { kph: 100, mph: undefined, note: '06:00–19:00' });
  assert.deepEqual(parseConditional('100 @ (06:00-19:00)', car, MON_21), {});
  assert.equal(parseConditional('80 @ wet', car, MON_10).wet, 80);
  assert.equal(parseConditional('70 @ (weight>7.5)', truck, MON_10).kph, 70);
  assert.equal(parseConditional('70 @ (weight>7.5)', car, MON_10).kph, undefined);
  assert.equal(parseConditional('30 @ (Mo-Fr 07:00-17:00 AND weight>3.5); 50 @ wet', van5, MON_10).kph, 30);
  assert.equal(parseConditional('30 @ (PH)', car, MON_10).kph, undefined); // nežinoma – netaikom
});

test('Lithuania: seasonal motorway limit, trucks, gravel, implicit urban', () => {
  const mw = edge({ roadClass: 'motorway' });
  assert.deepEqual([limitFor(mw, car, MON_10).kph, limitFor(mw, car, MON_10).src, limitFor(mw, car, MON_10).note], [130, 'default', 'Motorway']);
  assert.deepEqual([limitFor(mw, car, JAN).kph, limitFor(mw, car, JAN).note], [110, 'Motorway · Nov–Mar']);
  assert.deepEqual([limitFor(mw, truck, MON_10).kph, limitFor(mw, truck, MON_10).note], [90, 'Trucks']);
  assert.equal(limitFor(edge({ unpaved: true }), car, MON_10).kph, 70);
  assert.equal(limitFor(edge({}), car, MON_10).kph, 90);
  assert.equal(limitFor(edge({ tags: { highway: 'primary', maxspeed: 'LT:urban' } }), car, MON_10).kph, 50);
  assert.equal(limitFor(edge({ tags: { highway: 'primary', 'source:maxspeed': 'LT:urban', maxspeed: '50' } }), car, MON_10).src, 'sign');
  assert.equal(limitFor(edge({ use: 'living_street' }), car, MON_10).kph, 20);
  assert.equal(limitFor(edge({ posted: 70 }), car, MON_10).kph, 70);
  assert.equal(limitFor(edge({ posted: 70 }), car, MON_10).src, 'sign');
  assert.equal(limitFor(edge({}), truck, MON_10).kph, 0); // LT sunkvežimiams užmiestyje taisyklės neturim – nerodom
});

test('Germany: no motorway limit (130 advised), trucks by weight', () => {
  const mw = edge({ cc: 'DE', roadClass: 'motorway' }), rural = edge({ cc: 'DE' });
  const m = limitFor(mw, car, MON_10);
  assert.deepEqual([m.kph, m.advisory], [999, 130]);
  assert.equal(limitFor(mw, truck, MON_10).kph, 80);
  assert.equal(limitFor(rural, car, MON_10).kph, 100);
  assert.equal(limitFor(rural, van5, MON_10).kph, 80);
  assert.equal(limitFor(rural, truck, MON_10).kph, 60);
  // ženklas 120, bet sunkvežimiams taisyklė 80 – rodom mažesnę
  assert.equal(limitFor(edge({ cc: 'DE', roadClass: 'motorway', posted: 120 }), truck, MON_10).kph, 80);
  assert.equal(limitFor(edge({ cc: 'DE', use: 'living_street' }), car, MON_10).kph, 7);
});

test('Netherlands: motorway 100 by day, 130 at night', () => {
  const mw = edge({ cc: 'NL', roadClass: 'motorway' });
  assert.deepEqual([limitFor(mw, car, MON_10).kph, limitFor(mw, car, MON_10).note], [100, 'Motorway · 06:00–19:00']);
  assert.equal(limitFor(mw, car, MON_21).kph, 130);
  const tagged = edge({ cc: 'NL', roadClass: 'motorway', tags: { highway: 'motorway', maxspeed: '130', 'maxspeed:conditional': '100 @ (06:00-19:00)' } });
  assert.deepEqual([limitFor(tagged, car, MON_10).kph, limitFor(tagged, car, MON_10).src, limitFor(tagged, car, MON_10).note], [100, 'sign', '06:00–19:00']);
  assert.equal(limitFor(tagged, car, MON_21).kph, 130);
  assert.equal(limitFor(tagged, truck, MON_21).kph, 80);
});

test('Poland, France, Spain, Great Britain', () => {
  assert.equal(limitFor(edge({ cc: 'PL', roadClass: 'motorway' }), car, MON_10).kph, 140);
  assert.equal(limitFor(edge({ cc: 'PL' }), camperHeavy, MON_10).kph, 70);
  assert.equal(limitFor(edge({ cc: 'PL' }), camperHeavy, MON_10).note, 'Over 3.5 t');
  assert.equal(limitFor(edge({ cc: 'PL' }), camperLight, MON_10).kph, 90);
  assert.equal(limitFor(edge({ cc: 'PL', tags: { highway: 'trunk', oneway: 'yes' } }), car, MON_10).kph, 100);
  const fr = limitFor(edge({ cc: 'FR' }), car, MON_10);
  assert.deepEqual([fr.kph, fr.wet], [80, 70]);
  assert.deepEqual([limitFor(edge({ cc: 'FR', roadClass: 'motorway' }), car, MON_10).kph, limitFor(edge({ cc: 'FR', roadClass: 'motorway' }), car, MON_10).wet], [130, 110]);
  assert.equal(limitFor(edge({ cc: 'ES', roadClass: 'residential', lanes: 1 }), car, MON_10).kph, 30);
  assert.equal(limitFor(edge({ cc: 'ES', roadClass: 'residential', lanes: 2 }), car, MON_10).kph, 50);
  const gb = limitFor(edge({ cc: 'GB', roadClass: 'motorway' }), car, MON_10);
  assert.deepEqual([gb.show, gb.mph], [70, true]);
  assert.equal(limitFor(edge({ cc: 'GB', roadClass: 'motorway' }), truck, MON_10).show, 60);
  assert.equal(limitFor(edge({ cc: 'GB', roadClass: 'motorway' }), van5, MON_10).show, 70);
  assert.equal(limitFor(edge({ cc: 'GB', posted: 48 }), car, MON_10).show, 30);
  assert.equal(limitFor(edge({ cc: 'GB', tags: { highway: 'primary', maxspeed: '40 mph' } }), car, MON_10).show, 40);
});

test('direction, truck signs, unknown countries, parking', () => {
  const t = { highway: 'primary', 'maxspeed:forward': '70', 'maxspeed:backward': '50' };
  assert.equal(limitFor(edge({ tags: t, forward: true }), car, MON_10).kph, 70);
  assert.equal(limitFor(edge({ tags: t, forward: false }), car, MON_10).kph, 50);
  const h = limitFor(edge({ tags: { highway: 'primary', maxspeed: '90', 'maxspeed:hgv': '70' } }), truck, MON_10);
  assert.deepEqual([h.kph, h.note], [70, 'Trucks']);
  assert.equal(limitFor(edge({ truckPosted: 60, posted: 90 }), truck, MON_10).kph, 60);
  assert.equal(limitFor(edge({ cc: 'US' }), car, MON_10).kph, 0);
  assert.deepEqual([limitFor(edge({ cc: 'US', posted: 89 }), car, MON_10).show, limitFor(edge({ cc: 'US', posted: 89 }), car, MON_10).mph], [55, true]);
  assert.deepEqual([limitFor(edge({ use: 'parking_aisle', roadClass: 'service_other' }), car, MON_10).kph, limitFor(edge({ use: 'parking_aisle', roadClass: 'service_other' }), car, MON_10).note], [0, 'Parking area']);
  assert.equal(limitFor(edge({ roadClass: 'service_other', use: 'service_road' }), car, MON_10).kph, 0);
});
