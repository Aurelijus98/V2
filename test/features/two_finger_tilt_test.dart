import 'dart:math' as math;

import 'package:aurora_globe/features/map/two_finger_tilt.dart';
import 'package:flutter_test/flutter_test.dart';

/// Two fingers 130 px apart (or [stagger] px one above the other) move
/// (dx, dy) in [steps] frames, 16 ms apart; finger B starts [lag] frames late.
({double pitch, int firstTiltStep, TiltVerdict verdict, bool heldAtEnd}) run({
  double dy = -60,
  double dx = 0,
  double spread = 0,
  int lag = 0,
  double stagger = 0,
  double firstSideways = 0,
  int steps = 12,
}) {
  final t = TiltClassifier();
  final a0 = Offset(130, 560 + stagger / 2);
  final b0 = Offset(stagger == 0 ? 260 : 230, 560 - stagger / 2);
  t
    ..down(1, a0)
    ..down(2, b0);
  var pitch = 0.0;
  var first = -1;
  TiltVerdict verdict = TiltVerdict.undecided;
  for (var i = 1; i <= steps; i++) {
    final f = i / steps;
    final g = math.max(0, (i - lag) / (steps - lag));
    final side = i == 1 ? firstSideways : 0.0;
    final time = Duration(milliseconds: 16 * i);
    final p1 = t.move(1, a0 + Offset(dx * f - spread * f + side, dy * f), time);
    final p2 = t.move(2, b0 + Offset(dx * g + spread * g - side, dy * g), time);
    if ((p1 != 0 || p2 != 0) && first < 0) first = i;
    pitch += p1 + p2;
    verdict = t.verdict;
  }
  final held = t.holdsMap;
  t
    ..up(1)
    ..up(2);
  return (
    pitch: pitch,
    firstTiltStep: first,
    verdict: verdict,
    heldAtEnd: held,
  );
}

void main() {
  test('two fingers up tilt quickly, by the whole travel, 0.5 deg/px', () {
    final r = run();
    expect(r.verdict, TiltVerdict.tilt);
    expect(r.firstTiltStep, lessThanOrEqualTo(2));
    expect(r.pitch, closeTo(30, 0.01));
    expect(r.heldAtEnd, isTrue); // the map does not pan meanwhile
  });

  test('two fingers down tilt back', () {
    expect(run(dy: 60).pitch, closeTo(-30, 0.01));
  });

  test('25 degrees off vertical still tilts, 40 does not', () {
    final t25 = 60 * math.tan(25 * math.pi / 180);
    final t40 = 60 * math.tan(40 * math.pi / 180);
    expect(run(dx: t25).verdict, TiltVerdict.tilt);
    expect(run(dx: t40).verdict, TiltVerdict.other);
  });

  test('a sideways first jitter and a late second finger still tilt', () {
    expect(run(firstSideways: 4).verdict, TiltVerdict.tilt);
    expect(run(firstSideways: 6).verdict, TiltVerdict.tilt);
    expect(run(lag: 3).verdict, TiltVerdict.tilt);
    expect(run(lag: 2).verdict, TiltVerdict.tilt);
  });

  test('fingers staggered up to ~55 degrees still tilt', () {
    expect(run(stagger: 110).verdict, TiltVerdict.tilt);
  });

  test(
    'pinch, sideways pan and opposite moves never tilt, and free the map',
    () {
      for (final r in [
        run(dy: -8, spread: 30),
        run(dy: 0, dx: 70),
        run(stagger: 300),
      ]) {
        expect(r.verdict, TiltVerdict.other);
        expect(r.pitch, 0);
        expect(r.heldAtEnd, isFalse);
      }
      expect(
        TiltClassifier.decide(
          const Offset(0, -8),
          const Offset(0, 8),
          200,
          216,
          Duration.zero,
        ),
        TiltVerdict.other,
      );
    },
  );

  test('the verdict waits a few pixels and then never flips', () {
    expect(
      TiltClassifier.decide(
        const Offset(1, -4),
        const Offset(0, -4),
        130,
        130,
        Duration.zero,
      ),
      TiltVerdict.undecided,
    );
    final t = TiltClassifier()
      ..down(1, const Offset(100, 500))
      ..down(2, const Offset(230, 500));
    t
      ..move(1, const Offset(100, 490), const Duration(milliseconds: 16))
      ..move(2, const Offset(230, 490), const Duration(milliseconds: 16));
    expect(t.verdict, TiltVerdict.tilt);
    // Now a big pinch: still a tilt until the fingers lift.
    t
      ..move(1, const Offset(40, 470), const Duration(milliseconds: 32))
      ..move(2, const Offset(300, 470), const Duration(milliseconds: 32));
    expect(t.verdict, TiltVerdict.tilt);
    t.up(1);
    expect(t.verdict, TiltVerdict.undecided);
    expect(t.holdsMap, isFalse);
  });

  test('one finger alone is never held or tilted', () {
    final t = TiltClassifier()..down(1, const Offset(100, 500));
    expect(t.holdsMap, isFalse);
    expect(
      t.move(1, const Offset(100, 400), const Duration(milliseconds: 16)),
      0,
    );
  });

  test('a third finger makes an undecided gesture a pinch', () {
    final t = TiltClassifier()
      ..down(1, const Offset(100, 500))
      ..down(2, const Offset(230, 500))
      ..down(3, const Offset(160, 600));
    expect(t.verdict, TiltVerdict.other);
  });
}
