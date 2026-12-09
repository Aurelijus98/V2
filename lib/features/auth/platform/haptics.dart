import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import 'web_vibrate_stub.dart' if (dart.library.js_interop) 'web_vibrate.dart';

/// One light "tick" per wheel row change: HapticFeedback on phones,
/// `navigator.vibrate` on the web where the browser supports it (Android Chrome).
void selectionTick() {
  if (kIsWeb) {
    webVibrate(8);
  } else {
    HapticFeedback.selectionClick();
  }
}
