import 'package:flutter/services.dart';

/// Web: Roboto ships with the app (web-only asset) so text renders
/// identically without reaching a font CDN.
Future<void> bootstrapPlatform() async {
  const weights = <String>['Light', 'Regular', 'Medium', 'Bold', 'Black'];
  final loader = FontLoader('Roboto');
  for (final weight in weights) {
    loader.addFont(rootBundle.load('assets/fonts/web/Roboto-$weight.ttf'));
  }
  await loader.load();
}
