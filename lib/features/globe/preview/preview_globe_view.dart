import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/async/latest_only_runner.dart';
import '../../../core/geo/geo_point.dart';
import '../../../core/sun_calculator.dart';
import '../../../core/theme/app_theme.dart';
import '../globe_controller.dart';
import '../globe_destinations.dart';
import '../globe_strings.dart';
import '../lighting/night_overlay.dart';
import '../lighting/scene_lighting.dart';
import '../map/globe_scene_port.dart';
import 'globe_camera.dart';

/// Renderer-side state of the preview globe: what the controller pushes
/// through [GlobeScenePort], plus a hook the view uses for camera flights.
class PreviewGlobeScene extends ChangeNotifier implements GlobeScenePort {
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

/// Self-contained globe used where the Mapbox SDK is unavailable (web).
///
/// Same contract as the Mapbox view: built once, never watches providers,
/// receives scene updates through [GlobeScenePort] and reports the camera
/// centre back to the controller. It renders Natural Earth coastlines, not
/// Mapbox Standard: no 3D buildings or terrain, so flights stop at region
/// level.
class PreviewGlobeView extends ConsumerStatefulWidget {
  const PreviewGlobeView({super.key, required this.ornamentInsets});

  final ValueListenable<EdgeInsets> ornamentInsets;

  /// City-scale zoom is meaningless without vector tiles.
  static const double flightZoom = 2.3;

  @override
  ConsumerState<PreviewGlobeView> createState() => _PreviewGlobeViewState();
}

class _PreviewGlobeViewState extends ConsumerState<PreviewGlobeView>
    with TickerProviderStateMixin {
  late final GlobeController _controller;
  late final Throttler<GeoPoint> _focusThrottle;
  final PreviewGlobeScene _scene = PreviewGlobeScene();
  final ValueNotifier<GlobeCamera> _camera = ValueNotifier<GlobeCamera>(
    const GlobeCamera(
      center: GlobeController.initialFocus,
      zoom: GlobeController.initialZoom,
    ),
  );

  /// 0 = day basemap, 1 = night; eased like the Mapbox preset cross-fade.
  late final AnimationController _night = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );
  AnimationController? _flight;
  late final Ticker _inertia = createTicker(_onInertiaTick);
  Offset _velocity = Offset.zero;
  Duration _lastInertiaTick = Duration.zero;
  double _scaleStartZoom = 0;

  ui.FragmentShader? _shader;
  ui.Image? _mask;

  @override
  void initState() {
    super.initState();
    _controller = ref.read(globeControllerProvider.notifier);
    _focusThrottle = Throttler<GeoPoint>(
      const Duration(milliseconds: 80),
      _controller.updateFocus,
    );
    _scene
      ..flightHandler = _flyTo
      ..addListener(_onSceneChanged);
    _camera.addListener(_onCameraChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    _controller.detachScene(_scene);
    _scene.dispose();
    _camera.dispose();
    _focusThrottle.dispose();
    _night.dispose();
    _flight?.dispose();
    _inertia.dispose();
    _shader?.dispose();
    _mask?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/preview_globe.frag',
      );
      final bytes = await rootBundle.load('assets/preview/earth_mask.png');
      final codec = await ui.instantiateImageCodec(bytes.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _shader = program.fragmentShader();
        _mask = frame.image;
      });
      _controller.attachScene(_scene);
    } catch (error) {
      if (mounted) _controller.reportSceneError('$error');
    }
  }

  void _onSceneChanged() {
    final night = _scene.lighting?.preset == BasemapLightPreset.night;
    if (night && _night.status != AnimationStatus.forward && _night.value < 1) {
      _night.forward();
    } else if (!night &&
        _night.status != AnimationStatus.reverse &&
        _night.value > 0) {
      _night.reverse();
    }
  }

  void _onCameraChanged() => _focusThrottle(_camera.value.center);

  // ------------------------------------------------------------- gestures

  void _stopMotion() {
    _inertia.stop();
    _velocity = Offset.zero;
    _flight?.stop();
  }

  void _onScaleStart(ScaleStartDetails details) {
    _stopMotion();
    _scaleStartZoom = _camera.value.zoom;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    var camera = _camera.value.panBy(details.focalPointDelta);
    if (details.pointerCount > 1) {
      camera = camera.withZoom(
        _scaleStartZoom + math.log(details.scale) / math.ln2,
      );
    }
    _camera.value = camera;
  }

  void _onScaleEnd(ScaleEndDetails details) {
    if (details.pointerCount > 0) return;
    _velocity = details.velocity.pixelsPerSecond;
    if (_velocity.distance < 60) {
      _focusThrottle.flush();
      return;
    }
    _lastInertiaTick = Duration.zero;
    _inertia.start();
  }

  void _onInertiaTick(Duration elapsed) {
    final dt = (elapsed - _lastInertiaTick).inMicroseconds / 1e6;
    _lastInertiaTick = elapsed;
    _velocity *= math.exp(-3.2 * dt);
    _camera.value = _camera.value.panBy(_velocity * dt);
    if (_velocity.distance < 8) {
      _inertia.stop();
      _focusThrottle.flush();
    }
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    _stopMotion();
    _camera.value = _camera.value.withZoom(
      _camera.value.zoom - event.scrollDelta.dy / 500,
    );
  }

  void _onDoubleTap() {
    _stopMotion();
    unawaited(
      _animateTo(_camera.value.withZoom(_camera.value.zoom + 1), arc: false),
    );
  }

  // --------------------------------------------------------------- flights

  Future<void> _flyTo(GlobeDestination destination) => _animateTo(
    GlobeCamera(
      center: destination.target,
      zoom: math.min(destination.zoom, PreviewGlobeView.flightZoom),
    ),
  );

  Future<void> _animateTo(GlobeCamera target, {bool arc = true}) async {
    _inertia.stop();
    _flight?.dispose();
    final from = _camera.value;
    final degrees = from.center.angularDistanceTo(target.center);
    final flight = _flight = AnimationController(
      vsync: this,
      duration: Duration(
        milliseconds: arc ? 1400 + (degrees * 12).round() : 450,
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
      return;
    } finally {
      curve.dispose();
    }
    _focusThrottle.flush();
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    final mask = _mask;
    return ColoredBox(
      color: AppColors.oled,
      child: shader == null || mask == null
          ? const SizedBox.expand()
          : Listener(
              onPointerSignal: _onPointerSignal,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onScaleStart: _onScaleStart,
                onScaleUpdate: _onScaleUpdate,
                onScaleEnd: _onScaleEnd,
                onDoubleTap: _onDoubleTap,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: _GlobePainter(
                          shader: shader,
                          mask: mask,
                          camera: _camera,
                          scene: _scene,
                          night: _night,
                          devicePixelRatio: MediaQuery.devicePixelRatioOf(
                            context,
                          ),
                          labelStyle: DefaultTextStyle.of(context).style,
                          padding: widget.ornamentInsets,
                        ),
                      ),
                    ),
                    ValueListenableBuilder<EdgeInsets>(
                      valueListenable: widget.ornamentInsets,
                      builder: (context, insets, _) => Positioned(
                        left: 16,
                        bottom: insets.bottom + 8,
                        child: const IgnorePointer(child: _PreviewBadge()),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _PreviewBadge extends StatelessWidget {
  const _PreviewBadge();

  @override
  Widget build(BuildContext context) {
    return const Text(
      GlobeStrings.previewBadge,
      style: TextStyle(
        fontSize: 10.5,
        letterSpacing: 0.3,
        color: AppColors.textSecondary,
        shadows: <Shadow>[Shadow(blurRadius: 4), Shadow(blurRadius: 10)],
      ),
    );
  }
}

class _GlobePainter extends CustomPainter {
  _GlobePainter({
    required this.shader,
    required this.mask,
    required this.camera,
    required this.scene,
    required this.night,
    required this.devicePixelRatio,
    required this.labelStyle,
    required this.padding,
  }) : super(
         repaint: Listenable.merge(<Listenable>[camera, scene, night, padding]),
       );

  final ui.FragmentShader shader;
  final ui.Image mask;
  final ValueListenable<GlobeCamera> camera;
  final PreviewGlobeScene scene;
  final Animation<double> night;
  final double devicePixelRatio;
  final TextStyle labelStyle;

  /// HUD insets: the globe centres in the space between the panels.
  final ValueListenable<EdgeInsets> padding;

  static const double _maskTexelsPerRadian = 4096 / (2 * math.pi);

  @override
  void paint(Canvas canvas, Size size) {
    final cam = camera.value;
    final basis = cam.basis;
    final radius = cam.radius;
    final lighting = scene.lighting;
    final subsolar =
        scene.subsolar ?? const SubsolarPoint(latitude: 0, longitude: 0);
    final sun = geoToVector(subsolar.latitude, subsolar.longitude);
    final halo = lighting?.skyHaloColor ?? const Color(0xFFFFFFFF);
    final light = lighting?.directionalColor ?? const Color(0xFFFFFFFF);

    var i = 0;
    void f(double v) => shader.setFloat(i++, v);
    void v3(Vec3 v) {
      f(v.x);
      f(v.y);
      f(v.z);
    }

    void rgb(Color c) {
      f(c.r);
      f(c.g);
      f(c.b);
    }

    final insets = padding.value;
    final center = GlobeCamera.focalPoint(size, insets);
    f(center.dx);
    f(center.dy);
    f(radius);
    f(GlobeCamera.cameraDistance(size));
    v3(basis.east);
    v3(basis.north);
    v3(basis.up);
    v3(sun);
    f(night.value);
    f(NightOverlay.alphaFactorAtZoom(cam.zoom));
    rgb(halo);
    rgb(light);
    f(_maskTexelsPerRadian / (radius * devicePixelRatio));
    shader.setImageSampler(0, mask, filterQuality: FilterQuality.low);

    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
    _paintDestinations(canvas, size, cam, insets);
  }

  void _paintDestinations(
    Canvas canvas,
    Size size,
    GlobeCamera cam,
    EdgeInsets insets,
  ) {
    for (final destination in GlobeDestinations.quickJumps) {
      final point = cam.project(destination.target, size, padding: insets);
      if (point == null) continue;
      canvas
        ..drawCircle(
          point,
          7,
          Paint()
            ..color = AppColors.sun.withValues(alpha: 0.28)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        )
        ..drawCircle(point, 3, Paint()..color = AppColors.sun);
      final label = TextPainter(
        text: TextSpan(
          text: destination.city,
          style: labelStyle.merge(
            const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
              shadows: <Shadow>[Shadow(blurRadius: 6)],
            ),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, point + const Offset(8, -7));
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(_GlobePainter old) =>
      old.shader != shader ||
      old.mask != mask ||
      old.devicePixelRatio != devicePixelRatio ||
      old.labelStyle != labelStyle ||
      old.padding != padding;
}
