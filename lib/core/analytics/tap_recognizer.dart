import 'dart:ui' show Offset;

/// Decides, from raw pointer down/up samples, whether a pointer made a tap
/// (short, barely moved). Pure; the app-wide listener feeds it.
class TapRecognizer {
  TapRecognizer({
    this.maxDuration = const Duration(milliseconds: 450),
    this.slop = 20,
  });

  final Duration maxDuration;
  final double slop;

  final Map<int, ({DateTime at, Offset pos, bool moved})> _down = {};

  int get activePointers => _down.length;

  /// Registers a pointer. Returns true when a DIFFERENT pointer is already
  /// down (multi-touch). A pointer whose "up" never arrived (it can happen
  /// with browser accessibility overlays) is forgotten after 15 s, and the
  /// same pointer id going down again simply replaces its old entry.
  bool down(int id, DateTime at, Offset pos) {
    _down.removeWhere((k, v) => at.difference(v.at) > _stale);
    final other = _down.keys.any((k) => k != id);
    _down[id] = (at: at, pos: pos, moved: false);
    return other;
  }

  static const Duration _stale = Duration(seconds: 15);

  void move(int id, Offset pos) {
    final d = _down[id];
    if (d == null || d.moved) return;
    if ((pos - d.pos).distance > slop) {
      _down[id] = (at: d.at, pos: d.pos, moved: true);
    }
  }

  /// True when the pointer that just went up made a tap, and it was the only
  /// finger down (a multi-finger gesture is never a tap).
  bool up(int id, DateTime at, Offset pos, {bool multiTouchSeen = false}) {
    final d = _down.remove(id);
    if (d == null || d.moved || multiTouchSeen) return false;
    return at.difference(d.at) <= maxDuration && (pos - d.pos).distance <= slop;
  }

  void cancel(int id) => _down.remove(id);
}
