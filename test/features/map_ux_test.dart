import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:aurora_globe/core/theme/app_theme.dart';
import 'package:aurora_globe/core/ui/aurora_snack.dart';
import 'package:aurora_globe/core/ui/swipe_dismiss_sheet.dart';
import 'package:aurora_globe/features/map/aurora_map_style.dart';
import 'package:aurora_globe/features/map/lighting/scene_lighting.dart';
import 'package:aurora_globe/features/map/maplibre_closeup_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

double _luminance(Color c) => c.computeLuminance();

double _contrast(Color a, Color b) {
  final l1 = _luminance(a), l2 = _luminance(b);
  return (l1 > l2 ? l1 + 0.05 : l2 + 0.05) / (l1 > l2 ? l2 + 0.05 : l1 + 0.05);
}

void main() {
  test('snack bar text has strong contrast on its card', () {
    final fill = Color.alphaBlend(AuroraSnack.fill, const Color(0xFFFFFFFF));
    expect(_contrast(AuroraSnack.text, fill), greaterThan(7));
    final theme = AppTheme.oled().snackBarTheme;
    expect(theme.contentTextStyle?.color, AppColors.textPrimary);
  });

  test('flights are timed by distance, within bounds', () {
    final near = MapLibreCloseupController.flightDuration(0.5, 0);
    final city = MapLibreCloseupController.flightDuration(10, 1);
    final far = MapLibreCloseupController.flightDuration(2000, 6);
    expect(near.inMilliseconds, inInclusiveRange(700, 1400));
    expect(city.inMilliseconds, greaterThan(near.inMilliseconds));
    expect(far.inMilliseconds, 4200);
  });

  test('house numbers and street names are drawn over the 3D buildings', () {
    for (final hour in [12, 22]) {
      final lighting = SceneLighting.fromSun(
        SunCalculator.position(
          latitude: 51.53,
          longitude: 4.46,
          dateTime: DateTime.utc(2026, 12, 9, hour),
        ),
      );
      final doc = AuroraMapStyle.document(
        lighting,
        SunCalculator.subsolarPoint(DateTime.utc(2026, 12, 9, hour)),
        enableWeb3dFeatures: true,
      );
      final ids = [
        for (final l in doc['layers']! as List<Object?>)
          (l! as Map<String, Object?>)['id'],
      ];
      final lastBuilding = ids.lastIndexWhere(
        (id) => AuroraMapStyle.buildingLayers.contains(id),
      );
      expect(lastBuilding, greaterThan(0));
      for (final id in [
        AuroraMapStyle.houseNumbers,
        AuroraMapStyle.streetNames,
        AuroraMapStyle.roadNamesMid,
      ]) {
        expect(ids.indexOf(id), greaterThan(lastBuilding), reason: id);
      }
      final house =
          (doc['layers']! as List<Object?>).firstWhere(
                (l) => (l! as Map)['id'] == AuroraMapStyle.houseNumbers,
              )!
              as Map;
      expect(house['source-layer'], 'housenumber');
    }
  });

  testWidgets('a sheet closes when swiped down, springs back on a nudge', (
    tester,
  ) async {
    var dismissed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              height: 300,
              child: SwipeDismissSheet(
                onDismiss: () => dismissed++,
                child: ListView(
                  physics: SwipeDismissSheet.physics,
                  children: [
                    for (var i = 0; i < 30; i++)
                      SizedBox(height: 40, child: Text('row $i')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // A small pull springs back.
    await tester.drag(find.text('row 1'), const Offset(0, 40));
    await tester.pumpAndSettle();
    expect(dismissed, 0);
    expect(tester.getTopLeft(find.text('row 0')).dy, closeTo(300, 1));
    // Content scrolled down: a downward drag scrolls it back first.
    await tester.drag(find.text('row 3'), const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.drag(find.text('row 8'), const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(dismissed, 0);
    // One long pull: scrolls back to the top, then takes the sheet down.
    await tester.drag(find.text('row 3'), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(dismissed, 1);
  });

  test('tilt follows zoom: full from z15, flat by z8, never re-tilts', () {
    const c = MapLibreCloseupController.pitchCap;
    expect(c(15), MapLibreCloseupController.maxPitch);
    expect(c(18), MapLibreCloseupController.maxPitch);
    expect(c(8), 0);
    expect(c(3), 0);
    var last = -1.0;
    for (var z = 8.0; z <= 15; z += 0.25) {
      expect(c(z), greaterThanOrEqualTo(last));
      last = c(z);
    }
    const tilt = MapLibreCloseupController.tiltFor;
    // Zooming in keeps the user's tilt and adds none.
    expect(tilt(10, 12, 17), 10);
    expect(tilt(0, 9, 17), 0);
    // Zooming out levels it, down to the cap.
    expect(tilt(60, 17, 11), lessThanOrEqualTo(c(11)));
    expect(tilt(60, 17, 7), 0);
    expect(tilt(20, 16, 15), lessThanOrEqualTo(20));
  });
}
