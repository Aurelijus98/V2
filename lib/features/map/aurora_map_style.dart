import 'dart:math' as math;
import 'dart:ui' show Color;

import '../../core/sun_calculator.dart';
import 'lighting/night_overlay.dart';
import 'lighting/scene_lighting.dart';

/// Unified MapLibre style document and dynamic lighting math shared across
/// **MapLibre Native (Android Vulkan/GLES3, iOS Metal, Desktop)** and
/// **MapLibre GL JS v6 (Web)**.
///
/// Built 100 % from free, keyless sources:
///  * NASA Blue Marble NG + Esri World Imagery + NASA VIIRS Black Marble.
///  * Mapterhorn DEM (terrarium): real-time hillshade on Native + 3D terrain on Web.
///  * OpenFreeMap (OpenStreetMap vector tiles): urban ground, parks, water,
///    railways, roads, glowing night streets, soft country borders (`0.15–0.35`),
///    and Lithuanian uppercase country labels with soft halo.
///  * Overture Maps 3D buildings & building parts via `pmtiles://`.
abstract final class AuroraMapStyle {
  // Source & layer IDs
  static const String blueMarble = 'blue-marble';
  static const String clouds = 'clouds';
  static const String satellite = 'satellite';

  /// The same photo at low resolution under it: where a sharp tile is
  /// still loading, a soft copy of the same imagery shows instead of the
  /// background (no patchwork while zooming or panning).
  static const String satelliteLow = 'satellite-low';
  static const int satelliteLowMaxZoom = 9;
  static const String cityLabels = 'city-labels';
  static const String terrainHillshade = 'terrain-hillshade';
  static const String cityLights = 'city-lights';
  static const String nightStreets = 'night-streets';
  static const String countryBorders = 'country-borders';
  static const String countryLabels = 'country-labels';
  static const String overture = 'overture-buildings';
  static const String nightSource = 'night-overlay';
  static const String nightBandsLayer = 'night-bands';
  static const String demSource = 'terrain';

  /// Extrusion layers for whole buildings and building parts.
  static const List<String> buildingLayers = <String>[
    'buildings',
    'building-parts',
  ];

  /// Drawn ground layers (OpenFreeMap / OpenMapTiles schema), bottom up.
  static const String groundBase = 'ground-base';
  static const String groundCover = 'ground-cover';
  static const String groundHillshade = 'ground-hillshade';
  static const String streetNames = 'street-names';
  static const String groundPaths = 'ground-paths';
  static const String ground = 'ground';
  static const String groundLanduse = 'ground-landuse';
  static const String groundWater = 'ground-water';
  static const String groundRail = 'ground-rail';
  static const String groundRoadCasing = 'ground-road-casing';
  static const String groundRoads = 'ground-roads';

  static const String fallbackOvertureRelease = '2026-11-18.0';
  static const String overtureCatalog =
      'https://stac.overturemaps.org/catalog.json';

  static String overtureBuildings(String release) =>
      'pmtiles://https://tiles.overturemaps.org/$release/buildings.pmtiles';

  static const String satelliteTiles =
      'https://server.arcgisonline.com/ArcGIS/rest/services/'
      'World_Imagery/MapServer/tile/{z}/{y}/{x}?blankTile=false';

  static const String demTiles =
      'https://tiles.mapterhorn.com/{z}/{x}/{y}.webp';

  /// 3D relief from orbit on the web; the shadow layer eases it to real
  /// scale at street level.
  static const double webTerrainExaggeration = 1.15;

  static const List<String> _roadClasses = <String>[
    'motorway',
    'trunk',
    'primary',
    'secondary',
    'tertiary',
    'minor',
    'service',
  ];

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

  static const List<Object?> _groundFade = <Object?>[
    'interpolate',
    <Object?>['linear'],
    <Object?>['zoom'],
    12.5,
    0,
    14,
    1,
  ];

  /// Street level is one clean drawn map, like Apple Maps: between these
  /// zooms the photo fades out over the WHOLE view at once (never town by
  /// town, which left grey patches on the photo) and the drawn land, woods,
  /// fields, water, roads and street names take over. The photo has its own
  /// roofs, shadows and trees, which never match the 3D buildings.
  static const double streetGroundStart = 12.8;
  static const double streetGroundFull = 14.3;

  static const List<Object?> _streetFade = <Object?>[
    'interpolate',
    <Object?>['linear'],
    <Object?>['zoom'],
    streetGroundStart,
    0,
    streetGroundFull,
    1,
  ];

  static const List<Object?> _photoOut = <Object?>[
    'interpolate',
    <Object?>['linear'],
    <Object?>['zoom'],
    streetGroundStart,
    1,
    streetGroundFull,
    0,
  ];

  static int imageryTileSize({required bool retina}) => retina ? 128 : 256;

  /// Full MapLibre style document JSON.
  ///
  /// Uses Mercator consistently for regional/city close-ups (`zoom > 3.4`) on
  /// both MapLibre Native and Web (our GPU `earth.frag` shader renders the 3D
  /// globe for orbit). When [enableWeb3dFeatures] is true (Web), includes root
  /// `terrain` and `sky`. On MapLibre Native, uses Mapterhorn DEM hillshading.
  static Map<String, Object?> document(
    SceneLighting lighting,
    SubsolarPoint subsolar, {
    String overtureRelease = fallbackOvertureRelease,
    String? cloudTiles,
    bool retina = false,
    bool enableWeb3dFeatures = false,
    String demTileUrl = demTiles,
  }) => <String, Object?>{
    'version': 8,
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
      if (cloudTiles != null)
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
        'tiles': <String>[demTileUrl],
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
        'data': NightOverlay.geoJsonMap(subsolar),
      },
    },
    if (enableWeb3dFeatures) ...<String, Object?>{
      'terrain': <String, Object?>{
        'source': demSource,
        'exaggeration': webTerrainExaggeration,
      },
      'sky': skyJson(lighting),
    },
    'light': lightJson(lighting),
    'layers': <Object?>[
      <String, Object?>{
        'id': 'space',
        'type': 'background',
        'paint': <String, Object?>{'background-color': '#0b0e14'},
      },
      <String, Object?>{
        'id': blueMarble,
        'type': 'raster',
        'source': blueMarble,
        'maxzoom': 8,
        'paint': <String, Object?>{
          ...satellitePaintJson(lighting),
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
        // Hidden past the fade: no photo tiles are fetched at street level.
        'maxzoom': streetGroundFull + 0.1,
        'paint': <String, Object?>{
          ...satellitePaintJson(lighting),
          'raster-opacity': _photoOut,
          'raster-fade-duration': 0,
        },
      },
      <String, Object?>{
        'id': satellite,
        'type': 'raster',
        'source': satellite,
        'minzoom': 4,
        'maxzoom': streetGroundFull + 0.1,
        'paint': <String, Object?>{
          ...satellitePaintJson(lighting),
          'raster-opacity': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            4,
            0,
            5.8,
            1,
            streetGroundStart,
            1,
            streetGroundFull,
            0,
          ],
          'raster-fade-duration': 350,
        },
      },
      // Real-time mountain & slope relief shading driven by sun azimuth.
      <String, Object?>{
        'id': terrainHillshade,
        'type': 'hillshade',
        'source': demSource,
        'minzoom': 5,
        'maxzoom': streetGroundFull + 0.1,
        'paint': <String, Object?>{
          'hillshade-illumination-anchor': 'map',
          'hillshade-illumination-direction': _r(lighting.azimuth) % 360,
          'hillshade-exaggeration': hillshadeExaggeration(lighting),
          'hillshade-shadow-color': '#09101d',
          'hillshade-highlight-color': '#fff4df',
          'hillshade-accent-color': '#182436',
        },
      },
      // Soft country borders: 0.15 → 0.35 as camera zooms in, fading for streets.
      <String, Object?>{
        'id': countryBorders,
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
            0.15,
            7,
            0.35,
            9.5,
            0,
          ],
        },
      },
      if (cloudTiles != null)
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
              3.6,
              0.9,
              5.2,
              0,
            ],
            'raster-fade-duration': 0,
          },
        },
      ..._groundLayers(lighting),
      <String, Object?>{
        'id': nightBandsLayer,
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
          <Object?>['literal', _roadClasses],
        ],
        'layout': <String, Object?>{'line-cap': 'round', 'line-join': 'round'},
        'paint': <String, Object?>{
          'line-color': <Object?>[
            'match',
            <Object?>['get', 'class'],
            <String>['motorway', 'trunk'],
            '#ffc680',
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
            8.5,
          ],
          'line-blur': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            9,
            0.6,
            16,
            2.8,
          ],
          'line-opacity': nightStreetsOpacity(lighting),
        },
      },
      ..._buildingLayers(lighting),
      // Street names along the streets, upright when tilted (as in the
      // first web version); only above-ground streets, so no name is half
      // hidden inside a building.
      <String, Object?>{
        'id': streetNames,
        'type': 'symbol',
        'source': 'osm',
        'source-layer': 'transportation_name',
        'minzoom': 15,
        'filter': <Object?>[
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
          <Object?>[
            '>=',
            <Object?>[
              'coalesce',
              <Object?>['get', 'layer'],
              0,
            ],
            0,
          ],
        ],
        'layout': <String, Object?>{
          'symbol-placement': 'line',
          'text-field': <Object?>['get', 'name'],
          'text-font': <String>['Noto Sans Regular'],
          'text-size': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            15,
            10.5,
            18,
            13.5,
          ],
          'text-pitch-alignment': 'viewport',
          'text-rotation-alignment': 'map',
          'text-max-angle': 30,
          'symbol-spacing': 420,
          'text-padding': 4,
        },
        'paint': <String, Object?>{
          'text-color': _hex(groundPalette(lighting).label),
          'text-halo-color': _hex(groundPalette(lighting).labelHalo),
          'text-halo-width': 1.4,
          'text-opacity': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            15,
            0,
            15.6,
            1,
          ],
        },
      },
      // Uppercase Lithuanian country labels with increased spacing & soft halo.
      <String, Object?>{
        'id': countryLabels,
        'type': 'symbol',
        'source': 'osm',
        'source-layer': 'place',
        'maxzoom': 8.5,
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
          'text-letter-spacing': 0.18,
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
          'text-color': 'rgba(255, 250, 240, 0.84)',
          'text-halo-color': 'rgba(0, 0, 0, 0.55)',
          'text-halo-width': 1.4,
          'text-halo-blur': 1.6,
          'text-opacity': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            5.5,
            1,
            8.0,
            0,
          ],
        },
      },
      // City and town names, written lightly: the biggest from the country
      // view, smaller towns closer in (the tiles bring them in), gone at
      // street level.
      <String, Object?>{
        'id': cityLabels,
        'type': 'symbol',
        'source': 'osm',
        'source-layer': 'place',
        'minzoom': 4,
        'maxzoom': 14.5,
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
            'fill-extrusion-color': buildingColorExpression(lighting),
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
    final palette = groundPalette(lighting);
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
        if (id == groundLanduse)
          'fill-color': <Object?>[
            'match',
            <Object?>['get', 'class'],
            'railway',
            _hex(palette.railway),
            _hex(palette.park),
          ]
        else
          '$type-color': _hex(palette.colorFor(id)),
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
      // Land where OSM draws nothing in particular (and while tiles load).
      <String, Object?>{
        'id': groundBase,
        'type': 'background',
        'minzoom': 12.5,
        'paint': <String, Object?>{
          'background-color': _hex(palette.land),
          'background-opacity': _streetFade,
        },
      },
      // Town ground first: parks, woods and grass inside towns go on top.
      layer(
        ground,
        'fill',
        sourceLayer: 'landuse',
        filter: <Object?>[
          'in',
          <Object?>['get', 'class'],
          <Object?>['literal', _urbanClasses],
        ],
        fade: _streetFade,
      ),
      <String, Object?>{
        'id': groundCover,
        'type': 'fill',
        'source': 'osm',
        'source-layer': 'landcover',
        'minzoom': 12.5,
        'paint': <String, Object?>{
          'fill-color': coverColorExpression(palette),
          'fill-opacity': _streetFade,
          'fill-antialias': false,
        },
      },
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
        fade: _streetFade,
      ),
      layer(groundWater, 'fill', sourceLayer: 'water', fade: _streetFade),
      // Relief on the drawn land: hills and valleys stay readable.
      <String, Object?>{
        'id': groundHillshade,
        'type': 'hillshade',
        'source': demSource,
        'minzoom': 12.5,
        'paint': <String, Object?>{
          'hillshade-illumination-anchor': 'map',
          'hillshade-illumination-direction': _r(lighting.azimuth) % 360,
          'hillshade-exaggeration': groundHillshadeExaggeration(lighting),
          'hillshade-shadow-color': '#4f5a70',
          'hillshade-highlight-color': '#fffbf0',
          'hillshade-accent-color': '#6f7686',
        },
      },
      layer(
        groundPaths,
        'line',
        sourceLayer: 'transportation',
        filter: <Object?>[
          'all',
          <Object?>[
            'in',
            <Object?>['get', 'class'],
            <Object?>[
              'literal',
              <String>['path', 'track'],
            ],
          ],
          <Object?>[
            '!=',
            <Object?>['get', 'brunnel'],
            'tunnel',
          ],
        ],
        layout: round,
        fade: _streetFade,
        extra: <String, Object?>{
          'line-width': <Object?>[
            'interpolate',
            <Object?>['exponential', 2],
            <Object?>['zoom'],
            15,
            0.8,
            18,
            4,
            20,
            12,
          ],
        },
      ),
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

  // ------------------------------------------------ synchronized twilight math

  /// 0 outside golden hour, up to 1 as the sun reaches the horizon.
  static double _golden(SceneLighting lighting) =>
      lighting.phase == SolarPhase.golden
      ? (1 - lighting.elevation / SceneLighting.goldenHourCeiling).clamp(
          0.0,
          1.0,
        )
      : (lighting.elevation < 0 && lighting.elevation > -4.5)
      ? _smooth(1 - (-lighting.elevation / 4.5))
      : 0.0;

  /// Ground & water darkening curve: starts smoothly at −0.5° and settles into
  /// calm night at −11°.
  static double nightness(SceneLighting lighting) =>
      _smooth((-lighting.elevation - 0.5) / 10.5);

  /// Building facade darkening curve: lags ~1.5° behind the ground during
  /// twilight (tall roofs catch upper-sky glow) so buildings NEVER turn pitch
  /// black while the ground is still illuminated.
  static double buildingNightness(SceneLighting lighting) =>
      _smooth((-lighting.elevation - 2.0) / 11.5);

  /// Quantised daylight factor for 3D facades: 1.0 in daylight down to 0.32 at
  /// deep night (subtle luminous night-blue glow, never crushed pure black).
  static double facadeLight(SceneLighting lighting) {
    final raw = 1.0 - 0.68 * buildingNightness(lighting);
    return (raw * 25).roundToDouble() / 25;
  }

  /// Typed ground, water & road palette synchronized with [nightness].
  static GroundPalette groundPalette(SceneLighting lighting) {
    final n = nightness(lighting);
    final g = _golden(lighting);
    Color tone(int day, int dusk, int night) {
      final warm = Color.lerp(Color(day), Color(dusk), 0.28 * g)!;
      return Color.lerp(warm, Color(night), n)!;
    }

    // Day: clean natural colours (mint parks, green woods, pale fields,
    // light blue water); night: calm slate blue, never black.
    return GroundPalette(
      land: tone(0xFFF0EDE7, 0xFFEDCDAE, 0xFF20263A),
      ground: tone(0xFFE9E5DE, 0xFFE6C6A8, 0xFF242A3E),
      park: tone(0xFFC3E3C2, 0xFFC9BF92, 0xFF213439),
      wood: tone(0xFFA9CF9C, 0xFFAFA77A, 0xFF1C3032),
      farmland: tone(0xFFEAE8D6, 0xFFE8D0A8, 0xFF252A38),
      wetland: tone(0xFFCBE2D2, 0xFFCDC2A4, 0xFF1F2F36),
      sand: tone(0xFFF2E8C9, 0xFFF0D2A8, 0xFF2B2C36),
      ice: tone(0xFFF5F8FB, 0xFFF6E2D2, 0xFF2C3446),
      rock: tone(0xFFDFDBD4, 0xFFDDC5B0, 0xFF282D3A),
      path: tone(0xFFFBF8F2, 0xFFF6E0C8, 0xFF39425A),
      railway: tone(0xFFE2DDD4, 0xFFDBC4AD, 0xFF252B3C),
      water: tone(0xFF9DCDEB, 0xFF9FB4D6, 0xFF15283F),
      rail: tone(0xFFBAB4A9, 0xFFB09E8E, 0xFF3B4560),
      roadCasing: tone(0xFFD8D2C7, 0xFFD4BBA4, 0xFF181D2A),
      roads: tone(0xFFFFFFFF, 0xFFFFE5CA, 0xFF3A445C),
      label: tone(0xFF4A505C, 0xFF5A4A40, 0xFFC4CBD9),
      labelHalo: tone(0xFFFFFFFF, 0xFFFFF2E4, 0xFF161B28),
    );
  }

  /// OpenMapTiles `landcover` classes → [palette] colours.
  static List<Object?> coverColorExpression(GroundPalette palette) => <Object?>[
    'match',
    <Object?>['get', 'class'],
    'wood',
    _hex(palette.wood),
    'grass',
    _hex(palette.park),
    'farmland',
    _hex(palette.farmland),
    'wetland',
    _hex(palette.wetland),
    'sand',
    _hex(palette.sand),
    'ice',
    _hex(palette.ice),
    'rock',
    _hex(palette.rock),
    _hex(palette.ground),
  ];

  /// Satellite imagery exposure values matching the synchronized twilight curve.
  static ({
    double brightnessMax,
    double saturation,
    double contrast,
    double hueRotate,
  })
  satelliteValues(SceneLighting lighting) {
    final n = nightness(lighting);
    final g = _golden(lighting);
    return (
      brightnessMax: _r(_lerp(1.0 - 0.18 * g, 0.22, n)),
      saturation: _r(_lerp(0.10 + 0.10 * g, -0.42, n)),
      contrast: _r(_lerp(0.06, 0.14, n)),
      hueRotate: _r(-6.0 * g),
    );
  }

  static Map<String, Object?> satellitePaintJson(SceneLighting lighting) {
    final v = satelliteValues(lighting);
    return <String, Object?>{
      'raster-brightness-max': v.brightnessMax,
      'raster-saturation': v.saturation,
      'raster-contrast': v.contrast,
      'raster-hue-rotate': v.hueRotate,
    };
  }

  /// Hillshade strength follows daylight smoothly.
  static double hillshadeExaggeration(SceneLighting lighting) =>
      _r(_lerp(0.36, 0.10, nightness(lighting)));

  /// Relief shading on the drawn street-level land: in with the land,
  /// softer very close in.
  static List<Object?> groundHillshadeExaggeration(SceneLighting lighting) {
    final e = _r(_lerp(0.42, 0.16, nightness(lighting)));
    return <Object?>[
      'interpolate',
      <Object?>['linear'],
      <Object?>['zoom'],
      streetGroundStart,
      0,
      streetGroundFull,
      e,
      17,
      _r(e * 0.6),
    ];
  }

  static List<Object?> cityLightsOpacity(SceneLighting lighting) {
    final n = _r(nightness(lighting));
    return <Object?>[
      'interpolate',
      <Object?>['linear'],
      <Object?>['zoom'],
      3,
      n,
      9,
      _r(n * 0.78),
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
      _r(n * 0.88),
    ];
  }

  /// Facade colour expression: OSM/Overture `facade_color`, else material, else
  /// natural stone/glass palette, gently tinted toward warm golden at dusk and
  /// subtle moonlit slate-indigo `#263147` at night (never pitch black!).
  static List<Object?> buildingColorExpression(SceneLighting lighting) {
    final daylight = facadeLight(lighting);
    final golden = _golden(lighting);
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

    final lit = golden > 0.08
        ? <Object?>[
            'interpolate',
            <Object?>['linear'],
            _r(golden * 0.24),
            0,
            day,
            1,
            color('#f4be8c'),
          ]
        : day;

    if (daylight >= 0.99) return lit;
    return <Object?>[
      'interpolate',
      <Object?>['linear'],
      daylight,
      0,
      color('#263147'),
      1,
      lit,
    ];
  }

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

  /// Typed directional light for 3D extrusions (works identically on MapLibre
  /// Native C++ and Web). Smoothly transitions from golden dusk into subtle
  /// moonlit night glow so 3D faces keep depth after sunset.
  static ({List<double> position, Color color, double intensity}) lightValues(
    SceneLighting lighting,
  ) {
    final n = buildingNightness(lighting);
    final g = _golden(lighting);
    final dayTint = Color.lerp(
      const Color(0xFFFFFFFF),
      lighting.directionalColor,
      0.45 + 0.25 * g,
    )!;
    final nightTint = const Color(0xFFB5C7EE);
    final color = Color.lerp(dayTint, nightTint, n)!;
    final polar = _r((90.0 - lighting.elevation).clamp(22.0, 68.0));
    final intensity = _r(_lerp(0.62, 0.42, n));
    return (
      position: <double>[1.15, _r(lighting.azimuth), polar],
      color: color,
      intensity: intensity,
    );
  }

  static Map<String, Object?> lightJson(SceneLighting lighting) {
    final l = lightValues(lighting);
    return <String, Object?>{
      'anchor': 'map',
      'position': l.position,
      'color': _hex(l.color),
      'intensity': l.intensity,
    };
  }

  /// Web-only atmosphere & sky colours.
  static Map<String, Object?> skyJson(SceneLighting lighting) {
    final (skyColor, horizon, fog) = switch (lighting.phase) {
      SolarPhase.day => ('#7fb0ff', '#d4e5ff', '#d8e6f5'),
      SolarPhase.golden => ('#5a74b8', '#ffb27a', '#f2c9a4'),
      SolarPhase.night => ('#050812', '#10182e', '#090e1c'),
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

  /// Space-view zoom → MapLibre zoom at latitude [lat].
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

  /// Cast shadows (web): strength follows the sun's height, and a fully
  /// shaded surface keeps a cool skylight tint (warmer at golden hour).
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

  static double _r(double v) => (v * 1000).roundToDouble() / 1000;
  static double _lerp(double a, double b, double t) => a + (b - a) * t;
  static double _smooth(double t) {
    final x = t.clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }
}

/// Typed colour palette for the drawn urban ground layers.
class GroundPalette {
  const GroundPalette({
    required this.land,
    required this.ground,
    required this.park,
    required this.wood,
    required this.farmland,
    required this.wetland,
    required this.sand,
    required this.ice,
    required this.rock,
    required this.path,
    required this.railway,
    required this.water,
    required this.rail,
    required this.roadCasing,
    required this.roads,
    required this.label,
    required this.labelHalo,
  });

  final Color land;
  final Color ground;
  final Color park;
  final Color wood;
  final Color farmland;
  final Color wetland;
  final Color sand;
  final Color ice;
  final Color rock;
  final Color path;
  final Color railway;
  final Color water;
  final Color rail;
  final Color roadCasing;
  final Color roads;
  final Color label;
  final Color labelHalo;

  Color colorFor(String layerId) => switch (layerId) {
    AuroraMapStyle.ground => ground,
    AuroraMapStyle.groundWater => water,
    AuroraMapStyle.groundRail => rail,
    AuroraMapStyle.groundRoadCasing => roadCasing,
    AuroraMapStyle.groundRoads => roads,
    AuroraMapStyle.groundPaths => path,
    _ => ground,
  };
}
