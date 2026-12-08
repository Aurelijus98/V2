import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/ui/glass_panel.dart';
import '../globe_controller.dart';
import '../globe_strings.dart';

/// Pulsing LIVE toggle. Active: follows real time every second. Touching the
/// time slider turns it off; tapping it re-syncs to "now".
class LiveButton extends ConsumerStatefulWidget {
  const LiveButton({super.key});

  @override
  ConsumerState<LiveButton> createState() => _LiveButtonState();
}

class _LiveButtonState extends ConsumerState<LiveButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    if (ref.read(globeControllerProvider).isLive) _pulse.repeat();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  void _syncPulse(bool live) {
    if (live) {
      _pulse.repeat();
    } else {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLive = ref.watch(globeControllerProvider.select((s) => s.isLive));
    ref.listen<bool>(
      globeControllerProvider.select((s) => s.isLive),
      (_, live) => _syncPulse(live),
    );

    return Tooltip(
      message: isLive ? GlobeStrings.liveOnHint : GlobeStrings.liveOffHint,
      child: GlassPill(
        highlighted: isLive,
        semanticLabel: GlobeStrings.live,
        padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
        onTap: () {
          HapticFeedback.lightImpact();
          ref.read(globeControllerProvider.notifier).toggleLive();
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RepaintBoundary(
              child: SizedBox.square(
                dimension: 18,
                child: AnimatedBuilder(
                  animation: _pulse,
                  builder: (context, _) => CustomPaint(
                    painter: _PulsePainter(
                      progress: _pulse.value,
                      active: isLive,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            // Merged, not replaced: DefaultTextStyle would otherwise drop the
            // theme's font family and features.
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 250),
              style: DefaultTextStyle.of(context).style.merge(
                TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.8,
                  color: isLive
                      ? AppColors.textPrimary
                      : AppColors.textSecondary,
                ),
              ),
              child: const Text(GlobeStrings.live),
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
        3.5 + eased * 5.5,
        Paint()..color = color.withValues(alpha: (1 - eased) * 0.55),
      );
      canvas.drawCircle(
        center,
        5,
        Paint()
          ..color = color.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }
    canvas.drawCircle(center, 3.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PulsePainter old) =>
      old.progress != progress || old.active != active;
}
