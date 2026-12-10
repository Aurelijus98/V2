import 'package:aurora_globe/core/geo/geo_point.dart';
import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:aurora_globe/core/ui/layout.dart';
import 'package:aurora_globe/features/home/aurora_home_screen.dart';
import 'package:aurora_globe/features/map/gps/user_location.dart';
import 'package:aurora_globe/features/map/lighting/scene_lighting.dart';
import 'package:aurora_globe/features/map/map_scene_port.dart';
import 'package:aurora_globe/features/places/my_places.dart';
import 'package:aurora_globe/features/timeline/timeline_controller.dart';
import 'package:aurora_globe/main.dart';
import 'package:flutter/foundation.dart' show ValueListenable, debugPrint;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopScene implements MapScenePort {
  @override
  void applyLighting(SceneLighting lighting) {}
  @override
  void applyNightOverlay(SubsolarPoint subsolar) {}
  @override
  Future<void> flyTo(
    GeoPoint target, {
    double zoom = 15.2,
    double pitch = 56,
    double bearing = 0,
  }) async {}
  @override
  void zoomBy(double delta) {}
  @override
  void zoomVelocity(double levelsPerSecond) {}
  @override
  void setUserLocation(UserLocation? location) {}
  @override
  void setFollowUser(bool follow, {bool withHeading = false}) {}
  @override
  Future<void> recenter() async {}
  @override
  ValueListenable<bool> get followingUser => ValueNotifier<bool>(false);
  @override
  Future<void> returnToGlobe() async {}
}

/// What the map layer sees while the sidebar animates: every layout pass of
/// the map is a MapLibre resize on the web.
void main() {
  setUpAll(TimezoneService.initialize);
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    MyPlaces.resetForTest();
    SidebarPin.resetForTest();
  });

  testWidgets('sidebar animation: map layouts and widget swaps per frame', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    var mapLayouts = 0;
    final mapWidths = <double>{};
    final container = ProviderContainer(
      overrides: [
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 7, 13)),
        auroraMapLayerProvider.overrideWithValue(
          (_) => LayoutBuilder(
            builder: (context, c) {
              mapLayouts++;
              mapWidths.add(c.maxWidth);
              return const ColoredBox(color: Color(0xFF000000));
            },
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const AuroraGlobeApp(),
      ),
    );
    container
        .read(timelineControllerProvider.notifier)
        .attachScene(_NoopScene());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2700));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(800, 400));
    addTearDown(mouse.removePointer);
    await tester.pump();

    // Runs [action], then 16 ms frames for 400 ms; reports what happened.
    Future<Map<String, Object>> run(
      String name,
      Future<void> Function() action,
    ) async {
      final layouts0 = mapLayouts;
      mapWidths.clear();
      final searchSeen = <bool>[];
      final widths = <double>[];
      // The state before the action counts too (a swap happens on the
      // first frame).
      searchSeen.add(find.text('Search places...').evaluate().isNotEmpty);
      final before = find.byKey(const Key('app-sidebar'));
      if (before.evaluate().isNotEmpty) {
        widths.add(tester.getSize(before).width);
      }
      await action();
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        searchSeen.add(find.text('Search places...').evaluate().isNotEmpty);
        final bar = find.byKey(const Key('app-sidebar'));
        if (bar.evaluate().isNotEmpty) widths.add(tester.getSize(bar).width);
      }
      var swaps = 0;
      for (var i = 1; i < searchSeen.length; i++) {
        if (searchSeen[i] != searchSeen[i - 1]) swaps++;
      }
      final r = <String, Object>{
        'map layouts during 25 frames': mapLayouts - layouts0,
        'distinct map widths': mapWidths.length,
        'sidebar width steps': widths.map((w) => w.round()).toSet().length,
        'widths': widths.map((w) => w.round()).toSet().toList(),
        'search field appears/disappears (swaps)': swaps,
      };
      debugPrint('SMOOTH $name: $r');
      return r;
    }

    final hover = await run('hover-open', () async {
      await mouse.moveTo(const Offset(30, 300));
    });
    await tester.pump(const Duration(seconds: 1));
    final pin = await run('pin', () async {
      await tester.tapAt(const Offset(251, 31));
    });
    await mouse.moveTo(const Offset(900, 400));
    await tester.pump(const Duration(seconds: 1));
    final unpin = await run('unpin', () async {
      await mouse.moveTo(const Offset(100, 300));
      await tester.pump();
      await tester.tapAt(const Offset(251, 31));
    });

    // Sliding out over the map never resizes it.
    expect(hover['map layouts during 25 frames'], 0);
    expect(hover['search field appears/disappears (swaps)'], 0);
    // A pin changes the map once (not on every frame).
    expect(pin['map layouts during 25 frames'], lessThanOrEqualTo(2));
    expect(pin['distinct map widths'], lessThanOrEqualTo(2));
    expect(unpin['map layouts during 25 frames'], lessThanOrEqualTo(2));
    expect(unpin['distinct map widths'], lessThanOrEqualTo(2));
    expect(tester.takeException(), isNull);
  });
}
