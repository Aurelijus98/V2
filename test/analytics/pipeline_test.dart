import 'dart:convert';

import 'package:aurora_globe/core/analytics/analytics.dart';
import 'package:aurora_globe/core/analytics/consent.dart';
import 'package:aurora_globe/core/analytics/identity.dart';
import 'package:aurora_globe/core/analytics/pipeline.dart';
import 'package:aurora_globe/core/analytics/store.dart';
import 'package:aurora_globe/core/analytics/transport.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeTransport extends EventTransport {
  final List<Map<String, Object?>> sent = [];
  final List<Map<String, Object?>> beacons = [];
  SendResult next = SendResult.ok;
  bool beaconWorks = false;

  List<Map<String, Object?>> get events => [
    for (final b in sent)
      ...(b['events']! as List).cast<Map<String, Object?>>(),
  ];

  @override
  Future<SendResult> send(String json) async {
    if (next == SendResult.ok) {
      sent.add(jsonDecode(json) as Map<String, Object?>);
    }
    return next;
  }

  @override
  bool sendBeacon(String json) {
    if (!beaconWorks) return false;
    beacons.add(jsonDecode(json) as Map<String, Object?>);
    return true;
  }
}

Future<AnalyticsPipeline> make(
  FakeTransport t,
  AnalyticsStore store, {
  ConsentRecord consent = const ConsentRecord(
    ConsentStatus.granted,
    decisionMs: 2500,
  ),
  PipelineConfig config = const PipelineConfig(flushAt: 5),
  DateTime Function()? clock,
  bool test = false,
}) async {
  final identity = await AnalyticsIdentity.load(store, isAndroid: true);
  var n = 0;
  final p = AnalyticsPipeline(
    transport: t,
    store: store,
    config: config,
    clock: clock,
    sessionId: () => 'session${n++}xxxx',
    inputCount: () => 7,
    envelope: AnalyticsEnvelope(
      identity: identity,
      platform: 'android',
      appVersion: '2.0.0+1',
      screen: const {'w': 390, 'h': 844, 'dpr': 3.0},
      locale: 'en-US',
      tz: 'Europe/Amsterdam',
      device: const {'model': 'Pixel 8', 'manufacturer': 'Google'},
      flags: const {'webdriver': false},
      test: test,
    ),
  );
  await p.start(consent);
  return p;
}

void main() {
  test('batches in memory and flushes when the batch is large', () async {
    final t = FakeTransport();
    final p = await make(t, MemoryAnalyticsStore());
    for (var i = 0; i < 3; i++) {
      p.track('map_tap', {'lat': 1.0 + i});
    }
    await Future<void>.delayed(Duration.zero);
    expect(t.sent, isEmpty, reason: 'below the threshold nothing is sent');
    // session_start + 3 taps = 4; one more makes 5 = flushAt.
    p.track('map_tap');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(t.sent, hasLength(1));
    final body = t.sent.single;
    expect(body['platform'], 'android');
    expect(body['install_id'], isNotNull);
    expect(body['device'], {'model': 'Pixel 8', 'manufacturer': 'Google'});
    expect(body['input'], {'pointer': 7});
    expect(body['consent'], {'mode': 'user', 'ms': 2500});
    final names = [for (final e in t.events) e['name']];
    expect(names.first, 'session_start');
    expect(names.where((n) => n == 'map_tap'), hasLength(4));
    p.dispose();
  });

  test('splits into requests of at most maxPerRequest events', () async {
    final t = FakeTransport();
    final p = await make(
      t,
      MemoryAnalyticsStore(),
      config: const PipelineConfig(
        flushAt: 1000,
        maxPerRequest: 50,
        maxQueue: 1000,
      ),
    );
    for (var i = 0; i < 120; i++) {
      p.track('e', {'i': i});
    }
    await p.flush();
    expect(t.sent.length, 3);
    expect(t.sent.every((b) => (b['events']! as List).length <= 50), isTrue);
    expect(t.events, hasLength(121)); // + session_start
    final ids = {for (final e in t.events) e['event_id']};
    expect(ids, hasLength(121), reason: 'event ids are unique');
    p.dispose();
  });

  group('consent gating', () {
    test('nothing is recorded or sent before consent', () async {
      final t = FakeTransport();
      final store = MemoryAnalyticsStore();
      final p = await make(t, store, consent: ConsentRecord.unknown);
      p.track('map_tap');
      p.track('search_query', {'q': 'secret'});
      await p.flush();
      expect(p.queued, 0);
      expect(t.sent, isEmpty);
      expect(store.data.containsKey('v2a.queue'), isFalse);
      expect(store.data['queue'], isNull);
      p.dispose();
    });

    test(
      'only the two load timings wait in memory, and are kept after Allow',
      () async {
        final t = FakeTransport();
        final p = await make(
          t,
          MemoryAnalyticsStore(),
          consent: ConsentRecord.unknown,
        );
        p.track(AnalyticsEvents.appLoad, {'ms': 900});
        p.track(AnalyticsEvents.globeFirstRender, {'ms': 1800});
        p.track('map_tap');
        expect(p.queued, 0);
        await p.setConsent(
          ConsentRecord(
            ConsentStatus.granted,
            decisionMs: 3000,
            at: DateTime.now(),
          ),
        );
        await p.flush();
        final names = [for (final e in t.events) e['name']];
        expect(
          names,
          containsAll(['consent_granted', 'app_load', 'globe_first_render']),
        );
        expect(names, isNot(contains('map_tap')));
        p.dispose();
      },
    );

    test('decline drops pending data and sends nothing, ever', () async {
      final t = FakeTransport();
      final store = MemoryAnalyticsStore();
      final p = await make(t, store, consent: ConsentRecord.unknown);
      p.track(AnalyticsEvents.appLoad, {'ms': 900});
      await p.setConsent(const ConsentRecord(ConsentStatus.declined));
      p.track('map_tap');
      await p.flush();
      expect(t.sent, isEmpty);
      expect(p.queued, 0);
      expect(p.enabled, isFalse);
      p.dispose();
    });

    test('withdrawing consent clears the offline queue', () async {
      final t = FakeTransport()..next = SendResult.retry;
      final store = MemoryAnalyticsStore();
      final p = await make(t, store);
      p.track('map_tap');
      await p.flush();
      expect(store.data['queue'], isNotNull);
      await p.setConsent(const ConsentRecord(ConsentStatus.declined));
      expect(store.data['queue'], isNull);
      expect(p.queued, 0);
      p.dispose();
    });

    test('consent record round-trips', () {
      final r = ConsentRecord(
        ConsentStatus.granted,
        decisionMs: 1234,
        at: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      final back = ConsentRecord.decode(r.encode());
      expect(back.status, ConsentStatus.granted);
      expect(back.decisionMs, 1234);
      expect(ConsentRecord.decode('declined').status, ConsentStatus.declined);
      expect(ConsentRecord.decode(null).status, ConsentStatus.unknown);
      expect(ConsentRecord.decode('junk').status, ConsentStatus.unknown);
    });
  });

  group('offline queue', () {
    test(
      'failed sends are kept, persisted and delivered after a restart',
      () async {
        final store = MemoryAnalyticsStore();
        final t1 = FakeTransport()..next = SendResult.retry;
        final p1 = await make(t1, store);
        p1.track('map_tap', {'lat': 52.1});
        p1.track('search_query', {'q': 'oldenburg'});
        await p1.flush();
        expect(t1.sent, isEmpty);
        expect(p1.queued, greaterThan(0));
        expect(store.data['queue'], contains('oldenburg'));
        p1.dispose();

        // App restarted, network is back.
        final t2 = FakeTransport();
        final p2 = await make(t2, store);
        expect(p2.queued, greaterThan(0), reason: 'loaded from storage');
        await p2.flush();
        final names = [for (final e in t2.events) e['name']];
        expect(names, containsAll(['map_tap', 'search_query']));
        expect(p2.queued, 0);
        expect(store.data['queue'], isNull, reason: 'cleared after delivery');
        p2.dispose();
      },
    );

    test('rejected batches (4xx) are dropped, not retried forever', () async {
      final t = FakeTransport()..next = SendResult.drop;
      final p = await make(t, MemoryAnalyticsStore());
      p.track('map_tap');
      await p.flush();
      expect(p.queued, 0);
      p.dispose();
    });

    test('queue is capped, oldest dropped first', () async {
      final t = FakeTransport()..next = SendResult.retry;
      final p = await make(
        t,
        MemoryAnalyticsStore(),
        config: const PipelineConfig(flushAt: 100000, maxQueue: 50),
      );
      for (var i = 0; i < 80; i++) {
        p.track('e', {'i': i});
      }
      expect(p.queued, 50);
      expect(p.dropped, greaterThan(0));
      p.dispose();
    });
  });

  test(
    'page hide: session_end is recorded and the batch goes out as a beacon',
    () async {
      final t = FakeTransport()..beaconWorks = true;
      var now = DateTime(2026, 12, 9, 12);
      final p = await make(t, MemoryAnalyticsStore(), clock: () => now);
      p.track('map_tap');
      now = now.add(const Duration(seconds: 42));
      p.track('search_focus');
      now = now.add(const Duration(seconds: 3));
      p.onBackground();
      await p.flush(beacon: true);
      expect(t.sent, isEmpty);
      final events = (t.beacons.single['events']! as List)
          .cast<Map<String, Object?>>();
      final end = events.last;
      expect(end['name'], 'session_end');
      final props = end['props']! as Map;
      expect(props['last_action'], 'search_focus');
      expect(props['duration_s'], 42);
      expect(p.queued, 0);
      p.dispose();
    },
  );

  test('test marker is sent in the body', () async {
    final t = FakeTransport();
    final p = await make(t, MemoryAnalyticsStore(), test: true);
    p.track('map_tap');
    await p.flush();
    expect(t.sent.single['test'], true);
    p.dispose();
  });

  test('props are sanitised (NaN, long strings, nested objects)', () async {
    final t = FakeTransport();
    final p = await make(t, MemoryAnalyticsStore());
    p.track('e', {'nan': double.nan, 'long': 'x' * 1000, 'obj': Object()});
    await p.flush();
    final props = t.events.last['props']! as Map;
    expect(props['nan'], isNull);
    expect((props['long']! as String).length, 300);
    expect(props['obj'], isA<String>());
    p.dispose();
  });
}
