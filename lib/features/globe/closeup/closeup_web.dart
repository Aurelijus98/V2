import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:ui_web' as ui_web;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../../../core/geo/geo_point.dart';
import '../../../core/sun_calculator.dart';
import '../globe_destinations.dart';
import '../lighting/night_overlay.dart';
import '../lighting/scene_lighting.dart';
import '../space/globe_camera.dart';
import 'closeup_port.dart';
import 'closeup_style.dart';
import 'maplibre_interop.dart';

/// A close-up renderer and the widget that hosts it.
typedef CloseupLayer = ({CloseupPort port, Widget widget});

/// Web: MapLibre GL JS with satellite imagery, terrain, 3D buildings and a
/// lit city at night, hosted in an [HtmlElementView] above the space view.
CloseupLayer? createCloseup({
  required ValueNotifier<GlobeCamera> camera,
  required ValueListenable<EdgeInsets> insets,
  required double handoverZoom,
}) {
  final closeup = _WebCloseup(camera, insets, handoverZoom);
  return (port: closeup, widget: closeup.widget);
}

class _WebCloseup implements CloseupPort {
  _WebCloseup(this._camera, this._insets, this._handoverZoom) {
    _host.style
      ..position = 'absolute'
      ..inset = '0'
      ..width = '100%'
      ..height = '100%'
      ..opacity = '0'
      ..pointerEvents = 'none'
      ..transition = 'opacity ${_fade.inMilliseconds}ms ease';
    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int _) => _host,
    );
    _insets.addListener(_applyPadding);
    unawaited(_findOvertureRelease());
  }

  /// Newest Overture release from its catalogue (old releases are removed
  /// after a while); the bundled release name if the catalogue is down.
  Future<void> _findOvertureRelease() async {
    try {
      final response = await web.window
          .fetch(CloseupStyle.overtureCatalog.toJS)
          .toDart
          .timeout(const Duration(seconds: 4));
      if (!response.ok) throw StateError('HTTP ${response.status}');
      final text = (await response.text().toDart).toDart;
      final latest = (jsonDecode(text) as Map<String, Object?>)['latest'];
      _overtureRelease = latest is String && latest.isNotEmpty
          ? latest
          : CloseupStyle.fallbackOvertureRelease;
    } catch (_) {
      _overtureRelease = CloseupStyle.fallbackOvertureRelease;
    }
    _createWhenReady();
  }

  static int _instances = 0;
  static const Duration _fade = Duration(milliseconds: 450);

  /// Highest pitch MapLibre allows (degrees).
  static const double _maxPitch = 75;

  final ValueNotifier<GlobeCamera> _camera;
  final ValueListenable<EdgeInsets> _insets;
  final double _handoverZoom;
  final String _viewType = 'aurora-closeup-${_instances++}';
  final web.HTMLDivElement _host = web.HTMLDivElement();
  final ValueNotifier<bool> _active = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _covered = ValueNotifier<bool>(false);

  MlMap? _map;
  web.ResizeObserver? _resize;
  Timer? _waitForLibrary;
  Timer? _coverTimer;
  Timer? _lightingTimer;
  bool _styleReady = false;

  /// A programmatic flight is running (no hand-back, no tilt limit).
  bool _flying = false;
  bool _disposed = false;
  SceneLighting? _lighting;
  SubsolarPoint? _subsolar;
  bool? _nightBuildings;
  String? _overtureRelease;

  late final Widget widget = ValueListenableBuilder<bool>(
    valueListenable: _active,
    builder: (context, active, child) =>
        IgnorePointer(ignoring: !active, child: child),
    child: HtmlElementView(
      viewType: _viewType,
      onPlatformViewCreated: (_) => _createWhenReady(),
    ),
  );

  @override
  bool get available => _styleReady && !_disposed;

  @override
  ValueListenable<bool> get active => _active;

  @override
  ValueListenable<bool> get covered => _covered;

  // ------------------------------------------------------------- creation

  /// Creates the map once both the element and MapLibre GL JS (a deferred
  /// script) are there, and the first lighting has arrived.
  void _createWhenReady() {
    _waitForLibrary?.cancel();
    if (_tryCreate()) return;
    _waitForLibrary = Timer.periodic(const Duration(milliseconds: 250), (t) {
      if (_tryCreate()) t.cancel();
    });
  }

  bool _tryCreate() {
    if (_disposed) return true;
    if (_map != null) return true;
    final lighting = _lighting;
    final subsolar = _subsolar;
    final release = _overtureRelease;
    if (lighting == null ||
        subsolar == null ||
        release == null ||
        !mapLibreAvailable ||
        !pmTilesAvailable) {
      return false;
    }
    registerPmTilesProtocol();
    final cam = _camera.value;
    final lat = cam.center.latitude;
    final map = _map = MlMap(
      toJsObject(<String, Object?>{
        'style': CloseupStyle.document(
          lighting,
          subsolar,
          overtureRelease: release,
        ),
        'center': <double>[cam.center.longitude, lat],
        'zoom': CloseupStyle.toMapLibreZoom(cam.zoom, lat),
        'maxPitch': _maxPitch,
        // Deepest satellite level; closer only shows blurred pixels.
        'maxZoom': 19,
        'attributionControl': false,
        'renderWorldCopies': false,
        'fadeDuration': 180,
        'maxTileCacheZoomLevels': 6,
        'canvasContextAttributes': <String, Object?>{'antialias': true},
      }) as JSObject..['container'] = _host,
    );
    _nightBuildings = CloseupStyle.nightBuildings(lighting);
    map
      ..on('load', _onLoad.toJS)
      ..on('styleimagemissing', _onImageMissing.toJS)
      ..on('move', _onMove.toJS)
      // Missing tiles (404 past local imagery depth) are expected: keep them
      // out of the console instead of MapLibre's default error logging.
      ..on('error', ((MlEvent _) {}).toJS);
    _resize = web.ResizeObserver(
      ((JSArray<JSAny?> _, web.ResizeObserver _) => _map?.resize()).toJS,
    )..observe(_host);
    _applyPadding();
    return true;
  }

  void _onLoad(MlEvent _) {
    _styleReady = true;
    _flushLighting();
  }

  void _onImageMissing(MlEvent event) {
    final map = _map;
    if (map == null || event.id != CloseupStyle.windowPattern) return;
    if (map.hasImage(CloseupStyle.windowPattern)) return;
    const size = CloseupStyle.windowPatternSize;
    map.addImage(
      CloseupStyle.windowPattern,
      <String, Object?>{'width': size, 'height': size}.jsify()! as JSObject
        ..['data'] = CloseupStyle.windowPatternPixels().toJS,
      // Twice the density: about one window row per storey.
      toJsObject(<String, Object?>{'pixelRatio': 2}),
    );
  }

  void _applyPadding() {
    final i = _insets.value;
    _map?.setPadding(
      toJsObject(<String, double>{
        'top': i.top,
        'bottom': i.bottom,
        'left': i.left,
        'right': i.right,
      }),
    );
  }

  // --------------------------------------------------------------- camera

  /// MapLibre zoom where the space view takes over again, at [lat].
  double _handoverAt(double lat) =>
      CloseupStyle.toMapLibreZoom(_handoverZoom, lat);

  void _onMove(MlEvent event) {
    final map = _map;
    if (map == null || !_active.value) return;
    final c = map.getCenter();
    final zoom = map.getZoom();
    final spaceZoom = CloseupStyle.toSpaceZoom(zoom, c.lat);

    // Every move outside our own flights comes from the user (MapLibre does
    // not tag all gesture moves with their original DOM event).
    if (!_flying) {
      // Tilt opens up as the ground comes closer, and is gone by the time
      // the space view takes over (it has no pitch).
      final allowed = ((zoom - _handoverAt(c.lat) - 0.6) * 14).clamp(
        0.0,
        _maxPitch,
      );
      if (map.getPitch() > allowed + 0.5) map.setMaxPitch(allowed);
      if (spaceZoom < _handoverZoom - 0.15) {
        _exit(GeoPoint(c.lat, c.lng), spaceZoom);
        return;
      }
    }
    _camera.value = GlobeCamera(
      center: GeoPoint(c.lat, _wrap(c.lng)),
      zoom: spaceZoom,
    );
  }

  @override
  void preload(GlobeCamera camera) {
    final map = _map;
    if (map == null || _active.value) return;
    final lat = camera.center.latitude;
    map.jumpTo(
      toJsObject(<String, Object?>{
        'center': <double>[camera.center.longitude, lat],
        'zoom': CloseupStyle.toMapLibreZoom(camera.zoom, lat),
        'pitch': 0,
        'bearing': 0,
      }),
    );
  }

  @override
  void enter(GlobeCamera camera) {
    final map = _map;
    if (map == null || !available || _active.value) return;
    map
      ..stop()
      ..setMaxPitch(_maxPitch);
    preload(camera);
    _setActive(true);
  }

  void _exit(GeoPoint center, double spaceZoom) {
    _flying = false;
    _map?.stop();
    _setActive(false);
    _camera.value = GlobeCamera(
      center: GeoPoint(center.latitude, _wrap(center.longitude)),
      zoom: math.min(spaceZoom, _handoverZoom - 0.15),
    );
  }

  void _setActive(bool active) {
    _active.value = active;
    _host.style
      ..opacity = active ? '1' : '0'
      ..pointerEvents = active ? 'auto' : 'none';
    _coverTimer?.cancel();
    if (active) {
      _coverTimer = Timer(_fade, () => _covered.value = _active.value);
    } else {
      _covered.value = false;
    }
  }

  @override
  Future<void> flyTo(GlobeDestination destination) {
    final map = _map;
    if (map == null || !_active.value) return Future<void>.value();
    final done = Completer<void>();
    map
      ..stop()
      ..setMaxPitch(_maxPitch);
    _flying = true;
    map
      ..once(
        'moveend',
        ((MlEvent _) {
          _flying = false;
          if (!done.isCompleted) done.complete();
        }).toJS,
      )
      ..flyTo(
        toJsObject(<String, Object?>{
          'center': <double>[
            destination.target.longitude,
            destination.target.latitude,
          ],
          'zoom': destination.zoom,
          'pitch': destination.pitch,
          'bearing': destination.bearing,
          'speed': 0.9,
          'curve': 1.5,
          'essential': true,
        }),
      );
    return done.future;
  }

  // ------------------------------------------------------------- lighting

  @override
  void applyLighting(SceneLighting lighting, SubsolarPoint subsolar) {
    _lighting = lighting;
    _subsolar = subsolar;
    if (_map == null) {
      _createWhenReady();
      return;
    }
    // Slider scrubbing sends many updates a second; MapLibre gets ~8.
    _lightingTimer ??= Timer(const Duration(milliseconds: 120), () {
      _lightingTimer = null;
      _flushLighting();
    });
  }

  void _flushLighting() {
    final map = _map;
    final lighting = _lighting;
    final subsolar = _subsolar;
    if (map == null || !_styleReady || lighting == null || subsolar == null) {
      return;
    }
    void paint(String layer, String name, Object? value) =>
        map.setPaintProperty(layer, name, toJsObject(value));

    CloseupStyle.satellitePaint(lighting)
        .forEach((name, value) => paint(CloseupStyle.satellite, name, value));
    paint(
      CloseupStyle.cityLights,
      'raster-opacity',
      CloseupStyle.cityLightsOpacity(lighting),
    );
    paint(
      CloseupStyle.nightStreets,
      'line-opacity',
      CloseupStyle.nightStreetsOpacity(lighting),
    );
    final night = CloseupStyle.nightBuildings(lighting);
    if (night != _nightBuildings) {
      _nightBuildings = night;
      for (final id in CloseupStyle.dayBuildings) {
        map.setLayoutProperty(
          id,
          'visibility',
          (night ? 'none' : 'visible').toJS,
        );
      }
      for (final id in CloseupStyle.nightBuildingLayers) {
        map.setLayoutProperty(
          id,
          'visibility',
          (night ? 'visible' : 'none').toJS,
        );
      }
    }
    map
      ..setLight(toJsObject(CloseupStyle.light(lighting)))
      ..setSky(toJsObject(CloseupStyle.sky(lighting)));
    map
        .getSource(CloseupStyle.nightSource)
        ?.setData(parseJson(NightOverlay.geoJson(subsolar)));
  }

  static double _wrap(double longitude) => (longitude + 540) % 360 - 180;

  @override
  void dispose() {
    _disposed = true;
    _insets.removeListener(_applyPadding);
    _waitForLibrary?.cancel();
    _coverTimer?.cancel();
    _lightingTimer?.cancel();
    _resize?.disconnect();
    _map?.remove();
    _map = null;
    _active.dispose();
    _covered.dispose();
  }
}
