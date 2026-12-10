import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../../core/geo/geo_point.dart';

/// One geocoding hit (Nominatim / ArcGIS / Photon), ready to fly to.
class PhotonResult {
  const PhotonResult({
    required this.name,
    required this.secondary,
    required this.point,
    required this.zoom,
    required this.category,
  });

  /// Primary label (place, street + house number, or POI name).
  final String name;

  /// Context line: street, district, city, state, country.
  final String secondary;

  final GeoPoint point;

  /// A sensible camera zoom for the kind of place this is.
  final double zoom;

  /// OSM-style category (`place` / `highway` / `building` / `amenity` / …)
  /// used to pick the row icon.
  final String category;
}

/// Fast, keyless worldwide geocoding with automatic multi-provider fallback:
///  1. **Nominatim** (OpenStreetMap GeoJSON, ~180–250 ms, `ACAO: *`, exact
///     house numbers, streets, cities & landmarks).
///  2. **ArcGIS World Geocoder** (`findAddressCandidates`, ~400 ms, strong on
///     partial / fuzzy street addresses).
///  3. **Photon (Komoot)** (OSM GeoJSON fallback).
abstract final class PhotonSearch {
  static const String endpoint = 'https://photon.komoot.io/api/';
  static const String nominatimEndpoint =
      'https://nominatim.openstreetmap.org/search';
  static const String arcGisEndpoint =
      'https://geocode.arcgis.com/arcgis/rest/services/World/GeocodeServer/'
      'findAddressCandidates';

  static Map<String, String> get _nominatimHeaders => kIsWeb
      ? const <String, String>{}
      : const <String, String>{
          'User-Agent': 'VeroMaps/2.0 (https://github.com/Aurelijus98/V2)',
        };

  /// Direct Photon query (kept for unit-test compatibility).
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
      final res = await c.get(uri).timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) {
        throw StateError('Photon HTTP ${res.statusCode}');
      }
      return parse(res.body);
    } finally {
      if (own) c.close();
    }
  }

  /// Generates ordered, deduplicated query candidates so concatenated inputs
  /// without spaces (e.g. `elisadonk161`, `elisadonk161a`, `gedimino9`,
  /// `žalgirio105`, `161elisadonk`, `elisadonk161roosendaal`) resolve cleanly
  /// while preserving highway codes (`A1`, `M25`) and postcodes (`4707EK`).
  static List<String> queryVariants(String raw) {
    final trimmed = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (trimmed.length < 2) return const [];

    // Split street word (3+ Unicode letters) glued to digits (`elisadonk161`
    // -> `elisadonk 161`, `žalgirio105` -> `žalgirio 105`), digits glued to a
    // 3+ letter word (`161elisadonk` -> `161 elisadonk`,
    // `elisadonk161roosendaal` -> `elisadonk 161 roosendaal`), and tight
    // separators (`elisadonk,161` / `elisadonk-161` -> `elisadonk 161`).
    final split = trimmed
        .replaceAllMapped(
          RegExp(r'([\p{L}]{3,})(\d+)', unicode: true),
          (m) => '${m[1]} ${m[2]}',
        )
        .replaceAllMapped(
          RegExp(r'(\d+)([\p{L}]{3,})', unicode: true),
          (m) => '${m[1]} ${m[2]}',
        )
        .replaceAllMapped(
          RegExp(r'([\p{L}]{2,})[.,/-]+(\d+)', unicode: true),
          (m) => '${m[1]} ${m[2]}',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    // Secondary relaxed split for house-number letter suffixes (`161a` ->
    // `161 a`) or postcode / highway splits (`4707EK` -> `4707 EK`).
    final relaxedSplit = split
        .replaceAllMapped(
          RegExp(r'(\d+)([\p{L}]+)', unicode: true),
          (m) => '${m[1]} ${m[2]}',
        )
        .replaceAllMapped(
          RegExp(r'([\p{L}]+)(\d+)', unicode: true),
          (m) => '${m[1]} ${m[2]}',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final out = <String>[];
    void add(String candidate) {
      final c = candidate.trim();
      if (c.length >= 2 &&
          !out.any((e) => e.toLowerCase() == c.toLowerCase())) {
        out.add(c);
      }
    }

    // Put the normalized street+number form FIRST when a 3+ letter word was
    // glued to digits, so the very first Nominatim request hits directly.
    if (split.toLowerCase() != trimmed.toLowerCase()) {
      add(split);
      add(trimmed);
    } else {
      add(trimmed);
    }
    if (relaxedSplit.toLowerCase() != split.toLowerCase()) {
      add(relaxedSplit);
    }

    // Last-resort street-only fallback if a specific house number has no match.
    final strippedHouse = split
        .replaceFirst(
          RegExp(r'(?:^|\s)\d+[\p{L}]?(?:\s|$)', unicode: true),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (strippedHouse.length >= 3 &&
        strippedHouse.toLowerCase() != split.toLowerCase() &&
        RegExp(r'[\p{L}]{3,}', unicode: true).hasMatch(strippedHouse)) {
      add(strippedHouse);
    }

    return out;
  }

  /// Resilient multi-provider search used by the search bar UI.
  ///
  /// Automatically normalizes joined street+number queries (like
  /// `elisadonk161` -> `elisadonk 161`), then tries Nominatim (~200 ms),
  /// ArcGIS World Geocoder (~400 ms), and Photon. Throws only if every
  /// provider errors out.
  static Future<List<PhotonResult>> search(
    String text, {
    http.Client? client,
  }) async {
    final variants = queryVariants(text);
    if (variants.isEmpty) return const [];
    final own = client == null;
    final c = client ?? http.Client();
    Object? lastError;
    var anySuccess = false;

    try {
      for (final q in variants) {
        var variantSuccess = false;

        // 1. Nominatim GeoJSON (fast, accurate on streets & house numbers).
        try {
          final uri = Uri.parse(nominatimEndpoint).replace(
            queryParameters: {
              'q': q,
              'format': 'geojson',
              'addressdetails': '1',
              'limit': '6',
              'accept-language': 'en',
            },
          );
          final res = await c
              .get(uri, headers: _nominatimHeaders)
              .timeout(const Duration(seconds: 4));
          if (res.statusCode == 200) {
            anySuccess = true;
            variantSuccess = true;
            final hits = parse(res.body);
            if (hits.isNotEmpty) return hits;
          } else {
            lastError = StateError('Nominatim HTTP ${res.statusCode}');
          }
        } catch (e) {
          lastError = e;
        }

        // 2. ArcGIS World Geocoder (strong fuzzy matching & street addresses).
        try {
          final uri = Uri.parse(arcGisEndpoint).replace(
            queryParameters: {
              'SingleLine': q,
              'maxLocations': '6',
              'outFields':
                  'PlaceName,Place_addr,Type,City,Region,CntryName,Addr_type',
              'f': 'pjson',
            },
          );
          final res = await c.get(uri).timeout(const Duration(seconds: 4));
          if (res.statusCode == 200) {
            anySuccess = true;
            variantSuccess = true;
            final hits = parseArcGis(res.body);
            if (hits.isNotEmpty) return hits;
          } else {
            lastError = StateError('ArcGIS HTTP ${res.statusCode}');
          }
        } catch (e) {
          lastError = e;
        }

        // 3. Photon (Komoot) fallback.
        try {
          final hits = await query(q, client: c);
          anySuccess = true;
          variantSuccess = true;
          if (hits.isNotEmpty) return hits;
        } catch (e) {
          lastError = e;
        }

        // If every provider errored (e.g. offline), fail fast instead of
        // repeating failed requests for fallback variants.
        if (!variantSuccess && lastError != null) {
          throw lastError;
        }
      }

      if (!anySuccess && lastError != null) {
        throw lastError;
      }
      return const [];
    } finally {
      if (own) c.close();
    }
  }

  /// Parses either a Photon or Nominatim GeoJSON FeatureCollection.
  static List<PhotonResult> parse(String body) {
    final json = jsonDecode(body);
    if (json is! Map<String, Object?>) return const [];
    final features = json['features'];
    if (features is! List) return const [];
    final out = <PhotonResult>[];
    final seen = <String>{};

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

      final rawAddr = props['address'];
      final addr = rawAddr is Map<String, Object?> ? rawAddr : null;

      String p(String key) => (props[key] as String?)?.trim() ?? '';
      String a(String key) => (addr?[key] as String?)?.trim() ?? '';
      String firstNonEmpty(List<String> values) =>
          values.firstWhere((v) => v.isNotEmpty, orElse: () => '');

      final streetPart = firstNonEmpty([
        p('street'),
        a('road'),
        a('pedestrian'),
        a('footway'),
        a('residential'),
      ]);
      final houseNum = firstNonEmpty([p('housenumber'), a('house_number')]);
      final streetLine = [
        streetPart,
        houseNum,
      ].where((e) => e.isNotEmpty).join(' ');

      final district = firstNonEmpty([
        p('district'),
        a('suburb'),
        a('quarter'),
        a('neighbourhood'),
      ]);
      final city = firstNonEmpty([
        p('city'),
        a('city'),
        a('town'),
        a('village'),
        a('municipality'),
        a('hamlet'),
      ]);
      final state = firstNonEmpty([p('state'), a('state')]);
      final country = firstNonEmpty([p('country'), a('country')]);

      final displayFirst = p('display_name').split(',').first.trim();
      final name = firstNonEmpty([
        p('name'),
        streetLine,
        city,
        state,
        country,
        displayFirst,
      ]);
      if (name.isEmpty) continue;

      final secondary = <String>{
        if (streetLine.isNotEmpty && streetLine != name) streetLine,
        if (district.isNotEmpty && district != name && district != city)
          district,
        if (city.isNotEmpty && city != name) city,
        if (state.isNotEmpty && state != name && state != city) state,
        if (country.isNotEmpty && country != name) country,
      }.join(', ');

      final osmKey = firstNonEmpty([p('osm_key'), p('category')]);
      final osmValue = firstNonEmpty([p('osm_value'), p('type')]);
      final addrType = p('addresstype');
      final effectiveType = addrType.isNotEmpty ? addrType : p('type');

      final dedupKey =
          '${name.toLowerCase()}|${(lat * 1000).round()}|${(lon * 1000).round()}';
      if (!seen.add(dedupKey)) continue;

      out.add(
        PhotonResult(
          name: name,
          secondary: secondary,
          point: GeoPoint(lat, lon),
          zoom: _zoomFor(
            osmKey,
            osmValue,
            effectiveType,
            hasHouse: houseNum.isNotEmpty,
          ),
          category: _normalizeCategory(
            osmKey,
            osmValue,
            effectiveType,
            hasHouse: houseNum.isNotEmpty,
          ),
        ),
      );
    }
    return out;
  }

  /// Parses an ArcGIS World Geocoder `findAddressCandidates` JSON response.
  static List<PhotonResult> parseArcGis(String body) {
    final json = jsonDecode(body);
    if (json is! Map<String, Object?>) return const [];
    final candidates = json['candidates'];
    if (candidates is! List) return const [];
    final out = <PhotonResult>[];
    final seen = <String>{};

    for (final item in candidates) {
      if (item is! Map<String, Object?>) continue;
      final loc = item['location'];
      if (loc is! Map<String, Object?>) continue;
      final lon = (loc['x'] as num?)?.toDouble();
      final lat = (loc['y'] as num?)?.toDouble();
      if (lon == null || lat == null) continue;

      final attrs = item['attributes'] is Map<String, Object?>
          ? item['attributes']! as Map<String, Object?>
          : const <String, Object?>{};
      String attr(String key) => (attrs[key] as String?)?.trim() ?? '';

      final fullAddress = (item['address'] as String?)?.trim() ?? '';
      final placeName = attr('PlaceName');
      final placeAddr = attr('Place_addr');
      final parts = fullAddress
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();

      final name = placeName.isNotEmpty
          ? placeName
          : (parts.isNotEmpty ? parts.first : fullAddress);
      if (name.isEmpty) continue;

      final secondaryParts = <String>[
        if (placeAddr.isNotEmpty && placeAddr != name)
          placeAddr
        else if (parts.length > 1)
          ...parts.skip(1),
        if (attr('City').isNotEmpty &&
            attr('City') != name &&
            !placeAddr.contains(attr('City')) &&
            !parts.skip(1).contains(attr('City')))
          attr('City'),
        if (attr('CntryName').isNotEmpty &&
            attr('CntryName') != name &&
            !placeAddr.contains(attr('CntryName')) &&
            !parts.skip(1).contains(attr('CntryName')))
          attr('CntryName'),
      ];
      final secondary = secondaryParts.toSet().join(', ');

      final addrType = attr('Addr_type');
      final isHouse = addrType == 'PointAddress' ||
          addrType == 'Subaddress' ||
          addrType == 'StreetAddress';
      final isStreet = addrType == 'StreetName' || addrType == 'StreetInt';
      final isLocality = addrType == 'Locality' || addrType == 'Subadmin';
      final zoom = isHouse
          ? 17.0
          : isStreet
          ? 15.0
          : isLocality
          ? 11.5
          : addrType == 'Admin'
          ? 7.0
          : 15.5;
      final category = isHouse
          ? 'building'
          : isStreet
          ? 'highway'
          : isLocality
          ? 'place'
          : 'amenity';

      final dedupKey =
          '${name.toLowerCase()}|${(lat * 1000).round()}|${(lon * 1000).round()}';
      if (!seen.add(dedupKey)) continue;

      out.add(
        PhotonResult(
          name: name,
          secondary: secondary,
          point: GeoPoint(lat, lon),
          zoom: zoom,
          category: category,
        ),
      );
    }
    return out;
  }

  static String _normalizeCategory(
    String key,
    String value,
    String type, {
    required bool hasHouse,
  }) {
    if ((key.isEmpty || key == 'place') &&
        (hasHouse || value == 'house' || type == 'house')) {
      return 'building';
    }
    if (key == 'boundary' &&
        (type == 'city' ||
            type == 'town' ||
            type == 'village' ||
            type == 'municipality')) {
      return 'place';
    }
    if (key == 'man_made' || key == 'historic') return 'tourism';
    return key;
  }

  static double _zoomFor(
    String key,
    String value,
    String type, {
    bool hasHouse = false,
  }) {
    if (key == 'place' || (key == 'boundary' && type.isNotEmpty)) {
      final placeKind = key == 'place' ? value : type;
      switch (placeKind) {
        case 'country':
          return 5;
        case 'state' || 'region':
          return 7;
        case 'county':
          return 8;
        case 'city' || 'municipality':
          return 11;
        case 'town':
          return 12;
        case 'village' || 'hamlet' || 'suburb' || 'neighbourhood' || 'quarter':
          return 13;
        case 'island' || 'islet':
          return 12;
        case 'house':
          return 17;
      }
      if (key == 'place') return hasHouse ? 17 : 14;
    }
    switch (key) {
      case 'highway':
        return value == 'motorway' || value == 'trunk' ? 12 : 15;
      case 'building':
        return 17;
      case 'amenity' || 'shop' || 'tourism' || 'leisure' || 'man_made' || 'historic':
        return 16;
      case 'natural':
        return value == 'water' ? 11 : 13;
      case 'boundary':
        return 9;
    }
    return (hasHouse || type == 'house') ? 17 : 14;
  }
}
