import 'package:aurora_globe/core/theme/app_theme.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:aurora_globe/features/globe/globe_controller.dart';
import 'package:aurora_globe/features/globe/widgets/globe_hud.dart';
import 'package:aurora_globe/features/globe/widgets/quick_jump_bar.dart';
import 'package:aurora_globe/features/globe/widgets/solar_time_slider.dart';
import 'package:aurora_globe/features/globe/widgets/time_panel.dart';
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
          home: Scaffold(
            body: BackdropGroup(
              child: const SafeArea(
                child: Column(
                  children: [
                    Padding(padding: EdgeInsets.all(16), child: GlobeHud()),
                    Spacer(),
                    Padding(padding: EdgeInsets.all(16), child: TimePanel()),
                    QuickJumpBar(),
                  ],
                ),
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

  testWidgets('HUD shows zone, tabular clock, date and solar events', (
    tester,
  ) async {
    await pumpHud(tester);
    expect(find.text('Europe/Vilnius'), findsOneWidget);
    expect(find.text('UTC+02:00'), findsOneWidget);
    expect(find.text('12:15:30'), findsOneWidget);

    // Compact by default: details open from the chevron.
    expect(find.text('Saulėtekis'), findsNothing);
    await tester.tap(find.byTooltip('Daugiau informacijos'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Pr, 2026-12-07'), findsOneWidget);
    expect(find.text('Saulėtekis'), findsOneWidget);
    expect(find.text('Saulėlydis'), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.text('Vilnius'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Stop the LIVE ticker before the test ends.
    await tester.tap(find.text('LIVE'));
    await tester.pump(const Duration(milliseconds: 400));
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

      final day = container.read(globeControllerProvider).day;
      expect(day.sunriseSecond, isNotNull);

      final slider = find.byType(SolarTimeSlider);
      final box = tester.getRect(slider);
      const inset = SolarTimeSlider.thumbRadius;
      double xFor(int second) =>
          box.left + inset + (box.width - 2 * inset) * second / 86399;

      // Drag from 02:00 to 10:00 (crosses sunrise ~08:26 local).
      final gesture = await tester.startGesture(
        Offset(xFor(2 * 3600), box.center.dy),
      );
      await tester.pump();
      await gesture.moveTo(Offset(xFor(5 * 3600), box.center.dy));
      await tester.pump();
      await gesture.moveTo(Offset(xFor(10 * 3600), box.center.dy));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 400));

      final s = container.read(globeControllerProvider);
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
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('LIVE'));
    await tester.pump(const Duration(milliseconds: 400));
  });
}
