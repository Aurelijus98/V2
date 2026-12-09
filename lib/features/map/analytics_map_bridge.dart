import 'dart:async';
import 'dart:ui' show Offset;

import 'package:flutter/rendering.dart' show RenderBox;
import 'package:maplibre/maplibre.dart';

import '../../core/analytics/analytics.dart';
import '../../core/analytics/detectors.dart';
import 'aurora_map_style.dart';

/// What the space globe tells analytics about itself (set by AuroraMapView).
class MapProbe {
  const MapProbe({
    required this.box,
    required this.camera,
    required this.isGlobe,
    required this.tapAt,
  });

  /// The map's render box; a pointer whose hit-test path contains it is on the map.
  final RenderBox? Function() box;
  final CameraSample Function() camera;

  /// True while the space globe (not the MapLibre close-up) is what is shown.
  final bool Function() isGlobe;

  /// Describes a tap at [local] (map coordinates) on the globe.
  final ({double? lat, double? lng, String? hit, bool reacted}) Function(
    Offset local,
  )
  tapAt;
}

/// Turns taps and camera changes from both renderers into analytics events:
/// map_tap / dead_tap / rage_tap / gesture. The globe is Flutter-painted, so
/// its pointers come from the app-wide listener; the MapLibre close-up
/// reports through its own events (on web it is an HTML element that Flutter
/// never sees pointers for).
class AnalyticsMapBridge {
  AnalyticsMapBridge({this._sink, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now {
    gestures = GestureSummarizer(
      onSummary: (p) => _a.track(AnalyticsEvents.gesture, p),
      clock: _clock,
    );
  }

  static final AnalyticsMapBridge instance = AnalyticsMapBridge();

  final Analytics? _sink;
  final DateTime Function() _clock;
  Analytics get _a => _sink ?? Analytics.instance;

  MapProbe? probe;
  MapController? closeupController;
  final RageTapDetector rage = RageTapDetector();
  late final GestureSummarizer gestures;
  CameraSample? _closeupCam;
  Timer? _wheelTimer;

  bool get globeActive => probe?.isGlobe() ?? false;

  static double _r3(double v) => double.parse(v.toStringAsFixed(3));
  static double _r2(double v) => double.parse(v.toStringAsFixed(2));

  // -------------------------------------------------------------- globe

  /// A finished tap on the globe at [local] (map coordinates).
  void globeTap(Offset local) {
    final p = probe;
    if (p == null || !p.isGlobe()) return;
    final cam = p.camera();
    final t = p.tapAt(local);
    _emitTap(
      lat: t.lat,
      lng: t.lng,
      cam: cam,
      view: 'globe',
      hit: t.hit,
      reacted: t.reacted,
      screen: local,
    );
  }

  /// Seed (user: false) or follow (user: true) the globe camera for gestures.
  void globeCamera({required bool user}) {
    final p = probe;
    if (p == null || !p.isGlobe()) return;
    gestures.observe(p.camera(), user: user, view: 'globe');
  }

  /// Mouse wheel / trackpad zoom on the globe: the camera eases for a while.
  void globeWheel() {
    globeCamera(user: true);
    _wheelTimer?.cancel();
    _wheelTimer = Timer(const Duration(milliseconds: 250), () {
      globeCamera(user: true);
    });
  }

  // ------------------------------------------------------------ close-up

  void onCloseupCamera(MapEventCameraMove e) {
    final c = e.camera;
    final cam = CameraSample(
      lat: c.center.lat,
      lng: c.center.lon,
      zoom: AuroraMapStyle.toSpaceZoom(c.zoom, c.center.lat),
      pitch: c.pitch,
      bearing: c.bearing,
    );
    _closeupCam = cam;
    gestures.observe(
      cam,
      user: e.reason == CameraChangeReason.gesture,
      view: 'map',
    );
  }

  Future<void> onCloseupClick(MapEventClick e) => _closeupTap(e, false);

  Future<void> onCloseupLongClick(MapEventLongClick e) => _closeupTap(e, true);

  Future<void> _closeupTap(MapEventUserInput e, bool long) async {
    final cam =
        _closeupCam ??
        CameraSample(lat: e.point.lat, lng: e.point.lon, zoom: 0);
    List<String> layers = const [];
    try {
      final found = await closeupController?.queryRenderedFeatures(
        QueryGeometry.point(e.screenPoint),
      );
      layers = <String>{
        for (final f in found ?? const <RenderedFeature>[])
          if ((f.layerId ?? f.sourceLayer) != null)
            (f.layerId ?? f.sourceLayer)!,
      }.take(3).toList();
    } catch (_) {
      // Feature lookup is best effort.
    }
    if (long) {
      _a.track(AnalyticsEvents.mapLongPress, {
        'lat': _r3(e.point.lat),
        'lng': _r3(e.point.lon),
        'zoom': _r2(cam.zoom),
        'view': 'map',
      });
      return;
    }
    _emitTap(
      lat: e.point.lat,
      lng: e.point.lon,
      cam: cam,
      view: 'map',
      hit: layers.isEmpty ? null : layers.first,
      hitLayers: layers,
      reacted: false,
      screen: e.screenPoint,
    );
  }

  // -------------------------------------------------------------- shared

  void _emitTap({
    required double? lat,
    required double? lng,
    required CameraSample cam,
    required String view,
    required String? hit,
    List<String> hitLayers = const [],
    required bool reacted,
    required Offset screen,
  }) {
    final props = <String, Object?>{
      if (lat != null) 'lat': _r3(lat),
      if (lng != null) 'lng': _r3(lng),
      'zoom': _r2(cam.zoom),
      'pitch': _r2(cam.pitch),
      'bearing': _r2(cam.bearing),
      'view': view,
      'hit': hit,
      if (hitLayers.length > 1) 'hit_layers': hitLayers,
      'reacted': reacted,
    };
    // Nothing under the finger and nothing reacted: a dead tap.
    final dead = hit == null && !reacted;
    _a.track(dead ? AnalyticsEvents.deadTap : AnalyticsEvents.mapTap, props);
    final n = rage.add(_clock(), screen);
    if (n != null) {
      _a.track(AnalyticsEvents.rageTap, {
        if (lat != null) 'lat': _r3(lat),
        if (lng != null) 'lng': _r3(lng),
        'zoom': _r2(cam.zoom),
        'taps': n,
        'view': view,
      });
    }
  }
}
