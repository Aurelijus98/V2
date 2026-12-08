import 'dart:math' as math;

import 'package:aurora_globe/features/globe/space/celestial.dart';
import 'package:aurora_globe/features/globe/space/globe_camera.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Celestial', () {
    test('GMST matches the J2000 epoch and Meeus example 12.a', () {
      // 2000-01-01 12:00 UT: 18h 41m 50.55s = 280.46062°.
      final epoch = Celestial.gmst(DateTime.utc(2000, 1, 1, 12));
      expect(epoch * 180 / math.pi, closeTo(280.46062, 1e-4));
      // 1987-04-10 00:00 UT: 13h 10m 46.3668s = 197.693195° (Meeus 12.a).
      final meeus = Celestial.gmst(DateTime.utc(1987, 4, 10));
      expect(meeus * 180 / math.pi, closeTo(197.693195, 1e-3));
    });

    test('galactic frame: centre and north pole land where catalogues say', () {
      // Sgr A* (J2000 17h45m40.04s −29°00′28.1″) → l = 359.944°, b = −0.046°.
      final (l, b) = Celestial.galacticOf(266.41683, -29.00781);
      expect((l + 180) % 360 - 180, closeTo(-0.056, 0.01));
      expect(b, closeTo(-0.046, 0.01));
      // North galactic pole: RA 192.8595°, Dec 27.1283° → b = 90°.
      expect(Celestial.galacticOf(192.85948, 27.12825).$2, closeTo(90, 1e-3));
    });

    test('Earth-fixed rotation is orthonormal and follows sidereal time', () {
      final instant = DateTime.utc(2026, 12, 7, 22);
      final (x, y, z) = Celestial.earthToGalactic(instant);
      double dot(Vec3 a, Vec3 b) => a.x * b.x + a.y * b.y + a.z * b.z;
      for (final r in [x, y, z]) {
        expect(dot(r, r), closeTo(1, 1e-9));
      }
      expect(dot(x, y), closeTo(0, 1e-9));
      expect(dot(y, z), closeTo(0, 1e-9));

      // The Earth-fixed direction under RA = Sgr A* at this instant maps to
      // the galactic centre.
      final g = Celestial.gmst(instant);
      final ra = 266.40499 * math.pi / 180;
      final dec = -28.93617 * math.pi / 180;
      final lon = ra - g;
      final w = (
        x: math.cos(dec) * math.cos(lon),
        y: math.cos(dec) * math.sin(lon),
        z: math.sin(dec),
      );
      expect(dot(x, w), closeTo(1, 1e-5));
    });
  });
}
