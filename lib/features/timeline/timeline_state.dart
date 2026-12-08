import 'package:flutter/foundation.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../core/geo/geo_point.dart';
import '../../core/sun_calculator.dart';
import '../../core/timezone_service.dart';
import '../map/lighting/scene_lighting.dart';

/// Solar facts of one local calendar day at one place: event times, their
/// positions on the 24 h slider and a sampled elevation curve used to paint
/// the slider gradient.
@immutable
class SolarDay {
  const SolarDay({
    required this.date,
    required this.anchor,
    required this.zoneId,
    required this.times,
    required this.elevationProfile,
    required this.sunriseSecond,
    required this.solarNoonSecond,
    required this.sunsetSecond,
    required this.goldenMorningEndSecond,
    required this.goldenEveningStartSecond,
  });

  /// Local calendar date (time-of-day fields are zero).
  final DateTime date;

  /// Point the day was computed for.
  final GeoPoint anchor;

  final String zoneId;
  final SunTimes times;

  /// Apparent sun elevation sampled every [profileStepSeconds] of local
  /// wall-clock time, from 00:00 to 24:00 inclusive.
  final List<double> elevationProfile;

  /// Local second-of-day (0…86399) of events that fall on [date], else null.
  final int? sunriseSecond;
  final int? solarNoonSecond;
  final int? sunsetSecond;
  final int? goldenMorningEndSecond;
  final int? goldenEveningStartSecond;

  static const int profileStepSeconds = 15 * 60;
  static const int profileSamples =
      Duration.secondsPerDay ~/ profileStepSeconds + 1;

  /// Seconds at which the slider gives haptic feedback.
  List<int> get hapticSeconds => <int>[
    ?sunriseSecond,
    ?solarNoonSecond,
    ?sunsetSecond,
  ];
}

/// Single source of truth for the simulated instant, LIVE clock, Timelapse
/// playback, camera focus, and sun lighting.
///
/// UI widgets watch narrow slices via `.select(...)`:
///  * The clock text watches `localTime`.
///  * Feed cards watch ONLY `minuteEpoch` so clocks rebuild once per minute.
///  * The map never watches Riverpod state; lighting updates are pushed
///    imperatively through `MapScenePort`.
@immutable
class TimelineState {
  const TimelineState({
    required this.focus,
    required this.zone,
    required this.instantUtc,
    required this.localTime,
    required this.isLive,
    required this.isPlaying,
    required this.sun,
    required this.day,
    required this.lighting,
    required this.subsolar,
    required this.cameraReady,
    this.sceneError,
  });

  /// Coordinate under the screen centre.
  final GeoPoint focus;

  /// Time zone at [focus].
  final TimeZoneInfo zone;

  /// Simulated moment (UTC).
  final DateTime instantUtc;

  /// [instantUtc] in [zone].
  final tz.TZDateTime localTime;

  /// When true the clock follows real time, ticking every second.
  final bool isLive;

  /// When true the timelapse plays smoothly across the 24-hour solar cycle.
  final bool isPlaying;

  /// Sun seen from [focus] at [instantUtc].
  final SunPosition sun;

  /// Solar events of the local date at [focus].
  final SolarDay day;

  /// Map lighting derived from [sun].
  final SceneLighting lighting;

  /// Quantised subsolar point (drives the night overlay).
  final SubsolarPoint subsolar;

  /// True once the map is configured and receiving scene updates.
  final bool cameraReady;

  /// Style loading failure (shown on the loading veil).
  final String? sceneError;

  /// Local second of the day, 0…86399.
  int get secondOfDay =>
      localTime.hour * 3600 + localTime.minute * 60 + localTime.second;

  /// Minute-granularity epoch bucket: changes only when the minute changes,
  /// preventing CPU churn in feed cards while scrubbing or running timelapse.
  int get minuteEpoch => instantUtc.millisecondsSinceEpoch ~/ 60000;

  TimelineState copyWith({
    GeoPoint? focus,
    TimeZoneInfo? zone,
    DateTime? instantUtc,
    tz.TZDateTime? localTime,
    bool? isLive,
    bool? isPlaying,
    SunPosition? sun,
    SolarDay? day,
    SceneLighting? lighting,
    SubsolarPoint? subsolar,
    bool? cameraReady,
    String? sceneError,
    bool clearSceneError = false,
  }) {
    return TimelineState(
      focus: focus ?? this.focus,
      zone: zone ?? this.zone,
      instantUtc: instantUtc ?? this.instantUtc,
      localTime: localTime ?? this.localTime,
      isLive: isLive ?? this.isLive,
      isPlaying: isPlaying ?? this.isPlaying,
      sun: sun ?? this.sun,
      day: day ?? this.day,
      lighting: lighting ?? this.lighting,
      subsolar: subsolar ?? this.subsolar,
      cameraReady: cameraReady ?? this.cameraReady,
      sceneError: clearSceneError ? null : (sceneError ?? this.sceneError),
    );
  }
}
