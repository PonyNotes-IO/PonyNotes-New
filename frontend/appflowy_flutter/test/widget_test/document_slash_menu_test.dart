import 'package:appflowy/plugins/document/presentation/editor_plugins/slash_menu/slash_command.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/slash_menu/slash_menu_items_builder.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/toggle/toggle_block_component.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/toggle/toggle_block_shortcuts.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_asset_bundle.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('Chinese slash search inserts an editable folding list',
      (tester) async {
    final editor = EditorState.blank();
    final slash = customAppFlowySlashCommand(
      itemsBuilder: (state, node) => slashMenuItemsBuilder(
        editorState: state,
        node: node,
      ),
      supportSlashMenuNodeTypes: {ParagraphBlockKeys.type},
    );
    const chinese = Locale('zh', 'CN');
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [chinese],
        startLocale: chinese,
        path: 'assets/translations',
        assetLoader: const TestBundleAssetLoader(),
        child: Builder(
          builder: (context) => MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: [
              ...context.localizationDelegates,
              AppFlowyEditorLocalizations.delegate,
            ],
            home: Scaffold(
              body: AppFlowyEditor(
                editorState: editor,
                blockComponentBuilders: {
                  ...standardBlockComponentBuilderMap,
                  ToggleListBlockKeys.type: ToggleListBlockComponentBuilder(),
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    editor.selection = Selection.single(path: [0], startOffset: 0);
    final opening = slash.handler(editor);
    await tester.pumpAndSettle();
    expect(await opening, isTrue);

    for (final (key, character) in [
      (LogicalKeyboardKey.keyT, '折'),
      (LogicalKeyboardKey.keyZ, '叠'),
    ]) {
      await tester.sendKeyEvent(key, character: character);
      await tester.pumpAndSettle();
    }
    expect(find.text('折叠列表'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    Node? toggle() => editor.getNodeAtPath([0]);
    expect(editor.document.root.children, hasLength(1));
    expect(toggle()?.type, ToggleListBlockKeys.type);
    expect(toggle()?.delta?.toPlainText(), isEmpty);
    expect(toggle()?.attributes[ToggleListBlockKeys.collapsed], isFalse);

    await editor.insertTextAtCurrentSelection('标题');
    expect(await insertChildNodeInsideToggleList.execute(editor), isTrue);
    await editor.insertTextAtCurrentSelection('列表内容');
    await tester.pumpAndSettle();
    expect(toggle()?.delta?.toPlainText(), '标题');
    expect(editor.getNodeAtPath([0, 0])?.delta?.toPlainText(), '列表内容');

    final triangle = find.descendant(
      of: find.byType(ToggleListBlockComponentWidget),
      matching: find.byIcon(Icons.arrow_right),
    );
    await tester.tap(triangle);
    await tester.pumpAndSettle();
    expect(toggle()?.attributes[ToggleListBlockKeys.collapsed], isTrue);
    expect(find.text('列表内容', findRichText: true), findsNothing);
    await tester.tap(triangle);
    await tester.pumpAndSettle();
    expect(toggle()?.attributes[ToggleListBlockKeys.collapsed], isFalse);
    expect(find.text('列表内容', findRichText: true), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    editor.dispose();
  });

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
