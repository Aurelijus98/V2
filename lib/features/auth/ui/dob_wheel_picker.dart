import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../data/age.dart';
import '../platform/haptics.dart';
import 'auth_style.dart';

/// iOS-style date of birth wheels (Month / Day / Year) with a haptic tick on
/// every row change. Built on [ListWheelScrollView] (no Cupertino dependency).
class DobWheelPicker extends StatefulWidget {
  const DobWheelPicker({
    super.key,
    required this.initial,
    required this.onChanged,
    required this.today,
    this.onTick = selectionTick,
  });

  final DateTime initial;
  final DateTime today;
  final ValueChanged<DateTime> onChanged;

  /// Called once per selection change of any wheel (haptics; injectable for tests).
  final VoidCallback onTick;

  static const List<String> months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  @override
  State<DobWheelPicker> createState() => _DobWheelPickerState();
}

class _DobWheelPickerState extends State<DobWheelPicker> {
  static const double _row = 40;
  late int _month = widget.initial.month;
  late int _day = widget.initial.day;
  late int _year = widget.initial.year;
  late final int _firstYear = widget.today.year - 110;
  late final int _lastYear = widget.today.year;

  late final FixedExtentScrollController _m = FixedExtentScrollController(
    initialItem: _month - 1,
  );
  late final FixedExtentScrollController _d = FixedExtentScrollController(
    initialItem: _day - 1,
  );
  late final FixedExtentScrollController _y = FixedExtentScrollController(
    initialItem: _year - _firstYear,
  );

  @override
  void dispose() {
    _m.dispose();
    _d.dispose();
    _y.dispose();
    super.dispose();
  }

  void _emit() {
    final maxDay = daysInMonth(_year, _month);
    if (_day > maxDay) {
      _day = maxDay;
      // Keep the day wheel in sync (e.g. 31 -> 30 when switching to April).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_d.hasClients) _d.jumpToItem(_day - 1);
      });
    }
    widget.onChanged(DateTime(_year, _month, _day));
  }

  @override
  Widget build(BuildContext context) {
    final maxDay = daysInMonth(_year, _month);
    // Mouse/trackpad drag too (web + desktop), not only touch.
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context)
          .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
      child: SizedBox(
        height: _row * 5,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Selection band.
            IgnorePointer(
              child: Container(
                height: _row,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: const Color(0x14FFFFFF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AuthStyle.emeraldSoft),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  flex: 5,
                  child: _wheel(
                    key: const Key('dob-month'),
                    controller: _m,
                    count: 12,
                    label: (i) => DobWheelPicker.months[i],
                    onSelected: (i) {
                      _month = i + 1;
                      setState(_emit);
                    },
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: _wheel(
                    key: const Key('dob-day'),
                    controller: _d,
                    count: maxDay,
                    label: (i) => '${i + 1}',
                    onSelected: (i) {
                      _day = i + 1;
                      setState(_emit);
                    },
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: _wheel(
                    key: const Key('dob-year'),
                    controller: _y,
                    count: _lastYear - _firstYear + 1,
                    label: (i) => '${_firstYear + i}',
                    onSelected: (i) {
                      _year = _firstYear + i;
                      setState(_emit);
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _wheel({
    required Key key,
    required FixedExtentScrollController controller,
    required int count,
    required String Function(int) label,
    required ValueChanged<int> onSelected,
  }) {
    return ListWheelScrollView.useDelegate(
      key: key,
      controller: controller,
      itemExtent: _row,
      physics: const FixedExtentScrollPhysics(),
      diameterRatio: 1.35,
      perspective: 0.004,
      useMagnifier: true,
      magnification: 1.08,
      overAndUnderCenterOpacity: 0.38,
      onSelectedItemChanged: (i) {
        widget.onTick();
        onSelected(i);
      },
      childDelegate: ListWheelChildBuilderDelegate(
        childCount: count,
        builder: (context, i) => Center(
          child: Text(
            label(i),
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 19,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
