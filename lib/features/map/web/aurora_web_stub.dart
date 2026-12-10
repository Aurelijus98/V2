/// MapLibre Native loads on its own: nothing to wait for, and the style
/// keeps its own tile URLs (none replaced).
Future<Map<String, String>> loadBundledMapLibre(
  Map<String, Object?> config,
) async => const <String, String>{};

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

/// MapLibre Native fetches only what its visible layers need.
void setMapImagery(String imagery) {}

/// MapLibre Native has no sky in its style (no 3D terrain).
void setMapSky(Map<String, Object?> sky) {}

/// Paint set through the map package's own setters on MapLibre Native.
void setMapPaint(String layer, String property, Object value) {}

/// The user puck: not drawn by these helpers on MapLibre Native (the
/// package's own location layer can take over there).
bool setGpsLocation(double lat, double lng, double accuracy, double? heading) =>
    false;

void clearGpsLocation() {}

void setGpsFollow(bool on, {bool withHeading = false}) {}

void setGpsFlightActive(bool busy) {}

bool gpsRecenter() => false;

bool listenGpsFollow(void Function(bool following) onChange) => false;

/// Tiles of a flight's destination: MapLibre Native fetches them itself.
void prefetchDestination(Map<String, Object?> destination) {}

/// The search pin: drawn by the map's widget layer on MapLibre Native.
void setWebSearchPin(double lat, double lng) {}

void dropWebSearchPin() {}

void clearWebSearchPin() {}

/// Web only: [onDown] hears a pointer going down on the street map (the
/// map is an HTML element there, outside Flutter's hit testing).
void Function() listenMapPointerDown(void Function() onDown) => () {};

/// Web only: [onClosed] hears the on-screen keyboard closing (the visual
/// viewport growing back). Returns a cancel function.
void Function() listenWebKeyboardClosed(void Function() onClosed) => () {};

/// The user's saved places: drawn by the map's widget layer on MapLibre
/// Native.
void setWebSavedPlaces(List<Map<String, Object?>> places) {}
