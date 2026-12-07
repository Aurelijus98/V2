import 'dart:async';

import 'package:aurora_globe/core/async/latest_only_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('drops intermediate values while a call is in flight', () async {
    final executed = <int>[];
    final gates = <Completer<void>>[];
    final runner = LatestOnlyRunner<int>((v) {
      executed.add(v);
      final gate = Completer<void>();
      gates.add(gate);
      return gate.future;
    });

    for (var i = 0; i < 100; i++) {
      runner.submit(i);
    }
    expect(executed, [0]);
    expect(runner.isBusy, isTrue);

    gates.last.complete();
    await Future<void>.delayed(Duration.zero);
    expect(executed, [0, 99]);

    gates.last.complete();
    await Future<void>.delayed(Duration.zero);
    expect(runner.isBusy, isFalse);
    expect(executed, [0, 99]);
  });

  test('a failing task does not wedge the runner', () async {
    final executed = <int>[];
    final runner = LatestOnlyRunner<int>((v) async {
      executed.add(v);
      if (v == 1) throw StateError('boom');
    });
    runner.submit(1);
    await Future<void>.delayed(Duration.zero);
    runner.submit(2);
    await Future<void>.delayed(Duration.zero);
    expect(executed, [1, 2]);
  });

  test('throttler fires leading and trailing edges only', () async {
    final fired = <int>[];
    final throttle = Throttler<int>(
      const Duration(milliseconds: 40),
      fired.add,
    );
    for (var i = 0; i < 10; i++) {
      throttle(i);
    }
    expect(fired, [0]);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(fired, [0, 9]);
    throttle.dispose();
  });
}
