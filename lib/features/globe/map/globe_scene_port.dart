import '../../../core/sun_calculator.dart';
import '../globe_destinations.dart';
import '../lighting/scene_lighting.dart';

/// What the globe controller needs from a rendered globe. Keeps the Riverpod
/// layer free of renderer types and lets tests substitute a fake renderer.
abstract interface class GlobeScenePort {
  /// Directional + ambient light, basemap preset and sky atmosphere.
  void applyLighting(SceneLighting lighting);

  /// Day/night terminator overlay.
  void applyNightOverlay(SubsolarPoint subsolar);

  /// Cinematic camera flight.
  Future<void> flyTo(GlobeDestination destination);

  /// Eased zoom by [delta] levels (on-screen buttons).
  void zoomBy(double delta);
}
