import 'dart:math' as math;
import 'dart:ui' show BlurStyle, ImageFilter, MaskFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Full-screen OLED splash & loading screen for VeroMaps (2026 flagship craft).
///
/// Combines Grok / minimal dark spatial physics with rich procedural GPU canvas
/// lighting (zero extra bitmap assets, 60–120 FPS):
///  * Volumetric emerald aurora mist breathing behind the emblem over pure OLED black.
///  * Precision laser-drawn cartographic grid + magnetic-north dial lock + radar sweep
///    illuminating the 4 corner season/compass marks (leaf, sun, 8-point star, snowflake).
///  * 3D perspective pitch-in of the two-tone brushed metallic "V" chevron with
///    bevel highlights, single specular light sweep, and physical emerald bounce light
///    from the laser apex dot.
///  * Dual-ring emerald apex ignition (persistent fine halo + dissipating shockwave)
///    paired with a light haptic click.
///  * Optical blur-to-sharp wordmark ("VeroMaps" / "CARTOGRAPHY OF TRUTH") and a
///    razor-thin glowing emerald horizon beam along the bottom.
///
/// When [ready] is false, the splash holds gracefully at `0.86` while the 3D
/// globe loads in parallel underneath, then seamlessly scales/fades straight
/// into the live globe once [ready] becomes true.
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
  late final Animation<double> _radarSweep;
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

    // 2.6 s crisp, intentional timing with exponential deceleration.
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    );

    // 1. Volumetric emerald mist & laser-etched coordinate grid (0.0 -> 0.45)
    _gridReveal = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.45, curve: Curves.easeOut),
    );

    // 1b. Subtle magnetic-north radar sweep illuminating corner emblems (0.04 -> 0.56)
    _radarSweep = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.04, 0.56, curve: Curves.easeOutCubic),
    );

    // 2. Two brushed-metal "V" facets converge & unfold in 3D perspective (0.05 -> 0.45)
    _vAssemble = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.05, 0.45, curve: _expoOut),
    );

    // 3. Emerald laser point ignites at apex with subtle overshoot (0.36 -> 0.58)
    _dotIgnite = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.36, 0.58, curve: Curves.easeOutBack),
    );

    // 4. Dual emerald rings expand around the laser point (0.38 -> 0.86)
    _haloExpand = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.38, 0.86, curve: Curves.easeOutCubic),
    );

    // 5. Crisp diagonal specular sweep across the metallic "V" (0.40 -> 0.72)
    _lightSweep = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.40, 0.72, curve: Curves.easeInOutCubic),
    );

    // 6. Optical blur-to-sharp reveal for "VeroMaps" & tagline (0.35 -> 0.72)
    _textReveal = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.35, 0.72, curve: _expoOut),
    );

    // 7. Bottom emerald energy horizon beam (0.14 -> 0.86)
    _bottomLine = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.14, 0.86, curve: Curves.easeInOutCubic),
    );

    // 8. Spatial scale-through exit into the live 3D globe (0.86 -> 1.0)
    _exitFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(_holdStop, 1.0, curve: Curves.easeInCubic),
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
          final t = _controller.value;
          final exitOpacity = (1.0 - _exitFade.value).clamp(0.0, 1.0);
          final exitScale = 1.0 + (_exitFade.value * 0.07);
          final textProgress = _textReveal.value.clamp(0.0, 1.0);
          final blurSigma = ((1.0 - textProgress) * 7.5).clamp(0.0, 7.5);
          final gridProgress = _gridReveal.value.clamp(0.0, 1.0);
          final assemble = _vAssemble.value.clamp(0.0, 1.0);

          // Subtle 3D spatial pitch-in as the emblem locks into place.
          final logoTransform = Matrix4.identity()
            ..setEntry(3, 2, 0.0014)
            ..rotateX((1.0 - assemble) * 0.26);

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
                        fontSize: 42,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.6,
                        height: 1.05,
                        fontFamily: 'Roboto',
                      ),
                      children: [
                        TextSpan(
                          text: 'Vero',
                          style: TextStyle(
                            color: Colors.white,
                            shadows: [
                              Shadow(
                                color: Color(0x33FFFFFF),
                                blurRadius: 12,
                              ),
                            ],
                          ),
                        ),
                        TextSpan(
                          text: 'Maps',
                          style: TextStyle(
                            color: Color(0xFF19C872),
                            shadows: [
                              Shadow(
                                color: Color(0xB319E67A),
                                blurRadius: 10,
                              ),
                              Shadow(
                                color: Color(0x8819B86B),
                                blurRadius: 28,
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
                      color: const Color(0xFFA3B0A8).withValues(alpha: 0.82),
                      fontSize: 11.2,
                      fontWeight: FontWeight.w400,
                      letterSpacing: 3.3 + (1.0 - textProgress) * 3.0,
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
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // 1. Pure OLED black + drifting volumetric emerald mist.
                      CustomPaint(
                        painter: _EmeraldMistPainter(
                          progress: gridProgress,
                          phase: t,
                          dotEnergy: _dotIgnite.value.clamp(0.0, 1.0),
                        ),
                      ),

                      // 2. Centered emblem (with subtle 3D spatial pitch) + wordmark.
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Transform(
                              alignment: Alignment.center,
                              transform: logoTransform,
                              child: SizedBox(
                                width: 300,
                                height: 300,
                                child: CustomPaint(
                                  painter: _VeroMapsExactLogoPainter(
                                    gridProgress: gridProgress,
                                    radarProgress:
                                        _radarSweep.value.clamp(0.0, 1.0),
                                    assembleProgress: assemble,
                                    sweepProgress:
                                        _lightSweep.value.clamp(0.0, 1.0),
                                    dotProgress: _dotIgnite.value,
                                    haloProgress:
                                        _haloExpand.value.clamp(0.0, 1.0),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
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

                      // 3. Razor-thin glowing emerald energy horizon beam.
                      Positioned(
                        left: 44,
                        right: 44,
                        bottom: 54,
                        child: _MinimalGlowLine(
                          progress: _bottomLine.value.clamp(0.0, 1.0),
                          glint: _lightSweep.value.clamp(0.0, 1.0),
                        ),
                      ),
                    ],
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

/// Soft volumetric emerald aurora wisps breathing over pure OLED black,
/// giving subtle 2026 atmospheric depth without muddying the black edges.
class _EmeraldMistPainter extends CustomPainter {
  const _EmeraldMistPainter({
    required this.progress,
    required this.phase,
    required this.dotEnergy,
  });

  final double progress;
  final double phase;
  final double dotEnergy;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0.001) return;
    final cx = size.width * 0.5;
    final cy = size.height * 0.44;
    final rBase = math.min(size.width, size.height) * 0.44;

    // Deep ambient emerald core glow.
    final coreRect = Rect.fromCircle(center: Offset(cx, cy), radius: rBase);
    final corePaint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF0C3B22).withValues(alpha: 0.44 * progress),
          const Color(0xFF041A0E).withValues(alpha: 0.24 * progress),
          Colors.black.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.52, 1.0],
      ).createShader(coreRect);
    canvas.drawCircle(Offset(cx, cy), rBase, corePaint);

    // 3 drifting organic mist wisps (matching the smoky emerald nebula aura).
    void drawWisp(
      double dx,
      double dy,
      double radius,
      Color color,
      double alpha,
    ) {
      final center = Offset(cx + dx, cy + dy);
      final paint = Paint()
        ..color = color.withValues(alpha: (alpha * progress).clamp(0.0, 1.0))
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.65);
      canvas.drawCircle(center, radius * 0.58, paint);
    }

    final a = phase * math.pi * 1.4;
    drawWisp(
      -rBase * 0.26 + math.cos(a) * 14,
      rBase * 0.08 + math.sin(a * 0.8) * 10,
      rBase * 0.42,
      const Color(0xFF146138),
      0.20,
    );
    drawWisp(
      rBase * 0.28 + math.sin(a * 1.1) * 14,
      -rBase * 0.10 + math.cos(a * 0.9) * 10,
      rBase * 0.38,
      const Color(0xFF105230),
      0.18,
    );
    drawWisp(
      math.sin(a * 0.7) * 10,
      rBase * 0.24 - dotEnergy * 8,
      rBase * 0.34,
      const Color(0xFF19B86B),
      0.10 + 0.08 * dotEnergy,
    );
  }

  @override
  bool shouldRepaint(covariant _EmeraldMistPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.phase != phase ||
      oldDelegate.dotEnergy != dotEnergy;
}

/// Thin emerald laser horizon beam at the bottom edge with intense center core
/// and subtle traveling specular spark.
class _MinimalGlowLine extends StatelessWidget {
  const _MinimalGlowLine({required this.progress, required this.glint});

  final double progress;
  final double glint;

  @override
  Widget build(BuildContext context) {
    final width = progress.clamp(0.06, 1.0);
    return SizedBox(
      height: 18,
      child: Center(
        child: FractionallySizedBox(
          widthFactor: width,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Soft wide emerald atmosphere around the beam.
              Container(
                height: 6,
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    radius: 6.5,
                    colors: [
                      const Color(0xFF19E67A)
                          .withValues(alpha: 0.38 * progress),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
              // Razor-sharp core beam.
              Container(
                height: 1.6,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Colors.transparent,
                      const Color(0xFF19B86B).withValues(alpha: 0.42),
                      const Color(0xFF6EE7B7),
                      const Color(0xFFD1FAE5),
                      const Color(0xFF6EE7B7),
                      const Color(0xFF19B86B).withValues(alpha: 0.42),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.22, 0.42, 0.5, 0.58, 0.78, 1.0],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF19E67A).withValues(alpha: 0.72),
                      blurRadius: 12,
                      spreadRadius: 0.6,
                    ),
                  ],
                ),
              ),
              // Subtle traveling highlight spark along the beam.
              if (glint > 0.02 && glint < 0.98)
                Align(
                  alignment: Alignment(glint * 1.6 - 0.8, 0),
                  child: Container(
                    width: 28,
                    height: 2.2,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      gradient: LinearGradient(
                        colors: [
                          Colors.transparent,
                          Colors.white.withValues(alpha: 0.85),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Draws the exact VeroMaps mark: laser-etched coordinate grid with magnetic
/// north dial lock, 4 corner emblems (leaf, sun, 8-point star, snowflake),
/// two-tone brushed metallic "V" chevron with specular edge bevels & emerald
/// bounce light, light sweep, and dual-ring emerald laser apex point.
class _VeroMapsExactLogoPainter extends CustomPainter {
  const _VeroMapsExactLogoPainter({
    required this.gridProgress,
    required this.radarProgress,
    required this.assembleProgress,
    required this.sweepProgress,
    required this.dotProgress,
    required this.haloProgress,
  });

  final double gridProgress;
  final double radarProgress;
  final double assembleProgress;
  final double sweepProgress;
  final double dotProgress;
  final double haloProgress;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w * 0.5, h * 0.5);

    // --- 1. PRECISION CARTOGRAPHIC GRID + DIAL LOCK + 4 CORNER MARKS ---
    if (gridProgress > 0) {
      final linePaint = Paint()
        ..color =
            const Color(0xFF1D6B44).withValues(alpha: 0.26 * gridProgress)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85;

      // Inner solid circle draws smoothly around 360°.
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: w * 0.255),
        -math.pi / 2,
        math.pi * 2 * gridProgress,
        false,
        linePaint,
      );

      // Outer dashed compass circle locks delicately into magnetic north.
      final dialAngle = (1.0 - gridProgress) * -0.18;
      canvas
        ..save()
        ..translate(center.dx, center.dy)
        ..rotate(dialAngle)
        ..translate(-center.dx, -center.dy);
      _drawDashedCircle(canvas, center, w * 0.39, 48, linePaint);
      canvas.restore();

      // Subtle emerald radar sweep arc tracing the outer ring once.
      if (radarProgress > 0.0 && radarProgress < 1.0) {
        final sweepAlpha =
            math.sin(radarProgress * math.pi).clamp(0.0, 1.0) * 0.42;
        final arcStart = -math.pi / 2 + radarProgress * math.pi * 2 - 0.65;
        final radarPaint = Paint()
          ..shader = SweepGradient(
            startAngle: 0,
            endAngle: 0.65,
            colors: [
              const Color(0xFF19E67A).withValues(alpha: 0.0),
              const Color(0xFF19E67A).withValues(alpha: sweepAlpha),
            ],
            transform: GradientRotation(arcStart),
          ).createShader(Rect.fromCircle(center: center, radius: w * 0.39))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: w * 0.39),
          arcStart,
          0.65,
          false,
          radarPaint,
        );
      }

      // Dashed vertical & horizontal crosshair axes expanding from center.
      final span = 0.44 * gridProgress;
      _drawDashedLine(
        canvas,
        Offset(center.dx, h * (0.5 - span)),
        Offset(center.dx, h * (0.5 + span)),
        linePaint,
      );
      _drawDashedLine(
        canvas,
        Offset(w * (0.5 - span), center.dy),
        Offset(w * (0.5 + span), center.dy),
        linePaint,
      );

      // Framing hairlines drawing smoothly from intersections.
      final subtleLine = Paint()
        ..color =
            const Color(0xFF1D6B44).withValues(alpha: 0.15 * gridProgress)
        ..strokeWidth = 0.7;
      final hSpan = 0.42 * gridProgress;
      canvas.drawLine(
        Offset(w * (0.5 - hSpan), h * 0.28),
        Offset(w * (0.5 + hSpan), h * 0.28),
        subtleLine,
      );
      canvas.drawLine(
        Offset(w * (0.5 - hSpan), h * 0.72),
        Offset(w * (0.5 + hSpan), h * 0.72),
        subtleLine,
      );
      canvas.drawLine(
        Offset(w * 0.28, h * (0.5 - hSpan)),
        Offset(w * 0.28, h * (0.5 + hSpan)),
        subtleLine,
      );
      canvas.drawLine(
        Offset(w * 0.72, h * (0.5 - hSpan)),
        Offset(w * 0.72, h * (0.5 + hSpan)),
        subtleLine,
      );

      // 4 crisp intersection nodes.
      final intersectDot = Paint()
        ..color =
            const Color(0xFF287D52).withValues(alpha: 0.6 * gridProgress);
      for (final pt in <Offset>[
        Offset(w * 0.28, h * 0.28),
        Offset(w * 0.72, h * 0.28),
        Offset(w * 0.28, h * 0.72),
        Offset(w * 0.72, h * 0.72),
      ]) {
        canvas.drawCircle(pt, 1.5, intersectDot);
      }

      // 4 exact corner emblems illuminated progressively as the radar passes.
      double emblemAlpha(double delay) =>
          ((radarProgress - delay) / 0.28).clamp(0.0, 1.0) * gridProgress;

      void drawEmblem(
        double delay,
        void Function(Paint stroke, Paint fill) draw,
      ) {
        final a = emblemAlpha(delay);
        if (a <= 0.01) return;
        final stroke = Paint()
          ..color = const Color(0xFF2E8B5C).withValues(alpha: 0.50 * a)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.95
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        final fill = Paint()
          ..color = const Color(0xFF2E8B5C).withValues(alpha: 0.18 * a)
          ..style = PaintingStyle.fill;
        draw(stroke, fill);
      }

      drawEmblem(
        0.04,
        (s, f) => _drawSun(canvas, Offset(w * 0.72, h * 0.17), 5.6, s, f),
      );
      drawEmblem(
        0.18,
        (s, _) => _drawSnowflake(canvas, Offset(w * 0.72, h * 0.83), 5.5, s),
      );
      drawEmblem(
        0.32,
        (s, f) => _drawStar8(canvas, Offset(w * 0.28, h * 0.83), 6.2, s, f),
      );
      drawEmblem(
        0.46,
        (s, f) => _drawLeaf(canvas, Offset(w * 0.28, h * 0.17), 6.2, s, f),
      );
    }

    // --- 2. EXACT TWO-TONE BRUSHED METALLIC "V" CHEVRON ---
    final spread = (1.0 - assembleProgress) * 18.0;
    final yOffset = (1.0 - assembleProgress) * -10.0;

    final topLeft = Offset(w * 0.19 - spread, h * 0.25 + yOffset);
    final topRight = Offset(w * 0.81 + spread, h * 0.25 + yOffset);
    final centerDip = Offset(w * 0.50, h * 0.42 + yOffset);
    final bottomTip = Offset(w * 0.50, h * 0.77 + yOffset);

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

    // Soft elevation drop shadow beneath the chevron.
    if (assembleProgress > 0.05) {
      final shadowPaint = Paint()
        ..color = Colors.black.withValues(alpha: 0.62 * assembleProgress)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14);
      canvas
        ..save()
        ..translate(0, 7)
        ..drawPath(leftPath, shadowPaint)
        ..drawPath(rightPath, shadowPaint)
        ..restore();
    }

    // Left facet (sage titanium).
    final leftPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          const Color(0xFFA2B8B0).withValues(alpha: assembleProgress),
          const Color(0xFF7B948D).withValues(alpha: assembleProgress),
          const Color(0xFF607872).withValues(alpha: assembleProgress),
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    // Right facet (cool brushed silver).
    final rightPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
        colors: [
          const Color(0xFFD8E0E8).withValues(alpha: assembleProgress),
          const Color(0xFFB7C2CD).withValues(alpha: assembleProgress),
          const Color(0xFF9AA6B4).withValues(alpha: assembleProgress),
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    canvas.drawPath(leftPath, leftPaint);
    canvas.drawPath(rightPath, rightPaint);

    // Physical emerald bounce light cast up onto the metal facets by the laser dot.
    final fullV = Path()
      ..addPath(leftPath, Offset.zero)
      ..addPath(rightPath, Offset.zero);
    if (dotProgress > 0.02) {
      final bounceAlpha = (dotProgress.clamp(0.0, 1.0) * 0.28).clamp(0.0, 1.0);
      final bounceRadius = w * 0.26;
      canvas
        ..save()
        ..clipPath(fullV);
      final bouncePaint = Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFF19E67A).withValues(alpha: bounceAlpha),
            const Color(0xFF19B86B).withValues(alpha: bounceAlpha * 0.35),
            Colors.transparent,
          ],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(
          Rect.fromCircle(center: bottomTip, radius: bounceRadius),
        );
      canvas.drawCircle(bottomTip, bounceRadius, bouncePaint);
      canvas.restore();
    }

    // Razor-thin specular bevel rim along the top leading edges.
    if (assembleProgress > 0.2) {
      final bevelAlpha = (assembleProgress * 0.45).clamp(0.0, 1.0);
      final bevelPaint = Paint()
        ..color = Colors.white.withValues(alpha: bevelAlpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8;
      canvas.drawLine(topRight, Offset(centerDip.dx + 1.2, centerDip.dy), bevelPaint);
      canvas.drawLine(
        topLeft,
        Offset(centerDip.dx - 1.2, centerDip.dy),
        Paint()
          ..color = const Color(0xFFD6EDE3).withValues(alpha: bevelAlpha * 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7,
      );
    }

    // Crisp deep-emerald center split seam.
    final dividerPaint = Paint()
      ..color = const Color(0xFF042213).withValues(alpha: assembleProgress)
      ..strokeWidth = 2.4;
    canvas.drawLine(centerDip, bottomTip, dividerPaint);

    // --- 3. SINGLE METALLIC SPECULAR LIGHT SWEEP ---
    if (sweepProgress > 0.0 && sweepProgress < 1.0) {
      canvas
        ..save()
        ..clipPath(fullV);
      final sweepX = (sweepProgress * 2.2 - 0.6) * w;
      final sheenPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: 0.52),
            Colors.white.withValues(alpha: 0.0),
          ],
          stops: const [0.36, 0.5, 0.64],
        ).createShader(Rect.fromLTWH(sweepX - w * 0.4, 0, w * 0.8, h));
      canvas.drawRect(Rect.fromLTWH(0, 0, w, h), sheenPaint);
      canvas.restore();
    }

    // --- 4. DUAL-RING EMERALD LASER APEX IGNITION ---
    if (dotProgress > 0.0) {
      final dotScale = dotProgress.clamp(0.0, 1.25);
      final dotAlpha = dotProgress.clamp(0.0, 1.0);

      // Persistent fine emerald halo circle around the apex (signature mockup ring).
      final settledHaloR = 11.0 + math.min(1.0, haloProgress * 1.6) * 14.0;
      final settledHaloPaint = Paint()
        ..color = const Color(0xFF19E67A)
            .withValues(alpha: (0.34 * dotAlpha).clamp(0.0, 1.0))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1;
      canvas.drawCircle(bottomTip, settledHaloR, settledHaloPaint);

      // Secondary whisper-thin shockwave ring expanding & dissipating.
      final pulseR = 10.0 + (haloProgress * 36.0);
      final pulseOpacity =
          (1.0 - haloProgress).clamp(0.0, 1.0) * 0.36 * dotAlpha;
      if (pulseOpacity > 0.01) {
        final pulsePaint = Paint()
          ..color = const Color(0xFF6EE7B7).withValues(alpha: pulseOpacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9;
        canvas.drawCircle(bottomTip, pulseR, pulsePaint);
      }

      // Wide atmospheric emerald bloom + tight laser glow.
      final wideGlow = Paint()
        ..color = const Color(0xFF19B86B).withValues(alpha: 0.45 * dotAlpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 20);
      canvas.drawCircle(bottomTip, 13.0 * dotScale, wideGlow);

      final tightGlow = Paint()
        ..color = const Color(0xFF19E67A).withValues(alpha: 0.85 * dotAlpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
      canvas.drawCircle(bottomTip, 6.8 * dotScale, tightGlow);

      // Crisp emerald dot + hot white laser core.
      final outerDot = Paint()
        ..color = const Color(0xFF19E67A).withValues(alpha: dotAlpha);
      canvas.drawCircle(bottomTip, 4.3 * dotScale, outerDot);

      final innerDot = Paint()
        ..color = Colors.white.withValues(alpha: dotAlpha);
      canvas.drawCircle(bottomTip, 2.0 * dotScale, innerDot);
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
      oldDelegate.radarProgress != radarProgress ||
      oldDelegate.assembleProgress != assembleProgress ||
      oldDelegate.sweepProgress != sweepProgress ||
      oldDelegate.dotProgress != dotProgress ||
      oldDelegate.haloProgress != haloProgress;
}
