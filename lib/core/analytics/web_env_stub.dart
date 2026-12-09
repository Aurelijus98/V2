// Non-web: no browser APIs. See web_env_web.dart.
bool get webdriverFlag => false;
String get webUserAgent => '';
double? get webPerfNowMs => null;
Future<Map<String, Object?>> webClientHints() async => const {};
bool webSendBeacon(String url, String body) => false;
void webOnPageHide(void Function() callback) {}
String? get webTimeZone => null;
