/// MapLibre Native loads on its own: nothing to wait for, and the style
/// keeps its own terrain tiles (null).
Future<String?> loadBundledMapLibre(Map<String, Object?> config) async => null;

/// Sun for the web's shadow layer: MapLibre Native has none.
void setShadowSun(
  double azimuth,
  double elevation,
  double strength,
  List<double> tint,
) {}

/// Without the web helpers the map is taken as loaded.
bool mapTilesSettled() => true;

/// MapLibre Native pauses through the package's `paused`.
void setMapPaused(bool paused) {}

/// Tiles of a flight's destination: MapLibre Native fetches them itself.
void prefetchDestination(Map<String, Object?> destination) {}
