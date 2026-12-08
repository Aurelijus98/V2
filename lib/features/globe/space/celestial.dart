import 'dart:math' as math;

import 'globe_camera.dart' show Vec3;

/// Sky orientation relative to the rotating Earth.
abstract final class Celestial {
  /// Greenwich mean sidereal time, radians (IAU 1982, ~0.1 s accuracy).
  static double gmst(DateTime instant) {
    final julianDay =
        instant.toUtc().microsecondsSinceEpoch / 8.64e10 + 2440587.5;
    final degrees = 280.46061837 + 360.98564736629 * (julianDay - 2451545.0);
    return (degrees % 360.0) * math.pi / 180.0;
  }

  /// J2000 equatorial → galactic rotation (rows: towards the galactic
  /// centre, l = 90°, north galactic pole).
  static const List<List<double>> _equatorialToGalactic = <List<double>>[
    <double>[-0.0548755604, -0.8734370902, -0.4838350155],
    <double>[0.4941094279, -0.4448296300, 0.7469822445],
    <double>[-0.8676661490, -0.1980763734, 0.4559837762],
  ];

  /// Rows of the Earth-fixed → galactic rotation at [instant]. An Earth-fixed
  /// direction at longitude λ has right ascension λ + GMST.
  static (Vec3, Vec3, Vec3) earthToGalactic(DateTime instant) {
    final g = gmst(instant);
    final c = math.cos(g);
    final s = math.sin(g);
    Vec3 row(List<double> m) =>
        (x: m[0] * c + m[1] * s, y: -m[0] * s + m[1] * c, z: m[2]);
    return (
      row(_equatorialToGalactic[0]),
      row(_equatorialToGalactic[1]),
      row(_equatorialToGalactic[2]),
    );
  }

  /// Galactic (l, b) in degrees of an equatorial direction (RA, Dec in
  /// degrees). Used to check the rotation against catalogue values.
  static (double, double) galacticOf(double ra, double dec) {
    final a = ra * math.pi / 180;
    final d = dec * math.pi / 180;
    final v = <double>[
      math.cos(d) * math.cos(a),
      math.cos(d) * math.sin(a),
      math.sin(d),
    ];
    double dot(List<double> m) => m[0] * v[0] + m[1] * v[1] + m[2] * v[2];
    final x = dot(_equatorialToGalactic[0]);
    final y = dot(_equatorialToGalactic[1]);
    final z = dot(_equatorialToGalactic[2]);
    final l = (math.atan2(y, x) * 180 / math.pi + 360) % 360;
    final b = math.asin(z.clamp(-1.0, 1.0)) * 180 / math.pi;
    return (l, b);
  }
}
