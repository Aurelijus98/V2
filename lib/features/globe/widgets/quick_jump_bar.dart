import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/glass_panel.dart';
import '../globe_controller.dart';
import '../globe_destinations.dart';
import '../globe_strings.dart';

/// Horizontal row of cinematic `flyTo` shortcuts (zoom 15.8, pitch 62°).
class QuickJumpBar extends ConsumerWidget {
  const QuickJumpBar({
    super.key,
    this.destinations = GlobeDestinations.quickJumps,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
  });

  final List<GlobeDestination> destinations;
  final EdgeInsets padding;

  static const Map<String, IconData> _icons = <String, IconData>{
    'nyc-manhattan': Icons.location_city_rounded,
    'tokyo-shinjuku': Icons.apartment_rounded,
    'vilnius-snipiskes': Icons.domain_rounded,
    'dubai-burj-khalifa': Icons.business_rounded,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Semantics(
      label: GlobeStrings.quickJumps,
      container: true,
      child: SizedBox(
        height: 50,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: padding,
          clipBehavior: Clip.none,
          itemCount: destinations.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final destination = destinations[index];
            return GlassPill(
              semanticLabel: '${destination.city}, ${destination.district}',
              padding: const EdgeInsets.fromLTRB(12, 7, 16, 7),
              onTap: () {
                HapticFeedback.mediumImpact();
                ref.read(globeControllerProvider.notifier).flyTo(destination);
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _icons[destination.id] ?? Icons.near_me_rounded,
                    size: 18,
                    color: AppColors.sun,
                  ),
                  const SizedBox(width: 9),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        destination.city,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.1,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        destination.district,
                        style: const TextStyle(
                          fontSize: 10.5,
                          height: 1.2,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
