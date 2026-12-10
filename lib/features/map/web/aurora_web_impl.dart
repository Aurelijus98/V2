import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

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

@JS('AuroraMapLibre.setImagery')
external void _setImagery(String imagery);

@JS('AuroraMapLibre.setSky')
external void _setSky(JSAny? sky);

@JS('AuroraMapLibre.setPaint')
external void _setPaint(String layer, String property, JSAny? value);

@JS('AuroraGps.set')
external void _gpsSet(double lng, double lat, double accuracy, double heading);

@JS('AuroraGps.clear')
external void _gpsClear();

@JS('AuroraGps.follow')
external void _gpsFollow(bool on, bool withHeading);

@JS('AuroraGps.setBusy')
external void _gpsSetBusy(bool busy);

@JS('AuroraGps.recenter')
external bool _gpsRecenter();

@JS('AuroraGps.onFollow')
external void _gpsOnFollow(JSFunction callback);

bool get _available => globalContext.has('AuroraMapLibre');

bool get _gps => globalContext.has('AuroraGps');

/// The user puck on the street map (aurora_gps.js): a fix, or null to hide
/// it. Returns false while the GPS layer has not loaded yet.
bool setGpsLocation(double lat, double lng, double accuracy, double? heading) {
  if (!_gps) return false;
  try {
    _gpsSet(lng, lat, accuracy, heading ?? double.nan);
    return true;
  } catch (_) {
    return false;
  }
}

void clearGpsLocation() {
  if (!_gps) return;
  try {
    _gpsClear();
  } catch (_) {
    // No puck.
  }
}

/// Follow Mode on the street map: the camera stays on the puck.
void setGpsFollow(bool on, {bool withHeading = false}) {
  if (!_gps) return;
  try {
    _gpsFollow(on, withHeading);
  } catch (_) {
    // No Follow Mode.
  }
}

/// Pauses automatic Follow Mode camera jumps while a programmatic camera
/// flight (`flyTo`) is in progress so `map.jumpTo` never aborts `map.flyTo`.
void setGpsFlightActive(bool busy) {
  if (!_gps) return;
  try {
    _gpsSetBusy(busy);
  } catch (_) {
    // No GPS helper loaded yet.
  }
}

/// Follow Mode on and a glide back to the puck; false without a fix.
bool gpsRecenter() {
  if (!_gps) return false;
  try {
    return _gpsRecenter();
  } catch (_) {
    return false;
  }
}

/// [onChange] hears when Follow Mode turns on or off (a drag lets it go).
/// Returns false while the GPS layer has not loaded yet.
bool listenGpsFollow(void Function(bool following) onChange) {
  if (!_gps) return false;
  try {
    _gpsOnFollow(((JSBoolean on) => onChange(on.toDart)).toJS);
    return true;
  } catch (_) {
    return false;
  }
}

/// Loads the bundled MapLibre GL JS and PMTiles before the first map, so the
/// maplibre package uses them (and their tiles can be fetched ahead).
/// Returns the URLs the style should use instead of the plain ones: 'dem'
/// (terrain without building bumps), 'satellite' (one colour at every
/// zoom), 'glyphs' (with a monospace font) and 'lights' (city lights without
/// their black ground); empty when the scripts could not be loaded.
Future<Map<String, String>> loadBundledMapLibre(
  Map<String, Object?> config,
) async {
  if (!_available) return const <String, String>{};
  try {
    final result = await _load(config.jsify()).toDart;
    final urls = <String, String>{};
    for (final key in const <String>['dem', 'satellite', 'glyphs', 'lights']) {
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

/// 'vector' or 'satellite': photo tiles are fetched ahead only for the
/// photo, and the water surface matches the ground.
void setMapImagery(String imagery) {
  if (!_available) return;
  try {
    _setImagery(imagery);
  } catch (_) {
    // Older helpers: the map still switches.
  }
}

/// The map's sky, horizon and fog for the app's sun (MapLibre sky spec).
void setMapSky(Map<String, Object?> sky) {
  if (!_available) return;
  try {
    _setSky(sky.jsify());
  } catch (_) {
    // The style's own sky stays.
  }
}

/// One paint property of a style layer, for the properties the map
/// package has no runtime setter for (hillshade and relief colours).
void setMapPaint(String layer, String property, Object value) {
  if (!_available) return;
  try {
    _setPaint(layer, property, value.jsify());
  } catch (_) {
    // The style's own colour stays.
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

@JS('AuroraPin.set')
external void _pinSet(double lng, double lat);

@JS('AuroraPin.drop')
external void _pinDrop();

@JS('AuroraPin.clear')
external void _pinClear();

bool get _pin => globalContext.has('AuroraPin');

/// The search pin on the street map (aurora_pin.js), hidden until
/// [dropWebSearchPin].
void setWebSearchPin(double lat, double lng) {
  if (!_pin) return;
  try {
    _pinSet(lng, lat);
  } catch (_) {
    // No pin.
  }
}

/// The flight landed: the pin bounces in.
void dropWebSearchPin() {
  if (!_pin) return;
  try {
    _pinDrop();
  } catch (_) {
    // No pin.
  }
}

void clearWebSearchPin() {
  if (!_pin) return;
  try {
    _pinClear();
  } catch (_) {
    // No pin.
  }
}

/// [onDown] hears a pointer going down on the street map: the map is an
/// HTML element on the web, so Flutter's tap regions never see it.
/// Returns a cancel function.
void Function() listenMapPointerDown(void Function() onDown) {
  try {
    final listener = ((web.Event event) {
      final path = event.composedPath().toDart;
      for (final node in path) {
        if (node.isA<web.Element>() &&
            (node as web.Element).classList.contains('maplibregl-map')) {
          onDown();
          return;
        }
      }
    }).toJS;
    web.document.addEventListener('pointerdown', listener, true.toJS);
    return () =>
        web.document.removeEventListener('pointerdown', listener, true.toJS);
  } catch (_) {
    return () {};
  }
}

/// [onClosed] hears the on-screen keyboard closing on mobile browsers: the
/// visual viewport grows back after shrinking by a keyboard's height
/// (Android back or the keyboard's hide key leave the field focused).
/// Returns a cancel function.
void Function() listenWebKeyboardClosed(void Function() onClosed) {
  try {
    final viewport = web.window.visualViewport;
    if (viewport == null) return () {};
    var full = viewport.height;
    var open = false;
    final listener = ((web.Event _) {
      final h = viewport.height;
      if (h > full) full = h;
      if (!open && full - h > 120) {
        open = true;
      } else if (open && full - h < 60) {
        open = false;
        onClosed();
      }
    }).toJS;
    viewport.addEventListener('resize', listener);
    return () => viewport.removeEventListener('resize', listener);
  } catch (_) {
    return () {};
  }
}

@JS('AuroraPin.setSaved')
external void _pinSetSaved(JSAny? places);

/// The user's pins and parked car on the street map (aurora_pin.js).
/// Kept until the script is there, then sent.
List<Map<String, Object?>>? _pendingSaved;

void setWebSavedPlaces(List<Map<String, Object?>> places) {
  _pendingSaved = places;
  _flushSaved(0);
}

void _flushSaved(int attempt) {
  final places = _pendingSaved;
  if (places == null) return;
  if (!_pin) {
    // The street-map scripts load with MapLibre: try again shortly (for a
    // minute at most).
    if (attempt < 75) {
      Future<void>.delayed(
        const Duration(milliseconds: 800),
        () => _flushSaved(attempt + 1),
      );
    }
    return;
  }
  _pendingSaved = null;
  try {
    _pinSetSaved(places.jsify());
  } catch (_) {
    // No saved markers.
  }
}
