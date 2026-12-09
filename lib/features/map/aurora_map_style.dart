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
///  * OpenFreeMap (OpenStreetMap vector tiles): roads and hiking trails with
///    a dark halo over the photo (readable outdoors with GPS), railways,
///    glowing night streets, soft country borders (`0.15–0.35`), and
///    Lithuanian uppercase country labels with soft halo. No shop or business
///    points: the map stays uncluttered.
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

  /// Lines over the photo (OpenFreeMap / OpenMapTiles schema), bottom up.
  /// Each has a dark halo under it, so it reads over forest, fields and
  /// snow alike. Water has no fill: the photo's own water, shallows and
  /// reefs show (the water layer adds its surface on the web).
  static const String trailCasing = 'trail-casing';
  static const String trails = 'trails';
  static const String railLines = 'rail-lines';
  static const String roadCasing = 'road-casing';
  static const String roads = 'roads';
  static const String streetNames = 'street-names';

  static const String fallbackOvertureRelease = '2026-11-18.0';
  static const String overtureCatalog =
      'https://stac.overturemaps.org/catalog.json';

  static String overtureBuildings(String release) =>
      'pmtiles://https://tiles.overturemaps.org/$release/buildings.pmtiles';

  static const String satelliteTiles =
      'https://server.arcgisonline.com/ArcGIS/rest/services/'
      'World_Imagery/MapServer/tile/{z}/{y}/{x}?blankTile=false';

  static const String glyphs =
      'https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf';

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

  /// The photo stays at every zoom, as sharp as Esri has it (to z19). Roads
  /// come in over it from here, footpaths and tracks a little closer.
  static const double roadsStart = 11.5;
  static const double trailsStart = 13.0;

  /// The dark halo under roads and trails (opacity carries its strength).
  static const String lineHalo = '#0a0e16';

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
    String satelliteTileUrl = satelliteTiles,
    String glyphsUrl = glyphs,
  }) => <String, Object?>{
    'version': 8,
    'glyphs': glyphsUrl,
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
        'tiles': <String>[satelliteTileUrl],
        'tileSize': imageryTileSize(retina: retina),
        'maxzoom': 19,
      },
      satelliteLow: <String, Object?>{
        'type': 'raster',
        'tiles': <String>[satelliteTileUrl],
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
        // Kept as a zero-cost underlay until satelliteLow takes over at z9.5
        // so there is never a dark gap between z8 and z10 while zooming.
        'maxzoom': 10.5,
        'paint': <String, Object?>{
          ...satellitePaintJson(lighting),
          'raster-fade-duration': enableWeb3dFeatures ? 0 : 300,
        },
      },
      // Above the underlay's own zoom only: below it both would load the
      // same tiles.
      <String, Object?>{
        'id': satelliteLow,
        'type': 'raster',
        'source': satelliteLow,
        'minzoom': satelliteLowMaxZoom + 0.5,
        // Kept loaded at street level too (a handful of z9 tiles): zooming
        // back out, the sharp photo always comes in over the same picture.
        'paint': <String, Object?>{
          ...satellitePaintJson(lighting),
          'raster-fade-duration': 0,
        },
      },
      <String, Object?>{
        'id': satellite,
        'type': 'raster',
        'source': satellite,
        'minzoom': 4,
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
          ],
          // Zero fade on Web 3D terrain RTT: avoids re-rendering 1024×1024
          // terrain FBOs every frame for 350 ms per arriving tile (satelliteLow
          // underneath keeps transitions seamless).
          'raster-fade-duration': enableWeb3dFeatures ? 0 : 350,
        },
      },
      // Real-time mountain & slope relief shading driven by sun azimuth,
      // from orbit to the region; closer in the 3D terrain and its cast
      // shadows show the relief and the photo stays clean (no pale sheen).
      <String, Object?>{
        'id': terrainHillshade,
        'type': 'hillshade',
        'source': demSource,
        'minzoom': 5,
        'maxzoom': 12.6,
        'paint': <String, Object?>{
          'hillshade-illumination-anchor': 'map',
          'hillshade-illumination-direction': _r(lighting.azimuth) % 360,
          'hillshade-exaggeration': hillshadeExaggeration(lighting),
          'hillshade-shadow-color': '#09101d',
          'hillshade-highlight-color': 'rgba(255, 244, 223, 0.45)',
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
      ..._lineLayers(lighting),
      <String, Object?>{
        'id': nightBandsLayer,
        'type': 'fill',
        'source': nightSource,
        'maxzoom': 7.5,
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
        'maxzoom': 12.2,
        'paint': <String, Object?>{
          'raster-opacity': cityLightsOpacity(lighting),
          'raster-fade-duration': enableWeb3dFeatures ? 0 : 200,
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

  /// Thin road lines (px), [extra] wider for the halo under them.
  static List<Object?> _roadWidth(double extra) => <Object?>[
    'interpolate',
    <Object?>['exponential', 1.5],
    <Object?>['zoom'],
    roadsStart,
    <Object?>[
      'match',
      <Object?>['get', 'class'],
      <String>['motorway', 'trunk'],
      1.1 + extra,
      <String>['primary', 'secondary'],
      0.9 + extra,
      'tertiary',
      0.7 + extra,
      0.45 + extra,
    ],
    18,
    <Object?>[
      'match',
      <Object?>['get', 'class'],
      <String>['motorway', 'trunk'],
      9 + extra * 1.6,
      <String>['primary', 'secondary'],
      7 + extra * 1.6,
      'tertiary',
      5.5 + extra * 1.6,
      'service',
      2.6 + extra * 1.6,
      4 + extra * 1.6,
    ],
  ];

  /// Footpaths and tracks (px), [extra] wider for the halo.
  static List<Object?> _trailWidth(double extra) => <Object?>[
    'interpolate',
    <Object?>['linear'],
    <Object?>['zoom'],
    trailsStart,
    0.8 + extra * 0.8,
    16,
    1.5 + extra,
    18,
    2.4 + extra * 1.3,
  ];

  static List<Object?> _fadeIn(double start, double to) => <Object?>[
    'interpolate',
    <Object?>['linear'],
    <Object?>['zoom'],
    start,
    0,
    start + 1,
    to,
  ];

  static List<Object?> _classes(List<String> classes) => <Object?>[
    'all',
    <Object?>[
      'in',
      <Object?>['get', 'class'],
      <Object?>['literal', classes],
    ],
    <Object?>[
      '!=',
      <Object?>['get', 'brunnel'],
      'tunnel',
    ],
  ];

  /// Roads, rail and trails over the photo, for finding the way with GPS:
  /// thin and clean, each on a soft dark halo. Trails (OSM paths, bridleways
  /// and tracks: hiking paths, forest tracks) are dashed in warm amber, which
  /// stands out from green forest, fields and rock.
  static List<Object?> _lineLayers(SceneLighting lighting) {
    final palette = groundPalette(lighting);
    const round = <String, Object?>{'line-cap': 'round', 'line-join': 'round'};
    // Real trails only: OSM paths, bridleways and tracks. Sidewalks,
    // crossings, cycle lanes and steps (subclass footway, cycleway, …) are
    // left out: in towns they wove dashed lines along and across every
    // street, which read like a strange route.
    const trailClasses = <Object?>[
      'all',
      <Object?>[
        '!=',
        <Object?>['get', 'brunnel'],
        'tunnel',
      ],
      <Object?>[
        'any',
        <Object?>[
          '==',
          <Object?>['get', 'class'],
          'track',
        ],
        <Object?>[
          'all',
          <Object?>[
            '==',
            <Object?>['get', 'class'],
            'path',
          ],
          <Object?>[
            'in',
            <Object?>[
              'coalesce',
              <Object?>['get', 'subclass'],
              'path',
            ],
            <Object?>[
              'literal',
              <String>['path', 'bridleway', 'track'],
            ],
          ],
        ],
      ],
    ];
    final roadClasses = _classes(_roadClasses);
    Map<String, Object?> line(
      String id,
      double start,
      Object? filter,
      Map<String, Object?> layout,
      Map<String, Object?> paint,
    ) => <String, Object?>{
      'id': id,
      'type': 'line',
      'source': 'osm',
      'source-layer': 'transportation',
      'minzoom': start,
      'filter': filter,
      'layout': layout,
      'paint': paint,
    };
    return <Object?>[
      line(trailCasing, trailsStart, trailClasses, round, <String, Object?>{
        'line-color': lineHalo,
        'line-width': _trailWidth(2.4),
        'line-blur': 1.2,
        'line-opacity': _fadeIn(trailsStart, 0.5),
      }),
      line(
        trails,
        trailsStart,
        trailClasses,
        const <String, Object?>{'line-cap': 'butt', 'line-join': 'round'},
        <String, Object?>{
          'line-color': _hex(palette.trail),
          'line-width': _trailWidth(0),
          'line-dasharray': const <double>[2.4, 1.6],
          'line-opacity': _fadeIn(trailsStart, 0.95),
        },
      ),
      line(
        railLines,
        roadsStart + 1,
        _classes(const <String>['rail', 'transit']),
        round,
        <String, Object?>{
          'line-color': _hex(palette.rail),
          'line-width': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            roadsStart + 1,
            0.6,
            18,
            2.4,
          ],
          'line-opacity': _fadeIn(roadsStart + 1, 0.8),
        },
      ),
      line(roadCasing, roadsStart, roadClasses, round, <String, Object?>{
        'line-color': lineHalo,
        'line-width': _roadWidth(1.6),
        'line-blur': 0.8,
        'line-opacity': _fadeIn(roadsStart, 0.55),
      }),
      line(roads, roadsStart, roadClasses, round, <String, Object?>{
        'line-color': _hex(palette.roads),
        'line-width': _roadWidth(0),
        'line-opacity': _fadeIn(roadsStart, 0.9),
      }),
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

  /// Line and label colours over the photo, synchronized with [nightness].
  static GroundPalette groundPalette(SceneLighting lighting) {
    final n = nightness(lighting);
    final g = _golden(lighting);
    Color tone(int day, int dusk, int night) {
      final warm = Color.lerp(Color(day), Color(dusk), 0.28 * g)!;
      return Color.lerp(warm, Color(night), n)!;
    }

    // Day: soft white roads, amber trails, light labels on a dark halo;
    // night: dimmed (the glowing night streets take over), never black.
    return GroundPalette(
      trail: tone(0xFFFFC46B, 0xFFFFD39A, 0xFF8E7A58),
      rail: tone(0xFFD6D2CA, 0xFFE0CDB8, 0xFF59637C),
      roads: tone(0xFFF7F3EA, 0xFFFFE5CA, 0xFF5A6480),
      label: tone(0xFFF7F4EE, 0xFFFFF0DE, 0xFFC4CBD9),
      labelHalo: tone(0xFF141924, 0xFF2A1E18, 0xFF0B0F18),
    );
  }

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
      // A touch under full brightness by day, so the photo sits in the
      // dark interface without looking muddy.
      brightnessMax: _r(_lerp(0.9 - 0.12 * g, 0.22, n)),
      saturation: _r(_lerp(0.06 + 0.10 * g, -0.42, n)),
      contrast: _r(_lerp(0.08, 0.14, n)),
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

  /// Hillshade strength follows daylight smoothly and fades out before the
  /// close-up, where the 3D terrain and its shadows carry the relief.
  static List<Object?> hillshadeExaggeration(SceneLighting lighting) {
    final e = _r(_lerp(0.36, 0.10, nightness(lighting)));
    return <Object?>[
      'interpolate',
      <Object?>['linear'],
      <Object?>['zoom'],
      9.5,
      e,
      12.5,
      0,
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
    // One colour for every building, as in the first web version: Overture
    // facade colours and materials (brick, glass…) made a patchwork, and
    // at night their warm tones turned purple next to the blue ones. Light
    // and shadows give the facades their depth.
    const day = Color(0xFFE4DFD6);
    const golden = Color(0xFFF4BE8C);
    const night = Color(0xFF263147);
    final lit = Color.lerp(day, golden, _golden(lighting) * 0.24)!;
    final c = Color.lerp(night, lit, facadeLight(lighting))!;
    return <Object?>['to-color', _hex(c)];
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
      SolarPhase.day => ('#7fb0ff', '#cfe0f7', '#b4c9e2'),
      SolarPhase.golden => ('#5a74b8', '#ffb27a', '#f2c9a4'),
      SolarPhase.night => ('#050812', '#10182e', '#090e1c'),
    };
    return <String, Object?>{
      'sky-color': skyColor,
      'horizon-color': horizon,
      'fog-color': fog,
      // Only a thin haze at the far horizon: the photo stays clear.
      'sky-horizon-blend': 0.6,
      'horizon-fog-blend': 0.5,
      'fog-ground-blend': 0.9,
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

/// Typed colour palette for the lines and labels over the photo.
class GroundPalette {
  const GroundPalette({
    required this.trail,
    required this.rail,
    required this.roads,
    required this.label,
    required this.labelHalo,
  });

  final Color trail;
  final Color rail;
  final Color roads;
  final Color label;
  final Color labelHalo;
}
