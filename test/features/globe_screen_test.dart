import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:aurora_globe/features/globe/globe_controller.dart';
import 'package:aurora_globe/features/globe/globe_destinations.dart';
import 'package:aurora_globe/features/globe/globe_screen.dart';
import 'package:aurora_globe/features/globe/lighting/scene_lighting.dart';
import 'package:aurora_globe/features/globe/map/globe_scene_port.dart';
import 'package:aurora_globe/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _NoopScene implements GlobeScenePort {
  @override
  void applyLighting(SceneLighting lighting) {}

  @override
  void applyNightOverlay(SubsolarPoint subsolar) {}

  @override
  Future<void> flyTo(GlobeDestination destination) async {}

  @override
  void zoomBy(double delta) {}
}

void main() {
  setUpAll(TimezoneService.initialize);

  testWidgets('full screen: veil, HUD, stage-2 slots and map insets', (
    tester,
  ) async {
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
        globeMapLayerProvider.overrideWithValue((ornamentInsets) {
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
    expect(find.text('Ruošiamas gaublys…'), findsOneWidget);

    container.read(globeControllerProvider.notifier).attachScene(_NoopScene());
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Europe/Vilnius'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // HUD insets were measured and published for ornaments and the side rail;
    // the compact HUD leaves most of the screen to the globe.
    expect(insets, isNotNull);
    expect(insets!.value.top, inInclusiveRange(24 + 30, 24 + 90));
    expect(insets!.value.bottom, inInclusiveRange(16 + 60, 16 + 160));

    // Details show the light phase.
    await tester.tap(find.byTooltip('Daugiau informacijos'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Auksinė valanda'), findsOneWidget);

    // The eye hides every overlay; the remaining button brings them back.
    await tester.tap(find.byTooltip('Slėpti valdiklius'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);

    container.read(globeControllerProvider.notifier).setLive(false);
    await tester.pump();
  });

  testWidgets('stage-2 side rail sits between HUD panels', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 7, 10)),
        globeMapLayerProvider.overrideWithValue((_) => const SizedBox.expand()),
      ],
    );
    addTearDown(container.dispose);

    const railKey = Key('rail');
    const dockKey = Key('dock');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: GlobeScreen(
            sideRail: SizedBox(key: railKey, width: 48, height: 120),
            bottomDock: SizedBox(key: dockKey, height: 56),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final rail = tester.getRect(find.byKey(railKey));
    final dock = tester.getRect(find.byKey(dockKey));
    final screen = tester.getRect(find.byType(GlobeScreen));
    expect(rail.right, closeTo(screen.right - 16, 0.5));
    expect(dock.bottom, lessThanOrEqualTo(screen.bottom - 12));
    expect(rail.bottom, lessThan(dock.top));
    expect(tester.takeException(), isNull);

    container.read(globeControllerProvider.notifier).setLive(false);
    await tester.pump();
  });
}
