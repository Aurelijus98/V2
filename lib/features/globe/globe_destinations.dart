import 'package:flutter/foundation.dart';

import '../../core/geo/geo_point.dart';

/// Camera target for a cinematic `flyTo`.
@immutable
class GlobeDestination {
  const GlobeDestination({
    required this.id,
    required this.city,
    required this.district,
    required this.target,
    this.bearing = 0,
    this.zoom = cityZoom,
    this.pitch = cityPitch,
  });

  static const double cityZoom = 15.8;
  static const double cityPitch = 62.0;

  final String id;
  final String city;
  final String district;
  final GeoPoint target;
  final double bearing;
  final double zoom;
  final double pitch;
}

/// Quick-jump destinations (bearings frame each skyline against the light).
abstract final class GlobeDestinations {
  static const GlobeDestination newYork = GlobeDestination(
    id: 'nyc-manhattan',
    city: 'Niujorkas',
    district: 'Manhattan',
    target: GeoPoint(40.75460, -73.98420),
    bearing: 29, // aligned with the Manhattan street grid
  );

  static const GlobeDestination tokyo = GlobeDestination(
    id: 'tokyo-shinjuku',
    city: 'Tokija',
    district: 'Shinjuku',
    target: GeoPoint(35.69050, 139.69600),
    bearing: 300,
  );

  static const GlobeDestination vilnius = GlobeDestination(
    id: 'vilnius-snipiskes',
    city: 'Vilnius',
    district: 'Šnipiškės',
    target: GeoPoint(54.69610, 25.27650),
    bearing: 155, // across the Neris towards the Old Town
  );

  static const GlobeDestination dubai = GlobeDestination(
    id: 'dubai-burj-khalifa',
    city: 'Dubajus',
    district: 'Burj Khalifa',
    target: GeoPoint(25.19720, 55.27440),
    bearing: 320,
  );

  static const List<GlobeDestination> quickJumps = <GlobeDestination>[
    newYork,
    tokyo,
    vilnius,
    dubai,
  ];
}
