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

  /// The same photo at low resolution under it: where a sharp tile is
  /// still loading, a soft one of the same imagery shows instead of the
  /// background (no patchwork while zooming or panning).
  static const String satelliteLow = 'satellite-low';
  static const int satelliteLowMaxZoom = 9;
  static const String cityLabels = 'city-labels';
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

  /// Esri World Imagery. blankTile=false: 404 instead of a grey "Map data
  /// not yet available" tile, so MapLibre keeps the sharpest parent.
  static const String satelliteTiles =
      'https://server.arcgisonline.com/ArcGIS/rest/services/'
      'World_Imagery/MapServer/tile/{z}/{y}/{x}?blankTile=false';

  /// Mapterhorn terrain (terrarium encoding, 512 px tiles to zoom 12).
  static const String demTiles =
      'https://tiles.mapterhorn.com/{z}/{x}/{y}.webp';

  /// The same tiles through web/js/aurora_terrain.js, which removes the
  /// building bumps of the surface model (buildings stand on the ground).
  static const String filteredDemTiles =
      'aurora-dem://tiles.mapterhorn.com/{z}/{x}/{y}.webp';

  /// Real-scale relief at street level; a little stronger from orbit.
  static const double streetExaggeration = 1.0;

  /// Photo tile size on screen: 128 css px on high-density screens, so a
  /// tile pixel is about one device pixel instead of a blurry 2×2 block.
  static int imageryTileSize({required bool retina}) => retina ? 128 : 256;

  /// Full style document for `new maplibregl.Map({style})`.
  static Map<String, Object?> document(
    SceneLighting lighting,
    SubsolarPoint subsolar, {
    String overtureRelease = fallbackOvertureRelease,
    required String cloudTiles,
    bool retina = false,
    bool filteredDem = false,
  }) => <String, Object?>{
    'version': 8,
    'projection': <String, Object?>{'type': 'globe'},
    // OpenFreeMap's free font glyphs, for the country names.
    'glyphs': 'https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf',
    'sources': <String, Object?>{
      blueMarble: <String, Object?>{
        'type': 'raster',
        'tiles': <String>[
          'https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/'
              'BlueMarble_NextGeneration/default/'
              'GoogleMapsCompatible_Level8/{z}/{y}/{x}.jpeg',
        ],
        'tileSize': imageryTileSize(retina: retina),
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
        'tiles': <String>[satelliteTiles],
        'tileSize': imageryTileSize(retina: retina),
        'maxzoom': 19,
      },
      satelliteLow: <String, Object?>{
        'type': 'raster',
        'tiles': <String>[satelliteTiles],
        'tileSize': 256,
        'maxzoom': satelliteLowMaxZoom,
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
        'tiles': <String>[filteredDem ? filteredDemTiles : demTiles],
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
          // Sharper tiles blend in over the softer parent while zooming.
          'raster-fade-duration': 300,
        },
      },
      // Above the underlay's own zoom only: below it both would load the
      // same tiles.
      <String, Object?>{
        'id': satelliteLow,
        'type': 'raster',
        'source': satelliteLow,
        'minzoom': satelliteLowMaxZoom + 1.0,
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
            // The photo takes over early, before the Blue Marble (512 m
            // pixels) turns soft.
            4,
            0,
            5.8,
            1,
          ],
          'raster-fade-duration': 400,
        },
      },
      // Country borders continue the space view's soft lines (under the
      // clouds), then step aside for the streets.
      <String, Object?>{
        'id': 'country-borders',
        'type': 'line',
        'source': 'osm',
        'source-layer': 'boundary',
        'maxzoom': 10,
        'filter': <Object?>[
          'all',
          <Object?>[
            '==',
            <Object?>['get', 'admin_level'],
            2,
          ],
          <Object?>[
            '!=',
            <Object?>['get', 'maritime'],
            1,
          ],
        ],
        'layout': <String, Object?>{'line-join': 'round'},
        'paint': <String, Object?>{
          'line-color': '#f4efe4',
          'line-width': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            3,
            0.9,
            8,
            1.6,
          ],
          'line-blur': 1.2,
          'line-opacity': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            3,
            0.5,
            7,
            0.45,
            9.5,
            0,
          ],
        },
      },
      // The space view's clouds, thinning out as the camera descends.
      <String, Object?>{
        'id': clouds,
        'type': 'raster',
        'source': clouds,
        'maxzoom': 6,
        'paint': <String, Object?>{
          'raster-opacity': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            // Gone before the 4 km cloud pixels blur (tiles end at zoom 3).
            3.6,
            0.92,
            5.2,
            0,
          ],
          'raster-fade-duration': 0,
        },
      },
      // Street level: towns get a clean drawn ground instead of the photo,
      // whose leaning roofs and shadows would double the 3D buildings;
      // countryside and mountains keep the photo on the real relief.
      ..._groundLayers(lighting),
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
      <String, Object?>{
        'id': 'country-labels',
        'type': 'symbol',
        'source': 'osm',
        'source-layer': 'place',
        'maxzoom': 8,
        'filter': <Object?>[
          '==',
          <Object?>['get', 'class'],
          'country',
        ],
        'layout': <String, Object?>{
          'text-field': <Object?>[
            'coalesce',
            <Object?>['get', 'name:lt'],
            <Object?>['get', 'name_en'],
            <Object?>['get', 'name'],
          ],
          'text-font': <String>['Noto Sans Regular'],
          'text-transform': 'uppercase',
          'text-letter-spacing': 0.16,
          'text-size': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            3,
            11,
            7,
            13,
          ],
          'text-max-width': 9,
        },
        'paint': <String, Object?>{
          'text-color': 'rgba(255, 250, 240, 0.8)',
          'text-halo-color': 'rgba(0, 0, 0, 0.45)',
          'text-halo-width': 1.2,
          'text-halo-blur': 1.5,
          'text-opacity': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            5.5,
            1,
            7.5,
            0,
          ],
        },
      },
      // City and town names, written lightly: the biggest from the
      // country view, smaller towns closer in, gone at street level.
      <String, Object?>{
        'id': cityLabels,
        'type': 'symbol',
        'source': 'osm',
        'source-layer': 'place',
        'minzoom': 4,
        'maxzoom': 14.5,
        // The tiles themselves bring smaller towns in only closer up.
        'filter': <Object?>[
          'in',
          <Object?>['get', 'class'],
          <Object?>[
            'literal',
            <String>['city', 'town'],
          ],
        ],
        'layout': <String, Object?>{
          'text-field': <Object?>[
            'coalesce',
            <Object?>['get', 'name:lt'],
            <Object?>['get', 'name_en'],
            <Object?>['get', 'name'],
          ],
          'text-font': <String>['Noto Sans Regular'],
          'text-letter-spacing': 0.04,
          'text-size': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            4,
            <Object?>[
              'case',
              <Object?>[
                '<=',
                <Object?>[
                  'coalesce',
                  <Object?>['get', 'rank'],
                  10,
                ],
                3,
              ],
              11.5,
              10,
            ],
            10,
            <Object?>[
              'case',
              <Object?>[
                '<=',
                <Object?>[
                  'coalesce',
                  <Object?>['get', 'rank'],
                  10,
                ],
                3,
              ],
              15,
              12.5,
            ],
          ],
          'text-max-width': 8,
          'text-padding': 8,
          'symbol-sort-key': <Object?>[
            'coalesce',
            <Object?>['get', 'rank'],
            10,
          ],
        },
        'paint': <String, Object?>{
          'text-color': 'rgba(255, 252, 246, 0.82)',
          'text-halo-color': 'rgba(0, 0, 0, 0.42)',
          'text-halo-width': 1.1,
          'text-halo-blur': 1.4,
          'text-opacity': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            4,
            0,
            4.8,
            0.9,
            12.5,
            0.9,
            14.5,
            0,
          ],
        },
      },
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
    // Thin parts mapped above the ground (canopies, skybridges, roof
    // slabs) hang in the air without their supports: leave them out.
    final notFloatingSlab = <Object?>[
      '!',
      <Object?>[
        'all',
        <Object?>['>=', base, 2.5],
        <Object?>[
          '<',
          <Object?>['-', height, base],
          10,
        ],
      ],
    ];
    // Underground structures (stations, car parks) are mapped too.
    const aboveGround = <Object?>[
      '!=',
      <Object?>['get', 'is_underground'],
      true,
    ];
    final sources = <(String, Object?, Object?)>[
      (
        'building',
        <Object?>[
          'all',
          <Object?>[
            '!=',
            <Object?>['get', 'has_parts'],
            true,
          ],
          notFloatingSlab,
          aboveGround,
        ],
        // A whole building always stands on the ground.
        0,
      ),
      ('building_part', <Object?>['all', notFloatingSlab, aboveGround], base),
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
            'fill-extrusion-base': sources[k].$3,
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

  /// Drawn ground layers (OpenFreeMap / OpenMapTiles schema), bottom up.
  static const String ground = 'ground';
  static const String groundLanduse = 'ground-landuse';
  static const String groundWater = 'ground-water';
  static const String groundRail = 'ground-rail';
  static const String groundRoadCasing = 'ground-road-casing';
  static const String groundRoads = 'ground-roads';

  static const List<String> _roadClasses = <String>[
    'motorway',
    'trunk',
    'primary',
    'secondary',
    'tertiary',
    'minor',
    'service',
  ];

  /// Fades the drawn ground in while the photo's detail runs out.
  /// Built-up land use (OpenMapTiles classes): drawn instead of the photo.
  static const List<String> _urbanClasses = <String>[
    'residential',
    'commercial',
    'industrial',
    'retail',
    'garages',
    'bus_station',
    'school',
    'kindergarten',
    'college',
    'university',
    'library',
    'hospital',
    'military',
    'suburb',
    'quarter',
    'neighbourhood',
  ];

  static const List<Object?> _urbanFade = <Object?>[
    'interpolate',
    <Object?>['linear'],
    <Object?>['zoom'],
    13.5,
    0,
    15,
    1,
  ];

  static const List<Object?> _groundFade = <Object?>[
    'interpolate',
    <Object?>['linear'],
    <Object?>['zoom'],
    12.5,
    0,
    14,
    1,
  ];

  static List<Object?> _roadWidth(double extra) => <Object?>[
    'interpolate',
    <Object?>['exponential', 1.6],
    <Object?>['zoom'],
    12,
    <Object?>[
      'match',
      <Object?>['get', 'class'],
      <String>['motorway', 'trunk'],
      1.8 + extra * 0.3,
      <String>['primary', 'secondary'],
      1.3 + extra * 0.3,
      'tertiary',
      1.0 + extra * 0.3,
      0.5 + extra * 0.3,
    ],
    18,
    <Object?>[
      'match',
      <Object?>['get', 'class'],
      <String>['motorway', 'trunk'],
      30 + extra * 2,
      <String>['primary', 'secondary'],
      24 + extra * 2,
      'tertiary',
      18 + extra * 2,
      'service',
      7 + extra * 2,
      11 + extra * 2,
    ],
  ];

  static List<Object?> _groundLayers(SceneLighting lighting) {
    final paint = groundPaint(lighting);
    Map<String, Object?> layer(
      String id,
      String type, {
      String? sourceLayer,
      Object? filter,
      Map<String, Object?> layout = const <String, Object?>{},
      Map<String, Object?> extra = const <String, Object?>{},
      List<Object?> fade = _groundFade,
    }) => <String, Object?>{
      'id': id,
      'type': type,
      if (sourceLayer != null) ...<String, Object?>{
        'source': 'osm',
        'source-layer': sourceLayer,
      },
      'minzoom': 12.5,
      'filter': ?filter,
      'layout': layout,
      'paint': <String, Object?>{
        ...paint[id]!,
        ...extra,
        '$type-opacity': fade,
      },
    };
    final roads = <Object?>[
      'all',
      <Object?>[
        'in',
        <Object?>['get', 'class'],
        <Object?>['literal', _roadClasses],
      ],
      <Object?>[
        '!=',
        <Object?>['get', 'brunnel'],
        'tunnel',
      ],
    ];
    const round = <String, Object?>{'line-cap': 'round', 'line-join': 'round'};
    return <Object?>[
      layer(
        ground,
        'fill',
        sourceLayer: 'landuse',
        filter: <Object?>[
          'in',
          <Object?>['get', 'class'],
          <Object?>['literal', _urbanClasses],
        ],
        // The photo stays a little longer than the streets on top of it.
        fade: _urbanFade,
      ),
      layer(
        groundLanduse,
        'fill',
        sourceLayer: 'landuse',
        filter: <Object?>[
          'in',
          <Object?>['get', 'class'],
          <Object?>[
            'literal',
            <String>[
              'park',
              'pitch',
              'stadium',
              'playground',
              'cemetery',
              'railway',
            ],
          ],
        ],
      ),
      layer(groundWater, 'fill', sourceLayer: 'water'),
      layer(
        groundRail,
        'line',
        sourceLayer: 'transportation',
        filter: <Object?>[
          'all',
          <Object?>[
            'in',
            <Object?>['get', 'class'],
            <Object?>[
              'literal',
              <String>['rail', 'transit'],
            ],
          ],
          <Object?>[
            '!=',
            <Object?>['get', 'brunnel'],
            'tunnel',
          ],
        ],
        extra: <String, Object?>{
          'line-width': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            13,
            0.6,
            18,
            3,
          ],
        },
      ),
      layer(
        groundRoadCasing,
        'line',
        sourceLayer: 'transportation',
        filter: roads,
        layout: round,
        extra: <String, Object?>{'line-width': _roadWidth(1)},
      ),
      layer(
        groundRoads,
        'line',
        sourceLayer: 'transportation',
        filter: roads,
        layout: round,
        extra: <String, Object?>{'line-width': _roadWidth(0)},
      ),
    ];
  }

  /// Ground colours for the light: soft map tones by day, warmer at golden
  /// hour, deep blue-grey at night (the glowing streets sit on top).
  static Map<String, Map<String, Object?>> groundPaint(SceneLighting lighting) {
    final n = nightness(lighting);
    final g = _golden(lighting);
    String tone(int day, int night) {
      final warm = Color.lerp(Color(day), const Color(0xFFE9B48C), 0.22 * g)!;
      return _hex(Color.lerp(warm, Color(night), n)!);
    }

    final green = tone(0xFFCFE1B9, 0xFF121B17);
    return <String, Map<String, Object?>>{
      ground: <String, Object?>{'fill-color': tone(0xFFECE8E0, 0xFF0D1018)},
      groundLanduse: <String, Object?>{
        'fill-color': <Object?>[
          'match',
          <Object?>['get', 'class'],
          'railway',
          tone(0xFFE2DDD4, 0xFF15181F),
          green,
        ],
      },
      groundWater: <String, Object?>{
        'fill-color': tone(0xFFA9CBE6, 0xFF0B1524),
      },
      groundRail: <String, Object?>{'line-color': tone(0xFFBAB4A9, 0xFF2A2F3A)},
      groundRoadCasing: <String, Object?>{
        'line-color': tone(0xFFD8D2C7, 0xFF0D1017),
      },
      groundRoads: <String, Object?>{
        'line-color': tone(0xFFFFFFFF, 0xFF242A36),
      },
    };
  }

  /// 0 outside golden hour, up to 1 as the sun reaches the horizon.
  static double _golden(SceneLighting lighting) =>
      lighting.phase == SolarPhase.golden
      ? (1 - lighting.elevation / SceneLighting.goldenHourCeiling).clamp(
          0.0,
          1.0,
        )
      : 0.0;

  /// Cast-shadow strength (fades in as the sun clears the horizon) and the
  /// colour a fully shaded surface is multiplied by: blue sky light by day,
  /// more violet at golden hour.
  static ({double strength, List<double> tint}) shadow(SceneLighting lighting) {
    final g = _golden(lighting);
    return (
      strength: _r(_smooth((lighting.elevation + 0.5) / 4.5) * 0.92),
      tint: <double>[
        _r(_lerp(0.56, 0.62, g)),
        _r(_lerp(0.61, 0.58, g)),
        _r(_lerp(0.73, 0.74, g)),
      ],
    );
  }

  /// How much daylight the facades get: 1 by day, down to 0.2 at night,
  /// in steps of 0.05 so the slider only restyles buildings now and then.
  static double facadeLight(SceneLighting lighting) =>
      ((1 - 0.8 * nightness(lighting)) * 20).roundToDouble() / 20;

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
    final golden = _golden(lighting);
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
      color('#171c2a'),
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
