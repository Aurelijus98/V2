import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Web: fades out the HTML splash of `index.html` (once).
void hideBootSplash() {
  try {
    if (globalContext.has('auroraHideBoot')) {
      globalContext.callMethod<JSAny?>('auroraHideBoot'.toJS);
    }
  } catch (_) {
    // The splash is gone already.
  }
}
