import 'package:aurora_globe/core/geo/geo_point.dart';
import 'package:aurora_globe/core/sun_calculator.dart';
import 'package:aurora_globe/core/timezone_service.dart';
import 'package:aurora_globe/features/map/gps/user_location.dart';
import 'package:aurora_globe/features/map/aurora_map_style.dart';
import 'package:aurora_globe/features/map/lighting/scene_lighting.dart';
import 'package:aurora_globe/features/map/map_scene_port.dart';
import 'package:aurora_globe/features/timeline/timeline_controller.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeScene implements MapScenePort {
  final lights = <SceneLighting>[];
  final overlays = <SubsolarPoint>[];
  final flights = <GeoPoint>[];
  final zooms = <double>[];

  @override
  void applyLighting(SceneLighting lighting) => lights.add(lighting);

  @override
  void applyNightOverlay(SubsolarPoint subsolar) => overlays.add(subsolar);

  @override
  Future<void> flyTo(
    GeoPoint target, {
    double zoom = 15.2,
    double pitch = 56,
    double bearing = 0,
  }) async => flights.add(target);

  @override
  void zoomBy(double delta) => zooms.add(delta);

  @override
  void zoomVelocity(double levelsPerSecond) {}

  @override
  void setUserLocation(UserLocation? location) {}

  @override
  void setFollowUser(bool follow, {bool withHeading = false}) {}

  @override
  Future<void> recenter() async {}

  @override
  ValueListenable<bool> get followingUser => ValueNotifier<bool>(false);

  int globeReturns = 0;

  @override
  Future<void> returnToGlobe() async => globeReturns++;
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

  test('scrubbing leaves LIVE and timelapse toggles playback cleanly', () {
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
  });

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

  test(
    'panning keeps the instant and switches zone, clock and sun times',
    () async {
      final c = makeContainer();
      final controller = c.read(timelineControllerProvider.notifier);
      controller.updateFocus(const GeoPoint(35.6762, 139.6503));
      // A new zone is shown only once it has held for a moment.
      expect(c.read(timelineControllerProvider).zone.id, 'Europe/Vilnius');
      await Future<void>.delayed(const Duration(milliseconds: 350));
      final s = c.read(timelineControllerProvider);
      expect(s.zone.id, 'Asia/Tokyo');
      expect(s.instantUtc, DateTime.utc(2026, 12, 7, 10, 15, 30));
      expect(s.localTime.hour, 19);
      expect(s.lighting.phase, SolarPhase.night);
      expect(s.day.zoneId, 'Asia/Tokyo');
    },
  );

  test('a zone seen for one moment while panning is never shown', () async {
    final c = makeContainer();
    final controller = c.read(timelineControllerProvider.notifier);
    final zones = <String>[];
    c.listen(
      timelineControllerProvider.select((s) => s.zone.id),
      (_, next) => zones.add(next),
    );
    controller.updateFocus(const GeoPoint(55.7558, 37.6173)); // Moscow
    await Future<void>.delayed(const Duration(milliseconds: 80));
    controller.updateFocus(const GeoPoint(54.70, 25.30)); // back home
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(zones, isEmpty);
    expect(c.read(timelineControllerProvider).zone.id, 'Europe/Vilnius');
  });

  test(
    'twilight darkening keeps 3D buildings lit while ground starts dimming',
    () {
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
        enableWeb3dFeatures: false,
      );
      expect(doc.containsKey('projection'), isFalse);
      expect(doc.containsKey('terrain'), isFalse);
      final layers = (doc['layers'] as List).cast<Map<String, Object?>>();
      expect(
        layers.any((l) => l['id'] == AuroraMapStyle.countryBorders),
        isTrue,
      );
      expect(
        layers.any((l) => l['id'] == AuroraMapStyle.countryLabels),
        isTrue,
      );
    },
  );

  test('the satellite photo is the default; the vector map is one tap away; '
      '3D buildings rise over both', () {
    SceneLighting at(double elevation) => SceneLighting.fromSun(
      SunPosition(
        azimuth: 180,
        elevation: elevation,
        geometricElevation: elevation,
      ),
    );
    String? visibility(Map<String, Object?> doc, String id) {
      final layer = (doc['layers'] as List)
          .cast<Map<String, Object?>>()
          .firstWhere((l) => l['id'] == id);
      return (layer['layout'] as Map<String, Object?>?)?['visibility']
          as String?;
    }

    const sun = SubsolarPoint(latitude: 0, longitude: 0);
    final photo = AuroraMapStyle.document(
      at(20),
      sun,
      groundTiles: 'tiles/ground/{z}/{x}/{y}.webp',
    );
    for (final id in <String>[
      AuroraMapStyle.blueMarble,
      AuroraMapStyle.satelliteLow,
      AuroraMapStyle.satellite,
    ]) {
      expect(visibility(photo, id), 'visible', reason: id);
    }
    for (final id in AuroraMapStyle.vectorOnlyLayers) {
      expect(visibility(photo, id), 'none', reason: id);
    }
    // City lights (NASA tiles) only after sunset.
    expect(visibility(photo, AuroraMapStyle.cityLights), 'none');
    expect(
      visibility(
        AuroraMapStyle.document(at(-12), sun),
        AuroraMapStyle.cityLights,
      ),
      'visible',
    );

    final vector = AuroraMapStyle.document(
      at(20),
      sun,
      imagery: MapImagery.vector,
      groundTiles: 'tiles/ground/{z}/{x}/{y}.webp',
    );
    expect(visibility(vector, AuroraMapStyle.satellite), 'none');
    for (final id in AuroraMapStyle.vectorOnlyLayers) {
      expect(visibility(vector, id), 'visible', reason: id);
    }
    // No visibility gate on buildings: they rise over photo and vector
    // alike, drawn above the labels so a name behind one is covered.
    for (final id in AuroraMapStyle.buildingLayers) {
      expect(visibility(photo, id), isNull, reason: id);
      expect(visibility(vector, id), isNull, reason: id);
    }
  });

  test('the ground keeps its colours: the sun only lights it', () {
    SceneLighting at(double elevation) => SceneLighting.fromSun(
      SunPosition(
        azimuth: 180,
        elevation: elevation,
        geometricElevation: elevation,
      ),
    );
    double luma(Color c) => 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b;
    final day = AuroraMapStyle.groundColors(at(40));
    final night = AuroraMapStyle.groundColors(at(-20));
    for (final g in <GroundColors>[day, night]) {
      final grass = g.cover['grass']!;
      final wood = g.cover['wood']!;
      expect(grass.g, greaterThan(grass.r), reason: 'grass stays green');
      expect(grass.g, greaterThan(grass.b), reason: 'grass stays green');
      expect(wood.g, greaterThan(wood.r), reason: 'woods stay green');
      expect(g.water.b, greaterThan(g.water.r), reason: 'water stays blue');
      expect(g.ocean.b, greaterThan(g.ocean.g), reason: 'sea stays blue');
      expect(g.cover['sand']!.r, greaterThan(g.cover['sand']!.b));
    }
    // Light by day, never white; dark at night, never black.
    expect(luma(day.land), inInclusiveRange(0.75, 0.93));
    expect(luma(night.land), inInclusiveRange(0.1, 0.25));
    expect(luma(night.cover['grass']!), greaterThan(0.15));
    expect(luma(night.water), greaterThan(0.15));
    // Different land, different colours.
    final tones = <Color>{
      day.land,
      day.water,
      day.park,
      ...day.cover.values,
      ...<String>[
        'residential',
        'commercial',
        'industrial',
        'hospital',
      ].map((k) => day.use[k]!),
    };
    expect(tones.length, greaterThanOrEqualTo(12));
  });

  test('flyTo delegates target coordinates to the attached scene', () async {
    final c = makeContainer();
    final scene = FakeScene();
    c.read(timelineControllerProvider.notifier).attachScene(scene);
    const dubai = GeoPoint(25.1972, 55.2744);
    await c.read(timelineControllerProvider.notifier).flyTo(dubai);
    expect(scene.flights.single, dubai);
  });

  test('solar day is reused for sub-kilometre camera jitter', () {
    final c = makeContainer();
    final controller = c.read(timelineControllerProvider.notifier);
    final day = c.read(timelineControllerProvider).day;
    controller.updateFocus(const GeoPoint(54.6875, 25.2799));
    expect(identical(c.read(timelineControllerProvider).day, day), isTrue);
  });
}
