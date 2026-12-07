import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// Design tokens of the OLED dark theme.
abstract final class AppColors {
  static const Color oled = Color(0xFF000000);
  static const Color surface = Color(0xFF07090D);

  static const Color textPrimary = Color(0xFFF5F7FA);
  static const Color textSecondary = Color(0x99F5F7FA);
  static const Color textTertiary = Color(0x66F5F7FA);

  static const Color glassHighlight = Color(0x24FFFFFF);
  static const Color glassFillTop = Color(0x1FFFFFFF);
  static const Color glassFillBottom = Color(0x0AFFFFFF);
  static const Color glassBorder = Color(0x29FFFFFF);
  static const Color glassShadow = Color(0x66000000);

  static const Color sun = Color(0xFFFFC65C);
  static const Color golden = Color(0xFFFF9E44);
  static const Color sunrise = Color(0xFFFF6F61);
  static const Color twilight = Color(0xFF6A5ACD);
  static const Color daySky = Color(0xFF6EC3FF);
  static const Color night = Color(0xFF1A2639);
  static const Color deepNight = Color(0xFF070B14);

  static const Color live = Color(0xFFFF3B47);
}

/// System bar style for a fully transparent, edge-to-edge OLED UI.
const SystemUiOverlayStyle kEdgeToEdgeOverlayStyle = SystemUiOverlayStyle(
  statusBarColor: Color(0x00000000),
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemStatusBarContrastEnforced: false,
  systemNavigationBarColor: Color(0x00000000),
  systemNavigationBarDividerColor: Color(0x00000000),
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarContrastEnforced: false,
);

abstract final class AppTheme {
  static ThemeData oled() {
    const scheme = ColorScheme.dark(
      primary: AppColors.sun,
      onPrimary: AppColors.oled,
      secondary: AppColors.daySky,
      onSecondary: AppColors.oled,
      tertiary: AppColors.golden,
      surface: AppColors.surface,
      onSurface: AppColors.textPrimary,
      surfaceContainerHighest: Color(0xFF12161D),
      outline: AppColors.glassBorder,
      error: AppColors.live,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.oled,
      canvasColor: AppColors.oled,
      // Web: Roboto is bundled (no font CDN); the sparkle shader is mobile-only.
      fontFamily: kIsWeb ? 'Roboto' : null,
      splashFactory: kIsWeb
          ? InkRipple.splashFactory
          : InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
    );

    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: AppColors.textPrimary,
        displayColor: AppColors.textPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        systemOverlayStyle: kEdgeToEdgeOverlayStyle,
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: const Color(0xFF0B0E14),
        surfaceTintColor: Colors.transparent,
        headerBackgroundColor: const Color(0xFF0B0E14),
        headerForegroundColor: AppColors.textPrimary,
        dividerColor: AppColors.glassBorder,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: const BorderSide(color: AppColors.glassBorder),
        ),
        todayBorder: const BorderSide(color: AppColors.sun),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xE6101318),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.glassBorder),
        ),
        textStyle: const TextStyle(color: AppColors.textPrimary, fontSize: 12),
      ),
    );
  }
}
