import 'package:flutter/services.dart';

/// Web: the preview globe needs no token. Roboto ships with the app (web-only
/// asset) so text renders identically without reaching a font CDN.
Future<bool> bootstrapPlatform({required String mapboxAccessToken}) async {
  const weights = <String>['Light', 'Regular', 'Medium', 'Bold', 'Black'];
  final loader = FontLoader('Roboto');
  for (final weight in weights) {
    loader.addFont(rootBundle.load('assets/fonts/web/Roboto-$weight.ttf'));
  }
  await loader.load();
  return true;
}
