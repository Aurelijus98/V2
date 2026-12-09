import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../home/aurora_strings.dart';
import '../timeline_controller.dart';

/// LIVE toggle inside the open time controls. Active: follows real time every
/// second. Touching the time slider or starting timelapse turns it off;
/// tapping re-syncs to "now".
class LiveButton extends ConsumerWidget {
  const LiveButton({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLive = ref.watch(
      timelineControllerProvider.select((s) => s.isLive),
    );
    return Tooltip(
      message: isLive ? AuroraStrings.liveOnHint : AuroraStrings.liveOffHint,
      child: LiveGlass(
        selected: isLive,
        semanticLabel: AuroraStrings.live,
        padding: compact
            ? const EdgeInsets.fromLTRB(9, 6, 11, 6)
            : const EdgeInsets.fromLTRB(11, 7, 14, 7),
        onTap: () {
          HapticFeedback.lightImpact();
          ref.read(timelineControllerProvider.notifier).toggleLive();
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            LiveDot(active: isLive),
            const SizedBox(width: 5),
            Text(
              AuroraStrings.live,
              style: LiveGlass.label(isLive, size: compact ? 10.5 : 11.5),
            ),
          ],
        ),
      ),
    );
  }
}

/// The search bar's glass as a pill: dark, translucent, a hairline border.
/// No red fill or border; LIVE is told by the dot alone.
class LiveGlass extends StatelessWidget {
  const LiveGlass({
    super.key,
    required this.child,
    required this.onTap,
    this.padding = const EdgeInsets.fromLTRB(10, 6, 12, 6),
    this.selected = false,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback onTap;
  final EdgeInsetsGeometry padding;
  final bool selected;
  final String? semanticLabel;

  static const BorderRadius _radius = BorderRadius.all(Radius.circular(999));

  /// Fill and border, shared with the search bar's look.
  static const BoxDecoration decoration = BoxDecoration(
    borderRadius: _radius,
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xE8161C26), Color(0xF20B0F16)],
    ),
    border: Border.fromBorderSide(
      BorderSide(color: Color(0x2BFFFFFF), width: 0.85),
    ),
    boxShadow: [
      BoxShadow(color: Color(0x59000000), blurRadius: 14, offset: Offset(0, 4)),
    ],
  );

  /// Small, letter-spaced, near-white while LIVE.
  static TextStyle label(bool live, {double size = 11}) => TextStyle(
    fontSize: size,
    height: 1.1,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.8,
    fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    color: live ? const Color(0xFFF5F7FA) : AppColors.textSecondary,
  );

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: semanticLabel,
      child: DecoratedBox(
        decoration: decoration,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: _radius,
            onTap: onTap,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// A small red dot that breathes softly (2 s) while [active]; grey when not.
/// Still with reduced motion, and still on the web: there a perpetual Flutter
/// animation over the HTML map forces a full overlay repaint every frame and
/// costs the map its smoothness, so the web shows the dot mid-breath.
class LiveDot extends StatefulWidget {
  const LiveDot({super.key, required this.active});

  final bool active;

  @override
  State<LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<LiveDot> with SingleTickerProviderStateMixin {
  AnimationController? _pulse;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      _pulse = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 2000),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _sync();
  }

  @override
  void didUpdateWidget(LiveDot old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _sync();
  }

  void _sync() {
    final pulse = _pulse;
    if (pulse == null) return;
    if (widget.active && !_reduceMotion) {
      if (!pulse.isAnimating) pulse.repeat();
    } else {
      pulse
        ..stop()
        ..value = 0.5;
    }
  }

  @override
  void dispose() {
    _pulse?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pulse = _pulse;
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: 14,
        child: pulse == null
            ? CustomPaint(
                painter: _DotPainter(progress: 0.5, active: widget.active),
              )
            : AnimatedBuilder(
                animation: pulse,
                builder: (context, _) => CustomPaint(
                  painter: _DotPainter(
                    progress: pulse.value,
                    active: widget.active,
                  ),
                ),
              ),
      ),
    );
  }
}

class _DotPainter extends CustomPainter {
  const _DotPainter({required this.progress, required this.active});

  final double progress;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    if (!active) {
      canvas.drawCircle(center, 3, Paint()..color = AppColors.textTertiary);
      return;
    }
    // A soft breath: 0 -> 1 -> 0 over the loop.
    final breath = 0.5 - 0.5 * math.cos(progress * 2 * math.pi);
    canvas.drawCircle(
      center,
      3 + breath * 3,
      Paint()..color = AppColors.live.withValues(alpha: 0.10 + 0.18 * breath),
    );
    canvas.drawCircle(
      center,
      3 + breath * 0.4,
      Paint()..color = AppColors.live.withValues(alpha: 0.75 + 0.25 * breath),
    );
  }

  @override
  bool shouldRepaint(_DotPainter old) =>
      old.progress != progress || old.active != active;
}
