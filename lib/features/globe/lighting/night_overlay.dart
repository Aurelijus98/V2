import 'dart:convert';
import 'dart:math' as math;

import '../../../core/sun_calculator.dart';

/// Builds the day/night terminator overlay seen from space.
///
/// The night side is rendered as stacked spherical caps centred on the
/// antisolar point: sun altitude < 0° (night begins), < −6° (civil),
/// < −12° (nautical) and < −18° (astronomical). Stacking translucent caps
/// yields a soft, physically ordered twilight gradient across the terminator.
abstract final class NightOverlay {
  static const String sourceId = 'aurora-night-overlay';
  static const String layerId = 'aurora-night-overlay-fill';

  /// (sun altitude °, opacity) of each band, outermost first.
  static const List<(double, double)> bands = <(double, double)>[
    (0.0, 0.30),
    (-6.0, 0.18),
    (-12.0, 0.14),
    (-18.0, 0.12),
  ];

  /// Overlay colour (deep space navy).
  static const int color = 0xFF02040A;

  /// Fully visible from space, faded out before street level where the
  /// basemap night preset and dynamic lights take over.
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

  static const int _samples = 144; // 2.5° steps along each boundary circle
  static const double _mercatorLimit = 85.0511;

  /// GeoJSON `FeatureCollection` (as a string) for the given sun position.
  static String geoJson(SubsolarPoint sun) {
    var antiLat = -sun.latitude;
    // A boundary through a pole is degenerate for lon/lat polygons.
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

    return jsonEncode(<String, Object>{
      'type': 'FeatureCollection',
      'features': features,
    });
  }

  /// Ring of a spherical cap with angular [radius] around ([lat], [lng]).
  /// Longitudes are unwrapped (continuous, may exceed ±180°); the GeoJSON
  /// tiler wraps them across the antimeridian. Caps that enclose a pole are
  /// closed along that pole.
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
      // Closed curve that does not wind around a pole.
      points[points.length - 1] = points.first;
      return points;
    }

    // The boundary winds once around the pole on the cap centre's side.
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
