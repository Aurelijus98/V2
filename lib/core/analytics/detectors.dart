import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Offset;

/// 3 or more taps within [window] in a small radius = someone is angry at
/// something that does not respond. Fires once per burst.
class RageTapDetector {
  RageTapDetector({
    this.minTaps = 3,
    this.window = const Duration(seconds: 1),
    this.radius = 48,
  });

  final int minTaps;
  final Duration window;

  /// Logical pixels.
  final double radius;

  final List<({DateTime at, Offset pos})> _taps = [];

  /// Returns the tap count when this tap completes a rage burst, else null.
  int? add(DateTime at, Offset pos) {
    _taps.removeWhere((t) => at.difference(t.at) > window);
    // Only taps close to this one count.
    _taps.removeWhere((t) => (t.pos - pos).distance > radius);
    _taps.add((at: at, pos: pos));
    if (_taps.length >= minTaps) {
      final n = _taps.length;
      _taps.clear();
      return n;
    }
    return null;
  }
}

/// A camera reading from either renderer (space globe or MapLibre).
class CameraSample {
  const CameraSample({
    required this.lat,
    required this.lng,
    required this.zoom,
    this.pitch = 0,
    this.bearing = 0,
  });

  final double lat;
  final double lng;
  final double zoom;
  final double pitch;
  final double bearing;

  CameraSample copyWith({double? pitch, double? bearing}) => CameraSample(
    lat: lat,
    lng: lng,
    zoom: zoom,
    pitch: pitch ?? this.pitch,
    bearing: bearing ?? this.bearing,
  );
}

double _angleDiff(double a, double b) {
  final d = (a - b) % 360;
  return (d > 180 ? d - 360 : d).abs();
}

/// One event per gesture: debounces a stream of user-driven camera changes and
/// reports what changed (pan / zoom / pitch / rotate) with start and end values.
class GestureSummarizer {
  GestureSummarizer({
    required this.onSummary,
    this.debounce = const Duration(milliseconds: 350),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final void Function(Map<String, Object?> props) onSummary;
  final Duration debounce;
  final DateTime Function() _clock;

  CameraSample? _last;
  CameraSample? _start;
  CameraSample? _end;
  DateTime? _startedAt;
  String _view = 'map';
  Timer? _timer;

  /// Feed every camera reading. [user] is true while a finger / wheel drives it.
  void observe(CameraSample cam, {required bool user, String view = 'map'}) {
    if (user) {
      _start ??= _last ?? cam;
      _startedAt ??= _clock();
      _end = cam;
      _view = view;
      _timer?.cancel();
      _timer = Timer(debounce, flush);
    }
    _last = cam;
  }

  /// Ends the gesture now (also called by the debounce timer).
  void flush() {
    _timer?.cancel();
    final s = _start, e = _end;
    if (s != null && e != null) {
      final kinds = <String>[];
      final dLat = e.lat - s.lat;
      final dLng = (e.lng - s.lng + 540) % 360 - 180;
      if (math.sqrt(dLat * dLat + dLng * dLng) > 0.0005) kinds.add('pan');
      if ((e.zoom - s.zoom).abs() > 0.05) kinds.add('zoom');
      if ((e.pitch - s.pitch).abs() > 1) kinds.add('pitch');
      if (_angleDiff(e.bearing, s.bearing) > 2) kinds.add('rotate');
      if (kinds.isNotEmpty) {
        double r(double v) => double.parse(v.toStringAsFixed(2));
        onSummary({
          'kind': kinds.join('+'),
          'view': _view,
          'zoom_start': r(s.zoom),
          'zoom_end': r(e.zoom),
          'pitch_start': r(s.pitch),
          'pitch_end': r(e.pitch),
          'bearing_start': r(s.bearing),
          'bearing_end': r(e.bearing),
          'lat': double.parse(e.lat.toStringAsFixed(3)),
          'lng': double.parse(e.lng.toStringAsFixed(3)),
          'duration_ms': _clock().difference(_startedAt!).inMilliseconds,
        });
      }
    }
    _start = _end = null;
    _startedAt = null;
  }

  void dispose() => _timer?.cancel();
}
