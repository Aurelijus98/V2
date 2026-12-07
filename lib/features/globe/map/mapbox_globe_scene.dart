import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/painting.dart' show Color, EdgeInsets;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

import '../../../core/async/latest_only_runner.dart';
import '../../../core/geo/geo_point.dart';
import '../../../core/sun_calculator.dart';
import '../globe_destinations.dart';
import '../lighting/night_overlay.dart';
import '../lighting/scene_lighting.dart';
import 'globe_scene_port.dart';

/// Mapbox implementation of [GlobeScenePort].
///
/// Every style mutation crosses the Dart → native platform channel. Lights
/// and the night overlay are therefore pushed through [LatestOnlyRunner]s:
/// while a push is in flight, intermediate values are dropped and only the
/// newest one is sent next, so a fast slider scrub never floods the bridge.
class MapboxGlobeScene implements GlobeScenePort {
  MapboxGlobeScene(this._map) {
    _lightsRunner = LatestOnlyRunner<SceneLighting>(
      _pushLighting,
      debugLabel: 'setStyleLights',
    );
    _overlayRunner = LatestOnlyRunner<SubsolarPoint>(
      _pushNightOverlay,
      debugLabel: 'nightOverlay',
    );
  }

  static const String basemapImportId = 'basemap';
  static const String terrainSourceId = 'aurora-terrain-dem';
  static const String skyLayerId = 'aurora-sky';
  static const String ambientLightId = 'aurora-ambient';
  static const String sunLightId = 'aurora-sun';

  static const int _flightDurationMs = 5200;
  static const int _lightTransitionMs = 320;

  final MapboxMap _map;
  late final LatestOnlyRunner<SceneLighting> _lightsRunner;
  late final LatestOnlyRunner<SubsolarPoint> _overlayRunner;

  BasemapLightPreset? _appliedPreset;
  bool _skyReady = false;
  bool _overlayReady = false;

  /// One-time style setup, run from `onStyleLoadedListener`: globe
  /// projection, 3D terrain, night overlay and sky atmosphere layers.
  ///
  /// Steps are isolated: a failure in one (e.g. terrain on a device without
  /// the DEM tiles cached offline) never prevents lights and the rest.
  Future<void> configureStyle() async {
    _appliedPreset = null;
    await _step('projection', _configureProjection);
    await _step('terrain', _configureTerrain);
    _overlayReady = await _step('night overlay', _configureNightOverlay);
    _skyReady = await _step('sky', _configureSky);
  }

  Future<void> _configureProjection() => _map.style.setProjection(
    StyleProjection(name: StyleProjectionName.globe),
  );

  Future<void> _configureTerrain() async {
    final style = _map.style;
    if (!await style.styleSourceExists(terrainSourceId)) {
      await style.addSource(
        RasterDemSource(
          id: terrainSourceId,
          url: 'mapbox://mapbox.mapbox-terrain-dem-v1',
          tileSize: 514,
          maxzoom: 14,
        ),
      );
    }
    await style.setStyleTerrain(
      jsonEncode(<String, Object>{
        'source': terrainSourceId,
        'exaggeration': <Object>[
          'interpolate',
          <Object>['linear'],
          <Object>['zoom'],
          4,
          1.6,
          10,
          1.4,
          15,
          1.2,
        ],
      }),
    );
  }

  Future<void> _configureNightOverlay() async {
    final style = _map.style;
    if (!await style.styleSourceExists(NightOverlay.sourceId)) {
      await style.addSource(
        GeoJsonSource(
          id: NightOverlay.sourceId,
          data: '{"type":"FeatureCollection","features":[]}',
          tolerance: 0.6,
        ),
      );
    }
    if (!await style.styleLayerExists(NightOverlay.layerId)) {
      // `middle` slot of Mapbox Standard: above land, water and roads,
      // below 3D buildings and labels — country names stay readable at night.
      // Antialiasing is off so translucent bands show no tile seams.
      await style.addLayer(
        FillLayer(
          id: NightOverlay.layerId,
          sourceId: NightOverlay.sourceId,
          slot: 'middle',
          fillColor: NightOverlay.color,
          fillOpacityExpression: NightOverlay.opacityExpression,
          fillEmissiveStrength: 1.0,
          fillAntialias: false,
        ),
      );
    }
  }

  Future<void> _configureSky() async {
    final style = _map.style;
    if (!await style.styleLayerExists(skyLayerId)) {
      await style.addLayer(
        SkyLayer(
          id: skyLayerId,
          skyType: SkyType.ATMOSPHERE,
          skyAtmosphereSunIntensity: 15,
          skyOpacity: 1,
        ),
      );
    }
  }

  static Future<bool> _step(String name, Future<void> Function() run) async {
    try {
      await run();
      return true;
    } catch (error, stack) {
      debugPrint('[MapboxGlobeScene] $name setup failed: $error\n$stack');
      return false;
    }
  }

  /// Logo, attribution and compass placed in the gaps between HUD panels;
  /// the scale bar is hidden. Margins are logical pixels.
  Future<void> placeOrnaments(EdgeInsets insets) async {
    const side = 14.0;
    await Future.wait(<Future<void>>[
      // The camera centre sits in the free space between the HUD panels.
      _map.setCamera(
        CameraOptions(
          padding: MbxEdgeInsets(
            top: insets.top,
            left: 0,
            bottom: insets.bottom,
            right: 0,
          ),
        ),
      ),
      _map.logo.updateSettings(
        LogoSettings(
          position: OrnamentPosition.BOTTOM_LEFT,
          marginLeft: insets.left + side,
          marginBottom: insets.bottom + 6,
        ),
      ),
      _map.attribution.updateSettings(
        AttributionSettings(
          position: OrnamentPosition.BOTTOM_LEFT,
          iconColor: const Color(0x99FFFFFF).toARGB32(),
          marginLeft: insets.left + side + 88,
          marginBottom: insets.bottom + 6,
        ),
      ),
      _map.compass.updateSettings(
        CompassSettings(
          position: OrnamentPosition.TOP_RIGHT,
          marginTop: insets.top + 10,
          marginRight: insets.right + side,
          fadeWhenFacingNorth: true,
        ),
      ),
      _map.scaleBar.updateSettings(ScaleBarSettings(enabled: false)),
    ]);
  }

  /// Exact centre of the current camera.
  Future<GeoPoint> cameraCenter() async {
    final state = await _map.getCameraState();
    final c = state.center.coordinates;
    return GeoPoint(c.lat.toDouble(), c.lng.toDouble());
  }

  @override
  void applyLighting(SceneLighting lighting) => _lightsRunner.submit(lighting);

  @override
  void applyNightOverlay(SubsolarPoint subsolar) =>
      _overlayRunner.submit(subsolar);

  @override
  Future<void> flyTo(GlobeDestination destination) {
    return _map.flyTo(
      CameraOptions(
        center: Point(
          coordinates: Position(
            destination.target.longitude,
            destination.target.latitude,
          ),
        ),
        zoom: destination.zoom,
        pitch: destination.pitch,
        bearing: destination.bearing,
      ),
      MapAnimationOptions(duration: _flightDurationMs),
    );
  }

  void dispose() {
    _lightsRunner.dispose();
    _overlayRunner.dispose();
  }

  // ---------------------------------------------------------------------------

  /// One lighting frame. When the basemap preset flips (day ⇄ night) it is
  /// applied first, so the root lights set afterwards always win over the
  /// preset's own lights; lights and sky atmosphere then go concurrently.
  /// The runner awaits the whole frame before releasing the next one.
  Future<void> _pushLighting(SceneLighting light) async {
    final style = _map.style;

    if (_appliedPreset != light.preset) {
      // `night` lights up building windows, street lamps and landmarks.
      await style.setStyleImportConfigProperty(
        basemapImportId,
        'lightPreset',
        light.preset.configValue,
      );
      _appliedPreset = light.preset;
    }

    final transition = TransitionOptions(
      duration: _lightTransitionMs,
      delay: 0,
      enablePlacementTransitions: false,
    );

    await Future.wait(<Future<void>>[
      style.setLights(
        AmbientLight(
          id: ambientLightId,
          color: light.ambientColor.toARGB32(),
          colorTransition: transition,
          intensity: light.ambientIntensity,
          intensityTransition: transition,
        ),
        DirectionalLight(
          id: sunLightId,
          castShadows: true,
          // [azimuthal angle, polar angle], polar = (90 − elevation) ∈ [0, 90]
          direction: light.lightDirection,
          directionTransition: transition,
          color: light.directionalColor.toARGB32(),
          colorTransition: transition,
          intensity: light.directionalIntensity,
          intensityTransition: transition,
          shadowIntensity: light.shadowIntensity,
          shadowIntensityTransition: transition,
        ),
      ),
      if (_skyReady)
        style.setStyleLayerProperties(
          skyLayerId,
          jsonEncode(<String, Object>{
            'sky-atmosphere-sun': light.skySunDirection,
            'sky-atmosphere-sun-intensity': light.skySunIntensity,
            'sky-atmosphere-color': _rgba(light.skyColor),
            'sky-atmosphere-halo-color': _rgba(light.skyHaloColor),
          }),
        ),
    ]);
  }

  Future<void> _pushNightOverlay(SubsolarPoint subsolar) async {
    if (!_overlayReady) return;
    await _map.style.setStyleSourceProperty(
      NightOverlay.sourceId,
      'data',
      NightOverlay.geoJson(subsolar),
    );
  }

  static String _rgba(Color c) =>
      'rgba(${(c.r * 255).round()}, ${(c.g * 255).round()}, '
      '${(c.b * 255).round()}, ${c.a.toStringAsFixed(3)})';
}
