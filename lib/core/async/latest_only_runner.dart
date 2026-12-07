import 'dart:async';

import 'package:flutter/foundation.dart';

/// In-flight guard for expensive asynchronous calls (e.g. Dart → native
/// platform-channel round trips).
///
/// * At most one task runs at a time.
/// * Values submitted while a task is running are not queued: only the most
///   recent one is kept, and it runs as soon as the current task finishes.
///
/// Scrubbing a slider at 120 Hz therefore results in a steady stream of
/// "latest state" updates paced by the native side, never a backlog.
class LatestOnlyRunner<T> {
  LatestOnlyRunner(this._task, {this.debugLabel = 'LatestOnlyRunner'});

  final Future<void> Function(T value) _task;
  final String debugLabel;

  bool _inFlight = false;
  bool _hasPending = false;
  T? _pending;
  bool _disposed = false;

  bool get isBusy => _inFlight;

  void submit(T value) {
    if (_disposed) return;
    if (_inFlight) {
      _pending = value;
      _hasPending = true;
      return;
    }
    unawaited(_run(value));
  }

  Future<void> _run(T value) async {
    _inFlight = true;
    try {
      await _task(value);
    } catch (error, stack) {
      debugPrint('[$debugLabel] task failed: $error\n$stack');
    } finally {
      _inFlight = false;
      if (_hasPending && !_disposed) {
        final next = _pending as T;
        _hasPending = false;
        _pending = null;
        unawaited(_run(next));
      }
    }
  }

  void dispose() {
    _disposed = true;
    _hasPending = false;
    _pending = null;
  }
}

/// Leading + trailing edge throttle: the first call runs immediately, calls
/// within [interval] are collapsed, and the last one always runs.
class Throttler<T> {
  Throttler(this.interval, this._action);

  final Duration interval;
  final void Function(T value) _action;

  final Stopwatch _clock = Stopwatch();
  Timer? _trailing;
  T? _latest;

  void call(T value) {
    _latest = value;
    if (!_clock.isRunning || _clock.elapsed >= interval) {
      _fire();
      return;
    }
    _trailing ??= Timer(interval - _clock.elapsed, _fire);
  }

  /// Runs any pending trailing call now.
  void flush() {
    if (_trailing != null) _fire();
  }

  void _fire() {
    _trailing?.cancel();
    _trailing = null;
    _clock
      ..reset()
      ..start();
    final value = _latest as T;
    _action(value);
  }

  void dispose() {
    _trailing?.cancel();
    _trailing = null;
  }
}
