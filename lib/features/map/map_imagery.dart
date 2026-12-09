import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'aurora_map_style.dart';

export 'aurora_map_style.dart' show MapImagery;

/// The ground the globe and the street map draw: always the stylized 3D Map
/// (seamless dark/solar vector globe from orbit down to 3D buildings).
final mapImageryProvider = NotifierProvider<MapImageryController, MapImagery>(
  MapImageryController.new,
);

class MapImageryController extends Notifier<MapImagery> {
  @override
  MapImagery build() => MapImagery.vector;

  void select(MapImagery imagery) => state = MapImagery.vector;

  void toggle() => state = MapImagery.vector;
}
