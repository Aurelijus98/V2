import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/moon_calculator.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/swipe_dismiss_sheet.dart';
import '../timeline/timeline_controller.dart';

/// The Moon panel: whether it is out (tapping the Moon on the globe toggles
/// it), and on which side of a wide screen, away from the Moon.
typedef MoonPanelState = ({bool open, bool right});

final moonPanelProvider = NotifierProvider<MoonPanelController, MoonPanelState>(
  MoonPanelController.new,
);

class MoonPanelController extends Notifier<MoonPanelState> {
  @override
  MoonPanelState build() => (open: false, right: false);

  void close() {
    if (state.open) state = (open: false, right: state.right);
  }

  /// Opens the panel on the side away from the Moon (at screen [moonX] of a
  /// [width] wide view), or closes it if it is out.
  void toggle({required double moonX, required double width}) {
    state = state.open
        ? (open: false, right: state.right)
        : (open: true, right: moonX < width / 2);
  }
}

/// How the globe shows the Moon (see `shaders/earth.frag`): at its true
/// size, but [shownDistance] Earth radii from the Earth's centre.
abstract final class MoonScale {
  static const double shownDistance = 16;
  static const double radius =
      MoonCalculator.moonRadiusKm / MoonCalculator.earthRadiusKm;
  static const double earthDiameterKm = 2 * MoonCalculator.earthRadiusKm;
  static const double moonDiameterKm = 2 * MoonCalculator.moonRadiusKm;
  static const double meanDistanceKm = 384400;
  static const double shownDistanceKm =
      shownDistance * MoonCalculator.earthRadiusKm;
  static const double lightKmPerSecond = 299792.458;
}

String _km(double km) {
  final digits = km.round().toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(' ');
    out.write(digits[i]);
  }
  return '$out km';
}

/// The slide-out card: why the Moon looks so close, the true sizes and
/// distances, and a to-scale drawing of the Earth and the Moon.
class MoonPanel extends ConsumerWidget {
  const MoonPanel({super.key, this.compact = false});

  /// Phone layout (bottom sheet): tighter type and spacing.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final instant = ref.watch(
      timelineControllerProvider.select((s) => s.instantUtc),
    );
    final nowKm =
        MoonCalculator.at(instant).moonDistance * MoonCalculator.earthRadiusKm;
    final closer = MoonScale.meanDistanceKm / MoonScale.shownDistanceKm;
    const tabular = [ui.FontFeature.tabularFigures()];

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.neutral, AppColors.neutral],
        ),
        borderRadius: BorderRadius.circular(compact ? 22 : 24),
        border: Border.all(color: AppColors.glassBorderStrong, width: 0.9),
        boxShadow: const [
          BoxShadow(
            color: Color(0x99000000),
            blurRadius: 32,
            spreadRadius: -6,
            offset: Offset(0, 14),
          ),
        ],
      ),
      child: SingleChildScrollView(
        // Phones: a pull down at the top moves the sheet (swipe to close).
        physics: compact ? SwipeDismissSheet.physics : null,
        padding: EdgeInsets.fromLTRB(
          compact ? 16 : 20,
          compact ? 12 : 16,
          compact ? 16 : 20,
          compact ? 16 : 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (compact)
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: AppColors.glassBorderStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'THE MOON',
                        style: TextStyle(
                          fontSize: 10.5,
                          letterSpacing: 2.2,
                          fontWeight: FontWeight.w600,
                          color: AppColors.sun,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Earth–Moon true scale and distance',
                        style: TextStyle(
                          fontSize: compact ? 17 : 18.5,
                          height: 1.2,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => ref.read(moonPanelProvider.notifier).close(),
                  tooltip: 'Close',
                  icon: const Icon(LucideIcons.x, size: 20),
                  color: AppColors.textSecondary,
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 36,
                  ),
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'To fit beside the globe, the Moon is drawn about '
              '${closer.toStringAsFixed(1)}× closer than it really is. Its '
              'size is true to scale, and its direction, phase and face are '
              'real for the time you pick: only the distance is shortened.',
              style: const TextStyle(
                fontSize: 13,
                height: 1.45,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              decoration: BoxDecoration(
                color: const Color(0x66000000),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.glassBorder, width: 0.8),
              ),
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
              child: const AspectRatio(
                aspectRatio: 2.35,
                child: CustomPaint(painter: _ScaleDiagramPainter()),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _Stat(
                    label: 'EARTH Ø',
                    value: _km(MoonScale.earthDiameterKm),
                    note: 'equatorial ${_km(12756)}',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _Stat(
                    label: 'MOON Ø',
                    value: _km(3474),
                    note: '27 % of the Earth',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _Stat(
                    label: 'AVERAGE DISTANCE',
                    value: '~${_km(MoonScale.meanDistanceKm)}',
                    note:
                        '${(MoonScale.meanDistanceKm / MoonScale.lightKmPerSecond).toStringAsFixed(2)} light-seconds',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _Stat(
                    label: 'AT THE SHOWN TIME',
                    value: _km(nowKm),
                    note:
                        '${(nowKm / MoonScale.earthDiameterKm).toStringAsFixed(1)} Earth diameters',
                    highlight: true,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'The distance swings between ~${_km(356500)} (perigee) and '
              '~${_km(406700)} (apogee) every month. On the globe the Moon '
              'sits ${_km(MoonScale.shownDistanceKm)} out (16 Earth radii); '
              'eclipse shadows are still cast from its true position.',
              style: const TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: AppColors.textTertiary,
                fontFeatures: tabular,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    required this.note,
    this.highlight = false,
  });

  final String label;
  final String value;
  final String note;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
      decoration: BoxDecoration(
        color: highlight ? const Color(0x1FFFC65C) : const Color(0x0FFFFFFF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: highlight ? const Color(0x40FFC65C) : AppColors.glassBorder,
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5,
              letterSpacing: 1.4,
              fontWeight: FontWeight.w600,
              color: highlight ? AppColors.sun : AppColors.textTertiary,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
                fontFeatures: [ui.FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            note,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10.5,
              color: AppColors.textTertiary,
              fontFeatures: [ui.FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// The Earth and the Moon to one scale: once as the globe shows them
/// (16 Earth radii apart), once as they are (~30 Earth diameters apart),
/// with a ruler in Earth diameters.
class _ScaleDiagramPainter extends CustomPainter {
  const _ScaleDiagramPainter();

  static const Color _ink = Color(0xB3E6ECF5);
  static const Color _faint = Color(0x52E6ECF5);
  static const Color _gold = Color(0xFFFFC65C);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const real = MoonScale.meanDistanceKm / MoonScale.earthDiameterKm;
    const shown = MoonScale.shownDistance / 2; // in Earth diameters
    const moonD = MoonScale.moonDiameterKm / MoonScale.earthDiameterKm;
    const side = 6.0;
    // Earth diameter in px so that Earth, 30.2 diameters and the Moon fit.
    final e = (w - 2 * side) / (0.5 + real + moonD / 2 + 0.6);
    final x0 = side + e / 2 + 0.6 * e;

    final yShown = h * 0.17;
    final yReal = h * 0.56;

    // ── as the globe shows it ──
    _label(canvas, 'ON THE GLOBE', Offset(0, yShown - 20), _faint, 9.5);
    _dashes(canvas, Offset(x0, yShown), Offset(x0 + shown * e, yShown), _faint);
    _earth(canvas, Offset(x0, yShown), e / 2);
    _moon(canvas, Offset(x0 + shown * e, yShown), moonD * e / 2);
    _label(
      canvas,
      '8 Earth Ø · drawn closer',
      Offset(x0 + shown * e + 10, yShown - 6),
      _faint,
      9.5,
    );

    // ── in reality ──
    _label(canvas, 'IN REALITY', Offset(0, yReal - 31), _faint, 9.5);
    final xMoon = x0 + real * e;
    _dashes(canvas, Offset(x0, yReal), Offset(xMoon, yReal), _ink);
    final tick = Paint()
      ..color = _ink
      ..strokeWidth = 1;
    for (var k = 5; k <= 30; k += 5) {
      final x = x0 + k * e;
      canvas.drawLine(Offset(x, yReal - 4), Offset(x, yReal + 4), tick);
      _label(
        canvas,
        '$k×',
        Offset(x, yReal - 17),
        _ink,
        9.5,
        align: TextAlign.center,
      );
    }
    _earth(canvas, Offset(x0, yReal), e / 2);
    _moon(canvas, Offset(xMoon, yReal), moonD * e / 2);

    _label(canvas, 'Earth', Offset(x0 - e / 2 - 0.6 * e, yReal + 9), _ink, 10);
    _label(
      canvas,
      'Ø 12 742 km',
      Offset(x0 - e / 2 - 0.6 * e, yReal + 20),
      _faint,
      9.5,
    );
    _label(
      canvas,
      'Moon',
      Offset(w, yReal + 9),
      _ink,
      10,
      align: TextAlign.right,
    );
    _label(
      canvas,
      'Ø 3 474 km',
      Offset(w, yReal + 20),
      _faint,
      9.5,
      align: TextAlign.right,
    );

    // Bracket under the true distance.
    final yb = h * 0.86;
    final bracket = Paint()
      ..color = _gold
      ..strokeWidth = 1.1
      ..style = PaintingStyle.stroke;
    canvas.drawPath(
      Path()
        ..moveTo(x0, yb - 5)
        ..lineTo(x0, yb)
        ..lineTo(xMoon, yb)
        ..lineTo(xMoon, yb - 5),
      bracket,
    );
    final mid = (x0 + xMoon) / 2;
    final text = _layout(
      'TRUE DISTANCE  ~384 400 km  (30 Earth diameters)',
      _gold,
      10,
      bold: true,
    );
    final box = Rect.fromCenter(
      center: Offset(mid, yb),
      width: text.width + 12,
      height: text.height + 2,
    );
    canvas.drawRect(box, Paint()..color = const Color(0xFF07090E));
    text.paint(canvas, Offset(mid - text.width / 2, yb - text.height / 2));
  }

  void _earth(Canvas canvas, Offset c, double r) {
    canvas.drawCircle(
      c,
      r * 2.4,
      Paint()
        ..shader = ui.Gradient.radial(c, r * 2.4, const [
          Color(0x556EC3FF),
          Color(0x006EC3FF),
        ]),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = ui.Gradient.radial(
          c + Offset(-r * 0.35, -r * 0.35),
          r * 1.3,
          const [Color(0xFF8FD3FF), Color(0xFF2E7BD6), Color(0xFF0B2350)],
          const [0.0, 0.55, 1.0],
        ),
    );
  }

  void _moon(Canvas canvas, Offset c, double r) {
    canvas.drawCircle(
      c,
      r * 2.6,
      Paint()
        ..shader = ui.Gradient.radial(c, r * 2.6, const [
          Color(0x44FFFFFF),
          Color(0x00FFFFFF),
        ]),
    );
    canvas.drawCircle(
      c,
      math.max(r, 1.2),
      Paint()
        ..shader = ui.Gradient.radial(
          c + Offset(-r * 0.3, -r * 0.3),
          r * 1.4,
          const [Color(0xFFF2F2EE), Color(0xFF8E8F94)],
        ),
    );
  }

  void _dashes(Canvas canvas, Offset a, Offset b, Color color) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    final len = (b - a).distance;
    final dir = (b - a) / len;
    for (var t = 0.0; t < len; t += 6) {
      canvas.drawLine(a + dir * t, a + dir * math.min(t + 3, len), paint);
    }
  }

  TextPainter _layout(String s, Color color, double size, {bool bold = false}) {
    return TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          color: color,
          fontSize: size,
          letterSpacing: 0.6,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          fontFeatures: const [ui.FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  void _label(
    Canvas canvas,
    String s,
    Offset at,
    Color color,
    double size, {
    TextAlign align = TextAlign.left,
  }) {
    final tp = _layout(s, color, size);
    final dx = switch (align) {
      TextAlign.center => -tp.width / 2,
      TextAlign.right => -tp.width,
      _ => 0.0,
    };
    tp.paint(canvas, at + Offset(dx, 0));
  }

  @override
  bool shouldRepaint(_ScaleDiagramPainter old) => false;
}
