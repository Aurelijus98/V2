// Web: the street map's extras in web/js/aurora_maplibre.js and
// web/js/aurora_tiles.js (bundled MapLibre GL JS, tiles fetched ahead,
// whether the hidden map has finished loading).
export 'aurora_web_stub.dart'
    if (dart.library.js_interop) 'aurora_web_impl.dart';
