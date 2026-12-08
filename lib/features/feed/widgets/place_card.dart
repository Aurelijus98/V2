import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/time_format.dart';
import '../../../core/sun_calculator.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/timezone_service.dart';
import '../../home/aurora_strings.dart';
import '../../timeline/timeline_controller.dart';
import '../feed_controller.dart';
import '../place.dart';

const List<FontFeature> _tabular = <FontFeature>[FontFeature.tabularFigures()];

/// Builds a place thumbnail; defaults to [CachedNetworkImage] with
/// `memCacheWidth: 160` and can be overridden in headless widget tests.
typedef PlaceThumbnailBuilder = Widget Function(
  Place place,
  Color accent,
  Widget fallback,
);

final placeThumbnailBuilderProvider = Provider<PlaceThumbnailBuilder>(
  (ref) => (place, accent, fallback) => CachedNetworkImage(
    imageUrl: place.thumbnailUrl,
    memCacheWidth: 160,
    fit: BoxFit.cover,
    filterQuality: FilterQuality.low,
    fadeInDuration: const Duration(milliseconds: 180),
    errorListener: (_) {},
    placeholder: (_, _) => fallback,
    errorWidget: (_, _, _) => fallback,
  ),
);

/// Virtualized feed row wrapped in a [RepaintBoundary] with cached WebP
/// thumbnail (`memCacheWidth: 160`), Gold/Violet tier badge, and
/// minute-throttled local clock.
class PlaceCard extends ConsumerWidget {
  const PlaceCard({
    super.key,
    required this.place,
    required this.onTap,
  });

  final Place place;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(
      feedControllerProvider.select((s) => s.selectedPlaceId == place.id),
    );
    final accent = place.isPopular ? AppColors.spotGold : AppColors.spotViolet;
    final badgeLabel = place.isPopular
        ? AuroraStrings.badgePopular
        : AuroraStrings.badgeSecret;

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected
              ? Color.alphaBlend(
                  accent.withValues(alpha: 0.14),
                  const Color(0xE6141821),
                )
              : const Color(0xCC11141B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: 0.7)
                : const Color(0x1EFFFFFF),
            width: selected ? 1.1 : 0.8,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            child: Padding(
              padding: const EdgeInsets.all(9),
              child: Row(
                children: [
                  _PlaceThumbnail(place: place, accent: accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                place.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            _TierBadge(label: badgeLabel, color: accent),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${place.country} · ${place.subtitle}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _MinuteThrottledClock(place: place),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaceThumbnail extends ConsumerWidget {
  const _PlaceThumbnail({required this.place, required this.accent});

  final Place place;
  final Color accent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: 0.28),
            const Color(0xFF141923),
          ],
        ),
      ),
      child: Center(
        child: Icon(
          place.isNature ? Icons.terrain_rounded : Icons.location_city_rounded,
          size: 20,
          color: accent,
        ),
      ),
    );

    final builder = ref.read(placeThumbnailBuilderProvider);
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox.square(
        dimension: 50,
        child: builder(place, accent, fallback),
      ),
    );
  }
}

class _TierBadge extends StatelessWidget {
  const _TierBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.45), width: 0.7),
      ),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: 9.5,
          height: 1.1,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          color: color,
        ),
      ),
    );
  }
}

/// Watches ONLY `minuteEpoch` from [timelineControllerProvider] so card clocks
/// never rebuild on seconds or sub-minute scrubber drags.
class _MinuteThrottledClock extends ConsumerWidget {
  const _MinuteThrottledClock({required this.place});

  final Place place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final minuteEpoch = ref.watch(
      timelineControllerProvider.select((s) => s.minuteEpoch),
    );
    final instant = DateTime.fromMillisecondsSinceEpoch(
      minuteEpoch * 60000,
      isUtc: true,
    );
    final zone = TimezoneService.instance.resolve(
      place.target.latitude,
      place.target.longitude,
    );
    final local = zone.localTime(instant);
    final elevation = SunCalculator.position(
      latitude: place.target.latitude,
      longitude: place.target.longitude,
      dateTime: instant,
    ).elevation;
    final isNight = elevation < 0;
    final isGolden = elevation >= 0 && elevation < 12;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          TimeFormat.hm(local),
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            fontFeatures: _tabular,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 3),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isNight
                  ? Icons.nightlight_round
                  : isGolden
                  ? Icons.wb_twilight_rounded
                  : Icons.wb_sunny_rounded,
              size: 11,
              color: isNight
                  ? AppColors.spotNight
                  : isGolden
                  ? AppColors.golden
                  : AppColors.sun,
            ),
            const SizedBox(width: 3),
            Text(
              zone.shortLabel(instant),
              style: const TextStyle(
                fontSize: 9.5,
                fontFeatures: _tabular,
                color: AppColors.textTertiary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
