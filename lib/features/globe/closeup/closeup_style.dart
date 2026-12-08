import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import '../../../core/sun_calculator.dart';
import '../lighting/night_overlay.dart';
import '../lighting/scene_lighting.dart';

/// MapLibre GL style of the close-up view, built only from free sources:
///
///  * Esri World Imagery — satellite photo (attribution required).
///  * Mapterhorn — terrain elevation (terrarium tiles).
///  * Overture Maps — 3D buildings and building parts (heights, floors),
///    read straight from the release's PMTiles archive (no key, no server).
///  * OpenFreeMap — OpenStreetMap vector tiles: streets glowing at night.
///  * NASA GIBS VIIRS Black Marble — city lights from orbit.
///
/// Lighting follows the same [SceneLighting] the space view uses, so the
/// handover between the two keeps the sun, twilight and night consistent.
abstract final class CloseupStyle {
  static const String satellite = 'satellite';
  static const String cityLights = 'city-lights';
  static const String nightStreets = 'night-streets';
  static const String overture = 'overture-buildings';

  /// Day and night extrusion layers, for whole buildings and their parts.
  static const List<String> dayBuildings = <String>[
    'buildings',
    'building-parts',
  ];
  static const List<String> nightBuildingLayers = <String>[
    'buildings-night',
    'building-parts-night',
  ];

  /// Overture release used when the release catalogue cannot be read.
  static const String fallbackOvertureRelease = '2026-11-18.0';

  /// Lists every Overture release; `latest` names the newest.
  static const String overtureCatalog =
      'https://stac.overturemaps.org/catalog.json';

  static String overtureBuildings(String release) =>
      'pmtiles://https://tiles.overturemaps.org/$release/buildings.pmtiles';
  static const String windowPattern = 'aurora-windows';
  static const String nightSource = 'night-overlay';
  static const String demSource = 'terrain';

  static const double terrainExaggeration = 1.25;

  /// Full style document for `new maplibregl.Map({style})`.
  static Map<String, Object?> document(
    SceneLighting lighting,
    SubsolarPoint subsolar, {
    String overtureRelease = fallbackOvertureRelease,
  }) => <String, Object?>{
    'version': 8,
    'projection': <String, Object?>{'type': 'globe'},
    'sources': <String, Object?>{
      satellite: <String, Object?>{
        'type': 'raster',
        'tiles': <String>[
          'https://server.arcgisonline.com/ArcGIS/rest/services/'
              // blankTile=false: 404 instead of a grey "Map data not yet
              // available" tile, so MapLibre keeps the sharpest parent.
              'World_Imagery/MapServer/tile/{z}/{y}/{x}?blankTile=false',
        ],
        'tileSize': 256,
        'maxzoom': 19,
      },
      cityLights: <String, Object?>{
        'type': 'raster',
        'tiles': <String>[
          'https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/'
              'VIIRS_Black_Marble/default/2016-01-01/'
              'GoogleMapsCompatible_Level8/{z}/{y}/{x}.png',
        ],
        'tileSize': 256,
        'maxzoom': 8,
      },
      demSource: <String, Object?>{
        'type': 'raster-dem',
        'tiles': <String>['https://tiles.mapterhorn.com/{z}/{x}/{y}.webp'],
        'encoding': 'terrarium',
        'tileSize': 512,
        'maxzoom': 12,
      },
      'osm': <String, Object?>{
        'type': 'vector',
        'url': 'https://tiles.openfreemap.org/planet',
      },
      overture: <String, Object?>{
        'type': 'vector',
        'url': overtureBuildings(overtureRelease),
      },
      nightSource: <String, Object?>{
        'type': 'geojson',
        'data': jsonDecode(NightOverlay.geoJson(subsolar)),
      },
    },
    'terrain': <String, Object?>{
      'source': demSource,
      'exaggeration': terrainExaggeration,
    },
    'sky': sky(lighting),
    'light': light(lighting),
    'layers': <Object?>[
      <String, Object?>{
        'id': 'space',
        'type': 'background',
        // Ground tone under tiles that are still loading.
        'paint': <String, Object?>{'background-color': '#1e231d'},
      },
      <String, Object?>{
        'id': satellite,
        'type': 'raster',
        'source': satellite,
        'paint': <String, Object?>{
          ...satellitePaint(lighting),
          'raster-fade-duration': 200,
        },
      },
      <String, Object?>{
        'id': 'night-bands',
        'type': 'fill',
        'source': nightSource,
        'paint': <String, Object?>{
          'fill-color': _hex(const Color(NightOverlay.color)),
          'fill-opacity': NightOverlay.opacityExpression,
          'fill-antialias': false,
        },
      },
      <String, Object?>{
        'id': cityLights,
        'type': 'raster',
        'source': cityLights,
        'paint': <String, Object?>{
          'raster-opacity': cityLightsOpacity(lighting),
          'raster-fade-duration': 200,
          'raster-contrast': 0.25,
        },
      },
      <String, Object?>{
        'id': nightStreets,
        'type': 'line',
        'source': 'osm',
        'source-layer': 'transportation',
        'minzoom': 9,
        'filter': <Object?>[
          'in',
          <Object?>['get', 'class'],
          <Object?>[
            'literal',
            <String>[
              'motorway',
              'trunk',
              'primary',
              'secondary',
              'tertiary',
              'minor',
              'service',
            ],
          ],
        ],
        'layout': <String, Object?>{'line-cap': 'round', 'line-join': 'round'},
        'paint': <String, Object?>{
          'line-color': <Object?>[
            'match',
            <Object?>['get', 'class'],
            <String>['motorway', 'trunk'],
            '#ffc27a',
            '#ffae57',
          ],
          'line-width': <Object?>[
            'interpolate',
            <Object?>['exponential', 1.6],
            <Object?>['zoom'],
            9,
            0.4,
            14,
            2.2,
            18,
            9,
          ],
          'line-blur': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            9,
            0.6,
            16,
            3,
          ],
          'line-opacity': nightStreetsOpacity(lighting),
        },
      },
      ..._buildingLayers(lighting),
    ],
  };

  /// Overture `building` features without parts plus every `building_part`
  /// (towers, setbacks), once plain for day and once with lit windows for
  /// night; only one set is visible at a time.
  static List<Object?> _buildingLayers(SceneLighting lighting) {
    final night = nightBuildings(lighting);
    final height = <Object?>[
      'coalesce',
      <Object?>['get', 'height'],
      <Object?>[
        '*',
        <Object?>[
          'coalesce',
          <Object?>['get', 'num_floors'],
          2.8,
        ],
        3.2,
      ],
    ];
    final base = <Object?>[
      'coalesce',
      <Object?>['get', 'min_height'],
      <Object?>[
        '*',
        <Object?>[
          'coalesce',
          <Object?>['get', 'min_floor'],
          0,
        ],
        3.2,
      ],
    ];
    const sources = <(String, Object?)>[
      (
        'building',
        <Object?>[
          '!=',
          <Object?>['get', 'has_parts'],
          true,
        ],
      ),
      ('building_part', null),
    ];
    final layers = <Object?>[];
    for (final (isNight, ids) in <(bool, List<String>)>[
      (false, dayBuildings),
      (true, nightBuildingLayers),
    ]) {
      for (var k = 0; k < sources.length; k++) {
        final (sourceLayer, filter) = sources[k];
        layers.add(<String, Object?>{
          'id': ids[k],
          'type': 'fill-extrusion',
          'source': overture,
          'source-layer': sourceLayer,
          'minzoom': 13,
          'filter': ?filter,
          'layout': <String, Object?>{
            'visibility': night == isNight ? 'visible' : 'none',
          },
          'paint': <String, Object?>{
            if (isNight)
              'fill-extrusion-pattern': windowPattern
            else
              'fill-extrusion-color': buildingColor(lighting),
            'fill-extrusion-height': height,
            'fill-extrusion-base': base,
            'fill-extrusion-opacity': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              13,
              0,
              14.5,
              1,
            ],
            'fill-extrusion-vertical-gradient': !isNight,
          },
        });
      }
    }
    return layers;
  }

  /// Lit-window buildings replace the plain ones once it is dark enough.
  static bool nightBuildings(SceneLighting lighting) =>
      nightness(lighting) > 0.55;

  /// RGBA pixels of the [windowPattern] image: a grid of window cells on a
  /// dark facade, about two in five lit in warm (and a few cool) tones.
  static const int windowPatternSize = 64;

  static Uint8List windowPatternPixels() {
    const n = windowPatternSize;
    const cell = 8;
    final px = Uint8List(n * n * 4);
    final random = math.Random(7);
    const facade = (11, 13, 19);
    const dark = (26, 31, 44);
    const lit = <(int, int, int)>[
      (255, 214, 150),
      (255, 196, 120),
      (255, 236, 196),
      (255, 182, 102),
      (196, 214, 255),
    ];
    void put(int x, int y, (int, int, int) c) {
      final i = (y * n + x) * 4;
      px[i] = c.$1;
      px[i + 1] = c.$2;
      px[i + 2] = c.$3;
      px[i + 3] = 255;
    }

    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        put(x, y, facade);
      }
    }
    for (var cy = 0; cy < n ~/ cell; cy++) {
      for (var cx = 0; cx < n ~/ cell; cx++) {
        final on = random.nextDouble() < 0.42;
        final colour = on ? lit[random.nextInt(lit.length)] : dark;
        for (var y = 2; y < 6; y++) {
          for (var x = 2; x < 7; x++) {
            put(cx * cell + x, cy * cell + y, colour);
          }
        }
      }
    }
    return px;
  }

  /// How dark the scene is: 0 in daylight, 1 once the sun is 9° down.
  static double nightness(SceneLighting lighting) =>
      _smooth((-lighting.elevation - 1.0) / 8.0);

  /// Satellite photo exposure: warm and slightly dimmer at golden hour,
  /// moonlit (dark, desaturated) at night.
  static Map<String, Object?> satellitePaint(SceneLighting lighting) {
    final n = nightness(lighting);
    final golden = lighting.phase == SolarPhase.golden
        ? 1 - lighting.elevation / SceneLighting.goldenHourCeiling
        : 0.0;
    return <String, Object?>{
      'raster-brightness-max': _r(_lerp(1.0 - 0.22 * golden, 0.16, n)),
      'raster-saturation': _r(_lerp(0.12 + 0.1 * golden, -0.5, n)),
      'raster-contrast': _r(_lerp(0.08, 0.15, n)),
      'raster-hue-rotate': _r(-6.0 * golden),
    };
  }

  /// Black Marble glows in from civil twilight and gives way to the street
  /// network once individual roads resolve.
  static List<Object?> cityLightsOpacity(SceneLighting lighting) {
    final n = _r(nightness(lighting));
    return <Object?>[
      'interpolate',
      <Object?>['linear'],
      <Object?>['zoom'],
      3,
      n,
      9,
      _r(n * 0.75),
      12,
      0,
    ];
  }

  static List<Object?> nightStreetsOpacity(SceneLighting lighting) {
    final n = _r(nightness(lighting));
    return <Object?>[
      'interpolate',
      <Object?>['linear'],
      <Object?>['zoom'],
      9,
      0,
      11,
      _r(n * 0.85),
    ];
  }

  /// Stone and plaster for low buildings, cooler glass and steel for
  /// towers. Sunrise and sunset warmth comes from the light colour.
  static Object buildingColor(SceneLighting lighting) => <Object?>[
    'interpolate',
    <Object?>['linear'],
    <Object?>[
      'coalesce',
      <Object?>['get', 'height'],
      <Object?>[
        '*',
        <Object?>[
          'coalesce',
          <Object?>['get', 'num_floors'],
          2.8,
        ],
        3.2,
      ],
    ],
    0,
    '#ddd7cd',
    25,
    '#d2cfc9',
    80,
    '#bfc6cf',
    250,
    '#a9b6c4',
  ];

  /// Directional light for extrusions, from the real sun direction.
  static Map<String, Object?> light(SceneLighting lighting) {
    final night = nightBuildings(lighting);
    return <String, Object?>{
      'anchor': 'map',
      'position': <double>[
        1.15,
        _r(lighting.azimuth),
        // Never fully horizontal: roofs keep some light at sunrise.
        _r((90.0 - lighting.elevation).clamp(20.0, 68.0)),
      ],
      'color': night
          ? '#ffffff'
          : _hex(
              Color.lerp(
                const Color(0xFFFFFFFF),
                lighting.directionalColor,
                0.45,
              )!,
            ),
      'intensity': night ? 0.12 : 0.5,
    };
  }

  /// Sky and globe atmosphere colours for the current phase.
  static Map<String, Object?> sky(SceneLighting lighting) {
    final (skyColor, horizon, fog) = switch (lighting.phase) {
      SolarPhase.day => ('#7fb0ff', '#d4e5ff', '#d8e6f5'),
      SolarPhase.golden => ('#5a74b8', '#ffb27a', '#f2c9a4'),
      SolarPhase.night => ('#03050b', '#0d1326', '#05070d'),
    };
    return <String, Object?>{
      'sky-color': skyColor,
      'horizon-color': horizon,
      'fog-color': fog,
      'sky-horizon-blend': 0.6,
      'horizon-fog-blend': 0.7,
      'fog-ground-blend': 0.75,
      'atmosphere-blend': <Object?>[
        'interpolate',
        <Object?>['linear'],
        <Object?>['zoom'],
        0,
        1,
        7,
        0.8,
        11,
        0,
      ],
    };
  }

  /// Space-view zoom → MapLibre zoom at latitude [lat]. Both use a 36.87°
  /// field of view; the space view sizes the globe like Mapbox (Mercator
  /// scale at 45°), MapLibre at the centre latitude.
  static double toMapLibreZoom(double spaceZoom, double lat) =>
      spaceZoom + math.log(_cosLat(lat) / math.cos(math.pi / 4)) / math.ln2;

  static double toSpaceZoom(double mapLibreZoom, double lat) =>
      mapLibreZoom - math.log(_cosLat(lat) / math.cos(math.pi / 4)) / math.ln2;

  static double _cosLat(double lat) =>
      math.cos(lat.clamp(-85.0, 85.0) * math.pi / 180);

  static String _hex(Color c) {
    String h(double v) =>
        (v * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
    return '#${h(c.r)}${h(c.g)}${h(c.b)}';
  }

  static double _r(double v) => (v * 1000).roundToDouble() / 1000;

  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  static double _smooth(double t) {
    final x = t.clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }
}
