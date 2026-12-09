import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/surface_panel.dart';
import '../../home/aurora_strings.dart';
import '../timeline_controller.dart';

/// Pulsing LIVE toggle. Active: follows real time every second. Touching the
/// time slider or starting timelapse turns it off; tapping re-syncs to "now".
class LiveButton extends ConsumerStatefulWidget {
  const LiveButton({super.key, this.compact = false});

  final bool compact;

  @override
  ConsumerState<LiveButton> createState() => _LiveButtonState();
}

class _LiveButtonState extends ConsumerState<LiveButton>
    with SingleTickerProviderStateMixin {
  AnimationController? _pulse;

  @override
  void initState() {
    super.initState();
    // On Web (Skwasm + HTML PlatformView), a perpetual 60-144 FPS AnimationController
    // in the Flutter overlay forces full-screen WebGL2 overlay swaps on top of
    // MapLibre every single frame. Keep the crisp live glow static on Web so
    // Flutter stays at 0 FPS during map zoom/pan, and keep the pulse on Native.
    if (!kIsWeb) {
      final controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1400),
      );
      _pulse = controller;
      if (ref.read(timelineControllerProvider).isLive) controller.repeat();
    }
  }

  @override
  void dispose() {
    _pulse?.dispose();
    super.dispose();
  }

  void _syncPulse(bool live) {
    final controller = _pulse;
    if (controller == null) return;
    if (live) {
      controller.repeat();
    } else {
      controller
        ..stop()
        ..value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLive = ref.watch(
      timelineControllerProvider.select((s) => s.isLive),
    );
    ref.listen<bool>(
      timelineControllerProvider.select((s) => s.isLive),
      (_, live) => _syncPulse(live),
    );

    final pulse = _pulse;

    return Tooltip(
      message: isLive ? AuroraStrings.liveOnHint : AuroraStrings.liveOffHint,
      child: SurfacePill(
        highlighted: isLive,
        accentColor: AppColors.live,
        semanticLabel: AuroraStrings.live,
        padding: widget.compact
            ? const EdgeInsets.fromLTRB(8, 6, 10, 6)
            : const EdgeInsets.fromLTRB(10, 7, 13, 7),
        onTap: () {
          HapticFeedback.lightImpact();
          ref.read(timelineControllerProvider.notifier).toggleLive();
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RepaintBoundary(
              child: SizedBox.square(
                dimension: 16,
                child: pulse == null
                    ? CustomPaint(
                        painter: _PulsePainter(
                          progress: 0.35,
                          active: isLive,
                        ),
                      )
                    : AnimatedBuilder(
                        animation: pulse,
                        builder: (context, _) => CustomPaint(
                          painter: _PulsePainter(
                            progress: pulse.value,
                            active: isLive,
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 5),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 220),
              style: DefaultTextStyle.of(context).style.merge(
                TextStyle(
                  fontSize: widget.compact ? 11 : 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.5,
                  color: isLive
                      ? AppColors.textPrimary
                      : AppColors.textSecondary,
                ),
              ),
              child: const Text(AuroraStrings.live),
            ),
          ],
        ),
      ),
    );
  }
}

class _PulsePainter extends CustomPainter {
  const _PulsePainter({required this.progress, required this.active});

  final double progress;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final color = active ? AppColors.live : AppColors.textTertiary;

    if (active) {
      final eased = Curves.easeOutCubic.transform(progress);
      canvas.drawCircle(
        center,
        3.2 + eased * 4.8,
        Paint()..color = color.withValues(alpha: (1 - eased) * 0.55),
      );
    }
    canvas.drawCircle(center, 3.2, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PulsePainter old) =>
      old.progress != progress || old.active != active;
}
