import 'package:aurora_globe/core/geo/geo_point.dart';
import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:aurora_globe/features/globe/globe_controller.dart';
import 'package:aurora_globe/features/globe/globe_destinations.dart';
import 'package:aurora_globe/features/globe/lighting/scene_lighting.dart';
import 'package:aurora_globe/features/globe/map/globe_scene_port.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeScene implements GlobeScenePort {
  final lights = <SceneLighting>[];
  final overlays = <SubsolarPoint>[];
  final flights = <GlobeDestination>[];

  @override
  void applyLighting(SceneLighting lighting) => lights.add(lighting);

  @override
  void applyNightOverlay(SubsolarPoint subsolar) => overlays.add(subsolar);

  @override
  Future<void> flyTo(GlobeDestination destination) async =>
      flights.add(destination);

  final zooms = <double>[];

  @override
  void zoomBy(double delta) => zooms.add(delta);
}

void main() {
  setUpAll(TimezoneService.initialize);

  // 2026-12-07 10:15:30 UTC = 12:15:30 in Vilnius (EET).
  final fixedNow = DateTime.utc(2026, 12, 7, 10, 15, 30, 250);

  ProviderContainer makeContainer() {
    final container = ProviderContainer(
      overrides: [clockProvider.overrideWithValue(() => fixedNow)],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('initial state: LIVE, Vilnius, now truncated to the second', () {
    final c = makeContainer();
    final s = c.read(globeControllerProvider);
    expect(s.isLive, isTrue);
    expect(s.zone.id, 'Europe/Vilnius');
    expect(s.instantUtc, DateTime.utc(2026, 12, 7, 10, 15, 30));
    expect(s.secondOfDay, 12 * 3600 + 15 * 60 + 30);
    expect(s.day.sunriseSecond, isNotNull);
    expect(s.day.sunsetSecond, greaterThan(s.day.sunriseSecond!));
    expect(s.day.elevationProfile, hasLength(97));
    expect(s.lighting.preset, BasemapLightPreset.day);
  });

  test(
    'attachScene pushes lights and overlay; unchanged lights are not re-sent',
    () {
      final c = makeContainer();
      final controller = c.read(globeControllerProvider.notifier);
      final scene = FakeScene();
      controller.attachScene(scene);
      expect(scene.lights, hasLength(1));
      expect(scene.overlays, hasLength(1));
      expect(c.read(globeControllerProvider).cameraReady, isTrue);

      final second = c.read(globeControllerProvider).secondOfDay;
      controller.scrubToSecond(second + 1); // sun moves < 0.1°
      expect(scene.lights, hasLength(1));

      controller.scrubToSecond(23 * 3600);
      expect(scene.lights, hasLength(2));
      expect(scene.lights.last.preset, BasemapLightPreset.night);
      expect(scene.lights.last.lightDirection[1], 90.0);
    },
  );

  test(
    'scrubbing leaves LIVE and maps the slider to local wall-clock time',
    () {
      final c = makeContainer();
      final controller = c.read(globeControllerProvider.notifier);
      controller.scrubToSecond(18 * 3600 + 30 * 60);
      final s = c.read(globeControllerProvider);
      expect(s.isLive, isFalse);
      expect(s.localTime.hour, 18);
      expect(s.localTime.minute, 30);
      expect(s.instantUtc, DateTime.utc(2026, 12, 7, 16, 30));

      controller.setLive(true);
      expect(c.read(globeControllerProvider).isLive, isTrue);
      expect(
        c.read(globeControllerProvider).instantUtc,
        DateTime.utc(2026, 12, 7, 10, 15, 30),
      );
    },
  );

  test('selectDate keeps the time of day and recomputes the solar day', () {
    final c = makeContainer();
    final controller = c.read(globeControllerProvider.notifier);
    final before = c.read(globeControllerProvider);
    controller.selectDate(DateTime(2026, 6, 21));
    final after = c.read(globeControllerProvider);
    expect(after.isLive, isFalse);
    expect(after.secondOfDay, before.secondOfDay);
    expect(after.localTime.month, 6);
    expect(after.zone.offsetLabel(after.instantUtc), 'UTC+03:00');
    final summerDaylight = after.day.times.sunset!.difference(
      after.day.times.sunrise!,
    );
    final winterDaylight = before.day.times.sunset!.difference(
      before.day.times.sunrise!,
    );
    expect(summerDaylight.inHours, greaterThanOrEqualTo(17));
    expect(winterDaylight.inHours, lessThan(8));
  });

  test('panning keeps the instant and switches zone, clock and sun times', () {
    final c = makeContainer();
    final controller = c.read(globeControllerProvider.notifier);
    controller.updateFocus(GlobeDestinations.tokyo.target);
    final s = c.read(globeControllerProvider);
    expect(s.zone.id, 'Asia/Tokyo');
    expect(s.instantUtc, DateTime.utc(2026, 12, 7, 10, 15, 30));
    expect(s.localTime.hour, 19);
    expect(s.lighting.phase, SolarPhase.night);
    expect(s.day.zoneId, 'Asia/Tokyo');
  });

  test('solar day is reused for sub-kilometre camera jitter', () {
    final c = makeContainer();
    final controller = c.read(globeControllerProvider.notifier);
    final day = c.read(globeControllerProvider).day;
    controller.updateFocus(const GeoPoint(54.6875, 25.2799));
    expect(identical(c.read(globeControllerProvider).day, day), isTrue);
  });

  test('flyTo is delegated to the attached scene', () async {
    final c = makeContainer();
    final controller = c.read(globeControllerProvider.notifier);
    final scene = FakeScene();
    controller.attachScene(scene);
    await controller.flyTo(GlobeDestinations.dubai);
    expect(scene.flights.single.id, 'dubai-burj-khalifa');
    expect(scene.flights.single.zoom, 15.8);
    expect(scene.flights.single.pitch, 62.0);
  });

  test('scene lighting regimes and colours', () {
    SceneLighting at(double elevation) => SceneLighting.fromSun(
      SunPosition(
        azimuth: 200,
        elevation: elevation,
        geometricElevation: elevation,
      ),
    );
    expect(at(-3).phase, SolarPhase.night);
    expect(at(-3).directionalColor.toARGB32(), 0xFF1A2639);
    expect(at(0).phase, SolarPhase.golden);
    expect(at(0).directionalColor.toARGB32(), 0xFFFF9E44);
    expect(at(0).preset, BasemapLightPreset.day);
    expect(at(25).phase, SolarPhase.day);
    expect(at(25).lightDirection, [200.0, 65.0]);
    expect(at(-3).skySunDirection, [200.0, 93.0]);
  });
}
