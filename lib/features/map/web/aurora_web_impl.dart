import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('AuroraMapLibre.load')
external JSPromise<JSBoolean> _load(JSAny? config);

@JS('AuroraMapLibre.settled')
external bool _settled();

@JS('AuroraMapLibre.prefetch')
external void _prefetch(JSAny? destination);

bool get _available => globalContext.has('AuroraMapLibre');

/// Loads the bundled MapLibre GL JS and PMTiles before the first map, so the
/// maplibre package uses them (and their tiles can be fetched ahead).
Future<void> loadBundledMapLibre(Map<String, Object?> config) async {
  if (!_available) return;
  try {
    await _load(config.jsify()).toDart;
  } catch (_) {
    // The package then loads MapLibre GL JS itself.
  }
}

/// Whether the newest map has every tile of its view.
bool mapTilesSettled() {
  if (!_available) return true;
  try {
    return _settled();
  } catch (_) {
    return true;
  }
}

/// Warms the photo, terrain, street and building tiles of a destination.
void prefetchDestination(Map<String, Object?> destination) {
  if (!_available) return;
  try {
    _prefetch(destination.jsify());
  } catch (_) {
    // The map loads them on arrival.
  }
}
