// Minimal typed bindings to MapLibre GL JS (web/vendor/maplibre-gl, BSD-3).
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Whether `maplibregl` was loaded by web/index.html.
bool get mapLibreAvailable => globalContext.has('maplibregl');

/// Whether the PMTiles reader (web/vendor/pmtiles, BSD-3) was loaded.
bool get pmTilesAvailable => globalContext.has('pmtiles');

/// `web/js/aurora_shadows.js` and its triangulator (earcut) are loaded.
bool get shadowsAvailable =>
    globalContext.has('AuroraShadows') && globalContext.has('earcut');

@JS('AuroraTerrain.install')
external void _installTerrain(String tiles);

/// Routes the elevation tiles through web/js/aurora_terrain.js (building
/// bumps removed); false when that script is missing.
bool installFilteredDem(String tiles) {
  if (!globalContext.has('AuroraTerrain')) return false;
  try {
    _installTerrain(tiles);
    return true;
  } catch (_) {
    return false;
  }
}

@JS('AuroraShadows.guardCamera')
external void _guardCamera(MlMap map);

/// Keeps the camera out of mountains and buildings (web/js/aurora_shadows.js).
void guardCamera(MlMap map) {
  if (!globalContext.has('AuroraShadows')) return;
  try {
    _guardCamera(map);
  } catch (_) {
    // Without the guard MapLibre still keeps the eye above the terrain.
  }
}

@JS('AuroraShadows.create')
external ShadowLayer _createShadowLayer(JSAny options);

/// Sun shadows for the street-level buildings (a MapLibre custom layer).
ShadowLayer createShadowLayer({
  required String source,
  required double radius,
  required int mapSize,
  required double terrainExaggeration,
  required double streetExaggeration,
  required String demSource,
}) => _createShadowLayer(
  toJsObject(<String, Object?>{
    'id': 'building-shadows',
    'source': source,
    'radius': radius,
    'mapSize': mapSize,
    'terrainExaggeration': terrainExaggeration,
    'streetExaggeration': streetExaggeration,
    'demSource': demSource,
  }),
);

extension type ShadowLayer(JSObject _) implements JSObject {
  external void setSun(
    double azimuth,
    double elevation,
    double strength,
    JSArray<JSNumber> tint,
  );
}

@JS('pmtiles.Protocol')
extension type _PmTilesProtocol._(JSObject _) implements JSObject {
  external factory _PmTilesProtocol();
  external JSFunction get tile;
  external _PmTiles? get(String url);
  external void add(_PmTiles archive);
}

@JS('pmtiles.PMTiles')
extension type _PmTiles._(JSObject _) implements JSObject {
  external factory _PmTiles(String url);
  external JSPromise<JSAny?> getZxy(int z, int x, int y);
}

@JS('maplibregl.setWorkerCount')
external void _setWorkerCount(int count);

@JS('maplibregl.setMaxParallelImageRequests')
external void _setMaxParallelImageRequests(int count);

bool _tuned = false;

/// Before the first map: tile parsing on more CPU cores (MapLibre's
/// default is half of them, at most 6) and more image tiles in flight.
void tuneMapLibre({required int cores, required bool desktop}) {
  if (_tuned) return;
  _tuned = true;
  try {
    _setWorkerCount((cores - 2).clamp(2, 8));
    _setMaxParallelImageRequests(desktop ? 32 : 20);
  } catch (_) {
    // Older builds without these switches: keep the defaults.
  }
}

@JS('maplibregl.addProtocol')
external void _addProtocol(String name, JSFunction loader);

bool _pmTilesRegistered = false;

/// Lets MapLibre read `pmtiles://https://…` sources (HTTP range requests
/// into a single archive file, no tile server).
void registerPmTilesProtocol() {
  if (_pmTilesRegistered) return;
  _pmTilesRegistered = true;
  final protocol = _pmTiles = _PmTilesProtocol();
  // With web/js/aurora_tiles.js, tiles read ahead of a flight are served
  // from memory.
  _addProtocol(
    'pmtiles',
    globalContext.has('AuroraTiles') ? _wrapPmTiles(protocol) : protocol.tile,
  );
}

_PmTilesProtocol? _pmTiles;

@JS('AuroraTiles.wrap')
external JSFunction _wrapPmTiles(_PmTilesProtocol protocol);

@JS('AuroraTiles.prefetch')
external void _prefetchPmTile(
  _PmTilesProtocol protocol,
  String source,
  int z,
  int x,
  int y,
);

@JS('AuroraTiles.watch')
external void _watchTiles(MlMap map, JSAny options);

/// Fetches the tiles the map is about to need (web/js/aurora_tiles.js):
/// ahead of its motion, and around and below a resting view.
void watchTiles(
  MlMap map,
  List<Map<String, Object?>> sources, {
  required bool desktop,
}) {
  if (!globalContext.has('AuroraTiles')) return;
  try {
    _watchTiles(
      map,
      toJsObject(<String, Object?>{'sources': sources, 'desktop': desktop}),
    );
  } catch (_) {
    // An older script without watch(): the map loads on its own.
  }
}

/// Reads tile [z]/[x]/[y] of a `pmtiles://` source into memory ahead of
/// the map (with web/js/aurora_tiles.js), else just its directories.
void prefetchPmTile(String source, int z, int x, int y) {
  final protocol = _pmTiles;
  if (protocol == null) return;
  try {
    if (globalContext.has('AuroraTiles')) {
      _prefetchPmTile(protocol, source, z, x, y);
      return;
    }
    final url = source.replaceFirst('pmtiles://', '');
    var archive = protocol.get(url);
    if (archive == null) protocol.add(archive = _PmTiles(url));
    archive.getZxy(z, x, y).toDart.ignore();
  } catch (_) {
    // The map loads it on its own.
  }
}

/// Tile URL templates of a loaded vector or raster source, if known yet.
List<String> sourceTileUrls(MlMap map, String id) {
  final source = map.getSource(id) as JSObject?;
  final tiles = source?['tiles'];
  if (tiles == null || !tiles.isA<JSArray<JSString>>()) return const [];
  return [for (final t in (tiles as JSArray<JSString>).toDart) t.toDart];
}

@JS('maplibregl.Map')
extension type MlMap._(JSObject _) implements JSObject {
  external factory MlMap(JSObject options);

  external void on(String type, JSFunction listener);
  external void once(String type, JSFunction listener);
  external void jumpTo(JSAny options);
  external void flyTo(JSAny options);
  external void easeTo(JSAny options);
  external void stop();
  external void panBy(JSAny offset, [JSAny? options]);
  external MlLngLat getCenter();
  external double getZoom();
  external double getPitch();
  external double getBearing();
  external bool isMoving();
  external bool areTilesLoaded();
  external void setPaintProperty(String layer, String name, JSAny? value);
  external void setLayoutProperty(String layer, String name, JSAny? value);
  external void addImage(String id, JSObject image, [JSAny? options]);
  external bool hasImage(String id);
  external bool isStyleLoaded();
  external void setLight(JSAny light);
  external void addLayer(JSAny layer, [String? beforeId]);
  external void setSky(JSAny sky);
  external void setMaxPitch(double? pitch);
  external void setPadding(JSAny padding);
  external MlGeoJsonSource? getSource(String id);
  external void resize();
  external void remove();
}

extension type MlLngLat._(JSObject _) implements JSObject {
  external double get lng;
  external double get lat;
}

extension type MlGeoJsonSource._(JSObject _) implements JSObject {
  external void setData(JSAny data);
}

/// MapLibre `MapMouseEvent`/`MapLibreEvent`: only `originalEvent` matters
/// (present for user gestures, absent for programmatic camera moves).
extension type MlEvent._(JSObject _) implements JSObject {
  external JSObject? get originalEvent;

  /// `styleimagemissing`: the image id the style asked for.
  external String? get id;
}

@JS('JSON.parse')
external JSAny _jsonParse(String text);

/// Parses a JSON document into JS values.
JSAny parseJson(String text) => _jsonParse(text);

/// Converts JSON-compatible Dart data to a plain JS object.
JSAny toJsObject(Object? value) => _jsonParse(jsonEncode(value));
