import 'package:aurora_globe/core/analytics/detectors.dart';
import 'package:aurora_globe/core/analytics/tap_recognizer.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('rage taps', () {
    final t0 = DateTime(2026, 1, 1, 12);
    test('3 quick taps in one spot fire once', () {
      final d = RageTapDetector();
      expect(d.add(t0, const Offset(100, 100)), isNull);
      expect(
        d.add(t0.add(const Duration(milliseconds: 300)), const Offset(104, 98)),
        isNull,
      );
      expect(
        d.add(t0.add(const Duration(milliseconds: 600)), const Offset(96, 103)),
        3,
      );
      // The burst was consumed; the next tap starts over.
      expect(
        d.add(
          t0.add(const Duration(milliseconds: 700)),
          const Offset(100, 100),
        ),
        isNull,
      );
    });
    test('slow taps do not count', () {
      final d = RageTapDetector();
      d.add(t0, const Offset(10, 10));
      d.add(t0.add(const Duration(milliseconds: 700)), const Offset(10, 10));
      expect(
        d.add(t0.add(const Duration(milliseconds: 1400)), const Offset(10, 10)),
        isNull,
      );
    });
    test('taps in different places do not count', () {
      final d = RageTapDetector();
      d.add(t0, const Offset(10, 10));
      d.add(t0.add(const Duration(milliseconds: 200)), const Offset(300, 10));
      expect(
        d.add(t0.add(const Duration(milliseconds: 400)), const Offset(10, 300)),
        isNull,
      );
    });
    test('four fast taps report the burst size once reached', () {
      final d = RageTapDetector(minTaps: 4);
      for (var i = 0; i < 3; i++) {
        expect(
          d.add(t0.add(Duration(milliseconds: i * 100)), const Offset(5, 5)),
          isNull,
        );
      }
      expect(
        d.add(t0.add(const Duration(milliseconds: 300)), const Offset(5, 5)),
        4,
      );
    });
  });

  group('gesture summaries', () {
    test('one event per gesture with start and end values', () {
      fakeAsync((async) {
        final out = <Map<String, Object?>>[];
        final g = GestureSummarizer(onSummary: out.add);
        g.observe(const CameraSample(lat: 52, lng: 5, zoom: 3), user: false);
        for (var i = 1; i <= 10; i++) {
          g.observe(
            CameraSample(lat: 52, lng: 5, zoom: 3 + i * 0.2, pitch: i * 4.0),
            user: true,
            view: 'map',
          );
          async.elapse(const Duration(milliseconds: 16));
        }
        expect(out, isEmpty, reason: 'still debouncing');
        async.elapse(const Duration(milliseconds: 400));
        expect(out, hasLength(1));
        final e = out.single;
        expect(e['kind'], 'zoom+pitch');
        expect(e['zoom_start'], 3.0);
        expect(e['zoom_end'], 5.0);
        expect(e['pitch_start'], 0.0);
        expect(e['pitch_end'], 40.0);
        expect(e['view'], 'map');
        // A second gesture is a second event.
        g.observe(
          const CameraSample(lat: 52, lng: 5, zoom: 5, pitch: 40),
          user: true,
        );
        g.observe(
          const CameraSample(lat: 53, lng: 6, zoom: 5, pitch: 40),
          user: true,
        );
        async.elapse(const Duration(milliseconds: 400));
        expect(out, hasLength(2));
        expect(out.last['kind'], 'pan');
      });
    });
    test('programmatic camera moves are not gestures', () {
      fakeAsync((async) {
        final out = <Map<String, Object?>>[];
        final g = GestureSummarizer(onSummary: out.add);
        g.observe(const CameraSample(lat: 0, lng: 0, zoom: 1), user: false);
        g.observe(const CameraSample(lat: 10, lng: 10, zoom: 4), user: false);
        async.elapse(const Duration(seconds: 2));
        expect(out, isEmpty);
      });
    });
    test('tiny jitter and rotation across 360 are classified correctly', () {
      fakeAsync((async) {
        final out = <Map<String, Object?>>[];
        final g = GestureSummarizer(onSummary: out.add);
        g.observe(
          const CameraSample(lat: 1, lng: 1, zoom: 5, bearing: 359),
          user: false,
        );
        g.observe(
          const CameraSample(lat: 1, lng: 1, zoom: 5.01, bearing: 359.5),
          user: true,
        );
        async.elapse(const Duration(seconds: 1));
        expect(out, isEmpty, reason: 'below thresholds');
        g.observe(
          const CameraSample(lat: 1, lng: 1, zoom: 5, bearing: 359),
          user: true,
        );
        g.observe(
          const CameraSample(lat: 1, lng: 1, zoom: 5, bearing: 12),
          user: true,
        );
        async.elapse(const Duration(seconds: 1));
        expect(out.single['kind'], 'rotate');
      });
    });
  });

  group('tap recognizer', () {
    final t0 = DateTime(2026, 1, 1);
    test('short, still press is a tap', () {
      final r = TapRecognizer()..down(1, t0, const Offset(10, 10));
      expect(
        r.up(
          1,
          t0.add(const Duration(milliseconds: 120)),
          const Offset(12, 11),
        ),
        isTrue,
      );
    });
    test(
      'a pointer that never came up does not turn later taps into multi-touch',
      () {
        final r = TapRecognizer();
        expect(r.down(1, t0, const Offset(1, 1)), isFalse);
        // No "up" for pointer 1. The same pointer id goes down again.
        expect(
          r.down(1, t0.add(const Duration(seconds: 3)), const Offset(5, 5)),
          isFalse,
        );
        expect(
          r.up(
            1,
            t0.add(const Duration(seconds: 3, milliseconds: 80)),
            const Offset(5, 5),
          ),
          isTrue,
        );
        // A stale entry under another id expires after 15 s.
        r.down(7, t0, const Offset(0, 0));
        expect(
          r.down(8, t0.add(const Duration(seconds: 20)), const Offset(0, 0)),
          isFalse,
        );
        // Two live fingers are multi-touch.
        expect(
          r.down(9, t0.add(const Duration(seconds: 20)), const Offset(0, 0)),
          isTrue,
        );
      },
    );
    test('drag, long press and multi-touch are not taps', () {
      final r = TapRecognizer()..down(1, t0, const Offset(10, 10));
      r.move(1, const Offset(80, 10));
      expect(
        r.up(
          1,
          t0.add(const Duration(milliseconds: 100)),
          const Offset(10, 10),
        ),
        isFalse,
      );
      r.down(2, t0, const Offset(0, 0));
      expect(
        r.up(2, t0.add(const Duration(seconds: 1)), const Offset(0, 0)),
        isFalse,
      );
      r.down(3, t0, const Offset(0, 0));
      expect(
        r.up(
          3,
          t0.add(const Duration(milliseconds: 50)),
          const Offset(0, 0),
          multiTouchSeen: true,
        ),
        isFalse,
      );
    });
  });
}
