import 'dart:math' as math;
import 'dart:ui' show BlurStyle, ImageFilter, MaskFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Full-screen OLED splash & loading screen for VeroMaps.
///
/// Runs a 2.6-second Grok-style exponential assembly animation (subtle emerald
/// coordinate grid, exact two-tone metallic "V" chevron, light sweep, emerald
/// laser dot with haptic feedback, blur-to-sharp wordmark, and bottom emerald
/// glow line). When [ready] is false, the splash holds smoothly at the end of
/// its assembly (`0.86`) while the 3D globe finishes preparing underneath, then
/// immediately performs the exit fade-and-scale reveal into the live globe.
class VeroMapsMinimalSplash extends StatefulWidget {
  const VeroMapsMinimalSplash({
    super.key,
    this.onComplete,
    this.ready = true,
    this.error,
  });

  final VoidCallback? onComplete;

  /// Whether the underlying 3D globe is ready to be revealed.
  final bool ready;

  /// Optional fatal boot error message shown if globe initialization fails.
  final String? error;

  @override
  State<VeroMapsMinimalSplash> createState() => _VeroMapsMinimalSplashState();
}

class _VeroMapsMinimalSplashState extends State<VeroMapsMinimalSplash>
    with SingleTickerProviderStateMixin {
  static const double _holdStop = 0.86;
  static const Cubic _expoOut = Cubic(0.16, 1.0, 0.3, 1.0);

  late final AnimationController _controller;

  late final Animation<double> _gridReveal;
  late final Animation<double> _vAssemble;
  late final Animation<double> _lightSweep;
  late final Animation<double> _dotIgnite;
  late final Animation<double> _haloExpand;
  late final Animation<double> _textReveal;
  late final Animation<double> _bottomLine;
  late final Animation<double> _exitFade;

  bool _hapticFired = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();

    // 2.6 s crisp, fast, smooth animation (Grok-style exponential physics).
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    );

    // 1. Subtle emerald background grid & radial glow (0.0 -> 0.45)
    _gridReveal = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.45, curve: Curves.easeOut),
    );

    // 2. Two "V" chevron facets assemble into center (0.05 -> 0.45)
    _vAssemble = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.05, 0.45, curve: _expoOut),
    );

    // 3. Emerald laser point ignites at apex (0.36 -> 0.58)
    _dotIgnite = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.36, 0.58, curve: Curves.easeOutBack),
    );

    // 4. Delicate emerald halo expands around the point (0.38 -> 0.85)
    _haloExpand = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.38, 0.85, curve: Curves.easeOutCubic),
    );

    // 5. Single crisp metallic light sweep across "V" facets (0.40 -> 0.72)
    _lightSweep = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.40, 0.72, curve: Curves.easeInOutCubic),
    );

    // 6. "VeroMaps" & "CARTOGRAPHY OF TRUTH" unblur into focus (0.35 -> 0.72)
    _textReveal = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.35, 0.72, curve: _expoOut),
    );

    // 7. Thin emerald light line along the bottom (0.15 -> 0.85)
    _bottomLine = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.15, 0.85, curve: Curves.easeInOutCubic),
    );

    // 8. Smooth fade + subtle zoom reveal into the 3D globe (0.86 -> 1.0)
    _exitFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(_holdStop, 1.0, curve: Curves.easeIn),
    );

    _controller.addListener(_onTick);
    _controller.addStatusListener(_onStatus);

    if (widget.ready) {
      _controller.forward();
    } else {
      _controller.animateTo(_holdStop);
    }
  }

  @override
  void didUpdateWidget(covariant VeroMapsMinimalSplash oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ready && !oldWidget.ready && !_completed) {
      _controller.forward();
    }
  }

  void _onTick() {
    if (!_hapticFired && _controller.value >= 0.38) {
      _hapticFired = true;
      HapticFeedback.lightImpact();
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && widget.ready && !_completed) {
      _completed = true;
      widget.onComplete?.call();
    }
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onTick)
      ..removeStatusListener(_onStatus)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.error;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final exitOpacity = (1.0 - _exitFade.value).clamp(0.0, 1.0);
          final exitScale = 1.0 + (_exitFade.value * 0.06);
          final textProgress = _textReveal.value.clamp(0.0, 1.0);
          final blurSigma = ((1.0 - textProgress) * 8.0).clamp(0.0, 8.0);
          final gridProgress = _gridReveal.value.clamp(0.0, 1.0);

          final wordmark = Opacity(
            opacity: textProgress,
            child: Transform.translate(
              offset: Offset(0, (1.0 - textProgress) * 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RichText(
                    text: const TextSpan(
                      style: TextStyle(
                        fontSize: 40,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.5,
                        fontFamily: 'Roboto',
                      ),
                      children: [
                        TextSpan(
                          text: 'Vero',
                          style: TextStyle(color: Colors.white),
                        ),
                        TextSpan(
                          text: 'Maps',
                          style: TextStyle(
                            color: Color(0xFF19B86B),
                            shadows: [
                              Shadow(
                                color: Color(0x9919B86B),
                                blurRadius: 22,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'CARTOGRAPHY OF TRUTH',
                    style: TextStyle(
                      color: const Color(0xFFA3B0A8).withValues(alpha: 0.85),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w400,
                      letterSpacing: 3.2 + (1.0 - textProgress) * 3.0,
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 20),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 36),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.cloud_off_rounded,
                            size: 16,
                            color: Color(0xFFFF5A5F),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              error,
                              textAlign: TextAlign.center,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: const Color(0xFFA3B0A8)
                                    .withValues(alpha: 0.9),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );

          return Opacity(
            opacity: exitOpacity,
            child: IgnorePointer(
              ignoring: _exitFade.value > 0.3,
              child: Transform.scale(
                scale: exitScale,
                child: Material(
                  color: Colors.black,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black,
                      gradient: RadialGradient(
                        center: const Alignment(0, -0.10),
                        radius: 0.75,
                        colors: [
                          const Color(0xFF0A2E1B)
                              .withValues(alpha: 0.45 * gridProgress),
                          const Color(0xFF03120A)
                              .withValues(alpha: 0.25 * gridProgress),
                          Colors.black,
                        ],
                      ),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 280,
                                height: 280,
                                child: CustomPaint(
                                  painter: _VeroMapsExactLogoPainter(
                                    gridProgress: gridProgress,
                                    assembleProgress:
                                        _vAssemble.value.clamp(0.0, 1.0),
                                    sweepProgress:
                                        _lightSweep.value.clamp(0.0, 1.0),
                                    dotProgress: _dotIgnite.value,
                                    haloProgress:
                                        _haloExpand.value.clamp(0.0, 1.0),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              if (blurSigma > 0.05)
                                ImageFiltered(
                                  imageFilter: ImageFilter.blur(
                                    sigmaX: blurSigma,
                                    sigmaY: blurSigma,
                                  ),
                                  child: wordmark,
                                )
                              else
                                wordmark,
                            ],
                          ),
                        ),
                        Positioned(
                          left: 56,
                          right: 56,
                          bottom: 58,
                          child: _MinimalGlowLine(
                            progress: _bottomLine.value.clamp(0.0, 1.0),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Thin emerald glow line at the bottom edge (pure minimal, no percentages).
class _MinimalGlowLine extends StatelessWidget {
  const _MinimalGlowLine({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 16,
      child: Center(
        child: FractionallySizedBox(
          widthFactor: progress.clamp(0.05, 1.0),
          child: Container(
            height: 1.5,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Colors.transparent,
                  const Color(0xFF19B86B).withValues(alpha: 0.5),
                  const Color(0xFF6EE7B7),
                  const Color(0xFF19B86B).withValues(alpha: 0.5),
                  Colors.transparent,
                ],
                stops: const [0.0, 0.25, 0.5, 0.75, 1.0],
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF19B86B).withValues(alpha: 0.65),
                  blurRadius: 12,
                  spreadRadius: 0.5,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Draws the exact VeroMaps mark: cartographic coordinate grid, 4 season/compass
/// corner emblems (leaf, sun, 8-point star, snowflake), two-tone metallic "V"
/// chevron with center seam, metallic sheen sweep, and emerald apex dot.
class _VeroMapsExactLogoPainter extends CustomPainter {
  const _VeroMapsExactLogoPainter({
    required this.gridProgress,
    required this.assembleProgress,
    required this.sweepProgress,
    required this.dotProgress,
    required this.haloProgress,
  });

  final double gridProgress;
  final double assembleProgress;
  final double sweepProgress;
  final double dotProgress;
  final double haloProgress;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w * 0.5, h * 0.5);

    // --- 1. CARTOGRAPHIC BACKGROUND GRID & 4 CORNER MARKS ---
    if (gridProgress > 0) {
      final linePaint = Paint()
        ..color =
            const Color(0xFF1D6B44).withValues(alpha: 0.24 * gridProgress)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85;

      // Inner solid circle & outer dashed circle.
      canvas.drawCircle(center, w * 0.26, linePaint);
      _drawDashedCircle(canvas, center, w * 0.39, 44, linePaint);

      // Vertical & horizontal dashed center axes.
      _drawDashedLine(
        canvas,
        Offset(center.dx, h * 0.06),
        Offset(center.dx, h * 0.94),
        linePaint,
      );
      _drawDashedLine(
        canvas,
        Offset(w * 0.06, center.dy),
        Offset(w * 0.94, center.dy),
        linePaint,
      );

      // Subtle framing lines + 4 emerald intersection dots.
      final subtleLine = Paint()
        ..color =
            const Color(0xFF1D6B44).withValues(alpha: 0.14 * gridProgress)
        ..strokeWidth = 0.7;

      canvas.drawLine(
        Offset(w * 0.08, h * 0.28),
        Offset(w * 0.92, h * 0.28),
        subtleLine,
      );
      canvas.drawLine(
        Offset(w * 0.08, h * 0.72),
        Offset(w * 0.92, h * 0.72),
        subtleLine,
      );
      canvas.drawLine(
        Offset(w * 0.28, h * 0.08),
        Offset(w * 0.28, h * 0.92),
        subtleLine,
      );
      canvas.drawLine(
        Offset(w * 0.72, h * 0.08),
        Offset(w * 0.72, h * 0.92),
        subtleLine,
      );

      final intersectDot = Paint()
        ..color =
            const Color(0xFF287D52).withValues(alpha: 0.55 * gridProgress);
      for (final pt in <Offset>[
        Offset(w * 0.28, h * 0.28),
        Offset(w * 0.72, h * 0.28),
        Offset(w * 0.28, h * 0.72),
        Offset(w * 0.72, h * 0.72),
      ]) {
        canvas.drawCircle(pt, 1.5, intersectDot);
      }

      // 4 exact corner emblems from the VeroMaps icon:
      // top-left leaf, top-right sun, bottom-left 8-point star, bottom-right snowflake.
      final iconStroke = Paint()
        ..color =
            const Color(0xFF287D52).withValues(alpha: 0.45 * gridProgress)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.95
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final iconFill = Paint()
        ..color =
            const Color(0xFF287D52).withValues(alpha: 0.16 * gridProgress)
        ..style = PaintingStyle.fill;

      _drawLeaf(canvas, Offset(w * 0.28, h * 0.175), 6.2, iconStroke, iconFill);
      _drawSun(canvas, Offset(w * 0.72, h * 0.175), 5.6, iconStroke, iconFill);
      _drawStar8(
        canvas,
        Offset(w * 0.28, h * 0.83),
        6.2,
        iconStroke,
        iconFill,
      );
      _drawSnowflake(canvas, Offset(w * 0.72, h * 0.83), 5.4, iconStroke);
    }

    // --- 2. EXACT TWO-TONE METALLIC "V" CHEVRON ---
    final spread = (1.0 - assembleProgress) * 18.0;
    final yOffset = (1.0 - assembleProgress) * -10.0;

    final topLeft = Offset(w * 0.23 - spread, h * 0.26 + yOffset);
    final topRight = Offset(w * 0.77 + spread, h * 0.26 + yOffset);
    final centerDip = Offset(w * 0.50, h * 0.43 + yOffset);
    final bottomTip = Offset(w * 0.50, h * 0.75 + yOffset);

    final leftPath = Path()
      ..moveTo(topLeft.dx, topLeft.dy)
      ..lineTo(centerDip.dx - 1.2, centerDip.dy)
      ..lineTo(bottomTip.dx - 1.2, bottomTip.dy)
      ..close();

    final rightPath = Path()
      ..moveTo(topRight.dx, topRight.dy)
      ..lineTo(centerDip.dx + 1.2, centerDip.dy)
      ..lineTo(bottomTip.dx + 1.2, bottomTip.dy)
      ..close();

    // Subtle elevation shadow beneath the chevron.
    if (assembleProgress > 0.05) {
      final shadowPaint = Paint()
        ..color = Colors.black.withValues(alpha: 0.55 * assembleProgress)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
      canvas
        ..save()
        ..translate(0, 6)
        ..drawPath(leftPath, shadowPaint)
        ..drawPath(rightPath, shadowPaint)
        ..restore();
    }

    // Left facet (sage grey).
    final leftPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          const Color(0xFF9EB3AC).withValues(alpha: assembleProgress),
          const Color(0xFF7B938C).withValues(alpha: assembleProgress),
          const Color(0xFF667F78).withValues(alpha: assembleProgress),
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    // Right facet (cool silver).
    final rightPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
        colors: [
          const Color(0xFFD2DAE3).withValues(alpha: assembleProgress),
          const Color(0xFFB5BFC9).withValues(alpha: assembleProgress),
          const Color(0xFFA0ABB8).withValues(alpha: assembleProgress),
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    canvas.drawPath(leftPath, leftPaint);
    canvas.drawPath(rightPath, rightPaint);

    // Deep emerald vertical center seam between the two facets.
    final dividerPaint = Paint()
      ..color = const Color(0xFF042213).withValues(alpha: assembleProgress)
      ..strokeWidth = 2.4;
    canvas.drawLine(centerDip, bottomTip, dividerPaint);

    // --- 3. SINGLE METALLIC LIGHT SWEEP ---
    if (sweepProgress > 0.0 && sweepProgress < 1.0) {
      final fullV = Path()
        ..addPath(leftPath, Offset.zero)
        ..addPath(rightPath, Offset.zero);

      canvas.save();
      canvas.clipPath(fullV);
      final sweepX = (sweepProgress * 2.2 - 0.6) * w;
      final sheenPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: 0.45),
            Colors.white.withValues(alpha: 0.0),
          ],
          stops: const [0.35, 0.5, 0.65],
        ).createShader(Rect.fromLTWH(sweepX - w * 0.4, 0, w * 0.8, h));
      canvas.drawRect(Rect.fromLTWH(0, 0, w, h), sheenPaint);
      canvas.restore();
    }

    // --- 4. EMERALD LASER APEX POINT & EXPANDING HALO ---
    if (dotProgress > 0.0) {
      final dotScale = dotProgress.clamp(0.0, 1.25);
      final dotAlpha = dotProgress.clamp(0.0, 1.0);

      final haloRadius = 8.0 + (haloProgress * 26.0);
      final haloOpacity =
          (1.0 - (haloProgress * 0.65)).clamp(0.0, 1.0) * 0.45;
      final haloPaint = Paint()
        ..color = const Color(0xFF19E67A).withValues(alpha: haloOpacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2;
      canvas.drawCircle(bottomTip, haloRadius, haloPaint);

      final glowPaint = Paint()
        ..color = const Color(0xFF19E67A).withValues(alpha: 0.75 * dotAlpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
      canvas.drawCircle(bottomTip, 7.5 * dotScale, glowPaint);

      final outerDot = Paint()
        ..color = const Color(0xFF19E67A).withValues(alpha: dotAlpha);
      canvas.drawCircle(bottomTip, 4.2 * dotScale, outerDot);

      final innerDot = Paint()
        ..color = Colors.white.withValues(alpha: dotAlpha);
      canvas.drawCircle(bottomTip, 1.8 * dotScale, innerDot);
    }
  }

  void _drawDashedCircle(
    Canvas canvas,
    Offset center,
    double radius,
    int dashes,
    Paint paint,
  ) {
    final step = (2 * math.pi) / dashes;
    for (int i = 0; i < dashes; i++) {
      final start = i * step;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start,
        step * 0.45,
        false,
        paint,
      );
    }
  }

  void _drawDashedLine(Canvas canvas, Offset p1, Offset p2, Paint paint) {
    const dashLen = 4.0;
    const gapLen = 5.0;
    final dx = p2.dx - p1.dx;
    final dy = p2.dy - p1.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    final steps = (dist / (dashLen + gapLen)).floor();
    for (int i = 0; i < steps; i++) {
      final t1 = (i * (dashLen + gapLen)) / dist;
      final t2 = ((i * (dashLen + gapLen)) + dashLen) / dist;
      canvas.drawLine(
        Offset(p1.dx + dx * t1, p1.dy + dy * t1),
        Offset(p1.dx + dx * t2, p1.dy + dy * t2),
        paint,
      );
    }
  }

  void _drawLeaf(
    Canvas canvas,
    Offset c,
    double r,
    Paint stroke,
    Paint fill,
  ) {
    final leaf = Path()
      ..moveTo(c.dx, c.dy - r)
      ..quadraticBezierTo(c.dx + r * 0.85, c.dy - r * 0.1, c.dx, c.dy + r)
      ..quadraticBezierTo(c.dx - r * 0.85, c.dy - r * 0.1, c.dx, c.dy - r)
      ..close();
    canvas.drawPath(leaf, fill);
    canvas.drawPath(leaf, stroke);
    canvas.drawLine(Offset(c.dx, c.dy - r * 0.7), Offset(c.dx, c.dy + r), stroke);
    canvas.drawLine(
      Offset(c.dx, c.dy),
      Offset(c.dx + r * 0.38, c.dy - r * 0.25),
      stroke,
    );
    canvas.drawLine(
      Offset(c.dx, c.dy + r * 0.35),
      Offset(c.dx - r * 0.35, c.dy + r * 0.08),
      stroke,
    );
  }

  void _drawSun(
    Canvas canvas,
    Offset c,
    double r,
    Paint stroke,
    Paint fill,
  ) {
    final core = Paint()
      ..color = stroke.color
      ..style = PaintingStyle.fill;
    canvas.drawCircle(c, r * 0.42, core);
    canvas.drawCircle(c, r * 0.42, fill);
    for (int i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      canvas.drawLine(
        Offset(c.dx + math.cos(a) * r * 0.78, c.dy + math.sin(a) * r * 0.78),
        Offset(c.dx + math.cos(a) * r * 1.38, c.dy + math.sin(a) * r * 1.38),
        stroke,
      );
    }
  }

  void _drawStar8(
    Canvas canvas,
    Offset c,
    double r,
    Paint stroke,
    Paint fill,
  ) {
    final path = Path();
    const points = 8;
    for (int i = 0; i < points * 2; i++) {
      final a = -math.pi / 2 + i * math.pi / points;
      final rad = i.isEven ? r : r * 0.46;
      final px = c.dx + math.cos(a) * rad;
      final py = c.dy + math.sin(a) * rad;
      if (i == 0) {
        path.moveTo(px, py);
      } else {
        path.lineTo(px, py);
      }
    }
    path.close();
    canvas.drawPath(path, fill);
    canvas.drawPath(path, stroke);
  }

  void _drawSnowflake(Canvas canvas, Offset c, double r, Paint stroke) {
    canvas.drawCircle(c, r * 0.22, stroke);
    for (int i = 0; i < 6; i++) {
      final a = i * math.pi / 3;
      canvas.drawLine(
        Offset(c.dx + math.cos(a) * r * 0.28, c.dy + math.sin(a) * r * 0.28),
        Offset(c.dx + math.cos(a) * r * 1.25, c.dy + math.sin(a) * r * 1.25),
        stroke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _VeroMapsExactLogoPainter oldDelegate) =>
      oldDelegate.gridProgress != gridProgress ||
      oldDelegate.assembleProgress != assembleProgress ||
      oldDelegate.sweepProgress != sweepProgress ||
      oldDelegate.dotProgress != dotProgress ||
      oldDelegate.haloProgress != haloProgress;
}
