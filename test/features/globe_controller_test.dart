import 'package:aurora_globe/core/geo/geo_point.dart';
import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:aurora_globe/features/feed/feed_controller.dart';
import 'package:aurora_globe/features/feed/place.dart';
import 'package:aurora_globe/features/feed/places_catalog.dart';
import 'package:aurora_globe/features/map/aurora_map_style.dart';
import 'package:aurora_globe/features/map/lighting/scene_lighting.dart';
import 'package:aurora_globe/features/map/map_scene_port.dart';
import 'package:aurora_globe/features/timeline/timeline_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeScene implements MapScenePort {
  final lights = <SceneLighting>[];
  final overlays = <SubsolarPoint>[];
  final flights = <Place>[];
  final zooms = <double>[];

  @override
  void applyLighting(SceneLighting lighting) => lights.add(lighting);

  @override
  void applyNightOverlay(SubsolarPoint subsolar) => overlays.add(subsolar);

  @override
  Future<void> flyTo(Place place) async => flights.add(place);

  @override
  void zoomBy(double delta) => zooms.add(delta);
}

void main() {
  setUpAll(TimezoneService.initialize);

  // 2026-12-07 10:15:30 UTC = 12:15:30 in Vilnius (EET +2).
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
    final s = c.read(timelineControllerProvider);
    expect(s.isLive, isTrue);
    expect(s.isPlaying, isFalse);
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
      final controller = c.read(timelineControllerProvider.notifier);
      final scene = FakeScene();
      controller.attachScene(scene);
      expect(scene.lights, hasLength(1));
      expect(scene.overlays, hasLength(1));
      expect(c.read(timelineControllerProvider).cameraReady, isTrue);

      final second = c.read(timelineControllerProvider).secondOfDay;
      controller.scrubToSecond(second + 1);
      expect(scene.lights, hasLength(1));

      controller.scrubToSecond(23 * 3600);
      expect(scene.lights, hasLength(2));
      expect(scene.lights.last.preset, BasemapLightPreset.night);
      expect(scene.lights.last.lightDirection[1], 90.0);
    },
  );

  test(
    'scrubbing leaves LIVE and timelapse toggles playback cleanly',
    () {
      final c = makeContainer();
      final controller = c.read(timelineControllerProvider.notifier);

      controller.togglePlayback();
      expect(c.read(timelineControllerProvider).isPlaying, isTrue);
      expect(c.read(timelineControllerProvider).isLive, isFalse);

      controller.scrubToSecond(18 * 3600 + 30 * 60);
      final s = c.read(timelineControllerProvider);
      expect(s.isLive, isFalse);
      expect(s.isPlaying, isFalse);
      expect(s.localTime.hour, 18);
      expect(s.localTime.minute, 30);
      expect(s.instantUtc, DateTime.utc(2026, 12, 7, 16, 30));

      controller.setLive(true);
      expect(c.read(timelineControllerProvider).isLive, isTrue);
      expect(
        c.read(timelineControllerProvider).instantUtc,
        DateTime.utc(2026, 12, 7, 10, 15, 30),
      );
    },
  );

  test('selectDate keeps the time of day and recomputes the solar day', () {
    final c = makeContainer();
    final controller = c.read(timelineControllerProvider.notifier);
    final before = c.read(timelineControllerProvider);
    controller.selectDate(DateTime(2026, 6, 21));
    final after = c.read(timelineControllerProvider);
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
    final controller = c.read(timelineControllerProvider.notifier);
    controller.updateFocus(PlacesCatalog.tokyo.target);
    final s = c.read(timelineControllerProvider);
    expect(s.zone.id, 'Asia/Tokyo');
    expect(s.instantUtc, DateTime.utc(2026, 12, 7, 10, 15, 30));
    expect(s.localTime.hour, 19);
    expect(s.lighting.phase, SolarPhase.night);
    expect(s.day.zoneId, 'Asia/Tokyo');
  });

  test('feed filters: Lithuanian Tokijas, Popular/Secret/Nature and dynamic Night', () {
    expect(PlacesCatalog.tokyo.name, 'Tokijas');

    final c = makeContainer();
    final feed = c.read(feedControllerProvider.notifier);
    expect(c.read(filteredPlacesProvider).length, PlacesCatalog.all.length);

    feed.setFilter(FeedFilter.popular);
    expect(
      c.read(filteredPlacesProvider).every((p) => p.tier == PlaceTier.popular),
      isTrue,
    );

    feed.setFilter(FeedFilter.secret);
    expect(
      c.read(filteredPlacesProvider).every((p) => p.tier == PlaceTier.secret),
      isTrue,
    );

    feed.setFilter(FeedFilter.nature);
    expect(c.read(filteredPlacesProvider).every((p) => p.isNature), isTrue);

    // At 10:15 UTC it is 19:15 in Tokyo (night) and 12:15 in Vilnius (day).
    feed.setFilter(FeedFilter.night);
    final nightIds = c.read(filteredPlacesProvider).map((p) => p.id).toSet();
    expect(nightIds, contains(PlacesCatalog.tokyo.id));
    expect(nightIds, isNot(contains(PlacesCatalog.vilnius.id)));
  });

  test('twilight darkening keeps 3D buildings lit while ground starts dimming', () {
    SceneLighting at(double elevation) => SceneLighting.fromSun(
      SunPosition(
        azimuth: 200,
        elevation: elevation,
        geometricElevation: elevation,
      ),
    );

    // At civil dusk (−3°), ground is already dimming while buildings retain
    // more upper-sky light so they never crush to pure black prematurely.
    final dusk = at(-3);
    expect(
      AuroraMapStyle.buildingNightness(dusk),
      lessThan(AuroraMapStyle.nightness(dusk)),
    );
    expect(AuroraMapStyle.facadeLight(at(-18)), greaterThanOrEqualTo(0.30));

    final doc = AuroraMapStyle.document(
      at(20),
      const SubsolarPoint(latitude: 0, longitude: 0),
      places: PlacesCatalog.all,
      enableWeb3dFeatures: false,
    );
    expect(doc.containsKey('projection'), isFalse);
    expect(doc.containsKey('terrain'), isFalse);
    final layers = (doc['layers'] as List).cast<Map<String, Object?>>();
    expect(
      layers.any((l) => l['id'] == AuroraMapStyle.placesCoreLayer),
      isTrue,
    );
    expect(
      layers.any((l) => l['id'] == AuroraMapStyle.placesHaloLayer),
      isTrue,
    );
  });

  test('selecting a place delegates flyTo to the attached scene', () async {
    final c = makeContainer();
    final scene = FakeScene();
    c.read(timelineControllerProvider.notifier).attachScene(scene);
    c.read(feedControllerProvider.notifier).selectPlace(PlacesCatalog.dubai);
    expect(scene.flights.single.id, 'dubai-burj-khalifa');
    expect(c.read(feedControllerProvider).selectedPlaceId, 'dubai-burj-khalifa');
  });

  test('solar day is reused for sub-kilometre camera jitter', () {
    final c = makeContainer();
    final controller = c.read(timelineControllerProvider.notifier);
    final day = c.read(timelineControllerProvider).day;
    controller.updateFocus(const GeoPoint(54.6875, 25.2799));
    expect(identical(c.read(timelineControllerProvider).day, day), isTrue);
  });
}
