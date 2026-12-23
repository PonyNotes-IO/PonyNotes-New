import 'package:flowy_infra/theme_extension.dart';
import 'package:flutter/material.dart';

import '../../widgets/database_card_presentation.dart';

/// The database day cell without editor, drag/drop or workspace dependencies.
class CalendarDayContent extends StatelessWidget {
  const CalendarDayContent({
    super.key,
    required this.date,
    required this.isToday,
    required this.isInMonth,
    required this.monthLabel,
    required this.child,
    this.mobile = false,
  });

  final DateTime date;
  final bool isToday;
  final bool isInMonth;
  final String monthLabel;
  final bool mobile;
  final Widget? child;

  static BoxDecoration decoration(
    BuildContext context,
    DateTime date, {
    required bool lastColumn,
    required bool lastRow,
  }) {
    final side = BorderSide(color: Theme.of(context).dividerColor);
    return BoxDecoration(
      color: date.weekday >= DateTime.saturday
          ? AFThemeExtension.of(context).calendarWeekendBGColor
          : Colors.transparent,
      border: Border(
        top: side,
        left: side,
        bottom: lastRow ? side : BorderSide.none,
        right: lastColumn ? side : BorderSide.none,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: DatabaseCalendarDayBadge(
                date: date,
                inMonth: isInMonth,
                today: isToday,
                mobile: mobile,
                monthLabel: monthLabel,
              ),
            ),
            const SizedBox(height: 6),
            if (child != null) child!,
          ],
        ),
      );
}
