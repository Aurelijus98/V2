import 'package:aurora_globe/features/search/photon_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const body = '''
{
  "type": "FeatureCollection",
  "features": [
    {
      "type": "Feature",
      "geometry": {"type": "Point", "coordinates": [25.2797, 54.6872]},
      "properties": {
        "name": "Vilnius",
        "city": "Vilnius",
        "state": "Vilniaus apskritis",
        "country": "Lithuania",
        "osm_key": "place",
        "osm_value": "city",
        "type": "city"
      }
    },
    {
      "type": "Feature",
      "geometry": {"type": "Point", "coordinates": [25.28, 54.69]},
      "properties": {
        "name": "Gedimino prospektas",
        "street": "Gedimino prospektas",
        "city": "Vilnius",
        "country": "Lithuania",
        "osm_key": "highway",
        "osm_value": "primary",
        "type": "street"
      }
    },
    {
      "type": "Feature",
      "geometry": {"type": "Point", "coordinates": [2.2945, 48.8584]},
      "properties": {
        "name": "Eiffel Tower",
        "city": "Paris",
        "country": "France",
        "osm_key": "tourism",
        "osm_value": "attraction",
        "type": "house"
      }
    }
  ]
}
''';

  test('parses Photon GeoJSON into fly-to results', () {
    final results = PhotonSearch.parse(body);
    expect(results, hasLength(3));

    final vilnius = results[0];
    expect(vilnius.name, 'Vilnius');
    expect(vilnius.point.latitude, closeTo(54.6872, 1e-9));
    expect(vilnius.point.longitude, closeTo(25.2797, 1e-9));
    expect(vilnius.zoom, 11);
    expect(vilnius.secondary, contains('Lithuania'));
    expect(vilnius.secondary, isNot(contains('Vilnius')));

    expect(results[1].zoom, 15); // highway
    expect(results[2].zoom, 16); // tourism POI
    expect(results[2].category, 'tourism');
  });

  test('short queries never hit the network', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response(body, 200);
    });
    expect(await PhotonSearch.query('a', client: client), isEmpty);
    expect(await PhotonSearch.query('  ', client: client), isEmpty);
    expect(calls, 0);

    final results = await PhotonSearch.query('Vilnius', client: client);
    expect(calls, 1);
    expect(results, hasLength(3));
  });

  test('HTTP errors surface as exceptions', () async {
    final client = MockClient((_) async => http.Response('nope', 503));
    expect(
      () => PhotonSearch.query('Vilnius', client: client),
      throwsA(isA<StateError>()),
    );
  });

  test('parses Nominatim street+house GeoJSON cleanly', () {
    const nominatim = '''
{
  "type": "FeatureCollection",
  "features": [
    {
      "type": "Feature",
      "geometry": {"type": "Point", "coordinates": [4.477038, 51.5193887]},
      "properties": {
        "category": "place",
        "type": "house",
        "addresstype": "place",
        "name": "",
        "display_name": "161, Elisadonk, Roosendaal, Netherlands",
        "address": {
          "house_number": "161",
          "road": "Elisadonk",
          "town": "Roosendaal",
          "state": "North Brabant",
          "country": "Netherlands"
        }
      }
    }
  ]
}
''';
    final results = PhotonSearch.parse(nominatim);
    expect(results, hasLength(1));
    expect(results.first.name, 'Elisadonk 161');
    expect(results.first.secondary, 'Roosendaal, North Brabant, Netherlands');
    expect(results.first.zoom, 17);
    expect(results.first.category, 'building');
  });

  test('search falls back to ArcGIS when Nominatim fails', () async {
    const arcGis = '''
{
  "candidates": [
    {
      "address": "Elisadonk 161, 4707 EK Roosendaal",
      "location": {"x": 4.477037, "y": 51.519388},
      "attributes": {
        "PlaceName": "",
        "Place_addr": "Elisadonk 161, 4707 EK Roosendaal",
        "City": "Roosendaal",
        "CntryName": "Netherlands",
        "Addr_type": "PointAddress"
      }
    }
  ]
}
''';
    final client = MockClient((req) async {
      if (req.url.host.contains('nominatim')) {
        return http.Response('rate limited', 429);
      }
      if (req.url.host.contains('arcgis')) {
        return http.Response(arcGis, 200);
      }
      return http.Response('unexpected', 500);
    });
    final results = await PhotonSearch.search('elisadonk 161', client: client);
    expect(results, hasLength(1));
    expect(results.first.name, 'Elisadonk 161');
    expect(results.first.zoom, 17);
  });
}