import 'package:aurora_globe/core/theme/app_theme.dart';
import 'package:aurora_globe/core/ui/glass_controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Neutral grey of a colour: no channel leans more than 2 steps (no blue tint).
bool _neutral(Color c) {
  final r = (c.r * 255).round(),
      g = (c.g * 255).round(),
      b = (c.b * 255).round();
  return (r - b).abs() <= 2 && (g - b).abs() <= 2 && (r - g).abs() <= 2;
}

void main() {
  test('the surface colour is the owner\'s #181817 everywhere', () {
    const hex = Color(0xFF181817);
    expect(AppColors.neutral, hex);
    for (final c in [
      AppColors.surface,
      AppColors.panelFill,
      AppColors.hudFill,
      AppColors.pillFill,
      AppColors.sheetFill,
      AppColors.glassFillBottom,
      GlassSurface.fill,
    ]) {
      expect(c, hex);
    }
  });

  test('derived shades are neutral grey, not blue', () {
    for (final c in [
      AppColors.neutral,
      AppColors.neutralRaised,
      AppColors.neutralField,
      AppColors.pillActiveFill,
    ]) {
      expect(_neutral(c), isTrue, reason: '$c');
    }
  });
}
