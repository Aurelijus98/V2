import 'package:aurora_globe/core/geo/geo_point.dart';
import 'package:aurora_globe/features/places/my_places.dart';
import 'package:aurora_globe/features/places/place_menus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    MyPlaces.resetForTest();
  });

  testWidgets('My Pins replaces the main menu instead of stacking on it', (
    tester,
  ) async {
    await MyPlaces.load();
    await MyPlaces.addPin(const GeoPoint(51.5193887, 4.477038));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: TextButton(
                  onPressed: () => showMainMenu(context, ref),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Menu'), findsOneWidget);
    await tester.tap(find.text('My Pins'));
    await tester.pumpAndSettle();
    expect(find.text('Menu'), findsNothing);
    expect(find.text('My Pins'), findsOneWidget);
    expect(find.textContaining('51.519389, 4.477038'), findsOneWidget);
  });
}
