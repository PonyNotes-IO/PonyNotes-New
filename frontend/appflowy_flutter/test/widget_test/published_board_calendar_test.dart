import 'package:appflowy/plugins/database/widgets/published_board_calendar.dart';
import 'package:appflowy/workspace/application/settings/appearance/base_appearance.dart';
import 'package:appflowy/workspace/application/settings/appearance/desktop_appearance.dart';
import 'package:flowy_infra/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget view) => MaterialApp(
      theme: DesktopAppearance().getThemeData(
        AppTheme.fallback,
        Brightness.light,
        defaultFontFamily,
        builtInCodeFontFamily,
      ),
      home: Material(child: view),
    );

Widget? _asset(Object? raw) => raw is Map ? Text(raw['label'] as String) : null;

String _date(DateTime date) => date.toIso8601String().substring(0, 10);

void main() {
  testWidgets('board keeps published column order and empty columns',
      (tester) async {
    await tester.pumpWidget(
      _host(
        PublishedBoard(
          snapshot: const {
            'groups': ['Doing', 'Backlog', 'Done'],
            'group_colors': {'Doing': 'Purple'},
            'column_types': ['text', 'multi_select'],
            'rows': [
              {
                'group': 'Done',
                'cells': ['Release notes'],
              },
              {
                'group': 'Doing',
                'cells': ['Review checklist', ''],
                'typed': {
                  '1': [
                    {'name': 'Editorial', 'color': 'Blue'},
                  ],
                },
              },
            ],
          },
          asset: _asset,
        ),
      ),
    );

    final doingX = tester.getTopLeft(find.text('Doing')).dx;
    final backlogX = tester.getTopLeft(find.text('Backlog')).dx;
    final doneX = tester.getTopLeft(find.text('Done')).dx;
    expect(doingX, lessThan(backlogX));
    expect(backlogX, lessThan(doneX));
    expect(
      tester.getTopLeft(find.text('Review checklist')).dx,
      lessThan(backlogX),
    );
    expect(
      tester.getTopLeft(find.text('Release notes')).dx,
      greaterThan(backlogX),
    );
    expect(find.text('Editorial'), findsOneWidget);
  });

  testWidgets('gallery cards show the cover and the audited attachments',
      (tester) async {
    await tester.pumpWidget(
      _host(
        PublishedBoard(
          snapshot: const {
            'layout': 1,
            'gallery': true,
            'column_types': ['text', 'media'],
            'rows': [
              {
                'cells': ['Reference', 'Legacy attachment name'],
                'cover': {'label': 'Public cover'},
                'media': {
                  '1': [
                    {'label': 'First attachment'},
                    {'label': 'Second attachment'},
                  ],
                },
              },
            ],
          },
          asset: _asset,
        ),
      ),
    );

    expect(find.text('Reference'), findsOneWidget);
    expect(find.text('Public cover'), findsOneWidget);
    expect(find.text('First attachment'), findsOneWidget);
    expect(find.text('Second attachment'), findsOneWidget);
    expect(find.text('Legacy attachment name'), findsNothing);
  });

  testWidgets('calendar navigation never moves dated rows to Unscheduled',
      (tester) async {
    final now = DateTime.now();
    final first = DateTime(now.year, now.month + 1);
    final monday = DateTime(
      first.year,
      first.month,
      1 + (DateTime.monday - first.weekday) % 7,
    );
    final saturday = DateTime(monday.year, monday.month, monday.day + 5);
    await tester.pumpWidget(
      _host(
        PublishedCalendar(
          snapshot: {
            'first_day_of_week': 2,
            'show_weekends': false,
            'show_week_numbers': true,
            'column_types': ['text', 'media'],
            'rows': [
              {
                'date': _date(monday),
                'cells': ['Next month', ''],
                'media': {
                  '1': [
                    {'label': 'Event attachment'},
                  ],
                },
              },
              {
                'date': _date(saturday),
                'cells': ['Weekend event'],
              },
              {
                'cells': ['Date not set'],
              },
            ],
          },
          asset: _asset,
        ),
      ),
    );

    expect(
      tester.getTopLeft(find.text('Tuesday')).dx,
      lessThan(tester.getTopLeft(find.text('Monday')).dx),
    );
    expect(find.text('Saturday'), findsNothing);
    expect(find.textContaining(RegExp(r'^W\d+$')), findsNWidgets(6));
    expect(find.text('Sunday'), findsNothing);
    expect(find.text('没有事件 (1)'), findsOneWidget);
    expect(find.text('Date not set'), findsNothing);
    expect(find.text('Next month'), findsNothing);

    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    expect(find.text('Next month'), findsOneWidget);
    expect(find.text('Weekend event'), findsNothing);
    expect(find.text('没有事件 (1)'), findsOneWidget);

    await tester.tap(find.text('Next month'));
    await tester.pumpAndSettle();
    expect(find.text('Event attachment'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Previous month'));
    await tester.pumpAndSettle();
    expect(find.text('Next month'), findsNothing);

    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.text('Next month'), findsNothing);
    await tester.tap(find.text('没有事件 (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Date not set'), findsOneWidget);
    expect(find.text('Weekend event'), findsNothing);
  });
}
