import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/time_format.dart';
import '../../../core/sun_calculator.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/glass_panel.dart';
import '../globe_controller.dart';
import '../globe_state.dart';
import '../globe_strings.dart';
import '../lighting/scene_lighting.dart';
import 'solar_time_slider.dart';

/// Bottom glass strip holding only the 24-hour solar time slider, kept slim
/// so the globe stays visible.
class TimePanel extends StatelessWidget {
  const TimePanel({super.key});

  @override
  Widget build(BuildContext context) {
    return const GlassPanel(
      blurSigma: 12,
      borderRadius: BorderRadius.all(Radius.circular(22)),
      padding: EdgeInsets.fromLTRB(12, 0, 12, 0),
      child: SolarTimeSlider(),
    );
  }
}

/// Current light phase and daylight length (shown in the HUD details).
class LightPhaseLine extends ConsumerWidget {
  const LightPhaseLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (label, color, daylight) = ref.watch(
      globeControllerProvider.select(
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
          duration: const Duration(milliseconds: 300),
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 8),
            ],
          ),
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
                  '${GlobeStrings.daylight} $daylight',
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
      return GlobeStrings.phaseNight;
    }
    return switch (lighting.phase) {
      SolarPhase.night => GlobeStrings.phaseTwilight,
      SolarPhase.golden => GlobeStrings.phaseGolden,
      SolarPhase.day => GlobeStrings.phaseDay,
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
            : GlobeStrings.noEvent,
    };
  }
}
