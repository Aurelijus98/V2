import 'package:aurora_globe/core/geo/geo_point.dart';
import 'package:aurora_globe/features/places/my_places.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    MyPlaces.resetForTest();
  });

  test('pins and the car survive a reload with stable uuid ids', () async {
    await MyPlaces.load();
    final pin = await MyPlaces.addPin(
      const GeoPoint(51.5316, 4.4653),
      name: '  Morning Espresso  ',
      icon: PinIcon.coffee,
    );
    await MyPlaces.parkCar(const GeoPoint(51.53, 4.46));
    expect(pin.name, 'Morning Espresso');
    expect(pin.icon, PinIcon.coffee);
    await MyPlaces.updatePin(pin.id, name: '  Home  ', icon: PinIcon.home);
    expect(
      pin.id,
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );

    MyPlaces.resetForTest();
    await MyPlaces.load();
    expect(MyPlaces.pins, hasLength(1));
    expect(MyPlaces.pins.single.id, pin.id);
    expect(MyPlaces.pins.single.name, 'Home');
    expect(MyPlaces.pins.single.icon, PinIcon.home);
    expect(MyPlaces.pins.single.updatedAt.isBefore(pin.createdAt), isFalse);
    expect(MyPlaces.car?.point, const GeoPoint(51.53, 4.46));

    await MyPlaces.clearCar();
    expect(MyPlaces.car, isNull);
    await MyPlaces.remove(pin.id);
    expect(MyPlaces.places.value, isEmpty);
  });

  test('legacy json without icon defaults cleanly to PinIcon.pin', () {
    final parsed = MyPlace.fromJson(<String, Object?>{
      'lat': 51.5,
      'lng': 4.4,
      'kind': 'pin',
      'name': 'Old Pin',
    });
    expect(parsed, isNotNull);
    expect(parsed!.icon, PinIcon.pin);
    expect(parsed.name, 'Old Pin');
  });

  test('parked car level, spot, and note persist and format cleanly', () async {
    await MyPlaces.load();
    final car = await MyPlaces.parkCar(
      const GeoPoint(54.6872, 25.2797),
      level: 'B2',
      spot: '  A-14  ',
      note: '  Near north elevator  ',
    );
    expect(car.level, 'B2');
    expect(car.spot, 'A-14');
    expect(car.note, 'Near north elevator');
    expect(car.parkingSummary, 'Level B2 · Spot A-14 · Near north elevator');
    expect(car.mapBadgeLabel, 'B2 · A-14');

    MyPlaces.resetForTest();
    await MyPlaces.load();
    final reloaded = MyPlaces.car;
    expect(reloaded, isNotNull);
    expect(reloaded!.level, 'B2');
    expect(reloaded.spot, 'A-14');
    expect(reloaded.note, 'Near north elevator');

    await MyPlaces.updateCar(level: 'Roof', spot: '', note: 'Blue exit');
    expect(MyPlaces.car!.level, 'Roof');
    expect(MyPlaces.car!.spot, isNull);
    expect(MyPlaces.car!.note, 'Blue exit');
    expect(MyPlaces.car!.mapBadgeLabel, 'Roof');
  });

  test('broken storage starts empty instead of failing', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      LocalPinsRepository.storageKey: '{not json',
    });
    await MyPlaces.load();
    expect(MyPlaces.places.value, isEmpty);
  });

  test('bad entries are skipped', () {
    expect(
      MyPlace.fromJson(<String, Object?>{'lat': 95, 'lng': 4, 'kind': 'pin'}),
      isNull,
    );
    expect(
      MyPlace.fromJson(<String, Object?>{'lat': 5, 'lng': 4, 'kind': 'x'}),
      isNull,
    );
    expect(
      MyPlace.fromJson(<String, Object?>{'lat': 5, 'lng': 4, 'kind': 'pin'}),
      isNotNull,
    );
  });

  test('coordinates use 6 decimals, latitude first', () {
    expect(
      formatCoordinates(const GeoPoint(51.5316123, 4.46)),
      '51.531612, 4.460000',
    );
  });
}
