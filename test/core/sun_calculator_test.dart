import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reference values generated independently with pvlib 0.16 (NREL SPA,
/// Reda & Andreas 2004, ±0.0003°), apparent elevation at 1013.25 hPa / 10 °C.
class _Ref {
  const _Ref(
    this.name,
    this.lat,
    this.lng,
    this.at,
    this.noonRef,
    this.elevation,
    this.azimuth,
    this.sunrise,
    this.sunset,
    this.transit,
  );

  final String name;
  final double lat;
  final double lng;
  final String at;
  final String noonRef;
  final double elevation;
  final double azimuth;
  final String sunrise;
  final String sunset;
  final String transit;
}

const _refs = <_Ref>[
  _Ref(
    'Vilnius solstice',
    54.6872,
    25.2797,
    '2026-06-21T10:00:00Z',
    '2026-06-21T09:00:00Z',
    58.5224,
    170.8921,
    '2026-06-21T01:41:36Z',
    '2026-06-21T18:59:45Z',
    '2026-06-21T10:20:41Z',
  ),
  _Ref(
    'Vilnius winter',
    54.6872,
    25.2797,
    '2026-12-07T09:30:00Z',
    '2026-12-07T10:00:00Z',
    12.2782,
    170.4968,
    '2026-12-07T06:26:37Z',
    '2026-12-07T13:53:39Z',
    '2026-12-07T10:10:17Z',
  ),
  _Ref(
    'New York equinox',
    40.7546,
    -73.9842,
    '2026-03-20T15:00:00Z',
    '2026-03-20T16:00:00Z',
    40.5963,
    137.5581,
    '2026-03-20T10:59:11Z',
    '2026-03-20T23:08:06Z',
    '2026-03-20T17:03:18Z',
  ),
  _Ref(
    'Tokyo autumn',
    35.6905,
    139.696,
    '2026-10-15T00:30:00Z',
    '2026-10-15T03:00:00Z',
    37.9741,
    142.1595,
    '2026-10-14T20:48:10Z',
    '2026-10-15T08:06:21Z',
    '2026-10-15T02:27:05Z',
  ),
  _Ref(
    'Dubai',
    25.1972,
    55.2744,
    '2026-01-10T12:45:00Z',
    '2026-01-10T08:00:00Z',
    11.652,
    238.8506,
    '2026-01-10T03:05:58Z',
    '2026-01-10T13:46:51Z',
    '2026-01-10T08:26:20Z',
  ),
  _Ref(
    'Sydney',
    -33.8688,
    151.2093,
    '2026-12-07T23:00:00Z',
    '2026-12-07T02:00:00Z',
    51.9105,
    84.0785,
    '2026-12-06T18:37:03Z',
    '2026-12-07T08:56:03Z',
    '2026-12-07T01:46:25Z',
  ),
  _Ref(
    'Reykjavik',
    64.1466,
    -21.9426,
    '2026-09-01T18:20:00Z',
    '2026-09-01T13:30:00Z',
    14.6579,
    258.185,
    '2026-09-01T06:10:01Z',
    '2026-09-01T20:43:30Z',
    '2026-09-01T13:27:45Z',
  ),
  _Ref(
    'Quito',
    -0.1807,
    -78.4678,
    '2026-07-04T17:10:00Z',
    '2026-07-04T17:00:00Z',
    66.9085,
    4.9123,
    '2026-07-04T11:14:59Z',
    '2026-07-04T23:21:42Z',
    '2026-07-04T17:18:21Z',
  ),
];

void expectInstant(
  DateTime? actual,
  String expected, {
  int toleranceSeconds = 60,
}) {
  expect(actual, isNotNull);
  final diff = actual!.difference(DateTime.parse(expected)).inSeconds.abs();
  expect(
    diff,
    lessThanOrEqualTo(toleranceSeconds),
    reason: 'got ${actual.toIso8601String()}, expected $expected (Δ ${diff}s)',
  );
}

void main() {
  group('SunCalculator.position vs NREL SPA', () {
    for (final r in _refs) {
      test(r.name, () {
        final p = SunCalculator.position(
          latitude: r.lat,
          longitude: r.lng,
          dateTime: DateTime.parse(r.at),
        );
        expect(p.elevation, closeTo(r.elevation, 0.03));
        expect(p.azimuth, closeTo(r.azimuth, 0.05));
        expect(p.azimuth, inInclusiveRange(0, 360));
      });
    }
  });

  group('SunCalculator.times vs NREL SPA', () {
    for (final r in _refs) {
      test(r.name, () {
        final t = SunCalculator.times(
          latitude: r.lat,
          longitude: r.lng,
          dateTime: DateTime.parse(r.noonRef),
        );
        expect(t.kind, SolarDayKind.regular);
        expectInstant(t.solarNoon, r.transit, toleranceSeconds: 20);
        expectInstant(t.sunrise, r.sunrise);
        expectInstant(t.sunset, r.sunset);
      });
    }

    test('event ordering and golden hour bounds', () {
      final t = SunCalculator.times(
        latitude: 54.6872,
        longitude: 25.2797,
        dateTime: DateTime.utc(2026, 9, 10, 10),
      );
      final order = <DateTime?>[
        t.civilDawn,
        t.sunrise,
        t.goldenHourMorningEnd,
        t.solarNoon,
        t.goldenHourEveningStart,
        t.sunset,
        t.civilDusk,
      ];
      for (var i = 1; i < order.length; i++) {
        expect(order[i]!.isAfter(order[i - 1]!), isTrue, reason: 'index $i');
      }
      final golden = SunCalculator.position(
        latitude: 54.6872,
        longitude: 25.2797,
        dateTime: t.goldenHourEveningStart!,
      );
      expect(golden.geometricElevation, closeTo(6.0, 0.02));
    });

    test('polar day and polar night (Tromsø)', () {
      final june = SunCalculator.times(
        latitude: 69.6492,
        longitude: 18.9553,
        dateTime: DateTime.utc(2026, 6, 21, 11),
      );
      expect(june.kind, SolarDayKind.polarDay);
      expect(june.sunrise, isNull);
      expect(june.sunset, isNull);

      final december = SunCalculator.times(
        latitude: 69.6492,
        longitude: 18.9553,
        dateTime: DateTime.utc(2026, 12, 21, 11),
      );
      expect(december.kind, SolarDayKind.polarNight);
      expect(december.sunrise, isNull);
      expect(december.noonElevation, lessThan(0));
    });
  });

  group('SunCalculator.subsolarPoint', () {
    test('matches SPA equation of time', () {
      expect(
        SunCalculator.subsolarPoint(DateTime.utc(2026, 6, 21, 12)).longitude,
        closeTo(0.4535, 0.02),
      );
      expect(
        SunCalculator.subsolarPoint(DateTime.utc(2026, 12, 7, 6)).longitude,
        closeTo(87.8317, 0.02),
      );
    });

    test('sun is at the zenith there', () {
      final instant = DateTime.utc(2026, 4, 2, 7, 13, 22);
      final s = SunCalculator.subsolarPoint(instant);
      final p = SunCalculator.position(
        latitude: s.latitude,
        longitude: s.longitude,
        dateTime: instant,
      );
      expect(p.geometricElevation, closeTo(90, 0.01));
    });

    test('quantization', () {
      const p = SubsolarPoint(latitude: 23.4371, longitude: -120.0449);
      final q = p.quantized();
      expect(q.latitude, closeTo(23.4, 1e-9));
      expect(q.longitude, closeTo(-120.0, 1e-9));
    });
  });

  test('polarAngle is clamped to Mapbox range', () {
    const below = SunPosition(
      azimuth: 10,
      elevation: -12,
      geometricElevation: -12,
    );
    const above = SunPosition(
      azimuth: 10,
      elevation: 30,
      geometricElevation: 30,
    );
    expect(below.polarAngle, 90);
    expect(above.polarAngle, 60);
  });
}
