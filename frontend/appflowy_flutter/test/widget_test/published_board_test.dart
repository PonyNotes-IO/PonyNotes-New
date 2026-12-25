import 'package:appflowy/plugins/database/board/presentation/widgets/board_group_title.dart';
import 'package:appflowy/plugins/database/widgets/published_board_calendar.dart';
import 'package:appflowy/workspace/application/settings/appearance/base_appearance.dart';
import 'package:appflowy/workspace/application/settings/appearance/desktop_appearance.dart';
import 'package:flowy_infra/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Map<String, dynamic> snapshot) => MaterialApp(
      theme: DesktopAppearance().getThemeData(
        AppTheme.fallback,
        Brightness.light,
        defaultFontFamily,
        builtInCodeFontFamily,
      ),
      home: Material(
        child: SingleChildScrollView(
          child: PublishedBoard(snapshot: snapshot, asset: (_) => null),
        ),
      ),
    );

void main() {
  testWidgets('same-name groups use stable IDs for rows and colors',
      (tester) async {
    await tester.pumpWidget(
      _host(const {
        'groups': ['Ready', 'Ready', 'Empty'],
        'group_ids': ['a', 'b', 'c'],
        'group_colors': {'Ready': 'Purple'},
        'group_colors_by_id': {'a': 'Blue', 'b': 'Pink'},
        'primary_index': 1,
        'column_types': ['text', 'text'],
        'rows': [
          {
            'group': 'Ready',
            'group_id': 'b',
            'cells': ['Secondary field', 'Second card'],
          },
          {
            'group': 'Old label',
            'group_id': 'a',
            'cells': ['', 'First card'],
          },
        ],
      }),
    );

    expect(find.text('Ready'), findsNWidgets(2));
    expect(find.text('Old label'), findsNothing);
    expect(find.text('0'), findsOneWidget);
    final titles = tester.widgetList<BoardGroupTitle>(
      find.byType(BoardGroupTitle),
    );
    expect(titles.map((title) => title.color?.name), ['Blue', 'Pink', null]);
    final second = tester.getTopLeft(find.text('Second card'));
    expect(tester.getTopLeft(find.text('First card')).dx, lessThan(second.dx));
    expect(
      tester.getTopLeft(find.text('Secondary field')).dy,
      greaterThan(second.dy),
    );
    await tester.tap(find.text('Second card'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('Secondary field')),
      findsOneWidget,
    );
    expect(find.byType(EditableText), findsNothing);
  });

  testWidgets('unbounded height includes the longest offscreen column',
      (tester) async {
    await tester.pumpWidget(
      _host({
        'groups': ['A', 'B', 'C', 'D', 'E'],
        'rows': [
          for (var i = 0; i < 20; i++)
            {
              'group': 'E',
              'cells': ['Card $i'],
            },
        ],
      }),
    );

    final board = tester.getRect(find.byType(PublishedBoard));
    final last = tester.getRect(find.text('Card 19'));
    expect(last.left, greaterThan(board.right));
    final viewport = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(last.bottom, greaterThan(viewport.height));
    expect(last.bottom, lessThan(board.bottom));
    await tester.dragFrom(const Offset(680, 40), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('Card 0').hitTestable(), findsOneWidget);
  });
}
