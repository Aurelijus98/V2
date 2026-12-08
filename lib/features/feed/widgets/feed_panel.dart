import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/surface_panel.dart';
import '../../home/aurora_strings.dart';
import '../feed_controller.dart';
import '../place.dart';
import 'feed_filter_bar.dart';
import 'place_card.dart';

/// Floating left side panel for Desktop & Web (`width >= 840`).
class DesktopFeedPanel extends ConsumerWidget {
  const DesktopFeedPanel({super.key, this.onPlaceSelected});

  final ValueChanged<Place>? onPlaceSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final places = ref.watch(filteredPlacesProvider);

    return SurfacePanel(
      backgroundColor: AppColors.panelFill,
      borderRadius: const BorderRadius.all(Radius.circular(22)),
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _FeedHeader(count: places.length),
          ),
          const SizedBox(height: 10),
          const FeedFilterBar(padding: EdgeInsets.symmetric(horizontal: 12)),
          const SizedBox(height: 10),
          Expanded(
            child: _VirtualizedPlacesList(
              places: places,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              onTap: (place) {
                ref.read(feedControllerProvider.notifier).selectPlace(place);
                onPlaceSelected?.call(place);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Mobile-first bottom [DraggableScrollableSheet] (`width < 840`).
///
/// Rests unobtrusively at the bottom edge with a sleek drag handle and slides
/// smoothly up to reveal filters and the virtualized feed list.
class MobileFeedSheet extends ConsumerWidget {
  const MobileFeedSheet({
    super.key,
    required this.controller,
    this.initialSize = 0.11,
    this.minSize = 0.10,
    this.maxSize = 0.70,
  });

  final DraggableScrollableController controller;
  final double initialSize;
  final double minSize;
  final double maxSize;

  void _collapse() {
    if (!controller.isAttached) return;
    controller.animateTo(
      initialSize,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final places = ref.watch(filteredPlacesProvider);
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return DraggableScrollableSheet(
      controller: controller,
      initialChildSize: initialSize,
      minChildSize: minSize,
      maxChildSize: maxSize,
      snap: true,
      snapSizes: <double>[initialSize, 0.42, maxSize],
      builder: (context, scrollController) {
        final sheet = DecoratedBox(
          decoration: const BoxDecoration(
            color: AppColors.sheetFill,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(
              top: BorderSide(color: AppColors.glassBorderStrong, width: 0.9),
              left: BorderSide(color: AppColors.glassBorder, width: 0.8),
              right: BorderSide(color: AppColors.glassBorder, width: 0.8),
            ),
            boxShadow: [
              BoxShadow(
                color: Color(0x99000000),
                blurRadius: 24,
                offset: Offset(0, -6),
              ),
            ],
          ),
          child: CustomScrollView(
            controller: scrollController,
            scrollCacheExtent: const ScrollCacheExtent.pixels(360),
            physics: const ClampingScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 8),
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0x4DFFFFFF),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _FeedHeader(count: places.length),
                    ),
                    const SizedBox(height: 10),
                    const FeedFilterBar(
                      padding: EdgeInsets.symmetric(horizontal: 14),
                    ),
                    const SizedBox(height: 10),
                  ],
                ),
              ),
              if (places.isEmpty)
                const SliverToBoxAdapter(child: _EmptyNightPlaceholder())
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(14, 0, 14, bottomInset + 16),
                  sliver: SliverList.separated(
                    itemCount: places.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final place = places[index];
                      return PlaceCard(
                        place: place,
                        onTap: () {
                          ref
                              .read(feedControllerProvider.notifier)
                              .selectPlace(place);
                          _collapse();
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        );
        return kIsWeb ? PointerInterceptor(child: sheet) : sheet;
      },
    );
  }
}

class _FeedHeader extends StatelessWidget {
  const _FeedHeader({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.explore_rounded, size: 16, color: AppColors.spotGold),
        const SizedBox(width: 7),
        const Text(
          AuroraStrings.discoverTitle,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
            color: AppColors.textPrimary,
          ),
        ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: const Color(0x1FFFFFFF),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text(
            '$count',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

class _VirtualizedPlacesList extends StatelessWidget {
  const _VirtualizedPlacesList({
    required this.places,
    required this.padding,
    required this.onTap,
  });

  final List<Place> places;
  final EdgeInsets padding;
  final ValueChanged<Place> onTap;

  @override
  Widget build(BuildContext context) {
    if (places.isEmpty) return const _EmptyNightPlaceholder();
    return ListView.builder(
      padding: padding,
      scrollCacheExtent: const ScrollCacheExtent.pixels(360),
      itemCount: places.length,
      itemBuilder: (context, index) {
        final place = places[index];
        return Padding(
          padding: EdgeInsets.only(bottom: index == places.length - 1 ? 0 : 8),
          child: PlaceCard(place: place, onTap: () => onTap(place)),
        );
      },
    );
  }
}

class _EmptyNightPlaceholder extends StatelessWidget {
  const _EmptyNightPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.nightlight_round, size: 28, color: AppColors.spotNight),
          SizedBox(height: 10),
          Text(
            AuroraStrings.emptyNightFilter,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
