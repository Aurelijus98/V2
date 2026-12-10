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

  testWidgets('Add Pin editor saves chosen title and icon', (tester) async {
    await MyPlaces.load();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showPinEditorSheet(
                    context,
                    point: const GeoPoint(54.6872, 25.2797),
                  ),
                  child: const Text('new pin'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('new pin'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('pin-title-field')),
      'Secret Viewpoint',
    );
    await tester.tap(find.byKey(const Key('pin-icon-mountain')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pin-save-button')));
    await tester.pumpAndSettle();

    expect(MyPlaces.pins, hasLength(1));
    expect(MyPlaces.pins.single.name, 'Secret Viewpoint');
    expect(MyPlaces.pins.single.icon, PinIcon.mountain);
    expect(MyPlaces.pins.single.point, const GeoPoint(54.6872, 25.2797));
  });
}
