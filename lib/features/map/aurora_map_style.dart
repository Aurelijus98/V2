import 'dart:math' as math;
import 'dart:ui' show Color;

import '../../core/sun_calculator.dart';
import 'lighting/night_overlay.dart';
import 'lighting/scene_lighting.dart';

/// What the map draws the ground with.
enum MapImagery {
  /// The stylized vector map, from orbit to the street (optional):
  /// no photo tiles are requested while it is shown.
  vector,

  /// The satellite photo (Esri World Imagery) from orbit to the street —
  /// the default — with 3D terrain, 3D buildings and a hybrid labels overlay.
  satellite,
}

/// Unified MapLibre style document and dynamic lighting math shared across
/// **MapLibre Native (Android Vulkan/GLES3, iOS Metal, Desktop)** and
/// **MapLibre GL JS v6 (Web)**.
///
/// One seamless Earth from orbit to the street, built 100 % from free,
/// keyless sources. The default is the satellite photo with a hybrid labels
/// overlay; the stylized vector map is one tap away:
///  * NASA Blue Marble + Esri World Imagery ([MapImagery.satellite], the
///    default): a low-res copy of the same photo always lies underneath, so
///    zooming never shows black gaps. Hidden layers request no tiles.
///  * OpenFreeMap (OpenStreetMap vector tiles): oceans, lakes and rivers,
///    forests, sand, bare rock and glaciers, parks and towns, country
///    borders, capitals, town, district and street names, roads, rail and
///    hiking trails, and glowing night streets. No shop or business points.
///  * Mapterhorn DEM (terrarium): sculptural hillshade from orbit down to
///    the street, plus 3D terrain on the web.
///  * Overture Maps 3D buildings & building parts via `pmtiles://` (z14+),
///    drawn over the photo and the labels alike.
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
  static const String districtLabels = 'district-labels';
  static const String roadNamesMid = 'road-names-mid';
  static const String capitalLabels = 'capital-labels';
  static const String terrainHillshade = 'terrain-hillshade';
  static const String terrainRelief = 'terrain-relief';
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

  /// 3D buildings rise from here, complete a little closer.
  static const double buildingsStart = 14.0;
  static const double buildingsFull = 14.8;

  /// The stylized ground, bottom up: the globe's land colours (bundled
  /// tiles, tool/ground_tiles.py) under the region view, then OSM land
  /// cover, land use, parks and water.
  static const String groundTexture = 'ground-texture';
  static const String landcover = 'landcover';
  static const String landuse = 'landuse';
  static const String parks = 'parks';
  static const String water = 'water';
  static const String coast = 'water-coast';
  static const String waterways = 'waterways';

  /// Layers only the vector map shows (the photo replaces them). 3D
  /// buildings are NOT here: they rise over the photo too.
  static const List<String> vectorOnlyLayers = <String>[
    groundTexture,
    landcover,
    terrainRelief,
    landuse,
    parks,
    water,
    coast,
    waterways,
  ];

  /// Layers only the satellite map shows.
  static const List<String> imageryLayers = <String>[
    blueMarble,
    satelliteLow,
    satellite,
    clouds,
  ];

  /// Lines over the base map (OpenFreeMap / OpenMapTiles schema), bottom up.
  static const String trailCasing = 'trail-casing';
  static const String trails = 'trails';
  static const String railLines = 'rail-lines';
  static const String roadCasing = 'road-casing';
  static const String roads = 'roads';
  static const String streetNames = 'street-names';
  static const String houseNumbers = 'house-numbers';

  /// House numbers appear from here (MapLibre zoom).
  static const double houseNumbersStart = 16.5;

  static const String fallbackOvertureRelease = '2026-11-18.0';
  static const String overtureCatalog =
      'https://stac.overturemaps.org/catalog.json';

  static String overtureBuildings(String release) =>
      'pmtiles://https://tiles.overturemaps.org/$release/buildings.pmtiles';

  static const String satelliteTiles =
      'https://server.arcgisonline.com/ArcGIS/rest/services/'
      'World_Imagery/MapServer/tile/{z}/{y}/{x}?blankTile=false';

  /// NASA Black Marble city lights (web: their black ground made
  /// transparent by aurora_maplibre.js).
  static const String lightsTiles =
      'https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/'
      'VIIRS_Black_Marble/default/2016-01-01/'
      'GoogleMapsCompatible_Level8/{z}/{y}/{x}.png';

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

  /// Highways from the region view; the tiles add primary, secondary,
  /// tertiary and local streets as the camera comes closer. Rail and
  /// hiking trails a little closer.
  static const double roadsStart = 5.0;
  static const double railStart = 10.0;
  static const double trailsStart = 12.0;

  /// The dark halo under streets and trails, from the town view.
  static const double casingStart = 12.0;

  static int imageryTileSize({required bool retina}) => retina ? 128 : 256;

  /// Full MapLibre style document JSON.
  ///
  /// Uses Mercator for regional/city views (`zoom > 3.4`) on both MapLibre
  /// Native and Web (our GPU `earth.frag` shader renders the same palette
  /// as a 3D globe in orbit). When [enableWeb3dFeatures] is true (Web),
  /// includes root `terrain` and `sky`. [imagery] picks the ground; the
  /// other mode's layers are in the document but hidden, so switching is a
  /// visibility change and hidden layers fetch nothing.
  static Map<String, Object?> document(
    SceneLighting lighting,
    SubsolarPoint subsolar, {
    String overtureRelease = fallbackOvertureRelease,
    String? cloudTiles,
    bool retina = false,
    bool enableWeb3dFeatures = false,
    MapImagery imagery = MapImagery.vector,
    String demTileUrl = demTiles,
    String satelliteTileUrl = satelliteTiles,
    String glyphsUrl = glyphs,
    String lightsTileUrl = lightsTiles,
    String? groundTiles,
  }) {
    final photo = imagery == MapImagery.satellite;
    final photoLayout = <String, Object?>{'visibility': _visibility(photo)};
    final hillshade = hillshadeValues(lighting, imagery);
    final ground = groundColors(lighting, photo: photo);
    final palette = groundPalette(lighting, photo: photo);
    return <String, Object?>{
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
        if (groundTiles != null)
          groundTexture: <String, Object?>{
            'type': 'raster',
            'tiles': <String>[groundTiles],
            'tileSize': 256,
            'maxzoom': 5,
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
          'tiles': <String>[lightsTileUrl],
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
        'projection': <String, Object?>{'type': 'globe'},
        'terrain': <String, Object?>{
          'source': demSource,
          'exaggeration': webTerrainExaggeration,
        },
        'sky': skyJson(lighting),
      },
      'light': lightJson(lighting),
      'layers': <Object?>[
        // Bare land: OpenMapTiles has water polygons, not land ones.
        <String, Object?>{
          'id': 'space',
          'type': 'background',
          'paint': <String, Object?>{'background-color': _hex(ground.land)},
        },
        // ---------------------------------------------- satellite (hidden)
        <String, Object?>{
          'id': blueMarble,
          'type': 'raster',
          'source': blueMarble,
          // Under the photo until satelliteLow takes over at z9.5, so there
          // is never a dark gap between z8 and z10 while zooming.
          'maxzoom': 10.5,
          'layout': photoLayout,
          'paint': <String, Object?>{
            ...satellitePaintJson(lighting),
            'raster-fade-duration': enableWeb3dFeatures ? 0 : 300,
          },
        },
        // From a little below the underlay's own zoom, overlapping the
        // Blue Marble so there is never a gap while zooming.
        <String, Object?>{
          'id': satelliteLow,
          'type': 'raster',
          'source': satelliteLow,
          'minzoom': satelliteLowMaxZoom - 0.5,
          'layout': photoLayout,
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
          'layout': photoLayout,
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
            // Zero fade on Web 3D terrain RTT: avoids re-rendering terrain
            // FBOs every frame for 350 ms per arriving tile (satelliteLow
            // underneath keeps transitions seamless).
            'raster-fade-duration': enableWeb3dFeatures ? 0 : 350,
          },
        },
        // ---------------------------------------------- the vector ground
        // The globe's land colours under the region view, until OSM land
        // cover (from z7) has the detail.
        if (groundTiles != null)
          <String, Object?>{
            'id': groundTexture,
            'type': 'raster',
            'source': groundTexture,
            'maxzoom': 10,
            'layout': <String, Object?>{'visibility': _visibility(!photo)},
            'paint': <String, Object?>{
              ...groundTexturePaint(lighting),
              'raster-opacity': <Object?>[
                'interpolate',
                <Object?>['linear'],
                <Object?>['zoom'],
                7,
                1,
                9.5,
                0,
              ],
              'raster-fade-duration': 0,
            },
          },
        ..._groundLayers(photo, ground),
        // Mountains coloured by height, then sculptural relief from orbit
        // to the street, lit from the sun's azimuth; both under the water,
        // which stays calm and flat.
        <String, Object?>{
          'id': terrainRelief,
          'type': 'color-relief',
          'source': demSource,
          'layout': <String, Object?>{'visibility': _visibility(!photo)},
          'paint': <String, Object?>{
            'color-relief-color': reliefColor(lighting),
          },
        },
        <String, Object?>{
          'id': terrainHillshade,
          'type': 'hillshade',
          'source': demSource,
          'paint': <String, Object?>{
            'hillshade-illumination-anchor': 'map',
            'hillshade-illumination-direction': _r(lighting.azimuth) % 360,
            'hillshade-exaggeration': hillshade.exaggeration,
            'hillshade-shadow-color': hillshade.shadow,
            'hillshade-highlight-color': hillshade.highlight,
            'hillshade-accent-color': hillshade.accent,
          },
        },
        ..._waterLayers(photo, ground),
        // Country borders: a soft cool line from orbit, fainter in town.
        <String, Object?>{
          'id': countryBorders,
          'type': 'line',
          'source': 'osm',
          'source-layer': 'boundary',
          'maxzoom': 13,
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
            'line-color': _hex(ground.border),
            'line-width': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              2,
              0.7,
              8,
              1.4,
              12,
              1.8,
            ],
            'line-blur': 0.8,
            'line-opacity': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              2,
              0.3,
              7,
              0.42,
              10,
              0.3,
              12.8,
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
            'layout': photoLayout,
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
            'fill-opacity': photo
                ? NightOverlay.opacityExpression
                : nightBandsOpacity(lighting),
            'fill-antialias': false,
          },
        },
        // City lights at night only: by day the layer is off and loads
        // nothing.
        <String, Object?>{
          'id': cityLights,
          'type': 'raster',
          'source': cityLights,
          // Lights are a view from orbit: faded out by z5, long before the
          // low-res pixels could show as orange blobs over the imagery.
          'maxzoom': 5.5,
          'layout': <String, Object?>{
            'visibility': _visibility(cityLightsOn(lighting)),
          },
          'paint': <String, Object?>{
            'raster-opacity': cityLightsOpacity(lighting),
            // A soft cross-fade when a sharper zoom level of lights comes in
            // (no popping squares), smooth filtering when scaled.
            'raster-fade-duration': 240,
            'raster-resampling': 'linear',
            'raster-contrast': 0.15,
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
          'layout': <String, Object?>{
            'line-cap': 'round',
            'line-join': 'round',
          },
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
        // Uppercase English country labels with wide spacing, soft halo.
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
            'text-field': _name,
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
            'text-color': _rgba(ground.country),
            'text-halo-color': _rgba(ground.countryHalo),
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
        // City and town names, written lightly: the biggest from the
        // country view, towns from the region (the tiles bring them in),
        // villages and hamlets close in, still faintly there at street
        // level for context.
        <String, Object?>{
          'id': cityLabels,
          'type': 'symbol',
          'source': 'osm',
          'source-layer': 'place',
          'minzoom': 4,
          'maxzoom': 17.5,
          'filter': <Object?>[
            'all',
            <Object?>[
              'in',
              <Object?>['get', 'class'],
              <Object?>[
                'literal',
                <String>['city', 'town', 'village', 'hamlet'],
              ],
            ],
            <Object?>[
              '!=',
              <Object?>[
                'coalesce',
                <Object?>['get', 'capital'],
                0,
              ],
              2,
            ],
          ],
          'layout': <String, Object?>{
            'text-field': _name,
            'text-font': <String>['Noto Sans Regular'],
            'text-letter-spacing': 0.04,
            'text-size': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              4,
              <Object?>[
                'case',
                <Object?>['<=', _rank, 3],
                11.5,
                10,
              ],
              10,
              <Object?>[
                'match',
                <Object?>['get', 'class'],
                <String>['village', 'hamlet'],
                11,
                <Object?>[
                  'case',
                  <Object?>['<=', _rank, 3],
                  15,
                  12.5,
                ],
              ],
            ],
            'text-max-width': 8,
            'text-padding': 8,
            'symbol-sort-key': _rank,
          },
          'paint': <String, Object?>{
            'text-color': _rgba(ground.label),
            'text-halo-color': _rgba(ground.labelHalo),
            'text-halo-width': 1.1,
            'text-halo-blur': 1.4,
            'text-opacity': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              4,
              0,
              4.8,
              <Object?>[
                'match',
                <Object?>['get', 'class'],
                'city',
                0.9,
                0,
              ],
              7.5,
              <Object?>[
                'match',
                <Object?>['get', 'class'],
                <String>['village', 'hamlet'],
                0,
                0.9,
              ],
              11,
              <Object?>[
                'match',
                <Object?>['get', 'class'],
                <String>['village', 'hamlet'],
                0,
                0.9,
              ],
              12,
              0.85,
              12.5,
              0.85,
              14.5,
              0.55,
              16.5,
              0.5,
              17.5,
              0,
            ],
          },
        },
        // Districts, suburbs and neighbourhoods: the quarter names between
        // the city label and the street names.
        <String, Object?>{
          'id': districtLabels,
          'type': 'symbol',
          'source': 'osm',
          'source-layer': 'place',
          'minzoom': 11.5,
          'maxzoom': 17,
          'filter': <Object?>[
            'in',
            <Object?>['get', 'class'],
            <Object?>[
              'literal',
              <String>['suburb', 'quarter', 'neighbourhood'],
            ],
          ],
          'layout': <String, Object?>{
            'text-field': _name,
            'text-font': <String>['Noto Sans Regular'],
            'text-letter-spacing': 0.06,
            'text-size': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              11.5,
              10.5,
              14,
              12,
            ],
            'text-max-width': 8,
            'text-padding': 8,
            'symbol-sort-key': 6,
          },
          'paint': <String, Object?>{
            'text-color': _rgba(ground.label),
            'text-halo-color': _rgba(ground.labelHalo),
            'text-halo-width': 1.0,
            'text-halo-blur': 1.3,
            'text-opacity': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              11.5,
              0,
              12.5,
              0.8,
              16,
              0.75,
              17,
              0,
            ],
          },
        },
        // Capitals: clean, bright, with a soft cool glow, from orbit to the
        // region.
        <String, Object?>{
          'id': capitalLabels,
          'type': 'symbol',
          'source': 'osm',
          'source-layer': 'place',
          'minzoom': 2.5,
          'maxzoom': 13,
          'filter': <Object?>[
            'all',
            <Object?>[
              '==',
              <Object?>['get', 'class'],
              'city',
            ],
            <Object?>[
              '==',
              <Object?>['get', 'capital'],
              2,
            ],
          ],
          'layout': <String, Object?>{
            'text-field': _name,
            'text-font': <String>['Noto Sans Regular'],
            'text-letter-spacing': 0.06,
            'text-size': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              3,
              11.5,
              8,
              15,
            ],
            'text-max-width': 8,
            'text-padding': 6,
            'symbol-sort-key': 0,
          },
          'paint': <String, Object?>{
            'text-color': _rgba(ground.capital),
            'text-halo-color': _rgba(ground.capitalHalo),
            'text-halo-width': 2.4,
            'text-halo-blur': 2.6,
            'text-opacity': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              2.5,
              0,
              3.4,
              0.95,
              11,
              0.95,
              13,
              0,
            ],
          },
        },
        // 3D buildings last: drawn over the labels, so a name behind a
        // building is covered by it instead of floating on top (terrain
        // occlusion handles the mountains).
        ..._buildingLayers(lighting, photo: photo),
        // Road and street names and house numbers over the 3D buildings:
        // a name behind a building stays readable (symbols collide with each
        // other, so the city does not drown in text).
        // Main road names from the region view; local streets take over
        // at z15 (street-names). Line-placed and kept upright when the
        // camera rotates or tilts.
        <String, Object?>{
          'id': roadNamesMid,
          'type': 'symbol',
          'source': 'osm',
          'source-layer': 'transportation_name',
          'minzoom': 11,
          'maxzoom': 15,
          'filter': <Object?>[
            'all',
            <Object?>[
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
                ],
              ],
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
            'text-field': _name,
            'text-font': <String>['Noto Sans Bold'],
            'text-letter-spacing': 0.03,
            'text-size': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              11,
              10.5,
              14,
              12.5,
            ],
            'text-pitch-alignment': 'viewport',
            'text-rotation-alignment': 'map',
            'text-keep-upright': true,
            'text-max-angle': 30,
            'symbol-spacing': 450,
            'text-padding': 5,
          },
          'paint': <String, Object?>{
            'text-color': _hex(palette.label),
            'text-halo-color': _rgba(palette.labelHalo),
            'text-halo-width': 1.6,
            'text-halo-blur': 0.4,
            'text-opacity': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              11,
              0,
              11.8,
              0.95,
              14.5,
              0.95,
              15,
              0,
            ],
          },
        },
        // Street names along the streets, upright when tilted; only
        // above-ground streets. Drawn over the 3D buildings (like the road
        // names above) so a name is never swallowed by a roof.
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
            'text-font': <String>['Noto Sans Bold'],
            'text-letter-spacing': 0.02,
            'text-size': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              15,
              11.5,
              17,
              13.5,
              19,
              15.5,
            ],
            'text-pitch-alignment': 'viewport',
            'text-rotation-alignment': 'map',
            'text-keep-upright': true,
            'text-max-angle': 30,
            'symbol-spacing': 420,
            'text-padding': 6,
          },
          'paint': <String, Object?>{
            'text-color': _hex(palette.label),
            'text-halo-color': _rgba(palette.labelHalo),
            'text-halo-width': 1.7,
            'text-halo-blur': 0.4,
            'text-opacity': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              15,
              0,
              15.5,
              1,
            ],
          },
        },
        // House numbers from z16.5: small, upright and over the buildings,
        // so an address can be found on the street (OpenMapTiles
        // `housenumber` points).
        <String, Object?>{
          'id': houseNumbers,
          'type': 'symbol',
          'source': 'osm',
          'source-layer': 'housenumber',
          'minzoom': houseNumbersStart,
          'layout': <String, Object?>{
            'text-field': <Object?>['get', 'housenumber'],
            'text-font': <String>['Noto Sans Regular'],
            'text-size': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              houseNumbersStart,
              10,
              19,
              13,
            ],
            'text-pitch-alignment': 'viewport',
            'text-padding': 3,
            'symbol-sort-key': <Object?>[
              'to-number',
              <Object?>['get', 'housenumber'],
              0,
            ],
          },
          'paint': <String, Object?>{
            'text-color': _hex(palette.label),
            'text-halo-color': _rgba(palette.labelHalo),
            'text-halo-width': 1.5,
            'text-halo-blur': 0.3,
            'text-opacity': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              houseNumbersStart,
              0,
              houseNumbersStart + 0.4,
              0.9,
            ],
          },
        },
      ],
    };
  }

  static const List<Object?> _name = <Object?>[
    'coalesce',
    <Object?>['get', 'name_en'],
    <Object?>['get', 'name:en'],
    <Object?>['get', 'name'],
  ];

  static const List<Object?> _rank = <Object?>[
    'coalesce',
    <Object?>['get', 'rank'],
    10,
  ];

  static String _visibility(bool on) => on ? 'visible' : 'none';

  /// Forests, sand, rock and glaciers, towns and parks over the bare land.
  static List<Object?> _groundLayers(bool photo, GroundColors ground) {
    final layout = <String, Object?>{'visibility': _visibility(!photo)};
    return <Object?>[
      <String, Object?>{
        'id': landcover,
        'type': 'fill',
        'source': 'osm',
        'source-layer': 'landcover',
        'filter': <Object?>[
          'in',
          <Object?>['get', 'class'],
          <Object?>['literal', coverTones.keys.toList()],
        ],
        'layout': layout,
        'paint': <String, Object?>{
          'fill-color': landcoverColor(ground),
          // Glaciers from orbit; the rest arrives with the region view.
          'fill-opacity': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            6.5,
            <Object?>[
              'match',
              <Object?>['get', 'class'],
              'ice',
              1,
              0,
            ],
            8,
            1,
          ],
          'fill-antialias': true,
        },
      },
      <String, Object?>{
        'id': landuse,
        'type': 'fill',
        'source': 'osm',
        'source-layer': 'landuse',
        'minzoom': 8,
        'filter': <Object?>[
          'in',
          <Object?>['get', 'class'],
          <Object?>['literal', useTones.keys.toList()],
        ],
        'layout': layout,
        'paint': <String, Object?>{
          'fill-color': landuseColor(ground),
          'fill-opacity': _fadeIn(8, 1),
          'fill-antialias': true,
        },
      },
      // National parks and reserves: a faint pine tint (water drawn later
      // covers marine parks).
      <String, Object?>{
        'id': parks,
        'type': 'fill',
        'source': 'osm',
        'source-layer': 'park',
        'minzoom': 6,
        'layout': layout,
        'paint': <String, Object?>{
          'fill-color': _hex(ground.park),
          'fill-opacity': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            6,
            0,
            7,
            0.35,
            13,
            0.5,
          ],
          'fill-antialias': true,
        },
      },
    ];
  }

  /// Deep midnight ocean, navy lakes and rivers, and a soft lighter band
  /// of coastal water along every shore.
  static List<Object?> _waterLayers(bool photo, GroundColors ground) {
    final layout = <String, Object?>{'visibility': _visibility(!photo)};
    const solidWater = <Object?>[
      '!=',
      <Object?>['get', 'intermittent'],
      1,
    ];
    return <Object?>[
      <String, Object?>{
        'id': water,
        'type': 'fill',
        'source': 'osm',
        'source-layer': 'water',
        'filter': solidWater,
        'layout': layout,
        'paint': <String, Object?>{
          'fill-color': waterColor(ground),
          'fill-antialias': true,
        },
      },
      // Inside the shoreline (polygon area is on the right of every ring in
      // vector tiles, so a positive offset stays on the water).
      <String, Object?>{
        'id': coast,
        'type': 'line',
        'source': 'osm',
        'source-layer': 'water',
        'filter': <Object?>[
          'all',
          solidWater,
          <Object?>[
            '==',
            <Object?>['get', 'class'],
            'ocean',
          ],
        ],
        'layout': <String, Object?>{...layout, 'line-join': 'round'},
        'paint': <String, Object?>{
          'line-color': _hex(ground.water),
          'line-width': <Object?>[
            'interpolate',
            <Object?>['exponential', 1.4],
            <Object?>['zoom'],
            2,
            3,
            8,
            10,
            14,
            26,
          ],
          'line-offset': <Object?>[
            'interpolate',
            <Object?>['exponential', 1.4],
            <Object?>['zoom'],
            2,
            1.5,
            8,
            5,
            14,
            13,
          ],
          'line-blur': <Object?>[
            'interpolate',
            <Object?>['exponential', 1.4],
            <Object?>['zoom'],
            2,
            2.5,
            8,
            8,
            14,
            20,
          ],
          'line-opacity': 0.85,
        },
      },
      <String, Object?>{
        'id': waterways,
        'type': 'line',
        'source': 'osm',
        'source-layer': 'waterway',
        'filter': <Object?>[
          'all',
          solidWater,
          <Object?>[
            'in',
            <Object?>['get', 'class'],
            <Object?>[
              'literal',
              <String>['river', 'canal', 'stream'],
            ],
          ],
          <Object?>[
            '!=',
            <Object?>['get', 'brunnel'],
            'tunnel',
          ],
        ],
        'layout': <String, Object?>{
          ...layout,
          'line-cap': 'round',
          'line-join': 'round',
        },
        'paint': <String, Object?>{
          'line-color': _hex(ground.water),
          'line-width': <Object?>[
            'interpolate',
            <Object?>['exponential', 1.5],
            <Object?>['zoom'],
            3,
            <Object?>[
              'match',
              <Object?>['get', 'class'],
              'river',
              0.7,
              0.2,
            ],
            10,
            <Object?>[
              'match',
              <Object?>['get', 'class'],
              'river',
              1.6,
              0.6,
            ],
            18,
            <Object?>[
              'match',
              <Object?>['get', 'class'],
              'river',
              9,
              4,
            ],
          ],
          'line-opacity': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            3,
            0.8,
            8,
            1,
          ],
        },
      },
    ];
  }

  static List<Object?> _buildingLayers(
    SceneLighting lighting, {
    bool photo = false,
  }) {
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
          'minzoom': buildingsStart,
          'filter': ?sources[k].$2,
          'paint': <String, Object?>{
            'fill-extrusion-color': buildingColorExpression(
              lighting,
              photo: photo,
            ),
            'fill-extrusion-height': height,
            'fill-extrusion-base': sources[k].$3,
            'fill-extrusion-opacity': <Object?>[
              'interpolate',
              <Object?>['linear'],
              <Object?>['zoom'],
              buildingsStart,
              0,
              buildingsFull,
              1,
            ],
            // Flat walls lit by the sun's directional light: the
            // gradient's dark band at the foot looked like a seam.
            'fill-extrusion-vertical-gradient': false,
          },
        },
    ];
  }

  /// Road widths (px), [extra] wider for the soft dark casing: hairlines
  /// for highways from the region view, a clean hierarchy in town.
  static List<Object?> _roadWidth(double extra) => <Object?>[
    'interpolate',
    <Object?>['exponential', 1.55],
    <Object?>['zoom'],
    roadsStart,
    <Object?>[
      'match',
      <Object?>['get', 'class'],
      <String>['motorway', 'trunk'],
      0.5 + extra * 0.3,
      0.3 + extra * 0.3,
    ],
    10,
    <Object?>[
      'match',
      <Object?>['get', 'class'],
      <String>['motorway', 'trunk'],
      1.3 + extra * 0.6,
      <String>['primary', 'secondary'],
      0.9 + extra * 0.6,
      0.5 + extra * 0.6,
    ],
    18,
    <Object?>[
      'match',
      <Object?>['get', 'class'],
      <String>['motorway', 'trunk'],
      14.5 + extra * 1.6,
      <String>['primary', 'secondary'],
      11.0 + extra * 1.5,
      'tertiary',
      8.5 + extra * 1.4,
      'service',
      4.2 + extra * 1.2,
      6.4 + extra * 1.3,
    ],
  ];

  /// Footpaths and tracks (px), [extra] wider for the halo.
  static List<Object?> _trailWidth(double extra) => <Object?>[
    'interpolate',
    <Object?>['linear'],
    <Object?>['zoom'],
    trailsStart,
    0.6 + extra * 0.6,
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

  /// Roads, rail and trails, readable with GPS: a clean slate hierarchy on
  /// a soft dark halo. Trails (OSM paths, bridleways and tracks: hiking
  /// paths, forest tracks) are dashed in muted warm sand.
  static List<Object?> _lineLayers(SceneLighting lighting) {
    final palette = groundPalette(lighting);
    final ground = groundColors(lighting);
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
        'line-color': _hex(ground.casing),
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
        railStart,
        _classes(const <String>['rail', 'transit']),
        round,
        <String, Object?>{
          'line-color': _hex(palette.rail),
          'line-width': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            railStart,
            0.5,
            18,
            2.4,
          ],
          'line-opacity': _fadeIn(railStart, 0.8),
        },
      ),
      line(roadCasing, casingStart, roadClasses, round, <String, Object?>{
        'line-color': _hex(ground.casing),
        'line-width': _roadWidth(2.0),
        'line-blur': 0.9,
        'line-opacity': _fadeIn(casingStart, 0.85),
      }),
      line(roads, roadsStart, roadClasses, round, <String, Object?>{
        'line-color': roadColorExpression(lighting),
        'line-width': _roadWidth(0),
        'line-opacity': <Object?>[
          'interpolate',
          <Object?>['linear'],
          <Object?>['zoom'],
          roadsStart,
          0,
          roadsStart + 1,
          0.75,
          10,
          0.92,
          13,
          0.96,
        ],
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

  /// Lines and street names over the ground: white roads, brown trails and
  /// grey rail by day, the same lines lifted out of the dark ground at
  /// night (never darker than the land they cross).
  static GroundPalette groundPalette(
    SceneLighting lighting, {
    bool photo = false,
  }) {
    final k = groundKey(lighting);
    Color tone(int day, int dusk, int night) {
      final warm = Color.lerp(Color(day), Color(dusk), 0.22 * k.golden)!;
      return Color.lerp(warm, Color(night), k.night)!;
    }

    return GroundPalette(
      trail: tone(0xFFA0763F, 0xFFA2703B, 0xFF7A6A52),
      rail: tone(0xFF9DA1A8, 0xFF9E9A9C, 0xFF434B5C),
      roads: tone(0xFFFFFFFF, 0xFFFFF1DE, 0xFF363E50),
      // Over the photo: clean semi-transparent white with a dark halo,
      // readable on any imagery, day or night (a hybrid labels overlay).
      label: photo
          ? const Color(0xF2F7F9FC)
          : tone(0xFF333D4C, 0xFF3A3540, 0xFFD5DDE8),
      labelHalo: photo
          ? const Color(0xB3000000)
          : Color.lerp(
              const Color(0xE6FFFFFF),
              const Color(0xC4121826),
              k.night,
            )!,
    );
  }

  /// Every ground class keeps its own colour around the clock, as on a good
  /// street map; the sun only lights it. Each entry is (day, night): a
  /// fresh daylight atlas (green woods and grass, pale fields, sand, stone,
  /// white glaciers) and, after dark, the same hues deeper and moonlit,
  /// still green, sand and slate, never black.
  static const Map<String, (int, int)> coverTones = <String, (int, int)>{
    'wood': (0xFF9AC486, 0xFF1F3F2D),
    'grass': (0xFFB7D996, 0xFF294833),
    'farmland': (0xFFE3E2BC, 0xFF343C31),
    'wetland': (0xFFACD3C0, 0xFF213F3C),
    'sand': (0xFFF0DEAC, 0xFF4A4231),
    'rock': (0xFFD3CCC2, 0xFF3C3C45),
    'ice': (0xFFF3F7FB, 0xFF56647A),
  };

  /// Town and park land: warm grey homes, rose shops, lilac industry,
  /// green parks and pitches, sand schools, pink hospitals.
  static const Map<String, (int, int)> useTones = <String, (int, int)>{
    'residential': (0xFFDFD9CD, 0xFF2B3142),
    'commercial': (0xFFEBD5CD, 0xFF392F40),
    'retail': (0xFFEBD5CD, 0xFF392F40),
    'industrial': (0xFFDAD2DF, 0xFF312F45),
    'railway': (0xFFDAD4D8, 0xFF2F3041),
    'park': (0xFFA8D58A, 0xFF25482F),
    'grass': (0xFFB7D996, 0xFF294833),
    'cemetery': (0xFFC2D6B1, 0xFF2A3B30),
    'recreation_ground': (0xFFAAD891, 0xFF284A30),
    'pitch': (0xFF98D386, 0xFF285331),
    'playground': (0xFFB2DC9A, 0xFF2B4D33),
    'stadium': (0xFFB0D99A, 0xFF2A4A33),
    'school': (0xFFEEDDC3, 0xFF3B3541),
    'kindergarten': (0xFFEEDDC3, 0xFF3B3541),
    'college': (0xFFEEDDC3, 0xFF3B3541),
    'university': (0xFFEEDDC3, 0xFF3B3541),
    'hospital': (0xFFF0D3D1, 0xFF3F3043),
  };

  /// How deep the night ground sits under the table's night hues: as dark
  /// as the satellite photo after dusk, the hues still there.
  static const double nightDepth = 0.72;

  static Color _dark(Color c, double k) =>
      Color.from(alpha: c.a, red: c.r * k, green: c.g * k, blue: c.b * k);

  /// The moment's lighting, quantised (1/40 of the dusk, 1/10 of golden
  /// hour), so a timelapse does not restyle the map every frame.
  static ({double night, double golden}) groundKey(SceneLighting lighting) => (
    night: (nightness(lighting) * 40).roundToDouble() / 40,
    golden: (_golden(lighting) * 10).roundToDouble() / 10,
  );

  /// The ground's colours for [lighting]: day hues warmed a little at
  /// golden hour, eased into their night hues with the ground's darkening
  /// curve.
  static GroundColors groundColors(
    SceneLighting lighting, {
    bool photo = false,
  }) {
    final k = groundKey(lighting);
    Color c(int day, int night, {double warm = 0.12}) => Color.lerp(
      Color.lerp(Color(day), const Color(0xFFF2C79A), warm * k.golden)!,
      _dark(Color(night), nightDepth),
      k.night,
    )!;
    Color a(int day, int night) =>
        Color.lerp(Color(day), Color(night), k.night)!;
    Map<String, Color> tones(Map<String, (int, int)> table) => <String, Color>{
      for (final MapEntry(:key, :value) in table.entries)
        key: c(value.$1, value.$2, warm: key == 'ice' ? 0.05 : 0.12),
    };
    return (
      land: c(0xFFE8E3D7, 0xFF242A38),
      ocean: c(0xFF7DB5E3, 0xFF13294A, warm: 0.05),
      water: c(0xFF8DC1EA, 0xFF1B3B61, warm: 0.05),
      park: c(0xFF9FD283, 0xFF23472E),
      cover: tones(coverTones),
      use: tones(useTones),
      casing: c(0xFFC9C1B2, 0xFF151B27),
      border: a(0xFF9A8FB3, 0xFF8E9DBB),
      // Over the photo the labels are a hybrid overlay: semi-transparent
      // white with a dark halo, readable on any imagery.
      label: photo ? const Color(0xF2F7F9FC) : a(0xFF2F3A4A, 0xF0EEF2F7),
      labelHalo: photo ? const Color(0xB3000000) : a(0xDDFFFFFF, 0x99121826),
      country: photo ? const Color(0xF2F5F7FA) : a(0xFF55607A, 0xCCE2E8F0),
      countryHalo: photo ? const Color(0xB3000000) : a(0xC8FFFFFF, 0xB30B1018),
      capital: photo ? const Color(0xFFFFFFFF) : a(0xFF1B2533, 0xFFF8FAFC),
      capitalHalo: photo ? const Color(0xCC0B1018) : a(0xE6FFFFFF, 0x5260A5FA),
    );
  }

  static List<Object?> _matchClass(Map<String, Color> tones, Color fallback) =>
      <Object?>[
        'match',
        <Object?>['get', 'class'],
        for (final MapEntry(:key, :value) in tones.entries) ...<Object?>[
          key,
          _hex(value),
        ],
        _hex(fallback),
      ];

  static List<Object?> landcoverColor(GroundColors g) =>
      _matchClass(g.cover, g.cover['grass']!);

  static List<Object?> landuseColor(GroundColors g) =>
      _matchClass(g.use, g.use['residential']!);

  static List<Object?> waterColor(GroundColors g) => <Object?>[
    'match',
    <Object?>['get', 'class'],
    'ocean',
    _hex(g.ocean),
    _hex(g.water),
  ];

  /// Road colours: white streets and pale amber motorways by day; at night
  /// a slate-blue hierarchy a step lighter than the land, `#2c3342` local
  /// streets to `#4e5568` motorways.
  static List<Object?> roadColorExpression(SceneLighting lighting) {
    final n = groundKey(lighting).night;
    String shift(int day, int night) =>
        _hex(Color.lerp(Color(day), Color(night), n)!);
    return <Object?>[
      'match',
      <Object?>['get', 'class'],
      <String>['motorway', 'trunk'],
      shift(0xFFFFE2A3, 0xFF4E5568),
      <String>['primary', 'secondary'],
      shift(0xFFFFFFFF, 0xFF3F475A),
      'tertiary',
      shift(0xFFFFFFFF, 0xFF363E50),
      shift(0xFFFCFBF8, 0xFF2C3342),
    ];
  }

  /// The ground tiles are drawn in the daylight palette: after dusk they
  /// dim and cool towards the night colours with the rest of the ground.
  static Map<String, Object?> groundTexturePaint(SceneLighting lighting) {
    final n = groundKey(lighting).night;
    return <String, Object?>{
      'raster-brightness-max': _r(_lerp(1, 0.16, n)),
      'raster-saturation': _r(_lerp(0, -0.25, n)),
      'raster-hue-rotate': _r(_lerp(0, 8, n)),
    };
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

  /// Hillshade for [imagery]: over the vector ground a sculptural relief
  /// from orbit to the street (the 3D terrain and its cast shadows take
  /// over close in): soft lilac-grey shade and warm white light by day, ink
  /// shade and a moonlit rim at night; over the photo a light touch from the
  /// region view, gone before the close-up, where the photo has its own.
  static ({
    List<Object?> exaggeration,
    String shadow,
    String highlight,
    String accent,
  })
  hillshadeValues(SceneLighting lighting, MapImagery imagery) {
    final n = groundKey(lighting).night;
    if (imagery == MapImagery.satellite) {
      final e = _r(_lerp(0.36, 0.10, n));
      return (
        exaggeration: <Object?>[
          'interpolate',
          <Object?>['linear'],
          <Object?>['zoom'],
          5,
          0,
          6,
          e,
          9.5,
          e,
          12.5,
          0,
        ],
        shadow: '#03060b',
        highlight: 'rgba(170, 190, 220, ${_r(_lerp(0.2, 0.1, n))})',
        accent: '#0a0f17',
      );
    }
    final e = _lerp(1.0, 0.8, n);
    Color mix(int day, int night) => Color.lerp(Color(day), Color(night), n)!;
    return (
      exaggeration: <Object?>[
        'interpolate',
        <Object?>['linear'],
        <Object?>['zoom'],
        0,
        _r(0.62 * e),
        7,
        _r(0.55 * e),
        11,
        _r(0.42 * e),
        14,
        _r(0.24 * e),
        16,
        _r(0.12 * e),
      ],
      shadow: _rgba(mix(0xD9465072, 0xF203060B)),
      highlight: _rgba(mix(0x8CFFFCF2, 0x249AB4DC)),
      accent: _rgba(mix(0x996E7390, 0xCC0A0F17)),
    );
  }

  /// Mountains by height, under the hillshade: tan uplands, brown and grey
  /// rock, snow on the highest peaks (glaciers are their own land class),
  /// deeper and moonlit at night; transparent in the lowlands.
  static List<Object?> reliefColor(SceneLighting lighting) {
    final n = groundKey(lighting).night;
    String stop(int day, int night, double alpha) => _rgba(
      Color.lerp(Color(day), Color(night), n)!.withValues(alpha: alpha),
    );
    return <Object?>[
      'interpolate',
      <Object?>['linear'],
      <Object?>['elevation'],
      500,
      stop(0xFFC4B48A, 0xFF2B261C, 0),
      1400,
      stop(0xFFC4B286, 0xFF2B261C, 0.24),
      2400,
      stop(0xFFA8977F, 0xFF262321, 0.38),
      3600,
      stop(0xFFA29A90, 0xFF29282C, 0.44),
      5400,
      stop(0xFFB4AFAC, 0xFF2C2D33, 0.5),
      6400,
      stop(0xFFF6F8FB, 0xFF3F4856, 0.7),
      7600,
      stop(0xFFFFFFFF, 0xFF465064, 0.85),
    ];
  }

  /// The night bands over the region view: full strength over the day map
  /// (they are its night), lighter once the map itself is in its night
  /// colours, so the dark side keeps its hues.
  static List<Object?> nightBandsOpacity(SceneLighting lighting) {
    final k = _r(1 - 0.5 * groundKey(lighting).night);
    return <Object?>[
      'interpolate',
      <Object?>['linear'],
      <Object?>['zoom'],
      0,
      <Object?>[
        '*',
        <Object?>['get', 'alpha'],
        k,
      ],
      NightOverlay.fadeStartZoom,
      <Object?>[
        '*',
        <Object?>['get', 'alpha'],
        k,
      ],
      NightOverlay.fadeEndZoom,
      0,
    ];
  }

  /// City lights are drawn (and their tiles fetched) only after sunset.
  static bool cityLightsOn(SceneLighting lighting) =>
      nightness(lighting) > 0.01;

  /// Brightest from space, fading gently on the way down, gone by z5.3 so
  /// the country view never shows pixelated lights.
  static List<Object?> cityLightsOpacity(SceneLighting lighting) {
    final n = _r(nightness(lighting));
    return <Object?>[
      'interpolate',
      <Object?>['linear'],
      <Object?>['zoom'],
      2.5,
      _r(n * 0.9),
      3.5,
      _r(n * 0.72),
      4.5,
      _r(n * 0.3),
      5.3,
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
      _r(n * 0.42),
      13.5,
      _r(n * 0.3),
      15,
      _r(n * 0.14),
    ];
  }

  /// 3D buildings: warm light stone by day (a little warmer at golden
  /// hour), slate-blue after dark, a step lighter than the night ground;
  /// taller ones a touch lighter, lit by the sun's directional light.
  static List<Object?> buildingColorExpression(
    SceneLighting lighting, {
    bool photo = false,
  }) {
    final g = _golden(lighting);
    final dark = buildingNightness(lighting);
    String tone(int day, int golden, int night) {
      final sunlit = Color.lerp(Color(day), Color(golden), g * 0.3)!;
      var c = Color.lerp(sunlit, Color(night), dark)!;
      if (photo) {
        // Over the photo, neutral concrete reads better than warm stone.
        c = Color.lerp(
          c,
          Color.lerp(const Color(0xFFB3AEA6), const Color(0xFF333A48), dark)!,
          0.55,
        )!;
      }
      return _hex(c);
    }

    return <Object?>[
      'interpolate',
      <Object?>['linear'],
      _height,
      8,
      tone(0xFFE2DBCF, 0xFFE8CDAE, 0xFF2A2F3F),
      26,
      tone(0xFFE8E2D8, 0xFFEDD3B6, 0xFF323848),
      65,
      tone(0xFFF0ECE5, 0xFFF2DABF, 0xFF3B4254),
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

  /// Strong directional lighting for 3D extrusions with warm/cool contrast
  /// (warm sunlit key contrasting against cool dark slate shadowed walls).
  static ({List<double> position, Color color, double intensity}) lightValues(
    SceneLighting lighting,
  ) {
    final n = buildingNightness(lighting);
    final g = _golden(lighting);
    // Cool white by day so the slate stays slate (warm only at golden
    // hour); the sun's real height is the shadow layer's job: facades are
    // lit from at most 52° off the zenith, so roofs never sink to grey.
    final dayTint = Color.lerp(
      const Color(0xFFEFF3FF),
      const Color(0xFFFFC88A),
      0.7 * g,
    )!;
    const nightTint = Color(0xFFA4BFF0);
    final color = Color.lerp(dayTint, nightTint, n)!;
    final polar = _r((90.0 - lighting.elevation).clamp(28.0, 52.0));
    final intensity = _r(_lerp(0.62 + 0.08 * g, 0.42, n));
    return (
      position: <double>[1.35, _r(lighting.azimuth), polar],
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

  /// Web-only dark architectural atmosphere & horizon blend.
  static Map<String, Object?> skyJson(SceneLighting lighting) {
    final n = nightness(lighting);
    final g = _golden(lighting);
    String tone(int day, int golden, int night) => _hex(
      Color.lerp(Color.lerp(Color(day), Color(golden), g)!, Color(night), n)!,
    );
    return <String, Object?>{
      'sky-color': tone(0xFF7FA9D6, 0xFF5B6FA0, 0xFF050812),
      'horizon-color': tone(0xFFD9E6F2, 0xFFF0B98C, 0xFF0D1526),
      'fog-color': tone(0xFFDCE3E8, 0xFFE2C6AE, 0xFF0A0F18),
      'sky-horizon-blend': 0.55,
      'horizon-fog-blend': 0.55,
      'fog-ground-blend': 0.85,
      'atmosphere-blend': <Object?>[
        'interpolate',
        <Object?>['linear'],
        <Object?>['zoom'],
        0,
        1,
        7,
        0.7,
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

  static String _rgba(Color c) {
    int ch(double v) => (v * 255).round().clamp(0, 255);
    return 'rgba(${ch(c.r)}, ${ch(c.g)}, ${ch(c.b)}, ${_r(c.a)})';
  }

  /// Cast shadows (web): deep cool architectural navy-indigo shadows that give
  /// strong sculptural contrast on `#0f141c` ground and `#1e293b–#334155` roofs.
  static ({double strength, List<double> tint}) shadow(SceneLighting lighting) {
    final g = _golden(lighting);
    return (
      strength: _r(_smooth((lighting.elevation + 0.5) / 4.5) * 0.90),
      tint: <double>[
        _r(_lerp(0.40, 0.46, g)),
        _r(_lerp(0.46, 0.45, g)),
        _r(_lerp(0.60, 0.62, g)),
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

/// The vector ground's colours for one moment of the day.
typedef GroundColors = ({
  Color land,
  Color ocean,
  Color water,
  Color park,
  Map<String, Color> cover,
  Map<String, Color> use,
  Color casing,
  Color border,
  Color label,
  Color labelHalo,
  Color country,
  Color countryHalo,
  Color capital,
  Color capitalHalo,
});

/// Typed colour palette for the lines and labels over the ground.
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
