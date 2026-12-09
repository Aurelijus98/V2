import 'package:aurora_globe/core/analytics/identity.dart';
import 'package:aurora_globe/core/analytics/session.dart';
import 'package:aurora_globe/core/analytics/store.dart';
import 'package:aurora_globe/core/analytics/ua.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('sessions', () {
    test('30 min inactivity ends a session and starts a new one', () {
      var n = 0;
      final s = SessionTracker(newId: () => 'sess${n++}xxxxxx');
      var now = DateTime(2026, 1, 1, 10);
      final first = s.onEvent(now, 'map_tap');
      expect(first.map((e) => e.name), ['session_start']);
      final id1 = s.id;
      now = now.add(const Duration(minutes: 10));
      expect(s.onEvent(now, 'search_focus'), isEmpty);
      expect(s.id, id1);
      now = now.add(const Duration(minutes: 31));
      final after = s.onEvent(now, 'map_tap');
      expect(after.map((e) => e.name), ['session_end', 'session_start']);
      expect(after.first.props['reason'], 'timeout');
      expect(after.first.props['last_action'], 'search_focus');
      expect(after.first.props['duration_s'], 600);
      expect(s.id, isNot(id1));
    });
    test('background ends the session; a quick return resumes it', () {
      final s = SessionTracker(newId: () => 'abcdefgh12');
      var now = DateTime(2026, 1, 1, 10);
      s.onEvent(now, 'map_tap');
      now = now.add(const Duration(minutes: 2));
      final end = s.onBackground(now)!;
      expect(end.name, 'session_end');
      expect(end.props['reason'], 'background');
      expect(s.onBackground(now), isNull, reason: 'only once');
      now = now.add(const Duration(minutes: 5));
      final back = s.onEvent(now, 'map_tap');
      expect(back.map((e) => e.name), ['session_resume']);
    });
    test('returning after the timeout starts a new session', () {
      var n = 0;
      final s = SessionTracker(newId: () => 'sess${n++}xxxxxx');
      var now = DateTime(2026, 1, 1, 10);
      s.onEvent(now, 'map_tap');
      s.onBackground(now.add(const Duration(seconds: 5)));
      now = now.add(const Duration(hours: 2));
      expect(s.onEvent(now, 'map_tap').map((e) => e.name), ['session_start']);
    });
  });

  group('identity', () {
    test('anon id is random, stable and capped to the device; install id is Android only', () async {
      final store = MemoryAnalyticsStore();
      final a = await AnalyticsIdentity.load(store, isAndroid: true);
      final b = await AnalyticsIdentity.load(store, isAndroid: true);
      expect(a.anonId, b.anonId);
      expect(a.installId, b.installId);
      expect(a.installTime, b.installTime);
      expect(a.anonId.length, greaterThanOrEqualTo(8));
      expect(a.installId, isNotNull);

      final web = await AnalyticsIdentity.load(
        MemoryAnalyticsStore(),
        isAndroid: false,
      );
      expect(web.installId, isNull);
    });
    test('a reinstall (empty storage) is a new install', () async {
      final a = await AnalyticsIdentity.load(
        MemoryAnalyticsStore(),
        isAndroid: true,
      );
      final b = await AnalyticsIdentity.load(
        MemoryAnalyticsStore(),
        isAndroid: true,
      );
      expect(a.installId, isNot(b.installId));
      expect(a.anonId, isNot(b.anonId));
    });
  });

  group('user agent parsing', () {
    test('Android Chrome', () {
      final r = parseUserAgent(
        'Mozilla/5.0 (Linux; Android 14; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
      );
      expect(r.browser, 'Chrome 131');
      expect(r.os, 'Android');
      expect(r.osVersion, '14');
    });
    test('iPhone Safari, desktop Firefox, Edge, headless', () {
      expect(
        parseUserAgent(
          'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Mobile/15E148 Safari/604.1',
        ),
        (browser: 'Safari 17', os: 'iOS', osVersion: '17.4'),
      );
      expect(
        parseUserAgent(
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:128.0) Gecko/20100101 Firefox/128.0',
        ).browser,
        'Firefox 128',
      );
      expect(
        parseUserAgent(
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/130.0.0.0 Safari/537.36 Edg/130.0.0.0',
        ).browser,
        'Edge 130',
      );
      expect(
        parseUserAgent(
          'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 HeadlessChrome/131.0.0.0 Safari/537.36',
        ).browser,
        'HeadlessChrome 131',
      );
    });
  });
}
