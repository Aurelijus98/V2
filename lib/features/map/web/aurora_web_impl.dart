import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('AuroraMapLibre.load')
external JSPromise<JSObject?> _load(JSAny? config);

@JS('AuroraMapLibre.setSun')
external void _setSun(
  double azimuth,
  double elevation,
  double strength,
  JSArray<JSNumber> tint,
);

@JS('AuroraMapLibre.settled')
external bool _settled();

@JS('AuroraMapLibre.prefetch')
external void _prefetch(JSAny? destination);

@JS('AuroraMapLibre.setPaused')
external void _setPaused(bool paused);

bool get _available => globalContext.has('AuroraMapLibre');

/// Loads the bundled MapLibre GL JS and PMTiles before the first map, so the
/// maplibre package uses them (and their tiles can be fetched ahead).
/// Returns the URLs the style should use instead of the plain ones: 'dem'
/// (terrain without building bumps), 'satellite' (one colour at every
/// zoom) and 'glyphs' (with a monospace font); empty when the scripts could
/// not be loaded.
Future<Map<String, String>> loadBundledMapLibre(
  Map<String, Object?> config,
) async {
  if (!_available) return const <String, String>{};
  try {
    final result = await _load(config.jsify()).toDart;
    final urls = <String, String>{};
    for (final key in const <String>['dem', 'satellite', 'glyphs']) {
      final value = result?[key];
      if (value != null && value.isA<JSString>()) {
        urls[key] = (value as JSString).toDart;
      }
    }
    return urls;
  } catch (_) {
    // The package then loads MapLibre GL JS itself.
    return const <String, String>{};
  }
}

/// Sun for the shadow layer: direction (degrees), strength 0…1 and the
/// colour a fully shaded surface is multiplied by.
void setShadowSun(
  double azimuth,
  double elevation,
  double strength,
  List<double> tint,
) {
  if (!_available) return;
  try {
    _setSun(
      azimuth,
      elevation,
      strength,
      <JSNumber>[for (final c in tint) c.toJS].toJS,
    );
  } catch (_) {
    // Buildings without cast shadows.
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

/// Stops or resumes the map's frames (the package cannot pause a map on
/// the web).
void setMapPaused(bool paused) {
  if (!_available) return;
  try {
    _setPaused(paused);
  } catch (_) {
    // It keeps rendering.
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
