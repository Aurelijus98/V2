import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:aurora_globe/features/feed/place.dart';
import 'package:aurora_globe/features/feed/widgets/feed_panel.dart';
import 'package:aurora_globe/features/feed/widgets/place_card.dart';
import 'package:aurora_globe/features/home/aurora_home_screen.dart';
import 'package:aurora_globe/features/map/lighting/scene_lighting.dart';
import 'package:aurora_globe/features/map/map_scene_port.dart';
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
  Future<void> flyTo(Place place) async {}

  @override
  void zoomBy(double delta) {}
}

void main() {
  setUpAll(TimezoneService.initialize);

  testWidgets('mobile screen: zero BackdropFilter, dark HUD, sheet, attribution', (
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
        placeThumbnailBuilderProvider.overrideWithValue(
          (_, _, fallback) => fallback,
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
    expect(find.text('Ruošiamas 3D gaublys…'), findsOneWidget);

    container
        .read(timelineControllerProvider.notifier)
        .attachScene(_NoopScene());
    await tester.pump(const Duration(seconds: 1));

    // Zero BackdropFilter mandate (0-lag over MapLibre Native).
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(MobileFeedSheet), findsOneWidget);
    expect(find.byType(DesktopFeedPanel), findsNothing);

    // Short timezone badge & city name in top HUD.
    expect(find.text('Vilnius'), findsWidgets);
    expect(find.text('EET +2'), findsWidgets);
    expect(insets, isNotNull);
    expect(tester.takeException(), isNull);

    // Details expand & show light phase.
    await tester.tap(find.byTooltip('Daugiau informacijos'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Auksinė valanda'), findsOneWidget);

    // Compact `i` attribution opens dialog cleanly.
    await tester.tap(find.byTooltip('Šaltiniai ir licencijos'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Žemėlapio duomenys ir šaltiniai'), findsOneWidget);
    await tester.tap(find.text('Uždaryti'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Hide & restore UI.
    await tester.tap(find.byTooltip('Slėpti valdiklius'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);

    container.read(timelineControllerProvider.notifier).setLive(false);
    await tester.pump();
  });

  testWidgets('desktop screen shows floating left feed panel', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    ValueListenable<EdgeInsets>? insets;
    final container = ProviderContainer(
      overrides: [
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 7, 10)),
        placeThumbnailBuilderProvider.overrideWithValue(
          (_, _, fallback) => fallback,
        ),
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
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.byType(DesktopFeedPanel), findsOneWidget);
    expect(find.byType(MobileFeedSheet), findsNothing);
    expect(find.text('Tokijas'), findsWidgets);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(insets!.value.left, 0);
    expect(insets!.value.right, 0);
    expect(tester.takeException(), isNull);

    container.read(timelineControllerProvider.notifier).setLive(false);
    await tester.pump();
  });
}
