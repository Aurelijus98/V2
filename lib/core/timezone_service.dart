import 'package:flutter/foundation.dart';
import 'package:lat_lng_to_timezone/lat_lng_to_timezone.dart' as tz_lookup;
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// A resolved IANA time zone for a point on the globe.
@immutable
class TimeZoneInfo {
  const TimeZoneInfo({
    required this.id,
    required this.location,
    required this.isMaritime,
  });

  /// IANA identifier, e.g. `Europe/Vilnius`, or `Etc/GMT-3` at sea.
  final String id;

  final tz.Location location;

  /// True when the point lies in international waters and the zone was
  /// derived from the nautical 15° longitude bands.
  final bool isMaritime;

  /// Wall-clock time in this zone at [instant].
  tz.TZDateTime localTime(DateTime instant) =>
      tz.TZDateTime.from(instant, location);

  /// UTC offset at [instant], e.g. `UTC+02:00`.
  String offsetLabel(DateTime instant) {
    final totalMinutes = location
        .timeZone(instant.millisecondsSinceEpoch)
        .offset
        .inMinutes;
    final sign = totalMinutes < 0 ? '−' : '+';
    final abs = totalMinutes.abs();
    final h = (abs ~/ 60).toString().padLeft(2, '0');
    final m = (abs % 60).toString().padLeft(2, '0');
    return 'UTC$sign$h:$m';
  }

  /// Short abbreviation in effect at [instant], e.g. `EET` / `EEST`.
  String abbreviation(DateTime instant) =>
      location.timeZone(instant.millisecondsSinceEpoch).abbreviation;

  /// Compact non-clipping label for the top HUD, e.g. `CET +1`, `EET +2`,
  /// `JST +9`, `EST −5`, `IST +5:30`, `UTC +4`.
  String shortLabel(DateTime instant) {
    final zone = location.timeZone(instant.millisecondsSinceEpoch);
    final totalMinutes = zone.offset.inMinutes;
    final sign = totalMinutes < 0 ? '−' : '+';
    final abs = totalMinutes.abs();
    final h = abs ~/ 60;
    final m = abs % 60;
    final offset = m == 0
        ? '$sign$h'
        : '$sign$h:${m.toString().padLeft(2, '0')}';

    final abbr = zone.abbreviation.trim();
    final isNumericAbbr =
        abbr.isEmpty ||
        abbr.startsWith('+') ||
        abbr.startsWith('-') ||
        RegExp(r'^[+-]?\d+$').hasMatch(abbr);
    if (isNumericAbbr) return 'UTC $offset';
    if (abbr == 'UTC' || abbr == 'GMT') {
      return totalMinutes == 0 ? abbr : '$abbr $offset';
    }
    return '$abbr $offset';
  }

  @override
  bool operator ==(Object other) => other is TimeZoneInfo && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'TimeZoneInfo($id)';
}

/// 100% offline time-zone resolution.
///
/// * Polygon lookup: `lat_lng_to_timezone` (compiled decision tree, no data
///   files, no I/O, microseconds per lookup).
/// * Rules and DST transitions: the IANA database embedded in the `timezone`
///   package (`latest_all`, includes backward-compatible aliases).
/// * Coverage: the polygon set spans the whole globe, oceans included (open
///   water resolves to the nearest zone, e.g. mid-Atlantic → Atlantic/Azores).
///   If an id were ever missing from the embedded database, the nautical zone
///   for that longitude (`Etc/GMT±N`, 15° bands) is used instead.
class TimezoneService {
  TimezoneService._();

  static final TimezoneService instance = TimezoneService._();

  static bool _databaseLoaded = false;

  /// Loads the embedded IANA database. Idempotent and synchronous; call it
  /// once from `main()` so the first lookup costs nothing.
  static void initialize() {
    if (_databaseLoaded) return;
    tz_data.initializeTimeZones();
    _databaseLoaded = true;
  }

  final Map<String, TimeZoneInfo> _zones = <String, TimeZoneInfo>{};

  // Last-lookup memo: camera events arrive up to 60×/s for nearly the same
  // point, so a ~100 m grid cache removes almost every polygon lookup.
  int? _lastCellLat;
  int? _lastCellLng;
  TimeZoneInfo? _lastZone;

  /// Time zone at ([latitude], [longitude]).
  TimeZoneInfo resolve(double latitude, double longitude) {
    initialize();
    final lat = latitude.clamp(-90.0, 90.0);
    final lng = _wrapLongitude(longitude);

    final cellLat = (lat * 1000).round();
    final cellLng = (lng * 1000).round();
    final cached = _lastZone;
    if (cached != null && cellLat == _lastCellLat && cellLng == _lastCellLng) {
      return cached;
    }

    final zone = _lookup(lat, lng);
    _lastCellLat = cellLat;
    _lastCellLng = cellLng;
    _lastZone = zone;
    return zone;
  }

  TimeZoneInfo _lookup(double lat, double lng) {
    final id = tz_lookup.latLngToTimezoneString(lat, lng);
    if (id != 'unknown') {
      final zone = _zoneById(id, isMaritime: false);
      if (zone != null) return zone;
    }
    return _zoneById(nauticalZoneId(lng), isMaritime: true) ??
        _zoneById('UTC', isMaritime: true)!;
  }

  TimeZoneInfo? _zoneById(String id, {required bool isMaritime}) {
    final cached = _zones[id];
    if (cached != null) return cached;
    try {
      final zone = TimeZoneInfo(
        id: id,
        location: tz.getLocation(id),
        isMaritime: isMaritime,
      );
      _zones[id] = zone;
      return zone;
    } on tz.LocationNotFoundException {
      return null;
    }
  }

  /// Nautical zone for a longitude. POSIX `Etc/` names have inverted signs:
  /// `Etc/GMT-3` is UTC+3.
  @visibleForTesting
  static String nauticalZoneId(double longitude) {
    final offset = (longitude / 15.0).round().clamp(-12, 12);
    if (offset == 0) return 'Etc/GMT';
    return offset > 0 ? 'Etc/GMT-$offset' : 'Etc/GMT+${-offset}';
  }

  static double _wrapLongitude(double longitude) {
    final wrapped = (longitude + 180.0) % 360.0;
    return (wrapped < 0 ? wrapped + 360.0 : wrapped) - 180.0;
  }
}
