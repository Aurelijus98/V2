import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/surface_panel.dart';
import '../../home/aurora_strings.dart';
import '../feed_controller.dart';

/// Horizontal row of feed filters: `Visos`, `Populiarios`, `Slaptos`,
/// `Gamtos`, `Naktis`.
class FeedFilterBar extends ConsumerWidget {
  const FeedFilterBar({
    super.key,
    this.padding = const EdgeInsets.symmetric(horizontal: 12),
  });

  final EdgeInsets padding;

  static const List<({FeedFilter filter, String label, Color accent, IconData icon})>
  _items = [
    (
      filter: FeedFilter.all,
      label: AuroraStrings.filterAll,
      accent: AppColors.textPrimary,
      icon: Icons.public_rounded,
    ),
    (
      filter: FeedFilter.popular,
      label: AuroraStrings.filterPopular,
      accent: AppColors.spotGold,
      icon: Icons.star_rounded,
    ),
    (
      filter: FeedFilter.secret,
      label: AuroraStrings.filterSecret,
      accent: AppColors.spotViolet,
      icon: Icons.auto_awesome_rounded,
    ),
    (
      filter: FeedFilter.nature,
      label: AuroraStrings.filterNature,
      accent: AppColors.spotNature,
      icon: Icons.terrain_rounded,
    ),
    (
      filter: FeedFilter.night,
      label: AuroraStrings.filterNight,
      accent: AppColors.spotNight,
      icon: Icons.nightlight_round,
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(
      feedControllerProvider.select((s) => s.activeFilter),
    );

    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: padding,
        itemCount: _items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final item = _items[index];
          final selected = active == item.filter;
          return SurfacePill(
            highlighted: selected,
            accentColor: item.accent,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            onTap: () {
              HapticFeedback.selectionClick();
              ref.read(feedControllerProvider.notifier).setFilter(item.filter);
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  item.icon,
                  size: 13.5,
                  color: selected ? item.accent : AppColors.textTertiary,
                ),
                const SizedBox(width: 5),
                Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected
                        ? AppColors.textPrimary
                        : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
