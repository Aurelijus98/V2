import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' hide Visibility;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

import '../../../core/async/latest_only_runner.dart';
import '../../../core/geo/geo_point.dart';
import '../globe_controller.dart';
import 'mapbox_globe_scene.dart';

/// The 3D globe. Built exactly once: it never watches providers, so state
/// changes (clock ticks, slider scrubs) cannot rebuild the platform view.
/// Scene updates flow imperatively: controller → [MapboxGlobeScene].
class GlobeMapView extends ConsumerStatefulWidget {
  const GlobeMapView({super.key, required this.ornamentInsets});

  /// Screen insets occupied by HUD panels; Mapbox ornaments avoid them.
  final ValueListenable<EdgeInsets> ornamentInsets;

  @override
  ConsumerState<GlobeMapView> createState() => _GlobeMapViewState();
}

class _GlobeMapViewState extends ConsumerState<GlobeMapView> {
  late final GlobeController _controller;
  late final Throttler<GeoPoint> _focusThrottle;
  late final MapWidget _mapWidget;
  MapboxGlobeScene? _scene;

  @override
  void initState() {
    super.initState();
    _controller = ref.read(globeControllerProvider.notifier);
    // ~12 updates/s while the globe spins: instant for the eye, cheap for
    // the timezone lookup and solar maths. Idle events deliver the exact end.
    _focusThrottle = Throttler<GeoPoint>(
      const Duration(milliseconds: 80),
      _controller.updateFocus,
    );
    widget.ornamentInsets.addListener(_placeOrnaments);

    const focus = GlobeController.initialFocus;
    _mapWidget = MapWidget(
      key: const ValueKey<String>('aurora-globe-map'),
      styleUri: MapboxStyles.STANDARD,
      textureView: true,
      viewport: CameraViewportState(
        center: Point(coordinates: Position(focus.longitude, focus.latitude)),
        zoom: GlobeController.initialZoom,
        pitch: 0,
        bearing: 0,
      ),
      onMapCreated: _onMapCreated,
      onStyleLoadedListener: _onStyleLoaded,
      onCameraChangeListener: _onCameraChanged,
      onMapIdleListener: _onMapIdle,
      onMapLoadErrorListener: _onMapLoadError,
    );
  }

  @override
  void didUpdateWidget(covariant GlobeMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ornamentInsets != widget.ornamentInsets) {
      oldWidget.ornamentInsets.removeListener(_placeOrnaments);
      widget.ornamentInsets.addListener(_placeOrnaments);
      _placeOrnaments();
    }
  }

  @override
  void dispose() {
    widget.ornamentInsets.removeListener(_placeOrnaments);
    _focusThrottle.dispose();
    final scene = _scene;
    if (scene != null) {
      _controller.detachScene(scene);
      scene.dispose();
    }
    super.dispose();
  }

  void _onMapCreated(MapboxMap map) {
    _scene = MapboxGlobeScene(map);
    _placeOrnaments();
  }

  Future<void> _onStyleLoaded(StyleLoadedEventData _) async {
    final scene = _scene;
    if (scene == null) return;
    await scene.configureStyle();
    if (!mounted) return;
    _controller.attachScene(scene);
  }

  void _onCameraChanged(CameraChangedEventData event) {
    final c = event.cameraState.center.coordinates;
    _focusThrottle(GeoPoint(c.lat.toDouble(), c.lng.toDouble()));
  }

  Future<void> _onMapIdle(MapIdleEventData _) async {
    final scene = _scene;
    if (scene == null) return;
    _focusThrottle.flush();
    final center = await scene.cameraCenter();
    if (!mounted) return;
    _controller.updateFocus(center);
  }

  void _onMapLoadError(MapLoadingErrorEventData error) {
    if (error.type != MapLoadErrorType.STYLE) return;
    _controller.reportSceneError(error.message);
  }

  void _placeOrnaments() {
    final scene = _scene;
    if (scene == null) return;
    unawaited(scene.placeOrnaments(widget.ornamentInsets.value));
  }

  @override
  Widget build(BuildContext context) => _mapWidget;
}
