import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart'
    show MapboxOptions;

/// Hands the access token to the Mapbox SDK. Returns whether the globe can be
/// shown (false: the app explains how to provide a token).
Future<bool> bootstrapPlatform({required String mapboxAccessToken}) async {
  if (mapboxAccessToken.isEmpty) return false;
  MapboxOptions.setAccessToken(mapboxAccessToken);
  return true;
}
