import 'package:aurora_globe/features/splash/veromaps_minimal_splash.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'standalone VeroMapsMinimalSplash fires light haptic and calls onComplete after 1.4 s',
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

      // Mid-way through fast 1.4 s animation (past 0.28): haptic fired once, not done yet.
      await tester.pump(const Duration(milliseconds: 600));
      expect(haptics, <String>['HapticFeedbackType.lightImpact']);
      expect(completed, isFalse);

      // Finish 1.4 s timeline cleanly.
      await tester.pump(const Duration(milliseconds: 900));
      expect(completed, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'holds cleanly while ready == false with live pulse, then finishes swiftly when ready flips true',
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
      // entrance stays held at 0.80 while the pulsing optical bar stays alive.
      await tester.pump(const Duration(milliseconds: 1400));
      await tester.pump(const Duration(milliseconds: 1150));
      await tester.pump(const Duration(milliseconds: 1150));
      expect(completed, isFalse);

      // Globe becomes ready: runs crisp 280 ms exit surge & dissolve (0.80 -> 1.0).
      readyNotifier.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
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

      await tester.pump(const Duration(milliseconds: 1200));
      expect(find.text('WebGL context unavailable'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
