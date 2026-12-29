import 'package:appflowy/plugins/document/presentation/editor_plugins/todo_list/todo_list_icon.dart';
import 'package:appflowy/plugins/document/presentation/published_editor.dart';
import 'package:appflowy/workspace/application/settings/appearance/base_appearance.dart';
import 'package:appflowy/workspace/application/settings/appearance/desktop_appearance.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flowy_infra/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

Map<String, dynamic> _embed(Map<String, dynamic> snapshot) => {
      'type': 'published_embed',
      'data': {'snapshot': snapshot},
    };

Map<String, dynamic> _paragraph(String text) => {
      'type': 'paragraph',
      'data': {
        'delta': [
          {'insert': text},
        ],
      },
    };

Future<EditorState> _show(
  WidgetTester tester,
  List<Map<String, dynamic>> children, {
  void Function(String, bool)? onOpenAsset,
  Widget Function(String, bool)? mediaPreview,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: DesktopAppearance().getThemeData(
        AppTheme.fallback,
        Brightness.light,
        defaultFontFamily,
        builtInCodeFontFamily,
      ),
      home: Material(
        child: PublishedEditor(
          document: {'type': 'page', 'children': children},
          onOpenAsset:
              onOpenAsset ?? (url, image) => fail('Unexpected asset: $url'),
          mediaPreview: mediaPreview,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editorState;
}

void main() {
  setUpAll(() => initializeDateFormatting('zh_CN'));

  testWidgets('nested toggles keep reader state without editing the note',
      (tester) async {
    final editor = await _show(tester, [
      {
        'type': 'toggle_list',
        'data': {
          'delta': [
            {'insert': '列表'}
          ],
          'collapsed': true
        },
        'children': [
          for (var level = 1; level <= 6; level++)
            {
              'type': 'toggle_list',
              'data': {
                'delta': [
                  {'insert': '标题$level'}
                ],
                'level': level
              },
              'children': [_paragraph('正文$level')],
            },
        ],
      },
    ]);
    final before = editor.document.toJson();
    Future<void> tap(String label) async {
      await tester.tap(find.byTooltip(label).first);
      await tester.pumpAndSettle();
    }

    final body = find.textContaining('正文1', findRichText: true);
    expect(body, findsNothing);
    await tap('展开');
    expect(body, findsWidgets);
    await tester.tap(find.byTooltip('收起').at(1));
    await tester.pumpAndSettle();
    expect(body, findsNothing);
    await tap('收起');
    await tap('展开');
    expect(body, findsNothing);
    await tap('展开');
    expect(body, findsWidgets);
    expect(editor.editable, isFalse);
    expect(editor.document.toJson(), before);
  });

  testWidgets('published databases and photo navigation share one document',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(920, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const rows = [
      {
        'cells': ['发布记录']
      },
    ];
    final editor = await _show(tester, [
      _paragraph('正文'),
      _embed({
        'layout': 'photos',
        'photos': [
          {'name': '松林'},
          {'name': '湖泊'},
        ],
      }),
      _embed({
        'layout': 1,
        'name': '任务清单',
        'fields': ['任务'],
        'rows': rows
      }),
      _embed({'layout': 2, 'rows': rows}),
      _embed({'layout': 1, 'gallery': true, 'rows': rows}),
      _embed({'layout': 3, 'rows': rows}),
    ]);
    final before = editor.document.toJson();
    expect(editor.editable, isFalse);
    expect(find.textContaining('正文', findRichText: true), findsWidgets);
    expect(find.text('任务清单'), findsOneWidget);
    expect(find.text('发布记录'), findsNWidgets(3));
    expect(find.text('没有事件 (1)'), findsOneWidget);
    expect(find.text('松林'), findsNWidgets(2));
    await tester.tapAt(tester.getCenter(find.text('湖泊')));
    await tester.pumpAndSettle();
    expect(find.text('湖泊'), findsNWidgets(2));
    expect(editor.document.toJson(), before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('table and standalone attachments open only on explicit taps',
      (tester) async {
    final opened = <(String, bool)>[];
    await _show(
      tester,
      [
        _embed({
          'layout': 'simple_table',
          'rows': [
            [
              {
                'runs': [
                  {'text': '表格内容'}
                ],
                'assets': [
                  {'name': '表格附件', 'url': '/s/a', 'kind': 'file'}
                ],
              },
            ],
          ],
        }),
        _embed({
          'layout': 'attachment',
          'asset': {'name': '文档附件', 'url': '/s/b', 'kind': 'other'},
        }),
        _embed({
          'layout': 'attachment',
          'asset': {'name': '录音.flac', 'url': '/s/c', 'kind': 'audio'},
        }),
        _embed({
          'layout': 'attachment',
          'asset': {'name': '视频.mp4', 'url': '/s/d', 'kind': 'video'},
        }),
      ],
      onOpenAsset: (url, image) => opened.add((url, image)),
      mediaPreview: (url, video) => Text('${video ? '视频' : '音频'}: $url'),
    );
    expect(find.text('表格内容'), findsOneWidget);
    expect(find.text('文件风险未知，请谨慎下载。'), findsOneWidget);
    expect(find.text('音频: /s/c'), findsOneWidget);
    expect(find.text('视频: /s/d'), findsOneWidget);
    expect(opened, isEmpty);
    await tester.tap(find.text('下载 表格附件'));
    await tester.tap(find.text('下载 文档附件'));
    await tester.tap(find.text('下载 录音.flac'));
    await tester.tap(find.text('下载 视频.mp4'));
    expect(opened,
        [('/s/a', false), ('/s/b', false), ('/s/c', false), ('/s/d', false)]);
  });

  testWidgets('selection copies text embeds without allowing edits',
      (tester) async {
    final editor = await _show(tester, [
      {
        'type': 'todo_list',
        'data': {
          'checked': true,
          'delta': [
            {'insert': '已完成'}
          ],
        },
      },
      _embed({
        'layout': 'callout',
        'icon': '!',
        'delta': [
          {'insert': '提示内容'}
        ],
      }),
      _embed({
        'layout': 'code',
        'language': 'Dart',
        'delta': [
          {'insert': 'print(1);'}
        ],
      }),
    ]);
    expect(find.textContaining('提示内容', findRichText: true), findsWidgets);
    expect(find.textContaining('print(1);', findRichText: true), findsWidgets);
    final before = editor.document.toJson();
    await tester.tapAt(tester.getCenter(find.byType(TodoListIcon)));
    await tester.pumpAndSettle();
    final updated = editor.updateSelectionWithReason(
      Selection(
          start: Position(path: [0]), end: Position(path: [2], offset: 9)),
      reason: SelectionUpdateReason.uiEvent,
    );
    await tester.pumpAndSettle();
    await updated;
    String? copied;
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(copied, '已完成\n提示内容\nprint(1);');
    expect(editor.document.toJson(), before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('empty views leave room for the next block on a phone',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _show(tester, [
      _embed({
        'layout': 1,
        'fields': ['任务'],
        'rows': []
      }),
      _embed({
        'layout': 2,
        'groups': ['未开始'],
        'rows': []
      }),
      _paragraph('下面是日历'),
      _embed({'layout': 3, 'rows': []}),
    ]);
    expect(find.text('此视图暂无记录'), findsOneWidget);
    expect(find.text('没有事件 (0)'), findsOneWidget);
    final next = find.textContaining('下面是日历', findRichText: true).first;
    expect(tester.getTopLeft(next).dy, lessThan(320));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('only approved links are interactive in rich text',
      (tester) async {
    await _show(tester, [
      {
        'type': 'paragraph',
        'data': {
          'delta': [
            {
              'insert': '公开链接',
              'attributes': {'href': 'https://example.com'}
            },
            {
              'insert': '无效链接',
              'attributes': {'href': 'javascript:alert(1)'}
            },
          ],
        },
      },
    ]);
    final links = <String>[];
    for (final richText in tester.widgetList<RichText>(find.byType(RichText))) {
      richText.text.visitChildren((span) {
        if (span is TextSpan && span.recognizer != null) links.add(span.text!);
        return true;
      });
    }
    expect(links, contains('公开链接'));
    expect(links, isNot(contains('无效链接')));
  });

  testWidgets('both page margins scroll the centered article', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 600);
    addTearDown(tester.view.reset);
    await _show(tester, [for (var i = 0; i < 80; i++) _paragraph('段落 $i。')]);
    final line = find.textContaining('段落 12。', findRichText: true).first;
    expect(tester.getTopLeft(line).dx, closeTo(248, 1));
    for (final x in [40.0, 1560.0]) {
      final before = tester.getTopLeft(line).dy;
      await tester.dragFrom(Offset(x, 300), const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(line).dy, lessThan(before));
    }
  });
  testWidgets('a long article scrolls inside the editor viewport',
      (tester) async {
    await _show(tester, [for (var i = 0; i < 80; i++) _paragraph('段落 $i。')]);
    final first = find.textContaining('段落 0。', findRichText: true);
    final last = find.textContaining('段落 79。', findRichText: true);
    expect(first, findsWidgets);
    expect(last, findsNothing);
    await tester.dragUntilVisible(
        last, find.byType(AppFlowyEditor), const Offset(0, -360));
    await tester.pumpAndSettle();
    expect(last, findsWidgets);
    expect(first, findsNothing);
    await tester.drag(find.byType(AppFlowyEditor), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(last.first).dy, closeTo(480, 12));
    await tester.binding.setSurfaceSize(const Size(800, 400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      last,
      find.byType(AppFlowyEditor),
      const Offset(0, -240),
    );
    await tester.drag(find.byType(AppFlowyEditor), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(last.first).dy, closeTo(320, 12));
  });

  testWidgets('a fitting article does not gain a scrollable footer',
      (tester) async {
    await _show(tester, [for (var i = 0; i < 15; i++) _paragraph('段落 $i。')]);
    final first = find.textContaining('段落 0。', findRichText: true).first;
    final start = tester.getTopLeft(first);
    await tester.drag(find.byType(AppFlowyEditor), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(first), start);
  });
}
