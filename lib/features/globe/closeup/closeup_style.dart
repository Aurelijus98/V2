import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Color;

import '../../../core/sun_calculator.dart';
import '../lighting/night_overlay.dart';
import '../lighting/scene_lighting.dart';

/// MapLibre GL style of the close-up view, built only from free sources:
///
///  * NASA Blue Marble and the space view's own clouds while the camera is
///    still high, fading into Esri World Imagery (attribution required) on
///    the way down, so the handover from the space view shows no seam.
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

  static const String blueMarble = 'blue-marble';
  static const String clouds = 'clouds';

  /// Extrusion layers for whole buildings and for building parts.
  static const List<String> buildingLayers = <String>[
    'buildings',
    'building-parts',
  ];

  /// Overture release used when the release catalogue cannot be read.
  static const String fallbackOvertureRelease = '2026-11-18.0';

  /// Lists every Overture release; `latest` names the newest.
  static const String overtureCatalog =
      'https://stac.overturemaps.org/catalog.json';

  static String overtureBuildings(String release) =>
      'pmtiles://https://tiles.overturemaps.org/$release/buildings.pmtiles';
  static const String nightSource = 'night-overlay';
  static const String demSource = 'terrain';

  static const double terrainExaggeration = 1.25;

  /// Full style document for `new maplibregl.Map({style})`.
  static Map<String, Object?> document(
    SceneLighting lighting,
    SubsolarPoint subsolar, {
    String overtureRelease = fallbackOvertureRelease,
    required String cloudTiles,
  }) => <String, Object?>{
    'version': 8,
    'projection': <String, Object?>{'type': 'globe'},
    'sources': <String, Object?>{
      blueMarble: <String, Object?>{
        'type': 'raster',
        'tiles': <String>[
          'https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/'
              'BlueMarble_NextGeneration/default/'
              'GoogleMapsCompatible_Level8/{z}/{y}/{x}.jpeg',
        ],
        'tileSize': 256,
        'maxzoom': 8,
      },
      clouds: <String, Object?>{
        'type': 'raster',
        'tiles': <String>[cloudTiles],
        'tileSize': 512,
        'maxzoom': 3,
      },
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
      // Same albedo as the space view at the handover, then the photo.
      <String, Object?>{
        'id': blueMarble,
        'type': 'raster',
        'source': blueMarble,
        'maxzoom': 8,
        'paint': <String, Object?>{
          ...satellitePaint(lighting),
          'raster-fade-duration': 0,
        },
      },
      <String, Object?>{
        'id': satellite,
        'type': 'raster',
        'source': satellite,
        'minzoom': 4,
        'paint': <String, Object?>{
          ...satellitePaint(lighting),
          'raster-opacity': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            4.5,
            0,
            7,
            1,
          ],
          'raster-fade-duration': 250,
        },
      },
      // The space view's clouds, thinning out as the camera descends.
      <String, Object?>{
        'id': clouds,
        'type': 'raster',
        'source': clouds,
        'maxzoom': 8,
        'paint': <String, Object?>{
          'raster-opacity': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            4.2,
            0.92,
            7.5,
            0,
          ],
          'raster-fade-duration': 0,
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
  /// (towers, setbacks). Colour follows the light: stone and glass by day,
  /// calm dark facades at night (the streets carry the light).
  static List<Object?> _buildingLayers(SceneLighting lighting) {
    const height = _height;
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
    return <Object?>[
      for (var k = 0; k < sources.length; k++)
        <String, Object?>{
          'id': buildingLayers[k],
          'type': 'fill-extrusion',
          'source': overture,
          'source-layer': sources[k].$1,
          'minzoom': 13,
          'filter': ?sources[k].$2,
          'paint': <String, Object?>{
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
            'fill-extrusion-vertical-gradient': true,
          },
        },
    ];
  }

  /// How much daylight the facades get: 1 by day, down to 0.14 at night,
  /// in steps of 0.05 so the slider only restyles buildings now and then.
  static double facadeLight(SceneLighting lighting) =>
      ((1 - 0.86 * nightness(lighting)) * 20).roundToDouble() / 20;

  /// Night lighting (moonlit blue, weaker) once the sun is well down.
  static bool nightBuildings(SceneLighting lighting) =>
      nightness(lighting) > 0.55;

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

  /// Facade colour per building: the mapped colour (OSM building:colour,
  /// softened), else the facade material, else a plausible tone (stone and
  /// plaster low, glass and steel for towers) picked from the feature id so
  /// neighbours differ. Darkened towards a night blue as the light goes.
  static Object buildingColor(SceneLighting lighting) {
    final daylight = facadeLight(lighting);
    final pick = <Object?>[
      '%',
      <Object?>[
        'floor',
        <Object?>[
          '/',
          <Object?>[
            'to-number',
            <Object?>['id'],
            0,
          ],
          1e9,
        ],
      ],
    ];
    Object tone(List<String> colors) => <Object?>[
      'at',
      <Object?>[...pick, colors.length],
      <Object?>['literal', colors],
    ];
    // Every branch is an explicit colour: untyped string literals would
    // make the expression parser infer a string output.
    Object color(Object value) => <Object?>['to-color', value];
    const neutral = '#d9d4ca';
    final day = <Object?>[
      'case',
      <Object?>['has', 'facade_color'],
      <Object?>[
        'interpolate',
        <Object?>['linear'],
        0.55,
        0,
        color(neutral),
        1,
        <Object?>[
          'to-color',
          <Object?>['get', 'facade_color'],
          neutral,
        ],
      ],
      color(<Object?>[
        'match',
        <Object?>[
          'coalesce',
          <Object?>['get', 'facade_material'],
          '',
        ],
        'glass',
        '#a9bccb',
        'metal',
        '#b7bdc3',
        'brick',
        '#b07a63',
        'concrete',
        '#cdc8bf',
        'stone',
        '#d6ccb9',
        'plaster',
        '#e6dfd2',
        'wood',
        '#b08e69',
        <Object?>[
          'case',
          <Object?>['>=', _height, 60],
          tone(const <String>['#aebfcd', '#c2cbd3', '#9fb1c1', '#cfd2d4']),
          tone(const <String>[
            '#e8e1d4',
            '#ddd6ca',
            '#d3cbbd',
            '#e3ddd3',
            '#cfc7ba',
            '#e9e4dc',
          ]),
        ],
      ]),
    ];
    if (daylight >= 1) return day;
    return <Object?>[
      'interpolate',
      <Object?>['linear'],
      daylight,
      0,
      color('#0b0e16'),
      1,
      day,
    ];
  }

  /// Extrusion height in metres (floors × 3.2 m where none is mapped).
  static const List<Object?> _height = <Object?>[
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
          ? '#9fb2dc'
          : _hex(
              Color.lerp(
                const Color(0xFFFFFFFF),
                lighting.directionalColor,
                0.45,
              )!,
            ),
      'intensity': night ? 0.35 : 0.62,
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
