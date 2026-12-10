import 'package:aurora_globe/core/ui/glass_controls.dart';
import 'package:aurora_globe/features/map/maplibre_closeup_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// A drag that happens to start on a map button (the globe button sits right
/// where a thumb pans) must never count as a tap: that tap flew the camera out
/// to the globe mid-pan, which looked like the map racing away.
void main() {
  Future<int Function()> pump(WidgetTester tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: GlassCircleButton(
              icon: LucideIcons.globe,
              tooltip: 'Globe',
              size: 42,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );
    return () => taps;
  }

  testWidgets('a tap on the button taps', (tester) async {
    final taps = await pump(tester);
    await tester.tap(find.byType(GlassCircleButton));
    await tester.pumpAndSettle();
    expect(taps(), 1);
  });

  testWidgets('a small finger wobble is still a tap', (tester) async {
    final taps = await pump(tester);
    final c = tester.getCenter(find.byType(GlassCircleButton));
    final g = await tester.startGesture(c, kind: PointerDeviceKind.touch);
    await g.moveBy(const Offset(6, 4));
    await g.up();
    await tester.pumpAndSettle();
    expect(taps(), 1);
  });

  for (final (name, move) in [
    ('a drag that ends far away', const Offset(-120, -80)),
    ('a drag that comes back onto the button', null),
  ]) {
    testWidgets('$name is not a tap', (tester) async {
      final taps = await pump(tester);
      final c = tester.getCenter(find.byType(GlassCircleButton));
      final g = await tester.startGesture(c, kind: PointerDeviceKind.touch);
      if (move != null) {
        for (var i = 0; i < 10; i++) {
          await g.moveBy(move / 10);
        }
      } else {
        await g.moveBy(const Offset(-30, 0));
        await g.moveBy(const Offset(30, 0));
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(taps(), 0);
    });
  }

  test('only a user gesture lets Follow Mode go', () {
    expect(
      MapLibreCloseupController.releasesFollow(CameraChangeReason.gesture),
      isTrue,
    );
    expect(
      MapLibreCloseupController.releasesFollow(CameraChangeReason.programmatic),
      isFalse,
    );
    expect(
      MapLibreCloseupController.releasesFollow(CameraChangeReason.map),
      isFalse,
    );
  });
}
