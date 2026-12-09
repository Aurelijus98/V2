import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// What a two-finger touch turned out to be.
enum TiltVerdict {
  /// Fewer than two fingers, or not enough travel to tell yet.
  undecided,

  /// Both fingers move vertically together: tilt, for the whole gesture.
  tilt,

  /// A pinch, twist or two-finger pan: left to the map, for the whole gesture.
  other,
}

/// Decides, once per gesture, whether two fingers tilt the map.
///
/// The map's own detector needs both fingers 10 px up or down before it
/// tilts, rejects the gesture for good on early jitter, and pans the map
/// meanwhile, so on phones a tilt often turned into a pan. Here: from 6 px
/// of travel the whole movement is judged (both fingers within ~30 degrees
/// of vertical, the same way, finger distance nearly unchanged) and a tilt
/// locks at once; anything else is only called a pinch or pan by 14 px (at
/// once for a clear pinch), and the verdict holds until the fingers lift.
class TiltClassifier {
  static const double lockPx = 6;
  static const double decidePx = 14; // "not a tilt" is only said by then
  static const double minEachPx = 2.5;
  static const Duration secondFingerGrace = Duration(milliseconds: 140);
  static const double degreesPerPixel = 0.5; // as MapLibre GL JS
  static final double _tanAverage = math.tan(30 * math.pi / 180);
  static final double _tanEach = math.tan(40 * math.pi / 180);
  static final double _tanStacked = math.tan(60 * math.pi / 180);
  static const double _spread = 0.35;
  static const double _spreadPx = 10;
  static const double _pinchPx = 16; // fingers this much apart: a pinch now

  final Map<int, Offset> _now = <int, Offset>{};
  final Map<int, Offset> _start = <int, Offset>{};
  final Map<int, Offset> _last = <int, Offset>{};
  final Set<int> _moved = <int>{};
  Duration? _firstMove;
  TiltVerdict _verdict = TiltVerdict.undecided;

  TiltVerdict get verdict => _verdict;

  /// Two fingers are down and the gesture is not (yet) a pinch or pan: the
  /// map should hold its own two-finger pan and zoom.
  bool get holdsMap => _now.length == 2 && _verdict != TiltVerdict.other;

  void down(int pointer, Offset position) {
    _now[pointer] = position;
    if (_now.length == 2) {
      _start
        ..clear()
        ..addAll(_now);
      _last
        ..clear()
        ..addAll(_now);
      _firstMove = null;
      _moved.clear();
      final [a, b] = _now.values.toList();
      final d = a - b;
      _verdict = d.dy.abs() <= _tanStacked * d.dx.abs()
          ? TiltVerdict.undecided
          : TiltVerdict.other;
    } else if (_now.length > 2 && _verdict == TiltVerdict.undecided) {
      _verdict = TiltVerdict.other;
    }
  }

  /// A finger moved; returns the pitch change in degrees (0 when not
  /// tilting). Positive tilts further (fingers moving up).
  double move(int pointer, Offset position, Duration time) {
    if (!_now.containsKey(pointer)) return 0;
    _now[pointer] = position;
    if (_now.length != 2 || _start.length != 2) return 0;
    if (_verdict == TiltVerdict.other) return 0;
    if (_verdict == TiltVerdict.undecided) {
      final ids = _start.keys.toList();
      final a = _now[ids[0]]! - _start[ids[0]]!;
      final b = _now[ids[1]]! - _start[ids[1]]!;
      if (_firstMove == null && math.max(a.distance, b.distance) >= 2) {
        _firstMove = time;
      }
      final waited = _firstMove == null ? Duration.zero : time - _firstMove!;
      // Fingers report one at a time: judge once both have reported (or the
      // other is late), so one finger a frame ahead never looks like a pinch.
      _moved.add(pointer);
      if (_moved.length < 2 && waited < secondFingerGrace) return 0;
      _moved.clear();
      final d0 = (_start[ids[0]]! - _start[ids[1]]!).distance;
      final d1 = (_now[ids[0]]! - _now[ids[1]]!).distance;
      final v = decide(a, b, d0, d1, waited);
      if (v == TiltVerdict.undecided) return 0;
      _verdict = v;
      if (v == TiltVerdict.other) return 0;
      // Tilt by the travel made while deciding, too.
      final dy = (a.dy + b.dy) / 2;
      _last
        ..clear()
        ..addAll(_now);
      return -dy * degreesPerPixel;
    }
    final prev = _last[pointer] ?? position;
    _last[pointer] = position;
    // Each finger counts half: both together tilt by their mean.
    return -(position.dy - prev.dy) / 2 * degreesPerPixel;
  }

  void up(int pointer) {
    _now.remove(pointer);
    if (_now.length < 2) {
      _start.clear();
      _last.clear();
      _firstMove = null;
      _moved.clear();
      _verdict = TiltVerdict.undecided;
    }
  }

  /// The verdict for finger travels [a] and [b] since the second finger
  /// went down, the finger distance then ([d0]) and now ([d1]), and the time
  /// since the first movement.
  @visibleForTesting
  static TiltVerdict decide(
    Offset a,
    Offset b,
    double d0,
    double d1,
    Duration waited,
  ) {
    final ma = a.distance, mb = b.distance;
    final most = math.max(ma, mb);
    if (most < lockPx) return TiltVerdict.undecided;
    // Not a tilt by the shape alone: still wait while the travel is short,
    // as touch slop and a late finger make the first pixels noisy.
    final sure = most >= decidePx;
    if (math.min(ma, mb) < minEachPx) {
      return waited < secondFingerGrace || !sure
          ? TiltVerdict.undecided
          : TiltVerdict.other;
    }
    // Clearly a pinch: fingers apart or together, or opposite ways.
    if (a.dy * b.dy < 0 && math.min(a.dy.abs(), b.dy.abs()) >= minEachPx) {
      return TiltVerdict.other;
    }
    final spread = (d1 - d0).abs();
    if (spread > _pinchPx) return TiltVerdict.other;
    if (spread > math.max(_spread * (ma + mb) / 2, _spreadPx)) {
      return sure ? TiltVerdict.other : TiltVerdict.undecided;
    }
    bool vertical(Offset v, double tan) => v.dx.abs() <= tan * v.dy.abs();
    final mean = (a + b) / 2;
    final tilts =
        a.dy * b.dy > 0 &&
        vertical(mean, _tanAverage) &&
        vertical(a, _tanEach) &&
        vertical(b, _tanEach);
    if (!tilts) return sure ? TiltVerdict.other : TiltVerdict.undecided;
    return TiltVerdict.tilt;
  }
}

/// Watches raw touches over the map (a [Listener], so it never competes with
/// the map's own recognizers) and tilts through [onPitchBy]. [holding] is
/// true while the map should not pan or zoom with two fingers: while the
/// gesture is undecided or a tilt.
class TwoFingerTilt extends StatefulWidget {
  const TwoFingerTilt({
    super.key,
    required this.onPitchBy,
    required this.holding,
    required this.child,
  });

  final ValueChanged<double> onPitchBy;
  final ValueNotifier<bool> holding;
  final Widget child;

  @override
  State<TwoFingerTilt> createState() => _TwoFingerTiltState();
}

class _TwoFingerTiltState extends State<TwoFingerTilt> {
  final TiltClassifier _tilt = TiltClassifier();

  void _sync() => widget.holding.value = _tilt.holdsMap;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        if (e.kind != PointerDeviceKind.touch) return;
        _tilt.down(e.pointer, e.localPosition);
        _sync();
      },
      onPointerMove: (e) {
        if (e.kind != PointerDeviceKind.touch) return;
        final pitch = _tilt.move(e.pointer, e.localPosition, e.timeStamp);
        _sync();
        if (pitch != 0) widget.onPitchBy(pitch);
      },
      onPointerUp: (e) {
        _tilt.up(e.pointer);
        _sync();
      },
      onPointerCancel: (e) {
        _tilt.up(e.pointer);
        _sync();
      },
      child: widget.child,
    );
  }
}
