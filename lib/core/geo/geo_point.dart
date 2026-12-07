import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// WGS84 coordinate in degrees.
@immutable
class GeoPoint {
  const GeoPoint(this.latitude, this.longitude);

  final double latitude;
  final double longitude;

  /// Great-circle distance in degrees of arc (cheap proximity checks).
  double angularDistanceTo(GeoPoint other) {
    const toRad = math.pi / 180.0;
    final lat1 = latitude * toRad;
    final lat2 = other.latitude * toRad;
    final dLat = lat2 - lat1;
    final dLng = (other.longitude - longitude) * toRad;
    final a =
        math.pow(math.sin(dLat / 2), 2) +
        math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dLng / 2), 2);
    return 2 * math.asin(math.sqrt(a.clamp(0.0, 1.0))) / toRad;
  }

  @override
  bool operator ==(Object other) =>
      other is GeoPoint &&
      other.latitude == latitude &&
      other.longitude == longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);

  @override
  String toString() =>
      'GeoPoint(${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)})';
}
