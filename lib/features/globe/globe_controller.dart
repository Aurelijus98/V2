import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../core/geo/geo_point.dart';
import '../../core/sun_calculator.dart';
import '../../core/timezone_service.dart';
import 'globe_destinations.dart';
import 'globe_state.dart';
import 'lighting/scene_lighting.dart';
import 'map/globe_scene_port.dart';

/// Offline time-zone resolver.
final timezoneServiceProvider = Provider<TimezoneService>(
  (ref) => TimezoneService.instance,
);

/// Wall clock (overridable in tests).
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Globe state: camera focus, simulated date/time, LIVE mode, sun & lights.
final globeControllerProvider = NotifierProvider<GlobeController, GlobeState>(
  GlobeController.new,
);

/// Owns the globe's time model and keeps the rendered scene (lights,
/// basemap preset, sky and night overlay) in sync with it.
///
/// Widgets subscribe to narrow slices via `ref.watch(provider.select(...))`;
/// the map widget never subscribes at all — scene updates are pushed to it
/// imperatively through [GlobeScenePort], so the once-per-second LIVE tick
/// rebuilds only the clock text and the slider thumb.
class GlobeController extends Notifier<GlobeState> {
  /// Initial camera: the whole globe, centred on Vilnius.
  static const GeoPoint initialFocus = GeoPoint(54.6872, 25.2797);

  /// Whole planet in view (≈ 90 % of a phone's width) on launch.
  static const double initialZoom = 0.7;

  late TimezoneService _zones;
  late DateTime Function() _clock;
  Timer? _ticker;
  GlobeScenePort? _scene;

  @override
  GlobeState build() {
    _zones = ref.watch(timezoneServiceProvider);
    _clock = ref.watch(clockProvider);
    ref.onDispose(() {
      _stopTicker();
      _scene = null;
    });

    final initial = _compose(
      focus: initialFocus,
      instant: _nowToTheSecond(),
      isLive: true,
      cameraReady: false,
    );
    _scheduleTick();
    return initial;
  }

  // ---------------------------------------------------------------- commands

  /// Camera centre moved (called by the map view, throttled).
  void updateFocus(GeoPoint focus) {
    final current = state;
    if (current.focus == focus) return;
    _emit(
      _compose(
        focus: focus,
        instant: current.instantUtc,
        isLive: current.isLive,
        cameraReady: current.cameraReady,
        previous: current,
      ),
    );
  }

  /// Slider: jump to [second] of the current local day. Leaves LIVE mode.
  void scrubToSecond(int second) {
    final current = state;
    _stopTicker();
    final local = current.localTime;
    final instant = tz.TZDateTime(
      current.zone.location,
      local.year,
      local.month,
      local.day,
      0,
      0,
      second.clamp(0, Duration.secondsPerDay - 1),
    ).toUtc();
    if (!current.isLive && instant == current.instantUtc) return;
    _emit(
      _compose(
        focus: current.focus,
        instant: instant,
        isLive: false,
        cameraReady: current.cameraReady,
        previous: current,
      ),
    );
  }

  /// Date picker: same local time of day on [date]. Leaves LIVE mode.
  void selectDate(DateTime date) {
    final current = state;
    _stopTicker();
    final instant = tz.TZDateTime(
      current.zone.location,
      date.year,
      date.month,
      date.day,
      0,
      0,
      current.secondOfDay,
    ).toUtc();
    _emit(
      _compose(
        focus: current.focus,
        instant: instant,
        isLive: false,
        cameraReady: current.cameraReady,
        previous: current,
      ),
    );
  }

  /// LIVE: follow real time, ticking on every wall-clock second.
  void setLive(bool live) {
    final current = state;
    if (live == current.isLive) return;
    if (live) {
      _emit(
        _compose(
          focus: current.focus,
          instant: _nowToTheSecond(),
          isLive: true,
          cameraReady: current.cameraReady,
          previous: current,
        ),
      );
      _scheduleTick();
    } else {
      _stopTicker();
      _emit(current.copyWith(isLive: false));
    }
  }

  void toggleLive() => setLive(!state.isLive);

  /// Cinematic flight to [destination]; the HUD follows through camera events.
  Future<void> flyTo(GlobeDestination destination) async {
    await _scene?.flyTo(destination);
  }

  /// Eased zoom in (positive) or out by [delta] levels.
  void zoomBy(double delta) => _scene?.zoomBy(delta);

  /// The map finished configuring its style and can receive scene updates.
  void attachScene(GlobeScenePort scene) {
    _scene = scene;
    final current = state;
    scene
      ..applyLighting(current.lighting)
      ..applyNightOverlay(current.subsolar);
    if (!current.cameraReady || current.sceneError != null) {
      state = current.copyWith(cameraReady: true, clearSceneError: true);
    }
  }

  /// The basemap style failed to load (shown on the loading veil).
  void reportSceneError(String message) {
    if (state.cameraReady) return;
    state = state.copyWith(sceneError: message);
  }

  void detachScene(GlobeScenePort scene) {
    if (identical(_scene, scene)) _scene = null;
  }

  // ---------------------------------------------------------------- internals

  void _emit(GlobeState next) {
    final previous = state;
    state = next;
    final scene = _scene;
    if (scene == null) return;
    if (next.lighting != previous.lighting) scene.applyLighting(next.lighting);
    if (next.subsolar != previous.subsolar) {
      scene.applyNightOverlay(next.subsolar);
    }
  }

  GlobeState _compose({
    required GeoPoint focus,
    required DateTime instant,
    required bool isLive,
    required bool cameraReady,
    GlobeState? previous,
  }) {
    final zone = _zones.resolve(focus.latitude, focus.longitude);
    final local = zone.localTime(instant);
    final sun = SunCalculator.position(
      latitude: focus.latitude,
      longitude: focus.longitude,
      dateTime: instant,
    );
    final lighting = SceneLighting.fromSun(sun);
    final subsolar = SunCalculator.subsolarPoint(instant).quantized();

    return GlobeState(
      focus: focus,
      zone: zone,
      instantUtc: instant,
      localTime: local,
      isLive: isLive,
      sun: sun,
      day: _solarDay(focus, zone, local, previous?.day),
      lighting: lighting == previous?.lighting ? previous!.lighting : lighting,
      subsolar: subsolar == previous?.subsolar ? previous!.subsolar : subsolar,
      cameraReady: cameraReady,
      sceneError: previous?.sceneError,
    );
  }

  /// Reuses [previous] unless the local date, zone or place (> ~1 km) changed.
  SolarDay _solarDay(
    GeoPoint focus,
    TimeZoneInfo zone,
    tz.TZDateTime local,
    SolarDay? previous,
  ) {
    final date = DateTime.utc(local.year, local.month, local.day);
    if (previous != null &&
        previous.date == date &&
        previous.zoneId == zone.id &&
        previous.anchor.angularDistanceTo(focus) < 0.01) {
      return previous;
    }
    return buildSolarDay(focus, zone, date);
  }

  /// Solar events and elevation profile of local [date] at [focus].
  static SolarDay buildSolarDay(
    GeoPoint focus,
    TimeZoneInfo zone,
    DateTime date,
  ) {
    final location = zone.location;
    final times = SunCalculator.times(
      latitude: focus.latitude,
      longitude: focus.longitude,
      dateTime: tz.TZDateTime(location, date.year, date.month, date.day, 12),
    );

    int? secondOf(DateTime? utc) {
      if (utc == null) return null;
      final l = tz.TZDateTime.from(utc, location);
      if (l.year != date.year || l.month != date.month || l.day != date.day) {
        return null;
      }
      return l.hour * 3600 + l.minute * 60 + l.second;
    }

    final profile = List<double>.generate(
      SolarDay.profileSamples,
      (i) => SunCalculator.position(
        latitude: focus.latitude,
        longitude: focus.longitude,
        dateTime: tz.TZDateTime(
          location,
          date.year,
          date.month,
          date.day,
          0,
          0,
          i * SolarDay.profileStepSeconds,
        ),
      ).elevation,
      growable: false,
    );

    return SolarDay(
      date: date,
      anchor: focus,
      zoneId: zone.id,
      times: times,
      elevationProfile: profile,
      sunriseSecond: secondOf(times.sunrise),
      solarNoonSecond: secondOf(times.solarNoon),
      sunsetSecond: secondOf(times.sunset),
      goldenMorningEndSecond: secondOf(times.goldenHourMorningEnd),
      goldenEveningStartSecond: secondOf(times.goldenHourEveningStart),
    );
  }

  void _scheduleTick() {
    _ticker?.cancel();
    final now = _clock();
    // Fire just after the next wall-clock second boundary (drift-free).
    final untilNextSecond = Duration(
      microseconds:
          Duration.microsecondsPerSecond -
          now.millisecond * Duration.microsecondsPerMillisecond -
          now.microsecond +
          3000,
    );
    _ticker = Timer(untilNextSecond, _onTick);
  }

  void _onTick() {
    if (!ref.mounted) return;
    final current = state;
    if (!current.isLive) return;
    _emit(
      _compose(
        focus: current.focus,
        instant: _nowToTheSecond(),
        isLive: true,
        cameraReady: current.cameraReady,
        previous: current,
      ),
    );
    _scheduleTick();
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  DateTime _nowToTheSecond() {
    final now = _clock().toUtc();
    return DateTime.utc(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute,
      now.second,
    );
  }
}
