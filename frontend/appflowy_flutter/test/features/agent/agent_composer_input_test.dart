import 'package:appflowy/features/agent/presentation/agent_composer_input.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);

  Future<void> mount(
    WidgetTester tester, {
    required Future<(String, Uint8List?)?> Function() readImage,
    required List<PlatformFile> attachments,
  }) async {
    final input = TextEditingController(text: '原来的文字');
    final focus = FocusNode();
    addTearDown(input.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      AppFlowyTheme(
        data: AppFlowyDefaultTheme().light(),
        child: MaterialApp(
          home: Scaffold(
            body: AgentComposerInput(
              controller: input,
              focusNode: focus,
              onImagePasted: attachments.add,
              readImage: readImage,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    input.selection = TextSelection(
      baseOffset: 0,
      extentOffset: input.text.length,
    );
    await tester.pump();
  }

  Future<void> pressPaste(
    WidgetTester tester,
    LogicalKeyboardKey modifier,
  ) async {
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(modifier);
    await tester.pumpAndSettle();
  }

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          return switch (call.method) {
            'Clipboard.getData' => {'text': '粘贴的文字'},
            'Clipboard.hasStrings' => {'value': false},
            _ => null,
          };
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  for (final (platform, modifier) in [
    (TargetPlatform.windows, LogicalKeyboardKey.controlLeft),
    (TargetPlatform.macOS, LogicalKeyboardKey.metaLeft),
  ]) {
    testWidgets(
      'pasting an image on ${platform.name} stages a file',
      (tester) async {
        final attachments = <PlatformFile>[];
        await mount(
          tester,
          readImage: () async => ('png', png),
          attachments: attachments,
        );

        await pressPaste(tester, modifier);

        expect(attachments.single.extension, 'png');
        expect(attachments.single.size, png.length);
        expect(attachments.single.bytes, png);
        expect(find.text('原来的文字'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'text-only paste still replaces selected text',
    (tester) async {
      final attachments = <PlatformFile>[];
      await mount(
        tester,
        readImage: () async => null,
        attachments: attachments,
      );

      await pressPaste(tester, LogicalKeyboardKey.controlLeft);

      expect(attachments, isEmpty);
      expect(find.text('粘贴的文字'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('the selection menu can paste an image without clipboard text', (
    tester,
  ) async {
    final attachments = <PlatformFile>[];
    await mount(
      tester,
      readImage: () async => ('png', png),
      attachments: attachments,
    );

    final editable = tester.state<EditableTextState>(find.byType(EditableText));
    expect(
      editable.contextMenuButtonItems.any(
        (item) => item.type == ContextMenuButtonType.paste,
      ),
      isFalse,
    );
    final toolbar =
        tester.widget<TextField>(find.byType(TextField)).contextMenuBuilder!(
              editable.context,
              editable,
            )
            as AdaptiveTextSelectionToolbar;
    toolbar.buttonItems!
        .singleWhere((item) => item.type == ContextMenuButtonType.paste)
        .onPressed!();
    await tester.pump();

    expect(attachments.single.bytes, png);
  });
}
