import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/async/latest_only_runner.dart';
import '../../../core/geo/geo_point.dart';
import '../../home/aurora_strings.dart';
import '../../timeline/timeline_controller.dart';
import 'user_location.dart';

/// UI state of the My Location button.
class LocationState {
  const LocationState({this.locating = false, this.error, this.location});

  /// A permission prompt or the first high-accuracy fix is in flight.
  final bool locating;

  /// One-shot error message (shown as a SnackBar, then cleared).
  final String? error;

  /// The latest GPS fix (the puck).
  final UserLocation? location;

  LocationState copyWith({
    bool? locating,
    String? error,
    bool clearError = false,
    UserLocation? location,
  }) => LocationState(
    locating: locating ?? this.locating,
    error: clearError ? null : (error ?? this.error),
    location: location ?? this.location,
  );
}

final locationServiceProvider =
    NotifierProvider<LocationService, LocationState>(LocationService.new);

/// Precise device location for the My Location button: geolocator for the
/// position (best accuracy, then a live stream), flutter_compass for the
/// device heading on native. Feeds the existing puck / Follow Mode pipeline
/// through [TimelineController].
class LocationService extends Notifier<LocationState> {
  StreamSubscription<Position>? _positions;
  StreamSubscription<CompassEvent?>? _compass;
  Throttler<double>? _headingThrottle;
  double? _heading;

  @override
  LocationState build() {
    ref.onDispose(() {
      _positions?.cancel();
      _compass?.cancel();
      _headingThrottle?.dispose();
    });
    return const LocationState();
  }

  /// My Location tap: fly to the precise position and follow it (heading and
  /// all). Tapped while already following, it recenters on the puck instead.
  Future<void> locate() async {
    final timeline = ref.read(timelineControllerProvider.notifier);
    if ((timeline.followingUser?.value ?? false) && state.location != null) {
      await timeline.recenter();
      return;
    }
    state = state.copyWith(locating: true, clearError: true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const _LocationError(AuroraStrings.locationServicesOff);
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw const _LocationError(AuroraStrings.locationDenied);
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.best,
        ),
      );
      final location = UserLocation(
        position: GeoPoint(pos.latitude, pos.longitude),
        accuracy: pos.accuracy,
        heading: _heading,
      );
      state = state.copyWith(locating: false, location: location);
      timeline
        ..updateUserLocation(location)
        ..followUser(true, withHeading: !kIsWeb);
      await timeline.flyTo(location.position, zoom: 16, pitch: 56);
      _startStreams();
    } on _LocationError catch (e) {
      state = state.copyWith(locating: false, error: e.message);
    } catch (_) {
      state = state.copyWith(locating: false, error: AuroraStrings.locationFailed);
    }
  }

  /// Clears the one-shot error after the UI has shown it.
  void clearError() => state = state.copyWith(clearError: true);

  void _startStreams() {
    final timeline = ref.read(timelineControllerProvider.notifier);

    _positions?.cancel();
    _positions =
        Geolocator.getPositionStream(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.best,
            distanceFilter: 5,
          ),
        ).listen((pos) {
          final location = UserLocation(
            position: GeoPoint(pos.latitude, pos.longitude),
            accuracy: pos.accuracy,
            heading: _heading,
          );
          state = state.copyWith(location: location);
          timeline.updateUserLocation(location);
        }, onError: (Object _) {});

    // The compass has no web implementation; the web puck simply has no cone.
    if (kIsWeb) return;
    _headingThrottle?.dispose();
    _headingThrottle = Throttler<double>(const Duration(milliseconds: 100), (
      heading,
    ) {
      _heading = heading;
      final current = state.location;
      if (current == null) return;
      timeline.updateUserLocation(
        UserLocation(
          position: current.position,
          accuracy: current.accuracy,
          heading: heading,
        ),
      );
    });
    _compass?.cancel();
    _compass = FlutterCompass.events?.listen((event) {
      final heading = event.heading;
      if (heading == null || heading < 0) return;
      _headingThrottle!.call(heading);
    });
  }
}

class _LocationError implements Exception {
  const _LocationError(this.message);
  final String message;
}