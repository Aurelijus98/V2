import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../core/geo/geo_point.dart';
import '../../core/sun_calculator.dart';
import '../../core/timezone_service.dart';
import '../map/gps/user_location.dart';
import '../map/lighting/scene_lighting.dart';
import '../map/map_scene_port.dart';
import 'timeline_state.dart';

/// Offline time-zone resolver.
final timezoneServiceProvider = Provider<TimezoneService>(
  (ref) => TimezoneService.instance,
);

/// Wall clock (overridable in tests).
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Timeline & sun state: camera focus, simulated instant, LIVE mode,
/// Play/Pause timelapse, solar day & scene lighting.
final timelineControllerProvider =
    NotifierProvider<TimelineController, TimelineState>(TimelineController.new);

/// Owns the globe's time model and pushes lighting/night updates imperatively
/// to the attached [MapScenePort] so the map widget tree never rebuilds on
/// clock ticks or slider scrubbing.
class TimelineController extends Notifier<TimelineState> {
  /// Initial camera: the whole globe, centred on Vilnius.
  static const GeoPoint initialFocus = GeoPoint(54.6872, 25.2797);

  /// Whole planet in view on launch.
  static const double initialZoom = 0.7;

  /// Timelapse cadence: 20 ticks/sec × 180 s = 1 simulated hour per real second
  /// (full 24-hour day/night cycle in 24 seconds).
  static const Duration _timelapseInterval = Duration(milliseconds: 50);
  static const int _timelapseStepSeconds = 180;

  late TimezoneService _zones;
  late DateTime Function() _clock;
  Timer? _liveTicker;
  Timer? _timelapseTicker;
  MapScenePort? _scene;

  /// A zone change must hold this long before it is shown, so a camera
  /// passing over a border (or one stale frame during a handover) does not
  /// flash another zone's clock.
  static const Duration _zoneHold = Duration(milliseconds: 300);
  String? _pendingZone;
  Timer? _zoneTimer;

  @override
  TimelineState build() {
    _zones = ref.watch(timezoneServiceProvider);
    _clock = ref.watch(clockProvider);
    ref.onDispose(() {
      _stopLiveTicker();
      _stopTimelapseTicker();
      _zoneTimer?.cancel();
      _scene = null;
    });

    final initial = _compose(
      focus: initialFocus,
      instant: _nowToTheSecond(),
      isLive: true,
      isPlaying: false,
      cameraReady: false,
    );
    _scheduleLiveTick();
    return initial;
  }

  // ---------------------------------------------------------------- commands

  /// Camera centre moved (called by the map view, throttled).
  void updateFocus(GeoPoint focus) {
    final current = state;
    // Ignore intra-city pan/zoom movements (< ~2.2 km): neither timezone nor
    // sun angle (quantised to 0.1° ≈ 11 km) changes, avoiding wasted Riverpod
    // notifications and Flutter Web overlay repaints while moving among buildings.
    if (current.focus == focus ||
        current.focus.angularDistanceTo(focus) < 0.02) {
      return;
    }
    _emit(
      _compose(
        focus: focus,
        instant: current.instantUtc,
        isLive: current.isLive,
        isPlaying: current.isPlaying,
        cameraReady: current.cameraReady,
        previous: current,
      ),
    );
  }

  /// Slider: jump to [second] of the current local day. Leaves LIVE & pauses
  /// timelapse.
  void scrubToSecond(int second) {
    final current = state;
    _stopLiveTicker();
    _stopTimelapseTicker();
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
    if (!current.isLive &&
        !current.isPlaying &&
        instant == current.instantUtc) {
      return;
    }
    _emit(
      _compose(
        focus: current.focus,
        instant: instant,
        isLive: false,
        isPlaying: false,
        cameraReady: current.cameraReady,
        previous: current,
      ),
    );
  }

  /// Date picker: same local time of day on [date]. Leaves LIVE & pauses
  /// timelapse.
  void selectDate(DateTime date) {
    final current = state;
    _stopLiveTicker();
    _stopTimelapseTicker();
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
        isPlaying: false,
        cameraReady: current.cameraReady,
        previous: current,
      ),
    );
  }

  /// LIVE: follow real time, ticking on every wall-clock second.
  void setLive(bool live) {
    final current = state;
    if (live == current.isLive && (!live || !current.isPlaying)) return;
    if (live) {
      _stopTimelapseTicker();
      _emit(
        _compose(
          focus: current.focus,
          instant: _nowToTheSecond(),
          isLive: true,
          isPlaying: false,
          cameraReady: current.cameraReady,
          previous: current,
        ),
      );
      _scheduleLiveTick();
    } else {
      _stopLiveTicker();
      _emit(current.copyWith(isLive: false));
    }
  }

  void toggleLive() => setLive(!state.isLive);

  /// Timelapse Play / Pause: smoothly animates across the 24-hour day/night
  /// cycle on the currently selected date.
  void setPlaying(bool playing) {
    final current = state;
    if (playing == current.isPlaying) return;
    if (playing) {
      _stopLiveTicker();
      _emit(current.copyWith(isLive: false, isPlaying: true));
      _startTimelapseTicker();
    } else {
      _stopTimelapseTicker();
      _emit(current.copyWith(isPlaying: false));
    }
  }

  void togglePlayback() => setPlaying(!state.isPlaying);

  /// Cinematic flight to [target]; HUD follows via throttled camera events.
  Future<void> flyTo(
    GeoPoint target, {
    double zoom = 15.2,
    double pitch = 56,
    double bearing = 0,
  }) async {
    await _scene?.flyTo(target, zoom: zoom, pitch: pitch, bearing: bearing);
  }

  /// Eased zoom in (positive) or out by [delta] levels.
  void zoomBy(double delta) => _scene?.zoomBy(delta);

  /// The user's live position for the puck; null hides it.
  void updateUserLocation(UserLocation? location) =>
      _scene?.setUserLocation(location);

  /// Follow Mode as the attached scene reports it (null before attach).
  /// Manual map drags turn it off; the My Location button watches this.
  ValueListenable<bool>? get followingUser => _scene?.followingUser;

  /// Follow Mode: the camera tracks the user (and their heading).
  void followUser(bool follow, {bool withHeading = false}) =>
      _scene?.setFollowUser(follow, withHeading: withHeading);

  /// Back on the user, Follow Mode on.
  Future<void> recenter() => _scene?.recenter() ?? Future<void>.value();

  /// Press-and-hold zoom at [levelsPerSecond]; 0 lets go (it glides out).
  void zoomVelocity(double levelsPerSecond) =>
      _scene?.zoomVelocity(levelsPerSecond);

  /// Globe button: back out to the whole Earth.
  void returnToGlobe() => _scene?.returnToGlobe();

  /// The map finished configuring its style and can receive scene updates.
  void attachScene(MapScenePort scene) {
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

  void detachScene(MapScenePort scene) {
    if (identical(_scene, scene)) _scene = null;
  }

  // ---------------------------------------------------------------- internals

  void _emit(TimelineState next) {
    final previous = state;
    state = next;
    final scene = _scene;
    if (scene == null) return;
    if (next.lighting != previous.lighting) scene.applyLighting(next.lighting);
    if (next.subsolar != previous.subsolar) {
      scene.applyNightOverlay(next.subsolar);
    }
  }

  TimelineState _compose({
    required GeoPoint focus,
    required DateTime instant,
    required bool isLive,
    required bool isPlaying,
    required bool cameraReady,
    TimelineState? previous,
  }) {
    final zone = _settledZone(
      _zones.resolve(focus.latitude, focus.longitude),
      previous?.zone,
    );
    final local = zone.localTime(instant);
    final sun = SunCalculator.position(
      latitude: focus.latitude,
      longitude: focus.longitude,
      dateTime: instant,
    );
    final lighting = SceneLighting.fromSun(sun);
    final subsolar = SunCalculator.subsolarPoint(instant).quantized();

    return TimelineState(
      focus: focus,
      zone: zone,
      instantUtc: instant,
      localTime: local,
      isLive: isLive,
      isPlaying: isPlaying,
      sun: sun,
      day: _solarDay(focus, zone, local, previous?.day),
      lighting: lighting == previous?.lighting ? previous!.lighting : lighting,
      subsolar: subsolar == previous?.subsolar ? previous!.subsolar : subsolar,
      cameraReady: cameraReady,
      sceneError: previous?.sceneError,
    );
  }

  /// [resolved] once it has held for [_zoneHold], [previous] until then.
  TimeZoneInfo _settledZone(TimeZoneInfo resolved, TimeZoneInfo? previous) {
    if (previous == null || resolved.id == previous.id) {
      _pendingZone = null;
      _zoneTimer?.cancel();
      _zoneTimer = null;
      return resolved;
    }
    if (_pendingZone == resolved.id) {
      // Still waiting, or the hold has passed (timer fired and cleared).
      return _zoneTimer == null ? resolved : previous;
    }
    _pendingZone = resolved.id;
    _zoneTimer?.cancel();
    _zoneTimer = Timer(_zoneHold, _recomposeZone);
    return previous;
  }

  void _recomposeZone() {
    _zoneTimer = null;
    final current = state;
    _emit(
      _compose(
        focus: current.focus,
        instant: current.instantUtc,
        isLive: current.isLive,
        isPlaying: current.isPlaying,
        cameraReady: current.cameraReady,
        previous: current,
      ),
    );
  }

  /// Reuses [previous] unless the local date, zone or place (> ~38 km) changed.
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
        previous.anchor.angularDistanceTo(focus) < 0.35) {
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

  void _scheduleLiveTick() {
    _liveTicker?.cancel();
    final now = _clock();
    final untilNextSecond = Duration(
      microseconds:
          Duration.microsecondsPerSecond -
          now.millisecond * Duration.microsecondsPerMillisecond -
          now.microsecond +
          3000,
    );
    _liveTicker = Timer(untilNextSecond, _onLiveTick);
  }

  void _onLiveTick() {
    if (!ref.mounted) return;
    final current = state;
    if (!current.isLive) return;
    _emit(
      _compose(
        focus: current.focus,
        instant: _nowToTheSecond(),
        isLive: true,
        isPlaying: false,
        cameraReady: current.cameraReady,
        previous: current,
      ),
    );
    _scheduleLiveTick();
  }

  void _stopLiveTicker() {
    _liveTicker?.cancel();
    _liveTicker = null;
  }

  void _startTimelapseTicker() {
    _stopTimelapseTicker();
    _timelapseTicker = Timer.periodic(_timelapseInterval, (_) {
      if (!ref.mounted) return;
      final current = state;
      if (!current.isPlaying) {
        _stopTimelapseTicker();
        return;
      }
      final nextSecond =
          (current.secondOfDay + _timelapseStepSeconds) %
          Duration.secondsPerDay;
      final local = current.localTime;
      final instant = tz.TZDateTime(
        current.zone.location,
        local.year,
        local.month,
        local.day,
        0,
        0,
        nextSecond,
      ).toUtc();
      _emit(
        _compose(
          focus: current.focus,
          instant: instant,
          isLive: false,
          isPlaying: true,
          cameraReady: current.cameraReady,
          previous: current,
        ),
      );
    });
  }

  void _stopTimelapseTicker() {
    _timelapseTicker?.cancel();
    _timelapseTicker = null;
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
