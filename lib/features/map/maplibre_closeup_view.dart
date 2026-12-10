import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:maplibre/maplibre.dart';

import '../../core/geo/geo_point.dart';
import '../../core/sun_calculator.dart';
import '../places/my_places.dart';
import '../search/search_pin.dart';
import 'analytics_map_bridge.dart';
import 'aurora_map_style.dart';
import 'lighting/night_overlay.dart';
import 'lighting/scene_lighting.dart';
import 'space/globe_camera.dart';
import 'two_finger_tilt.dart';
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

  static const Duration fadeDuration = Duration(milliseconds: 320);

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

  /// True while two fingers tilt (or are being judged): the map then holds
  /// its own two-finger pan and zoom (see [TwoFingerTilt]).
  final ValueNotifier<bool> twoFingerHold = ValueNotifier<bool>(false);

  /// Two-finger tilt: pitch by [degrees] at once.
  void pitchBy(double degrees) {
    final controller = _controller;
    if (controller == null || _disposed) return;
    final cam = controller.camera ?? controller.getCamera();
    final cap = math.max(pitchCap(cam.zoom), math.min(cam.pitch, maxPitch));
    final pitch = (cam.pitch + degrees).clamp(0.0, cap).toDouble();
    if (pitch == cam.pitch) return;
    unawaited(controller.moveCamera(CameraUpdate.position(pitch: pitch)));
  }

  Timer? _coverTimer;
  Timer? _lightingTimer;

  SceneLighting? _lighting;
  SceneLighting? _appliedLighting;
  SubsolarPoint? _subsolar;
  SubsolarPoint? _appliedSubsolar;
  ({
    double brightnessMax,
    double saturation,
    double contrast,
    double hueRotate,
  })?
  _appliedSat;
  GroundPalette? _appliedPalette;
  double? _appliedHillshadeAz;
  double? _appliedNightness;
  double? _appliedLightAz;
  double? _appliedLightPolar;
  Color? _appliedLightColor;
  double? _appliedLightIntensity;
  double? _facadeLight;
  String? _overtureRelease;

  bool _prepared = false;

  /// The ground the map draws: always the stylized 3D vector map.
  MapImagery _imagery = MapImagery.vector;
  MapImagery? _appliedImagery;
  ({double night, double golden})? _appliedGround;
  String? _appliedSky;
  bool? _appliedCityLights;

  /// Web: the bundled MapLibre GL JS is in place (the style waits for it).
  bool _engineLoaded = !kIsWeb;

  /// Web: terrain tiles without building bumps (aurora_terrain.js).
  String _demTileUrl = AuroraMapStyle.demTiles;

  /// Web: the photo in one colour at every zoom (aurora_imagery.js).
  String _satelliteTileUrl = AuroraMapStyle.satelliteTiles;

  /// Web: city lights without their black ground (aurora_maplibre.js).
  String _lightsTileUrl = AuroraMapStyle.lightsTiles;

  /// Web: glyphs with a monospace font for depth labels (aurora_glyphs.js).
  String _glyphsUrl = AuroraMapStyle.glyphs;
  bool _styleReady = false;
  bool _flying = false;
  int _flightToken = 0;
  bool _settling = false;
  bool _disposed = false;
  EdgeInsets? _appliedPadding;
  bool _paddingDirty = false;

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
              // No photo tile is fetched ahead unless the photo is shown.
              'imagery': _imagery.name,
              'glyphs': AuroraMapStyle.glyphs,
              'lights': AuroraMapStyle.lightsTiles,
              // Water surface and depth lines go under the roads and trails.
              'linesBelow': AuroraMapStyle.trailCasing,
              'dem': AuroraMapStyle.demTiles,
              'demSource': AuroraMapStyle.demSource,
              'terrainExaggeration': AuroraMapStyle.webTerrainExaggeration,
              // Sun shadows from the Overture buildings (aurora_shadows.js).
              'shadows': AuroraMapStyle.overture,
              // Tiles fetched ahead of the camera's motion (aurora_tiles.js).
              'watch': <Map<String, Object?>>[
                <String, Object?>{
                  'id': AuroraMapStyle.satellite,
                  'layer': AuroraMapStyle.satellite,
                  'maxZoom': 14.5,
                  'limit': 3,
                },
                <String, Object?>{
                  'id': AuroraMapStyle.satelliteLow,
                  'layer': AuroraMapStyle.satelliteLow,
                  'maxZoom': 14.5,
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
                  // Start pre-reading 3D building chunks at z11 around where
                  // you look so buildings are already in RAM on arrival at z13+.
                  'minZoom': 11,
                  'limit': 2,
                  'cap': 6,
                },
              ],
            })
            .then((urls) {
              _demTileUrl = urls['dem'] ?? _demTileUrl;
              _satelliteTileUrl = urls['satellite'] ?? _satelliteTileUrl;
              _glyphsUrl = urls['glyphs'] ?? _glyphsUrl;
              _lightsTileUrl = urls['lights'] ?? _lightsTileUrl;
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
      imagery: _imagery,
      demTileUrl: _demTileUrl,
      satelliteTileUrl: _satelliteTileUrl,
      glyphsUrl: _glyphsUrl,
      lightsTileUrl: _lightsTileUrl,
      groundTiles: kIsWeb
          ? '${Uri.base.resolve('tiles/ground/')}{z}/{x}/{y}.webp'
          : null,
    );
    _facadeLight = AuroraMapStyle.facadeLight(lighting);
    _appliedImagery = _imagery;
    _appliedGround = AuroraMapStyle.groundKey(lighting);
    _appliedSky = jsonEncode(AuroraMapStyle.skyJson(lighting));
    _appliedCityLights = AuroraMapStyle.cityLightsOn(lighting);
    _styleJson.value = jsonEncode(doc);
  }

  void handleMapCreated(MapController controller) {
    if (_disposed) return;
    _controller = controller;
    AnalyticsMapBridge.instance.closeupController = controller;
    _applyPadding();
  }

  void handleStyleLoaded(StyleController style) {
    if (_disposed) return;
    _style = style;
    _styleReady = true;
    _flushLighting();
    _applyImagery();
    if (!_ready.isCompleted) _ready.complete();
  }

  void _onInsetsChanged() => _applyPadding();

  void _applyPadding() {
    final controller = _controller;
    if (controller == null || !_styleReady || _disposed) return;
    final next = _insets.value;
    if (next == _appliedPadding) {
      _paddingDirty = false;
      return;
    }
    // Never call moveCamera/jumpTo during an active flight or exit ease:
    // MapLibre's jumpTo cancels running flyTo/easeTo animations immediately
    // (e.g., when the phone keyboard animates down after picking a search hit).
    if (_flying || _settling) {
      _paddingDirty = true;
      return;
    }
    _paddingDirty = false;
    _appliedPadding = next;
    unawaited(controller.moveCamera(CameraUpdate.position(padding: next)));
  }

  // ---------------------------------------------------------------- camera

  double? _prevSpaceZoom;

  /// Whether a camera move lets My Location's Follow Mode go: only one the
  /// user's fingers (or mouse) started, never our own flights or glides.
  static bool releasesFollow(CameraChangeReason reason) =>
      reason == CameraChangeReason.gesture;

  /// On the web the map's gestures are Flutter's, so MapLibre GL never sends
  /// the `dragstart` aurora_gps.js listens for: a pan reports it here.
  void handleCameraMoveStart(MapEventCameraMoveStart event) {
    if (kIsWeb && releasesFollow(event.reason)) setGpsFollow(false);
  }

  void handleCameraMove(MapEventCameraMove event) {
    AnalyticsMapBridge.instance.onCloseupCamera(event);
    if (_disposed || !active.value || _settling) return;
    final cam = event.camera;
    final spaceZoom = AuroraMapStyle.toSpaceZoom(cam.zoom, cam.center.lat);
    final prev = _prevSpaceZoom;
    _prevSpaceZoom = spaceZoom;
    final zoomingOut = prev == null || spaceZoom <= prev + 0.005;

    // Back to the space globe only when actively zooming OUT below the handover
    // zoom, preventing accidental exits when zooming in right after handover.
    final below = _handoverZoom - spaceZoom;
    if (!_flying &&
        zoomingOut &&
        (below > 0.35 ||
            (below > 0.12 && event.reason == CameraChangeReason.gesture))) {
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
    final level = fromStreet
        ? (current.pitch < 0.8 && current.bearing.abs() < 0.8)
        : current.pitch < 3.0;
    final handover = AuroraMapStyle.toMapLibreZoom(
      _handoverZoom - 0.12,
      current.center.lat,
    );
    final rise = math.max(0.0, current.zoom - handover);
    if (!level || (fromStreet && rise > 0.05)) {
      // Longer the higher it has to climb: ~1.5 s from the street.
      final ms = fromStreet ? (420 + 130 * rise).clamp(520, 1600).round() : 320;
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
    final padding = _insets.value;
    _appliedPadding = padding;
    _paddingDirty = false;
    unawaited(
      controller.moveCamera(
        CameraUpdate.position(
          center: Geographic(lon: camera.center.longitude, lat: lat),
          zoom: AuroraMapStyle.toMapLibreZoom(camera.zoom, lat),
          pitch: 0,
          bearing: 0,
          padding: padding,
        ),
      ),
    );
  }

  void enter(GlobeCamera camera) {
    final controller = _controller;
    if (controller == null || !available || active.value) return;
    _prevSpaceZoom = camera.zoom;
    unawaited(controller.stopCamera());
    preload(camera);
    _setActive(true);
  }

  void _exit(GeoPoint center, double spaceZoom) {
    _flying = false;
    unawaited(_controller?.stopCamera());
    // Sync the globe camera BEFORE flipping active/covered so the very first
    // visible globe frame aligns pixel-for-pixel at the exact exit zoom.
    _camera.value = GlobeCamera(
      center: GeoPoint(center.latitude, _wrap(center.longitude)),
      zoom: spaceZoom.clamp(GlobeCamera.minZoom, _handoverZoom - 0.08),
    );
    _setActive(false);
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
    bool continuing = false,
  }) async {
    final controller = _controller;
    if (controller == null || !active.value || _disposed) return;
    final token = ++_flightToken;
    _flying = true;
    setGpsFlightActive(true);
    final duration = continuing
        ? null
        : _flightDuration(controller, target, zoom);
    final padding = _insets.value;
    _appliedPadding = padding;
    _paddingDirty = false;
    try {
      await controller.animateCamera(
        CameraUpdate.position(
          center: Geographic(lon: target.longitude, lat: target.latitude),
          zoom: zoom,
          pitch: pitch.clamp(0.0, maxPitch),
          bearing: bearing,
          padding: padding,
        ),
        // Carrying on from the globe's dive: quick, then a long soft
        // landing (ease-out quint). City to city: a gentle lift-off too.
        animation: continuing
            ? const CameraAnimation.fly(
                duration: Duration(milliseconds: 3200),
                curve: Cubic(0.22, 1, 0.36, 1),
              )
            : CameraAnimation.fly(
                duration: duration,
                curve: const Cubic(0.42, 0, 0.18, 1),
              ),
      );
    } finally {
      if (token == _flightToken) {
        _flying = false;
        setGpsFlightActive(false);
        if (_paddingDirty) _applyPadding();
      }
    }
  }

  /// City to city: a flight timed by how far it goes (MapLibre's fly
  /// arcs out and back in on its own), about 1.1 s next door, 2 s across a
  /// city, 3 s to the next region and at most 4.2 s.
  static Duration flightDuration(double km, double zoomChange) {
    final ms = 800 + 340 * math.log(1 + km) / math.ln2 + 60 * zoomChange.abs();
    return Duration(milliseconds: ms.clamp(700, 4200).round());
  }

  Duration _flightDuration(
    MapController controller,
    GeoPoint target,
    double zoom,
  ) {
    try {
      final cam = controller.camera ?? controller.getCamera();
      final from = GeoPoint(cam.center.lat, cam.center.lon);
      return flightDuration(searchDistanceKm(from, target), zoom - cam.zoom);
    } catch (_) {
      return const Duration(milliseconds: 2200);
    }
  }

  /// The most tilt allowed at MapLibre [zoom]: all of [maxPitch] from z15,
  /// easing to flat by z8 (web/js/aurora_maplibre.js clamps every camera
  /// write to the same curve, so zooming out levels the view smoothly).
  static double pitchCap(double zoom) {
    final t = ((zoom - 8) / 7).clamp(0.0, 1.0);
    return maxPitch * t * t * (3 - 2 * t);
  }

  /// Auto-level for the app's own zoom (buttons, hold, keys): back out the
  /// camera levels (down from 38° between z16.5 and z11.5, and never above
  /// [pitchCap]); zooming in keeps the tilt the user chose and never adds
  /// any.
  static double _autoTilt(double zoom) {
    final t = ((zoom - 11.5) / 5).clamp(0.0, 1.0);
    return 38 * t * t * (3 - 2 * t);
  }

  @visibleForTesting
  static double tiltFor(double pitch, double fromZoom, double toZoom) {
    final level = math.min(0.0, _autoTilt(toZoom) - _autoTilt(fromZoom));
    return (pitch + level).clamp(0.0, pitchCap(toZoom)).toDouble();
  }

  double _tiltFor(double pitch, double fromZoom, double toZoom) =>
      tiltFor(pitch, fromZoom, toZoom);

  void zoomBy(double delta) {
    final controller = _controller;
    if (controller == null || !active.value || _settling || _disposed) return;
    final cam = controller.camera ?? controller.getCamera();
    final target = (cam.zoom + delta).clamp(1.0, 19.0);
    // The − button or key past the handover zoom: ease smoothly into the globe.
    if (delta < 0 &&
        AuroraMapStyle.toSpaceZoom(target, cam.center.lat) <
            _handoverZoom - 0.08) {
      final currentSpace = AuroraMapStyle.toSpaceZoom(cam.zoom, cam.center.lat);
      if (currentSpace > _handoverZoom + 0.15) {
        final edge = AuroraMapStyle.toMapLibreZoom(
          _handoverZoom - 0.12,
          cam.center.lat,
        );
        unawaited(
          controller.animateCamera(
            CameraUpdate.position(zoom: edge),
            animation: const CameraAnimation.ease(
              duration: Duration(milliseconds: 300),
            ),
          ),
        );
        return;
      }
      unawaited(_settleAndExit());
      return;
    }
    unawaited(
      controller.animateCamera(
        CameraUpdate.position(
          zoom: target,
          pitch: _tiltFor(cam.pitch, cam.zoom, target),
        ),
        animation: const CameraAnimation.ease(
          duration: Duration(milliseconds: 320),
          curve: Cubic(0.22, 1, 0.36, 1),
        ),
      ),
    );
  }

  /// One frame of press-and-hold zoom: an instant step by [delta] levels.
  /// The zoom is accumulated here, as the camera read back can lag a frame.
  void zoomStep(double delta) {
    final controller = _controller;
    if (controller == null || !active.value || _settling || _disposed) return;
    final now = DateTime.now();
    final cam = controller.camera ?? controller.getCamera();
    if (_stepZoom == null ||
        now.difference(_stepAt) > const Duration(milliseconds: 150)) {
      _stepZoom = cam.zoom;
      _stepPitch = cam.pitch;
    }
    _stepAt = now;
    final from = _stepZoom!;
    final target = (from + delta).clamp(1.0, 19.0);
    _stepZoom = target;
    _stepPitch = _tiltFor(_stepPitch, from, target);
    if (delta < 0 &&
        AuroraMapStyle.toSpaceZoom(target, cam.center.lat) <
            _handoverZoom - 0.08) {
      _stepZoom = null;
      unawaited(_settleAndExit());
      return;
    }
    unawaited(
      controller.moveCamera(
        CameraUpdate.position(zoom: target, pitch: _stepPitch),
      ),
    );
  }

  double? _stepZoom;
  double _stepPitch = 0;
  DateTime _stepAt = DateTime(0);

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

    final lightingChanged = lighting != _appliedLighting;
    final subsolarChanged = subsolar != _appliedSubsolar;
    if (!lightingChanged && !subsolarChanged) return;

    if (lightingChanged) {
      _appliedLighting = lighting;
      final photo = _imagery == MapImagery.satellite;
      final sat = AuroraMapStyle.satelliteValues(lighting);
      final palette = AuroraMapStyle.groundPalette(lighting, photo: photo);
      final light = AuroraMapStyle.lightValues(lighting);
      final nextFacadeLight = AuroraMapStyle.facadeLight(lighting);
      final nextNightness =
          (AuroraMapStyle.nightness(lighting) * 200).roundToDouble() / 200;
      final nextHillshadeAz = (lighting.azimuth % 360).roundToDouble();
      final groundKey = AuroraMapStyle.groundKey(lighting);
      final groundChanged = groundKey != _appliedGround;

      final satChanged = sat != _appliedSat;
      final paletteChanged =
          _appliedPalette == null ||
          palette.trail != _appliedPalette!.trail ||
          palette.rail != _appliedPalette!.rail ||
          palette.roads != _appliedPalette!.roads ||
          palette.label != _appliedPalette!.label ||
          palette.labelHalo != _appliedPalette!.labelHalo;
      final hillshadeDirChanged =
          _appliedHillshadeAz == null ||
          ((nextHillshadeAz - _appliedHillshadeAz!).abs() % 360) >= 1.0;
      final nightnessChanged = nextNightness != _appliedNightness;
      final facadeChanged = nextFacadeLight != _facadeLight;
      final lightAz = light.position[1];
      final lightPolar = light.position[2];
      final lightChanged =
          _appliedLightAz == null ||
          (lightAz - _appliedLightAz!).abs() >= 0.5 ||
          (lightPolar - _appliedLightPolar!).abs() >= 0.5 ||
          light.color != _appliedLightColor ||
          light.intensity != _appliedLightIntensity;

      // Only touch MapLibre paint properties that actually changed: in daytime
      // sat/palette/nightness/facades are constant, so zooming or panning does
      // not trigger style.batch() and invalidate 3D terrain RTT textures.
      if (satChanged ||
          groundChanged ||
          paletteChanged ||
          hillshadeDirChanged ||
          nightnessChanged ||
          facadeChanged ||
          lightChanged) {
        if (satChanged) _appliedSat = sat;
        if (groundChanged) _appliedGround = groundKey;
        if (paletteChanged) _appliedPalette = palette;
        if (hillshadeDirChanged) _appliedHillshadeAz = nextHillshadeAz;
        if (nightnessChanged) _appliedNightness = nextNightness;
        if (facadeChanged) _facadeLight = nextFacadeLight;
        if (lightChanged) {
          _appliedLightAz = lightAz;
          _appliedLightPolar = lightPolar;
          _appliedLightColor = light.color;
          _appliedLightIntensity = light.intensity;
        }

        style.batch(() {
          if (groundChanged) {
            _paintGround(
              style,
              AuroraMapStyle.groundColors(lighting, photo: photo),
              lighting,
            );
            _paintRelief(style, lighting);
          }
          if (satChanged) {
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
          }

          if (hillshadeDirChanged || nightnessChanged) {
            final hillshade = style.layers[AuroraMapStyle.terrainHillshade];
            if (hillshade is HillshadeStyleLayer) {
              if (hillshadeDirChanged) {
                hillshade.illuminationDirection = RawValue<List<num>>(
                  nextHillshadeAz,
                );
              }
              if (nightnessChanged) _paintHillshade(hillshade, lighting);
            }
          }

          if (paletteChanged) {
            void setLineColor(String id, Color color) {
              final layer = style.layers[id];
              if (layer is LineStyleLayer) layer.color = Literal<Color>(color);
            }

            for (final id in const <String>[
              AuroraMapStyle.streetNames,
              AuroraMapStyle.roadNamesMid,
              AuroraMapStyle.houseNumbers,
            ]) {
              final names = style.layers[id];
              if (names is SymbolStyleLayer) {
                names
                  ..textColor = Literal<Color>(palette.label)
                  ..textHaloColor = Literal<Color>(palette.labelHalo);
              }
            }
            setLineColor(AuroraMapStyle.trails, palette.trail);
            setLineColor(AuroraMapStyle.railLines, palette.rail);
            final roadsLayer = style.layers[AuroraMapStyle.roads];
            if (roadsLayer is LineStyleLayer) {
              roadsLayer.color = Expression<Color>.raw(
                AuroraMapStyle.roadColorExpression(lighting),
              );
            }
          }

          if (nightnessChanged) {
            final lightsLayer = style.layers[AuroraMapStyle.cityLights];
            if (lightsLayer is RasterStyleLayer) {
              lightsLayer.opacity = Expression<num>.raw(
                AuroraMapStyle.cityLightsOpacity(lighting),
              );
              final on = AuroraMapStyle.cityLightsOn(lighting);
              if (on != _appliedCityLights) {
                _appliedCityLights = on;
                lightsLayer.visible = on;
              }
            }

            final streetsLayer = style.layers[AuroraMapStyle.nightStreets];
            if (streetsLayer is LineStyleLayer) {
              streetsLayer.opacity = Expression<num>.raw(
                AuroraMapStyle.nightStreetsOpacity(lighting),
              );
            }
          }

          if (facadeChanged) {
            final expr = Expression<Color>.raw(
              AuroraMapStyle.buildingColorExpression(lighting, photo: photo),
            );
            for (final id in AuroraMapStyle.buildingLayers) {
              final layer = style.layers[id];
              if (layer is FillExtrusionStyleLayer) layer.color = expr;
            }
          }

          if (lightChanged) {
            style.light
              ..anchor = const Literal<LightAnchor>(LightAnchor.map)
              ..position = Literal<List<num>>(light.position)
              ..color = Literal<Color>(light.color)
              ..intensity = Literal<num>(light.intensity);
          }
        });
      }

      // Sky, horizon and fog follow the same day and night (web).
      final sky = AuroraMapStyle.skyJson(lighting);
      final skyKey = jsonEncode(sky);
      if (skyKey != _appliedSky) {
        _appliedSky = skyKey;
        setMapSky(sky);
      }

      final shadow = AuroraMapStyle.shadow(lighting);
      setShadowSun(
        lighting.azimuth,
        lighting.elevation,
        shadow.strength,
        shadow.tint,
      );
    }

    if (subsolarChanged) {
      _appliedSubsolar = subsolar;
      unawaited(
        style.sources.updateGeoJsonData(
          AuroraMapStyle.nightSource,
          GeoJsonData.json(NightOverlay.geoJsonMap(subsolar)),
        ),
      );
    }
  }

  /// Shows the satellite photo (default, with 3D buildings and the hybrid
  /// labels overlay) or the stylized vector ground. Only visibility and
  /// paint change: hidden layers fetch nothing.
  void setImagery(MapImagery imagery) {
    if (_disposed) return;
    _imagery = imagery;
    setMapImagery(imagery.name);
    _applyImagery();
  }

  void _applyImagery() {
    final style = _style;
    final lighting = _lighting;
    if (style == null || !_styleReady || _appliedImagery == _imagery) return;
    _appliedImagery = _imagery;
    final photo = _imagery == MapImagery.satellite;
    style.batch(() {
      for (final id in AuroraMapStyle.imageryLayers) {
        style.layers[id]?.visible = photo;
      }
      for (final id in AuroraMapStyle.vectorOnlyLayers) {
        style.layers[id]?.visible = !photo;
      }
      final hillshade = style.layers[AuroraMapStyle.terrainHillshade];
      if (hillshade is HillshadeStyleLayer && lighting != null) {
        _paintHillshade(hillshade, lighting);
      }
      if (lighting != null) {
        _paintRelief(style, lighting);
        // The label colours depend on the ground shown: white-on-dark halo
        // over the photo, the vector palette over the stylized ground.
        _paintGround(
          style,
          AuroraMapStyle.groundColors(lighting, photo: photo),
          lighting,
        );
        final palette = AuroraMapStyle.groundPalette(lighting, photo: photo);
        for (final id in const <String>[
          AuroraMapStyle.streetNames,
          AuroraMapStyle.roadNamesMid,
          AuroraMapStyle.houseNumbers,
        ]) {
          final names = style.layers[id];
          if (names is SymbolStyleLayer) {
            names
              ..textColor = Literal<Color>(palette.label)
              ..textHaloColor = Literal<Color>(palette.labelHalo);
          }
        }
        final expr = Expression<Color>.raw(
          AuroraMapStyle.buildingColorExpression(lighting, photo: photo),
        );
        for (final id in AuroraMapStyle.buildingLayers) {
          final layer = style.layers[id];
          if (layer is FillExtrusionStyleLayer) layer.color = expr;
        }
      }
    });
  }

  /// Hillshade and mountain colours and the night bands' strength, which
  /// follow the sun and the ground shown.
  void _paintRelief(StyleController style, SceneLighting lighting) {
    final hill = AuroraMapStyle.hillshadeValues(lighting, _imagery);
    const id = AuroraMapStyle.terrainHillshade;
    setMapPaint(id, 'hillshade-shadow-color', hill.shadow);
    setMapPaint(id, 'hillshade-highlight-color', hill.highlight);
    setMapPaint(id, 'hillshade-accent-color', hill.accent);
    setMapPaint(
      AuroraMapStyle.terrainRelief,
      'color-relief-color',
      AuroraMapStyle.reliefColor(lighting),
    );
    final bands = style.layers[AuroraMapStyle.nightBandsLayer];
    if (bands is FillStyleLayer) {
      bands.opacity = Expression<num>.raw(
        _imagery == MapImagery.satellite
            ? NightOverlay.opacityExpression
            : AuroraMapStyle.nightBandsOpacity(lighting),
      );
    }
  }

  /// The vector ground in its colours for this moment of the day.
  static void _paintGround(
    StyleController style,
    GroundColors ground,
    SceneLighting lighting,
  ) {
    final background = style.layers['space'];
    if (background is BackgroundStyleLayer) {
      background.color = Literal<Color>(ground.land);
    }
    void fill(String id, Expression<Color> color) {
      final layer = style.layers[id];
      if (layer is FillStyleLayer) layer.color = color;
    }

    void line(String id, Color color) {
      final layer = style.layers[id];
      if (layer is LineStyleLayer) layer.color = Literal<Color>(color);
    }

    void label(String id, Color color, Color halo) {
      final layer = style.layers[id];
      if (layer is SymbolStyleLayer) {
        layer
          ..textColor = Literal<Color>(color)
          ..textHaloColor = Literal<Color>(halo);
      }
    }

    final texture = style.layers[AuroraMapStyle.groundTexture];
    if (texture is RasterStyleLayer) {
      final paint = AuroraMapStyle.groundTexturePaint(lighting);
      texture
        ..brightnessMax = Literal<num>(paint['raster-brightness-max']! as num)
        ..saturation = Literal<num>(paint['raster-saturation']! as num)
        ..hueRotate = Literal<num>(paint['raster-hue-rotate']! as num);
    }
    fill(
      AuroraMapStyle.landcover,
      Expression<Color>.raw(AuroraMapStyle.landcoverColor(ground)),
    );
    fill(
      AuroraMapStyle.landuse,
      Expression<Color>.raw(AuroraMapStyle.landuseColor(ground)),
    );
    fill(AuroraMapStyle.parks, Literal<Color>(ground.park));
    fill(
      AuroraMapStyle.water,
      Expression<Color>.raw(AuroraMapStyle.waterColor(ground)),
    );
    line(AuroraMapStyle.coast, ground.water);
    line(AuroraMapStyle.waterways, ground.water);
    line(AuroraMapStyle.roadCasing, ground.casing);
    line(AuroraMapStyle.trailCasing, ground.casing);
    line(AuroraMapStyle.countryBorders, ground.border);
    label(AuroraMapStyle.cityLabels, ground.label, ground.labelHalo);
    label(AuroraMapStyle.districtLabels, ground.label, ground.labelHalo);
    label(AuroraMapStyle.countryLabels, ground.country, ground.countryHalo);
    label(AuroraMapStyle.capitalLabels, ground.capital, ground.capitalHalo);
  }

  /// Relief strength for the ground shown (the colours are shared).
  void _paintHillshade(HillshadeStyleLayer layer, SceneLighting lighting) {
    layer.exaggeration = Expression<num>.raw(
      AuroraMapStyle.hillshadeValues(lighting, _imagery).exaggeration,
    );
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
    twoFingerHold.dispose();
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
          child: _withTilt(
            ValueListenableBuilder<bool>(
              valueListenable: controller.paused,
              builder: (context, isPaused, _) => ValueListenableBuilder<bool>(
                valueListenable: controller.twoFingerHold,
                builder: (context, hold, _) => MapLibreMap(
                  paused: isPaused,
                  options: MapOptions(
                    style: MapStyle.json(styleJson),
                    initCamera: CameraUpdate.position(
                      center: Geographic(
                        lon: initialCamera.center.longitude,
                        lat: lat,
                      ),
                      zoom: AuroraMapStyle.toMapLibreZoom(
                        initialCamera.zoom,
                        lat,
                      ),
                      pitch: 0,
                      bearing: 0,
                      padding: insets,
                    ),
                    minZoom: 1,
                    maxZoom: 19,
                    minPitch: 0,
                    maxPitch: MapLibreCloseupController.maxPitch,
                    // On the web Flutter recognizes the map's gestures; its
                    // two-finger tilt is replaced by TwoFingerTilt, which also
                    // holds the pinch while a tilt is judged or running.
                    gestures: kIsWeb
                        ? MapGestures(twoFingerDrag: false, pinch: !hold)
                        : const MapGestures(),
                  ),
                  onMapCreated: controller.handleMapCreated,
                  onStyleLoaded: controller.handleStyleLoaded,
                  onCameraMoveStart: controller.handleCameraMoveStart,
                  onCameraMove: controller.handleCameraMove,
                  // A long press anywhere on the street map: its coordinates.
                  onClick: (event) {
                    SearchPin.clear();
                    AnalyticsMapBridge.instance.onCloseupClick(event);
                  },
                  onLongClick: (event) {
                    AnalyticsMapBridge.instance.onCloseupLongClick(event);
                    MapLongPress.report(
                      GeoPoint(event.point.lat, event.point.lon),
                    );
                  },
                  onError: (error) {
                    // Expected missing high-zoom tiles (404): stay quiet in release.
                    if (kDebugMode) debugPrint('[MapLibre] $error');
                  },
                  // The search pin: MapLibre Native draws it in the widget layer
                  // (projected every camera frame); the web has DOM markers in
                  // aurora_pin.js instead (no Flutter widgets over the map).
                  children: kIsWeb
                      ? const <Widget>[]
                      : const <Widget>[_SearchPinLayer()],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Web only: MapLibre Native keeps its own two-finger tilt.
  Widget _withTilt(Widget map) => kIsWeb
      ? TwoFingerTilt(
          onPitchBy: controller.pitchBy,
          holding: controller.twoFingerHold,
          child: map,
        )
      : map;
}

/// The search pin and the user's saved places on MapLibre Native, each on
/// its exact coordinate.
class _SearchPinLayer extends StatelessWidget {
  const _SearchPinLayer();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<MyPlace>>(
      valueListenable: MyPlaces.places,
      builder: (context, saved, _) => ValueListenableBuilder<SearchPinState?>(
        valueListenable: SearchPin.state,
        builder: (context, pin, _) {
          if (pin == null && saved.isEmpty) return const SizedBox.shrink();
          Geographic at(GeoPoint p) =>
              Geographic(lon: p.longitude, lat: p.latitude);
          return WidgetLayer(
            markers: <Marker>[
              for (final place in saved)
                Marker(
                  point: at(place.point),
                  size: SavedPinMarker.size,
                  alignment: SavedPinMarker.alignment,
                  child: SavedPinMarker(
                    key: ValueKey<String>(place.id),
                    car: place.kind == MyPlaceKind.car,
                    icon: place.icon,
                    title: place.mapBadgeLabel,
                  ),
                ),
              if (pin != null)
                Marker(
                  point: at(pin.point),
                  size: SearchPinMarker.size,
                  alignment: SearchPinMarker.alignment,
                  child: SearchPinMarker(
                    key: ValueKey<int>(pin.id),
                    dropped: pin.dropped,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
