import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Apparent position of the sun for an observer on the ground.
@immutable
class SunPosition {
  const SunPosition({
    required this.azimuth,
    required this.elevation,
    required this.geometricElevation,
  });

  /// Compass azimuth in degrees, clockwise from true north, in `[0, 360)`.
  final double azimuth;

  /// Apparent elevation above the horizon in degrees, corrected for
  /// atmospheric refraction. Negative values mean the sun is below the horizon.
  final double elevation;

  /// Elevation of the sun's centre without refraction correction.
  final double geometricElevation;

  /// Polar angle as used by Mapbox lights: 0 = zenith, 90 = horizon.
  double get polarAngle => (90.0 - elevation).clamp(0.0, 90.0);

  @override
  bool operator ==(Object other) =>
      other is SunPosition &&
      other.azimuth == azimuth &&
      other.elevation == elevation &&
      other.geometricElevation == geometricElevation;

  @override
  int get hashCode => Object.hash(azimuth, elevation, geometricElevation);

  @override
  String toString() =>
      'SunPosition(azimuth: ${azimuth.toStringAsFixed(2)}, '
      'elevation: ${elevation.toStringAsFixed(2)})';
}

/// Whether the sun rises and sets on a given solar day.
enum SolarDayKind { regular, polarDay, polarNight }

/// Solar events of one solar day (all instants are UTC).
@immutable
class SunTimes {
  const SunTimes({
    required this.kind,
    required this.solarNoon,
    required this.noonElevation,
    this.civilDawn,
    this.sunrise,
    this.goldenHourMorningEnd,
    this.goldenHourEveningStart,
    this.sunset,
    this.civilDusk,
  });

  final SolarDayKind kind;

  /// Moment the sun crosses the local meridian (highest point of the day).
  final DateTime solarNoon;

  /// Apparent elevation of the sun at [solarNoon], degrees.
  final double noonElevation;

  /// Sun centre at -6° (morning civil twilight begins).
  final DateTime? civilDawn;

  /// Upper limb touches the horizon (-0.833° incl. refraction), morning.
  final DateTime? sunrise;

  /// Sun reaches +6°: the morning golden hour ends.
  final DateTime? goldenHourMorningEnd;

  /// Sun descends to +6°: the evening golden hour starts.
  final DateTime? goldenHourEveningStart;

  /// Upper limb touches the horizon, evening.
  final DateTime? sunset;

  /// Sun centre at -6° (evening civil twilight ends).
  final DateTime? civilDusk;

  @override
  bool operator ==(Object other) =>
      other is SunTimes &&
      other.kind == kind &&
      other.solarNoon == solarNoon &&
      other.noonElevation == noonElevation &&
      other.civilDawn == civilDawn &&
      other.sunrise == sunrise &&
      other.goldenHourMorningEnd == goldenHourMorningEnd &&
      other.goldenHourEveningStart == goldenHourEveningStart &&
      other.sunset == sunset &&
      other.civilDusk == civilDusk;

  @override
  int get hashCode => Object.hash(
    kind,
    solarNoon,
    noonElevation,
    civilDawn,
    sunrise,
    goldenHourMorningEnd,
    goldenHourEveningStart,
    sunset,
    civilDusk,
  );
}

/// Point on Earth where the sun is exactly at the zenith.
@immutable
class SubsolarPoint {
  const SubsolarPoint({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;

  /// Rounds to [step] degrees so tiny movements do not trigger map updates.
  SubsolarPoint quantized([double step = 0.1]) => SubsolarPoint(
    latitude: (latitude / step).roundToDouble() * step,
    longitude: (longitude / step).roundToDouble() * step,
  );

  @override
  bool operator ==(Object other) =>
      other is SubsolarPoint &&
      other.latitude == latitude &&
      other.longitude == longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);
}

/// Position and solar-day events for one observer and instant.
@immutable
class SolarReport {
  const SolarReport({required this.position, required this.times});

  final SunPosition position;
  final SunTimes times;
}

/// Astronomical sun calculator.
///
/// Implements the NOAA solar equations, which are derived from Jean Meeus,
/// *Astronomical Algorithms* (2nd ed.): geometric mean longitude/anomaly,
/// equation of centre, nutation-corrected apparent longitude and obliquity,
/// declination and equation of time. Accuracy is better than 0.01° for
/// position and about ±1 minute for rise/set times between 1800 and 2100.
/// Pure Dart, no network, no allocations beyond the returned objects.
abstract final class SunCalculator {
  /// Altitude of the sun's centre at sunrise/sunset: refraction (34′) plus
  /// solar semi-diameter (16′).
  static const double sunriseAltitude = -0.833;

  /// Altitude bounding the golden hour (sun below +6°).
  static const double goldenHourAltitude = 6.0;

  /// Civil twilight altitude.
  static const double civilTwilightAltitude = -6.0;

  /// Full report: sun position at [dateTime] and the events of the solar day
  /// whose solar noon is closest to [dateTime].
  static SolarReport calculate({
    required double latitude,
    required double longitude,
    required DateTime dateTime,
  }) {
    return SolarReport(
      position: position(
        latitude: latitude,
        longitude: longitude,
        dateTime: dateTime,
      ),
      times: times(
        latitude: latitude,
        longitude: longitude,
        dateTime: dateTime,
      ),
    );
  }

  /// Sun position seen from ([latitude], [longitude]) at the instant
  /// [dateTime] (any time zone; it is converted to UTC).
  static SunPosition position({
    required double latitude,
    required double longitude,
    required DateTime dateTime,
  }) {
    final utc = dateTime.toUtc();
    final coords = _SolarCoordinates.at(utc);
    final lat = _rad(_clampLatitude(latitude));
    final ha = _rad(_hourAngle(utc, longitude, coords.equationOfTime));
    final decl = coords.declination;

    final cosZenith =
        (math.sin(lat) * math.sin(decl) +
                math.cos(lat) * math.cos(decl) * math.cos(ha))
            .clamp(-1.0, 1.0);
    final geometricElevation = 90.0 - _deg(math.acos(cosZenith));

    final azimuth = _normalize360(
      _deg(
            math.atan2(
              math.sin(ha),
              math.cos(ha) * math.sin(lat) - math.tan(decl) * math.cos(lat),
            ),
          ) +
          180.0,
    );

    return SunPosition(
      azimuth: azimuth,
      elevation: geometricElevation + _refraction(geometricElevation),
      geometricElevation: geometricElevation,
    );
  }

  /// Solar events of the solar day whose solar noon is nearest to
  /// [dateTime]. Pass local noon of a calendar date to get that date's events.
  static SunTimes times({
    required double latitude,
    required double longitude,
    required DateTime dateTime,
  }) {
    final lat = _clampLatitude(latitude);
    final noon = _solarNoonNear(dateTime.toUtc(), longitude);

    final noonCoords = _SolarCoordinates.at(noon);
    final noonCos = _cosHourAngle(lat, noonCoords.declination, sunriseAltitude);
    final kind = noonCos < -1.0
        ? SolarDayKind.polarDay
        : noonCos > 1.0
        ? SolarDayKind.polarNight
        : SolarDayKind.regular;

    DateTime? event(double altitude, {required bool rising}) =>
        _event(lat, longitude, noon, altitude, rising: rising);

    return SunTimes(
      kind: kind,
      solarNoon: noon,
      noonElevation: position(
        latitude: lat,
        longitude: longitude,
        dateTime: noon,
      ).elevation,
      civilDawn: event(civilTwilightAltitude, rising: true),
      sunrise: event(sunriseAltitude, rising: true),
      goldenHourMorningEnd: event(goldenHourAltitude, rising: true),
      goldenHourEveningStart: event(goldenHourAltitude, rising: false),
      sunset: event(sunriseAltitude, rising: false),
      civilDusk: event(civilTwilightAltitude, rising: false),
    );
  }

  /// Geographic point where the sun is at the zenith at [dateTime].
  static SubsolarPoint subsolarPoint(DateTime dateTime) {
    final utc = dateTime.toUtc();
    final coords = _SolarCoordinates.at(utc);
    return SubsolarPoint(
      latitude: _deg(coords.declination),
      longitude: _normalize180(
        180.0 - (_utcMinutes(utc) + coords.equationOfTime) / 4.0,
      ),
    );
  }

  // ---------------------------------------------------------------------------

  static DateTime _solarNoonNear(DateTime reference, double longitude) {
    var t = reference;
    for (var i = 0; i < 3; i++) {
      final coords = _SolarCoordinates.at(t);
      final ha = _hourAngle(t, longitude, coords.equationOfTime);
      t = t.subtract(_hours(ha / 15.0));
    }
    return t;
  }

  static DateTime? _event(
    double latitude,
    double longitude,
    DateTime solarNoon,
    double altitude, {
    required bool rising,
  }) {
    var t = solarNoon;
    for (var i = 0; i < 5; i++) {
      final coords = _SolarCoordinates.at(t);
      final cosH = _cosHourAngle(latitude, coords.declination, altitude);
      if (cosH < -1.0 || cosH > 1.0) return null;
      final h = _deg(math.acos(cosH));
      final target = rising ? -h : h;
      final current = _hourAngle(t, longitude, coords.equationOfTime);
      final delta = _normalize180(target - current);
      t = t.add(_hours(delta / 15.0));
      if (delta.abs() < 1e-4) break;
    }
    return t;
  }

  static double _cosHourAngle(
    double latitudeDeg,
    double declinationRad,
    double altitudeDeg,
  ) {
    final lat = _rad(latitudeDeg);
    return (math.sin(_rad(altitudeDeg)) -
            math.sin(lat) * math.sin(declinationRad)) /
        (math.cos(lat) * math.cos(declinationRad));
  }

  /// Local hour angle in degrees, `(-180, 180]`; 0 at solar noon, positive in
  /// the afternoon.
  static double _hourAngle(
    DateTime utc,
    double longitude,
    double equationOfTime,
  ) {
    final trueSolarMinutes =
        _utcMinutes(utc) + equationOfTime + 4.0 * longitude;
    return _normalize180(trueSolarMinutes / 4.0 - 180.0);
  }

  /// NOAA atmospheric refraction model, degrees.
  static double _refraction(double elevation) {
    if (elevation > 85.0) return 0.0;
    final te = math.tan(_rad(elevation));
    final double arcSeconds;
    if (elevation > 5.0) {
      arcSeconds =
          58.1 / te - 0.07 / math.pow(te, 3) + 0.000086 / math.pow(te, 5);
    } else if (elevation > -0.575) {
      arcSeconds =
          1735.0 +
          elevation *
              (-518.2 +
                  elevation *
                      (103.4 + elevation * (-12.79 + elevation * 0.711)));
    } else {
      arcSeconds = -20.772 / te;
    }
    return arcSeconds / 3600.0;
  }

  static double _utcMinutes(DateTime utc) =>
      utc.hour * 60.0 +
      utc.minute +
      utc.second / 60.0 +
      utc.millisecond / 60000.0 +
      utc.microsecond / 60000000.0;

  static Duration _hours(double hours) =>
      Duration(microseconds: (hours * Duration.microsecondsPerHour).round());

  static double _clampLatitude(double latitude) =>
      latitude.clamp(-89.9999, 89.9999);

  static double _rad(double deg) => deg * math.pi / 180.0;
  static double _deg(double rad) => rad * 180.0 / math.pi;

  static double _normalize360(double deg) {
    final r = deg % 360.0;
    return r < 0 ? r + 360.0 : r;
  }

  static double _normalize180(double deg) {
    final r = _normalize360(deg);
    return r > 180.0 ? r - 360.0 : r;
  }
}

/// Meeus/NOAA solar coordinates for one instant.
class _SolarCoordinates {
  const _SolarCoordinates(this.declination, this.equationOfTime);

  /// Apparent declination, radians.
  final double declination;

  /// Equation of time, minutes.
  final double equationOfTime;

  factory _SolarCoordinates.at(DateTime utc) {
    final julianDay =
        utc.microsecondsSinceEpoch / Duration.microsecondsPerDay + 2440587.5;
    final t = (julianDay - 2451545.0) / 36525.0; // Julian centuries (J2000)

    final meanLongitude = SunCalculator._normalize360(
      280.46646 + t * (36000.76983 + t * 0.0003032),
    );
    final meanAnomaly = 357.52911 + t * (35999.05029 - 0.0001537 * t);
    final eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t);

    final m = SunCalculator._rad(meanAnomaly);
    final equationOfCentre =
        math.sin(m) * (1.914602 - t * (0.004817 + 0.000014 * t)) +
        math.sin(2 * m) * (0.019993 - 0.000101 * t) +
        math.sin(3 * m) * 0.000289;

    final trueLongitude = meanLongitude + equationOfCentre;
    final omega = SunCalculator._rad(125.04 - 1934.136 * t);
    final apparentLongitude = SunCalculator._rad(
      trueLongitude - 0.00569 - 0.00478 * math.sin(omega),
    );

    final meanObliquity =
        23.0 +
        (26.0 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60.0) /
            60.0;
    final obliquity = SunCalculator._rad(
      meanObliquity + 0.00256 * math.cos(omega),
    );

    final declination = math.asin(
      math.sin(obliquity) * math.sin(apparentLongitude),
    );

    final y = math.pow(math.tan(obliquity / 2.0), 2).toDouble();
    final l0 = SunCalculator._rad(meanLongitude);
    final e = eccentricity;
    final equationOfTime =
        4.0 *
        SunCalculator._deg(
          y * math.sin(2 * l0) -
              2 * e * math.sin(m) +
              4 * e * y * math.sin(m) * math.cos(2 * l0) -
              0.5 * y * y * math.sin(4 * l0) -
              1.25 * e * e * math.sin(2 * m),
        );

    return _SolarCoordinates(declination, equationOfTime);
  }
}
