import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/glass_controls.dart';
import '../../home/aurora_strings.dart';

/// Compact `i` attribution trigger button that never overlaps the bottom
/// timeline bar. Tapping opens a clean dark dialog listing all data credits.
class AttributionButton extends StatelessWidget {
  const AttributionButton({super.key});

  @override
  Widget build(BuildContext context) {
    return GlassCircleButton(
      icon: LucideIcons.info,
      tooltip: AuroraStrings.attributionTooltip,
      size: 34,
      iconSize: 17,
      onTap: () => showAttributionDialog(context),
    );
  }

  static Future<void> showAttributionDialog(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xF50C0F16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AppColors.glassBorderStrong),
        ),
        title: const Row(
          children: [
            Icon(LucideIcons.globe, size: 20, color: AppColors.sun),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                AuroraStrings.attributionTitle,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '3D Space Globe',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppColors.spotGold,
              ),
            ),
            SizedBox(height: 4),
            Text(
              AuroraStrings.spaceAttribution,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: AppColors.textSecondary,
              ),
            ),
            SizedBox(height: 12),
            Text(
              '3D Cities & Map',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppColors.spotViolet,
              ),
            ),
            SizedBox(height: 4),
            Text(
              AuroraStrings.mapAttribution,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text(
              AuroraStrings.close,
              style: TextStyle(color: AppColors.sun),
            ),
          ),
        ],
      ),
    );
  }
}
