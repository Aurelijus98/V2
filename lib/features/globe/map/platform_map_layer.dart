// The globe renderer for the current platform: the Mapbox SDK on Android and
// iOS, the self-contained preview globe on the web (no Mapbox Flutter SDK).
export 'platform_map_layer_native.dart'
    if (dart.library.js_interop) 'platform_map_layer_web.dart';
