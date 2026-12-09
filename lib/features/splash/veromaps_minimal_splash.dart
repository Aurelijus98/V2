import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Full-screen OLED splash & loading screen for VeroMaps (2026 flagship craft).
///
/// Zero offscreen `MaskFilter.blur` passes — every volumetric mist wisp, laser
/// bloom, and pulsing optical plasma wave is synthesized with single-pass GPU
/// gradients so the boot sequence stays locked at 60–120 FPS on both mobile
/// Impeller and desktop WebAssembly:
///  * Fast 1.4 s entrance/lock choreography so launch feels instant & silky.
///  * Living volumetric emerald aurora mist & floating telemetry motes over
///    pure OLED black.
///  * Precision laser-drawn cartographic grid + magnetic-north compass ticks +
///    radar sweep illuminating the 4 corner marks (leaf, sun, 8-point star, snowflake).
///  * 3D perspective pitch-in of the two-tone brushed metallic "V" chevron with
///    bevel highlights, specular light sweep, and breathing emerald bounce light.
///  * Continuous dual-ring emerald apex ignition (persistent fine halo +
///    living sonar pulse + anamorphic optical streak) paired with native haptic.
///  * Optical blur-to-sharp wordmark ("VeroMaps" / "CARTOGRAPHY OF TRUTH") and a
///    brisk, center-outward pulsing optical plasma loading bar at the bottom.
///
/// When [ready] is false, the entrance holds gracefully at `0.80` while the
/// ambient pulse, mist, sonar halo, and bottom plasma bar stay fluidly alive
/// until the 3D globe finishes loading underneath, then dissolves in 280 ms.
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
    with TickerProviderStateMixin {
  static const double _holdStop = 0.80;
  static const Cubic _expoOut = Cubic(0.16, 1.0, 0.3, 1.0);

  late final AnimationController _controller;
  late final AnimationController _ambientController;
  late final Listenable _repaintListenable;

  late final Animation<double> _gridReveal;
  late final Animation<double> _radarSweep;
  late final Animation<double> _vAssemble;
  late final Animation<double> _lightSweep;
  late final Animation<double> _dotIgnite;
  late final Animation<double> _haloExpand;
  late final Animation<double> _textReveal;
  late final Animation<double> _barReveal;
  late final Animation<double> _exitFade;

  bool _hapticFired = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();

    // Snappy 1.4 s choreography: instant flagship feel with zero artificial drag.
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );

    // Brisk 1.15 s continuous optical heartbeat driving the center-outward
    // pulsing loading bar, breathing aurora mist, sonar apex halo, and motes.
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    )..repeat();

    _repaintListenable = Listenable.merge(<Listenable>[
      _controller,
      _ambientController,
    ]);

    // 1. Volumetric emerald mist & laser-etched coordinate grid (0.0 -> 0.38)
    _gridReveal = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.38, curve: Curves.easeOut),
    );

    // 1b. Magnetic-north radar sweep illuminating corner emblems (0.02 -> 0.48)
    _radarSweep = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.02, 0.48, curve: Curves.easeOutCubic),
    );

    // 2. Two brushed-metal "V" facets converge & unfold in 3D perspective (0.03 -> 0.38)
    _vAssemble = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.03, 0.38, curve: _expoOut),
    );

    // 3. Bottom optical plasma beam opens swiftly from center (0.04 -> 0.36)
    _barReveal = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.04, 0.36, curve: _expoOut),
    );

    // 4. Emerald laser point ignites at apex with subtle overshoot (0.26 -> 0.48)
    _dotIgnite = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.26, 0.48, curve: Curves.easeOutBack),
    );

    // 5. Signature emerald halo ring expands into lock (0.28 -> 0.78)
    _haloExpand = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.28, 0.78, curve: Curves.easeOutCubic),
    );

    // 6. Crisp diagonal specular sweep across the metallic "V" (0.32 -> 0.64)
    _lightSweep = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.32, 0.64, curve: Curves.easeInOutCubic),
    );

    // 7. Optical blur-to-sharp reveal for "VeroMaps" & tagline (0.24 -> 0.58)
    _textReveal = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.24, 0.58, curve: _expoOut),
    );

    // 8. Silky 280 ms spatial zoom-through exit into live 3D Earth (0.80 -> 1.0)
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
    if (!_hapticFired && _controller.value >= 0.28) {
      _hapticFired = true;
      if (!kIsWeb) {
        HapticFeedback.lightImpact();
      }
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && widget.ready && !_completed) {
      _completed = true;
      _ambientController.stop();
      widget.onComplete?.call();
    }
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onTick)
      ..removeStatusListener(_onStatus)
      ..dispose();
    _ambientController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.error;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: AnimatedBuilder(
        animation: _repaintListenable,
        builder: (context, _) {
          final pulse = _ambientController.value;
          final breath = 0.5 + 0.5 * math.sin(pulse * math.pi * 2 - math.pi / 2);
          final exitProgress = _exitFade.value.clamp(0.0, 1.0);
          final exitOpacity = (1.0 - exitProgress).clamp(0.0, 1.0);
          final exitScale = 1.0 + (exitProgress * 0.06);
          final textProgress = _textReveal.value.clamp(0.0, 1.0);
          final blurSigma = ((1.0 - textProgress) * 4.5).clamp(0.0, 4.5);
          final gridProgress = _gridReveal.value.clamp(0.0, 1.0);
          final assemble = _vAssemble.value.clamp(0.0, 1.0);
          final dotEnergy = _dotIgnite.value.clamp(0.0, 1.0);

          // Subtle 3D spatial pitch-in as the emblem locks into place.
          final logoTransform = Matrix4.identity()
            ..setEntry(3, 2, 0.0014)
            ..rotateX((1.0 - assemble) * 0.24);

          final glowInnerAlpha = (0.64 + 0.16 * breath).clamp(0.0, 1.0);
          final glowOuterAlpha = (0.44 + 0.18 * breath).clamp(0.0, 1.0);

          final wordmark = Opacity(
            opacity: textProgress,
            child: Transform.translate(
              offset: Offset(0, (1.0 - textProgress) * 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RichText(
                    text: TextSpan(
                      style: const TextStyle(
                        fontSize: 42,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.6,
                        height: 1.05,
                        fontFamily: 'Roboto',
                      ),
                      children: [
                        const TextSpan(
                          text: 'Vero',
                          style: TextStyle(
                            color: Colors.white,
                            shadows: [
                              Shadow(
                                color: Color(0x38FFFFFF),
                                blurRadius: 12,
                              ),
                            ],
                          ),
                        ),
                        TextSpan(
                          text: 'Maps',
                          style: TextStyle(
                            color: const Color(0xFF19CC74),
                            shadows: [
                              Shadow(
                                color: const Color(0xFF19E67A)
                                    .withValues(alpha: glowInnerAlpha),
                                blurRadius: 10 + 3 * breath,
                              ),
                              Shadow(
                                color: const Color(0xFF19B86B)
                                    .withValues(alpha: glowOuterAlpha),
                                blurRadius: 26 + 5 * breath,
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
                      color: const Color(0xFFA8B5AD).withValues(alpha: 0.84),
                      fontSize: 11.2,
                      fontWeight: FontWeight.w400,
                      letterSpacing: 3.4 + (1.0 - textProgress) * 2.6,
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
              ignoring: exitProgress > 0.25,
              child: Transform.scale(
                scale: exitScale,
                child: Material(
                  color: Colors.black,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // 1. Pure OLED black + single-pass GPU emerald mist & motes.
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: _EmeraldMistPainter(
                            progress: gridProgress,
                            pulse: pulse,
                            dotEnergy: dotEnergy,
                          ),
                        ),
                      ),

                      // 2. Centered emblem (subtle 3D spatial pitch) + wordmark.
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            RepaintBoundary(
                              child: Transform(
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
                                      ambientPulse: pulse,
                                      holding: !widget.ready &&
                                          _controller.value >= _holdStop - 0.01,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (blurSigma > 0.1)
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

                      // 3. Zero-blur pulsing optical emerald plasma loading bar.
                      Positioned(
                        left: 32,
                        right: 32,
                        bottom: 44,
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 340),
                            child: RepaintBoundary(
                              child: SizedBox(
                                width: double.infinity,
                                height: 44,
                                child: CustomPaint(
                                  painter: _OpticalEnergyBarPainter(
                                    reveal: _barReveal.value.clamp(0.0, 1.0),
                                    pulse: pulse,
                                    exitSurge: exitProgress,
                                    hasError: error != null,
                                  ),
                                ),
                              ),
                            ),
                          ),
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

/// Pure single-pass GPU volumetric emerald aurora mist + floating telemetry
/// dust motes over pure OLED black (zero offscreen Gaussian blur passes).
class _EmeraldMistPainter extends CustomPainter {
  const _EmeraldMistPainter({
    required this.progress,
    required this.pulse,
    required this.dotEnergy,
  });

  final double progress;
  final double pulse;
  final double dotEnergy;

  static const List<_StardustMote> _motes = <_StardustMote>[
    _StardustMote(-0.56, 0.24, 1.2, 0.10, 0.34),
    _StardustMote(-0.34, -0.44, 1.0, 0.26, 0.28),
    _StardustMote(-0.18, 0.50, 1.4, 0.42, 0.36),
    _StardustMote(0.42, -0.36, 1.2, 0.58, 0.32),
    _StardustMote(0.58, 0.14, 1.1, 0.74, 0.30),
    _StardustMote(0.24, 0.46, 1.3, 0.90, 0.35),
    _StardustMote(-0.48, -0.14, 0.9, 0.17, 0.25),
    _StardustMote(0.10, -0.58, 1.0, 0.33, 0.26),
    _StardustMote(0.50, -0.10, 1.1, 0.51, 0.28),
    _StardustMote(-0.08, 0.62, 1.2, 0.67, 0.30),
    _StardustMote(-0.62, -0.02, 0.9, 0.83, 0.24),
    _StardustMote(0.34, 0.30, 1.0, 0.05, 0.27),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0.001) return;
    final cx = size.width * 0.5;
    final cy = size.height * 0.44;
    final rBase = math.min(size.width, size.height) * 0.46;
    final angle = pulse * math.pi * 2;
    final breath = 0.5 + 0.5 * math.sin(angle - math.pi / 2);

    // Deep ambient emerald nebula foundation fading smoothly into pure OLED black.
    final coreR = rBase * (0.98 + 0.06 * breath);
    final coreRect = Rect.fromCircle(center: Offset(cx, cy), radius: coreR);
    final corePaint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF0E4728)
              .withValues(alpha: ((0.46 + 0.10 * breath) * progress).clamp(0.0, 1.0)),
          const Color(0xFF062313)
              .withValues(alpha: (0.24 * progress).clamp(0.0, 1.0)),
          Colors.transparent,
        ],
        stops: const [0.0, 0.54, 1.0],
      ).createShader(coreRect);
    canvas.drawCircle(Offset(cx, cy), coreR, corePaint);

    // 4 smooth Gaussian-bell RadialGradient aurora wisps (0 offscreen blurs).
    void drawEllipticalWisp({
      required double dx,
      required double dy,
      required double rx,
      required double ry,
      required double tilt,
      required Color color,
      required double alpha,
    }) {
      if (rx <= 1.0) return;
      final a = (alpha * progress).clamp(0.0, 1.0);
      canvas
        ..save()
        ..translate(cx + dx, cy + dy)
        ..rotate(tilt)
        ..scale(1.0, ry / rx);
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: a),
            color.withValues(alpha: a * 0.54),
            color.withValues(alpha: a * 0.14),
            Colors.transparent,
          ],
          stops: const [0.0, 0.32, 0.66, 1.0],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: rx));
      canvas.drawCircle(Offset.zero, rx, paint);
      canvas.restore();
    }

    drawEllipticalWisp(
      dx: -rBase * 0.28 + math.cos(angle) * 12,
      dy: rBase * 0.10 + math.sin(angle) * 8,
      rx: rBase * 0.52,
      ry: rBase * 0.34,
      tilt: -0.45,
      color: const Color(0xFF156B3E),
      alpha: 0.28 + 0.06 * breath,
    );
    drawEllipticalWisp(
      dx: rBase * 0.28 + math.sin(angle) * 12,
      dy: -rBase * 0.12 + math.cos(angle) * 8,
      rx: rBase * 0.48,
      ry: rBase * 0.31,
      tilt: 0.52,
      color: const Color(0xFF115834),
      alpha: 0.26 + 0.06 * breath,
    );
    drawEllipticalWisp(
      dx: -rBase * 0.10 + math.sin(angle) * 8,
      dy: -rBase * 0.26 + math.cos(angle) * 6,
      rx: rBase * 0.40,
      ry: rBase * 0.26,
      tilt: 0.18,
      color: const Color(0xFF0F4D2D),
      alpha: 0.20,
    );
    drawEllipticalWisp(
      dx: math.sin(angle) * 7,
      dy: rBase * 0.25 - dotEnergy * 8,
      rx: rBase * (0.40 + 0.06 * breath),
      ry: rBase * (0.28 + 0.04 * breath),
      tilt: 0.0,
      color: const Color(0xFF19C872),
      alpha: 0.12 + (0.10 + 0.05 * breath) * dotEnergy,
    );

    // Subtle rising coordinate dust motes inside the nebula field.
    for (final m in _motes) {
      final cycle = (pulse + m.phase) % 1.0;
      final fade = math.sin(cycle * math.pi).clamp(0.0, 1.0);
      final alpha = (m.alpha * fade * progress).clamp(0.0, 1.0);
      if (alpha <= 0.01) continue;
      final px = cx + m.nx * rBase * 0.84 + math.sin(angle + m.phase * 6) * 4;
      final py = cy + m.ny * rBase * 0.84 - cycle * 18;
      final motePaint = Paint()
        ..color = const Color(0xFF86EFAC).withValues(alpha: alpha);
      canvas.drawCircle(Offset(px, py), m.radius, motePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _EmeraldMistPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.pulse != pulse ||
      oldDelegate.dotEnergy != dotEnergy;
}

class _StardustMote {
  const _StardustMote(this.nx, this.ny, this.radius, this.phase, this.alpha);

  final double nx;
  final double ny;
  final double radius;
  final double phase;
  final double alpha;
}

/// Pure single-pass GPU optical plasma loading bar with continuous, silky
/// center-outward heartbeat waves (zero `MaskFilter.blur`, zero box edges).
class _OpticalEnergyBarPainter extends CustomPainter {
  const _OpticalEnergyBarPainter({
    required this.reveal,
    required this.pulse,
    required this.exitSurge,
    required this.hasError,
  });

  final double reveal;
  final double pulse;
  final double exitSurge;
  final bool hasError;

  @override
  void paint(Canvas canvas, Size size) {
    if (reveal <= 0.005 || size.width <= 4) return;

    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    final maxHalf = size.width * 0.46;
    final halfSpan = maxHalf * (0.10 + 0.90 * reveal);

    // Accent shifts cleanly to soft coral if a fatal boot error occurred.
    final primaryGlow =
        hasError ? const Color(0xFFFF5A5F) : const Color(0xFF19E67A);
    final midGlow =
        hasError ? const Color(0xFFE0484D) : const Color(0xFF14B866);
    final hotMint =
        hasError ? const Color(0xFFFFD6D8) : const Color(0xFFA7F3D0);
    final trackColor =
        hasError ? const Color(0xFF6B1D20) : const Color(0xFF145E38);

    final breath = 0.5 + 0.5 * math.sin(pulse * math.pi * 2 - math.pi / 2);
    final surge = math.sin(exitSurge * math.pi).clamp(0.0, 1.0);
    final intensity =
        (reveal * (0.78 + 0.22 * breath + 0.38 * surge)).clamp(0.0, 1.3);

    // --- 1. WIDE ELLIPTICAL VOLUMETRIC FLOOR AURA ---
    final auraRx = halfSpan * (0.90 + 0.14 * breath + 0.14 * surge);
    if (auraRx > 1.0) {
      canvas
        ..save()
        ..translate(cx, cy)
        ..scale(1.0, 0.17);
      final auraPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            primaryGlow.withValues(alpha: (0.38 * intensity).clamp(0.0, 0.58)),
            midGlow.withValues(alpha: (0.16 * intensity).clamp(0.0, 0.34)),
            Colors.transparent,
          ],
          stops: const [0.0, 0.46, 1.0],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: auraRx));
      canvas.drawCircle(Offset.zero, auraRx, auraPaint);
      canvas.restore();
    }

    // --- 2. HAIRLINE OPTICAL TRACK + MICRO END-TICKS ---
    final trackRect = Rect.fromLTRB(cx - maxHalf, cy - 1, cx + maxHalf, cy + 1);
    final trackPaint = Paint()
      ..shader = LinearGradient(
        colors: [
          Colors.transparent,
          trackColor.withValues(alpha: (0.42 * reveal).clamp(0.0, 1.0)),
          midGlow.withValues(alpha: (0.50 * reveal).clamp(0.0, 1.0)),
          trackColor.withValues(alpha: (0.42 * reveal).clamp(0.0, 1.0)),
          Colors.transparent,
        ],
        stops: const [0.0, 0.18, 0.5, 0.82, 1.0],
      ).createShader(trackRect)
      ..strokeWidth = 0.85
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(cx - maxHalf, cy),
      Offset(cx + maxHalf, cy),
      trackPaint,
    );

    final tickPaint = Paint()
      ..color = trackColor.withValues(alpha: (0.45 * reveal).clamp(0.0, 1.0))
      ..strokeWidth = 0.85
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(cx - maxHalf, cy - 2.4),
      Offset(cx - maxHalf, cy + 2.4),
      tickPaint,
    );
    canvas.drawLine(
      Offset(cx + maxHalf, cy - 2.4),
      Offset(cx + maxHalf, cy + 2.4),
      tickPaint,
    );

    // --- 3. TAPERED NEEDLE-TIPPED PLASMA FILAMENT + TIGHT SHEATH ---
    if (halfSpan > 1.0) {
      canvas
        ..save()
        ..translate(cx, cy)
        ..scale(1.0, 0.055);
      final sheathPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            primaryGlow.withValues(alpha: (0.62 * intensity).clamp(0.0, 0.85)),
            midGlow.withValues(alpha: (0.28 * intensity).clamp(0.0, 0.50)),
            Colors.transparent,
          ],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: halfSpan));
      canvas.drawCircle(Offset.zero, halfSpan, sheathPaint);
      canvas.restore();
    }

    final coreHalfH = 1.15 + 0.42 * breath + 0.48 * surge;
    final filament = Path()
      ..moveTo(cx - halfSpan, cy)
      ..quadraticBezierTo(cx, cy - coreHalfH, cx + halfSpan, cy)
      ..quadraticBezierTo(cx, cy + coreHalfH, cx - halfSpan, cy)
      ..close();

    final beamRect = Rect.fromLTRB(
      cx - halfSpan,
      cy - coreHalfH * 2,
      cx + halfSpan,
      cy + coreHalfH * 2,
    );

    final corePaint = Paint()
      ..shader = LinearGradient(
        colors: [
          Colors.transparent,
          midGlow.withValues(alpha: (0.28 * intensity).clamp(0.0, 1.0)),
          primaryGlow.withValues(alpha: (0.62 * intensity).clamp(0.0, 1.0)),
          hotMint.withValues(alpha: (0.76 * intensity).clamp(0.0, 1.0)),
          Colors.white.withValues(alpha: (0.84 * intensity).clamp(0.0, 1.0)),
          hotMint.withValues(alpha: (0.76 * intensity).clamp(0.0, 1.0)),
          primaryGlow.withValues(alpha: (0.62 * intensity).clamp(0.0, 1.0)),
          midGlow.withValues(alpha: (0.28 * intensity).clamp(0.0, 1.0)),
          Colors.transparent,
        ],
        stops: const [0.0, 0.14, 0.34, 0.45, 0.50, 0.55, 0.66, 0.86, 1.0],
      ).createShader(beamRect);
    canvas.drawPath(filament, corePaint);

    // --- 4. TWIN STAGGERED CENTER-OUTWARD ENERGY PULSES ---
    if (!hasError && reveal > 0.15) {
      for (int i = 0; i < 2; i++) {
        final raw = (pulse + i * 0.5) % 1.0;
        final eased = 1.0 - math.pow(1.0 - raw, 2.3).toDouble();
        final fadeIn = (raw / 0.12).clamp(0.0, 1.0);
        final fadeOut = math.pow(1.0 - raw, 1.25).toDouble();
        final env = (fadeIn * fadeOut * reveal).clamp(0.0, 1.0);
        if (env <= 0.01) continue;

        final dist = eased * halfSpan * 0.94;
        final packetHalfW = 19.0 + eased * 25.0;

        for (final sign in const <double>[-1.0, 1.0]) {
          final px = cx + sign * dist;

          // Elliptical GPU plasma halo wake (zero blur passes).
          final haloR = packetHalfW * 1.15;
          canvas
            ..save()
            ..translate(px, cy)
            ..scale(1.0, 0.24);
          final wakePaint = Paint()
            ..shader = RadialGradient(
              colors: [
                primaryGlow.withValues(alpha: (0.80 * env).clamp(0.0, 1.0)),
                midGlow.withValues(alpha: (0.34 * env).clamp(0.0, 1.0)),
                Colors.transparent,
              ],
              stops: const [0.0, 0.42, 1.0],
            ).createShader(Rect.fromCircle(center: Offset.zero, radius: haloR));
          canvas.drawCircle(Offset.zero, haloR, wakePaint);
          canvas.restore();

          // Crisp white-mint photon ridge inside the pulse wave.
          final ridgeRect = Rect.fromCenter(
            center: Offset(px, cy),
            width: packetHalfW * 1.45,
            height: 2.1,
          );
          final ridgePaint = Paint()
            ..shader = LinearGradient(
              colors: [
                Colors.transparent,
                hotMint.withValues(alpha: (0.88 * env).clamp(0.0, 1.0)),
                Colors.white.withValues(alpha: (0.98 * env).clamp(0.0, 1.0)),
                hotMint.withValues(alpha: (0.88 * env).clamp(0.0, 1.0)),
                Colors.transparent,
              ],
              stops: const [0.0, 0.28, 0.5, 0.72, 1.0],
            ).createShader(ridgeRect);
          canvas.drawRRect(
            RRect.fromRectAndRadius(ridgeRect, const Radius.circular(1.2)),
            ridgePaint,
          );
        }
      }
    }

    // --- 5. CENTRAL OPTICAL HEARTBEAT NODE (ANAMORPHIC FLARE CORE) ---
    final beat = 0.5 + 0.5 * math.cos((pulse * 2.0 - 0.08) * math.pi * 2);
    final flareEnergy =
        ((0.46 + 0.54 * beat + 0.45 * surge) * reveal).clamp(0.0, 1.25);

    // Optical emerald focal bloom (single-pass RadialGradient).
    final bloomR = 14.0 + 7.0 * beat + 7.0 * surge;
    final centerBloom = Paint()
      ..shader = RadialGradient(
        colors: [
          Colors.white.withValues(alpha: (0.85 * flareEnergy).clamp(0.0, 1.0)),
          hotMint.withValues(alpha: (0.62 * flareEnergy).clamp(0.0, 1.0)),
          primaryGlow.withValues(alpha: (0.34 * flareEnergy).clamp(0.0, 1.0)),
          Colors.transparent,
        ],
        stops: const [0.0, 0.22, 0.52, 1.0],
      ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: bloomR));
    canvas.drawCircle(Offset(cx, cy), bloomR, centerBloom);

    // Razor-sharp horizontal hot-white anamorphic streak at center.
    final streakHalfW = 20.0 + 22.0 * beat + 28.0 * surge;
    final streakRect = Rect.fromCenter(
      center: Offset(cx, cy),
      width: streakHalfW * 2,
      height: 2.0 + 0.65 * beat,
    );
    final streakPaint = Paint()
      ..shader = LinearGradient(
        colors: [
          Colors.transparent,
          hotMint.withValues(alpha: (0.76 * flareEnergy).clamp(0.0, 1.0)),
          Colors.white.withValues(alpha: (0.98 * flareEnergy).clamp(0.0, 1.0)),
          hotMint.withValues(alpha: (0.76 * flareEnergy).clamp(0.0, 1.0)),
          Colors.transparent,
        ],
        stops: const [0.0, 0.25, 0.5, 0.75, 1.0],
      ).createShader(streakRect);
    canvas.drawRRect(
      RRect.fromRectAndRadius(streakRect, const Radius.circular(2)),
      streakPaint,
    );

    // Whisper-subtle vertical star-glint hairline through exact optical center.
    final vGlintHalf = 4.5 + 3.4 * beat + 2.0 * surge;
    final vGlintRect = Rect.fromLTRB(
      cx - 0.6,
      cy - vGlintHalf,
      cx + 0.6,
      cy + vGlintHalf,
    );
    final vGlintPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.white.withValues(alpha: (0.36 * flareEnergy).clamp(0.0, 0.55)),
          Colors.transparent,
        ],
      ).createShader(vGlintRect)
      ..strokeWidth = 0.9;
    canvas.drawLine(
      Offset(cx, cy - vGlintHalf),
      Offset(cx, cy + vGlintHalf),
      vGlintPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _OpticalEnergyBarPainter oldDelegate) =>
      oldDelegate.reveal != reveal ||
      oldDelegate.pulse != pulse ||
      oldDelegate.exitSurge != exitSurge ||
      oldDelegate.hasError != hasError;
}

/// Draws the exact VeroMaps mark: laser-etched coordinate grid with magnetic
/// north compass ticks & dial lock, 4 corner emblems (leaf, sun, 8-point star,
/// snowflake), two-tone brushed metallic "V" chevron with specular edge bevels
/// & breathing emerald bounce light, light sweep, and living dual-ring emerald
/// laser apex point with pure GPU radial optics.
class _VeroMapsExactLogoPainter extends CustomPainter {
  const _VeroMapsExactLogoPainter({
    required this.gridProgress,
    required this.radarProgress,
    required this.assembleProgress,
    required this.sweepProgress,
    required this.dotProgress,
    required this.haloProgress,
    required this.ambientPulse,
    required this.holding,
  });

  final double gridProgress;
  final double radarProgress;
  final double assembleProgress;
  final double sweepProgress;
  final double dotProgress;
  final double haloProgress;
  final double ambientPulse;
  final bool holding;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w * 0.5, h * 0.5);
    final breath =
        0.5 + 0.5 * math.sin(ambientPulse * math.pi * 2 - math.pi / 2);

    // --- 1. PRECISION CARTOGRAPHIC GRID + COMPASS TICKS + 4 CORNER MARKS ---
    if (gridProgress > 0) {
      final linePaint = Paint()
        ..color =
            const Color(0xFF1D6B44).withValues(alpha: 0.27 * gridProgress)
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

      // Outer dashed compass circle + 48 precision micro-ticks locking to north.
      final dialAngle = (1.0 - gridProgress) * -0.18;
      canvas
        ..save()
        ..translate(center.dx, center.dy)
        ..rotate(dialAngle)
        ..translate(-center.dx, -center.dy);
      final outerR = w * 0.39;
      _drawDashedCircle(canvas, center, outerR, 48, linePaint);
      _drawCompassTicks(canvas, center, outerR, gridProgress);
      canvas.restore();

      // Subtle emerald radar sweep arc tracing the outer ring on entry.
      if (radarProgress > 0.0 && radarProgress < 1.0) {
        final sweepAlpha =
            math.sin(radarProgress * math.pi).clamp(0.0, 1.0) * 0.45;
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
          ).createShader(Rect.fromCircle(center: center, radius: outerR))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.7;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: outerR),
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
            const Color(0xFF287D52).withValues(alpha: 0.62 * gridProgress);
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
          ..color = const Color(0xFF2E8B5C)
              .withValues(alpha: ((0.48 + 0.08 * breath) * a).clamp(0.0, 1.0))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.95
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        final fill = Paint()
          ..color = const Color(0xFF2E8B5C)
              .withValues(alpha: (0.18 * a).clamp(0.0, 1.0))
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

    // Soft zero-blur radial ambient occlusion shadow beneath the chevron.
    if (assembleProgress > 0.05) {
      final shadowCenter = Offset(w * 0.5, h * 0.55 + yOffset);
      final shadowR = w * 0.34;
      final shadowPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.black.withValues(alpha: (0.52 * assembleProgress).clamp(0.0, 1.0)),
            Colors.black.withValues(alpha: (0.20 * assembleProgress).clamp(0.0, 1.0)),
            Colors.transparent,
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: shadowCenter, radius: shadowR));
      canvas.drawCircle(shadowCenter, shadowR, shadowPaint);
    }

    // Left facet (sage brushed titanium).
    final leftPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          const Color(0xFFA8BEB6).withValues(alpha: assembleProgress),
          const Color(0xFF7B948D).withValues(alpha: assembleProgress),
          const Color(0xFF5D7670).withValues(alpha: assembleProgress),
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    // Right facet (cool brushed silver).
    final rightPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
        colors: [
          const Color(0xFFDCE4EC).withValues(alpha: assembleProgress),
          const Color(0xFFB7C2CD).withValues(alpha: assembleProgress),
          const Color(0xFF96A3B2).withValues(alpha: assembleProgress),
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    canvas.drawPath(leftPath, leftPaint);
    canvas.drawPath(rightPath, rightPaint);

    // Physical breathing emerald bounce light cast up onto the metal facets.
    final fullV = Path()
      ..addPath(leftPath, Offset.zero)
      ..addPath(rightPath, Offset.zero);
    if (dotProgress > 0.02) {
      final dotClamped = dotProgress.clamp(0.0, 1.0);
      final bounceAlpha =
          (dotClamped * (0.24 + 0.12 * breath)).clamp(0.0, 1.0);
      final bounceRadius = w * (0.25 + 0.04 * breath);
      canvas
        ..save()
        ..clipPath(fullV);
      final bouncePaint = Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFF19E67A).withValues(alpha: bounceAlpha),
            const Color(0xFF19B86B).withValues(alpha: bounceAlpha * 0.36),
            Colors.transparent,
          ],
          stops: const [0.0, 0.46, 1.0],
        ).createShader(
          Rect.fromCircle(center: bottomTip, radius: bounceRadius),
        );
      canvas.drawCircle(bottomTip, bounceRadius, bouncePaint);
      canvas.restore();
    }

    // Razor-thin specular bevel rims along the top leading & inner edges.
    if (assembleProgress > 0.2) {
      final bevelAlpha = (assembleProgress * 0.48).clamp(0.0, 1.0);
      final bevelPaint = Paint()
        ..color = Colors.white.withValues(alpha: bevelAlpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85;
      canvas.drawLine(
        topRight,
        Offset(centerDip.dx + 1.2, centerDip.dy),
        bevelPaint,
      );
      canvas.drawLine(
        topLeft,
        Offset(centerDip.dx - 1.2, centerDip.dy),
        Paint()
          ..color = const Color(0xFFD6EDE3).withValues(alpha: bevelAlpha * 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.75,
      );
      // Subtle specular catch along the right inner seam.
      canvas.drawLine(
        Offset(centerDip.dx + 1.5, centerDip.dy + 1),
        Offset(bottomTip.dx + 1.5, bottomTip.dy - 2),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: bevelAlpha * 0.45),
              const Color(0xFF6EE7B7)
                  .withValues(alpha: bevelAlpha * (0.25 + 0.2 * breath)),
            ],
          ).createShader(
            Rect.fromLTRB(
              centerDip.dx,
              centerDip.dy,
              centerDip.dx + 3.0,
              bottomTip.dy,
            ),
          )
          ..strokeWidth = 0.75,
      );
    }

    // Crisp deep-emerald center split seam.
    final dividerPaint = Paint()
      ..color = const Color(0xFF042213).withValues(alpha: assembleProgress)
      ..strokeWidth = 2.4;
    canvas.drawLine(centerDip, bottomTip, dividerPaint);

    // --- 3. METALLIC SPECULAR LIGHT SWEEP (ENTRY + GENTLE HOLD SHIMMER) ---
    final activeSweep = sweepProgress > 0.0 && sweepProgress < 1.0
        ? sweepProgress
        : (holding && ambientPulse < 0.46 ? ambientPulse / 0.46 : 0.0);
    if (activeSweep > 0.0 && activeSweep < 1.0) {
      final isInitial = sweepProgress > 0.0 && sweepProgress < 1.0;
      final peakAlpha = isInitial ? 0.54 : 0.24;
      canvas
        ..save()
        ..clipPath(fullV);
      final sweepX = (activeSweep * 2.2 - 0.6) * w;
      final sheenPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: peakAlpha),
            Colors.white.withValues(alpha: 0.0),
          ],
          stops: const [0.36, 0.5, 0.64],
        ).createShader(Rect.fromLTWH(sweepX - w * 0.4, 0, w * 0.8, h));
      canvas.drawRect(Rect.fromLTWH(0, 0, w, h), sheenPaint);
      canvas.restore();
    }

    // --- 4. LIVING DUAL-RING EMERALD LASER APEX + PURE GPU OPTICS ---
    if (dotProgress > 0.0) {
      final dotScale = dotProgress.clamp(0.0, 1.25);
      final dotAlpha = dotProgress.clamp(0.0, 1.0);

      // Persistent signature fine emerald halo circle around the apex.
      final settledHaloR =
          11.0 + math.min(1.0, haloProgress * 1.6) * 14.0 + breath * 1.3;
      final settledHaloPaint = Paint()
        ..color = const Color(0xFF19E67A)
            .withValues(alpha: ((0.30 + 0.14 * breath) * dotAlpha).clamp(0.0, 1.0))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1;
      canvas.drawCircle(bottomTip, settledHaloR, settledHaloPaint);

      // Continuous subtle sonar pulse ring synced to the bottom bar heartbeat.
      if (haloProgress > 0.12) {
        final sonarP = 1.0 - math.pow(1.0 - ambientPulse, 2.2).toDouble();
        final sonarR = 11.0 + sonarP * 38.0;
        final sonarFadeIn = (ambientPulse / 0.12).clamp(0.0, 1.0);
        final sonarOpacity =
            sonarFadeIn * (1.0 - ambientPulse).clamp(0.0, 1.0) * 0.36 * dotAlpha;
        if (sonarOpacity > 0.01) {
          final sonarPaint = Paint()
            ..color = const Color(0xFF6EE7B7).withValues(alpha: sonarOpacity)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.9;
          canvas.drawCircle(bottomTip, sonarR, sonarPaint);
        }
      }

      // Single-pass inverse-square optical laser bloom (zero blur passes).
      final opticalBloomR = (34.0 + 7.0 * breath) * dotScale;
      if (opticalBloomR > 1.0) {
        final bloomPaint = Paint()
          ..shader = RadialGradient(
            colors: [
              const Color(0xFF86EFAC)
                  .withValues(alpha: ((0.88 + 0.10 * breath) * dotAlpha).clamp(0.0, 1.0)),
              const Color(0xFF19E67A)
                  .withValues(alpha: ((0.64 + 0.14 * breath) * dotAlpha).clamp(0.0, 1.0)),
              const Color(0xFF19B86B)
                  .withValues(alpha: ((0.24 + 0.08 * breath) * dotAlpha).clamp(0.0, 1.0)),
              Colors.transparent,
            ],
            stops: const [0.0, 0.22, 0.54, 1.0],
          ).createShader(
            Rect.fromCircle(center: bottomTip, radius: opticalBloomR),
          );
        canvas.drawCircle(bottomTip, opticalBloomR, bloomPaint);
      }

      // Razor-thin horizontal anamorphic optical streak across the laser point.
      final flareW = (44.0 + 18.0 * breath) * dotScale;
      final flareRect = Rect.fromCenter(
        center: bottomTip,
        width: flareW,
        height: 1.5,
      );
      final flarePaint = Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            const Color(0xFF19E67A).withValues(alpha: 0.58 * dotAlpha),
            Colors.white.withValues(alpha: 0.92 * dotAlpha),
            const Color(0xFF19E67A).withValues(alpha: 0.58 * dotAlpha),
            Colors.transparent,
          ],
          stops: const [0.0, 0.28, 0.5, 0.72, 1.0],
        ).createShader(flareRect);
      canvas.drawRRect(
        RRect.fromRectAndRadius(flareRect, const Radius.circular(1)),
        flarePaint,
      );

      // Crisp emerald dot + hot white laser core.
      final outerDot = Paint()
        ..color = const Color(0xFF19E67A).withValues(alpha: dotAlpha);
      canvas.drawCircle(bottomTip, 4.3 * dotScale, outerDot);

      final innerDot = Paint()
        ..color = Colors.white.withValues(alpha: dotAlpha);
      canvas.drawCircle(bottomTip, 2.0 * dotScale, innerDot);
    }
  }

  void _drawCompassTicks(
    Canvas canvas,
    Offset center,
    double radius,
    double alphaFactor,
  ) {
    final minorPaint = Paint()
      ..color = const Color(0xFF1D6B44).withValues(alpha: 0.24 * alphaFactor)
      ..strokeWidth = 0.7;
    final majorPaint = Paint()
      ..color = const Color(0xFF2B8A5B).withValues(alpha: 0.44 * alphaFactor)
      ..strokeWidth = 0.95;

    for (int i = 0; i < 48; i++) {
      final isCardinal = i % 12 == 0;
      final isQuarter = i % 3 == 0;
      if (!isCardinal && !isQuarter) continue;
      final a = i * (2 * math.pi / 48) - math.pi / 2;
      final inner = radius + 2.5;
      final outer = inner + (isCardinal ? 5.2 : 2.6);
      canvas.drawLine(
        Offset(center.dx + math.cos(a) * inner, center.dy + math.sin(a) * inner),
        Offset(center.dx + math.cos(a) * outer, center.dy + math.sin(a) * outer),
        isCardinal ? majorPaint : minorPaint,
      );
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
    if (dist < 0.001) return;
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
      oldDelegate.haloProgress != haloProgress ||
      oldDelegate.ambientPulse != ambientPulse ||
      oldDelegate.holding != holding;
}
