// Vietovių paieška: Photon (OpenStreetMap duomenys, komoot). Vėliau, kai augsim, – savas Photon arba Pelias (žr. docs/ROADMAP.md).
import 'dart:convert';

import 'package:http/http.dart' as http;

const photonUrl = String.fromEnvironment('PHOTON_URL', defaultValue: 'https://photon.komoot.io');

class Place {
  final String name, detail, kind;
  final double lat, lon;
  final List<double>? bbox; // [vakarai, pietūs, rytai, šiaurė]
  const Place({required this.name, required this.detail, required this.kind, required this.lat, required this.lon, this.bbox});

  /// Kiek priartinti, jei nėra ribų
  double get zoom => switch (kind) {
        'country' => 5,
        'state' || 'county' => 8,
        'city' || 'district' => 11.5,
        'locality' || 'suburb' => 13.5,
        'street' => 15.5,
        _ => 16.5,
      };

  String get icon => switch (kind) {
        'country' => '🏳️',
        'state' || 'county' => '🗺',
        'city' || 'district' || 'locality' || 'suburb' => '🏙',
        'street' => '🛣',
        'house' => '🏠',
        _ => '📍',
      };
}

Future<List<Place>> searchPlaces(String q, {double? lat, double? lon, int limit = 7}) async {
  final u = Uri.parse('$photonUrl/api/').replace(queryParameters: {
    'q': q, 'limit': '$limit',
    if (lat != null && lon != null) ...{'lat': lat.toStringAsFixed(3), 'lon': lon.toStringAsFixed(3)},
  });
  final r = await http.get(u).timeout(const Duration(seconds: 10));
  if (r.statusCode != 200) throw Exception('Place search unavailable (${r.statusCode})');
  final out = <Place>[];
  for (final f in ((jsonDecode(utf8.decode(r.bodyBytes)) as Map)['features'] as List? ?? const [])) {
    final p = (f['properties'] as Map?) ?? {};
    final c = (f['geometry']?['coordinates'] as List?) ?? const [];
    if (c.length < 2) continue;
    final name = '${p['name'] ?? [p['street'], p['housenumber']].whereType<String>().join(' ')}'.trim();
    if (name.isEmpty) continue;
    final detail = [p['city'], p['state'], p['country']].whereType<String>().where((x) => x != name).toSet().join(', ');
    final e = p['extent'] as List?; // Photon: [minLon, maxLat, maxLon, minLat]
    out.add(Place(
      name: name, detail: detail, kind: '${p['type'] ?? p['osm_value'] ?? ''}',
      lon: (c[0] as num).toDouble(), lat: (c[1] as num).toDouble(),
      bbox: e != null && e.length == 4 ? [(e[0] as num).toDouble(), (e[3] as num).toDouble(), (e[2] as num).toDouble(), (e[1] as num).toDouble()] : null,
    ));
  }
  return out;
}

/// Vietovės pavadinimas pagal koordinates (orų skydelio antraštei)
Future<String> reversePlace(double lat, double lon) async {
  try {
    final u = Uri.parse('$photonUrl/reverse').replace(queryParameters: {'lat': lat.toStringAsFixed(4), 'lon': lon.toStringAsFixed(4)});
    final r = await http.get(u).timeout(const Duration(seconds: 6));
    final f = ((jsonDecode(utf8.decode(r.bodyBytes)) as Map)['features'] as List?)?.firstOrNull;
    final p = (f?['properties'] as Map?) ?? {};
    return '${p['city'] ?? p['town'] ?? p['village'] ?? p['name'] ?? p['state'] ?? p['country'] ?? ''}';
  } catch (_) {
    return '';
  }
}
