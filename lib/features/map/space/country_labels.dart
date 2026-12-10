import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';

import '../../../core/geo/geo_point.dart';
import 'globe_camera.dart';

/// One country name on the globe (built by `tool/borders.py` from Natural
/// Earth label points and English CLDR names).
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
  final int rank;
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

/// Paints uppercase spaced English country names with a soft halo, plus the
/// faint cyan degree labels of the shader's 10° graticule, directly on the
/// 3D Space Globe canvas (zero Flutter Widget markers over the globe).
class GlobeOverlayPainter extends CustomPainter {
  GlobeOverlayPainter({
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
  final ValueListenable<bool> hidden;
  final Vec3? Function() sun;
  final Listenable sunChanges;
  final Map<(String, int), TextPainter> cache;

  static const double _zoomOffset = 0.6;
  static const int _steps = 12;

  @override
  void paint(Canvas canvas, Size size) {
    if (hidden.value) return;
    final cam = camera.value;
    final basis = cam.basis;
    final r = cam.radius;
    final d = GlobeCamera.cameraDistance(size);
    final horizon = r / (r + d);
    final placed = <Rect>[];
    final s = sun();
    final pad = padding.value;

    // Uppercase English country labels with increased letter-spacing & halo.
    final overall = 0.66 + 0.34 * _smooth(1.4, 3.0, cam.zoom);
    for (final label in labels) {
      final start = label.minZoom - _zoomOffset;
      final zoomFade = _smooth(start - 0.35, start + 0.2, cam.zoom);
      if (zoomFade <= 0.02) continue;
      final w = geoToVector(label.point.latitude, label.point.longitude);
      final cosine = w.x * basis.up.x + w.y * basis.up.y + w.z * basis.up.z;
      final edgeFade = _smooth(horizon + 0.04, horizon + 0.3, cosine);
      final daylight = s == null
          ? 1.0
          : 0.52 +
                0.48 * _smooth(-0.15, 0.05, w.x * s.x + w.y * s.y + w.z * s.z);
      final alpha = zoomFade * edgeFade * daylight * overall;
      if (alpha <= 0.02) continue;
      final at = cam.project(label.point, size, padding: pad);
      if (at == null) continue;
      final step = (alpha * _steps).round().clamp(1, _steps);
      final text = cache.putIfAbsent((
        label.name,
        step,
      ), () => _layout(label, step / _steps));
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

    // Graticule degree labels: every 30° along the equator and the prime
    // meridian, in the same faint cyan as the shader's wireframe. Country
    // labels were placed first, so they always win a collision.
    for (var lon = -180; lon < 180; lon += 30) {
      _gridLabel(
        canvas,
        size,
        cam,
        pad,
        placed,
        horizon,
        overall,
        GeoPoint(0, lon.toDouble()),
        lon == 0 ? '0°' : '${lon.abs()}°${lon > 0 ? 'E' : 'W'}',
      );
    }
    for (var lat = -60; lat <= 60; lat += 30) {
      if (lat == 0) continue;
      _gridLabel(
        canvas,
        size,
        cam,
        pad,
        placed,
        horizon,
        overall,
        GeoPoint(lat.toDouble(), 0),
        '${lat.abs()}°${lat > 0 ? 'N' : 'S'}',
      );
    }
  }

  void _gridLabel(
    Canvas canvas,
    Size size,
    GlobeCamera cam,
    EdgeInsets pad,
    List<Rect> placed,
    double horizon,
    double overall,
    GeoPoint point,
    String text,
  ) {
    // The graticule fades away on the dive (space zoom ~2.5→3.5), matching
    // the shader, so no degree numbers hang over cities.
    final zoomFade = 1.0 - _smooth(2.5, 3.5, cam.zoom);
    if (zoomFade <= 0.02) return;
    final w = geoToVector(point.latitude, point.longitude);
    final basis = cam.basis;
    final cosine = w.x * basis.up.x + w.y * basis.up.y + w.z * basis.up.z;
    final edgeFade = _smooth(horizon + 0.04, horizon + 0.3, cosine);
    // Whisper-faint on the night side so city lights stay untouched.
    final s = sun();
    final daylight = s == null
        ? 1.0
        : 0.52 + 0.48 * _smooth(-0.15, 0.05, w.x * s.x + w.y * s.y + w.z * s.z);
    final alpha =
        edgeFade *
        (0.30 + 0.25 * overall) *
        zoomFade *
        (0.35 + 0.65 * daylight);
    if (alpha <= 0.03) return;
    final at = cam.project(point, size, padding: pad);
    if (at == null) return;
    final step = (alpha * _steps).round().clamp(1, _steps);
    final painter = cache.putIfAbsent(('°$text', step), () {
      final a = step / _steps;
      return TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: 8.5,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.6,
            height: 1.1,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: Color.fromRGBO(140, 235, 200, 0.55 * a),
            shadows: <Shadow>[
              Shadow(
                blurRadius: 5,
                color: Color.fromRGBO(60, 200, 150, 0.40 * a),
              ),
            ],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
    });
    final box = Rect.fromCenter(
      center: at,
      width: painter.width + 14,
      height: painter.height + 8,
    );
    if (!Rect.fromLTWH(0, 0, size.width, size.height).overlaps(box)) return;
    if (placed.any(box.overlaps)) return;
    placed.add(box);
    painter.paint(canvas, at - Offset(painter.width / 2, painter.height / 2));
  }

  static TextPainter _layout(CountryLabel label, double alpha) {
    final size = label.rank <= 2
        ? 12.0
        : label.rank <= 4
        ? 10.5
        : 9.5;
    return TextPainter(
      text: TextSpan(
        text: label.name.toUpperCase(),
        style: TextStyle(
          fontSize: size,
          fontWeight: FontWeight.w500,
          letterSpacing: size * 0.18,
          height: 1.1,
          color: Color.fromRGBO(255, 250, 240, 0.80 * alpha),
          shadows: <Shadow>[
            Shadow(blurRadius: 8, color: Color.fromRGBO(0, 0, 0, 0.62 * alpha)),
            Shadow(
              blurRadius: 2.5,
              color: Color.fromRGBO(0, 0, 0, 0.42 * alpha),
            ),
          ],
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 164);
  }

  static double _smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  @override
  bool shouldRepaint(GlobeOverlayPainter old) =>
      old.labels != labels ||
      old.camera != camera ||
      old.padding != padding ||
      old.hidden != hidden ||
      old.sunChanges != sunChanges;
}
