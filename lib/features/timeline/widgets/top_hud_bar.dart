import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/time_format.dart';
import '../../../core/sun_calculator.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/surface_panel.dart';
import '../../home/aurora_strings.dart';
import '../timeline_controller.dart';
import 'timeline_bar.dart';

const List<FontFeature> _tabular = <FontFeature>[FontFeature.tabularFigures()];

/// High-contrast dark top HUD bar (`Color(0xEA090B0F)`, zero blur) designed
/// to stay crisp over bright daytime terrain, clouds, or snow.
///
/// Displays the live tabular clock, concise non-clipping timezone badge
/// (e.g. `EET +2`, `CET +1`), expandable solar details, and interface toggle.
class TopHudBar extends ConsumerStatefulWidget {
  const TopHudBar({super.key, this.onHide});

  final VoidCallback? onHide;

  @override
  ConsumerState<TopHudBar> createState() => _TopHudBarState();
}

class _TopHudBarState extends ConsumerState<TopHudBar> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final accent = ref.watch(
      timelineControllerProvider.select((s) => s.lighting.uiAccent),
    );

    return SurfacePanel(
      backgroundColor: AppColors.hudFill,
      borderColor: AppColors.glassBorderStrong,
      tint: accent,
      borderRadius: const BorderRadius.all(Radius.circular(20)),
      padding: const EdgeInsets.fromLTRB(14, 5, 6, 5),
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
                  const Expanded(child: _ZoneClockRow()),
                  if (constraints.maxWidth >= 500) ...const [
                    _SunReadout(),
                    SizedBox(width: 8),
                  ],
                  _HudIconButton(
                    icon: _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    tooltip: _expanded
                        ? AuroraStrings.lessDetails
                        : AuroraStrings.moreDetails,
                    onTap: () => setState(() => _expanded = !_expanded),
                  ),
                  if (widget.onHide case final hide?)
                    _HudIconButton(
                      icon: Icons.visibility_off_outlined,
                      tooltip: AuroraStrings.hideInterface,
                      onTap: hide,
                    ),
                ],
              ),
            ),
            if (_expanded) ...const [
              SizedBox(height: 6),
              Padding(
                padding: EdgeInsets.only(right: 8),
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
                padding: EdgeInsets.only(right: 8),
                child: LightPhaseLine(),
              ),
              SizedBox(height: 9),
              _HairlineDivider(),
              SizedBox(height: 8),
              Padding(
                padding: EdgeInsets.only(right: 8, bottom: 6),
                child: _SolarEventsRow(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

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
      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
    );
  }
}

class _ZoneClockRow extends ConsumerWidget {
  const _ZoneClockRow();

  static String _shortZoneCity(String zoneId, bool isMaritime) {
    if (isMaritime) return AuroraStrings.internationalWaters;
    final slash = zoneId.lastIndexOf('/');
    final raw = slash >= 0 ? zoneId.substring(slash + 1) : zoneId;
    final clean = raw.replaceAll('_', ' ');
    return switch (clean) {
      'Tokyo' => 'Tokijas',
      'New York' => 'Niujorkas',
      'Dubai' => 'Dubajus',
      'Reykjavik' => 'Reikjavikas',
      'Zurich' => 'Ciurichas',
      'Rome' => 'Roma',
      'Athens' => 'Atėnai',
      'Oslo' => 'Oslas',
      'Singapore' => 'Singapūras',
      'Lisbon' => 'Lisabona',
      'Paris' => 'Paryžius',
      'London' => 'Londonas',
      'Berlin' => 'Berlynas',
      'Warsaw' => 'Varšuva',
      'Riga' => 'Ryga',
      'Tallinn' => 'Talinas',
      _ => clean,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (city, shortTz) = ref.watch(
      timelineControllerProvider.select(
        (s) => (
          _shortZoneCity(s.zone.id, s.zone.isMaritime),
          s.zone.shortLabel(s.instantUtc),
        ),
      ),
    );

    return Row(
      children: [
        const Flexible(
          flex: 0,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: _ClockText(),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  city,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.15,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.15,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0x22FFFFFF),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: const Color(0x28FFFFFF),
                    width: 0.7,
                  ),
                ),
                child: Text(
                  shortTz,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(
                    fontSize: 10.5,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                    fontFeatures: _tabular,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ClockText extends ConsumerWidget {
  const _ClockText();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clock = ref.watch(
      timelineControllerProvider.select((s) => TimeFormat.hms(s.localTime)),
    );
    return Text(
      clock,
      style: const TextStyle(
        fontSize: 21,
        height: 1.1,
        fontWeight: FontWeight.w400,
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
      timelineControllerProvider.select((s) {
        final t = s.localTime;
        return DateTime(t.year, t.month, t.day);
      }),
    );

    return SurfacePill(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      semanticLabel: AuroraStrings.pickDate,
      onTap: () => _pickDate(context, ref, date),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.calendar_month_rounded,
            size: 14,
            color: AppColors.sun,
          ),
          const SizedBox(width: 6),
          Text(
            TimeFormat.weekdayDate(date),
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              fontFeatures: _tabular,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(width: 3),
          const Icon(
            Icons.expand_more_rounded,
            size: 15,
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
      helpText: AuroraStrings.pickDate,
    );
    if (picked == null || !context.mounted) return;
    ref.read(timelineControllerProvider.notifier).selectDate(picked);
  }
}

class _SunReadout extends ConsumerWidget {
  const _SunReadout();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (elevation, azimuth, accent) = ref.watch(
      timelineControllerProvider.select(
        (s) => (s.lighting.elevation, s.lighting.azimuth, s.lighting.uiAccent),
      ),
    );

    final below = elevation < 0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          below ? Icons.nightlight_round : Icons.wb_sunny_rounded,
          size: 14,
          color: accent,
        ),
        const SizedBox(width: 5),
        Text(
          '${elevation.toStringAsFixed(1)}°',
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            fontFeatures: _tabular,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(width: 5),
        Transform.rotate(
          angle: azimuth * 3.141592653589793 / 180.0,
          child: const Icon(
            Icons.navigation_rounded,
            size: 12,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(width: 3),
        Text(
          '${azimuth.round()}°',
          style: const TextStyle(
            fontSize: 11.5,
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
      timelineControllerProvider.select((s) {
        String fmt(DateTime? utc) => utc == null
            ? AuroraStrings.noEvent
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
      SolarDayKind.polarDay => AuroraStrings.polarDay,
      SolarDayKind.polarNight => AuroraStrings.polarNight,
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
              label: AuroraStrings.sunrise,
            ),
            _SolarEvent(
              icon: Icons.wb_sunny_outlined,
              color: AppColors.sun,
              time: labels.noon,
              label: AuroraStrings.solarNoon,
            ),
            _SolarEvent(
              icon: Icons.nights_stay_outlined,
              color: AppColors.twilight,
              time: labels.sunset,
              label: AuroraStrings.sunset,
            ),
            _SolarEvent(
              icon: Icons.camera_rounded,
              color: AppColors.golden,
              time: labels.golden,
              label: AuroraStrings.goldenHour,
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
                Icon(icon, size: 13, color: color),
                const SizedBox(width: 4),
                Text(
                  time,
                  style: const TextStyle(
                    fontSize: 13.5,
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
              fontSize: 10,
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
