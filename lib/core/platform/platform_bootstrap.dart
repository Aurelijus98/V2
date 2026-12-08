// Platform start-up: bundled fonts on the web, nothing to do natively.
export 'platform_bootstrap_stub.dart'
    if (dart.library.js_interop) 'platform_bootstrap_web.dart';
