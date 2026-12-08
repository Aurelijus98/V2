import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart';

import '../../../core/sun_calculator.dart';
import '../../../core/theme/app_theme.dart';

/// Coarse lighting regime derived from the sun's apparent elevation.
enum SolarPhase {
  /// Sun below the horizon (< 0°).
  night,

  /// Sun between 0° and 12°: warm, low-angle light.
  golden,

  /// Sun above 12°.
  day,
}

/// Coarse day/night light preset.
enum BasemapLightPreset {
  day('day'),
  night('night');

  const BasemapLightPreset(this.configValue);
  final String configValue;
}

/// Complete description of the map's lighting for one sun position:
/// directional + ambient light, basemap preset and sky-atmosphere params.
///
/// Values are quantised (0.1°) so equality filters out sub-visual changes and
/// the native bridge is only called when something actually changes.
@immutable
class SceneLighting {
  const SceneLighting._({
    required this.phase,
    required this.azimuth,
    required this.elevation,
    required this.directionalColor,
    required this.directionalIntensity,
    required this.shadowIntensity,
    required this.ambientColor,
    required this.ambientIntensity,
    required this.preset,
    required this.skyColor,
    required this.skyHaloColor,
    required this.skySunIntensity,
  });

  factory SceneLighting.fromSun(SunPosition sun) {
    final azimuth = _q(sun.azimuth) % 360.0;
    final elevation = _q(sun.elevation);

    if (elevation < 0) {
      // Smooth civil → nautical twilight transition so buildings and ground
      // never snap abruptly to black right at sunset.
      final dusk = _smooth((-elevation / 12.0).clamp(0.0, 1.0));
      return SceneLighting._(
        phase: SolarPhase.night,
        azimuth: azimuth,
        elevation: elevation,
        directionalColor: Color.lerp(_duskDirectional, _night, dusk)!,
        directionalIntensity: _lerp(0.42, 0.30, dusk),
        shadowIntensity: _lerp(0.60, 0.35, dusk),
        ambientColor: Color.lerp(_duskAmbient, _night, dusk)!,
        ambientIntensity: _lerp(0.65, 1.0, dusk),
        preset: BasemapLightPreset.night,
        skyColor: _night,
        skyHaloColor: _nightHalo,
        skySunIntensity: _lerp(4.0, 0.5, (-elevation / 18.0).clamp(0.0, 1.0)),
      );
    }

    if (elevation < goldenHourCeiling) {
      final t = _smooth(elevation / goldenHourCeiling);
      return SceneLighting._(
        phase: SolarPhase.golden,
        azimuth: azimuth,
        elevation: elevation,
        directionalColor: Color.lerp(_golden, _warmDaylight, t)!,
        directionalIntensity: _lerp(0.44, 0.68, t),
        shadowIntensity: 1.0,
        ambientColor: Color.lerp(_duskAmbient, _dayAmbient, t)!,
        ambientIntensity: _lerp(0.48, 0.52, t),
        preset: BasemapLightPreset.day,
        skyColor: Color.lerp(_goldenSky, _daySky, t)!,
        skyHaloColor: Color.lerp(_golden, _dayHalo, t)!,
        skySunIntensity: _lerp(6, 15, t),
      );
    }

    final t = _smooth(((elevation - goldenHourCeiling) / 28.0).clamp(0.0, 1.0));
    return SceneLighting._(
      phase: SolarPhase.day,
      azimuth: azimuth,
      elevation: elevation,
      directionalColor: Color.lerp(_warmDaylight, _noonDaylight, t)!,
      directionalIntensity: _lerp(0.68, 0.80, t),
      shadowIntensity: 1.0,
      ambientColor: _dayAmbient,
      ambientIntensity: _lerp(0.52, 0.48, t),
      preset: BasemapLightPreset.day,
      skyColor: _daySky,
      skyHaloColor: _dayHalo,
      skySunIntensity: 15,
    );
  }

  /// Upper bound of the golden band, degrees.
  static const double goldenHourCeiling = 12.0;

  static const Color _golden = Color(0xFFFF9E44);
  static const Color _duskDirectional = Color(0xFF9EAAD6);
  static const Color _night = Color(0xFF1A2639);
  static const Color _nightHalo = Color(0xFF2B2440);
  static const Color _warmDaylight = Color(0xFFFFF1DC);
  static const Color _noonDaylight = Color(0xFFFFFFFF);
  static const Color _duskAmbient = Color(0xFFB98FA6);
  static const Color _dayAmbient = Color(0xFFD9E5F4);
  static const Color _goldenSky = Color(0xFFFFC890);
  static const Color _daySky = Color(0xFFFFFFFF);
  static const Color _dayHalo = Color(0xFFFFFFFF);

  final SolarPhase phase;

  /// Sun azimuth, degrees clockwise from north.
  final double azimuth;

  /// Apparent sun elevation, degrees.
  final double elevation;

  final Color directionalColor;
  final double directionalIntensity;
  final double shadowIntensity;
  final Color ambientColor;
  final double ambientIntensity;
  final BasemapLightPreset preset;
  final Color skyColor;
  final Color skyHaloColor;
  final double skySunIntensity;

  /// `[azimuthal angle, polar angle]`, polar = 90° − elevation in `[0, 90]`.
  List<double> get lightDirection => <double>[
    azimuth,
    (90.0 - elevation).clamp(0.0, 90.0),
  ];

  /// Sky layer sun position (`[azimuth, polar]` up to 180°).
  List<double> get skySunDirection => <double>[
    azimuth,
    (90.0 - elevation).clamp(0.0, 180.0),
  ];

  /// Accent used by the HUD to echo the light on the map.
  Color get uiAccent => switch (phase) {
    SolarPhase.night => AppColors.daySky,
    SolarPhase.golden => AppColors.golden,
    SolarPhase.day => AppColors.sun,
  };

  @override
  bool operator ==(Object other) =>
      other is SceneLighting &&
      other.azimuth == azimuth &&
      other.elevation == elevation;

  @override
  int get hashCode => Object.hash(azimuth, elevation);

  @override
  String toString() =>
      'SceneLighting($phase, az: $azimuth, el: $elevation, ${preset.name})';

  static double _q(double v) => (v * 10).roundToDouble() / 10;

  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  static double _smooth(double t) {
    final x = t.clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }
}
