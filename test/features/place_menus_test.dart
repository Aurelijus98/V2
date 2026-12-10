import 'package:aurora_globe/core/geo/geo_point.dart';
import 'package:aurora_globe/features/map/gps/location_service.dart';
import 'package:aurora_globe/features/map/gps/user_location.dart';
import 'package:aurora_globe/features/places/my_places.dart';
import 'package:aurora_globe/features/places/place_menus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocationSource implements LocationSource {
  const _FakeLocationSource(this.fix);

  final UserLocation? fix;

  @override
  Future<UserLocation> current() async {
    if (fix == null) throw const LocationError('Unavailable');
    return fix!;
  }

  @override
  Stream<UserLocation> positions() => const Stream<UserLocation>.empty();

  @override
  Stream<double>? headings() => null;
}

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

  testWidgets('Park Car sheet saves level, spot, and note cleanly', (
    tester,
  ) async {
    await MyPlaces.load();
    MapCenter.value.value = const GeoPoint(54.6872, 25.2797);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          locationSourceProvider.overrideWithValue(
            const _FakeLocationSource(
              UserLocation(
                position: GeoPoint(54.6890, 25.2810),
                accuracy: 8,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: TextButton(
                  onPressed: () => showParkCarSheet(context, ref),
                  child: const Text('park car'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('park car'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('car-level-B2')));
    await tester.enterText(find.byKey(const Key('car-spot-field')), 'A-14');
    await tester.enterText(
      find.byKey(const Key('car-note-field')),
      'Near north elevator',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('car-save-button')));
    await tester.pumpAndSettle();

    final car = MyPlaces.car;
    expect(car, isNotNull);
    expect(car!.point, const GeoPoint(54.6890, 25.2810));
    expect(car.level, 'B2');
    expect(car.spot, 'A-14');
    expect(car.note, 'Near north elevator');
    expect(car.mapBadgeLabel, 'B2 · A-14');
  });
}
