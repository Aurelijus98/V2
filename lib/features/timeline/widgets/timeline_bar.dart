import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/time_format.dart';
import '../../../core/sun_calculator.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/surface_panel.dart';
import '../../home/aurora_strings.dart';
import '../../map/lighting/scene_lighting.dart';
import '../timeline_controller.dart';
import '../timeline_state.dart';
import 'live_button.dart';
import 'solar_time_slider.dart';

/// Bottom solar timeline strip with `Play / Pause` (Timelapse), 24-hour
/// solar gradient scrubber, and `LIVE` toggle — rendered on a zero-blur dark
/// surface (`Color(0xD60C0E12)`).
class TimelineBar extends StatelessWidget {
  const TimelineBar({super.key});

  @override
  Widget build(BuildContext context) {
    return const SurfacePanel(
      borderRadius: BorderRadius.all(Radius.circular(22)),
      padding: EdgeInsets.fromLTRB(8, 2, 8, 2),
      child: Row(
        children: [
          _TimelapseButton(),
          SizedBox(width: 6),
          Expanded(child: SolarTimeSlider()),
          SizedBox(width: 6),
          LiveButton(compact: true),
        ],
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

/// Current light phase and daylight length (shown inside the expanded HUD).
class LightPhaseLine extends ConsumerWidget {
  const LightPhaseLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (label, color, daylight) = ref.watch(
      timelineControllerProvider.select(
        (s) => (
          _phaseLabel(s.lighting),
          SkyPalette.indicatorFor(s.lighting.elevation),
          _daylight(s.day),
        ),
      ),
    );

    return Row(
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.light_mode_outlined,
                  size: 13,
                  color: AppColors.textTertiary,
                ),
                const SizedBox(width: 5),
                Text(
                  '${AuroraStrings.daylight} $daylight',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static String _phaseLabel(SceneLighting lighting) {
    if (lighting.elevation < SunCalculator.civilTwilightAltitude) {
      return AuroraStrings.phaseNight;
    }
    return switch (lighting.phase) {
      SolarPhase.night => AuroraStrings.phaseTwilight,
      SolarPhase.golden => AuroraStrings.phaseGolden,
      SolarPhase.day => AuroraStrings.phaseDay,
    };
  }

  static String _daylight(SolarDay day) {
    final t = day.times;
    return switch (t.kind) {
      SolarDayKind.polarDay => '24 h',
      SolarDayKind.polarNight => '0 min',
      SolarDayKind.regular =>
        (t.sunrise != null && t.sunset != null)
            ? TimeFormat.duration(t.sunset!.difference(t.sunrise!))
            : AuroraStrings.noEvent,
    };
  }
}
