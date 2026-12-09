import 'dart:math' as math;

/// Earth-fixed unit vector: x → (0°, 0°), y → (0°, 90°E), z → north pole.
typedef SkyVector = ({double x, double y, double z});

/// Where the Moon and the Sun are, seen from the Earth's centre, in the
/// Earth-fixed frame of the globe: enough for the Moon's phase, the Moon's
/// shadow on the Earth (solar eclipses) and the Earth's on the Moon (lunar
/// eclipses). Distances are in Earth radii (6371 km).
class MoonSky {
  const MoonSky({
    required this.moon,
    required this.moonDistance,
    required this.moonNorth,
    required this.sun,
    required this.sunDistance,
  });

  /// Unit vector to the Moon's centre.
  final SkyVector moon;

  /// Earth centre → Moon centre, Earth radii (~55–64).
  final double moonDistance;

  /// The Moon's north (the ecliptic pole, within 1.5° of the lunar pole),
  /// perpendicular to [moon]; its near side faces the Earth.
  final SkyVector moonNorth;

  /// Unit vector to the Sun's centre.
  final SkyVector sun;

  /// Earth centre → Sun centre, Earth radii (~23 000).
  final double sunDistance;

  /// Angular radius of the Sun's disc, radians.
  double get sunRadius => math.asin(
    MoonCalculator.sunRadiusKm / (sunDistance * MoonCalculator.earthRadiusKm),
  );

  /// Fraction of the Sun's disc the Moon hides at a ground point (0…1).
  double obscurationAt(double latitude, double longitude) {
    final lat = latitude * math.pi / 180;
    final lng = longitude * math.pi / 180;
    final w = (
      x: math.cos(lat) * math.cos(lng),
      y: math.cos(lat) * math.sin(lng),
      z: math.sin(lat),
    );
    // The Sun must be up.
    if (w.x * sun.x + w.y * sun.y + w.z * sun.z < -0.01) return 0;
    final v = (
      x: moon.x * moonDistance - w.x,
      y: moon.y * moonDistance - w.y,
      z: moon.z * moonDistance - w.z,
    );
    final d = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
    final moonRadius = math.asin(
      MoonCalculator.moonRadiusKm / (d * MoonCalculator.earthRadiusKm),
    );
    final cos = (v.x * sun.x + v.y * sun.y + v.z * sun.z) / d;
    final separation = math.acos(cos.clamp(-1.0, 1.0));
    return discOverlap(sunRadius, moonRadius, separation);
  }

  /// Fraction of a disc of angular radius [a] covered by one of radius [b]
  /// whose centre is [c] away (all in radians).
  static double discOverlap(double a, double b, double c) {
    if (c >= a + b) return 0;
    if (c <= (a - b).abs()) return b >= a ? 1 : (b * b) / (a * a);
    final a2 = a * a, b2 = b * b, c2 = c * c;
    final lens =
        a2 * math.acos(((c2 + a2 - b2) / (2 * c * a)).clamp(-1.0, 1.0)) +
        b2 * math.acos(((c2 + b2 - a2) / (2 * c * b)).clamp(-1.0, 1.0)) -
        0.5 *
            math.sqrt(
              math.max(
                0,
                (-c + a + b) * (c + a - b) * (c - a + b) * (c + a + b),
              ),
            );
    return (lens / (math.pi * a2)).clamp(0.0, 1.0);
  }
}

/// Positions after Meeus, Astronomical Algorithms (2nd ed.): the Moon from
/// the ELP-2000/82 main terms of chapter 47 (~10″ in longitude, ~4″ in
/// latitude: the Moon's shadow lands within ~20 km), the Sun from chapter
/// 25 (~0.01°), nutation from chapter 22 and sidereal time from chapter 12.
abstract final class MoonCalculator {
  static const double earthRadiusKm = 6371.0;
  static const double moonRadiusKm = 1737.4;
  static const double sunRadiusKm = 696000.0;
  static const double auKm = 149597870.7;

  static MoonSky at(DateTime instant) {
    final utc = instant.toUtc();
    final jd = utc.microsecondsSinceEpoch / 8.64e10 + 2440587.5;
    final jde = jd + deltaT(utc) / 86400.0;
    final t = (jde - 2451545.0) / 36525.0;

    // Nutation and the true obliquity.
    final omega = _rad(125.04452 - 1934.136261 * t);
    final lSun = _rad(280.4665 + 36000.7698 * t);
    final lMoon = _rad(218.3165 + 481267.8813 * t);
    final dPsi =
        (-17.20 * math.sin(omega) -
            1.32 * math.sin(2 * lSun) -
            0.23 * math.sin(2 * lMoon) +
            0.21 * math.sin(2 * omega)) /
        3600.0;
    final dEps =
        (9.20 * math.cos(omega) +
            0.57 * math.cos(2 * lSun) +
            0.10 * math.cos(2 * lMoon) -
            0.09 * math.cos(2 * omega)) /
        3600.0;
    final eps0 =
        23.439291111 -
        (46.8150 * t + 0.00059 * t * t - 0.001813 * t * t * t) / 3600.0;
    final eps = _rad(eps0 + dEps);

    // Apparent sidereal time at Greenwich (UT).
    final tu = (jd - 2451545.0) / 36525.0;
    final gmst =
        280.46061837 +
        360.98564736629 * (jd - 2451545.0) +
        0.000387933 * tu * tu -
        tu * tu * tu / 38710000.0;
    final gast = _rad(gmst + dPsi * math.cos(eps));

    SkyVector earthFixed(double lambda, double beta) {
      final ra = math.atan2(
        math.sin(lambda) * math.cos(eps) - math.tan(beta) * math.sin(eps),
        math.cos(lambda),
      );
      final dec = math.asin(
        math.sin(beta) * math.cos(eps) +
            math.cos(beta) * math.sin(eps) * math.sin(lambda),
      );
      final lon = ra - gast;
      return (
        x: math.cos(dec) * math.cos(lon),
        y: math.cos(dec) * math.sin(lon),
        z: math.sin(dec),
      );
    }

    final m = moonEcliptic(jde);
    final moon = earthFixed(_rad(m.longitude + dPsi), _rad(m.latitude));

    final s = sunEcliptic(jde);
    final sun = earthFixed(_rad(s.longitude), 0);

    // Ecliptic north pole, Earth-fixed: (0, −sin ε, cos ε) in the equatorial
    // frame, turned by sidereal time; then made perpendicular to the Moon.
    final pole = (
      x: -math.sin(eps) * math.sin(-gast),
      y: -math.sin(eps) * math.cos(-gast),
      z: math.cos(eps),
    );
    final along = pole.x * moon.x + pole.y * moon.y + pole.z * moon.z;
    final nx = pole.x - along * moon.x;
    final ny = pole.y - along * moon.y;
    final nz = pole.z - along * moon.z;
    final nl = math.sqrt(nx * nx + ny * ny + nz * nz);

    return MoonSky(
      moon: moon,
      moonDistance: m.distanceKm / earthRadiusKm,
      moonNorth: (x: nx / nl, y: ny / nl, z: nz / nl),
      sun: sun,
      sunDistance: s.distanceAu * auKm / earthRadiusKm,
    );
  }

  /// TT − UT in seconds (IERS values, held after the last one).
  static double deltaT(DateTime utc) {
    const years = <double>[1980, 1990, 2000, 2005, 2010, 2015, 2020, 2025];
    const values = <double>[50.5, 56.9, 63.8, 64.7, 66.1, 67.6, 69.4, 69.2];
    final y = utc.year + (utc.month - 0.5) / 12.0;
    if (y <= years.first) return values.first;
    if (y >= years.last) return values.last;
    var i = 0;
    while (years[i + 1] < y) {
      i++;
    }
    final f = (y - years[i]) / (years[i + 1] - years[i]);
    return values[i] + (values[i + 1] - values[i]) * f;
  }

  /// Geometric ecliptic longitude and latitude of date (degrees, without
  /// nutation) and distance (km) of the Moon at Julian Ephemeris Day [jde].
  static ({double longitude, double latitude, double distanceKm}) moonEcliptic(
    double jde,
  ) {
    final t = (jde - 2451545.0) / 36525.0;
    final t2 = t * t, t3 = t2 * t, t4 = t3 * t;
    final lp =
        218.3164477 +
        481267.88123421 * t -
        0.0015786 * t2 +
        t3 / 538841 -
        t4 / 65194000;
    final d =
        297.8501921 +
        445267.1114034 * t -
        0.0018819 * t2 +
        t3 / 545868 -
        t4 / 113065000;
    final ms = 357.5291092 + 35999.0502909 * t - 0.0001536 * t2 + t3 / 24490000;
    final mm =
        134.9633964 +
        477198.8675055 * t +
        0.0087414 * t2 +
        t3 / 69699 -
        t4 / 14712000;
    final f =
        93.2720950 +
        483202.0175233 * t -
        0.0036539 * t2 -
        t3 / 3526000 +
        t4 / 863310000;
    final a1 = _rad(119.75 + 131.849 * t);
    final a2 = _rad(53.09 + 479264.290 * t);
    final a3 = _rad(313.45 + 481266.484 * t);
    final e = 1 - 0.002516 * t - 0.0000074 * t2;

    final dr = _rad(d), msr = _rad(ms), mmr = _rad(mm), fr = _rad(f);
    double eFactor(int m) => m.abs() == 1 ? e : (m.abs() == 2 ? e * e : 1);

    var sl = 0.0, sr = 0.0, sb = 0.0;
    for (final row in _lr) {
      final arg = row[0] * dr + row[1] * msr + row[2] * mmr + row[3] * fr;
      final k = eFactor(row[1]);
      sl += row[4] * k * math.sin(arg);
      sr += row[5] * k * math.cos(arg);
    }
    for (final row in _b) {
      final arg = row[0] * dr + row[1] * msr + row[2] * mmr + row[3] * fr;
      sb += row[4] * eFactor(row[1]) * math.sin(arg);
    }
    final lpr = _rad(lp);
    sl += 3958 * math.sin(a1) + 1962 * math.sin(lpr - fr) + 318 * math.sin(a2);
    sb +=
        -2235 * math.sin(lpr) +
        382 * math.sin(a3) +
        175 * math.sin(a1 - fr) +
        175 * math.sin(a1 + fr) +
        127 * math.sin(lpr - mmr) -
        115 * math.sin(lpr + mmr);
    return (
      longitude: _norm(lp + sl / 1e6),
      latitude: sb / 1e6,
      distanceKm: 385000.56 + sr / 1000,
    );
  }

  /// Apparent ecliptic longitude of the Sun (degrees) and its distance
  /// (AU) at Julian Ephemeris Day [jde].
  static ({double longitude, double distanceAu}) sunEcliptic(double jde) {
    final t = (jde - 2451545.0) / 36525.0;
    final l0 = 280.46646 + 36000.76983 * t + 0.0003032 * t * t;
    final m = _rad(357.52911 + 35999.05029 * t - 0.0001537 * t * t);
    final e = 0.016708634 - 0.000042037 * t - 0.0000001267 * t * t;
    final c =
        (1.914602 - 0.004817 * t - 0.000014 * t * t) * math.sin(m) +
        (0.019993 - 0.000101 * t) * math.sin(2 * m) +
        0.000289 * math.sin(3 * m);
    final trueLongitude = l0 + c;
    final nu = m + _rad(c);
    final r = 1.000001018 * (1 - e * e) / (1 + e * math.cos(nu));
    final omega = _rad(125.04 - 1934.136 * t);
    return (
      longitude: _norm(trueLongitude - 0.00569 - 0.00478 * math.sin(omega)),
      distanceAu: r,
    );
  }

  static double _rad(double deg) => deg * math.pi / 180;
  static double _norm(double deg) => (deg % 360 + 360) % 360;

  // Meeus table 47.A: D, M, M′, F, Σl (10⁻⁶ °), Σr (10⁻³ km).
  static const List<List<int>> _lr = <List<int>>[
    <int>[0, 0, 1, 0, 6288774, -20905355],
    <int>[2, 0, -1, 0, 1274027, -3699111],
    <int>[2, 0, 0, 0, 658314, -2955968],
    <int>[0, 0, 2, 0, 213618, -569925],
    <int>[0, 1, 0, 0, -185116, 48888],
    <int>[0, 0, 0, 2, -114332, -3149],
    <int>[2, 0, -2, 0, 58793, 246158],
    <int>[2, -1, -1, 0, 57066, -152138],
    <int>[2, 0, 1, 0, 53322, -170733],
    <int>[2, -1, 0, 0, 45758, -204586],
    <int>[0, 1, -1, 0, -40923, -129620],
    <int>[1, 0, 0, 0, -34720, 108743],
    <int>[0, 1, 1, 0, -30383, 104755],
    <int>[2, 0, 0, -2, 15327, 10321],
    <int>[0, 0, 1, 2, -12528, 0],
    <int>[0, 0, 1, -2, 10980, 79661],
    <int>[4, 0, -1, 0, 10675, -34782],
    <int>[0, 0, 3, 0, 10034, -23210],
    <int>[4, 0, -2, 0, 8548, -21636],
    <int>[2, 1, -1, 0, -7888, 24208],
    <int>[2, 1, 0, 0, -6766, 30824],
    <int>[1, 0, -1, 0, -5163, -8379],
    <int>[1, 1, 0, 0, 4987, -16675],
    <int>[2, -1, 1, 0, 4036, -12831],
    <int>[2, 0, 2, 0, 3994, -10445],
    <int>[4, 0, 0, 0, 3861, -11650],
    <int>[2, 0, -3, 0, 3665, 14403],
    <int>[0, 1, -2, 0, -2689, -7003],
    <int>[2, 0, -1, 2, -2602, 0],
    <int>[2, -1, -2, 0, 2390, 10056],
    <int>[1, 0, 1, 0, -2348, 6322],
    <int>[2, -2, 0, 0, 2236, -9884],
    <int>[0, 1, 2, 0, -2120, 5751],
    <int>[0, 2, 0, 0, -2069, 0],
    <int>[2, -2, -1, 0, 2048, -4950],
    <int>[2, 0, 1, -2, -1773, 4130],
    <int>[2, 0, 0, 2, -1595, 0],
    <int>[4, -1, -1, 0, 1215, -3958],
    <int>[0, 0, 2, 2, -1110, 0],
    <int>[3, 0, -1, 0, -892, 3258],
    <int>[2, 1, 1, 0, -810, 2616],
    <int>[4, -1, -2, 0, 759, -1897],
    <int>[0, 2, -1, 0, -713, -2117],
    <int>[2, 2, -1, 0, -700, 2354],
    <int>[2, 1, -2, 0, 691, 0],
    <int>[2, -1, 0, -2, 596, 0],
    <int>[4, 0, 1, 0, 549, -1423],
    <int>[0, 0, 4, 0, 537, -1117],
    <int>[4, -1, 0, 0, 520, -1571],
    <int>[1, 0, -2, 0, -487, -1739],
    <int>[2, 1, 0, -2, -399, 0],
    <int>[0, 0, 2, -2, -381, -4421],
    <int>[1, 1, 1, 0, 351, 0],
    <int>[3, 0, -2, 0, -340, 0],
    <int>[4, 0, -3, 0, 330, 0],
    <int>[2, -1, 2, 0, 327, 0],
    <int>[0, 2, 1, 0, -323, 1165],
    <int>[1, 1, -1, 0, 299, 0],
    <int>[2, 0, 3, 0, 294, 0],
    <int>[2, 0, -1, -2, 0, 8752],
  ];

  // Meeus table 47.B: D, M, M′, F, Σb (10⁻⁶ °).
  static const List<List<int>> _b = <List<int>>[
    <int>[0, 0, 0, 1, 5128122],
    <int>[0, 0, 1, 1, 280602],
    <int>[0, 0, 1, -1, 277693],
    <int>[2, 0, 0, -1, 173237],
    <int>[2, 0, -1, 1, 55413],
    <int>[2, 0, -1, -1, 46271],
    <int>[2, 0, 0, 1, 32573],
    <int>[0, 0, 2, 1, 17198],
    <int>[2, 0, 1, -1, 9266],
    <int>[0, 0, 2, -1, 8822],
    <int>[2, -1, 0, -1, 8216],
    <int>[2, 0, -2, -1, 4324],
    <int>[2, 0, 1, 1, 4200],
    <int>[2, 1, 0, -1, -3359],
    <int>[2, -1, -1, 1, 2463],
    <int>[2, -1, 0, 1, 2211],
    <int>[2, -1, -1, -1, 2065],
    <int>[0, 1, -1, -1, -1870],
    <int>[4, 0, -1, -1, 1828],
    <int>[0, 1, 0, 1, -1794],
    <int>[0, 0, 0, 3, -1749],
    <int>[0, 1, -1, 1, -1565],
    <int>[1, 0, 0, 1, -1491],
    <int>[0, 1, 1, 1, -1475],
    <int>[0, 1, 1, -1, -1410],
    <int>[0, 1, 0, -1, -1344],
    <int>[1, 0, 0, -1, -1335],
    <int>[0, 0, 3, 1, 1107],
    <int>[4, 0, 0, -1, 1021],
    <int>[4, 0, -1, 1, 833],
    <int>[0, 0, 1, -3, 777],
    <int>[4, 0, -2, 1, 671],
    <int>[2, 0, 0, -3, 607],
    <int>[2, 0, 2, -1, 596],
    <int>[2, -1, 1, -1, 491],
    <int>[2, 0, -2, 1, -451],
    <int>[0, 0, 3, -1, 439],
    <int>[2, 0, 2, 1, 422],
    <int>[2, 0, -3, -1, 421],
    <int>[2, 1, -1, 1, -366],
    <int>[2, 1, 0, 1, -351],
    <int>[4, 0, 0, 1, 331],
    <int>[2, -1, 1, 1, 315],
    <int>[2, -2, 0, -1, 302],
    <int>[0, 0, 1, 3, -283],
    <int>[2, 1, 1, -1, -229],
    <int>[1, 1, 0, -1, 223],
    <int>[1, 1, 0, 1, 223],
    <int>[0, 1, -2, -1, -220],
    <int>[2, 1, -1, -1, -220],
    <int>[1, 0, 1, 1, -185],
    <int>[2, -1, -2, -1, 181],
    <int>[0, 1, 2, 1, -177],
    <int>[4, -2, 0, -1, 176],
    <int>[4, -1, -1, -1, 166],
    <int>[1, 0, 1, -1, -164],
    <int>[4, 0, 1, -1, 132],
    <int>[1, 0, -1, -1, -119],
    <int>[4, -1, 0, -1, 115],
    <int>[2, -2, 0, 1, 107],
  ];
}
