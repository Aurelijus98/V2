import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'package:flutter/painting.dart' show EdgeInsets;

import 'package:flutter/foundation.dart' show immutable;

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

/// Perspective camera over the globe, matching Mapbox's globe view: 36.87°
/// vertical field of view and, below the globe → Mercator transition, a
/// globe scaled to match Mercator at 45° latitude.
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

  /// Where the camera centre lands on screen: the middle of the viewport
  /// minus [padding] (Mapbox camera padding semantics).
  static Offset focalPoint(Size viewport, EdgeInsets padding) => Offset(
    padding.left + (viewport.width - padding.horizontal) / 2,
    padding.top + (viewport.height - padding.vertical) / 2,
  );

  /// Screen position of [point], or null when it is behind the horizon.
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
    if (z <= r / (r + d)) return null; // beyond the visible cap
    final scale = d / (r + d - z * r);
    return focalPoint(viewport, padding) + Offset(x * scale, -y * scale);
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

  /// Great-circle interpolation of the centre plus a zoom-out arc, like
  /// Mapbox `flyTo`.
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
