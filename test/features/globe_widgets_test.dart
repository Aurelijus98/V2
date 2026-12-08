import 'package:aurora_globe/core/theme/app_theme.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:aurora_globe/features/timeline/timeline_controller.dart';
import 'package:aurora_globe/features/timeline/widgets/solar_time_slider.dart';
import 'package:aurora_globe/features/timeline/widgets/timeline_bar.dart';
import 'package:aurora_globe/features/timeline/widgets/top_hud_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(TimezoneService.initialize);

  final fixedNow = DateTime.utc(2026, 12, 7, 10, 15, 30);

  Future<ProviderContainer> pumpHud(
    WidgetTester tester, {
    Size physicalSize = const Size(1080, 2400),
    double devicePixelRatio = 2.75,
  }) async {
    tester.view.physicalSize = physicalSize;
    tester.view.devicePixelRatio = devicePixelRatio;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.oled(),
          home: const Scaffold(
            body: SafeArea(
              child: Column(
                children: [
                  Padding(padding: EdgeInsets.all(14), child: TopHudBar()),
                  Spacer(),
                  Padding(padding: EdgeInsets.all(14), child: TimelineBar()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return container;
  }

  test('phase indicator stays legible at night, unchanged by day', () {
    for (final e in <double>[-90, -40, -18, -12, -6, -2]) {
      expect(
        SkyPalette.indicatorFor(e).computeLuminance(),
        greaterThan(0.18),
        reason: 'elevation $e',
      );
    }
    for (final e in <double>[0, 6, 12, 30, 60]) {
      expect(SkyPalette.indicatorFor(e), SkyPalette.forElevation(e));
    }
  });

  testWidgets('HUD shows short zone, tabular clock, timelapse and solar events', (
    tester,
  ) async {
    final container = await pumpHud(tester);
    expect(find.text('Vilnius'), findsOneWidget);
    expect(find.text('EET +2'), findsOneWidget);
    expect(find.text('12:15:30'), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);

    // Compact by default: details open from the chevron.
    expect(find.text('Saulėtekis'), findsNothing);
    await tester.tap(find.byTooltip('Daugiau informacijos'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Pr, 2026-12-07'), findsOneWidget);
    expect(find.text('Saulėtekis'), findsOneWidget);
    expect(find.text('Saulėlydis'), findsOneWidget);

    // Play / Pause timelapse toggle leaves LIVE and pauses cleanly.
    await tester.tap(find.byTooltip('Paleisti paros animaciją (Timelapse)'));
    await tester.pump();
    expect(container.read(timelineControllerProvider).isPlaying, isTrue);
    expect(container.read(timelineControllerProvider).isLive, isFalse);

    await tester.tap(find.byTooltip('Pristabdyti paros animaciją'));
    await tester.pump();
    expect(container.read(timelineControllerProvider).isPlaying, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'dragging the slider leaves LIVE, moves time and clicks at sunrise',
    (tester) async {
      final container = await pumpHud(tester);
      final clicks = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            clicks.add(call.arguments as String);
          }
          return null;
        },
      );

      final day = container.read(timelineControllerProvider).day;
      expect(day.sunriseSecond, isNotNull);

      final slider = find.byType(SolarTimeSlider);
      final box = tester.getRect(slider);
      const inset = SolarTimeSlider.thumbRadius;
      double xFor(int second) =>
          box.left + inset + (box.width - 2 * inset) * second / 86399;

      final gesture = await tester.startGesture(
        Offset(xFor(2 * 3600), box.center.dy),
      );
      await tester.pump();
      await gesture.moveTo(Offset(xFor(5 * 3600), box.center.dy));
      await tester.pump();
      await gesture.moveTo(Offset(xFor(10 * 3600), box.center.dy));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 350));

      final s = container.read(timelineControllerProvider);
      expect(s.isLive, isFalse);
      expect(s.localTime.hour, inInclusiveRange(9, 10));
      expect(clicks, contains('HapticFeedbackType.selectionClick'));
    },
  );

  testWidgets('lays out without overflow on a 320 dp wide phone', (
    tester,
  ) async {
    await pumpHud(
      tester,
      physicalSize: const Size(640, 1280),
      devicePixelRatio: 2,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Daugiau informacijos'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('LIVE'));
    await tester.pump(const Duration(milliseconds: 350));
  });
}
