import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/async/latest_only_runner.dart';
import '../../../core/geo/geo_point.dart';
import '../../home/aurora_strings.dart';
import '../../search/search_pin.dart';
import '../../timeline/timeline_controller.dart';
import 'user_location.dart';

/// What the My Location button shows and what its next tap does.
enum MyLocationMode {
  /// No GPS: grey button, no puck. A tap starts it.
  off,

  /// Permission prompt or first fix in flight. Taps are ignored.
  locating,

  /// GPS on and the map follows the user: green. A tap turns GPS off.
  centered,

  /// GPS on but the user panned away: green outline. A tap re-centres
  /// (GPS stays on).
  away,
}

/// UI state of the My Location button.
class LocationState {
  const LocationState({
    this.locating = false,
    this.active = false,
    this.error,
    this.location,
  });

  /// A permission prompt or the first high-accuracy fix is in flight.
  final bool locating;

  /// GPS is on: the position stream runs and the puck is shown.
  final bool active;

  /// One-shot error message (shown as a SnackBar, then cleared).
  final String? error;

  /// The latest GPS fix (the puck).
  final UserLocation? location;

  /// The button mode, given whether the map currently follows the user.
  MyLocationMode mode({required bool following}) {
    if (locating) return MyLocationMode.locating;
    if (!active) return MyLocationMode.off;
    return following ? MyLocationMode.centered : MyLocationMode.away;
  }

  LocationState copyWith({
    bool? locating,
    bool? active,
    String? error,
    bool clearError = false,
    UserLocation? location,
  }) => LocationState(
    locating: locating ?? this.locating,
    active: active ?? this.active,
    error: clearError ? null : (error ?? this.error),
    location: location ?? this.location,
  );
}

/// Where fixes come from; tests replace it with a fake.
abstract interface class LocationSource {
  /// Throws [LocationError] when services are off or permission is denied.
  Future<UserLocation> current();

  /// Live fixes after the first one.
  Stream<UserLocation> positions();

  /// Device heading in degrees (native only); null when there is none.
  Stream<double>? headings();
}

/// Geolocator positions and flutter_compass heading.
class DeviceLocationSource implements LocationSource {
  const DeviceLocationSource();

  static const Duration _highAccuracyTimeout = Duration(seconds: 7);
  static const Duration _fallbackTimeout = Duration(seconds: 7);

  @override
  Future<UserLocation> current() async {
    if (kIsWeb) return _currentWeb();

    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationError(AuroraStrings.locationServicesOff);
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw const LocationError(AuroraStrings.locationDenied);
    }
    Position pos;
    try {
      pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.best,
        ),
      ).timeout(_highAccuracyTimeout);
    } catch (_) {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) {
        pos = last;
      } else {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
          ),
        ).timeout(_fallbackTimeout);
      }
    }
    return UserLocation(
      position: GeoPoint(pos.latitude, pos.longitude),
      accuracy: pos.accuracy,
    );
  }

  /// On Web, avoid calling `requestPermission()` separately (geolocator_web
  /// performs an extra untimed `getCurrentPosition()` and discards the result,
  /// misreporting timeouts/unavailable fixes as `deniedForever`). Request the
  /// position directly in one pass with strict Dart timeouts and automatic
  /// low-accuracy fallback for desktop PCs without GPS hardware.
  Future<UserLocation> _currentWeb() async {
    try {
      final permission = await Geolocator.checkPermission().timeout(
        const Duration(seconds: 2),
      );
      if (permission == LocationPermission.deniedForever) {
        throw const LocationError(AuroraStrings.locationDenied);
      }
    } on LocationError {
      rethrow;
    } catch (_) {
      // Permissions API unavailable in some browsers; fall through to fix call.
    }

    Future<Position> request({
      required LocationAccuracy accuracy,
      required Duration maximumAge,
      required Duration timeout,
    }) => Geolocator.getCurrentPosition(
      locationSettings: WebSettings(accuracy: accuracy, maximumAge: maximumAge),
    ).timeout(timeout);

    Position pos;
    try {
      pos = await request(
        accuracy: LocationAccuracy.high,
        maximumAge: const Duration(seconds: 30),
        timeout: _highAccuracyTimeout,
      );
    } on PermissionDeniedException {
      throw const LocationError(AuroraStrings.locationDenied);
    } on LocationServiceDisabledException {
      throw const LocationError(AuroraStrings.locationServicesOff);
    } catch (_) {
      try {
        pos = await request(
          accuracy: LocationAccuracy.low,
          maximumAge: const Duration(minutes: 2),
          timeout: _fallbackTimeout,
        );
      } on PermissionDeniedException {
        throw const LocationError(AuroraStrings.locationDenied);
      } on LocationServiceDisabledException {
        throw const LocationError(AuroraStrings.locationServicesOff);
      }
    }
    return UserLocation(
      position: GeoPoint(pos.latitude, pos.longitude),
      accuracy: pos.accuracy,
    );
  }

  @override
  Stream<UserLocation> positions() =>
      Geolocator.getPositionStream(
        locationSettings: kIsWeb
            ? WebSettings(
                accuracy: LocationAccuracy.high,
                distanceFilter: 5,
                maximumAge: const Duration(seconds: 10),
              )
            : const LocationSettings(
                accuracy: LocationAccuracy.best,
                distanceFilter: 5,
              ),
      ).map(
        (pos) => UserLocation(
          position: GeoPoint(pos.latitude, pos.longitude),
          accuracy: pos.accuracy,
        ),
      );

  // The compass has no web implementation; the web puck simply has no cone.
  @override
  Stream<double>? headings() {
    if (kIsWeb) return null;
    final events = FlutterCompass.events;
    if (events == null) return null;
    return events.map((e) => e.heading ?? -1).where((h) => h >= 0);
  }
}

final locationSourceProvider = Provider<LocationSource>(
  (_) => const DeviceLocationSource(),
);

final locationServiceProvider =
    NotifierProvider<LocationService, LocationState>(LocationService.new);

/// Precise device location for the My Location button, one state machine:
/// off -> (tap) locating -> centered; centered -> (tap) off;
/// centered -> (user pans) away; away -> (tap) centered.
/// Feeds the puck / Follow Mode pipeline through [TimelineController].
class LocationService extends Notifier<LocationState> {
  StreamSubscription<UserLocation>? _positions;
  StreamSubscription<double>? _compass;
  Throttler<double>? _headingThrottle;
  double? _heading;

  @override
  LocationState build() {
    ref.onDispose(_stopStreams);
    return const LocationState();
  }

  bool get _following =>
      ref.read(timelineControllerProvider.notifier).followingUser?.value ??
      false;

  /// The current button mode.
  MyLocationMode get mode => state.mode(following: _following);

  /// My Location tap: start, re-centre, or turn GPS off (see [MyLocationMode]).
  Future<void> tap() async {
    switch (mode) {
      case MyLocationMode.locating:
        return;
      case MyLocationMode.off:
        return _start();
      case MyLocationMode.away:
        return ref.read(timelineControllerProvider.notifier).recenter();
      case MyLocationMode.centered:
        return stop();
    }
  }

  /// GPS off: stream and compass stopped, puck and follow gone.
  void stop() {
    _stopStreams();
    _heading = null;
    state = LocationState(error: state.error);
    ref.read(timelineControllerProvider.notifier)
      ..followUser(false)
      ..updateUserLocation(null);
  }

  Future<void> _start() async {
    final timeline = ref.read(timelineControllerProvider.notifier);
    state = state.copyWith(locating: true, clearError: true);
    try {
      final fix = await ref.read(locationSourceProvider).current();
      final location = UserLocation(
        position: fix.position,
        accuracy: fix.accuracy,
        heading: _heading,
      );
      state = state.copyWith(locating: false, active: true, location: location);
      SearchPin.clear();
      timeline
        ..updateUserLocation(location)
        ..followUser(true, withHeading: !kIsWeb);
      _startStreams();
      await timeline.flyTo(location.position, zoom: 16, pitch: 56);
    } on LocationError catch (e) {
      state = state.copyWith(locating: false, error: e.message);
    } catch (_) {
      state = state.copyWith(
        locating: false,
        error: AuroraStrings.locationFailed,
      );
    }
  }

  /// Clears the one-shot error after the UI has shown it.
  void clearError() => state = state.copyWith(clearError: true);

  void _stopStreams() {
    _positions?.cancel();
    _positions = null;
    _compass?.cancel();
    _compass = null;
    _headingThrottle?.dispose();
    _headingThrottle = null;
  }

  void _startStreams() {
    final timeline = ref.read(timelineControllerProvider.notifier);
    final source = ref.read(locationSourceProvider);
    _stopStreams();
    _positions = source.positions().listen((fix) {
      if (!state.active) return;
      final location = UserLocation(
        position: fix.position,
        accuracy: fix.accuracy,
        heading: _heading,
      );
      state = state.copyWith(location: location);
      timeline.updateUserLocation(location);
    }, onError: (Object _) {});

    final headings = source.headings();
    if (headings == null) return;
    _headingThrottle = Throttler<double>(const Duration(milliseconds: 100), (
      heading,
    ) {
      _heading = heading;
      final current = state.location;
      if (current == null || !state.active) return;
      timeline.updateUserLocation(
        UserLocation(
          position: current.position,
          accuracy: current.accuracy,
          heading: heading,
        ),
      );
    });
    _compass = headings.listen((h) => _headingThrottle?.call(h));
  }
}

/// A location failure with a message for the user.
class LocationError implements Exception {
  const LocationError(this.message);
  final String message;
}
