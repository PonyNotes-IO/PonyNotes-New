import 'package:appflowy/plugins/database/grid/presentation/layout/grid_cell_presentation.dart';
import 'package:appflowy/plugins/database/grid/presentation/layout/published_grid.dart';
import 'package:appflowy/plugins/database/widgets/cell_editor/extension.dart';
import 'package:appflowy/workspace/application/settings/appearance/base_appearance.dart';
import 'package:appflowy/workspace/application/settings/appearance/desktop_appearance.dart';
import 'package:flowy_infra/theme.dart';
import 'package:flowy_infra/theme_extension.dart';
import 'package:flowy_infra_ui/style_widget/icon_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _sample = <String, dynamic>{
  'fields': ['Name', 'Type', 'Done'],
  'widths': [170, 170, 170],
  'column_types': ['text', 'select', 'checkbox'],
  'rows': [
    {
      'cells': ['11', 'ee', 'Yes'],
      'typed': {
        '1': [
          {'name': 'ee', 'color': 'Purple'}
        ],
        '2': true,
      },
    },
    {
      'cells': ['22', 'ff', 'No'],
      'typed': {
        '1': [
          {'name': 'ff', 'color': 'Pink'}
        ],
        '2': false,
      },
    },
    {
      'cells': ['33', '', ''],
      'typed': {'1': [], '2': false},
    },
  ],
};

Widget _grid([Map<String, dynamic> snapshot = _sample]) => MaterialApp(
      theme: DesktopAppearance().getThemeData(
        AppTheme.fallback,
        Brightness.light,
        defaultFontFamily,
        builtInCodeFontFamily,
      ),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(24),
          child:
              SizedBox(height: 160, child: PublishedGrid(snapshot: snapshot)),
        ),
      ),
    );

void main() {
  testWidgets('published sample preserves tag colors and read-only checkboxes',
      (tester) async {
    await tester.pumpWidget(_grid());
    await tester.pumpAndSettle();

    final theme = AFThemeExtension.of(tester.element(find.text('ee')));
    for (final (name, expectedColor) in [
      ('ee', theme.tint1),
      ('ff', theme.tint2),
    ]) {
      final pill = find.ancestor(
        of: find.text(name),
        matching: find.byType(SelectOptionTag),
      );
      final backgrounds = tester.widgetList<Container>(
        find.descendant(of: pill, matching: find.byType(Container)),
      );
      expect(
        backgrounds
            .map((widget) => (widget.decoration as BoxDecoration?)?.color),
        contains(expectedColor),
      );
    }

    final checkboxes = find.byType(GridCheckboxValue);
    expect(
      tester
          .widgetList<GridCheckboxValue>(checkboxes)
          .map((box) => box.checked),
      [true, false, false],
    );
    expect(find.byType(FlowyIconButton), findsNothing);
    final icon = find.descendant(
      of: checkboxes.at(1),
      matching: find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.checked == false,
      ),
    );
    await tester.tapAt(tester.getCenter(icon));
    await tester.pump();
    expect(tester.widget<GridCheckboxValue>(checkboxes.at(1)).checked, isFalse);

    final semantics = tester.widgetList<Semantics>(
      find.descendant(of: checkboxes, matching: find.byType(Semantics)),
    );
    expect(
      semantics
          .where((node) => node.properties.readOnly == true)
          .map((node) => node.properties.checked),
      [true, false, false],
    );
  });

  testWidgets('narrow public grid can scroll to the rightmost column',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 540);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(_grid());
    await tester.pumpAndSettle();

    final done = find.text('Done');
    expect(tester.getCenter(done).dx, greaterThan(320));
    await tester.drag(find.text('11'), const Offset(-320, 0));
    await tester.pumpAndSettle();
    expect(tester.getCenter(done).dx, lessThan(320));
    expect(tester.takeException(), isNull);
  });

  testWidgets('legacy Yes and No values remain text without field types',
      (tester) async {
    await tester.pumpWidget(
      _grid(const {
        'fields': ['Label'],
        'rows': [
          {
            'cells': ['Yes']
          },
          {
            'cells': ['No']
          },
        ],
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('Yes'), findsOneWidget);
    expect(find.text('No'), findsOneWidget);
    expect(find.byType(GridCheckboxValue), findsNothing);
  });

  testWidgets('shared checkbox still invokes the desktop write callback',
      (tester) async {
    var checked = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) => GridCheckboxValue(
              checked: checked,
              compact: true,
              onPressed: () => setState(() => checked = !checked),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(FlowyIconButton));
    await tester.pump();
    expect(
      tester.widget<GridCheckboxValue>(find.byType(GridCheckboxValue)).checked,
      isTrue,
    );
  });
}
