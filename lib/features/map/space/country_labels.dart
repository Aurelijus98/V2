import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';

import '../../../core/geo/geo_point.dart';
import '../../../core/theme/app_theme.dart';
import '../../feed/place.dart';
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

/// Paints uppercase spaced Lithuanian country names with soft halo AND subtle
/// golden/violet glowing spot dots directly on the 3D Space Globe canvas
/// (zero Flutter Widget markers over the globe).
class GlobeOverlayPainter extends CustomPainter {
  GlobeOverlayPainter({
    required this.labels,
    required this.places,
    required this.selectedPlaceId,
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
           places,
           selectedPlaceId,
         ]),
       );

  final List<CountryLabel> labels;
  final ValueListenable<List<Place>> places;
  final ValueListenable<String?> selectedPlaceId;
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

    // 1. Uppercase Lithuanian country labels with increased letter-spacing & halo.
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

    // 2. Subtle golden (Popular) & violet (Secret) glowing dots on the globe.
    final selectedId = selectedPlaceId.value;
    for (final place in places.value) {
      final w = geoToVector(place.target.latitude, place.target.longitude);
      final cosine = w.x * basis.up.x + w.y * basis.up.y + w.z * basis.up.z;
      final edgeFade = _smooth(horizon + 0.02, horizon + 0.18, cosine);
      if (edgeFade <= 0.02) continue;
      final at = cam.project(place.target, size, padding: pad);
      if (at == null) continue;

      final isSelected = place.id == selectedId;
      final baseColor = place.isPopular
          ? AppColors.spotGold
          : AppColors.spotViolet;

      // Soft outer glow halo (no heavy MaskFilter blur — layered radial alpha).
      canvas.drawCircle(
        at,
        isSelected ? 15.0 : 10.5,
        Paint()..color = baseColor.withValues(alpha: (isSelected ? 0.24 : 0.15) * edgeFade),
      );
      canvas.drawCircle(
        at,
        isSelected ? 9.0 : 6.2,
        Paint()..color = baseColor.withValues(alpha: (isSelected ? 0.44 : 0.30) * edgeFade),
      );
      // Crisp luminous core dot + subtle bright rim.
      canvas.drawCircle(
        at,
        isSelected ? 4.4 : 3.2,
        Paint()..color = baseColor.withValues(alpha: 0.96 * edgeFade),
      );
      canvas.drawCircle(
        at,
        isSelected ? 4.4 : 3.2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 1.5 : 0.9
          ..color = Color.fromRGBO(255, 255, 255, 0.88 * edgeFade),
      );
    }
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
            Shadow(blurRadius: 2.5, color: Color.fromRGBO(0, 0, 0, 0.42 * alpha)),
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
      old.places != places ||
      old.selectedPlaceId != selectedPlaceId ||
      old.camera != camera ||
      old.padding != padding ||
      old.hidden != hidden ||
      old.sunChanges != sunChanges;
}
