import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/platform/platform_bootstrap.dart';
import 'core/theme/app_theme.dart';
import 'core/timezone_service.dart';
import 'core/ui/missing_token_screen.dart';
import 'features/globe/globe_screen.dart';

/// Public Mapbox token (`pk.…`), injected at build time:
/// `flutter build apk --release --dart-define=MAPBOX_ACCESS_TOKEN=pk.…`
/// or `--dart-define-from-file=env/mapbox.json`.
const String _mapboxAccessToken = String.fromEnvironment('MAPBOX_ACCESS_TOKEN');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Edge-to-edge: the globe renders under transparent status/navigation bars.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(kEdgeToEdgeOverlayStyle);

  // Offline IANA database (synchronous, ~tens of ms, once).
  TimezoneService.initialize();

  // Android/iOS: Mapbox token. Web: preview globe, bundled fonts.
  final globeAvailable = await bootstrapPlatform(
    mapboxAccessToken: _mapboxAccessToken,
  );

  runApp(ProviderScope(child: AuroraGlobeApp(globeAvailable: globeAvailable)));
}

class AuroraGlobeApp extends StatelessWidget {
  const AuroraGlobeApp({super.key, required this.globeAvailable});

  /// False on a mobile build without a Mapbox token.
  final bool globeAvailable;

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: kEdgeToEdgeOverlayStyle,
      child: MaterialApp(
        title: 'Aurora Globe',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.oled(),
        darkTheme: AppTheme.oled(),
        themeMode: ThemeMode.dark,
        locale: const Locale('lt'),
        supportedLocales: const [Locale('lt'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: globeAvailable ? const GlobeScreen() : const MissingTokenScreen(),
      ),
    );
  }
}
