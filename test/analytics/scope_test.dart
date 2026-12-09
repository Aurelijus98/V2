import 'package:aurora_globe/core/analytics/consent.dart';
import 'package:aurora_globe/core/analytics/detectors.dart';
import 'package:aurora_globe/core/analytics/runtime.dart';
import 'package:aurora_globe/core/analytics/store.dart';
import 'package:aurora_globe/core/analytics/transport.dart';
import 'package:aurora_globe/features/analytics/analytics_scope.dart';
import 'package:aurora_globe/features/map/analytics_map_bridge.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Transport extends EventTransport {
  final bodies = <String>[];
  @override
  Future<SendResult> send(String json) async {
    bodies.add(json);
    return SendResult.ok;
  }
}

void main() {
  final mapKey = GlobalKey();

  setUp(() {
    AnalyticsRuntime.current.value = null;
  });

  testWidgets(
    'taps on the map, buttons and rage taps reach the pipeline after consent',
    (tester) async {
      final transport = _Transport();
      final store = MemoryAnalyticsStore();
      await tester.runAsync(
        () => AnalyticsRuntime.start(
          enabled: true,
          store: store,
          transport: transport,
        ),
      );
      final rt = AnalyticsRuntime.instance!;
      final bridge = AnalyticsMapBridge.instance
        ..probe = MapProbe(
          box: () => mapKey.currentContext!.findRenderObject() as RenderBox,
          camera: () => const CameraSample(lat: 50, lng: 4, zoom: 2),
          isGlobe: () => true,
          tapAt: (p) => (lat: 50.0, lng: 4.0, hit: 'globe', reacted: false),
        );
      addTearDown(() => bridge.probe = null);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) => AnalyticsScope(child: child!),
            home: Scaffold(
              body: Stack(
                children: [
                  Positioned.fill(
                    child: ColoredBox(
                      key: mapKey,
                      color: const Color(0xFF000010),
                    ),
                  ),
                  Positioned(
                    left: 10,
                    top: 10,
                    child: Semantics(
                      button: true,
                      label: 'My location',
                      child: GestureDetector(
                        onTap: () {},
                        child: const ColoredBox(
                          color: Color(0xFF202020),
                          child: SizedBox(width: 60, height: 60),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      // The consent card is showing; nothing is recorded yet.
      expect(find.text('Allow'), findsOneWidget);
      await tester.tapAt(const Offset(300, 300));
      await tester.pump(const Duration(milliseconds: 100));
      expect(rt.pipeline.queued, 0, reason: 'nothing before consent');

      await tester.tap(find.text('Allow'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      expect(rt.consent.value, ConsentStatus.granted);

      final before = rt.pipeline.queued;
      await tester.tapAt(const Offset(300, 300)); // map
      await tester.tap(find.bySemanticsLabel('My location')); // button
      for (var i = 0; i < 3; i++) {
        await tester.tapAt(const Offset(500, 100)); // rage
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(rt.pipeline.queued, greaterThan(before));
      await tester.runAsync(() => rt.pipeline.flush());
      final all = transport.bodies.join();
      for (final name in [
        'consent_granted',
        'map_tap',
        'button_tap',
        'rage_tap',
      ]) {
        expect(all, contains('"name":"$name"'), reason: name);
      }
      expect(all, contains('"id":"My location"'));
      expect(
        all,
        isNot(contains('Allow analytics')),
        reason: 'the consent buttons themselves are not tracked',
      );
      rt.pipeline.dispose();
    },
  );
}
