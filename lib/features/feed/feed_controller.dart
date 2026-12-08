import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/sun_calculator.dart';
import '../timeline/timeline_controller.dart';
import 'place.dart';
import 'places_catalog.dart';

/// Feed filter tabs. `night` dynamically checks sun altitude at each place for
/// the current timeline instant.
enum FeedFilter {
  all,
  popular,
  secret,
  nature,
  night,
}

@immutable
class FeedState {
  const FeedState({
    this.activeFilter = FeedFilter.all,
    this.selectedPlaceId,
  });

  final FeedFilter activeFilter;
  final String? selectedPlaceId;

  FeedState copyWith({
    FeedFilter? activeFilter,
    String? selectedPlaceId,
    bool clearSelection = false,
  }) {
    return FeedState(
      activeFilter: activeFilter ?? this.activeFilter,
      selectedPlaceId: clearSelection
          ? null
          : (selectedPlaceId ?? this.selectedPlaceId),
    );
  }
}

final feedControllerProvider = NotifierProvider<FeedController, FeedState>(
  FeedController.new,
);

class FeedController extends Notifier<FeedState> {
  @override
  FeedState build() => const FeedState();

  void setFilter(FeedFilter filter) {
    if (state.activeFilter == filter) return;
    state = state.copyWith(activeFilter: filter);
  }

  void selectPlace(Place place) {
    state = state.copyWith(selectedPlaceId: place.id);
    ref.read(timelineControllerProvider.notifier).flyToPlace(place);
  }

  void selectPlaceById(String id) {
    final place = PlacesCatalog.byId(id);
    if (place != null) selectPlace(place);
  }
}

/// Filtered places list. Watches `minuteEpoch` ONLY when `FeedFilter.night` is
/// active so daytime scrubbing never triggers unnecessary list rebuilds.
final filteredPlacesProvider = Provider<List<Place>>((ref) {
  final filter = ref.watch(
    feedControllerProvider.select((s) => s.activeFilter),
  );
  return switch (filter) {
    FeedFilter.all => PlacesCatalog.all,
    FeedFilter.popular => PlacesCatalog.all
        .where((p) => p.tier == PlaceTier.popular)
        .toList(growable: false),
    FeedFilter.secret => PlacesCatalog.all
        .where((p) => p.tier == PlaceTier.secret)
        .toList(growable: false),
    FeedFilter.nature => PlacesCatalog.all
        .where((p) => p.isNature)
        .toList(growable: false),
    FeedFilter.night => () {
      final minuteEpoch = ref.watch(
        timelineControllerProvider.select((s) => s.minuteEpoch),
      );
      final instant = DateTime.fromMillisecondsSinceEpoch(
        minuteEpoch * 60000,
        isUtc: true,
      );
      return PlacesCatalog.all
          .where(
            (p) =>
                SunCalculator.position(
                  latitude: p.target.latitude,
                  longitude: p.target.longitude,
                  dateTime: instant,
                ).elevation <
                0,
          )
          .toList(growable: false);
    }(),
  };
});
