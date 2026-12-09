import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'aurora_map_style.dart';

export 'aurora_map_style.dart' show MapImagery;

/// The ground the globe and the street map draw: the stylized vector map
/// by default, the satellite photo on request (nothing of it loads before).
final mapImageryProvider = NotifierProvider<MapImageryController, MapImagery>(
  MapImageryController.new,
);

class MapImageryController extends Notifier<MapImagery> {
  @override
  MapImagery build() => MapImagery.vector;

  void select(MapImagery imagery) => state = imagery;

  void toggle() => state = state == MapImagery.vector
      ? MapImagery.satellite
      : MapImagery.vector;
}
