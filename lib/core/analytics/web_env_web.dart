import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

bool get webdriverFlag {
  try {
    return web.window.navigator.getProperty<JSAny?>('webdriver'.toJS) ==
        true.toJS;
  } catch (_) {
    return false;
  }
}

String get webUserAgent => web.window.navigator.userAgent;

/// Milliseconds since the page navigation started (includes download time).
double? get webPerfNowMs => web.window.performance.now();

/// UA client hints (model, platform version) where the browser offers them.
Future<Map<String, Object?>> webClientHints() async {
  try {
    final uad = web.window.navigator.getProperty<JSObject?>(
      'userAgentData'.toJS,
    );
    if (uad == null) return const {};
    final out = <String, Object?>{};
    out['mobile'] = uad.getProperty<JSBoolean?>('mobile'.toJS)?.toDart;
    final platform = uad.getProperty<JSString?>('platform'.toJS)?.toDart;
    if (platform != null) out['platform'] = platform;
    final hints = ['model', 'platformVersion'].map((e) => e.toJS).toList();
    final promise = uad.callMethod<JSPromise<JSObject>>(
      'getHighEntropyValues'.toJS,
      hints.toJS,
    );
    final high = await promise.toDart.timeout(const Duration(seconds: 2));
    final model = high.getProperty<JSString?>('model'.toJS)?.toDart;
    final pv = high.getProperty<JSString?>('platformVersion'.toJS)?.toDart;
    if (model != null && model.isNotEmpty) out['model'] = model;
    if (pv != null && pv.isNotEmpty) out['platformVersion'] = pv;
    return out;
  } catch (_) {
    return const {};
  }
}

/// Fire-and-forget POST that survives the page closing. A string body is sent
/// as text/plain, so it needs no CORS preflight.
bool webSendBeacon(String url, String body) {
  try {
    return web.window.navigator.sendBeacon(url, body.toJS);
  } catch (_) {
    return false;
  }
}

void webOnPageHide(void Function() callback) {
  web.window.addEventListener('pagehide', ((web.Event _) => callback()).toJS);
}

/// IANA time zone from Intl (e.g. Europe/Amsterdam).
String? get webTimeZone {
  try {
    final intl = web.window.getProperty<JSObject>('Intl'.toJS);
    final fmt = intl.callMethod<JSObject>('DateTimeFormat'.toJS);
    final opts = fmt.callMethod<JSObject>('resolvedOptions'.toJS);
    return opts.getProperty<JSString>('timeZone'.toJS).toDart;
  } catch (_) {
    return null;
  }
}
