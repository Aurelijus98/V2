import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart'
    show PointerScaleEvent, PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/scheduler.dart'
    show SchedulerBinding, SchedulerPhase, Ticker;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/analytics/detectors.dart' show CameraSample;
import '../../core/analytics/runtime.dart' show AnalyticsBoot;
import '../../core/async/latest_only_runner.dart';
import '../../core/geo/geo_point.dart';
import '../../core/moon_calculator.dart';
import '../../core/sun_calculator.dart';
import '../../core/theme/app_theme.dart';
import '../moon/moon_panel.dart';
import '../places/my_places.dart';
import '../search/search_pin.dart';
import '../timeline/timeline_controller.dart';
import 'analytics_map_bridge.dart';
import 'gps/user_location.dart';
import 'lighting/scene_lighting.dart';
import 'map_imagery.dart';
import 'map_scene_port.dart';
import 'maplibre_closeup_view.dart';
import 'space/celestial.dart';
import 'space/country_labels.dart';
import 'space/earth_textures.dart';
import 'space/globe_camera.dart';
import 'web/aurora_web.dart';

/// Imperative scene receiver owned by [AuroraMapView] so lighting ticks never
/// rebuild the Flutter widget tree.
class AuroraMapScene extends ChangeNotifier implements MapScenePort {
  SceneLighting? _lighting;
  SubsolarPoint? _subsolar;

  Future<void> Function(
    GeoPoint target, {
    double zoom,
    double pitch,
    double bearing,
  })?
  flightHandler;
  void Function(double delta)? zoomHandler;
  void Function(double levelsPerSecond)? zoomVelocityHandler;
  Future<void> Function()? globeHandler;
  void Function(UserLocation? location)? userLocationHandler;
  void Function(bool follow, bool withHeading)? followHandler;
  Future<void> Function()? recenterHandler;

  final ValueNotifier<bool> _following = ValueNotifier<bool>(false);

  @override
  ValueListenable<bool> get followingUser => _following;

  /// The map reports Follow Mode turning on or off.
  void reportFollowing(bool following) => _following.value = following;

  @override
  void setUserLocation(UserLocation? location) =>
      userLocationHandler?.call(location);

  @override
  void setFollowUser(bool follow, {bool withHeading = false}) =>
      followHandler?.call(follow, withHeading);

  @override
  Future<void> recenter() => recenterHandler?.call() ?? Future<void>.value();

  @override
  void dispose() {
    _following.dispose();
    super.dispose();
  }

  SceneLighting? get lighting => _lighting;
  SubsolarPoint? get subsolar => _subsolar;

  @override
  void applyLighting(SceneLighting lighting) {
    if (lighting == _lighting) return;
    _lighting = lighting;
    notifyListeners();
  }

  @override
  void applyNightOverlay(SubsolarPoint subsolar) {
    if (subsolar == _subsolar) return;
    _subsolar = subsolar;
    notifyListeners();
  }

  @override
  Future<void> flyTo(
    GeoPoint target, {
    double zoom = 15.2,
    double pitch = 56,
    double bearing = 0,
  }) =>
      flightHandler?.call(target, zoom: zoom, pitch: pitch, bearing: bearing) ??
      Future<void>.value();

  @override
  void zoomBy(double delta) => zoomHandler?.call(delta);

  @override
  void zoomVelocity(double levelsPerSecond) =>
      zoomVelocityHandler?.call(levelsPerSecond);

  @override
  Future<void> returnToGlobe() => globeHandler?.call() ?? Future<void>.value();
}

/// Unified 60–120 FPS map stack for Android, iOS, Desktop, and Web:
///  * **Orbit / 3D Globe (zoom ≤ 3.4):** Photoreal GPU fragment shader
///    (`shaders/earth.frag` on Impeller Metal/Vulkan & CanvasKit WebGL) with
///    soft country borders (`0.15–0.35`) and uppercase spaced Lithuanian
///    country labels drawn directly on the canvas (zero Flutter Widget markers).
///  * **City / Street Level (zoom > 3.4):** Seamless cross-fade handover into
///    **MapLibre Native C++** (`maplibre` 0.4.1 -> Flutter Texture) with
///    Overture 3D buildings, OpenFreeMap streets, Mapterhorn DEM hillshade, and
///    synchronized twilight lighting.
class AuroraMapView extends ConsumerStatefulWidget {
  const AuroraMapView({super.key, required this.ornamentInsets, this.camera});

  final ValueListenable<EdgeInsets> ornamentInsets;
  final ValueNotifier<GlobeCamera>? camera;

  /// Deepest zoom the space shader renders before handing over to MapLibre.
  static const double maxSpaceZoom = 3.4;

  @override
  ConsumerState<AuroraMapView> createState() => _AuroraMapViewState();
}

class _AuroraMapViewState extends ConsumerState<AuroraMapView>
    with TickerProviderStateMixin {
  static const Duration _idleBeforeSpin = Duration(seconds: 6);
  static const double _spinRate = 2.4;
  static const double _zoomEase = 0.11;
  static const double _ultraZoom = 2.2;
  static const double _closeupMountZoom = AuroraMapView.maxSpaceZoom - 1.8;
  static const double _overzoom = 1.0;

  late final TimelineController _timeline;
  late final Throttler<GeoPoint> _focusThrottle;
  final AuroraMapScene _scene = AuroraMapScene();
  final FocusNode _focus = FocusNode(debugLabel: 'aurora-map');
  late final ValueNotifier<GlobeCamera> _camera =
      widget.camera ??
      ValueNotifier<GlobeCamera>(
        const GlobeCamera(
          center: TimelineController.initialFocus,
          zoom: TimelineController.initialZoom,
        ),
      );
  late final ValueNotifier<GlobeCamera> _spaceCamera =
      ValueNotifier<GlobeCamera>(_camera.value);
  late final ValueNotifier<DateTime> _instant;
  late final ValueNotifier<DateTime> _spaceInstant;
  final _SpaceSignal _spaceSun = _SpaceSignal();

  ProviderSubscription<DateTime>? _instantSub;

  AnimationController? _flight;
  late final Ticker _motion = createTicker(_onMotionTick);
  Offset _velocity = Offset.zero;

  /// Press-and-hold zoom: wanted and current rate, levels per second.
  double _zoomRateTarget = 0;
  double _zoomRate = 0;
  double? _zoomTarget;
  Offset? _zoomAnchor;
  Duration _lastTick = Duration.zero;
  Duration _idleSince = Duration.zero;
  double _spin = 0;
  bool _fitted = false;
  bool _touched = false;
  double _scaleLastScale = 1.0;
  int _scaleLastPointerCount = 0;
  bool _wasMultiTouch = false;
  Duration _lastMultiTouchEnd = Duration.zero;
  DateTime? _handoverOutAt;
  Offset? _doubleTapPos;
  Size _viewportSize = Size.zero;

  ui.FragmentShader? _shader;
  EarthTextures? _textures;

  /// The ground drawn: the stylized vector globe unless the photo is chosen.
  late MapImagery _imagery;

  /// 1 for the stylized palette, 0 for the photo (eased between them).
  late final AnimationController _style;
  bool _cloudsLoading = false;
  ProviderSubscription<MapImagery>? _imagerySub;
  ui.Image? _borders;
  ui.Image? _moon;
  List<CountryLabel> _labels = const <CountryLabel>[];
  final Map<(String, int), TextPainter> _labelCache =
      <(String, int), TextPainter>{};
  bool _ultraRequested = false;
  Timer? _ultraTimer;
  Timer? _warmTimer;
  Timer? _preloadTimer;

  /// When the camera went past the limit with the map available.
  Duration? _pastLimitSince;

  /// Longest wait past the limit for the map's tiles.
  static const Duration _handoverPatience = Duration(milliseconds: 220);

  late final MapLibreCloseupController _closeup;
  bool _closeupMounted = false;
  bool _flightNeedsCloseup = false;
  int _flightToken = 0;
  bool _flightActive = false;

  @override
  void initState() {
    super.initState();
    _timeline = ref.read(timelineControllerProvider.notifier);
    _instant = ValueNotifier<DateTime>(
      ref.read(timelineControllerProvider).instantUtc,
    );
    _spaceInstant = ValueNotifier<DateTime>(_instant.value);

    _focusThrottle = Throttler<GeoPoint>(
      const Duration(milliseconds: 240),
      _timeline.updateFocus,
    );

    _instantSub = ref.listenManual<DateTime>(
      timelineControllerProvider.select((s) => s.instantUtc),
      (_, next) {
        _instant.value = next;
        if (!_closeup.covered.value) _spaceInstant.value = next;
      },
    );

    _scene
      ..flightHandler = _flyTo
      ..zoomHandler = _zoomBy
      ..zoomVelocityHandler = _setZoomRate
      ..globeHandler = _returnToGlobe
      ..userLocationHandler = _setUserLocation
      ..followHandler = _setFollow
      ..recenterHandler = _recenter;

    _closeup = MapLibreCloseupController(
      camera: _camera,
      insets: widget.ornamentInsets,
      handoverZoom: AuroraMapView.maxSpaceZoom,
    );

    _imagery = ref.read(mapImageryProvider);
    _style = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
      value: _imagery == MapImagery.vector ? 1 : 0,
    );
    _closeup.setImagery(_imagery);
    _imagerySub = ref.listenManual<MapImagery>(
      mapImageryProvider,
      (_, next) => _setImagery(next),
    );

    _scene.addListener(_forwardLighting);
    _closeup.active.addListener(_onCloseupActive);
    _closeup.covered.addListener(_onCloseupCovered);
    _camera.addListener(_onCameraChanged);
    _motion.start();
    AnalyticsMapBridge.instance.probe = _analyticsProbe();
    unawaited(_load());
  }

  @override
  void dispose() {
    AnalyticsMapBridge.instance.probe = null;
    _timeline.detachScene(_scene);
    _instantSub?.close();
    _imagerySub?.close();
    _style.dispose();
    _camera.removeListener(_onCameraChanged);
    _closeup.active.removeListener(_onCloseupActive);
    _closeup.covered.removeListener(_onCloseupCovered);
    _scene.removeListener(_forwardLighting);
    _preloadTimer?.cancel();
    _ultraTimer?.cancel();
    _warmTimer?.cancel();
    _closeup.dispose();
    if (widget.camera == null) _camera.dispose();
    _spaceCamera.dispose();
    _instant.dispose();
    _spaceInstant.dispose();
    _spaceSun.dispose();
    _scene.dispose();
    _focusThrottle.dispose();
    _flight?.dispose();
    _motion.dispose();
    _focus.dispose();
    _shader?.dispose();
    _textures?.dispose();
    _borders?.dispose();
    _moon?.dispose();
    for (final text in _labelCache.values) {
      text.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------- textures

  Future<void> _loadBordersAndLabels() async {
    try {
      final labels = await CountryLabel.load();
      if (mounted) setState(() => _labels = labels);
      final borders = await EarthTextures.loadBorders();
      if (!mounted) {
        borders.dispose();
        return;
      }
      final old = _borders;
      setState(() => _borders = borders);
      old?.dispose();
      final moon = await EarthTextures.loadMoon();
      if (!mounted) {
        moon.dispose();
        return;
      }
      setState(() => _moon = moon);
    } catch (_) {
      // Optional labels/borders fallback gracefully.
    }
  }

  Future<void> _load() async {
    try {
      final program = await ui.FragmentProgram.fromAsset('shaders/earth.frag')
          .timeout(const Duration(seconds: 15));
      final low = await EarthTextures.load(
        EarthTextureTier.low,
        clouds: _wantClouds,
      );
      if (!mounted) {
        low.dispose();
        return;
      }
      setState(() {
        _shader = program.fragmentShader();
        _textures = low;
        _borders = EarthTextures.noBorders();
      });
      _timeline.attachScene(_scene);

      // Let the 500 ms loading veil fade out smoothly at 60 FPS before
      // single-threaded Skwasm starts decoding 160 MB of 4K upgrade textures.
      await Future<void>.delayed(const Duration(milliseconds: 650));
      if (!mounted) return;
      unawaited(_loadBordersAndLabels());

      final high = await EarthTextures.load(
        EarthTextureTier.high,
        clouds: _wantClouds,
      );
      if (!mounted) {
        high.dispose();
        return;
      }
      final previous = _textures;
      setState(() => _textures = high);
      previous?.dispose();
      _ensureClouds();
      _maybeLoadUltra();

      // Warm up MapLibre Native style discovery shortly after first frame.
      _warmTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) _closeup.prepare();
      });
    } catch (error) {
      if (mounted) _timeline.reportSceneError('$error');
    }
  }

  /// Cloud maps are the largest textures: loaded for the photo only.
  bool get _wantClouds => _imagery == MapImagery.satellite;

  void _setImagery(MapImagery next) {
    if (next == _imagery) return;
    _imagery = next;
    _closeup.setImagery(next);
    if (next == MapImagery.vector) {
      unawaited(_style.forward());
    } else {
      unawaited(_style.reverse());
      _ensureClouds();
    }
  }

  /// Swaps in the current set with its cloud map once the photo is wanted.
  void _ensureClouds() {
    final current = _textures;
    if (!_wantClouds || current == null || current.hasClouds) return;
    if (_cloudsLoading) return;
    _cloudsLoading = true;
    unawaited(() async {
      try {
        final next = await current.withClouds();
        if (!mounted || !identical(_textures, current)) {
          next.clouds.dispose();
          return;
        }
        setState(() => _textures = next);
        current.disposeBlankClouds();
      } catch (_) {
        // The photo shows without clouds.
      } finally {
        _cloudsLoading = false;
      }
      // The set may have been upgraded meanwhile.
      if (mounted) _ensureClouds();
    }());
  }

  bool get _ultraWanted {
    final current = _textures;
    final zoom = _camera.value.zoom;
    return !_ultraRequested &&
        current != null &&
        current.tier == EarthTextureTier.high &&
        zoom >= _ultraZoom &&
        zoom < _closeupMountZoom &&
        !_closeupMounted &&
        !_flightNeedsCloseup &&
        _zoomTarget == null &&
        _velocity == Offset.zero &&
        _zoomRate == 0 &&
        EarthTextures.ultraAllowed;
  }

  void _maybeLoadUltra() {
    if (!_ultraWanted) {
      _ultraTimer?.cancel();
      _ultraTimer = null;
      return;
    }
    _ultraTimer ??= Timer(const Duration(milliseconds: 1500), () {
      _ultraTimer = null;
      if (mounted && _ultraWanted) _loadUltra();
    });
  }

  void _loadUltra() {
    final current = _textures!;
    _ultraRequested = true;
    unawaited(() async {
      try {
        final ultra = await EarthTextures.load(
          EarthTextureTier.ultra,
          stars: current.stars,
          clouds: _wantClouds,
        );
        if (!mounted) {
          ultra.dispose(keepStars: true);
          return;
        }
        final previous = _textures!;
        setState(() => _textures = ultra);
        previous.dispose(keepStars: true);
        _ensureClouds();
      } catch (_) {
        // Keep 4K set.
      }
    }());
  }

  /// What analytics may ask the globe (taps, camera). Read-only.
  MapProbe _analyticsProbe() => MapProbe(
    box: () => context.findRenderObject() as RenderBox?,
    camera: () => CameraSample(
      lat: _camera.value.center.latitude,
      lng: _camera.value.center.longitude,
      zoom: _camera.value.zoom,
    ),
    isGlobe: () => !_closeup.active.value,
    tapAt: (local) {
      final moon = _moonUnder(local);
      final geo = _camera.value.unproject(
        local,
        _viewportSize,
        padding: widget.ornamentInsets.value,
      );
      return (
        lat: geo?.latitude,
        lng: geo?.longitude,
        hit: moon != null ? 'moon' : (geo != null ? 'globe' : null),
        reacted: moon != null,
      );
    },
  );

  // --------------------------------------------------------------- camera

  void _onCameraChanged() {
    final camera = _camera.value;
    MapCenter.value.value = camera.center;
    if (!_closeup.covered.value) _spaceCamera.value = camera;
    _focusThrottle(camera.center);
    _maybeLoadUltra();
    _updateCloseupMount();

    if (_closeup.active.value) return;
    if (camera.zoom < AuroraMapView.maxSpaceZoom - 1.2) return;
    _preloadTimer ??= Timer(const Duration(milliseconds: 120), () {
      _preloadTimer = null;
      if (!_closeup.active.value) _closeup.preload(_camera.value);
    });
  }

  void _syncMotionTicker() {
    final needTicker =
        !_closeup.covered.value || _zoomRate != 0 || _zoomRateTarget != 0;
    if (needTicker) {
      if (!_motion.isActive) {
        _lastTick = Duration.zero;
        _idleSince = Duration.zero;
        _lastMultiTouchEnd = Duration.zero;
        _motion.start();
      }
    } else if (_motion.isActive) {
      _motion.stop();
      _lastTick = Duration.zero;
    }
  }

  void _onCloseupCovered() {
    if (!_closeup.covered.value) {
      _spaceCamera.value = _camera.value;
      _spaceInstant.value = _instant.value;
      _spaceSun.ping();
    }
    _syncMotionTicker();
  }

  void _updateCloseupMount() {
    final zoom = _camera.value.zoom;
    final wantActiveOrWarm =
        _closeup.active.value ||
        _flightNeedsCloseup ||
        zoom > _closeupMountZoom;

    // Once mounted, keep the native MapLibre widget alive and pause its GPU
    // loop whenever hidden so cached tiles & style survive zoom-out cycles.
    _closeup.setPaused(!wantActiveOrWarm);

    if (!wantActiveOrWarm || _closeupMounted) return;
    _closeup.prepare();
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updateCloseupMount();
      });
      return;
    }
    setState(() => _closeupMounted = true);
  }

  void _forwardLighting() {
    if (!_closeup.covered.value) _spaceSun.ping();
    final lighting = _scene.lighting;
    final subsolar = _scene.subsolar;
    if (lighting == null || subsolar == null) return;
    _closeup.applyLighting(lighting, subsolar);
  }

  void _onCloseupActive() {
    if (_closeup.active.value) {
      setGpsFlightActive(_flightActive);
      _pushUserLocation();
      if (_wantFollow && _userLocation != null) {
        setGpsFollow(true, withHeading: _followHeading);
      }
      final pin = SearchPin.state.value;
      if (pin == null) {
        clearWebSearchPin();
      } else {
        setWebSearchPin(pin.point.latitude, pin.point.longitude);
        if (pin.dropped) dropWebSearchPin();
      }
    } else {
      _handoverOutAt = DateTime.now();
      _zoomAnchor = null;
    }
    _velocity = Offset.zero;
    _zoomTarget = null;
    _interact();
    _updateCloseupMount();
    if (mounted) setState(() {});
  }

  double get _zoomLimit => AuroraMapView.maxSpaceZoom + _overzoom;

  void _handOver() {
    if (!_closeup.available || _closeup.active.value) return;
    _velocity = Offset.zero;
    _zoomTarget = null;
    _flight?.stop();
    _closeup.enter(_camera.value);
  }

  /// Past the limit the next frame hands over (once the map has its tiles).
  void _setCamera(GlobeCamera requested) {
    _camera.value = _clampZoom(requested);
  }

  // ----------------------------------------------------- fit, spin, inertia

  void _fit(Size size) {
    if (_fitted || size.isEmpty) return;
    _fitted = true;
    if (_touched) return;
    final insets = widget.ornamentInsets.value;
    final free = math.min(
      size.width - insets.horizontal,
      size.height - insets.vertical,
    );
    final s = 0.42 * math.max(free, 200.0);
    final c = GlobeCamera.cameraDistance(size);
    final r = (s * s + s * math.sqrt(s * s + c * c)) / c;
    final zoom =
        math.log(r * 2 * math.pi * math.cos(math.pi / 4) / 512) / math.ln2;
    _camera.value = _camera.value.withZoom(zoom);
  }

  void _interact() {
    _touched = true;
    _idleSince = _lastTick;
    _spin = 0;
  }

  void _onMotionTick(Duration elapsed) {
    final dt = math.min((elapsed - _lastTick).inMicroseconds / 1e6, 0.05);
    _lastTick = elapsed;
    _holdZoom(dt);
    if (_closeup.active.value) return;

    var cam = _camera.value;
    var moved = false;

    final target = _zoomTarget;
    if (target != null) {
      final limit = math.min(target, _zoomLimit);
      var zoom =
          cam.zoom + (limit - cam.zoom) * (1 - math.exp(-dt / _zoomEase));
      if ((limit - zoom).abs() < 0.002) zoom = limit;
      final anchor = _zoomAnchor;
      cam = anchor != null && !_viewportSize.isEmpty
          ? cam.zoomAt(
              zoom,
              anchor,
              _viewportSize,
              padding: widget.ornamentInsets.value,
            )
          : cam.withZoom(zoom);
      moved = true;
      _idleSince = elapsed;
      if (zoom == limit) {
        _zoomTarget = null;
        _zoomAnchor = null;
      }
    }

    // Past the limit (zoomed on while the map was loading): hand over as
    // soon as the street map has its tiles, mid-zoom included; the globe
    // keeps zooming meanwhile, but not for long.
    final pastLimit =
        cam.zoom > AuroraMapView.maxSpaceZoom + 0.01 && _closeup.available;
    if (!pastLimit) _pastLimitSince = null;
    final since = pastLimit ? (_pastLimitSince ??= elapsed) : elapsed;
    if (pastLimit &&
        (_closeup.settled ||
            elapsed - since > _handoverPatience ||
            cam.zoom >= _zoomLimit - 0.02)) {
      _camera.value = cam;
      _handOver();
      final rest = (target ?? cam.zoom) - cam.zoom;
      if (rest > 0.05 && _closeup.active.value) _closeup.zoomBy(rest);
      return;
    }

    if (_velocity != Offset.zero) {
      _velocity *= math.exp(-2.3 * dt);
      cam = cam.panBy(_velocity * dt);
      moved = true;
      if (_velocity.distance < 8) {
        _velocity = Offset.zero;
        _idleSince = elapsed;
        _focusThrottle.flush();
      }
    }

    final flying = _flight?.isAnimating ?? false;
    final busy = flying || moved;
    final idle = !busy && elapsed - _idleSince > _idleBeforeSpin;
    final wanted = idle && cam.zoom < 2.2 ? 1.0 : 0.0;
    _spin += (wanted - _spin) * (1 - math.exp(-dt / 1.4));
    if (_spin > 0.002) {
      cam = GlobeCamera(
        center: GeoPoint(
          cam.center.latitude,
          ((cam.center.longitude - _spinRate * _spin * dt) + 540) % 360 - 180,
        ),
        zoom: cam.zoom,
      );
      moved = true;
    }
    if (moved) _camera.value = cam;
  }

  // ------------------------------------------------------------- gestures

  void _setZoomRate(double rate) {
    _zoomRateTarget = rate;
    _syncMotionTicker();
  }

  /// Press-and-hold zoom (the `+ / −` buttons): eases into the wanted rate,
  /// and out of it when let go, on the globe and in the street map alike.
  void _holdZoom(double dt) {
    if (_zoomRate == 0 && _zoomRateTarget == 0) return;
    final ease = _zoomRateTarget != 0 ? 0.14 : 0.3;
    _zoomRate += (_zoomRateTarget - _zoomRate) * (1 - math.exp(-dt / ease));
    if (_zoomRateTarget == 0 && _zoomRate.abs() < 0.03) {
      _zoomRate = 0;
      _syncMotionTicker();
      return;
    }
    if (_zoomRate == 0 || dt <= 0) return;
    if (_closeup.active.value) {
      _closeup.zoomStep(_zoomRate * dt);
    } else {
      _zoomBy(_zoomRate * dt);
    }
  }

  void _stopMotion() {
    _interact();
    _velocity = Offset.zero;
    _flight?.stop();
  }

  void _zoomBy(double delta, {Offset? anchor}) {
    if (_closeup.active.value) {
      _closeup.zoomBy(delta);
      return;
    }
    _stopMotion();
    final current = _camera.value.zoom;
    final from = _zoomTarget ?? current;
    final raw = (from + delta).clamp(GlobeCamera.minZoom, _zoomLimit);
    // Wide ±2.2 level headroom so fast wheel dives glide effortlessly into
    // Earth while staying anchored smoothly to the live camera.
    _zoomTarget = raw.clamp(
      math.max(GlobeCamera.minZoom, current - 2.2),
      math.min(_zoomLimit, current + 2.2),
    );
    _zoomAnchor = anchor;
    if (_zoomTarget! > _closeupMountZoom) _closeup.prepare();
  }

  void _onScaleStart(ScaleStartDetails details) {
    _stopMotion();
    _zoomTarget = null;
    _zoomAnchor = null;
    _scaleLastScale = 1.0;
    _scaleLastPointerCount = details.pointerCount;
    _wasMultiTouch = details.pointerCount > 1;
    if (_wasMultiTouch) _lastMultiTouchEnd = _lastTick;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_closeup.active.value) return;
    _interact();

    final pointerCount = details.pointerCount;
    final pointerChanged = pointerCount != _scaleLastPointerCount;
    _scaleLastPointerCount = pointerCount;

    final hasScale =
        details.scale.isFinite &&
        details.scale > 0 &&
        (details.scale - 1.0).abs() > 0.001;
    if (pointerCount > 1 || hasScale) {
      _wasMultiTouch = true;
      _lastMultiTouchEnd = _lastTick;
    }

    final inPostPinchCooldown =
        pointerCount == 1 &&
        !_wasMultiTouch &&
        _lastMultiTouchEnd > Duration.zero &&
        (_lastTick - _lastMultiTouchEnd) < const Duration(milliseconds: 140);
    if (inPostPinchCooldown) return;

    var camera = _camera.value;

    // Ignore focalPointDelta on pointer-count transitions (1 ↔ 2 fingers) so
    // lifting one finger at the end of a pinch never jumps the camera toward
    // the poles.
    if (!pointerChanged) {
      final delta = details.focalPointDelta;
      if (pointerCount <= 1 || delta.distance < 80) {
        camera = camera.panBy(delta);
      }
    }

    if (details.scale.isFinite && details.scale > 0 && _scaleLastScale > 0) {
      final ratio = details.scale / _scaleLastScale;
      _scaleLastScale = details.scale;
      if ((pointerCount > 1 || hasScale) && (ratio - 1.0).abs() > 1e-4) {
        final nextZoom = camera.zoom + math.log(ratio) / math.ln2;
        camera = _viewportSize.isEmpty
            ? camera.withZoom(nextZoom)
            : camera.zoomAt(
                nextZoom,
                details.localFocalPoint,
                _viewportSize,
                padding: widget.ornamentInsets.value,
              );
      }
    }

    _setCamera(camera);
  }

  void _onScaleEnd(ScaleEndDetails details) {
    if (_closeup.active.value) return;
    _interact();
    final endedMultiTouch = _wasMultiTouch;
    if (endedMultiTouch) _lastMultiTouchEnd = _lastTick;
    _wasMultiTouch = false;
    _scaleLastPointerCount = 0;
    _scaleLastScale = 1.0;

    // Never fling after a multi-touch pinch (ScaleEndDetails.velocity reports
    // the last lifting finger's spread speed, which otherwise flings the globe
    // straight to the poles) or during the brief 2 → 1 release handoff.
    if (details.pointerCount > 0 ||
        endedMultiTouch ||
        (_lastTick - _lastMultiTouchEnd) < const Duration(milliseconds: 280)) {
      _velocity = Offset.zero;
      _focusThrottle.flush();
      return;
    }

    final v = details.velocity.pixelsPerSecond;
    final speed = v.distance;
    if (speed < 60) {
      _focusThrottle.flush();
      return;
    }
    const maxFlingSpeed = 2200.0;
    _velocity = speed > maxFlingSpeed ? v * (maxFlingSpeed / speed) : v;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (_closeup.active.value) return;
    switch (event) {
      case PointerScrollEvent(:final scrollDelta, :final localPosition):
        // Responsive, Google-Earth-style wheel speed matched to MapLibre's
        // wheelZoomRate (1/280) so scrolling inward from orbit stays effortless
        // and continuous across the globe→MapLibre handover.
        var delta = (-scrollDelta.dy / 260).clamp(-0.55, 0.55);
        final outAt = _handoverOutAt;
        if (outAt != null &&
            DateTime.now().difference(outAt) <
                const Duration(milliseconds: 180)) {
          delta *= 0.55;
        }
        _zoomBy(delta, anchor: localPosition);
      case PointerScaleEvent(:final scale, :final localPosition):
        if (scale > 0) {
          _zoomBy(
            (math.log(scale) / math.ln2).clamp(-0.45, 0.45),
            anchor: localPosition,
          );
        }
      default:
        return;
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape && ref.read(moonPanelProvider).open) {
      ref.read(moonPanelProvider.notifier).close();
      return KeyEventResult.handled;
    }
    final inCloseup = _closeup.active.value;
    void pan(Offset screen) {
      if (inCloseup) {
        _closeup.panBy(-screen * 0.35);
      } else {
        _interact();
        _velocity = screen * 3;
      }
    }

    if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd ||
        key == LogicalKeyboardKey.pageUp) {
      _zoomBy(0.5);
    } else if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract ||
        key == LogicalKeyboardKey.pageDown) {
      _zoomBy(-0.5);
    } else if (key == LogicalKeyboardKey.home) {
      unawaited(_returnToGlobe());
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      pan(const Offset(220, 0));
    } else if (key == LogicalKeyboardKey.arrowRight) {
      pan(const Offset(-220, 0));
    } else if (key == LogicalKeyboardKey.arrowUp) {
      pan(const Offset(0, 220));
    } else if (key == LogicalKeyboardKey.arrowDown) {
      pan(const Offset(0, -220));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// A tap on the drawn Moon slides its panel out; anywhere else closes it.
  void _onTapUp(TapUpDetails details) {
    final panel = ref.read(moonPanelProvider.notifier);
    final moon = _moonUnder(details.localPosition);
    if (moon != null) {
      HapticFeedback.selectionClick();
      panel.toggle(moonX: moon.dx, width: _viewportSize.width);
    } else {
      panel.close();
    }
  }

  /// The drawn Moon's centre on screen if [point] is on it, else null.
  Offset? _moonUnder(Offset point) {
    if (_moon == null || _closeup.active.value || _viewportSize.isEmpty) {
      return null;
    }
    final cam = _camera.value;
    final padding = widget.ornamentInsets.value;
    final at = cam.projectSpace(
      _EarthPainter._sky(_instant.value).moon,
      MoonScale.shownDistance,
      _viewportSize,
      padding: padding,
    );
    if (at == null) return null;
    final r = MoonScale.radius * at.pxPerRadius;
    if ((point - at.center).distance > math.max(r + 10, 26)) return null;
    // The Earth is drawn over the Moon.
    final globe = GlobeCamera.focalPoint(_viewportSize, padding);
    if ((point - globe).distance <= cam.discRadius(_viewportSize)) return null;
    return at.center;
  }

  void _onDoubleTapDown(TapDownDetails details) {
    _doubleTapPos = details.localPosition;
  }

  void _onDoubleTap() {
    if (_camera.value.zoom > AuroraMapView.maxSpaceZoom - 0.05 &&
        _closeup.available) {
      _handOver();
      return;
    }
    _zoomBy(1, anchor: _doubleTapPos);
  }

  GlobeCamera _clampZoom(GlobeCamera camera) =>
      camera.zoom > _zoomLimit ? camera.withZoom(_zoomLimit) : camera;

  // --------------------------------------------------------------- flights

  Future<void> _flyTo(
    GeoPoint target, {
    double zoom = 15.2,
    double pitch = 56,
    double bearing = 0,
  }) async {
    final token = ++_flightToken;
    _flightActive = true;
    setGpsFlightActive(true);
    try {
      if (_closeup.active.value) {
        await _closeup.flyTo(
          target,
          zoom: zoom,
          pitch: pitch,
          bearing: bearing,
        );
        return;
      }
      _zoomTarget = null;
      _zoomAnchor = null;
      _flightNeedsCloseup = true;
      _updateCloseupMount();
      _closeup.prefetch(target, zoom: zoom, pitch: pitch, bearing: bearing);
      try {
        // The dive keeps some speed at the end: the street map carries it on.
        final arrived = await _animateTo(
          GlobeCamera(
            center: target,
            zoom: math.min(zoom, AuroraMapView.maxSpaceZoom),
          ),
          curve: const Cubic(0.5, 0.0, 0.7, 0.8),
        );
        if (!arrived || !mounted || token != _flightToken) return;
        if (!await _closeup.whenReady(const Duration(seconds: 20)) ||
            !mounted ||
            token != _flightToken) {
          return;
        }
        // Re-assert busy now that aurora_gps.js has finished loading with MapLibre.
        setGpsFlightActive(true);
        _closeup.enter(_camera.value);
      } finally {
        if (token == _flightToken) {
          _flightNeedsCloseup = false;
          if (mounted) _updateCloseupMount();
        }
      }
      if (!mounted || token != _flightToken) return;
      await _closeup.flyTo(
        target,
        zoom: zoom,
        pitch: pitch,
        bearing: bearing,
        continuing: true,
      );
    } finally {
      if (token == _flightToken) {
        _flightActive = false;
        setGpsFlightActive(false);
      }
    }
  }

  // ------------------------------------------------------------------ GPS

  UserLocation? _userLocation;
  bool _wantFollow = false;
  bool _followHeading = false;
  bool _gpsListening = false;

  void _setUserLocation(UserLocation? location) {
    _userLocation = location;
    if (location == null) {
      _wantFollow = false;
      _scene.reportFollowing(false);
    }
    _pushUserLocation();
  }

  /// Sends the newest fix to the street map's puck (it glides there).
  void _pushUserLocation() {
    final location = _userLocation;
    if (location == null) {
      clearGpsLocation();
      return;
    }
    setGpsLocation(
      location.position.latitude,
      location.position.longitude,
      location.accuracy,
      location.heading,
    );
    if (!_gpsListening) {
      _gpsListening = listenGpsFollow((following) {
        _wantFollow = following;
        _scene.reportFollowing(following);
      });
    }
  }

  void _setFollow(bool follow, bool withHeading) {
    _followHeading = withHeading;
    final on = follow && _userLocation != null;
    _wantFollow = on;
    _pushUserLocation();
    setGpsFollow(on, withHeading: withHeading);
    _scene.reportFollowing(on);
  }

  /// Follow Mode on and back to the user: from the globe a flight down to
  /// the street, then the map glides onto the puck and stays on it.
  Future<void> _recenter() async {
    final location = _userLocation;
    if (location == null) return;
    final bearing = _followHeading ? location.heading ?? 0 : 0.0;
    _wantFollow = true;
    if (!_closeup.active.value) {
      await _flyTo(location.position, zoom: 16.5, pitch: 50, bearing: bearing);
      if (!mounted || !_closeup.active.value) return;
      _pushUserLocation();
      setGpsFollow(true, withHeading: _followHeading);
      _scene.reportFollowing(true);
      return;
    }
    _pushUserLocation();
    setGpsFollow(true, withHeading: _followHeading);
    if (!gpsRecenter()) {
      await _closeup.flyTo(
        location.position,
        zoom: 16.5,
        pitch: 50,
        bearing: bearing,
      );
    }
    _scene.reportFollowing(true);
  }

  /// The globe button (or Home): level the street view, hand back to the
  /// globe and fly out until the whole Earth is in view.
  Future<void> _returnToGlobe() async {
    _setFollow(false, false);
    SearchPin.clear();
    if (_closeup.active.value) {
      await _closeup.exitToGlobe();
      if (!mounted || _closeup.active.value) return;
    }
    _stopMotion();
    _zoomTarget = null;
    _zoomAnchor = null;
    final cam = _camera.value;
    if (cam.zoom <= TimelineController.initialZoom + 0.01) return;
    await _animateTo(
      GlobeCamera(center: cam.center, zoom: TimelineController.initialZoom),
    );
  }

  Future<bool> _animateTo(
    GlobeCamera target, {
    bool arc = true,
    Curve curve = Curves.easeInOutCubic,
  }) async {
    _interact();
    _velocity = Offset.zero;
    _flight?.dispose();
    final from = _camera.value;
    final degrees = from.center.angularDistanceTo(target.center);
    final flight = _flight = AnimationController(
      vsync: this,
      duration: Duration(
        milliseconds: arc ? 1550 + (degrees * 10).round() : 420,
      ),
    );
    final eased = CurvedAnimation(parent: flight, curve: curve);
    flight.addListener(() {
      _camera.value = arc
          ? GlobeCamera.fly(from, target, eased.value)
          : GlobeCamera(
              center: target.center,
              zoom: ui.lerpDouble(from.zoom, target.zoom, eased.value)!,
            );
    });
    try {
      await flight.forward().orCancel;
    } on TickerCanceled {
      return false;
    } finally {
      eased.dispose();
      _idleSince = _lastTick;
    }
    _focusThrottle.flush();
    return true;
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    final textures = _textures;
    if (shader == null || textures == null) {
      return const ColoredBox(color: AppColors.oled);
    }
    AnalyticsBoot.markGlobeFirstRender();
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewportSize = constraints.biggest;
        _fit(_viewportSize);
        return Stack(
          fit: StackFit.expand,
          children: [
            Focus(
              focusNode: _focus,
              autofocus: true,
              onKeyEvent: _onKey,
              child: Listener(
                onPointerDown: (_) => _focus.requestFocus(),
                onPointerSignal: _onPointerSignal,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: _onScaleStart,
                  onScaleUpdate: _onScaleUpdate,
                  onScaleEnd: _onScaleEnd,
                  onTapUp: _onTapUp,
                  onDoubleTapDown: _onDoubleTapDown,
                  onDoubleTap: _onDoubleTap,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _EarthPainter(
                        shader: shader,
                        textures: textures,
                        borders: _borders!,
                        moon: _moon,
                        camera: _spaceCamera,
                        scene: _scene,
                        sunChanges: _spaceSun,
                        instant: _spaceInstant,
                        covered: _closeup.covered,
                        devicePixelRatio: MediaQuery.devicePixelRatioOf(
                          context,
                        ),
                        padding: widget.ornamentInsets,
                        style: _style,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: GlobeOverlayPainter(
                    labels: _labels,
                    camera: _spaceCamera,
                    padding: widget.ornamentInsets,
                    hidden: _closeup.active,
                    cache: _labelCache,
                    sunChanges: _spaceSun,
                    sun: () {
                      final p = _scene.subsolar;
                      return p == null
                          ? null
                          : geoToVector(p.latitude, p.longitude);
                    },
                  ),
                ),
              ),
            ),
            if (_closeupMounted)
              Positioned.fill(
                child: MapLibreCloseupView(
                  controller: _closeup,
                  initialCamera: _camera.value,
                  insets: widget.ornamentInsets.value,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SpaceSignal extends ChangeNotifier {
  void ping() => notifyListeners();
}

class _EarthPainter extends CustomPainter {
  _EarthPainter({
    required this.shader,
    required this.textures,
    required this.borders,
    required this.moon,
    required this.camera,
    required this.scene,
    required this.sunChanges,
    required this.instant,
    required this.covered,
    required this.devicePixelRatio,
    required this.padding,
    required this.style,
  }) : super(
         repaint: Listenable.merge(<Listenable>[
           camera,
           sunChanges,
           instant,
           covered,
           padding,
           style,
         ]),
       );

  final ui.FragmentShader shader;
  final EarthTextures textures;
  final ui.Image borders;
  final ui.Image? moon;
  final ValueListenable<GlobeCamera> camera;
  final AuroraMapScene scene;
  final Listenable sunChanges;
  final ValueListenable<DateTime> instant;
  final ValueListenable<bool> covered;
  final double devicePixelRatio;
  final ValueListenable<EdgeInsets> padding;

  /// 1 the stylized vector palette, 0 the photo.
  final Animation<double> style;

  /// Slightly under 1 keeps the day side out of the blown-white clip so
  /// deserts, snow and ocean glint hold their surface detail.
  static const double exposure = 0.62;
  static const double starGain = 0.35;
  static const double reliefGain = 6.0;

  static DateTime? _skyAt;
  static MoonSky? _skyValue;

  /// The ephemeris once per instant (the camera repaints far more often).
  static MoonSky _sky(DateTime instant) {
    if (_skyAt != instant || _skyValue == null) {
      _skyAt = instant;
      _skyValue = MoonCalculator.at(instant);
    }
    return _skyValue!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (covered.value) return;
    final cam = camera.value;
    final basis = cam.basis;
    final subsolar =
        scene.subsolar ?? SunCalculator.subsolarPoint(instant.value);
    final sun = geoToVector(subsolar.latitude, subsolar.longitude);
    final (galX, galY, galZ) = Celestial.earthToGalactic(instant.value);

    var i = 0;
    void f(double v) => shader.setFloat(i++, v);
    void v3(Vec3 v) {
      f(v.x);
      f(v.y);
      f(v.z);
    }

    final center = GlobeCamera.focalPoint(size, padding.value);
    f(center.dx);
    f(center.dy);
    f(cam.radius);
    f(GlobeCamera.cameraDistance(size));
    v3(basis.east);
    v3(basis.north);
    v3(basis.up);
    v3(sun);
    v3(galX);
    v3(galY);
    v3(galZ);
    f(1 / devicePixelRatio);
    f(textures.tier.width);
    f(textures.tier.starsWidth);
    f(exposure);
    f(starGain);
    f(reliefGain);
    // The Moon and the exact Sun (eclipses), for the shown instant.
    final sky = _sky(instant.value);
    v3(sky.moon);
    f(sky.moonDistance);
    v3(sky.moonNorth);
    v3(sky.sun);
    f(sky.sunDistance);
    f(sky.sunRadius);
    f(moon == null ? 0 : 1);
    f(Curves.easeInOut.transform(style.value));
    const q = FilterQuality.low;
    shader
      ..setImageSampler(0, textures.color, filterQuality: q)
      ..setImageSampler(1, textures.clouds, filterQuality: q)
      ..setImageSampler(2, textures.lights, filterQuality: q)
      ..setImageSampler(3, textures.relief, filterQuality: q)
      ..setImageSampler(4, textures.stars, filterQuality: q)
      ..setImageSampler(5, borders, filterQuality: q)
      ..setImageSampler(
        6,
        moon ?? borders,
        filterQuality: FilterQuality.medium,
      );

    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_EarthPainter old) =>
      old.shader != shader ||
      old.textures != textures ||
      old.borders != borders ||
      old.moon != moon ||
      old.sunChanges != sunChanges ||
      old.covered != covered ||
      old.devicePixelRatio != devicePixelRatio ||
      old.padding != padding ||
      old.style != style;
}
