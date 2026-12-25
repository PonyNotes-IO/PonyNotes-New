import 'package:appflowy/plugins/database/calendar/presentation/calendar_day_content.dart';
import 'package:appflowy/plugins/database/calendar/presentation/custom_month_grid.dart';
import 'package:appflowy/plugins/database/widgets/published_board_calendar.dart';
import 'package:appflowy/workspace/application/settings/appearance/base_appearance.dart';
import 'package:appflowy/workspace/application/settings/appearance/desktop_appearance.dart';
import 'package:flowy_infra/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

String _date(DateTime day) => day.toIso8601String().substring(0, 10);

MaterialApp _host(List<Map<String, Object>> rows) => MaterialApp(
      theme: DesktopAppearance().getThemeData(
        AppTheme.fallback,
        Brightness.light,
        defaultFontFamily,
        builtInCodeFontFamily,
      ),
      home: Material(
        child: PublishedCalendar(
          snapshot: {
            'primary_index': 1,
            'column_types': ['text', 'text'],
            'rows': rows,
          },
          asset: (_) => null,
        ),
      ),
    );

void main() {
  testWidgets('published month uses six weeks and Chinese database labels',
      (tester) async {
    await initializeDateFormatting('zh_CN');
    final now = DateTime.now();
    final date = DateTime(now.year, now.month, 22);
    final host = _host([
      {'cells': ['', '项目交付'], 'date': _date(date)},
    ]);
    await tester.pumpWidget(
      MaterialApp(
        theme: host.theme,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: host.home,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CalendarDayContent), findsNWidgets(42));
    expect(find.text(DateFormat('MMMM y', 'zh_CN').format(date)), findsOneWidget);
    expect(find.text('今天'), findsOneWidget);
    expect(
      tester.getCenter(find.text('星期日')).dx,
      lessThan(tester.getCenter(find.text('星期六')).dx),
    );
    final cell = find.byWidgetPredicate(
      (w) => w is CalendarDayContent && w.isInMonth && w.date.day == 22,
    );
    expect(
      find.descendant(of: cell, matching: find.text('项目交付')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: cell,
        matching: find.text('${date.month}月 22, ${date.year}'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('narrow screens keep each event inside its own day',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(358, 660));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime.now();
    final start = _date(DateTime.utc(now.year, now.month, 11));
    final end = _date(DateTime.utc(now.year, now.month, 12));
    await tester.pumpWidget(
      _host([
        {
          'cells': ['Location', 'Conference'],
          'date': start,
          'end_date': end,
        },
        {
          'cells': ['Office', 'Review'],
          'date': end,
        },
      ]),
    );
    expect(find.text('Conference'), findsNWidgets(2));
    final day = find.byWidgetPredicate(
      (w) => w is CalendarDayContent && w.date.day == 12 && w.isInMonth,
    );
    expect(
      find.descendant(of: day, matching: find.text('Review')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: day, matching: find.text('Conference')),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('Review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(find.text('Office'), findsOneWidget);
  });
  testWidgets('published ranges stay on their civil dates across months',
      (tester) async {
    final now = DateTime.now();
    final start = _date(DateTime.utc(now.year, now.month + 1, 0));
    final end = _date(DateTime.utc(now.year, now.month + 1, 2));
    await tester.pumpWidget(
      _host([
        {
          'cells': ['Location', 'Conference'],
          'date': start,
          'end_date': end,
          'start_time': '23:30',
          'end_time': '01:15',
          'timezone': 'Asia/Shanghai',
          'all_day': false,
        },
        {
          'cells': ['', 'Invalid date'],
          'date': '2025-02-29',
        },
      ]),
    );
    expect(find.text('Conference'), findsOneWidget);
    expect(find.text('Location'), findsNothing);
    expect(find.text('Invalid date'), findsNothing);
    await tester.tap(find.text('没有事件 (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Invalid date'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    expect(find.text('Conference'), findsNWidgets(2));
    expect(find.text('23:30–01:15'), findsNWidgets(2));
    await tester.tap(find.text('Conference').first);
    await tester.pumpAndSettle();
    expect(
      find.text('$start – $end 23:30–01:15 Asia/Shanghai'),
      findsOneWidget,
    );
    expect(find.text('Location'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
  });

  testWidgets('all-day events ignore clocks and invalid end dates',
      (tester) async {
    await tester.pumpWidget(
      _host([
        {
          'cells': ['', 'Holiday'],
          'date': _date(DateTime.now()),
          'end_date': '2020-01-32',
          'all_day': true,
          'start_time': '08:00',
        },
      ]),
    );
    expect(find.text('Holiday'), findsOneWidget);
    expect(find.text('08:00'), findsNothing);
    expect(find.text('没有事件 (0)'), findsOneWidget);
  });

  testWidgets('week labels follow ISO year boundaries without weekends',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: DesktopAppearance().getThemeData(
          AppTheme.fallback,
          Brightness.light,
          defaultFontFamily,
          builtInCodeFontFamily,
        ),
        home: const Material(
          child: CustomMonthGrid<String>(
            year: 2021,
            month: 1,
            events: {},
            firstDayOfWeek: DateTime.monday,
            showWeekends: false,
            showWeekNumbers: true,
          ),
        ),
      ),
    );
    expect(find.text('W53'), findsOneWidget);
    expect(find.text('W1'), findsOneWidget);
    expect(find.text('Sat'), findsNothing);
    expect(find.text('Sun'), findsNothing);
  });
}
