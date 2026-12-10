import 'package:aurora_globe/core/analytics/analytics.dart';
import 'package:aurora_globe/core/analytics/detectors.dart';
import 'package:aurora_globe/features/analytics/consent_card.dart';
import 'package:aurora_globe/features/map/analytics_map_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  MapProbe probe({bool globe = true}) => MapProbe(
    box: () => null,
    camera: () => const CameraSample(lat: 52.12345, lng: 5.98765, zoom: 2.5),
    isGlobe: () => globe,
    tapAt: (p) => p.dx < 50
        ? (lat: null, lng: null, hit: null, reacted: false)
        : p.dx < 100
        ? (lat: 52.12345, lng: 5.98765, hit: 'globe', reacted: false)
        : (lat: 10.0, lng: 20.0, hit: 'moon', reacted: true),
  );

  test(
    'globe taps: hit, moon, dead tap, coordinates rounded to 3 decimals',
    () {
      final rec = RecordingAnalytics();
      final b = AnalyticsMapBridge(sink: rec)..probe = probe();
      b.globeTap(const Offset(70, 10));
      b.globeTap(const Offset(300, 10));
      b.globeTap(const Offset(10, 300));
      expect(rec.names, ['map_tap', 'map_tap', 'dead_tap']);
      expect(rec.events[0].props['lat'], 52.123);
      expect(rec.events[0].props['lng'], 5.988);
      expect(rec.events[0].props['hit'], 'globe');
      expect(rec.events[0].props['view'], 'globe');
      expect(rec.events[1].props['hit'], 'moon');
      expect(rec.events[1].props['reacted'], true);
      expect(rec.events[2].props.containsKey('lat'), isFalse);
    },
  );

  test('three quick taps in one spot add a rage_tap', () {
    final rec = RecordingAnalytics();
    final b = AnalyticsMapBridge(sink: rec)..probe = probe();
    for (var i = 0; i < 3; i++) {
      b.globeTap(const Offset(10, 10));
    }
    expect(rec.names, ['dead_tap', 'dead_tap', 'dead_tap', 'rage_tap']);
    expect(rec.events.last.props['taps'], 3);
  });

  test('globe taps are ignored while the close-up map is shown', () {
    final rec = RecordingAnalytics();
    final b = AnalyticsMapBridge(sink: rec)..probe = probe(globe: false);
    b.globeTap(const Offset(70, 10));
    expect(rec.events, isEmpty);
  });

  testWidgets('consent card offers Allow and Decline', (tester) async {
    final choices = <bool>[];
    var shown = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800)),
          child: Theme(
            data: ThemeData.dark(),
            child: Stack(
              children: [
                ConsentCard(onDecision: choices.add, onShown: () => shown++),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(shown, 1);
    expect(find.text('Allow'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);
    await tester.tap(find.text('Decline'));
    await tester.tap(find.text('Allow'));
    expect(choices, [false, true]);
  });
}
