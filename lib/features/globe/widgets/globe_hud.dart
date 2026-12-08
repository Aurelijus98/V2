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
import 'time_panel.dart';

const List<FontFeature> _tabular = <FontFeature>[FontFeature.tabularFigures()];

/// Top glass HUD, compact by default so the globe stays visible: one slim
/// line with the place, local clock, LIVE and two toggles. The chevron
/// opens the details (date picker, sun position, the day's solar events);
/// the eye hides the whole interface. Each line is its own Consumer bound
/// to a narrow `select`, so the 1 Hz clock tick rebuilds only the clock.
class GlobeHud extends ConsumerStatefulWidget {
  const GlobeHud({super.key, this.onHide});

  /// Hides every overlay (the screen shows a single button to bring it back).
  final VoidCallback? onHide;

  @override
  ConsumerState<GlobeHud> createState() => _GlobeHudState();
}

class _GlobeHudState extends ConsumerState<GlobeHud> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final accent = ref.watch(
      globeControllerProvider.select((s) => s.lighting.uiAccent),
    );

    return GlassPanel(
      tint: accent,
      blurSigma: 12,
      borderRadius: const BorderRadius.all(Radius.circular(22)),
      padding: const EdgeInsets.fromLTRB(14, 5, 5, 5),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  const Expanded(child: _ZoneLine()),
                  if (constraints.maxWidth >= 520) ...const [
                    _SunReadout(),
                    SizedBox(width: 10),
                  ],
                  const LiveButton(),
                  _HudIconButton(
                    icon: _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    tooltip: _expanded
                        ? GlobeStrings.lessDetails
                        : GlobeStrings.moreDetails,
                    onTap: () => setState(() => _expanded = !_expanded),
                  ),
                  if (widget.onHide case final hide?)
                    _HudIconButton(
                      icon: Icons.visibility_off_outlined,
                      tooltip: GlobeStrings.hideInterface,
                      onTap: hide,
                    ),
                ],
              ),
            ),
            if (_expanded) ...const [
              SizedBox(height: 6),
              Padding(
                padding: EdgeInsets.only(right: 9),
                child: Row(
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
              ),
              SizedBox(height: 8),
              Padding(
                padding: EdgeInsets.only(right: 9),
                child: LightPhaseLine(),
              ),
              SizedBox(height: 10),
              _HairlineDivider(),
              SizedBox(height: 8),
              Padding(
                padding: EdgeInsets.only(right: 9, bottom: 6),
                child: _SolarEventsRow(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Small round icon button on the HUD line.
class _HudIconButton extends StatelessWidget {
  const _HudIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      tooltip: tooltip,
      icon: Icon(icon, size: 20),
      color: AppColors.textSecondary,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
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
        // Scales down on very narrow phones instead of overflowing.
        const Flexible(
          flex: 3,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: _ClockLine(),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          flex: 2,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                offset,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 10.5,
                  height: 1.2,
                  fontFeatures: _tabular,
                  color: AppColors.textTertiary,
                ),
              ),
            ],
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
        fontSize: 22,
        height: 1.1,
        fontWeight: FontWeight.w300,
        letterSpacing: -0.4,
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
