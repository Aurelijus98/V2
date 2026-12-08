import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';

import '../../../core/geo/geo_point.dart';
import 'globe_camera.dart';

/// One country name on the globe (built by `tool/borders.py` from Natural
/// Earth label points and Lithuanian CLDR names).
@immutable
class CountryLabel {
  const CountryLabel({
    required this.name,
    required this.point,
    required this.rank,
    required this.minZoom,
  });

  final String name;
  final GeoPoint point;

  /// Natural Earth label rank: 1–2 large countries … 10 tiny ones.
  final int rank;

  /// Natural Earth zoom (256 px tiles) where the label belongs on a map.
  final double minZoom;

  static Future<List<CountryLabel>> load() async {
    final text = await rootBundle.loadString('assets/earth/countries.json');
    return <CountryLabel>[
      for (final e in jsonDecode(text) as List<Object?>)
        if (e case {
          'n': final String n,
          'lat': final num lat,
          'lng': final num lng,
          'r': final num r,
          'z': final num z,
        })
          CountryLabel(
            name: n,
            point: GeoPoint(lat.toDouble(), lng.toDouble()),
            rank: r.toInt(),
            minZoom: z.toDouble(),
          ),
    ];
  }
}

/// Country names over the space view: small spaced capitals with a soft
/// shadow, fading in as the camera comes closer (largest countries first)
/// and out towards the horizon; names that would overlap a more important
/// one wait until there is room.
class CountryLabelPainter extends CustomPainter {
  CountryLabelPainter({
    required this.labels,
    required this.camera,
    required this.padding,
    required this.hidden,
    required this.cache,
    required this.sun,
    required this.sunChanges,
  }) : super(
         repaint: Listenable.merge(<Listenable>[
           camera,
           padding,
           hidden,
           sunChanges,
         ]),
       );

  final List<CountryLabel> labels;
  final ValueListenable<GlobeCamera> camera;
  final ValueListenable<EdgeInsets> padding;

  /// The street-level map is on top: no names.
  final ValueListenable<bool> hidden;

  /// Unit vector to the sun (Earth-fixed), if known: names dim at night.
  final Vec3? Function() sun;
  final Listenable sunChanges;

  /// Laid-out names by text and opacity step, kept across frames.
  final Map<(String, int), TextPainter> cache;

  /// Our zoom uses 512 px tiles; Natural Earth's label zooms 256 px ones.
  /// A name appears this far (our zoom) before its Natural Earth zoom: the
  /// whole planet shows only the largest countries.
  static const double _zoomOffset = 0.6;
  static const int _steps = 12;

  @override
  void paint(Canvas canvas, Size size) {
    if (hidden.value) return;
    final cam = camera.value;
    final basis = cam.basis;
    final r = cam.radius;
    final d = GlobeCamera.cameraDistance(size);
    final horizon = r / (r + d); // cosine at the edge of the visible cap
    final placed = <Rect>[];
    final s = sun();
    // Faint from orbit, clearer closer in.
    final overall = 0.68 + 0.32 * _smooth(1.4, 3.0, cam.zoom);
    for (final label in labels) {
      final start = label.minZoom - _zoomOffset;
      final zoomFade = _smooth(start - 0.35, start + 0.2, cam.zoom);
      if (zoomFade <= 0.02) continue;
      final w = geoToVector(label.point.latitude, label.point.longitude);
      final cosine = w.x * basis.up.x + w.y * basis.up.y + w.z * basis.up.z;
      final edgeFade = _smooth(horizon + 0.04, horizon + 0.3, cosine);
      final daylight = s == null
          ? 1.0
          : 0.5 + 0.5 * _smooth(-0.15, 0.05, w.x * s.x + w.y * s.y + w.z * s.z);
      final alpha = zoomFade * edgeFade * daylight * overall;
      if (alpha <= 0.02) continue;
      final at = cam.project(label.point, size, padding: padding.value);
      if (at == null) continue;
      final step = (alpha * _steps).round().clamp(1, _steps);
      final text = cache.putIfAbsent((
        label.name,
        step,
      ), () => _layout(label, step / _steps));
      // Generous room around each name keeps the planet uncluttered.
      final box = Rect.fromCenter(
        center: at,
        width: text.width + 36,
        height: text.height + 16,
      );
      if (!Rect.fromLTWH(0, 0, size.width, size.height).overlaps(box)) {
        continue;
      }
      if (placed.any(box.overlaps)) continue;
      placed.add(box);
      text.paint(canvas, at - Offset(text.width / 2, text.height / 2));
    }
  }

  static TextPainter _layout(CountryLabel label, double alpha) {
    final size = label.rank <= 2
        ? 12.5
        : label.rank <= 4
        ? 11.0
        : 10.0;
    return TextPainter(
      text: TextSpan(
        text: label.name.toUpperCase(),
        style: TextStyle(
          fontSize: size,
          fontWeight: FontWeight.w500,
          letterSpacing: size * 0.16,
          height: 1.1,
          color: Color.fromRGBO(255, 250, 240, 0.78 * alpha),
          shadows: <Shadow>[
            Shadow(blurRadius: 7, color: Color.fromRGBO(0, 0, 0, 0.55 * alpha)),
            Shadow(blurRadius: 2, color: Color.fromRGBO(0, 0, 0, 0.35 * alpha)),
          ],
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 160);
  }

  static double _smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  @override
  bool shouldRepaint(CountryLabelPainter old) =>
      old.labels != labels ||
      old.camera != camera ||
      old.padding != padding ||
      old.hidden != hidden ||
      old.sunChanges != sunChanges;
}
