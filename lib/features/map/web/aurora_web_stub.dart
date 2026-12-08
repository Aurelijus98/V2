/// MapLibre Native loads on its own: nothing to wait for.
Future<void> loadBundledMapLibre(Map<String, Object?> config) async {}

/// Without the web helpers the map is taken as loaded.
bool mapTilesSettled() => true;

/// Tiles of a flight's destination: MapLibre Native fetches them itself.
void prefetchDestination(Map<String, Object?> destination) {}
