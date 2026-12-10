import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'core/analytics/runtime.dart';
import 'core/platform/platform_bootstrap.dart';
import 'core/theme/app_theme.dart';
import 'core/timezone_service.dart';
import 'features/analytics/analytics_scope.dart';
import 'features/analytics/route_observer.dart';
import 'features/home/aurora_home_screen.dart';
import 'features/home/aurora_strings.dart';
import 'features/auth/ui/auth_sheet.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Edge-to-edge: the 3D globe and MapLibre Native render under transparent bars.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(kEdgeToEdgeOverlayStyle);

  // Offline IANA database (synchronous, ~tens of ms, once).
  TimezoneService.initialize();

  await bootstrapPlatform();

  // First-party analytics: loads in the background, consent-gated, no-op in
  // debug builds and tests (see core/analytics).
  unawaited(AnalyticsRuntime.start());

  // Release builds subset every Lucide font to the glyphs actually used.
  LucideIcons.forceCompileTimeTreeShaking();

  runApp(
    ProviderScope(
      overrides: [authSheetOverride],
      child: const AuroraGlobeApp(),
    ),
  );
}

class AuroraGlobeApp extends StatelessWidget {
  const AuroraGlobeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: kEdgeToEdgeOverlayStyle,
      child: MaterialApp(
        title: AuroraStrings.appTitle,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.oled(),
        darkTheme: AppTheme.oled(),
        themeMode: ThemeMode.dark,
        locale: const Locale('en'),
        supportedLocales: const [Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        navigatorObservers: [AnalyticsRouteObserver()],
        builder: (context, child) => AnalyticsScope(child: child!),
        home: const AuroraHomeScreen(),
      ),
    );
  }
}
