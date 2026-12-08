import 'dart:ui' show FontFeature, lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/time_format.dart';
import '../../../core/theme/app_theme.dart';
import '../globe_controller.dart';
import '../globe_state.dart';

/// Sky palette keyed by apparent sun elevation (degrees).
abstract final class SkyPalette {
  static const List<(double, Color)> _stops = <(double, Color)>[
    (-90, AppColors.deepNight),
    (-18, AppColors.deepNight),
    (-12, Color(0xFF111A2E)),
    (-6, Color(0xFF34306A)),
    (-2, Color(0xFF8A4A7A)),
    (0, AppColors.sunrise),
    (6, AppColors.golden),
    (12, AppColors.sun),
    (24, Color(0xFF9FD3FF)),
    (40, AppColors.daySky),
    (90, Color(0xFF3EA4FF)),
  ];

  static Color forElevation(double elevation) {
    if (elevation <= _stops.first.$1) return _stops.first.$2;
    for (var i = 1; i < _stops.length; i++) {
      final (e1, c1) = _stops[i];
      if (elevation <= e1) {
        final (e0, c0) = _stops[i - 1];
        return Color.lerp(c0, c1, (elevation - e0) / (e1 - e0))!;
      }
    }
    return _stops.last.$2;
  }

  static const Color _moonlight = Color(0xFF9DB4FF);

  /// [forElevation] lifted toward moonlight where the sky colour is too dark
  /// to read as a small dot on dark glass (twilight and night). Bright
  /// daytime colours pass through unchanged.
  static Color indicatorFor(double elevation) {
    final base = forElevation(elevation);
    final darkness = (1 - base.computeLuminance() / 0.25).clamp(0.0, 1.0);
    return Color.lerp(base, _moonlight, darkness * 0.85)!;
  }

  /// Horizontal gradient of a whole local day from its elevation profile.
  static LinearGradient dayGradient(SolarDay day) {
    final profile = day.elevationProfile;
    final last = profile.length - 1;
    return LinearGradient(
      colors: <Color>[for (final e in profile) forElevation(e)],
      stops: <double>[for (var i = 0; i <= last; i++) i / last],
    );
  }
}

/// 00:00 – 24:00 scrubber with a gradient painted from the real sun curve of
/// the place under the camera (night → twilight → sunrise → golden → day).
/// Emits `HapticFeedback.selectionClick()` exactly when the thumb crosses
/// sunrise, solar noon or sunset.
class SolarTimeSlider extends ConsumerStatefulWidget {
  const SolarTimeSlider({super.key});

  static const double trackHeight = 10;
  static const double thumbRadius = 11;

  @override
  ConsumerState<SolarTimeSlider> createState() => _SolarTimeSliderState();
}

class _SolarTimeSliderState extends ConsumerState<SolarTimeSlider> {
  static const int _maxSecond = Duration.secondsPerDay - 1;

  bool _dragging = false;
  int? _lastSecond;

  SolarDay? _gradientDay;
  LinearGradient? _gradient;

  /// The gradient only changes with the solar day, not with the 1 Hz tick.
  LinearGradient _gradientFor(SolarDay day) {
    if (!identical(day, _gradientDay) || _gradient == null) {
      _gradientDay = day;
      _gradient = SkyPalette.dayGradient(day);
    }
    return _gradient!;
  }

  int _secondAt(double dx, double width) {
    const inset = SolarTimeSlider.thumbRadius;
    final usable = (width - inset * 2).clamp(1.0, double.infinity);
    final t = ((dx - inset) / usable).clamp(0.0, 1.0);
    return (t * _maxSecond).round();
  }

  void _scrub(double dx, double width, SolarDay day) {
    final second = _secondAt(dx, width);
    final previous =
        _lastSecond ?? ref.read(globeControllerProvider).secondOfDay;
    if (second == previous) return;

    final lo = previous < second ? previous : second;
    final hi = previous < second ? second : previous;
    final crossed = day.hapticSeconds.any((e) => e > lo && e <= hi);
    if (crossed) HapticFeedback.selectionClick();

    _lastSecond = second;
    ref.read(globeControllerProvider.notifier).scrubToSecond(second);
  }

  void _begin(double dx, double width, SolarDay day) {
    setState(() => _dragging = true);
    _lastSecond = ref.read(globeControllerProvider).secondOfDay;
    _scrub(dx, width, day);
  }

  void _end() {
    _lastSecond = null;
    if (_dragging) setState(() => _dragging = false);
  }

  @override
  Widget build(BuildContext context) {
    final second = ref.watch(
      globeControllerProvider.select((s) => s.secondOfDay),
    );
    final day = ref.watch(globeControllerProvider.select((s) => s.day));

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return Semantics(
          slider: true,
          value: TimeFormat.hmOfSecond(second),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) =>
                _begin(d.localPosition.dx, width, day),
            onHorizontalDragUpdate: (d) =>
                _scrub(d.localPosition.dx, width, day),
            onHorizontalDragEnd: (_) => _end(),
            onHorizontalDragCancel: _end,
            onTapDown: (d) => _begin(d.localPosition.dx, width, day),
            onTapUp: (_) => _end(),
            onTapCancel: _end,
            child: SizedBox(
              height: 66,
              width: width,
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _SliderPainter(
                    textStyle: DefaultTextStyle.of(context).style,
                    day: day,
                    gradient: _gradientFor(day),
                    second: second,
                    dragging: _dragging,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SliderPainter extends CustomPainter {
  _SliderPainter({
    required this.textStyle,
    required this.day,
    required this.gradient,
    required this.second,
    required this.dragging,
  });

  /// Ambient text style, so painted labels use the app's font.
  final TextStyle textStyle;
  final SolarDay day;
  final LinearGradient gradient;
  final int second;
  final bool dragging;

  static const double _trackTop = 26;
  static const List<FontFeature> _tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    const inset = SolarTimeSlider.thumbRadius;
    const h = SolarTimeSlider.trackHeight;
    final left = inset;
    final right = size.width - inset;
    final width = right - left;
    double xOf(int s) => left + width * (s / 86399.0);

    final track = RRect.fromLTRBR(
      left,
      _trackTop,
      right,
      _trackTop + h,
      const Radius.circular(h / 2),
    );

    // Track: gradient + inner sheen + hairline border.
    canvas.drawRRect(
      track,
      Paint()..shader = gradient.createShader(track.outerRect),
    );
    canvas.drawRRect(
      track,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x40FFFFFF), Color(0x00FFFFFF), Color(0x26000000)],
        ).createShader(track.outerRect),
    );
    canvas.drawRRect(
      track,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = const Color(0x33FFFFFF),
    );

    // Solar event markers above the track.
    void marker(int? s, Color color) {
      if (s == null) return;
      final x = xOf(s);
      canvas.drawLine(
        Offset(x, _trackTop - 7),
        Offset(x, _trackTop - 2),
        Paint()
          ..color = color
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(
        Offset(x, _trackTop - 9.5),
        2.2,
        Paint()..color = color,
      );
    }

    marker(day.sunriseSecond, AppColors.sunrise);
    marker(day.solarNoonSecond, AppColors.sun);
    marker(day.sunsetSecond, AppColors.twilight);

    // Hour labels.
    for (final hour in const [0, 6, 12, 18, 24]) {
      final x = left + width * (hour / 24.0);
      final painter = TextPainter(
        text: TextSpan(
          text: '${hour.toString().padLeft(2, '0')}:00',
          style: textStyle.merge(
            const TextStyle(
              fontSize: 10,
              color: AppColors.textTertiary,
              fontFeatures: _tabular,
            ),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (x - painter.width / 2).clamp(0.0, size.width - painter.width);
      painter.paint(canvas, Offset(dx, _trackTop + h + 9));
    }

    // Thumb.
    final tx = xOf(second);
    final center = Offset(tx, _trackTop + h / 2);
    final elevation = _elevationAt(second);
    final thumbColor = SkyPalette.forElevation(elevation);
    final r = SolarTimeSlider.thumbRadius * (dragging ? 1.12 : 1.0);

    canvas.drawCircle(
      center,
      r + 6,
      Paint()
        ..color = thumbColor.withValues(alpha: dragging ? 0.45 : 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
    );
    canvas.drawCircle(center, r, Paint()..color = const Color(0xFFF7F9FC));
    canvas.drawCircle(center, r - 3.2, Paint()..color = thumbColor);

    // Time bubble while dragging.
    if (dragging) {
      final label = TextPainter(
        text: TextSpan(
          text: TimeFormat.hmOfSecond(second),
          style: textStyle.merge(
            const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.oled,
              fontFeatures: _tabular,
            ),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final bw = label.width + 14;
      final bx = (tx - bw / 2).clamp(0.0, size.width - bw);
      const bubbleBottom = _trackTop - 5;
      final bubble = RRect.fromLTRBR(
        bx,
        bubbleBottom - label.height - 6,
        bx + bw,
        bubbleBottom,
        const Radius.circular(8),
      );
      canvas.drawRRect(bubble, Paint()..color = const Color(0xFFF7F9FC));
      label.paint(
        canvas,
        Offset(bx + 7, bubble.top + (bubble.height - label.height) / 2),
      );
    }
  }

  double _elevationAt(int s) {
    final profile = day.elevationProfile;
    final pos = s / SolarDay.profileStepSeconds;
    final i = pos.floor().clamp(0, profile.length - 1);
    final j = (i + 1).clamp(0, profile.length - 1);
    return lerpDouble(profile[i], profile[j], pos - pos.floor())!;
  }

  @override
  bool shouldRepaint(_SliderPainter old) =>
      old.second != second ||
      old.textStyle != textStyle ||
      old.dragging != dragging ||
      !identical(old.day, day);
}
