import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/platform/platform_bootstrap.dart';
import 'core/theme/app_theme.dart';
import 'core/timezone_service.dart';
import 'features/globe/globe_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Edge-to-edge: the globe renders under transparent status/navigation bars.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(kEdgeToEdgeOverlayStyle);

  // Offline IANA database (synchronous, ~tens of ms, once).
  TimezoneService.initialize();

  await bootstrapPlatform();

  runApp(const ProviderScope(child: AuroraGlobeApp()));
}

class AuroraGlobeApp extends StatelessWidget {
  const AuroraGlobeApp({super.key});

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
        home: const GlobeScreen(),
      ),
    );
  }
}
