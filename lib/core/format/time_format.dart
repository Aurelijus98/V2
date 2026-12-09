/// Allocation-light, locale-independent time formatting for the HUD.
abstract final class TimeFormat {
  static const List<String> _weekdaysEn = <String>[
    'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun', //
  ];

  /// `HH:mm:ss`
  static String hms(DateTime t) =>
      '${_pad2(t.hour)}:${_pad2(t.minute)}:${_pad2(t.second)}';

  /// `HH:mm`
  static String hm(DateTime t) => '${_pad2(t.hour)}:${_pad2(t.minute)}';

  /// `HH:mm` for a second of the day (86400 renders as `24:00`).
  static String hmOfSecond(int second) {
    final s = second.clamp(0, 86400);
    return '${_pad2(s ~/ 3600)}:${_pad2((s % 3600) ~/ 60)}';
  }

  /// `Mon, 2026-12-07`
  static String weekdayDate(DateTime d) =>
      '${_weekdaysEn[d.weekday - 1]}, ${d.year}-${_pad2(d.month)}-${_pad2(d.day)}';

  /// `9 h 41 min`
  static String duration(Duration d) {
    final minutes = d.inMinutes.abs();
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0) return '$m min';
    return m == 0 ? '$h h' : '$h h ${_pad2(m)} min';
  }

  static String _pad2(int v) => v < 10 ? '0$v' : '$v';
}
