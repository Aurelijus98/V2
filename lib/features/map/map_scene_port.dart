import '../../core/geo/geo_point.dart';
import '../../core/sun_calculator.dart';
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
}
