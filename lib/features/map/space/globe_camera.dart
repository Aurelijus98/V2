import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart' show EdgeInsets;

import '../../../core/geo/geo_point.dart';

/// Earth-fixed unit vector: x → (0°, 0°), y → (0°, 90°E), z → north pole.
typedef Vec3 = ({double x, double y, double z});

Vec3 geoToVector(double latitude, double longitude) {
  final lat = latitude * _toRad;
  final lng = longitude * _toRad;
  return (
    x: math.cos(lat) * math.cos(lng),
    y: math.cos(lat) * math.sin(lng),
    z: math.sin(lat),
  );
}

double _dot(Vec3 a, Vec3 b) => a.x * b.x + a.y * b.y + a.z * b.z;

const double _toRad = math.pi / 180.0;

/// Perspective camera over the 3D space globe (36.87° vertical FOV, scaled to
/// match Web Mercator at 45° latitude for a seamless handover to MapLibre).
@immutable
class GlobeCamera {
  const GlobeCamera({required this.center, required this.zoom});

  final GeoPoint center;
  final double zoom;

  static const double minZoom = 0.3;
  static const double maxZoom = 5.0;
  static const double _fieldOfView = 0.6435011087932844;
  static const double _tileSize = 512;
  static const double _maxLatitude = 82;

  /// Globe radius in logical pixels.
  double get radius =>
      _tileSize * math.pow(2, zoom) / (2 * math.pi) / math.cos(45 * _toRad);

  /// Distance from the eye to the tangent plane at the centre, in pixels.
  static double cameraDistance(Size viewport) =>
      0.5 * viewport.height / math.tan(_fieldOfView / 2);

  /// Camera basis in Earth-fixed coordinates (screen right, screen up, eye).
  ({Vec3 east, Vec3 north, Vec3 up}) get basis {
    final lat = center.latitude * _toRad;
    final lng = center.longitude * _toRad;
    return (
      east: (x: -math.sin(lng), y: math.cos(lng), z: 0.0),
      north: (
        x: -math.sin(lat) * math.cos(lng),
        y: -math.sin(lat) * math.sin(lng),
        z: math.cos(lat),
      ),
      up: geoToVector(center.latitude, center.longitude),
    );
  }

  /// Screen focal point respecting symmetric HUD [padding].
  static Offset focalPoint(Size viewport, EdgeInsets padding) => Offset(
    padding.left + (viewport.width - padding.horizontal) / 2,
    padding.top + (viewport.height - padding.vertical) / 2,
  );

  /// Screen position of [point], or null when behind the horizon.
  Offset? project(
    GeoPoint point,
    Size viewport, {
    EdgeInsets padding = EdgeInsets.zero,
  }) {
    final b = basis;
    final w = geoToVector(point.latitude, point.longitude);
    final r = radius;
    final d = cameraDistance(viewport);
    final x = _dot(w, b.east) * r;
    final y = _dot(w, b.north) * r;
    final z = _dot(w, b.up);
    if (z <= r / (r + d)) return null;
    final scale = d / (r + d - z * r);
    return focalPoint(viewport, padding) + Offset(x * scale, -y * scale);
  }

  /// Screen position of a point [distance] Earth radii from the Earth's
  /// centre along [direction] (an object in space, e.g. the drawn Moon), and
  /// its scale in logical px per Earth radius; null when behind the eye.
  /// Mirrors the ray set-up in `shaders/earth.frag`.
  ({Offset center, double pxPerRadius})? projectSpace(
    Vec3 direction,
    double distance,
    Size viewport, {
    EdgeInsets padding = EdgeInsets.zero,
  }) {
    final b = basis;
    final d = cameraDistance(viewport);
    final roZ = 1.0 + d / radius;
    final depth = roZ - _dot(direction, b.up) * distance;
    if (depth <= 0.05) return null;
    final s = d / depth;
    return (
      center:
          focalPoint(viewport, padding) +
          Offset(
            _dot(direction, b.east) * distance * s,
            -_dot(direction, b.north) * distance * s,
          ),
      pxPerRadius: s,
    );
  }

  /// Radius of the Earth's disc on screen (its perspective silhouette), px.
  double discRadius(Size viewport) {
    final d = cameraDistance(viewport);
    final roZ = 1.0 + d / radius;
    return d / math.sqrt(roZ * roZ - 1.0);
  }

  /// Geographic point under [screenPoint], or null if outside the Earth disc.
  /// Mirrors the exact perspective ray-sphere intersection in `shaders/earth.frag`.
  GeoPoint? unproject(
    Offset screenPoint,
    Size viewport, {
    EdgeInsets padding = EdgeInsets.zero,
  }) {
    if (viewport.isEmpty) return null;
    final centerPx = focalPoint(viewport, padding);
    final px = screenPoint.dx - centerPx.dx;
    final py = -(screenPoint.dy - centerPx.dy);
    final d = cameraDistance(viewport);
    final r = radius;
    final roZ = 1.0 + d / r;

    final len = math.sqrt(px * px + py * py + d * d);
    final rdx = px / len;
    final rdy = py / len;
    final rdz = -d / len;

    final b = roZ * rdz;
    final h = b * b - (roZ * roZ - 1.0);
    if (h <= 0 || -b <= 0) return null;
    final t = -b - math.sqrt(h);

    final vx = rdx * t;
    final vy = rdy * t;
    final vz = roZ + rdz * t;

    final camBasis = basis;
    final wx =
        vx * camBasis.east.x + vy * camBasis.north.x + vz * camBasis.up.x;
    final wy =
        vx * camBasis.east.y + vy * camBasis.north.y + vz * camBasis.up.y;
    final wz =
        vx * camBasis.east.z + vy * camBasis.north.z + vz * camBasis.up.z;

    final lat = math.asin(wz.clamp(-1.0, 1.0)) / _toRad;
    final lng = math.atan2(wy, wx) / _toRad;
    return GeoPoint(lat, _wrap(lng));
  }

  /// Zooms to [nextZoom] while keeping the geographic spot under [anchor]
  /// pinned to [anchor] (prevents drifting toward the poles when pinching).
  GlobeCamera zoomAt(
    double nextZoom,
    Offset anchor,
    Size viewport, {
    EdgeInsets padding = EdgeInsets.zero,
  }) {
    final target = unproject(anchor, viewport, padding: padding);
    var result = withZoom(nextZoom);
    if (target == null) return result;
    // Up to 6 tiny pan corrections converge to < 0.25 px even on large zoom
    // jumps while exiting early if the residual stops shrinking near a pole.
    var bestDist = double.infinity;
    for (var i = 0; i < 6; i++) {
      final projected = result.project(target, viewport, padding: padding);
      if (projected == null) break;
      final delta = anchor - projected;
      final dist = delta.distance;
      if (dist < 0.25 || dist >= bestDist) break;
      bestDist = dist;
      result = result.panBy(delta);
    }
    return result;
  }

  /// Rotates the globe as if the finger dragged its surface by [delta].
  GlobeCamera panBy(Offset delta) {
    final r = radius;
    final lat = center.latitude * _toRad;
    final latitude = (center.latitude + delta.dy / r / _toRad).clamp(
      -_maxLatitude,
      _maxLatitude,
    );
    final longitude =
        center.longitude -
        delta.dx / (r * math.max(math.cos(lat), 0.2)) / _toRad;
    return GlobeCamera(
      center: GeoPoint(latitude, _wrap(longitude)),
      zoom: zoom,
    );
  }

  GlobeCamera withZoom(double value) =>
      GlobeCamera(center: center, zoom: value.clamp(minZoom, maxZoom));

  /// Great-circle interpolation of the centre plus a zoom-out arc.
  static GlobeCamera fly(GlobeCamera from, GlobeCamera to, double t) {
    final a = geoToVector(from.center.latitude, from.center.longitude);
    final b = geoToVector(to.center.latitude, to.center.longitude);
    final omega = math.acos(_dot(a, b).clamp(-1.0, 1.0));
    Vec3 v;
    if (omega < 1e-6) {
      v = b;
    } else {
      final s = math.sin(omega);
      final wa = math.sin((1 - t) * omega) / s;
      final wb = math.sin(t * omega) / s;
      v = (
        x: a.x * wa + b.x * wb,
        y: a.y * wa + b.y * wb,
        z: a.z * wa + b.z * wb,
      );
    }
    final latitude = math.asin(v.z.clamp(-1.0, 1.0)) / _toRad;
    final longitude = math.atan2(v.y, v.x) / _toRad;
    final arc = math.min(1.6, omega * 1.1) * math.sin(math.pi * t);
    final zoom = from.zoom + (to.zoom - from.zoom) * t - arc;
    return GlobeCamera(
      center: GeoPoint(latitude, longitude),
      zoom: zoom.clamp(minZoom, maxZoom),
    );
  }

  static double _wrap(double longitude) => (longitude + 540) % 360 - 180;

  @override
  bool operator ==(Object other) =>
      other is GlobeCamera && other.center == center && other.zoom == zoom;

  @override
  int get hashCode => Object.hash(center, zoom);
}
