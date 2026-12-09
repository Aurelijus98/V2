import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:maplibre/maplibre.dart';

import '../../core/geo/geo_point.dart';
import '../../core/sun_calculator.dart';
import 'aurora_map_style.dart';
import 'lighting/night_overlay.dart';
import 'lighting/scene_lighting.dart';
import 'space/globe_camera.dart';
import 'web/aurora_web.dart';

/// Unified street-level & 3D city renderer powered by the official `maplibre`
/// Flutter package:
///  * Android & iOS & Desktop: pure **MapLibre Native C++** (Vulkan/GLES3/Metal)
///    rendered directly into a Flutter `Texture` (zero WebView).
///  * Web: **MapLibre GL JS v6** + PMTiles from the exact same Dart code.
class MapLibreCloseupController {
  MapLibreCloseupController({
    required this._camera,
    required this._insets,
    required this._handoverZoom,
  }) {
    _insets.addListener(_onInsetsChanged);
    paused.addListener(_onPaused);
  }

  void _onPaused() => setMapPaused(paused.value);

  static const Duration fadeDuration = Duration(milliseconds: 620);

  /// Steeper on the web, towards the horizon (the terrain and sky are
  /// there); MapLibre Native keeps a lighter view.
  static const double maxPitch = kIsWeb ? 75.0 : 60.0;

  final ValueNotifier<GlobeCamera> _camera;
  final ValueListenable<EdgeInsets> _insets;
  final double _handoverZoom;

  final ValueNotifier<bool> active = ValueNotifier<bool>(false);
  final ValueNotifier<bool> covered = ValueNotifier<bool>(false);
  final ValueNotifier<bool> paused = ValueNotifier<bool>(false);
  final ValueNotifier<String?> _styleJson = ValueNotifier<String?>(null);

  final Completer<void> _ready = Completer<void>();

  MapController? _controller;
  StyleController? _style;
  Timer? _coverTimer;
  Timer? _lightingTimer;

  SceneLighting? _lighting;
  SubsolarPoint? _subsolar;
  double? _facadeLight;
  String? _overtureRelease;

  bool _prepared = false;

  /// Web: the bundled MapLibre GL JS is in place (the style waits for it).
  bool _engineLoaded = !kIsWeb;

  /// Web: terrain tiles without building bumps (aurora_terrain.js).
  String _demTileUrl = AuroraMapStyle.demTiles;

  /// Web: the photo in one colour at every zoom (aurora_imagery.js).
  String _satelliteTileUrl = AuroraMapStyle.satelliteTiles;
  bool _styleReady = false;
  bool _flying = false;
  bool _settling = false;
  bool _disposed = false;

  bool get available => _styleReady && !_disposed && _controller != null;
  ValueListenable<String?> get styleJson => _styleJson;

  // ------------------------------------------------------------- lifecycle

  void prepare() {
    if (_prepared || _disposed) return;
    _prepared = true;
    unawaited(_discoverOvertureRelease());
    if (!_engineLoaded) {
      unawaited(
        loadBundledMapLibre(<String, Object?>{
              'satellite': AuroraMapStyle.satelliteTiles,
              'dem': AuroraMapStyle.demTiles,
              'demSource': AuroraMapStyle.demSource,
              'terrainExaggeration': AuroraMapStyle.webTerrainExaggeration,
              // Sun shadows from the Overture buildings (aurora_shadows.js).
              'shadows': AuroraMapStyle.overture,
              // Low-poly trees in OSM woods and parks (aurora_trees.js).
              'trees': 'osm',
              // Street level: the drawn map where OSM knows the ground, the
              // photo where it does not (aurora_maplibre.js).
              'ground': <String, Object?>{
                'satellite': AuroraMapStyle.satellite,
                'low': AuroraMapStyle.satelliteLow,
                'drawn': <String>[
                  AuroraMapStyle.groundBase,
                  AuroraMapStyle.ground,
                  AuroraMapStyle.groundCover,
                  AuroraMapStyle.groundLanduse,
                ],
                'probe': <String>[
                  AuroraMapStyle.ground,
                  AuroraMapStyle.groundCover,
                  AuroraMapStyle.groundLanduse,
                  AuroraMapStyle.groundWater,
                ],
                'start': AuroraMapStyle.streetGroundStart,
                'full': AuroraMapStyle.streetGroundFull,
              },
              // Tiles fetched ahead of the camera's motion (aurora_tiles.js).
              'watch': <Map<String, Object?>>[
                // Only while the photo layer shows (not at drawn street
                // level).
                <String, Object?>{
                  'id': AuroraMapStyle.satellite,
                  'layer': AuroraMapStyle.satellite,
                  'limit': 3,
                },
                <String, Object?>{
                  'id': AuroraMapStyle.satelliteLow,
                  'limit': 1,
                },
                <String, Object?>{
                  'id': AuroraMapStyle.demSource,
                  'terrain': true,
                  'limit': 2,
                  'cap': 12,
                },
                <String, Object?>{'id': 'osm', 'limit': 2, 'cap': 16},
                <String, Object?>{
                  'id': AuroraMapStyle.overture,
                  'minZoom': 13,
                  'limit': 2,
                  'cap': 9,
                },
              ],
            })
            .then((urls) {
              _demTileUrl = urls['dem'] ?? _demTileUrl;
              _satelliteTileUrl = urls['satellite'] ?? _satelliteTileUrl;
            })
            .whenComplete(() {
              _engineLoaded = true;
              _buildInitialStyleIfReady();
            }),
      );
    }
  }

  /// The hidden map has every tile of its view: a handover now shows a
  /// finished picture, not one still filling in.
  bool get settled => available && mapTilesSettled();

  /// Ahead of a flight: warms the destination's tiles and, once the map
  /// exists, keeps it (hidden) at the final view so terrain and buildings
  /// are there on arrival; near the end the globe moves it to the handover.
  void prefetch(
    GeoPoint target, {
    required double zoom,
    required double pitch,
    required double bearing,
  }) {
    prepare();
    final release = _overtureRelease;
    prefetchDestination(<String, Object?>{
      'lng': target.longitude,
      'lat': target.latitude,
      if (release != null)
        'overture': AuroraMapStyle.overtureBuildings(release),
    });
    unawaited(
      whenReady(const Duration(seconds: 20)).then((ready) {
        final controller = _controller;
        if (!ready || controller == null || active.value || _disposed) return;
        unawaited(
          controller.moveCamera(
            CameraUpdate.position(
              center: Geographic(lon: target.longitude, lat: target.latitude),
              zoom: zoom,
              pitch: pitch.clamp(0.0, maxPitch),
              bearing: bearing,
              padding: _insets.value,
            ),
          ),
        );
      }),
    );
  }

  Future<bool> whenReady(Duration timeout) {
    prepare();
    return _ready.future
        .then((_) => true)
        .timeout(timeout, onTimeout: () => false);
  }

  Future<void> _discoverOvertureRelease() async {
    try {
      final response = await http
          .get(Uri.parse(AuroraMapStyle.overtureCatalog))
          .timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, Object?>) {
          final latest = decoded['latest'];
          if (latest is String && latest.isNotEmpty) {
            _overtureRelease = latest;
          }
        }
      }
    } catch (_) {
      // Offline or catalog unreachable: fall back to pinned release.
    }
    _overtureRelease ??= AuroraMapStyle.fallbackOvertureRelease;
    _buildInitialStyleIfReady();
  }

  void _buildInitialStyleIfReady() {
    if (_disposed || _styleJson.value != null || !_engineLoaded) return;
    final lighting = _lighting;
    final subsolar = _subsolar;
    final release = _overtureRelease;
    if (lighting == null || subsolar == null || release == null) return;

    final cloudTiles = kIsWeb
        ? '${Uri.base.resolve('tiles/clouds/')}{z}/{x}/{y}.webp'
        : null;
    final doc = AuroraMapStyle.document(
      lighting,
      subsolar,
      overtureRelease: release,
      cloudTiles: cloudTiles,
      retina: !kIsWeb,
      enableWeb3dFeatures: kIsWeb,
      demTileUrl: _demTileUrl,
      satelliteTileUrl: _satelliteTileUrl,
    );
    _facadeLight = AuroraMapStyle.facadeLight(lighting);
    _styleJson.value = jsonEncode(doc);
  }

  void handleMapCreated(MapController controller) {
    if (_disposed) return;
    _controller = controller;
    _applyPadding();
  }

  void handleStyleLoaded(StyleController style) {
    if (_disposed) return;
    _style = style;
    _styleReady = true;
    _flushLighting();
    if (!_ready.isCompleted) _ready.complete();
  }

  void _onInsetsChanged() => _applyPadding();

  void _applyPadding() {
    final controller = _controller;
    if (controller == null || !_styleReady || _disposed) return;
    unawaited(
      controller.moveCamera(CameraUpdate.position(padding: _insets.value)),
    );
  }

  // ---------------------------------------------------------------- camera

  void handleCameraMove(MapEventCameraMove event) {
    if (_disposed || !active.value || _settling) return;
    final cam = event.camera;
    final spaceZoom = AuroraMapStyle.toSpaceZoom(cam.zoom, cam.center.lat);

    // Back to the globe below the handover zoom: at once for a gesture,
    // and for any other move (buttons, keys, a fling) a little further
    // down, so the map never ends up as a flat world it cannot leave.
    final below = _handoverZoom - spaceZoom;
    if (!_flying &&
        (below > 0.35 ||
            (below > 0.08 && event.reason == CameraChangeReason.gesture))) {
      _settleAndExit();
      return;
    }

    _camera.value = GlobeCamera(
      center: GeoPoint(cam.center.lat, _wrap(cam.center.lon)),
      zoom: spaceZoom,
    );
  }

  /// The globe button: from any zoom, level the view, rise to the handover
  /// height and give the camera back to the globe.
  Future<void> exitToGlobe() => _settleAndExit(fromStreet: true);

  Future<void> _settleAndExit({bool fromStreet = false}) async {
    final controller = _controller;
    if (controller == null || _settling || _disposed) return;
    _settling = true;
    final current = controller.camera ?? controller.getCamera();
    final level = current.pitch < 0.8 && current.bearing.abs() < 0.8;
    final handover = AuroraMapStyle.toMapLibreZoom(
      _handoverZoom - 0.25,
      current.center.lat,
    );
    final rise = math.max(0.0, current.zoom - handover);
    if (!level || (fromStreet && rise > 0.05)) {
      // Longer the higher it has to climb: ~1.5 s from the street.
      final ms = fromStreet ? (420 + 130 * rise).clamp(520, 1600).round() : 520;
      await controller.animateCamera(
        CameraUpdate.position(
          pitch: 0,
          bearing: 0,
          zoom: handover,
          padding: _insets.value,
        ),
        animation: CameraAnimation.ease(duration: Duration(milliseconds: ms)),
      );
    }
    if (_disposed) return;
    _settling = false;
    final after = controller.camera ?? controller.getCamera();
    _exit(
      GeoPoint(after.center.lat, after.center.lon),
      AuroraMapStyle.toSpaceZoom(after.zoom, after.center.lat),
    );
  }

  void preload(GlobeCamera camera) {
    final controller = _controller;
    if (controller == null || active.value || _disposed) return;
    final lat = camera.center.latitude;
    unawaited(
      controller.moveCamera(
        CameraUpdate.position(
          center: Geographic(lon: camera.center.longitude, lat: lat),
          zoom: AuroraMapStyle.toMapLibreZoom(camera.zoom, lat),
          pitch: 0,
          bearing: 0,
          padding: _insets.value,
        ),
      ),
    );
  }

  void enter(GlobeCamera camera) {
    final controller = _controller;
    if (controller == null || !available || active.value) return;
    unawaited(controller.stopCamera());
    preload(camera);
    _setActive(true);
  }

  void _exit(GeoPoint center, double spaceZoom) {
    _flying = false;
    unawaited(_controller?.stopCamera());
    _setActive(false);
    _camera.value = GlobeCamera(
      center: GeoPoint(center.latitude, _wrap(center.longitude)),
      zoom: spaceZoom.clamp(GlobeCamera.minZoom, _handoverZoom - 0.08),
    );
  }

  void setPaused(bool value) {
    if (_disposed) return;
    // Never pause before the initial style finishes loading, or onStyleLoaded
    // would wait until resumed.
    final effective = value && _styleReady && !active.value;
    if (paused.value != effective) paused.value = effective;
  }

  void _setActive(bool value) {
    active.value = value;
    if (value && paused.value) paused.value = false;
    _coverTimer?.cancel();
    if (value) {
      _coverTimer = Timer(fadeDuration, () {
        if (!_disposed) covered.value = active.value;
      });
    } else {
      covered.value = false;
    }
  }

  Future<void> flyTo(
    GeoPoint target, {
    double zoom = 15.2,
    double pitch = 56,
    double bearing = 0,
  }) async {
    final controller = _controller;
    if (controller == null || !active.value || _disposed) return;
    _flying = true;
    try {
      await controller.animateCamera(
        CameraUpdate.position(
          center: Geographic(lon: target.longitude, lat: target.latitude),
          zoom: zoom,
          pitch: pitch.clamp(0.0, maxPitch),
          bearing: bearing,
          padding: _insets.value,
        ),
        animation: const CameraAnimation.fly(speed: 1.15),
      );
    } finally {
      _flying = false;
    }
  }

  void zoomBy(double delta) {
    final controller = _controller;
    if (controller == null || !active.value || _settling || _disposed) return;
    final cam = controller.camera ?? controller.getCamera();
    final target = (cam.zoom + delta).clamp(1.0, 19.0);
    // The − button or key past the handover zoom: back to the globe.
    if (AuroraMapStyle.toSpaceZoom(target, cam.center.lat) <
        _handoverZoom - 0.08) {
      unawaited(_settleAndExit());
      return;
    }
    unawaited(
      controller.animateCamera(
        CameraUpdate.position(zoom: target),
        animation: const CameraAnimation.ease(
          duration: Duration(milliseconds: 340),
        ),
      ),
    );
  }

  void panBy(Offset delta) {
    final controller = _controller;
    if (controller == null || !active.value || _settling || _disposed) return;
    final cam = controller.camera ?? controller.getCamera();
    final centerPx = controller.toScreenLocation(cam.center);
    final nextCenter = controller.toLngLat(centerPx + delta);
    unawaited(
      controller.animateCamera(
        CameraUpdate.position(center: nextCenter),
        animation: const CameraAnimation.ease(
          duration: Duration(milliseconds: 280),
        ),
      ),
    );
  }

  // ------------------------------------------------------------- lighting sync

  void applyLighting(SceneLighting lighting, SubsolarPoint subsolar) {
    _lighting = lighting;
    _subsolar = subsolar;
    if (_styleJson.value == null) {
      _buildInitialStyleIfReady();
      return;
    }
    // Throttle rapid slider drags / 20 Hz timelapse to ~12 Hz atomic batches.
    _lightingTimer ??= Timer(const Duration(milliseconds: 80), () {
      _lightingTimer = null;
      _flushLighting();
    });
  }

  void _flushLighting() {
    final style = _style;
    final lighting = _lighting;
    final subsolar = _subsolar;
    if (style == null || !_styleReady || lighting == null || subsolar == null) {
      return;
    }

    final sat = AuroraMapStyle.satelliteValues(lighting);
    final palette = AuroraMapStyle.groundPalette(lighting);
    final light = AuroraMapStyle.lightValues(lighting);
    final nextFacadeLight = AuroraMapStyle.facadeLight(lighting);
    final facadeChanged = nextFacadeLight != _facadeLight;
    if (facadeChanged) _facadeLight = nextFacadeLight;

    // Atomic native batch: every layer paint + 3D extrusion light updates in
    // one MapLibre Native C++ command group (zero tearing, 1 frame).
    style.batch(() {
      for (final id in const <String>[
        AuroraMapStyle.blueMarble,
        AuroraMapStyle.satelliteLow,
        AuroraMapStyle.satellite,
      ]) {
        final layer = style.layers[id];
        if (layer is RasterStyleLayer) {
          layer
            ..brightnessMax = Literal<num>(sat.brightnessMax)
            ..saturation = Literal<num>(sat.saturation)
            ..contrast = Literal<num>(sat.contrast)
            ..hueRotate = Literal<num>(sat.hueRotate);
        }
      }

      final hillshade = style.layers[AuroraMapStyle.terrainHillshade];
      if (hillshade is HillshadeStyleLayer) {
        hillshade
          ..illuminationDirection = RawValue<List<num>>(lighting.azimuth % 360)
          ..exaggeration = Literal<num>(
            AuroraMapStyle.hillshadeExaggeration(lighting),
          );
      }

      void setFillColor(String id, Color color) {
        final layer = style.layers[id];
        if (layer is FillStyleLayer) layer.color = Literal<Color>(color);
      }

      void setLineColor(String id, Color color) {
        final layer = style.layers[id];
        if (layer is LineStyleLayer) layer.color = Literal<Color>(color);
      }

      final base = style.layers[AuroraMapStyle.groundBase];
      if (base is BackgroundStyleLayer) {
        base.color = Literal<Color>(palette.land);
      }
      final relief = style.layers[AuroraMapStyle.groundHillshade];
      if (relief is HillshadeStyleLayer) {
        relief
          ..illuminationDirection = RawValue<List<num>>(lighting.azimuth % 360)
          ..exaggeration = Expression<num>.raw(
            AuroraMapStyle.groundHillshadeExaggeration(lighting),
          );
      }
      final names = style.layers[AuroraMapStyle.streetNames];
      if (names is SymbolStyleLayer) {
        names
          ..textColor = Literal<Color>(palette.label)
          ..textHaloColor = Literal<Color>(palette.labelHalo);
      }
      final cover = style.layers[AuroraMapStyle.groundCover];
      if (cover is FillStyleLayer) {
        cover.color = Expression<Color>.raw(
          AuroraMapStyle.coverColorExpression(palette),
        );
      }
      setLineColor(AuroraMapStyle.groundPaths, palette.path);
      setFillColor(AuroraMapStyle.ground, palette.ground);
      setFillColor(AuroraMapStyle.groundWater, palette.water);
      setLineColor(AuroraMapStyle.groundRail, palette.rail);
      setLineColor(AuroraMapStyle.groundRoadCasing, palette.roadCasing);
      setLineColor(AuroraMapStyle.groundRoads, palette.roads);

      final landuse = style.layers[AuroraMapStyle.groundLanduse];
      if (landuse is FillStyleLayer) {
        landuse.color = Expression<Color>.raw(<Object?>[
          'match',
          <Object?>['get', 'class'],
          'railway',
          _hex(palette.railway),
          _hex(palette.park),
        ]);
      }

      final lightsLayer = style.layers[AuroraMapStyle.cityLights];
      if (lightsLayer is RasterStyleLayer) {
        lightsLayer.opacity = Expression<num>.raw(
          AuroraMapStyle.cityLightsOpacity(lighting),
        );
      }

      final streetsLayer = style.layers[AuroraMapStyle.nightStreets];
      if (streetsLayer is LineStyleLayer) {
        streetsLayer.opacity = Expression<num>.raw(
          AuroraMapStyle.nightStreetsOpacity(lighting),
        );
      }

      if (facadeChanged) {
        final expr = Expression<Color>.raw(
          AuroraMapStyle.buildingColorExpression(lighting),
        );
        for (final id in AuroraMapStyle.buildingLayers) {
          final layer = style.layers[id];
          if (layer is FillExtrusionStyleLayer) layer.color = expr;
        }
      }

      style.light
        ..anchor = const Literal<LightAnchor>(LightAnchor.map)
        ..position = Literal<List<num>>(light.position)
        ..color = Literal<Color>(light.color)
        ..intensity = Literal<num>(light.intensity);
    });

    final shadow = AuroraMapStyle.shadow(lighting);
    setShadowSun(
      lighting.azimuth,
      lighting.elevation,
      shadow.strength,
      shadow.tint,
    );

    unawaited(
      style.sources.updateGeoJsonData(
        AuroraMapStyle.nightSource,
        GeoJsonData.json(NightOverlay.geoJsonMap(subsolar)),
      ),
    );
  }

  static String _hex(Color c) {
    String h(double v) =>
        (v * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
    return '#${h(c.r)}${h(c.g)}${h(c.b)}';
  }

  static double _wrap(double longitude) => (longitude + 540) % 360 - 180;

  void dispose() {
    _disposed = true;
    _insets.removeListener(_onInsetsChanged);
    paused.removeListener(_onPaused);
    setMapPaused(false);
    _coverTimer?.cancel();
    _lightingTimer?.cancel();
    _controller = null;
    _style = null;
    active.dispose();
    covered.dispose();
    paused.dispose();
    _styleJson.dispose();
  }
}

/// Hosts the unified [MapLibreMap] widget with GPU pause-when-hidden and smooth
/// opacity cross-fade from the 3D Space Globe.
class MapLibreCloseupView extends StatelessWidget {
  const MapLibreCloseupView({
    super.key,
    required this.controller,
    required this.initialCamera,
    required this.insets,
  });

  final MapLibreCloseupController controller;
  final GlobeCamera initialCamera;
  final EdgeInsets insets;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: controller.styleJson,
      builder: (context, styleJson, _) {
        if (styleJson == null) return const SizedBox.shrink();
        final lat = initialCamera.center.latitude;
        return ValueListenableBuilder<bool>(
          valueListenable: controller.active,
          builder: (context, isActive, child) {
            return IgnorePointer(
              ignoring: !isActive,
              child: AnimatedOpacity(
                opacity: isActive ? 1.0 : 0.0,
                duration: MapLibreCloseupController.fadeDuration,
                curve: Curves.easeInOut,
                child: child,
              ),
            );
          },
          child: ValueListenableBuilder<bool>(
            valueListenable: controller.paused,
            builder: (context, isPaused, _) => MapLibreMap(
              paused: isPaused,
              options: MapOptions(
                style: MapStyle.json(styleJson),
                initCamera: CameraUpdate.position(
                  center: Geographic(
                    lon: initialCamera.center.longitude,
                    lat: lat,
                  ),
                  zoom: AuroraMapStyle.toMapLibreZoom(initialCamera.zoom, lat),
                  pitch: 0,
                  bearing: 0,
                  padding: insets,
                ),
                minZoom: 1,
                maxZoom: 19,
                minPitch: 0,
                maxPitch: MapLibreCloseupController.maxPitch,
              ),
              onMapCreated: controller.handleMapCreated,
              onStyleLoaded: controller.handleStyleLoaded,
              onCameraMove: controller.handleCameraMove,
              onError: (_) {
                // Expected missing high-zoom tiles (404): keep logs quiet.
              },
            ),
          ),
        );
      },
    );
  }
}
