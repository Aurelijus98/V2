import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/time_format.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/surface_panel.dart';
import '../../home/aurora_strings.dart';
import '../timeline_controller.dart';
import 'live_button.dart';
import 'solar_time_slider.dart';

/// Bottom time control, minimal by default: a tiny LIVE chip while the scene
/// follows the real sun. Tapping it opens the full solar bar (Play/Pause
/// timelapse + 24-hour gradient scrubber + date picker + LIVE re-sync) on a
/// zero-blur dark surface. Re-syncing to LIVE folds it back to the chip.
class TimelineBar extends ConsumerStatefulWidget {
  const TimelineBar({super.key});

  @override
  ConsumerState<TimelineBar> createState() => _TimelineBarState();
}

class _TimelineBarState extends ConsumerState<TimelineBar> {
  bool _expanded = false;

  void _setExpanded(bool expanded) => setState(() => _expanded = expanded);

  @override
  Widget build(BuildContext context) {
    // Returning to LIVE (from scrubbing / timelapse) folds the bar away so
    // the default state is always the tiny chip following the real sun.
    ref.listen<bool>(timelineControllerProvider.select((s) => s.isLive), (
      was,
      live,
    ) {
      if (live && was == false && _expanded) _setExpanded(false);
    });

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: _expanded
          ? SurfacePanel(
              borderRadius: const BorderRadius.all(Radius.circular(22)),
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 2),
              child: Row(
                children: [
                  const _TimelapseButton(),
                  const SizedBox(width: 6),
                  const Expanded(child: SolarTimeSlider()),
                  const SizedBox(width: 6),
                  const LiveButton(compact: true),
                  const SizedBox(width: 6),
                  const _DateButton(),
                  const SizedBox(width: 6),
                  _CollapseButton(onTap: () => _setExpanded(false)),
                ],
              ),
            )
          : Center(child: _LiveChip(onTap: () => _setExpanded(true))),
    );
  }
}

/// The whole default footprint: a pulsing-dot LIVE chip (or the simulated
/// clock when off LIVE). Tapping opens the time controls.
class _LiveChip extends ConsumerWidget {
  const _LiveChip({required this.onTap});

  final VoidCallback onTap;

  static const List<FontFeature> _tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (isLive, clock) = ref.watch(
      timelineControllerProvider.select(
        (s) => (s.isLive, TimeFormat.hm(s.localTime)),
      ),
    );

    return Tooltip(
      message: AuroraStrings.changeTime,
      child: SurfacePill(
        highlighted: isLive,
        accentColor: AppColors.live,
        semanticLabel: AuroraStrings.changeTime,
        padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isLive ? AppColors.live : AppColors.textTertiary,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              isLive ? AuroraStrings.live : clock,
              style: TextStyle(
                fontSize: 11,
                height: 1.1,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
                fontFeatures: _tabular,
                color: isLive
                    ? AppColors.textPrimary
                    : AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimelapseButton extends ConsumerWidget {
  const _TimelapseButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPlaying = ref.watch(
      timelineControllerProvider.select((s) => s.isPlaying),
    );

    return Tooltip(
      message: isPlaying
          ? AuroraStrings.pauseTimelapse
          : AuroraStrings.playTimelapse,
      child: SurfacePill(
        highlighted: isPlaying,
        accentColor: AppColors.sun,
        semanticLabel: isPlaying
            ? AuroraStrings.pauseTimelapse
            : AuroraStrings.playTimelapse,
        padding: const EdgeInsets.all(8),
        onTap: () {
          HapticFeedback.selectionClick();
          ref.read(timelineControllerProvider.notifier).togglePlayback();
        },
        child: Icon(
          isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
          size: 20,
          color: isPlaying ? AppColors.sun : AppColors.textPrimary,
        ),
      ),
    );
  }
}

/// Compact calendar button: same time of day on another date.
class _DateButton extends ConsumerWidget {
  const _DateButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final date = ref.watch(
      timelineControllerProvider.select((s) {
        final t = s.localTime;
        return DateTime(t.year, t.month, t.day);
      }),
    );

    return Tooltip(
      message: AuroraStrings.pickDate,
      child: SurfacePill(
        semanticLabel: AuroraStrings.pickDate,
        padding: const EdgeInsets.all(8),
        onTap: () => _pickDate(context, ref, date),
        child: const Icon(
          Icons.calendar_month_rounded,
          size: 18,
          color: AppColors.sun,
        ),
      ),
    );
  }

  Future<void> _pickDate(
    BuildContext context,
    WidgetRef ref,
    DateTime current,
  ) async {
    HapticFeedback.selectionClick();
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(current.year - 30),
      lastDate: DateTime(current.year + 30, 12, 31),
      helpText: AuroraStrings.pickDate,
    );
    if (picked == null || !context.mounted) return;
    ref.read(timelineControllerProvider.notifier).selectDate(picked);
  }
}

class _CollapseButton extends StatelessWidget {
  const _CollapseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: AuroraStrings.collapseTime,
      child: SurfacePill(
        semanticLabel: AuroraStrings.collapseTime,
        padding: const EdgeInsets.all(8),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: const Icon(
          Icons.expand_more_rounded,
          size: 20,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }
}