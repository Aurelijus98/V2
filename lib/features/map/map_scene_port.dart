import 'package:flutter/foundation.dart' show ValueListenable;

import '../../core/geo/geo_point.dart';
import '../../core/sun_calculator.dart';
import 'gps/user_location.dart';
import 'lighting/scene_lighting.dart';

/// Imperative bridge between the Riverpod state layer and the map renderer
/// (Impeller 3D Space Globe + MapLibre Native/Web).
///
/// Decoupling camera/lighting commands here means the 1 Hz LIVE tick and 20 Hz
/// timelapse never rebuild the map widget tree.
abstract interface class MapScenePort {
  /// Directional + ambient light, twilight ground/building colours and sky.
  void applyLighting(SceneLighting lighting);

  /// Day/night terminator overlay.
  void applyNightOverlay(SubsolarPoint subsolar);

  /// Cinematic camera flight to [target].
  Future<void> flyTo(
    GeoPoint target, {
    double zoom = 15.2,
    double pitch = 56,
    double bearing = 0,
  });

  /// Eased zoom by [delta] levels (on-screen `+ / −` buttons or keyboard).
  void zoomBy(double delta);

  /// Press-and-hold zoom: zoom continuously at [levelsPerSecond]; 0 lets go
  /// and the zoom glides to a stop.
  void zoomVelocity(double levelsPerSecond);

  /// Flies back out to the whole globe, from street level too.
  Future<void> returnToGlobe();

  /// The user's live position for the puck (dot, heading cone, accuracy
  /// circle); null hides it. In Follow Mode the camera tracks it.
  void setUserLocation(UserLocation? location);

  /// Follow Mode: keep the camera on the user, turned to their heading if
  /// [withHeading]. A manual drag lets it go.
  void setFollowUser(bool follow, {bool withHeading = false});

  /// Back on the user: Follow Mode on and a smooth flight to the puck (from
  /// the globe too). Does nothing without a location.
  Future<void> recenter();

  /// Whether Follow Mode is on (it turns off when the user drags the map).
  ValueListenable<bool> get followingUser;
}
