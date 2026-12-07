// Platform start-up: Mapbox token on Android/iOS, bundled fonts on the web.
export 'platform_bootstrap_native.dart'
    if (dart.library.js_interop) 'platform_bootstrap_web.dart';
