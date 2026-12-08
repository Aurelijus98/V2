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

import '../../../core/async/latest_only_runner.dart';
import '../../../core/geo/geo_point.dart';
import '../../../core/sun_calculator.dart';
import '../../../core/theme/app_theme.dart';
import '../closeup/closeup.dart';
import '../globe_controller.dart';
import '../globe_destinations.dart';
import '../globe_strings.dart';
import '../lighting/scene_lighting.dart';
import '../map/globe_scene_port.dart';
import 'celestial.dart';
import 'country_labels.dart';
import 'earth_textures.dart';
import 'globe_camera.dart';

/// Renderer-side state pushed by the controller through [GlobeScenePort].
class SpaceGlobeScene extends ChangeNotifier implements GlobeScenePort {
  SceneLighting? _lighting;
  SubsolarPoint? _subsolar;

  /// Set by the view; animates the camera to a destination.
  Future<void> Function(GlobeDestination destination)? flightHandler;

  /// Set by the view; eased zoom by a number of levels.
  void Function(double delta)? zoomHandler;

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
  Future<void> flyTo(GlobeDestination destination) =>
      flightHandler?.call(destination) ?? Future<void>.value();

  @override
  void zoomBy(double delta) => zoomHandler?.call(delta);
}

/// Photoreal Earth from space, rendered by `shaders/earth.frag` on the GPU
/// (Impeller on Android/iOS, CanvasKit WebGL on the web).
///
/// Built once and never rebuilt by providers: scene updates arrive through
/// [GlobeScenePort], the camera centre is reported back to the controller.
///
/// Loading is progressive: a 2K texture set (~1 MB) gives the first frame,
/// the 4K set replaces it in the background and the 8K set is fetched only
/// when the user zooms in close on a device that can hold it. The street-
/// level close-up (web) is downloaded only when the camera approaches it.
///
/// Input: drag with inertia; pinch, mouse wheel, trackpad scroll and pinch,
/// double tap, `+`/`−` and arrow keys and the on-screen buttons all zoom
/// smoothly (eased towards a target). Spins slowly while idle.
class SpaceGlobeView extends ConsumerStatefulWidget {
  const SpaceGlobeView({super.key, required this.ornamentInsets, this.camera});

  final ValueListenable<EdgeInsets> ornamentInsets;

  /// Shared camera (the close-up layer follows it); created if null.
  final ValueNotifier<GlobeCamera>? camera;

  /// Deepest zoom the space view renders; closer views belong to the
  /// close-up layer.
  static const double maxZoom = 3.4;

  @override
  ConsumerState<SpaceGlobeView> createState() => _SpaceGlobeViewState();
}

class _SpaceGlobeViewState extends ConsumerState<SpaceGlobeView>
    with TickerProviderStateMixin {
  static const Duration _idleBeforeSpin = Duration(seconds: 6);

  /// Degrees of longitude per second at full spin (one turn in 2.5 min).
  static const double _spinRate = 2.4;

  /// Seconds for the eased zoom to cover ~63 % of the remaining distance.
  static const double _zoomEase = 0.085;

  /// The 8K textures are fetched once the camera is this close.
  static const double _ultraZoom = 2.2;

  /// The close-up map is mounted (and downloaded) from this zoom on.
  static const double _closeupMountZoom = SpaceGlobeView.maxZoom - 1.3;

  /// How far past [SpaceGlobeView.maxZoom] the globe keeps zooming while
  /// the street-level map is still loading, so zooming never stalls.
  static const double _overzoom = 1.0;

  late final GlobeController _controller;
  late final Throttler<GeoPoint> _focusThrottle;
  final SpaceGlobeScene _scene = SpaceGlobeScene();
  final FocusNode _focus = FocusNode(debugLabel: 'globe');
  late final ValueNotifier<GlobeCamera> _camera =
      widget.camera ??
      ValueNotifier<GlobeCamera>(
        const GlobeCamera(
          center: GlobeController.initialFocus,
          zoom: GlobeController.initialZoom,
        ),
      );
  late final ValueNotifier<DateTime> _instant;
  ProviderSubscription<DateTime>? _instantSub;

  AnimationController? _flight;
  late final Ticker _motion = createTicker(_onMotionTick);
  Offset _velocity = Offset.zero;
  double? _zoomTarget;
  Duration _lastTick = Duration.zero;

  /// When the camera went past the limit with the map available.
  Duration? _pastLimitSince;

  /// Longest wait past the limit for the map's tiles.
  static const Duration _handoverPatience = Duration(milliseconds: 700);
  Duration _idleSince = Duration.zero;
  double _spin = 0; // eased 0…1
  bool _fitted = false;
  bool _touched = false;
  double _scaleStartZoom = 0;

  ui.FragmentShader? _shader;
  EarthTextures? _textures;

  /// Border distance field (a 1×1 "no border" image until it loads).
  ui.Image? _borders;
  List<CountryLabel> _labels = const <CountryLabel>[];
  final Map<(String, int), TextPainter> _labelCache =
      <(String, int), TextPainter>{};
  bool _ultraRequested = false;
  Timer? _ultraTimer;
  Timer? _warmTimer;

  /// Street-level map past [SpaceGlobeView.maxZoom] (web only for now).
  CloseupLayer? _closeup;
  bool _closeupMounted = false;
  bool _flightNeedsCloseup = false;
  Timer? _preloadTimer;
  static const ValueListenable<bool> _never = _Never();

  ValueListenable<bool> get _closeupActive => _closeup?.port.active ?? _never;

  @override
  void initState() {
    super.initState();
    _controller = ref.read(globeControllerProvider.notifier);
    _instant = ValueNotifier<DateTime>(
      ref.read(globeControllerProvider).instantUtc,
    );
    _focusThrottle = Throttler<GeoPoint>(
      const Duration(milliseconds: 80),
      _controller.updateFocus,
    );
    _instantSub = ref.listenManual<DateTime>(
      globeControllerProvider.select((s) => s.instantUtc),
      (_, next) => _instant.value = next,
    );
    _scene
      ..flightHandler = _flyTo
      ..zoomHandler = _zoomBy;
    _closeup = createCloseup(
      camera: _camera,
      insets: widget.ornamentInsets,
      handoverZoom: SpaceGlobeView.maxZoom,
    );
    _scene.addListener(_forwardLighting);
    _closeupActive.addListener(_onCloseupActive);
    _camera.addListener(_onCameraChanged);
    _motion.start();
    unawaited(_load());
  }

  @override
  void dispose() {
    _controller.detachScene(_scene);
    _instantSub?.close();
    _camera.removeListener(_onCameraChanged);
    _closeupActive.removeListener(_onCloseupActive);
    _scene.removeListener(_forwardLighting);
    _preloadTimer?.cancel();
    _ultraTimer?.cancel();
    _warmTimer?.cancel();
    _closeup?.port.dispose();
    if (widget.camera == null) _camera.dispose();
    _instant.dispose();
    _scene.dispose();
    _focusThrottle.dispose();
    _flight?.dispose();
    _motion.dispose();
    _focus.dispose();
    _shader?.dispose();
    _textures?.dispose();
    _borders?.dispose();
    for (final text in _labelCache.values) {
      text.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------- textures

  /// Country borders and names: small, after the first frame.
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
    } catch (_) {
      // Without them the globe is simply unlabelled.
    }
  }

  Future<void> _load() async {
    try {
      final program = await ui.FragmentProgram.fromAsset('shaders/earth.frag');
      final low = await EarthTextures.load(EarthTextureTier.low);
      if (!mounted) {
        low.dispose();
        return;
      }
      setState(() {
        _shader = program.fragmentShader();
        _textures = low;
        _borders = EarthTextures.noBorders();
      });
      _controller.attachScene(_scene);
      unawaited(_loadBordersAndLabels());

      // Sharper set in the background; the first frame is already up.
      final high = await EarthTextures.load(EarthTextureTier.high);
      if (!mounted) {
        high.dispose();
        return;
      }
      setState(() => _textures = high);
      low.dispose();
      _maybeLoadUltra();
      // Street-level scripts (~1 MB) while nothing else is loading, so the
      // first flight or zoom-in does not wait for them.
      _warmTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) _closeup?.port.prepare();
      });
    } catch (error) {
      if (mounted) _controller.reportSceneError('$error');
    }
  }

  /// 8K only on demand: a capable device, the 4K set in place and the
  /// camera resting in close orbit for a moment. Never during flights or
  /// near the street-level handover, where it would compete with the
  /// map's tiles for bandwidth and the GPU upload would stutter.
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
        );
        if (!mounted) {
          ultra.dispose();
          return;
        }
        setState(() => _textures = ultra);
        current.dispose(keepStars: true);
      } catch (_) {
        // Keep the 4K set.
      }
    }());
  }

  // --------------------------------------------------------------- camera

  void _onCameraChanged() {
    final camera = _camera.value;
    _focusThrottle(camera.center);
    _maybeLoadUltra();
    _updateCloseupMount();

    // Near the limit, keep the hidden close-up map loading tiles under the
    // camera so the handover shows imagery straight away.
    final port = _closeup?.port;
    if (port == null || port.active.value) return;
    if (camera.zoom < SpaceGlobeView.maxZoom - 0.8) return;
    _preloadTimer ??= Timer(const Duration(milliseconds: 160), () {
      _preloadTimer = null;
      if (!port.active.value) port.preload(_camera.value);
    });
  }

  /// The map's HTML element only exists while it may be needed: a platform
  /// view in the tree makes the web engine composite extra canvases.
  void _updateCloseupMount() {
    final port = _closeup?.port;
    if (port == null) return;
    final zoom = _camera.value.zoom;
    final want =
        port.active.value ||
        _flightNeedsCloseup ||
        zoom > _closeupMountZoom ||
        (_closeupMounted && zoom > _closeupMountZoom - 0.4);
    if (want == _closeupMounted) return;
    if (want) port.prepare();
    // Camera changes can arrive mid-build (first-layout fit): defer then.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updateCloseupMount();
      });
      return;
    }
    setState(() => _closeupMounted = want);
  }

  void _forwardLighting() {
    final lighting = _scene.lighting;
    final subsolar = _scene.subsolar;
    if (lighting == null || subsolar == null) return;
    _closeup?.port.applyLighting(lighting, subsolar);
  }

  void _onCloseupActive() {
    // Back from the close-up: continue from where it left, no spin yet.
    _velocity = Offset.zero;
    _zoomTarget = null;
    _interact();
    _updateCloseupMount();
    if (mounted) setState(() {});
  }

  /// Deepest space-view zoom: past the handover while the map loads.
  double get _zoomLimit => _closeup == null
      ? SpaceGlobeView.maxZoom
      : SpaceGlobeView.maxZoom + _overzoom;

  /// Hands the camera to the close-up when the user zooms past the limit.
  void _handOver() {
    final port = _closeup?.port;
    if (port == null || !port.available || port.active.value) return;
    _velocity = Offset.zero;
    _zoomTarget = null;
    _flight?.stop();
    port.enter(_camera.value);
  }

  /// Applies a gesture's camera; past the limit the next frame hands over
  /// (once the map has its tiles).
  void _setCamera(GlobeCamera requested) {
    _camera.value = _clampZoom(requested);
  }

  // ----------------------------------------------------- fit, spin, inertia

  /// Whole planet framed between the HUD panels on first layout.
  void _fit(Size size) {
    if (_fitted || size.isEmpty) return;
    _fitted = true;
    if (_touched) return;
    final insets = widget.ornamentInsets.value;
    final free = math.min(size.width, size.height - insets.vertical);
    final s = 0.42 * math.max(free, 200.0); // silhouette radius on screen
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
    if (_closeupActive.value) return;

    var cam = _camera.value;
    var moved = false;

    // Eased zoom towards the target (wheel, trackpad, keys, buttons).
    final target = _zoomTarget;
    if (target != null) {
      final limit = math.min(target, _zoomLimit);
      var zoom =
          cam.zoom + (limit - cam.zoom) * (1 - math.exp(-dt / _zoomEase));
      if ((limit - zoom).abs() < 0.002) zoom = limit;
      cam = cam.withZoom(zoom);
      moved = true;
      _idleSince = elapsed;
      if (zoom == limit) _zoomTarget = null;
    }

    // Past the limit (zoomed on while the map was loading): hand over as
    // soon as the street-level map has its tiles, mid-zoom included; the
    // globe keeps zooming meanwhile, but not for long.
    final port = _closeup?.port;
    final pastLimit =
        cam.zoom > SpaceGlobeView.maxZoom + 0.01 &&
        port != null &&
        port.available;
    if (!pastLimit) _pastLimitSince = null;
    final since = pastLimit ? (_pastLimitSince ??= elapsed) : elapsed;
    if (pastLimit &&
        (port.settled ||
            elapsed - since > _handoverPatience ||
            cam.zoom >= _zoomLimit - 0.02)) {
      _camera.value = cam;
      _handOver();
      // The rest of the wheel or pinch zoom continues in the close-up.
      final rest = (target ?? cam.zoom) - cam.zoom;
      if (rest > 0.05 && port.active.value) port.zoomBy(rest);
      return;
    }

    // Throw inertia.
    if (_velocity != Offset.zero) {
      _velocity *= math.exp(-3.2 * dt);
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
      // The surface drifts west → east under a fixed sky.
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

  void _stopMotion() {
    _interact();
    _velocity = Offset.zero;
    _flight?.stop();
  }

  /// Eased zoom by [delta] levels; the close-up takes over past the limit.
  void _zoomBy(double delta) {
    final port = _closeup?.port;
    if (port != null && port.active.value) {
      port.zoomBy(delta);
      return;
    }
    _stopMotion();
    final from = _zoomTarget ?? _camera.value.zoom;
    _zoomTarget = (from + delta).clamp(GlobeCamera.minZoom, _zoomLimit);
    if (port != null && _zoomTarget! > _closeupMountZoom) port.prepare();
  }

  void _onScaleStart(ScaleStartDetails details) {
    _stopMotion();
    _zoomTarget = null;
    _scaleStartZoom = _camera.value.zoom;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_closeupActive.value) return;
    _interact();
    var camera = _camera.value.panBy(details.focalPointDelta);
    if (details.pointerCount > 1 || details.scale != 1.0) {
      camera = camera.withZoom(
        _scaleStartZoom + math.log(details.scale) / math.ln2,
      );
    }
    _setCamera(camera);
  }

  void _onScaleEnd(ScaleEndDetails details) {
    if (_closeupActive.value) return;
    _interact();
    if (details.pointerCount > 0) return;
    final v = details.velocity.pixelsPerSecond;
    if (v.distance < 60) {
      _focusThrottle.flush();
      return;
    }
    _velocity = v;
  }

  /// Mouse wheel and trackpad scroll (ticks of ~100 px → ⅓ level), trackpad
  /// pinch (browser ctrl+wheel → scale events).
  void _onPointerSignal(PointerSignalEvent event) {
    if (_closeupActive.value) return;
    switch (event) {
      case PointerScrollEvent(:final scrollDelta):
        _zoomBy(-scrollDelta.dy / 300);
      case PointerScaleEvent(:final scale):
        if (scale > 0) _zoomBy(math.log(scale) / math.ln2);
      default:
        return;
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final port = _closeup?.port;
    final closeup = port != null && port.active.value;
    void pan(Offset screen) {
      if (closeup) {
        port.panBy(-screen * 0.35);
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

  void _onDoubleTap() {
    final port = _closeup?.port;
    if (_camera.value.zoom > SpaceGlobeView.maxZoom - 0.05 &&
        port != null &&
        port.available) {
      _handOver();
      return;
    }
    _zoomBy(1);
  }

  GlobeCamera _clampZoom(GlobeCamera camera) =>
      camera.zoom > _zoomLimit ? camera.withZoom(_zoomLimit) : camera;

  // --------------------------------------------------------------- flights

  /// Orbit flight down to the handover point, then the close-up continues
  /// to street level (zoom 15.8, pitch 62°) where it is available.
  Future<void> _flyTo(GlobeDestination destination) async {
    final port = _closeup?.port;
    if (port != null && port.active.value) return port.flyTo(destination);
    _zoomTarget = null;
    if (port != null) {
      _flightNeedsCloseup = true;
      _updateCloseupMount();
      port
        ..prepare()
        // Destination tiles download during the orbit flight.
        ..prefetch(destination);
    }
    try {
      final arrived = await _animateTo(
        GlobeCamera(
          center: destination.target,
          zoom: math.min(destination.zoom, SpaceGlobeView.maxZoom),
        ),
      );
      if (!arrived || !mounted || port == null) return;
      if (!await port.whenReady(const Duration(seconds: 25)) || !mounted) {
        return;
      }
      port.enter(_camera.value);
    } finally {
      _flightNeedsCloseup = false;
      if (mounted) _updateCloseupMount();
    }
    await port.flyTo(destination);
  }

  /// Animates the camera; false if another gesture or flight cut it short.
  Future<bool> _animateTo(GlobeCamera target, {bool arc = true}) async {
    _interact();
    _velocity = Offset.zero;
    _flight?.dispose();
    final from = _camera.value;
    final degrees = from.center.angularDistanceTo(target.center);
    final flight = _flight = AnimationController(
      vsync: this,
      duration: Duration(
        milliseconds: arc ? 1800 + (degrees * 12).round() : 450,
      ),
    );
    final curve = CurvedAnimation(parent: flight, curve: Curves.easeInOutCubic);
    flight.addListener(() {
      _camera.value = arc
          ? GlobeCamera.fly(from, target, curve.value)
          : GlobeCamera(
              center: target.center,
              zoom: ui.lerpDouble(from.zoom, target.zoom, curve.value)!,
            );
    });
    try {
      await flight.forward().orCancel;
    } on TickerCanceled {
      return false;
    } finally {
      curve.dispose();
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
    final closeup = _closeup;
    return LayoutBuilder(
      builder: (context, constraints) {
        _fit(constraints.biggest);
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
                  onDoubleTap: _onDoubleTap,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _EarthPainter(
                        shader: shader,
                        textures: textures,
                        borders: _borders!,
                        camera: _camera,
                        scene: _scene,
                        instant: _instant,
                        covered: closeup?.port.covered ?? _never,
                        devicePixelRatio: MediaQuery.devicePixelRatioOf(
                          context,
                        ),
                        padding: widget.ornamentInsets,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_labels.isNotEmpty)
              IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: CountryLabelPainter(
                      labels: _labels,
                      camera: _camera,
                      padding: widget.ornamentInsets,
                      hidden: _closeupActive,
                      cache: _labelCache,
                      sunChanges: _scene,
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
            if (closeup != null && _closeupMounted)
              Positioned.fill(child: closeup.widget),
            ValueListenableBuilder<EdgeInsets>(
              valueListenable: widget.ornamentInsets,
              builder: (context, insets, _) => Positioned(
                right: 12,
                bottom: insets.bottom + 4,
                child: IgnorePointer(
                  child: _Attribution(closeup: _closeupActive.value),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A listenable that is always false (no close-up on this platform).
class _Never implements ValueListenable<bool> {
  const _Never();

  @override
  bool get value => false;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// Licence credits for the imagery (NASA public domain, CC BY 4.0 textures,
/// Mapterhorn terrain), or the close-up's sources while it is shown.
class _Attribution extends StatelessWidget {
  const _Attribution({required this.closeup});

  /// Credits of the close-up sources instead of the space textures.
  final bool closeup;

  @override
  Widget build(BuildContext context) {
    return Text(
      closeup ? GlobeStrings.closeupAttribution : GlobeStrings.spaceAttribution,
      style: const TextStyle(
        fontSize: 9,
        letterSpacing: 0.2,
        color: Color(0x73FFFFFF),
        shadows: <Shadow>[Shadow(blurRadius: 4)],
      ),
    );
  }
}

class _EarthPainter extends CustomPainter {
  _EarthPainter({
    required this.shader,
    required this.textures,
    required this.borders,
    required this.camera,
    required this.scene,
    required this.instant,
    required this.covered,
    required this.devicePixelRatio,
    required this.padding,
  }) : super(
         repaint: Listenable.merge(<Listenable>[
           camera,
           scene,
           instant,
           covered,
           padding,
         ]),
       );

  final ui.FragmentShader shader;
  final EarthTextures textures;
  final ui.Image borders;
  final ValueListenable<GlobeCamera> camera;
  final SpaceGlobeScene scene;
  final ValueListenable<DateTime> instant;

  /// The close-up map is fully on top: nothing to paint.
  final ValueListenable<bool> covered;
  final double devicePixelRatio;

  /// HUD insets: the globe centres in the space between the panels.
  final ValueListenable<EdgeInsets> padding;

  static const double exposure = 0.7;
  static const double starGain = 0.35;
  static const double reliefGain = 6.0;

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
    const q = FilterQuality.low;
    shader
      ..setImageSampler(0, textures.color, filterQuality: q)
      ..setImageSampler(1, textures.clouds, filterQuality: q)
      ..setImageSampler(2, textures.lights, filterQuality: q)
      ..setImageSampler(3, textures.relief, filterQuality: q)
      ..setImageSampler(4, textures.stars, filterQuality: q)
      ..setImageSampler(5, borders, filterQuality: q);

    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_EarthPainter old) =>
      old.shader != shader ||
      old.textures != textures ||
      old.borders != borders ||
      old.covered != covered ||
      old.devicePixelRatio != devicePixelRatio ||
      old.padding != padding;
}
