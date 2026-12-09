import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'aurora_map_style.dart';

export 'aurora_map_style.dart' show MapImagery;

/// The ground the globe and the street map draw: the satellite photo by
/// default (seamless from orbit to the street, with 3D terrain, buildings
/// and a hybrid labels overlay); the stylized vector map is one tap away.
final mapImageryProvider = NotifierProvider<MapImageryController, MapImagery>(
  MapImageryController.new,
);

class MapImageryController extends Notifier<MapImagery> {
  @override
  MapImagery build() => MapImagery.satellite;

  void select(MapImagery imagery) => state = imagery;

  void toggle() => state = state == MapImagery.vector
      ? MapImagery.satellite
      : MapImagery.vector;
}
