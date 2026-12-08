import 'package:flutter/foundation.dart';

import '../../core/geo/geo_point.dart';

/// Whether a curated place is a famous hotspot or a hidden gem.
enum PlaceTier {
  popular,
  secret,
}

/// A curated location displayed in the Feed and synced natively onto MapLibre
/// (`CircleStyleLayer`) and the 3D Space Globe canvas.
@immutable
class Place {
  const Place({
    required this.id,
    required this.name,
    required this.country,
    required this.subtitle,
    required this.target,
    required this.tier,
    required this.thumbnailUrl,
    this.isNature = false,
    this.bearing = 0,
    this.zoom = cityZoom,
    this.pitch = cityPitch,
  });

  static const double cityZoom = 15.6;
  static const double cityPitch = 58.0;

  final String id;

  /// Lithuanian display name (e.g. `Tokijas`, `Vilnius`, `Niujorkas`).
  final String name;

  /// Lithuanian country name (e.g. `Japonija`, `Lietuva`, `JAV`).
  final String country;

  /// Short landmark or district descriptor.
  final String subtitle;

  final GeoPoint target;
  final PlaceTier tier;
  final bool isNature;
  final String thumbnailUrl;
  final double bearing;
  final double zoom;
  final double pitch;

  bool get isPopular => tier == PlaceTier.popular;
  bool get isSecret => tier == PlaceTier.secret;
}
