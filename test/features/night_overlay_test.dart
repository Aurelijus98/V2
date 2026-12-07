import 'dart:convert';

import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:aurora_globe/features/globe/lighting/night_overlay.dart';
import 'package:flutter_test/flutter_test.dart';

List<List<double>> ringOf(Map<String, dynamic> feature) =>
    ((feature['geometry']['coordinates'] as List).first as List)
        .map((p) => (p as List).map((v) => (v as num).toDouble()).toList())
        .toList();

void main() {
  Map<String, dynamic> build(SubsolarPoint sun) =>
      jsonDecode(NightOverlay.geoJson(sun)) as Map<String, dynamic>;

  test('emits one closed polygon per twilight band', () {
    final fc = build(
      SunCalculator.subsolarPoint(DateTime.utc(2026, 12, 7, 18)),
    );
    final features = (fc['features'] as List).cast<Map<String, dynamic>>();
    expect(features, hasLength(NightOverlay.bands.length));
    for (final f in features) {
      final ring = ringOf(f);
      expect(ring.length, greaterThan(100));
      expect(ring.first, ring.last);
      expect(f['properties']['alpha'], isA<num>());
    }
  });

  test('June solstice: night cap wraps the south pole', () {
    final fc = build(const SubsolarPoint(latitude: 23.44, longitude: 0));
    final ring = ringOf((fc['features'] as List).first as Map<String, dynamic>);
    expect(ring.any((p) => p[1] == -85.0511), isTrue);
    final lngs = ring.map((p) => p[0]);
    final span =
        lngs.reduce((a, b) => a > b ? a : b) -
        lngs.reduce((a, b) => a < b ? a : b);
    expect(span, closeTo(360, 0.01));
  });

  test('December solstice: night cap wraps the north pole', () {
    final fc = build(const SubsolarPoint(latitude: -23.44, longitude: 120));
    final ring = ringOf((fc['features'] as List).first as Map<String, dynamic>);
    expect(ring.any((p) => p[1] == 85.0511), isTrue);
  });

  test('astronomical band near equinox does not wrap a pole', () {
    final fc = build(const SubsolarPoint(latitude: 0.5, longitude: -45));
    final features = (fc['features'] as List).cast<Map<String, dynamic>>();
    final darkest = ringOf(features.last);
    expect(darkest.any((p) => p[1].abs() == 85.0511), isFalse);
    // Centred on the antisolar point (lng 135, lat -0.5), radius 72°.
    final lats = darkest.map((p) => p[1]);
    expect(lats.reduce((a, b) => a > b ? a : b), closeTo(71.5, 0.1));
    expect(lats.reduce((a, b) => a < b ? a : b), closeTo(-72.5, 0.1));
  });

  test('exact equinox is handled without degenerate geometry', () {
    expect(
      () => build(const SubsolarPoint(latitude: 0, longitude: 0)),
      returnsNormally,
    );
  });
}
