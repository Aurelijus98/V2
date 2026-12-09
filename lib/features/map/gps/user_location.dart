import 'package:flutter/foundation.dart' show immutable;

import '../../../core/geo/geo_point.dart';

/// One live position fix for the user puck (from the device's GPS later).
@immutable
class UserLocation {
  const UserLocation({required this.position, this.accuracy = 0, this.heading});

  final GeoPoint position;

  /// Horizontal accuracy radius, metres (the puck's pale circle).
  final double accuracy;

  /// Direction of travel or of the device, degrees clockwise from north;
  /// null when unknown (no heading cone).
  final double? heading;

  @override
  bool operator ==(Object other) =>
      other is UserLocation &&
      other.position.latitude == position.latitude &&
      other.position.longitude == position.longitude &&
      other.accuracy == accuracy &&
      other.heading == heading;

  @override
  int get hashCode =>
      Object.hash(position.latitude, position.longitude, accuracy, heading);
}
