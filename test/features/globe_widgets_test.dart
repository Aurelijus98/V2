import 'package:aurora_globe/core/theme/app_theme.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:aurora_globe/features/timeline/timeline_controller.dart';
import 'package:aurora_globe/features/timeline/widgets/solar_time_slider.dart';
import 'package:aurora_globe/features/timeline/widgets/timeline_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(TimezoneService.initialize);

  final fixedNow = DateTime.utc(2026, 12, 7, 10, 15, 30);

  Future<ProviderContainer> pumpTimeline(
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

  testWidgets('tiny LIVE chip by default; expands to timelapse, folds back', (
    tester,
  ) async {
    final container = await pumpTimeline(tester);

    // Default: the whole bar is one small LIVE chip following the real sun.
    expect(container.read(timelineControllerProvider).isLive, isTrue);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.byType(SolarTimeSlider), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);

    // Tapping the chip opens the time controls. Two pumps: the first starts
    // the AnimatedSize expansion, the second finishes it (a single timed pump
    // would leave the bar hit-testable only at its old, chip-sized bounds).
    await tester.tap(find.byTooltip('Keisti laiką'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(SolarTimeSlider), findsOneWidget);

    // Play / Pause timelapse toggle leaves LIVE and pauses cleanly.
    await tester.tap(find.byTooltip('Paleisti paros animaciją (Timelapse)'));
    await tester.pump();
    expect(container.read(timelineControllerProvider).isPlaying, isTrue);
    expect(container.read(timelineControllerProvider).isLive, isFalse);

    await tester.tap(find.byTooltip('Pristabdyti paros animaciją'));
    await tester.pump();
    expect(container.read(timelineControllerProvider).isPlaying, isFalse);

    // Re-syncing to LIVE folds the bar back to the tiny chip.
    await tester.tap(find.text('LIVE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(container.read(timelineControllerProvider).isLive, isTrue);
    expect(find.byType(SolarTimeSlider), findsNothing);
    expect(find.text('LIVE'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'dragging the slider leaves LIVE, moves time and clicks at sunrise',
    (tester) async {
      final container = await pumpTimeline(tester);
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

      // Open the time controls first (start + finish the expansion animation).
      await tester.tap(find.byTooltip('Keisti laiką'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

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
    await pumpTimeline(
      tester,
      physicalSize: const Size(640, 1280),
      devicePixelRatio: 2,
    );
    expect(tester.takeException(), isNull);

    // Expanded bar (play + slider + LIVE + date + collapse) must fit too.
    await tester.tap(find.byTooltip('Keisti laiką'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('LIVE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);
  });
}