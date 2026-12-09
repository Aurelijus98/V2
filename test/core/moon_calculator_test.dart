import 'dart:math' as math;

import 'package:aurora_globe/core/moon_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where the Moon's shadow axis meets the Earth (a sphere), or null.
({double lat, double lng})? shadowAxis(MoonSky sky) {
  final m = (
    x: sky.moon.x * sky.moonDistance,
    y: sky.moon.y * sky.moonDistance,
    z: sky.moon.z * sky.moonDistance,
  );
  // Sun → Moon direction.
  var dx = m.x - sky.sun.x * sky.sunDistance;
  var dy = m.y - sky.sun.y * sky.sunDistance;
  var dz = m.z - sky.sun.z * sky.sunDistance;
  final l = math.sqrt(dx * dx + dy * dy + dz * dz);
  dx /= l;
  dy /= l;
  dz /= l;
  final b = m.x * dx + m.y * dy + m.z * dz;
  final c = m.x * m.x + m.y * m.y + m.z * m.z - 1;
  final h = b * b - c;
  if (h < 0) return null;
  final t = -b - math.sqrt(h);
  final p = (x: m.x + dx * t, y: m.y + dy * t, z: m.z + dz * t);
  return (
    lat: math.asin(p.z) * 180 / math.pi,
    lng: math.atan2(p.y, p.x) * 180 / math.pi,
  );
}

double km(double lat1, double lng1, double lat2, double lng2) {
  final p1 = lat1 * math.pi / 180, p2 = lat2 * math.pi / 180;
  final dl = (lng2 - lng1) * math.pi / 180;
  final c =
      math.sin(p1) * math.sin(p2) + math.cos(p1) * math.cos(p2) * math.cos(dl);
  return 6371 * math.acos(c.clamp(-1.0, 1.0));
}

void main() {
  test('Moon matches Meeus example 47.a', () {
    // 1992 April 12, 0h TD.
    final m = MoonCalculator.moonEcliptic(2448724.5);
    expect(m.longitude, closeTo(133.162655, 0.0005));
    expect(m.latitude, closeTo(-3.229126, 0.0005));
    expect(m.distanceKm, closeTo(368409.7, 1));
  });

  // Greatest eclipse (NASA / Espenak): the shadow axis meets the Earth
  // near the published point. The globe is a sphere (geocentric latitude),
  // so allow ~0.2° of latitude on top of the ephemeris.
  for (final e in <({String name, DateTime t, double lat, double lng})>[
    (
      name: '2024-04-08',
      t: DateTime.utc(2024, 4, 8, 18, 17, 16),
      lat: 25.29,
      lng: -104.14,
    ),
    (
      name: '2027-08-02',
      t: DateTime.utc(2027, 8, 2, 10, 6, 40),
      lat: 25.5,
      lng: 33.2,
    ),
    (
      name: '2026-08-12',
      t: DateTime.utc(2026, 8, 12, 17, 45, 53),
      lat: 65.2,
      lng: -25.2,
    ),
  ]) {
    test('Solar eclipse ${e.name} lands where NASA puts it', () {
      final sky = MoonCalculator.at(e.t);
      final p = shadowAxis(sky);
      expect(p, isNotNull);
      // Measured: 41, 20 and 32 km.
      expect(km(p!.lat, p.lng, e.lat, e.lng), lessThan(60));
      // Totality (or annularity) there: the Sun is fully covered.
      expect(sky.obscurationAt(p.lat, p.lng), greaterThan(0.9));
      // ~3000 km away it is a partial eclipse or none.
      expect(sky.obscurationAt(p.lat + 27, p.lng), lessThan(0.6));
    });
  }

  test('No eclipse on an ordinary day', () {
    final sky = MoonCalculator.at(DateTime.utc(2026, 12, 9, 12));
    expect(shadowAxis(sky), isNull);
  });

  test('Disc overlap', () {
    expect(MoonSky.discOverlap(1, 1, 0), 1);
    expect(MoonSky.discOverlap(1, 1, 2.1), 0);
    expect(MoonSky.discOverlap(1, 0.5, 0), closeTo(0.25, 1e-9));
    expect(MoonSky.discOverlap(1, 1, 1), closeTo(0.391, 0.001));
  });
}
