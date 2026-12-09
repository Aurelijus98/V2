import 'package:aurora_globe/features/splash/veromaps_minimal_splash.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'standalone VeroMapsMinimalSplash fires light haptic and calls onComplete after 2.6 s',
    (tester) async {
      final haptics = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            haptics.add(call.arguments as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      var completed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: VeroMapsMinimalSplash(
            onComplete: () => completed = true,
          ),
        ),
      );

      expect(find.text('CARTOGRAPHY OF TRUTH'), findsOneWidget);
      expect(completed, isFalse);

      // Mid-way through animation (past 0.38): haptic triggered once, not done yet.
      await tester.pump(const Duration(milliseconds: 1200));
      expect(haptics, <String>['HapticFeedbackType.lightImpact']);
      expect(completed, isFalse);

      // Finish 2.6 s timeline cleanly.
      await tester.pump(const Duration(milliseconds: 1500));
      expect(completed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'holds cleanly at assembled state while ready == false, then finishes when ready flips true',
    (tester) async {
      var completed = false;
      final readyNotifier = ValueNotifier<bool>(false);
      addTearDown(readyNotifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: readyNotifier,
            builder: (_, ready, _) => VeroMapsMinimalSplash(
              ready: ready,
              onComplete: () => completed = true,
            ),
          ),
        ),
      );

      // Run across multiple ambient pulse cycles while globe is still loading:
      // entrance stays held at 0.86 while the pulsing optical bar stays alive.
      await tester.pump(const Duration(milliseconds: 2400));
      await tester.pump(const Duration(milliseconds: 1200));
      await tester.pump(const Duration(milliseconds: 1200));
      expect(completed, isFalse);

      // Globe becomes ready: runs exit surge & fade (0.86 -> 1.0 ≈ 364 ms).
      readyNotifier.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(completed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'renders fatal boot error state cleanly without exceptions',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: VeroMapsMinimalSplash(
            ready: false,
            error: 'WebGL context unavailable',
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 1800));
      expect(find.text('WebGL context unavailable'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
