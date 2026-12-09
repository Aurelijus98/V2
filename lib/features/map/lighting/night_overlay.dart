import 'dart:convert';
import 'dart:math' as math;

import '../../../core/sun_calculator.dart';

/// Builds the day/night terminator overlay seen from high zoom levels.
///
/// The night side is rendered as stacked spherical caps centred on the
/// antisolar point, in fine steps from sunset to astronomical night.
abstract final class NightOverlay {
  static const String sourceId = 'aurora-night-overlay';
  static const String layerId = 'aurora-night-overlay-fill';

  /// (sun altitude °, opacity) of each band, outermost first: fine steps
  /// from sunset (+0.5°) to astronomical night (−18°), so the night deepens
  /// smoothly with no visible edges (56 % darker in full night).
  static const List<(double, double)> bands = <(double, double)>[
    (0.5, 0.038),
    (-0.28, 0.038),
    (-1.05, 0.039),
    (-1.83, 0.039),
    (-2.6, 0.039),
    (-3.38, 0.039),
    (-4.15, 0.039),
    (-4.92, 0.039),
    (-5.7, 0.039),
    (-6.48, 0.039),
    (-7.25, 0.039),
    (-8.03, 0.039),
    (-8.8, 0.038),
    (-9.58, 0.037),
    (-10.35, 0.036),
    (-11.12, 0.035),
    (-11.9, 0.034),
    (-12.68, 0.032),
    (-13.45, 0.03),
    (-14.22, 0.027),
    (-15.0, 0.025),
    (-15.78, 0.021),
    (-16.55, 0.017),
    (-17.32, 0.012),
    (-18.0, 0.005),
  ];

  /// Overlay colour (deep space navy).
  static const int color = 0xFF02040A;

  /// Fully visible from space/orbit, faded out before street level where the
  /// dynamic ground & building twilight lighting takes over.
  static const List<Object> opacityExpression = <Object>[
    'interpolate',
    <Object>['linear'],
    <Object>['zoom'],
    0,
    <Object>['get', 'alpha'],
    fadeStartZoom,
    <Object>['get', 'alpha'],
    fadeEndZoom,
    0,
  ];

  static const double fadeStartZoom = 4.5;
  static const double fadeEndZoom = 7;

  /// The factor [opacityExpression] applies to each band's alpha at [zoom].
  static double alphaFactorAtZoom(double zoom) =>
      (1 - (zoom - fadeStartZoom) / (fadeEndZoom - fadeStartZoom)).clamp(
        0.0,
        1.0,
      );

  static const int _samples = 144;
  static const double _mercatorLimit = 85.0511;

  /// GeoJSON `FeatureCollection` (as a string) for the given sun position.
  static String geoJson(SubsolarPoint sun) => jsonEncode(geoJsonMap(sun));

  /// Decoded GeoJSON `FeatureCollection` map for the given sun position.
  static Map<String, Object?> geoJsonMap(SubsolarPoint sun) {
    var antiLat = -sun.latitude;
    if (antiLat.abs() < 1e-4) antiLat = antiLat.isNegative ? -1e-4 : 1e-4;
    final antiLng = sun.longitude + 180.0;

    final features = <Map<String, Object>>[
      for (final (altitude, alpha) in bands)
        <String, Object>{
          'type': 'Feature',
          'properties': <String, Object>{'alpha': alpha, 'altitude': altitude},
          'geometry': <String, Object>{
            'type': 'Polygon',
            'coordinates': <Object>[
              _capRing(antiLat, antiLng, 90.0 + altitude),
            ],
          },
        },
    ];

    return <String, Object?>{'type': 'FeatureCollection', 'features': features};
  }

  static List<List<double>> _capRing(double lat, double lng, double radius) {
    const toRad = math.pi / 180.0;
    final phi1 = lat * toRad;
    final delta = radius * toRad;
    final sinPhi1 = math.sin(phi1);
    final cosPhi1 = math.cos(phi1);
    final sinDelta = math.sin(delta);
    final cosDelta = math.cos(delta);

    final points = <List<double>>[];
    double? previous;
    for (var i = 0; i <= _samples; i++) {
      final theta = 2 * math.pi * i / _samples;
      final sinPhi2 =
          (sinPhi1 * cosDelta + cosPhi1 * sinDelta * math.cos(theta)).clamp(
            -1.0,
            1.0,
          );
      final phi2 = math.asin(sinPhi2);
      final dLambda = math.atan2(
        math.sin(theta) * sinDelta * cosPhi1,
        cosDelta - sinPhi1 * sinPhi2,
      );
      var lon = lng + dLambda / toRad;
      if (previous != null) {
        while (lon - previous > 180.0) {
          lon -= 360.0;
        }
        while (lon - previous < -180.0) {
          lon += 360.0;
        }
      }
      previous = lon;
      points.add(<double>[_r(lon), _r(phi2 / toRad)]);
    }

    final drift = points.last[0] - points.first[0];
    if (drift.abs() < 180.0) {
      points[points.length - 1] = points.first;
      return points;
    }

    final pole = lat >= 0 ? _mercatorLimit : -_mercatorLimit;
    return <List<double>>[
      ...points,
      <double>[points.last[0], pole],
      <double>[points.first[0], pole],
      points.first,
    ];
  }

  static double _r(double v) => (v * 10000).roundToDouble() / 10000;
}
