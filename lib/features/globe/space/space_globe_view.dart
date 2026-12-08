import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/async/latest_only_runner.dart';
import '../../../core/geo/geo_point.dart';
import '../../../core/sun_calculator.dart';
import '../../../core/theme/app_theme.dart';
import '../globe_controller.dart';
import '../globe_destinations.dart';
import '../closeup/closeup.dart';
import '../globe_strings.dart';
import '../lighting/scene_lighting.dart';
import '../map/globe_scene_port.dart';
import 'celestial.dart';
import 'earth_textures.dart';
import 'globe_camera.dart';

/// Renderer-side state pushed by the controller through [GlobeScenePort].
class SpaceGlobeScene extends ChangeNotifier implements GlobeScenePort {
  SceneLighting? _lighting;
  SubsolarPoint? _subsolar;

  /// Set by the view; animates the camera to a destination.
  Future<void> Function(GlobeDestination destination)? flightHandler;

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
}

/// Photoreal Earth from space, rendered by `shaders/earth.frag` on the GPU
/// (Impeller on Android/iOS, CanvasKit WebGL on the web).
///
/// Built once and never rebuilt by providers: scene updates arrive through
/// [GlobeScenePort], the camera centre is reported back to the controller.
/// Starts with the 4K texture set and upgrades to 8K where the GPU allows.
/// Spins slowly while idle, like a planet seen from orbit.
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

  late final GlobeController _controller;
  late final Throttler<GeoPoint> _focusThrottle;
  final SpaceGlobeScene _scene = SpaceGlobeScene();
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
  Duration _lastTick = Duration.zero;
  Duration _idleSince = Duration.zero;
  double _spin = 0; // eased 0…1
  bool _fitted = false;
  bool _touched = false;
  double _scaleStartZoom = 0;

  ui.FragmentShader? _shader;
  EarthTextures? _textures;

  /// Street-level map past [SpaceGlobeView.maxZoom] (web only for now).
  CloseupLayer? _closeup;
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
    _scene.flightHandler = _flyTo;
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
    _closeup?.port.dispose();
    if (widget.camera == null) _camera.dispose();
    _instant.dispose();
    _scene.dispose();
    _focusThrottle.dispose();
    _flight?.dispose();
    _motion.dispose();
    _shader?.dispose();
    _textures?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final program = await ui.FragmentProgram.fromAsset('shaders/earth.frag');
      final first = await EarthTextures.load(EarthTextureTier.high);
      if (!mounted) {
        first.dispose();
        return;
      }
      setState(() {
        _shader = program.fragmentShader();
        _textures = first;
      });
      _controller.attachScene(_scene);

      // Sharper set in the background where the GPU can hold it.
      if (EarthTextures.bestTier == EarthTextureTier.ultra) {
        final ultra = await EarthTextures.load(
          EarthTextureTier.ultra,
          stars: first.stars,
        );
        if (!mounted) {
          ultra.dispose();
          return;
        }
        setState(() => _textures = ultra);
        first.dispose(keepStars: true);
      }
    } catch (error) {
      if (mounted) _controller.reportSceneError('$error');
    }
  }

  void _onCameraChanged() {
    _focusThrottle(_camera.value.center);
    // Near the limit, keep the hidden close-up map loading tiles under the
    // camera so the handover shows imagery straight away.
    final port = _closeup?.port;
    if (port == null || port.active.value) return;
    if (_camera.value.zoom < SpaceGlobeView.maxZoom - 0.8) return;
    _preloadTimer ??= Timer(const Duration(milliseconds: 160), () {
      _preloadTimer = null;
      if (!port.active.value) port.preload(_camera.value);
    });
  }

  void _forwardLighting() {
    final lighting = _scene.lighting;
    final subsolar = _scene.subsolar;
    if (lighting == null || subsolar == null) return;
    _closeup?.port.applyLighting(lighting, subsolar);
  }

  void _onCloseupActive() {
    // Back from the close-up: no spin for a while, like after a gesture.
    _velocity = Offset.zero;
    _interact();
    if (mounted) setState(() {});
  }

  /// Hands the camera to the close-up when the user zooms past the limit.
  void _handOver() {
    final port = _closeup?.port;
    if (port == null || !port.available || port.active.value) return;
    _velocity = Offset.zero;
    _flight?.stop();
    port.enter(_camera.value);
  }

  /// Applies a gesture's camera; zooming past the limit hands over.
  void _setCamera(GlobeCamera requested) {
    _camera.value = _clampZoom(requested);
    if (requested.zoom > SpaceGlobeView.maxZoom + 0.01) _handOver();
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

    if (_velocity != Offset.zero) {
      _velocity *= math.exp(-3.2 * dt);
      _camera.value = _camera.value.panBy(_velocity * dt);
      if (_velocity.distance < 8) {
        _velocity = Offset.zero;
        _idleSince = elapsed;
        _focusThrottle.flush();
      }
      return;
    }

    final flying = _flight?.isAnimating ?? false;
    final idle = !flying && elapsed - _idleSince > _idleBeforeSpin;
    final cam = _camera.value;
    final wanted = idle && cam.zoom < 2.2 ? 1.0 : 0.0;
    _spin += (wanted - _spin) * (1 - math.exp(-dt / 1.4));
    if (_spin > 0.002) {
      // The surface drifts west → east under a fixed sky.
      _camera.value = GlobeCamera(
        center: GeoPoint(
          cam.center.latitude,
          ((cam.center.longitude - _spinRate * _spin * dt) + 540) % 360 - 180,
        ),
        zoom: cam.zoom,
      );
    }
  }

  // ------------------------------------------------------------- gestures

  void _stopMotion() {
    _interact();
    _velocity = Offset.zero;
    _flight?.stop();
  }

  void _onScaleStart(ScaleStartDetails details) {
    _stopMotion();
    _scaleStartZoom = _camera.value.zoom;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_closeupActive.value) return;
    _interact();
    var camera = _camera.value.panBy(details.focalPointDelta);
    if (details.pointerCount > 1) {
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

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _closeupActive.value) return;
    _stopMotion();
    _setCamera(
      _camera.value.withZoom(_camera.value.zoom - event.scrollDelta.dy / 500),
    );
  }

  Future<void> _onDoubleTap() async {
    _stopMotion();
    final wanted = _camera.value.zoom + 1;
    if (_camera.value.zoom > SpaceGlobeView.maxZoom - 0.05) {
      _handOver();
      return;
    }
    final arrived = await _animateTo(
      _clampZoom(_camera.value.withZoom(wanted)),
      arc: false,
    );
    if (arrived && wanted > SpaceGlobeView.maxZoom) _handOver();
  }

  GlobeCamera _clampZoom(GlobeCamera camera) =>
      camera.zoom > SpaceGlobeView.maxZoom
      ? camera.withZoom(SpaceGlobeView.maxZoom)
      : camera;

  // --------------------------------------------------------------- flights

  /// Orbit flight down to the handover point, then the close-up continues
  /// to street level (zoom 15.8, pitch 62°) where it is available.
  Future<void> _flyTo(GlobeDestination destination) async {
    final port = _closeup?.port;
    if (port != null && port.active.value) return port.flyTo(destination);
    final arrived = await _animateTo(
      GlobeCamera(
        center: destination.target,
        zoom: math.min(destination.zoom, SpaceGlobeView.maxZoom),
      ),
    );
    if (!arrived || !mounted || port == null || !port.available) return;
    port.enter(_camera.value);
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
            Listener(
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
                      camera: _camera,
                      scene: _scene,
                      instant: _instant,
                      covered: closeup?.port.covered ?? _never,
                      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
                      padding: widget.ornamentInsets,
                    ),
                  ),
                ),
              ),
            ),
            if (closeup != null) Positioned.fill(child: closeup.widget),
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
/// Mapterhorn terrain).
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
    f(EarthTextures.starsWidth);
    f(exposure);
    f(starGain);
    f(reliefGain);
    shader
      ..setImageSampler(0, textures.color, filterQuality: FilterQuality.low)
      ..setImageSampler(1, textures.sky, filterQuality: FilterQuality.low)
      ..setImageSampler(2, textures.relief, filterQuality: FilterQuality.low)
      ..setImageSampler(3, textures.stars, filterQuality: FilterQuality.low);

    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_EarthPainter old) =>
      old.shader != shader ||
      old.textures != textures ||
      old.covered != covered ||
      old.devicePixelRatio != devicePixelRatio ||
      old.padding != padding;
}
