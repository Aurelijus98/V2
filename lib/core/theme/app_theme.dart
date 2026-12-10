import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Design tokens of the OLED dark theme (zero-blur high-FPS surfaces).
abstract final class AppColors {
  static const Color oled = Color(0xFF000000);
  static const Color surface = neutral;

  /// The owner's surface colour: a neutral near-black, #181817 (no blue
  /// tint). Every chrome surface (sidebar, drawer, pill, nav bar, map
  /// buttons, sheets, panels, splash) is this; the shades below are derived
  /// from the same neutral grey.
  static const Color neutral = Color(0xFF181817);

  /// Raised one step (hover, chips, fields, snack bars).
  static const Color neutralRaised = Color(0xFF222221);

  /// Fields set into a surface.
  static const Color neutralField = Color(0xFF1E1E1D);

  /// Clean semi-transparent dark panels (no BackdropFilter for 60-120 FPS).
  static const Color panelFill = neutral;
  static const Color hudFill = neutral;
  static const Color pillFill = neutral;
  static const Color pillActiveFill = neutralRaised;
  static const Color sheetFill = neutral;

  static const Color textPrimary = Color(0xFFF5F5F4);
  static const Color textSecondary = Color(0xB8F5F7FA);
  static const Color textTertiary = Color(0x7AF5F7FA);

  static const Color glassHighlight = Color(0x24FFFFFF);
  static const Color glassFillTop = panelFill;
  static const Color glassFillBottom = neutral;
  static const Color glassBorder = Color(0x28FFFFFF);
  static const Color glassBorderStrong = Color(0x3DFFFFFF);
  static const Color glassShadow = Color(0x70000000);

  static const Color sun = Color(0xFFFFC65C);
  static const Color golden = Color(0xFFFF9E44);
  static const Color sunrise = Color(0xFFFF6F61);
  static const Color twilight = Color(0xFF6A5ACD);
  static const Color daySky = Color(0xFF6EC3FF);
  static const Color night = Color(0xFF1A2639);
  static const Color deepNight = Color(0xFF070B14);

  /// Curated spot accents (feed badges + native MapLibre CircleLayer dots).
  static const Color spotGold = Color(0xFFFFC65C);
  static const Color spotViolet = Color(0xFFB388FF);
  static const Color spotNature = Color(0xFF4ADE80);
  static const Color spotNight = Color(0xFF7AA7FF);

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
      tertiary: AppColors.spotViolet,
      surface: AppColors.surface,
      onSurface: AppColors.textPrimary,
      surfaceContainerHighest: AppColors.neutralRaised,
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
      // Light text on a dark card: the default dark-theme snack bar is an
      // inverse (light) surface with dark text, unreadable once tinted dark.
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: Color(0xF5161C27),
        contentTextStyle: TextStyle(
          color: AppColors.textPrimary,
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
        actionTextColor: AppColors.sun,
        behavior: SnackBarBehavior.floating,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xF0101318),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.glassBorder),
        ),
        textStyle: const TextStyle(color: AppColors.textPrimary, fontSize: 12),
      ),
    );
  }
}
