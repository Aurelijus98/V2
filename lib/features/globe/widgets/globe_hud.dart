import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/time_format.dart';
import '../../../core/sun_calculator.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/glass_panel.dart';
import '../globe_controller.dart';
import '../globe_strings.dart';
import 'live_button.dart';

const List<FontFeature> _tabular = <FontFeature>[FontFeature.tabularFigures()];

/// Top glass HUD: time zone, local clock, date, sun position and the day's
/// solar events. Each line is its own Consumer bound to a narrow `select`,
/// so the 1 Hz clock tick rebuilds only the clock text.
class GlobeHud extends ConsumerWidget {
  const GlobeHud({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(
      globeControllerProvider.select((s) => s.lighting.uiAccent),
    );

    return GlassPanel(
      tint: accent,
      padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: _ZoneLine()),
              SizedBox(width: 10),
              LiveButton(),
            ],
          ),
          SizedBox(height: 2),
          _ClockLine(),
          SizedBox(height: 6),
          Row(
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: _DateButton(),
                ),
              ),
              SizedBox(width: 8),
              FittedBox(fit: BoxFit.scaleDown, child: _SunReadout()),
            ],
          ),
          SizedBox(height: 12),
          _HairlineDivider(),
          SizedBox(height: 10),
          _SolarEventsRow(),
        ],
      ),
    );
  }
}

class _ZoneLine extends ConsumerWidget {
  const _ZoneLine();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (name, offset) = ref.watch(
      globeControllerProvider.select(
        (s) => (
          s.zone.isMaritime ? GlobeStrings.internationalWaters : s.zone.id,
          s.zone.offsetLabel(s.instantUtc),
        ),
      ),
    );

    return Row(
      children: [
        const Icon(
          Icons.public_rounded,
          size: 15,
          color: AppColors.textSecondary,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          offset,
          style: const TextStyle(
            fontSize: 12,
            fontFeatures: _tabular,
            color: AppColors.textTertiary,
          ),
        ),
      ],
    );
  }
}

class _ClockLine extends ConsumerWidget {
  const _ClockLine();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clock = ref.watch(
      globeControllerProvider.select((s) => TimeFormat.hms(s.localTime)),
    );
    return Text(
      clock,
      style: const TextStyle(
        fontSize: 46,
        height: 1.05,
        fontWeight: FontWeight.w200,
        letterSpacing: -1.2,
        fontFeatures: _tabular,
        color: AppColors.textPrimary,
      ),
    );
  }
}

class _DateButton extends ConsumerWidget {
  const _DateButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final date = ref.watch(
      globeControllerProvider.select((s) {
        final t = s.localTime;
        return DateTime(t.year, t.month, t.day);
      }),
    );

    return GlassPill(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      semanticLabel: GlobeStrings.pickDate,
      onTap: () => _pickDate(context, ref, date),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.calendar_month_rounded,
            size: 15,
            color: AppColors.sun,
          ),
          const SizedBox(width: 7),
          Text(
            TimeFormat.weekdayDate(date),
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              fontFeatures: _tabular,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(width: 4),
          const Icon(
            Icons.expand_more_rounded,
            size: 16,
            color: AppColors.textSecondary,
          ),
        ],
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
      helpText: GlobeStrings.pickDate,
    );
    if (picked == null || !context.mounted) return;
    ref.read(globeControllerProvider.notifier).selectDate(picked);
  }
}

class _SunReadout extends ConsumerWidget {
  const _SunReadout();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (elevation, azimuth, accent) = ref.watch(
      globeControllerProvider.select(
        (s) => (s.lighting.elevation, s.lighting.azimuth, s.lighting.uiAccent),
      ),
    );

    final below = elevation < 0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          below ? Icons.nightlight_round : Icons.wb_sunny_rounded,
          size: 15,
          color: accent,
        ),
        const SizedBox(width: 6),
        Text(
          '${elevation.toStringAsFixed(1)}°',
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            fontFeatures: _tabular,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(width: 6),
        Transform.rotate(
          angle: azimuth * 3.141592653589793 / 180.0,
          child: const Icon(
            Icons.navigation_rounded,
            size: 13,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(width: 3),
        Text(
          '${azimuth.round()}°',
          style: const TextStyle(
            fontSize: 12,
            fontFeatures: _tabular,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _SolarEventsRow extends ConsumerWidget {
  const _SolarEventsRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = ref.watch(
      globeControllerProvider.select((s) {
        String fmt(DateTime? utc) => utc == null
            ? GlobeStrings.noEvent
            : TimeFormat.hm(s.zone.localTime(utc));
        final t = s.day.times;
        return (
          kind: t.kind,
          sunrise: fmt(t.sunrise),
          noon: fmt(t.solarNoon),
          sunset: fmt(t.sunset),
          golden: fmt(t.goldenHourEveningStart ?? t.goldenHourMorningEnd),
        );
      }),
    );

    final polarNote = switch (labels.kind) {
      SolarDayKind.polarDay => GlobeStrings.polarDay,
      SolarDayKind.polarNight => GlobeStrings.polarNight,
      SolarDayKind.regular => null,
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _SolarEvent(
              icon: Icons.wb_twilight_rounded,
              color: AppColors.sunrise,
              time: labels.sunrise,
              label: GlobeStrings.sunrise,
            ),
            _SolarEvent(
              icon: Icons.wb_sunny_outlined,
              color: AppColors.sun,
              time: labels.noon,
              label: GlobeStrings.solarNoon,
            ),
            _SolarEvent(
              icon: Icons.nights_stay_outlined,
              color: AppColors.twilight,
              time: labels.sunset,
              label: GlobeStrings.sunset,
            ),
            _SolarEvent(
              icon: Icons.camera_rounded,
              color: AppColors.golden,
              time: labels.golden,
              label: GlobeStrings.goldenHour,
            ),
          ],
        ),
        if (polarNote != null) ...[
          const SizedBox(height: 8),
          Text(
            polarNote,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11.5,
              letterSpacing: 0.6,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ],
    );
  }
}

class _SolarEvent extends StatelessWidget {
  const _SolarEvent({
    required this.icon,
    required this.color,
    required this.time,
    required this.label,
  });

  final IconData icon;
  final Color color;
  final String time;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 4),
                Text(
                  time,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    fontFeatures: _tabular,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.fade,
            softWrap: false,
            style: const TextStyle(
              fontSize: 10.5,
              letterSpacing: 0.3,
              color: AppColors.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

class _HairlineDivider extends StatelessWidget {
  const _HairlineDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 0.8,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0x00FFFFFF), Color(0x33FFFFFF), Color(0x00FFFFFF)],
        ),
      ),
    );
  }
}
