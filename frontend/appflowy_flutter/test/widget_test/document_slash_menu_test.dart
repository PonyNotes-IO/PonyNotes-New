import 'package:appflowy/plugins/document/presentation/editor_plugins/slash_menu/slash_command.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Slash menu filters groups and selects only commands',
      (tester) async {
    final editorState = EditorState.blank();
    String? selected;
    SelectionMenuItem item(String name) => SelectionMenuItem(
          getName: () => name,
          icon: (_, __, ___) => const SizedBox.shrink(),
          keywords: const [],
          handler: (_, __, ___) => selected = name,
        );
    final slash = customAppFlowySlashCommand(
      itemsBuilder: (_, __) => {
        'Basic Blocks': [item('Text')],
        'Media Blocks': [item('Image'), item('Image link')],
      },
      supportSlashMenuNodeTypes: {ParagraphBlockKeys.type},
    );

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppFlowyEditorLocalizations.delegate],
        home: Scaffold(body: AppFlowyEditor(editorState: editorState)),
      ),
    );
    editorState.selection = Selection.single(path: [0], startOffset: 0);
    final opening = slash.handler(editorState);
    await tester.pumpAndSettle();
    expect(await opening, isTrue);
    expect(find.text('Basic Blocks'), findsOneWidget);
    expect(find.text('Media Blocks'), findsOneWidget);

    final title = tester.widget<RichText>(
      find.descendant(
        of: find.text('Basic Blocks'),
        matching: find.byType(RichText),
      ),
    );
    expect(title.text.style?.decoration, TextDecoration.none);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<SelectionMenuItemWidget>(
            find.byType(SelectionMenuItemWidget),
          )
          .singleWhere((item) => item.isSelected)
          .item
          .name,
      'Image',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.keyI, character: 'i');
    await tester.pumpAndSettle();
    expect(find.text('Basic Blocks'), findsNothing);
    expect(find.text('Media Blocks'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected, 'Image link');
    expect(find.text('Media Blocks'), findsNothing);
    expect(editorState.getNodeAtPath([0])?.delta?.toPlainText(), isEmpty);
  });
}
