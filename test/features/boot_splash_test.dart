import 'package:aurora_globe/features/splash/boot_splash.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(ValueNotifier<bool> ready, VoidCallback done, {String? error}) =>
    Directionality(
      textDirection: TextDirection.ltr,
      child: ValueListenableBuilder<bool>(
        valueListenable: ready,
        builder: (_, r, _) =>
            BootSplash(ready: r, error: error, onComplete: done),
      ),
    );

double _opacity(WidgetTester tester) => tester
    .widget<Opacity>(
      find.descendant(
        of: find.byType(BootSplash),
        matching: find.byType(Opacity),
      ),
    )
    .opacity;

void main() {
  testWidgets('holds, still, until the globe is ready; then fades once', (
    tester,
  ) async {
    final ready = ValueNotifier<bool>(false);
    var done = 0;
    await tester.pumpWidget(_host(ready, () => done++));
    // No second loading screen: one black screen with the logo, no motion.
    await tester.pump(const Duration(seconds: 5));
    expect(_opacity(tester), 1);
    expect(done, 0);
    expect(find.byType(Image), findsOneWidget);

    ready.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(_opacity(tester), allOf(greaterThan(0), lessThan(1)));
    expect(done, 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_opacity(tester), 0);
    expect(done, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(done, 1);
  });

  testWidgets('an error is shown under the logo', (tester) async {
    await tester.pumpWidget(
      _host(ValueNotifier<bool>(false), () {}, error: 'Map failed to load'),
    );
    expect(find.text('Map failed to load'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
  });
}
