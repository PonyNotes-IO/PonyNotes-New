import 'package:flowy_infra/theme_extension.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../widgets/database_card_presentation.dart';

/// Sunday is 0. Construct civil dates instead of adding 24 hours across DST.
List<List<DateTime>> computeMonthGrid(
  int year,
  int month, {
  int firstDayOfWeek = 0,
  bool showWeekends = true,
}) {
  final leading = (DateTime(year, month).weekday - firstDayOfWeek) % 7;
  final weeks = <List<DateTime>>[];
  final days = DateUtils.getDaysInMonth(year, month);
  for (var start = 1 - leading; start <= days; start += 7) {
    final week = <DateTime>[];
    for (var offset = 0; offset < 7; offset++) {
      final date = DateTime(year, month, start + offset);
      if (showWeekends || date.weekday <= DateTime.friday) week.add(date);
    }
    if (week.any((day) => day.month == month)) weeks.add(week);
  }
  return weeks;
}

// Thursday determines the ISO week year, even when the row spans New Year.
int _weekNumber(List<DateTime> week) {
  final day = week.firstWhere((d) => d.weekday == DateTime.thursday);
  final thursday = DateTime.utc(day.year, day.month, day.day);
  return thursday.difference(DateTime.utc(day.year)).inDays ~/ 7 + 1;
}

class CalendarEventItem<T> {
  const CalendarEventItem({
    required this.title,
    required this.data,
    this.time,
  });

  final String title;
  final T data;
  final String? time;
}

/// The grid owns presentation only. The host decides what tapping a day or
/// an event does and keeps its schedule model or published row outside it.
class CustomMonthGrid<T> extends StatelessWidget {
  const CustomMonthGrid({
    super.key,
    required this.year,
    required this.month,
    required this.events,
    this.firstDayOfWeek = 0,
    this.showWeekends = true,
    this.showWeekNumbers = false,
    this.compact = false,
    this.selectedDate,
    this.onDateTap,
    this.onEventTap,
  });

  final int year;
  final int month;
  final int firstDayOfWeek;
  final bool showWeekends;
  final bool showWeekNumbers;
  final bool compact;
  final Map<DateTime, List<CalendarEventItem<T>>> events;
  final DateTime? selectedDate;
  final ValueChanged<DateTime>? onDateTap;
  final ValueChanged<T>? onEventTap;

  @override
  Widget build(BuildContext context) {
    final af = AFThemeExtension.of(context);
    final grid = computeMonthGrid(
      year,
      month,
      firstDayOfWeek: firstDayOfWeek,
      showWeekends: showWeekends,
    );
    final locale = Localizations.localeOf(context).toLanguageTag();
    final weekday = DateFormat.E(locale);
    final monthLabel = DateFormat('MMM ', locale);
    final today = DateTime.now();
    final labelStyle = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      color: af.secondaryTextColor,
    );
    const numberWidth = 30.0;
    return Column(
      children: [
        SizedBox(
          height: 28,
          child: Row(
            children: [
              if (showWeekNumbers) const SizedBox(width: numberWidth),
              for (final day in grid.first)
                Expanded(
                  child: Text(
                    weekday.format(day),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: labelStyle,
                  ),
                ),
            ],
          ),
        ),
        for (final week in grid)
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showWeekNumbers)
                  SizedBox(
                    width: numberWidth,
                    child: Center(
                      child: Text('W${_weekNumber(week)}', style: labelStyle),
                    ),
                  ),
                for (final day in week)
                  Expanded(
                    child: _buildCell(context, af, day, today, monthLabel),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildCell(
    BuildContext context,
    AFThemeExtension af,
    DateTime date,
    DateTime today,
    DateFormat monthLabel,
  ) {
    final theme = Theme.of(context);
    final inMonth = date.month == month;
    final dayEvents = inMonth ? events[date] : null;
    final bgColor = DateUtils.isSameDay(date, selectedDate)
        ? theme.brightness == Brightness.dark
            ? const Color(0xFF484848)
            : theme.colorScheme.primary.withValues(alpha: 0.08)
        : date.weekday > DateTime.friday
            ? af.calendarWeekendBGColor
            : af.background;
    return GestureDetector(
      onTap: onDateTap == null ? null : () => onDateTap!(date),
      behavior: HitTestBehavior.translucent,
      child: Container(
        decoration: BoxDecoration(
          color: bgColor,
          border: Border.all(color: af.borderColor, width: 0.5),
        ),
        padding: const EdgeInsets.only(top: 5, right: 3, left: 3),
        child: Column(
          children: [
            Semantics(
              label: MaterialLocalizations.of(context).formatFullDate(date),
              excludeSemantics: true,
              child: LayoutBuilder(
                builder: (context, constraints) => DatabaseCalendarDayBadge(
                  date: date,
                  inMonth: inMonth,
                  today: DateUtils.isSameDay(today, date),
                  mobile: constraints.maxWidth < 68,
                  monthLabel: date.day == 1 ? monthLabel.format(date) : '',
                ),
              ),
            ),
            if (dayEvents != null && dayEvents.isNotEmpty && compact)
              Expanded(
                child: Center(
                  child: Semantics(
                    label: '${dayEvents.length} 项日程',
                    excludeSemantics: true,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          '${dayEvents.length}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else if (dayEvents != null && dayEvents.isNotEmpty)
              Expanded(
                child: ListView.builder(
                  primary: false,
                  padding: EdgeInsets.zero,
                  itemCount: dayEvents.length,
                  itemBuilder: (context, index) {
                    final event = dayEvents[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: DecoratedBox(
                        decoration: calendarEventDecoration(context),
                        child: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.onSurface,
                            alignment: AlignmentDirectional.centerStart,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: const Size(0, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: onEventTap == null
                              ? null
                              : () => onEventTap!(event.data),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                event.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium,
                              ),
                              if (event.time != null)
                                Text(
                                  event.time!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall,
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
