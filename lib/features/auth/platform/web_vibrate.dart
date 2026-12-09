import 'dart:js_interop';

import 'package:web/web.dart' as web;

void webVibrate(int milliseconds) {
  try {
    web.window.navigator.vibrate(milliseconds.toJS);
  } catch (_) {
    // Not supported (desktop, iOS Safari): silently skip.
  }
}
