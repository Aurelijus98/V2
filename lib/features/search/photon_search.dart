import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/geo/geo_point.dart';

/// One Photon (by Komoot) geocoding hit, ready to fly to.
class PhotonResult {
  const PhotonResult({
    required this.name,
    required this.secondary,
    required this.point,
    required this.zoom,
    required this.category,
  });

  /// Primary label (place, street or POI name).
  final String name;

  /// Context line: street, city, state, country — whatever Photon returned.
  final String secondary;

  final GeoPoint point;

  /// A sensible camera zoom for the kind of place this is.
  final double zoom;

  /// Photon `osm_key` (place / highway / amenity / …) for the row icon.
  final String category;
}

/// Free, key-less geocoding against https://photon.komoot.io (OSM data).
abstract final class PhotonSearch {
  static const String endpoint = 'https://photon.komoot.io/api/';

  static Future<List<PhotonResult>> query(
    String text, {
    http.Client? client,
  }) async {
    final q = text.trim();
    if (q.length < 2) return const [];
    final uri = Uri.parse(
      endpoint,
    ).replace(queryParameters: {'q': q, 'limit': '6', 'lang': 'en'});
    final own = client == null;
    final c = client ?? http.Client();
    try {
      final res = await c.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) {
        throw StateError('Photon HTTP ${res.statusCode}');
      }
      return parse(res.body);
    } finally {
      if (own) c.close();
    }
  }

  /// Parses a Photon GeoJSON FeatureCollection (public for tests).
  static List<PhotonResult> parse(String body) {
    final json = jsonDecode(body);
    if (json is! Map<String, Object?>) return const [];
    final features = json['features'];
    if (features is! List) return const [];
    final out = <PhotonResult>[];
    for (final f in features) {
      if (f is! Map<String, Object?>) continue;
      final geom = f['geometry'];
      final props = f['properties'];
      if (geom is! Map<String, Object?> || props is! Map<String, Object?>) {
        continue;
      }
      final coords = geom['coordinates'];
      if (coords is! List || coords.length < 2) continue;
      final lon = (coords[0] as num).toDouble();
      final lat = (coords[1] as num).toDouble();

      String s(String key) => (props[key] as String?)?.trim() ?? '';
      final name = s('name').isNotEmpty
          ? s('name')
          : (s('street').isNotEmpty ? s('street') : s('city'));
      if (name.isEmpty) continue;

      final street = [
        s('street'),
        s('housenumber'),
      ].where((e) => e.isNotEmpty).join(' ');
      final secondary = <String>[
        street,
        s('district'),
        s('city'),
        s('state'),
        s('country'),
      ].where((e) => e.isNotEmpty && e != name).toSet().join(', ');

      out.add(
        PhotonResult(
          name: name,
          secondary: secondary,
          point: GeoPoint(lat, lon),
          zoom: _zoomFor(s('osm_key'), s('osm_value'), s('type')),
          category: s('osm_key'),
        ),
      );
    }
    return out;
  }

  static double _zoomFor(String key, String value, String type) {
    switch (key) {
      case 'place':
        return switch (value) {
          'country' => 5,
          'state' || 'region' => 7,
          'county' => 8,
          'city' => 11,
          'town' => 12,
          'village' || 'hamlet' || 'suburb' || 'neighbourhood' || 'quarter' => 13,
          'island' || 'islet' => 12,
          _ => 14,
        };
      case 'highway':
        return value == 'motorway' || value == 'trunk' ? 12 : 15;
      case 'building':
        return 17;
      case 'amenity' || 'shop' || 'tourism' || 'leisure':
        return 16;
      case 'natural':
        return value == 'water' ? 11 : 13;
      case 'boundary':
        return 9;
    }
    return type == 'house' ? 17 : 14;
  }
}