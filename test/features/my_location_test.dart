import 'dart:async';

import 'package:aurora_globe/core/geo/geo_point.dart';
import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:aurora_globe/features/map/gps/location_service.dart';
import 'package:aurora_globe/features/map/gps/my_location_button.dart';
import 'package:aurora_globe/features/map/gps/user_location.dart';
import 'package:aurora_globe/features/map/lighting/scene_lighting.dart';
import 'package:aurora_globe/features/map/map_scene_port.dart';
import 'package:aurora_globe/features/timeline/timeline_controller.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// A map that follows like the real one: setFollowUser/recenter turn Follow
/// Mode on, [pan] turns it off, a null location hides the puck.
class _Scene implements MapScenePort {
  final following = ValueNotifier<bool>(false);
  UserLocation? puck;
  int recenters = 0;
  final flights = <GeoPoint>[];

  void pan() => following.value = false;

  @override
  void setUserLocation(UserLocation? location) {
    puck = location;
    if (location == null) following.value = false;
  }

  @override
  void setFollowUser(bool follow, {bool withHeading = false}) =>
      following.value = follow && puck != null;

  @override
  Future<void> recenter() async {
    recenters++;
    if (puck != null) following.value = true;
  }

  @override
  ValueListenable<bool> get followingUser => following;

  @override
  Future<void> flyTo(
    GeoPoint target, {
    double zoom = 15.2,
    double pitch = 56,
    double bearing = 0,
  }) async => flights.add(target);

  @override
  void applyLighting(SceneLighting lighting) {}
  @override
  void applyNightOverlay(SubsolarPoint subsolar) {}
  @override
  void zoomBy(double delta) {}
  @override
  void zoomVelocity(double levelsPerSecond) {}
  @override
  Future<void> returnToGlobe() async {}
}

class _Source implements LocationSource {
  final stream = StreamController<UserLocation>.broadcast();
  int listeners = 0;
  Object? fail;
  Completer<void>? gate;

  @override
  Future<UserLocation> current() async {
    if (gate != null) await gate!.future;
    if (fail != null) throw fail!;
    return const UserLocation(position: GeoPoint(51.53, 4.46), accuracy: 8);
  }

  @override
  Stream<UserLocation> positions() {
    listeners++;
    return stream.stream;
  }

  @override
  Stream<double>? headings() => null;
}

void main() {
  setUpAll(TimezoneService.initialize);

  late ProviderContainer c;
  late _Scene scene;
  late _Source source;
  LocationService gps() => c.read(locationServiceProvider.notifier);
  MyLocationMode mode() => gps().mode;

  setUp(() {
    source = _Source();
    c = ProviderContainer(
      overrides: [locationSourceProvider.overrideWithValue(source)],
    );
    scene = _Scene();
    c.read(timelineControllerProvider.notifier).attachScene(scene);
  });
  tearDown(() => c.dispose());

  test(
    'off -> tap -> centered: puck shown, follow on, flight to user',
    () async {
      expect(mode(), MyLocationMode.off);
      await gps().tap();
      expect(mode(), MyLocationMode.centered);
      expect(scene.puck?.position, const GeoPoint(51.53, 4.46));
      expect(scene.following.value, isTrue);
      expect(scene.flights, [const GeoPoint(51.53, 4.46)]);
      expect(source.stream.hasListener, isTrue);
    },
  );

  test(
    'centered -> tap -> off: stream stopped, puck and follow gone',
    () async {
      await gps().tap();
      await gps().tap();
      expect(mode(), MyLocationMode.off);
      expect(scene.puck, isNull);
      expect(scene.following.value, isFalse);
      expect(source.stream.hasListener, isFalse);
      expect(c.read(locationServiceProvider).location, isNull);
    },
  );

  test(
    'a fix arriving after turning off does not bring the puck back',
    () async {
      await gps().tap();
      await gps().tap();
      source.stream.add(
        const UserLocation(position: GeoPoint(51.6, 4.5), accuracy: 5),
      );
      await Future<void>.delayed(Duration.zero);
      expect(scene.puck, isNull);
    },
  );

  test('off again -> tap restarts it', () async {
    await gps().tap();
    await gps().tap();
    await gps().tap();
    expect(mode(), MyLocationMode.centered);
    expect(scene.puck, isNotNull);
    expect(source.listeners, 2);
  });

  test('panned away -> tap re-centres and stays on', () async {
    await gps().tap();
    scene.pan();
    expect(mode(), MyLocationMode.away);
    await gps().tap();
    expect(scene.recenters, 1);
    expect(mode(), MyLocationMode.centered);
    expect(scene.puck, isNotNull);
    expect(source.stream.hasListener, isTrue);
    await gps().tap();
    expect(mode(), MyLocationMode.off);
  });

  test('taps while locating are ignored', () async {
    source.gate = Completer<void>();
    final first = gps().tap();
    expect(mode(), MyLocationMode.locating);
    await gps().tap();
    expect(mode(), MyLocationMode.locating);
    source.gate!.complete();
    await first;
    expect(mode(), MyLocationMode.centered);
    expect(source.listeners, 1);
  });

  test('a denied permission stays off and reports the error', () async {
    source.fail = const LocationError('denied');
    await gps().tap();
    expect(mode(), MyLocationMode.off);
    expect(c.read(locationServiceProvider).error, 'denied');
    expect(scene.puck, isNull);
  });

  test('live fixes move the puck while on', () async {
    await gps().tap();
    source.stream.add(
      const UserLocation(position: GeoPoint(51.6, 4.5), accuracy: 5),
    );
    await Future<void>.delayed(Duration.zero);
    expect(scene.puck?.position, const GeoPoint(51.6, 4.5));
  });

  testWidgets('MyLocationButton keeps locateFixed icon while locating', (
    tester,
  ) async {
    source.gate = Completer<void>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(
          home: Scaffold(body: Center(child: MyLocationButton(embedded: true))),
        ),
      ),
    );
    expect(find.byIcon(LucideIcons.locateFixed), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.tap(find.byType(MyLocationButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(mode(), MyLocationMode.locating);
    // Icon stays locateFixed (pulsing emerald), never replaced by a spinner.
    expect(find.byIcon(LucideIcons.locateFixed), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    source.gate!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(mode(), MyLocationMode.centered);
    expect(find.byIcon(LucideIcons.locateFixed), findsOneWidget);
  });
}
