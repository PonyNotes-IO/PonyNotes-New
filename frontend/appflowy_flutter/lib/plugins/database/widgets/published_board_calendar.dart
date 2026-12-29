import 'dart:math' as math;

import 'package:appflowy/plugins/database/board/presentation/widgets/board_group_title.dart';
import 'package:appflowy/plugins/database/calendar/presentation/calendar_day_content.dart';
import 'package:appflowy/plugins/database/calendar/presentation/layout/sizes.dart';
import 'package:appflowy/plugins/database/grid/presentation/layout/published_grid.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_backend/protobuf/flowy-database2/select_option_entities.pb.dart';
import 'package:calendar_view/calendar_view.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'database_card_presentation.dart';

class PublishedBoard extends StatelessWidget {
  const PublishedBoard({
    super.key,
    required this.snapshot,
    required this.asset,
  });

  final Map<String, dynamic> snapshot;
  final Widget? Function(Object?) asset;

  @override
  Widget build(BuildContext context) {
    final rows = _PublishedRows(snapshot, asset);
    if (snapshot['gallery'] == true) {
      if (rows.items.isEmpty) return const Center(child: Text('此视图暂无记录'));
      return LayoutBuilder(
        builder: (context, constraints) {
          final columns = math.max(
            1,
            ((constraints.maxWidth - 12) / 232).floor(),
          );
          return ListView.builder(
            primary: false,
            shrinkWrap: !constraints.hasBoundedHeight,
            padding: const EdgeInsets.all(12),
            itemCount: (rows.items.length + columns - 1) ~/ columns,
            itemBuilder: (context, line) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                spacing: 12,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var column = 0; column < columns; column++)
                    Expanded(
                      child: line * columns + column < rows.items.length
                          ? rows.card(rows.items[line * columns + column])
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
            ),
          );
        },
      );
    }

    final labels = snapshot['groups'] as List? ?? const [];
    final ids = snapshot['group_ids'] as List? ?? const [];
    final groups = <({String? id, String label, List<Map> items})>[];
    final byId = <String, List<Map>>{};
    final byLabel = <String, List<Map>>{};
    List<Map> addGroup(String? id, String label) {
      final items = <Map>[];
      groups.add((id: id, label: label, items: items));
      if (id != null) byId[id] = items;
      byLabel[label] ??= items;
      return items;
    }

    for (var i = 0; i < labels.length; i++) {
      final label = labels[i] as String;
      final id = i < ids.length && ids[i] is String ? ids[i] as String : null;
      if (id == null ? !byLabel.containsKey(label) : !byId.containsKey(id)) {
        addGroup(id, label);
      }
    }
    for (final row in rows.items) {
      final label = row['group'] as String? ?? '未分组';
      final id = row['group_id'];
      final items = id is String && ids.isNotEmpty
          ? byId[id] ?? addGroup(id, label)
          : byLabel[label] ?? addGroup(null, label);
      items.add(row);
    }
    if (groups.isEmpty) return const Center(child: Text('此视图暂无记录'));
    final colors = snapshot['group_colors'] as Map?;
    final colorsById = snapshot['group_colors_by_id'] as Map?;
    final board = SingleChildScrollView(
      primary: false,
      scrollDirection: Axis.horizontal,
      padding: BoardLayout.topPadding + const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final group in groups)
            _column(
              context,
              rows,
              group.label,
              colorsById?[group.id] ?? colors?[group.label],
              group.items,
            ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (_, constraints) => constraints.hasBoundedHeight
          ? SingleChildScrollView(primary: false, child: board)
          : board,
    );
  }

  Widget _column(
    BuildContext context,
    _PublishedRows rows,
    String name,
    Object? color,
    List<Map> items,
  ) {
    final label = name.isEmpty ? '未分组' : name;
    final checkbox = snapshot['checkbox_groups'] == true &&
        (label == 'Yes' || label == 'No');
    final option = checkbox || color == null
        ? null
        : SelectOptionColorPB.values.firstWhere(
            (candidate) => candidate.name == color,
            orElse: () => SelectOptionColorPB.Purple,
          );
    return Padding(
      padding: BoardLayout.columnMargin,
      child: SizedBox(
        width: BoardLayout.columnWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: BoardLayout.headerHeight,
              padding: BoardLayout.headerPadding,
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Semantics(
                        header: true,
                        child: Tooltip(
                          message: label,
                          child: BoardGroupTitle(
                            label,
                            checked: checkbox ? label == 'Yes' : null,
                            color: option,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${items.length}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            for (final row in items)
              Padding(
                padding: BoardLayout.bodyPadding + BoardLayout.cardMargin,
                child: rows.card(row),
              ),
          ],
        ),
      ),
    );
  }
}

class PublishedCalendar extends StatefulWidget {
  const PublishedCalendar({
    super.key,
    required this.snapshot,
    required this.asset,
  });

  final Map<String, dynamic> snapshot;
  final Widget? Function(Object?) asset;

  @override
  State<PublishedCalendar> createState() => _PublishedCalendarState();
}

class _PublishedCalendarState extends State<PublishedCalendar> {
  late DateTime _month;
  final _monthView = GlobalKey<MonthViewState<Map>>();
  late final _controller = EventController<Map>(
    eventFilter: (date, _) => _scheduled[date] ?? const [],
  );
  late _PublishedRows _rows;
  late List<Map> _unscheduled;
  late Map<DateTime, List<CalendarEventData<Map>>> _scheduled;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime.utc(now.year, now.month);
    _indexRows();
  }

  @override
  void didUpdateWidget(covariant PublishedCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.snapshot != widget.snapshot ||
        oldWidget.asset != widget.asset) {
      _indexRows();
    }
  }

  static DateTime? _date(Object? raw) {
    if (raw is! String || raw.length != 10) return null;
    final parsed = DateTime.tryParse('${raw}T00:00:00Z');
    return parsed != null && parsed.toIso8601String().startsWith('${raw}T')
        ? parsed
        : null;
  }

  static final _clock = RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$');

  static String? _time(Map row) {
    if (row['all_day'] == true) return null;
    final start = row['start_time'];
    final end = row['end_time'];
    if (start is! String || !_clock.hasMatch(start)) return null;
    return end is String && _clock.hasMatch(end) ? '$start–$end' : start;
  }

  void _indexRows() {
    _rows = _PublishedRows(widget.snapshot, widget.asset);
    _unscheduled = [];
    _scheduled = {};
    final last = DateTime.utc(_month.year, _month.month + 1, 0);
    for (final row in _rows.items) {
      final start = _date(row['date']);
      if (start == null) {
        _unscheduled.add(row);
        continue;
      }
      if (start.isAfter(last)) continue;
      final end = _date(row['end_date']);
      final until = end == null || end.isBefore(start) ? start : end;
      if (until.isBefore(_month)) continue;
      // Only expand the intersection, never an untrusted multi-year range.
      final firstDay = start.isBefore(_month) ? 1 : start.day;
      final lastDay = until.isAfter(last) ? last.day : until.day;
      // These are already civil dates in the field's timezone, not instants.
      final event = CalendarEventData<Map>(
        date: start,
        title: _rows.titleFor(row),
        event: row,
        description: _time(row) ?? '',
      );
      for (var day = firstDay; day <= lastDay; day++) {
        final date = DateTime(_month.year, _month.month, day);
        (_scheduled[date] ??= []).add(event);
      }
    }
  }

  void _changeMonth(DateTime month) {
    if (month == _month) return;
    setState(() {
      _month = month;
      _indexRows();
    });
  }

  void _showEvent(Map row) {
    final start = _date(row['date'])!;
    final end = _date(row['end_date']);
    final time = _time(row);
    final zone = row['timezone'];
    final schedule = [
      row['date'],
      if (end != null && end.isAfter(start)) '– ${row['end_date']}',
      if (time != null) time,
      if (time != null && zone is String && zone.isNotEmpty) zone,
    ].join(' ');
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(schedule, style: Theme.of(context).textTheme.bodySmall),
              _rows.card(row, framed: false),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    );
  }

  void _showUndated() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('没有事件 (${_unscheduled.length})'),
        content: SizedBox(
          width: 282,
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: _unscheduled.length,
            itemBuilder: (_, index) => _rows.card(_unscheduled[index]),
            separatorBuilder: (_, __) => const SizedBox(height: 6),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    );
  }

  void _navigate(DateTime date) {
    final view = _monthView.currentState;
    if (view != null) {
      view.jumpToMonth(DateTime(date.year, date.month));
    } else {
      _changeMonth(DateTime.utc(date.year, date.month));
    }
  }

  Widget _header(DateTime month) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final labels = MaterialLocalizations.of(context);
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(fontSize: 10);
    final compact = MediaQuery.sizeOf(context).width < 540;
    final iconSize = compact
        ? const Size.square(44)
        : Size(CalendarSize.navigatorButtonWidth, CalendarSize.navigatorButtonHeight);
    final iconStyle = IconButton.styleFrom(
      minimumSize: iconSize,
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          header: true,
          liveRegion: true,
          child: Text(
            DateFormat('MMMM y', locale).format(month),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AFIconButton(
              style: iconStyle,
              icon: const Icon(Icons.chevron_left, size: 16),
              tooltip: labels.previousMonthTooltip,
              onPressed: () => _navigate(DateTime(month.year, month.month - 1)),
            ),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: iconSize,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => _navigate(DateTime.now()),
              child: Text(labels.currentDateLabel, style: style),
            ),
            AFIconButton(
              style: iconStyle,
              icon: const Icon(Icons.chevron_right, size: 16),
              tooltip: labels.nextMonthTooltip,
              onPressed: () => _navigate(DateTime(month.year, month.month + 1)),
            ),
            const SizedBox(width: 6),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                side: BorderSide(color: theme.dividerColor),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: iconSize,
              ),
              onPressed: _unscheduled.isEmpty ? null : _showUndated,
              child: Text('没有事件 (${_unscheduled.length})', style: style),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final weekdays = DateFormat.EEEE(locale).dateSymbols.WEEKDAYS;
    final monthLabel = DateFormat('MMM ', locale);
    final eventDate = DateFormat('MMM d, y', locale);
    final first = widget.snapshot['first_day_of_week'];
    final start = WeekDays.values[((first is int ? first : 0) - 1) % 7];
    final weekends = widget.snapshot['show_weekends'] != false;
    final numbers = widget.snapshot['show_week_numbers'] == true;
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 9,
      color: theme.hintColor,
    );

    Widget weekday(int index) => Padding(
          padding: CalendarSize.daysOfWeekInsets,
          child: Text(
            weekdays[(index + 1) % 7],
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: labelStyle,
          ),
        );

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - (numbers ? 32 : 0)) /
            (weekends ? 7 : 5);
        final compact = width < 88;
        Widget day(
          DateTime date,
          List<CalendarEventData<Map>> events,
          bool today,
          bool inMonth,
          bool lastColumn,
          bool lastRow,
        ) {
          final inset = compact ? 1.0 : 4.0;
          return DecoratedBox(
            decoration: CalendarDayContent.decoration(
              context,
              date,
              lastColumn: lastColumn,
              lastRow: lastRow,
            ),
            child: CalendarDayContent(
              date: date,
              isToday: today,
              isInMonth: inMonth,
              monthLabel: date.day == 1 && !compact ? monthLabel.format(date) : '',
              child: !inMonth || events.isEmpty
                  ? null
                  : Expanded(
                      child: ListView.separated(
                        primary: false,
                        padding: EdgeInsets.fromLTRB(inset, 0, inset, 4),
                        itemCount: events.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 4),
                        itemBuilder: (_, i) =>
                            _eventCard(events[i], eventDate, compact),
                      ),
                    ),
            ),
          );
        }

        if (weekends && !numbers) {
          return MonthView<Map>(
            key: _monthView,
            controller: _controller,
            initialMonth: _month,
            width: constraints.maxWidth,
            startDay: start,
            useAvailableVerticalSpace: true,
            showBorder: false,
            headerBuilder: _header,
            weekDayBuilder: weekday,
            onPageChange: (month, _) =>
                _changeMonth(DateTime.utc(month.year, month.month)),
            cellBuilder: (date, events, today, inMonth, position) => day(
              date,
              events,
              today,
              inMonth,
              const {
                CellPosition.right,
                CellPosition.topRight,
                CellPosition.bottomRight,
              }.contains(position),
              const {
                CellPosition.bottom,
                CellPosition.bottomLeft,
                CellPosition.bottomRight,
              }.contains(position),
            ),
          );
        }

        // MonthView fixes the grid at seven columns. Use its same six weeks
        // and day cells when a view removes weekends or adds ISO week labels.
        final dates = _month.datesOfMonths(startDay: start);
        final columns = [
          for (var i = 0; i < 7; i++)
            if (weekends || dates[i].weekday <= DateTime.friday) i,
        ];
        final now = DateTime.now();
        Widget cell(int row, int column) {
          final date = dates[7 * row + column];
          return Expanded(
            child: day(
              date,
              _scheduled[date] ?? const [],
              DateUtils.isSameDay(date, now),
              date.month == _month.month,
              column == columns.last,
              row == 5,
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(_month),
            Row(
              children: [
                if (numbers) const SizedBox(width: 32),
                for (final i in columns)
                  Expanded(child: weekday(dates[i].weekday - 1)),
              ],
            ),
            for (var row = 0; row < 6; row++)
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (numbers)
                      SizedBox(
                        width: 32,
                        child: Center(
                          child: Text(
                            'W${_weekNumber(dates[row * 7])}',
                            style: labelStyle,
                          ),
                        ),
                      ),
                    for (final i in columns) cell(row, i),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  int _weekNumber(DateTime start) {
    final thursday = DateTime.utc(
      start.year,
      start.month,
      start.day + (DateTime.thursday - start.weekday) % 7,
    );
    return thursday.difference(DateTime.utc(thursday.year)).inDays ~/ 7 + 1;
  }

  Widget _eventCard(
    CalendarEventData<Map> event,
    DateFormat format,
    bool compact,
  ) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(fontSize: 10, height: 1.3);
    return Material(
      type: MaterialType.transparency,
      child: Ink(
        decoration: calendarEventDecoration(context),
        child: InkWell(
          onTap: () => _showEvent(event.event!),
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: EdgeInsets.all(compact ? 3 : 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  event.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style?.copyWith(fontSize: 11),
                ),
                if (!compact) ...[
                  const SizedBox(height: 4),
                  Text(
                    format.format(event.date),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                  if (event.description.isNotEmpty)
                    Text(event.description, style: style),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PublishedRows {
  _PublishedRows(Map<String, dynamic> snapshot, this.asset)
      : items = (snapshot['rows'] as List? ?? const []).cast<Map>(),
        _kinds = snapshot['column_types'] as List? ?? const [],
        _primaryIndex = switch (snapshot['primary_index']) {
          final int index when index >= 0 => index,
          _ => 0,
        };

  final List<Map> items;
  final List _kinds;
  final int _primaryIndex;
  final Widget? Function(Object?) asset;

  String titleFor(Map row) => title(row, primaryIndex: _primaryIndex);

  static String title(Map row, {int primaryIndex = 0}) {
    final cells = row['cells'] as List? ?? const [];
    final index = primaryIndex < cells.length ? primaryIndex : 0;
    final text = cells.isEmpty ? '' : cells[index] as String;
    return text.trim().isEmpty ? '未命名记录' : text;
  }

  Widget card(Map row, {bool framed = true}) => _PublishedRowCard(
        row: row,
        kinds: _kinds,
        primaryIndex: _primaryIndex,
        asset: asset,
        framed: framed,
      );
}

class _PublishedRowCard extends StatelessWidget {
  const _PublishedRowCard({
    required this.row,
    required this.kinds,
    required this.primaryIndex,
    required this.asset,
    required this.framed,
  });

  final Map row;
  final List kinds;
  final int primaryIndex;
  final Widget? Function(Object?) asset;
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rawCover = row['cover'];
    final cover = rawCover == null ? null : asset(rawCover);
    final cells = row['cells'] as List? ?? const [];
    final typed = row['typed'] as Map?;
    final media = row['media'] as Map?;
    final columnCount = math.max(cells.length, kinds.length);
    final content = DatabaseCardContent(
      cover:
          cover == null ? null : SizedBox(width: double.infinity, child: cover),
      cells: [
        Container(
          alignment: AlignmentDirectional.centerStart,
          padding: const EdgeInsets.all(4),
          child: Text(
            _PublishedRows.title(row, primaryIndex: primaryIndex),
            maxLines: framed ? 2 : null,
            overflow: framed ? TextOverflow.ellipsis : null,
            style: theme.textTheme.bodyMedium,
          ),
        ),
        for (var column = 0; column < columnCount; column++)
          ..._property(cells, column, typed?['$column'], media?['$column']),
      ],
    );
    if (!framed) return content;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: boardCardDecoration(context),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => _showDetails(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: content,
          ),
        ),
      ),
    );
  }

  void _showDetails(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: _PublishedRowCard(
            row: row,
            kinds: kinds,
            primaryIndex: primaryIndex,
            asset: asset,
            framed: false,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    );
  }

  Iterable<Widget> _property(
    List cells,
    int column,
    Object? typed,
    Object? media,
  ) sync* {
    var hasAsset = false;
    if (media is List) {
      for (final descriptor in media) {
        final rendered = descriptor == null ? null : asset(descriptor);
        if (rendered == null) continue;
        hasAsset = true;
        yield rendered;
      }
    }
    if (hasAsset ||
        column == (primaryIndex < cells.length ? primaryIndex : 0)) {
      return;
    }
    final text = column < cells.length ? cells[column] as String : '';
    if (text.isNotEmpty ||
        typed is bool ||
        (typed is List && typed.isNotEmpty)) {
      yield PublishedCell(
        text: text,
        kind: column < kinds.length ? kinds[column] : null,
        typed: typed,
        wrap: true,
      );
    }
  }
}
