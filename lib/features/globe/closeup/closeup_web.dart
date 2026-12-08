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

/// Web: MapLibre GL JS with satellite imagery, terrain and 3D buildings,
/// hosted in an [HtmlElementView] above the space view.
///
/// Nothing is downloaded until [CloseupPort.prepare]: the space view asks
/// for it only when the camera nears the handover zoom or a flight starts,
/// so the first screen loads just the globe.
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
      ..transition = 'opacity ${_fade.inMilliseconds}ms ease-in-out';
    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int _) => _host,
    );
    _insets.addListener(_applyPadding);
  }

  static int _instances = 0;

  /// Cross-fade between the space view and the map.
  static const Duration _fade = Duration(milliseconds: 750);

  /// Highest pitch MapLibre allows (degrees).
  static const double _maxPitch = 75;

  final ValueNotifier<GlobeCamera> _camera;
  final ValueListenable<EdgeInsets> _insets;
  final double _handoverZoom;
  final String _viewType = 'aurora-closeup-${_instances++}';
  final web.HTMLDivElement _host = web.HTMLDivElement();
  final ValueNotifier<bool> _active = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _covered = ValueNotifier<bool>(false);
  final Completer<void> _ready = Completer<void>();

  MlMap? _map;
  web.ResizeObserver? _resize;
  Timer? _coverTimer;
  Timer? _lightingTimer;
  Timer? _loadFallback;
  bool _prepared = false;
  bool _scriptsLoaded = false;
  bool _viewCreated = false;
  bool _styleReady = false;
  bool _disposed = false;

  /// A programmatic camera move is running (no hand-back check).
  bool _flying = false;

  /// Straightening up before handing back to the space view.
  bool _settling = false;
  SceneLighting? _lighting;
  SubsolarPoint? _subsolar;
  double? _facadeLight;
  ShadowLayer? _shadows;
  String? _overtureRelease;

  /// High-density screen: photo tiles one zoom level sharper.
  final bool _retina = web.window.devicePixelRatio >= 1.5;
  final bool _desktop = !web.window.navigator.userAgent.contains('Mobi');

  /// Tile URLs already requested ahead of a flight.
  final Set<String> _prefetched = <String>{};

  late final Widget widget = ValueListenableBuilder<bool>(
    valueListenable: _active,
    builder: (context, active, child) =>
        IgnorePointer(ignoring: !active, child: child),
    child: HtmlElementView(
      viewType: _viewType,
      onPlatformViewCreated: (_) {
        _viewCreated = true;
        _createWhenReady();
      },
    ),
  );

  @override
  bool get available => _styleReady && !_disposed;

  @override
  ValueListenable<bool> get active => _active;

  @override
  ValueListenable<bool> get covered => _covered;

  // ------------------------------------------------------------- creation

  @override
  void prepare() {
    if (_prepared || _disposed) return;
    _prepared = true;
    unawaited(_loadScripts());
    unawaited(_findOvertureRelease());
  }

  @override
  Future<bool> whenReady(Duration timeout) {
    prepare();
    return _ready.future
        .then((_) => true)
        .timeout(timeout, onTimeout: () => false);
  }

  /// MapLibre GL JS and the PMTiles reader, injected on first use (they
  /// are ~1 MB that the space view never needs).
  Future<void> _loadScripts() async {
    final head = web.document.head;
    if (head == null) return;
    if (web.document.querySelector('link[data-aurora-maplibre]') == null) {
      head.append(
        web.HTMLLinkElement()
          ..rel = 'stylesheet'
          ..href = 'vendor/maplibre-gl/maplibre-gl.css'
          ..setAttribute('data-aurora-maplibre', ''),
      );
    }
    try {
      await Future.wait(<Future<void>>[
        if (!mapLibreAvailable) _script('vendor/maplibre-gl/maplibre-gl.js'),
        if (!pmTilesAvailable) _script('vendor/pmtiles/pmtiles.js'),
        if (!shadowsAvailable) ...<Future<void>>[
          _script('vendor/earcut/earcut.min.js'),
          _script('js/aurora_shadows.js'),
        ],
        if (!globalContext.has('AuroraTerrain'))
          _script('js/aurora_terrain.js'),
        if (!globalContext.has('AuroraTiles')) _script('js/aurora_tiles.js'),
      ]);
    } catch (_) {
      return; // offline: the space view simply stays at its zoom limit
    }
    _scriptsLoaded = true;
    _createWhenReady();
  }

  static Future<void> _script(String src) {
    final done = Completer<void>();
    final script = web.HTMLScriptElement()
      ..src = src
      ..async = true;
    script
      ..addEventListener(
        'load',
        ((web.Event _) {
          if (!done.isCompleted) done.complete();
        }).toJS,
      )
      ..addEventListener(
        'error',
        ((web.Event _) {
          if (!done.isCompleted) done.completeError(StateError(src));
        }).toJS,
      );
    web.document.head!.append(script);
    return done.future;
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

  /// Creates the map once the element is in the page, the scripts and the
  /// Overture release are known and the first lighting has arrived.
  void _createWhenReady() {
    if (_disposed || _map != null) return;
    final lighting = _lighting;
    final subsolar = _subsolar;
    final release = _overtureRelease;
    if (!_viewCreated ||
        !_scriptsLoaded ||
        lighting == null ||
        subsolar == null ||
        release == null) {
      return;
    }
    final navigator = web.window.navigator;
    final dpr = web.window.devicePixelRatio;
    tuneMapLibre(
      cores: navigator.hardwareConcurrency,
      desktop: !navigator.userAgent.contains('Mobi'),
    );
    registerPmTilesProtocol();
    final filteredDem = installFilteredDem(CloseupStyle.demTiles);
    final cam = _camera.value;
    final lat = cam.center.latitude;
    // Absolute URL: tile templates are not resolved against the page.
    final cloudTiles = '${Uri.base.resolve('tiles/clouds/')}{z}/{x}/{y}.webp';
    final map = _map = MlMap(
      toJsObject(<String, Object?>{
        'style': CloseupStyle.document(
          lighting,
          subsolar,
          overtureRelease: release,
          cloudTiles: cloudTiles,
          retina: _retina,
          filteredDem: filteredDem,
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
        // Past 2× the extra pixels cost GPU time without visible gain, and
        // on high-density screens edges are smooth without MSAA.
        'pixelRatio': dpr.clamp(1.0, 2.0),
        'canvasContextAttributes': <String, Object?>{
          'antialias': dpr < 2,
          'powerPreference': 'high-performance',
        },
      }) as JSObject..['container'] = _host,
    );
    _facadeLight = CloseupStyle.facadeLight(lighting);
    guardCamera(map);
    map
      ..on('load', _onLoad.toJS)
      // 'load' waits for every first tile; on a slow network or GPU the
      // style alone is enough to start (tiles stream in during the fade).
      ..once(
        'style.load',
        ((MlEvent _) {
          _loadFallback = Timer(
            const Duration(milliseconds: 1500),
            () => _onLoad(null),
          );
        }).toJS,
      )
      ..on('move', _onMove.toJS)
      // Missing tiles (404 past local imagery depth) are expected: keep them
      // out of the console instead of MapLibre's default error logging.
      ..on('error', ((MlEvent _) {}).toJS);
    _resize = web.ResizeObserver(
      ((JSArray<JSAny?> _, web.ResizeObserver _) => _map?.resize()).toJS,
    )..observe(_host);
    _applyPadding();
  }

  void _onLoad(MlEvent? _) {
    _loadFallback?.cancel();
    if (_styleReady || _disposed) return;
    _styleReady = true;
    _addShadows();
    _flushLighting();
    final map = _map;
    if (map != null) {
      watchTiles(map, <Map<String, Object?>>[
        <String, Object?>{'id': CloseupStyle.satellite, 'limit': 3},
        <String, Object?>{'id': CloseupStyle.satelliteLow, 'limit': 1},
        <String, Object?>{
          'id': CloseupStyle.demSource,
          'template': CloseupStyle.demTiles,
          'terrain': true,
          'limit': 2,
          'cap': 12,
        },
        <String, Object?>{'id': 'osm', 'limit': 2, 'cap': 16},
        <String, Object?>{
          'id': CloseupStyle.overture,
          'minZoom': 13,
          'limit': 2,
          'cap': _desktop ? 9 : 4,
        },
      ], desktop: _desktop);
    }
    if (!_ready.isCompleted) _ready.complete();
  }

  /// Real sun shadows on buildings and streets (WebGL2 shadow map).
  void _addShadows() {
    final map = _map;
    if (map == null || !shadowsAvailable || _shadows != null) return;
    try {
      final desktop = _desktop;
      final layer = createShadowLayer(
        source: CloseupStyle.overture,
        radius: desktop ? 1600 : 1000,
        mapSize: desktop ? 4096 : 2048,
        terrainExaggeration: CloseupStyle.terrainExaggeration,
        streetExaggeration: CloseupStyle.streetExaggeration,
        demSource: CloseupStyle.demSource,
      );
      map.addLayer(layer);
      _shadows = layer;
    } catch (_) {
      // No WebGL2 or an older MapLibre: buildings without cast shadows.
    }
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

  void _onMove(MlEvent _) {
    final map = _map;
    if (map == null || !_active.value || _settling) return;
    final c = map.getCenter();
    final spaceZoom = CloseupStyle.toSpaceZoom(map.getZoom(), c.lat);

    // Every move outside our own flights comes from the user (MapLibre does
    // not tag all gesture moves with their original DOM event).
    if (!_flying && spaceZoom < _handoverZoom - 0.08) {
      _settleAndExit();
      return;
    }
    _camera.value = GlobeCamera(
      center: GeoPoint(c.lat, _wrap(c.lng)),
      zoom: spaceZoom,
    );
  }

  /// Rising out of the map: level the camera (no tilt, north up, like the
  /// space view) while still climbing, then cross-fade to the space view.
  void _settleAndExit() {
    final map = _map;
    if (map == null || _settling) return;
    _settling = true;
    final c = map.getCenter();
    final level = map.getPitch() < 0.5 && map.getBearing().abs() < 0.5;
    void finish() {
      _settling = false;
      final after = map.getCenter();
      _exit(
        GeoPoint(after.lat, after.lng),
        CloseupStyle.toSpaceZoom(map.getZoom(), after.lat),
      );
    }

    if (level) {
      finish();
      return;
    }
    map
      ..stop()
      ..once('moveend', ((MlEvent _) => finish()).toJS)
      ..easeTo(
        toJsObject(<String, Object?>{
          'pitch': 0,
          'bearing': 0,
          'zoom': CloseupStyle.toMapLibreZoom(_handoverZoom - 0.25, c.lat),
          'duration': 900,
          'essential': true,
        }),
      );
  }

  @override
  bool get settled {
    final map = _map;
    if (map == null || !available) return false;
    try {
      return map.areTilesLoaded();
    } catch (_) {
      return true;
    }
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
  void prefetch(GlobeDestination destination) {
    prepare();
    final target = destination.target;
    final photoZoom = _retina ? 2 : 1; // tile zoom above the map zoom
    // Photo levels the descent passes through (drawn ground from 13).
    for (var z = 5; z <= 13; z++) {
      _prefetchAround(
        CloseupStyle.satelliteTiles,
        target,
        z + photoZoom,
        z >= 10 && _desktop ? 2 : 1,
      );
    }
    for (var z = 9; z <= 12; z++) {
      _prefetchAround(CloseupStyle.demTiles, target, z, 1);
    }
    // Vector tiles: their URLs are known once the style has loaded.
    unawaited(
      _ready.future.then((_) {
        final map = _map;
        final release = _overtureRelease;
        if (map == null || _disposed) return;
        for (final template in sourceTileUrls(map, 'osm').take(1)) {
          for (var z = 12; z <= 14; z++) {
            _prefetchAround(template, target, z, 1);
          }
        }
        // Buildings into memory: they appear with the ground, not after.
        if (release != null) {
          final source = CloseupStyle.overtureBuildings(release);
          for (final z in <int>[14, if (_desktop) 13]) {
            final (cx, cy) = _tileAt(target, z);
            for (var dy = -1; dy <= 1; dy++) {
              for (var dx = -1; dx <= 1; dx++) {
                prefetchPmTile(source, z, cx + dx, cy + dy);
              }
            }
          }
        }
        // The hidden map loads the final view (terrain, buildings, shadows)
        // while the globe flies; near the end it moves to the handover.
        if (!_active.value) {
          map.jumpTo(
            toJsObject(<String, Object?>{
              'center': <double>[target.longitude, target.latitude],
              'zoom': destination.zoom,
              'pitch': destination.pitch,
              'bearing': destination.bearing,
            }),
          );
        }
      }),
    );
  }

  /// Requests the tiles of [template] within [radius] of [target] at zoom
  /// [z] into the browser cache, where MapLibre's own requests find them.
  void _prefetchAround(String template, GeoPoint target, int z, int radius) {
    final (cx, cy) = _tileAt(target, z);
    final n = 1 << z;
    for (var dy = -radius; dy <= radius; dy++) {
      final y = cy + dy;
      if (y < 0 || y >= n) continue;
      for (var dx = -radius; dx <= radius; dx++) {
        final x = (cx + dx) % n;
        final url = template
            .replaceAll('{z}', '$z')
            .replaceAll('{x}', '$x')
            .replaceAll('{y}', '$y');
        if (!_prefetched.add(url)) continue;
        web.window
            .fetch(url.toJS, web.RequestInit(credentials: 'same-origin'))
            .toDart
            .then<Object?>(
              (r) => r.ok ? r.arrayBuffer().toDart : null,
              onError: (Object _) => null,
            )
            .ignore();
      }
    }
  }

  static (int, int) _tileAt(GeoPoint p, int z) {
    final n = 1 << z;
    final lat = p.latitude.clamp(-85.05, 85.05) * math.pi / 180;
    final x = ((p.longitude + 180) / 360 * n).floor().clamp(0, n - 1);
    final y =
        ((1 - math.log(math.tan(lat) + 1 / math.cos(lat)) / math.pi) / 2 * n)
            .floor()
            .clamp(0, n - 1);
    return (x, y);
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
      zoom: spaceZoom.clamp(GlobeCamera.minZoom, _handoverZoom - 0.08),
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
          'speed': 1.1,
          'curve': 1.5,
          'essential': true,
        }),
      );
    return done.future;
  }

  @override
  void zoomBy(double delta) {
    final map = _map;
    if (map == null || !_active.value || _settling) return;
    map.easeTo(
      toJsObject(<String, Object?>{
        'zoom': map.getZoom() + delta,
        'duration': 380,
      }),
    );
  }

  @override
  void panBy(Offset delta) {
    final map = _map;
    if (map == null || !_active.value || _settling) return;
    map.panBy(
      <double>[delta.dx, delta.dy].jsify()!,
      toJsObject(<String, Object?>{'duration': 300}),
    );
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

    final photo = CloseupStyle.satellitePaint(lighting);
    for (final layer in <String>[
      CloseupStyle.blueMarble,
      CloseupStyle.satelliteLow,
      CloseupStyle.satellite,
    ]) {
      photo.forEach((name, value) => paint(layer, name, value));
    }
    CloseupStyle.groundPaint(lighting).forEach(
      (layer, props) =>
          props.forEach((name, value) => paint(layer, name, value)),
    );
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
    final facadeLight = CloseupStyle.facadeLight(lighting);
    if (facadeLight != _facadeLight) {
      _facadeLight = facadeLight;
      for (final id in CloseupStyle.buildingLayers) {
        paint(id, 'fill-extrusion-color', CloseupStyle.buildingColor(lighting));
      }
    }
    final shadow = CloseupStyle.shadow(lighting);
    _shadows?.setSun(
      lighting.azimuth,
      lighting.elevation,
      shadow.strength,
      <JSNumber>[for (final c in shadow.tint) c.toJS].toJS,
    );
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
    _coverTimer?.cancel();
    _lightingTimer?.cancel();
    _loadFallback?.cancel();
    _resize?.disconnect();
    _map?.remove();
    _map = null;
    _active.dispose();
    _covered.dispose();
  }
}
