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
}