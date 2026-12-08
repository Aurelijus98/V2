import 'package:aurora_globe/core/timezone_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(TimezoneService.initialize);
  final service = TimezoneService.instance;

  test('resolves quick-jump cities offline', () {
    expect(service.resolve(54.6961, 25.2765).id, 'Europe/Vilnius');
    expect(service.resolve(40.7546, -73.9842).id, 'America/New_York');
    expect(service.resolve(35.6905, 139.6960).id, 'Asia/Tokyo');
    expect(service.resolve(25.1972, 55.2744).id, 'Asia/Dubai');
  });

  test('DST-aware offsets and abbreviations', () {
    final vilnius = service.resolve(54.6872, 25.2797);
    final winter = DateTime.utc(2026, 12, 7, 12);
    final summer = DateTime.utc(2026, 7, 7, 12);
    expect(vilnius.offsetLabel(winter), 'UTC+02:00');
    expect(vilnius.offsetLabel(summer), 'UTC+03:00');
    expect(vilnius.abbreviation(winter), 'EET');
    expect(vilnius.localTime(winter).hour, 14);

    final india = service.resolve(28.6139, 77.2090);
    expect(india.offsetLabel(winter), 'UTC+05:30');

    final newYork = service.resolve(40.7546, -73.9842);
    expect(newYork.offsetLabel(winter), 'UTC−05:00');

    expect(vilnius.shortLabel(winter), 'EET +2');
    expect(vilnius.shortLabel(summer), 'EEST +3');
    expect(india.shortLabel(winter), 'IST +5:30');
    expect(newYork.shortLabel(winter), 'EST −5');
    final paris = service.resolve(48.8566, 2.3522);
    expect(paris.shortLabel(winter), 'CET +1');
    final dubai = service.resolve(25.1972, 55.2744);
    expect(dubai.shortLabel(winter), 'UTC +4');
  });

  test('open ocean resolves to the nearest zone', () {
    final atlantic = service.resolve(30.0, -40.0);
    expect(atlantic.id, 'Atlantic/Azores');
    expect(atlantic.isMaritime, isFalse);
    expect(service.resolve(-20.0, 175.0).id, 'Pacific/Fiji');
  });

  test('nautical fallback ids follow POSIX sign inversion', () {
    expect(TimezoneService.nauticalZoneId(0), 'Etc/GMT');
    expect(TimezoneService.nauticalZoneId(-40), 'Etc/GMT+3');
    expect(TimezoneService.nauticalZoneId(52), 'Etc/GMT-3');
    expect(TimezoneService.nauticalZoneId(179.9), 'Etc/GMT-12');
    expect(TimezoneService.nauticalZoneId(-179.9), 'Etc/GMT+12');
  });

  test('handles out-of-range input without throwing', () {
    expect(() => service.resolve(95, 200), returnsNormally);
    expect(() => service.resolve(-90, -180), returnsNormally);
    expect(service.resolve(54.6872, 385.2797).id, 'Europe/Vilnius');
  });

  test('memoizes repeated lookups in the same ~100 m cell', () {
    final a = service.resolve(48.85661, 2.35222);
    final b = service.resolve(48.85663, 2.35224);
    expect(identical(a, b), isTrue);
    expect(a.id, 'Europe/Paris');
  });
}
