import 'package:flutter/foundation.dart' show ValueListenable;

import '../../../core/sun_calculator.dart';
import '../globe_destinations.dart';
import '../lighting/scene_lighting.dart';
import '../space/globe_camera.dart';

/// Street-level renderer that takes over from the space view past its zoom
/// limit and hands back when the user zooms out again.
///
/// Shares the space view's camera: while active it writes its own centre
/// and (space-view equivalent) zoom into it, so the HUD keeps following the
/// place on screen and the hand-back lands exactly where the user left.
abstract interface class CloseupPort {
  /// True once the close-up can render (style loaded).
  bool get available;

  /// The close-up owns the camera and input.
  ValueListenable<bool> get active;

  /// The close-up is fully opaque; the space view may stop painting.
  ValueListenable<bool> get covered;

  /// Keeps the hidden map at [camera] so its tiles are ready for a handover.
  void preload(GlobeCamera camera);

  /// Takes over at [camera] (space-view zoom units, north up, no pitch).
  void enter(GlobeCamera camera);

  /// Continues a flight from the handover point down to [destination].
  Future<void> flyTo(GlobeDestination destination);

  /// Sun, sky, night side and city lights, same as the space view.
  void applyLighting(SceneLighting lighting, SubsolarPoint subsolar);

  void dispose();
}
