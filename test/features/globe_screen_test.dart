import 'package:aurora_globe/core/ui/glass_controls.dart';
import 'package:aurora_globe/core/geo/geo_point.dart';
import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:aurora_globe/features/home/aurora_home_screen.dart';
import 'package:aurora_globe/features/map/gps/user_location.dart';
import 'package:aurora_globe/features/map/lighting/scene_lighting.dart';
import 'package:aurora_globe/features/map/map_scene_port.dart';
import 'package:aurora_globe/features/splash/veromaps_minimal_splash.dart';
import 'package:aurora_globe/features/timeline/timeline_controller.dart';
import 'package:aurora_globe/main.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

void main() {
  setUpAll(TimezoneService.initialize);

  testWidgets(
    'mobile screen: blur only in the glass controls, centered globe, single imagery toggle, attribution',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      tester.view.viewPadding = const FakeViewPadding(top: 63, bottom: 42);
      tester.view.padding = const FakeViewPadding(top: 63, bottom: 42);
      addTearDown(tester.view.reset);

      ValueListenable<EdgeInsets>? insets;
      final container = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(
            () => DateTime.utc(2026, 12, 7, 13, 20),
          ),
          auroraMapLayerProvider.overrideWithValue((ornamentInsets) {
            insets = ornamentInsets;
            return const ColoredBox(color: Color(0xFF000000));
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const AuroraGlobeApp(),
        ),
      );
      expect(find.byType(VeroMapsMinimalSplash), findsOneWidget);
      expect(find.text('CARTOGRAPHY OF TRUTH'), findsOneWidget);

      container
          .read(timelineControllerProvider.notifier)
          .attachScene(_NoopScene());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 2700));
      await tester.pump();
      expect(find.byType(VeroMapsMinimalSplash), findsNothing);

      // Blur only inside the small glass map controls, never full-screen.
      expect(_blurOutsideGlass(), findsNothing);

      // No top bar: the tiny LIVE chip is the only time control by default.
      expect(find.text('LIVE'), findsOneWidget);

      // Symmetric centered insets keep the globe dead-center.
      expect(insets, isNotNull);
      expect(insets!.value.left, insets!.value.right);
      expect(insets!.value.top, insets!.value.bottom);
      expect(tester.takeException(), isNull);

      // One imagery button: Satellite by default, tap flips to the 3D Map,
      // tap again returns to the photo.
      expect(find.text('Satellite'), findsOneWidget);
      expect(find.text('3D Map'), findsNothing);
      await tester.tap(find.text('Satellite'));
      await tester.pump();
      expect(find.text('3D Map'), findsOneWidget);
      expect(find.text('Satellite'), findsNothing);
      await tester.tap(find.text('3D Map'));
      await tester.pump();
      expect(find.text('Satellite'), findsOneWidget);

      // Compact `i` attribution opens dialog cleanly.
      await tester.tap(find.byTooltip('Sources & licenses'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Map data & sources'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      container.read(timelineControllerProvider.notifier).setLive(false);
      await tester.pump();
    },
  );

  testWidgets(
    'desktop screen keeps globe dead-center horizontally and vertically',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      ValueListenable<EdgeInsets>? insets;
      final container = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 7, 10)),
          auroraMapLayerProvider.overrideWithValue((ornamentInsets) {
            insets = ornamentInsets;
            return const SizedBox.expand();
          }),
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

      expect(_blurOutsideGlass(), findsNothing);
      expect(insets!.value.left, 0);
      expect(insets!.value.right, 0);
      expect(insets!.value.top, insets!.value.bottom);
      expect(tester.takeException(), isNull);

      container.read(timelineControllerProvider.notifier).setLive(false);
      await tester.pump();
    },
  );
}

Finder _blurOutsideGlass() =>
    find
        .byWidgetPredicate(
          (widget) => widget is BackdropFilter,
          description: 'BackdropFilter outside GlassSurface',
        )
        .evaluate()
        .where((e) {
          var glass = false;
          e.visitAncestorElements((a) {
            glass = a.widget is GlassSurface;
            return !glass;
          });
          return !glass;
        })
        .isEmpty
    ? find.byKey(const ValueKey('none'))
    : find.byType(BackdropFilter);
