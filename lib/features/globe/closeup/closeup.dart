// Close-up renderer for the current platform: MapLibre GL JS on the web,
// none yet on Android/iOS (the space view covers every zoom there).
export 'closeup_stub.dart' if (dart.library.js_interop) 'closeup_web.dart';
