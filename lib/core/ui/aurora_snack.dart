import 'dart:math' as math;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Short messages over the map: light text on an opaque dark card (readable
/// over the dark night map and the light day map alike), floating just
/// above the bottom controls (the LIVE chip and the timeline) so nothing
/// overlaps them.
abstract final class AuroraSnack {
  /// Distance from the bottom of the screen to just above the bottom HUD,
  /// published by the home screen as the timeline grows or shrinks.
  static final ValueNotifier<double> bottomClearance = ValueNotifier<double>(
    72,
  );

  static const double maxWidth = 360;
  static const double sideClearance = 64;
  static const Color fill = AppColors.neutralRaised;
  static const Color text = Color(0xFFF5F7FA);

  static SnackBar build(
    BuildContext context,
    String message, {
    IconData icon = LucideIcons.info,
  }) {
    final width = MediaQuery.sizeOf(context).width;
    // Clear of the round buttons on the right (and centred): 14 px margin
    // + 42 px button + a gap.
    final side = math.max(sideClearance, (width - maxWidth) / 2);
    return SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: fill,
      elevation: 6,
      margin: EdgeInsets.fromLTRB(side, 0, side, bottomClearance.value),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.glassBorderStrong),
      ),
      duration: const Duration(milliseconds: 3200),
      content: Row(
        children: [
          Icon(icon, size: 20, color: AppColors.sun),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: text,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static void show(
    BuildContext context,
    String message, {
    IconData icon = LucideIcons.info,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(build(context, message, icon: icon));
  }
}
