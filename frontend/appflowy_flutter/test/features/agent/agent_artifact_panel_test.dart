import 'dart:async';
import 'dart:io';
import 'package:appflowy/features/agent/application/agent_artifacts.dart';
import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/features/agent/presentation/agent_artifact_panel.dart';
import 'package:appflowy/features/agent/presentation/agent_artifact_library.dart';
import 'package:appflowy/features/agent/presentation/agent_artifact_plugin.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/plugins/file_library/file_library_plugin.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_file_library_button.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toastification/toastification.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_artifacts_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'artifact_test_helpers.dart';

class _ArtifactTabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc {
  final events = <TabsEvent>[];
  @override
  void add(TabsEvent event) => events.add(event);
}

void main() {
  late Directory folder;
  late List<AgentArtifact> files;
  setUpAll(loadLibraryFonts);
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('artifact-panel-');
    files = [];
    for (final entry in [
      (
        'report.md',
        '项目行动清单.md',
        '# 项目行动清单\n\n会议资料已整理为三项任务。\n\n## 产品评审\n\n周五前完成方案评审，确认需求范围。\n\n## 接口联调\n\n核对服务端返回格式。\n\n## 发布准备\n\n整理回归记录和交付说明。'
      ),
      ('data.json', '分析结果.json', '{"status":"ready","tasks":3}'),
      ('about-weknora.html', 'about-weknora.html', '<h1>WeKnora</h1>'),
    ]) {
      final file = File('${folder.path}/${entry.$1}');
      await file.writeAsString(entry.$3);
      files.add(
        AgentArtifact(
          document: 'document-${files.length}',
          message: 'answer',
          index: 0,
          name: entry.$2,
          size: files.length == 2 ? 16486 : await file.length(),
          file: file,
          createdAt: DateTime.now()
              .subtract(Duration(days: files.length == 1 ? 45 : 19)),
          documentName: ['项目会议记录', '数据整理', 'HTML自我介绍页面'][files.length],
        ),
      );
    }
  });
  tearDown(() async => folder.delete(recursive: true));

  test('artifact plugin is a separate sidebar destination, not a note layout',
      () {
    final builder = AgentArtifactPluginBuilder();
    expect(builder.pluginType, PluginType.agentArtifacts);
    expect(builder.layoutType, isNull);
    expect(AgentArtifactPluginConfig().creatable, false);
    expect(builder.build(null).id, 'agent_artifacts');
  });

  for (final variant in [
    (name: 'desktop-light', size: const Size(1454, 835), dark: false),
    (name: 'desktop-dark', size: const Size(1454, 835), dark: true),
    (name: 'phone-dark', size: const Size(390, 844), dark: true),
  ]) {
    testWidgets(
        'artifact filters, preview, deletion and account switch on ${variant.name}',
        (tester) async {
      tester.view.physicalSize = variant.size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final boundary = GlobalKey();
      var visible = [files.last];
      final deleted = <AgentArtifact>[];
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            brightness: variant.dark ? Brightness.dark : Brightness.light,
            fontFamily: 'AgentTestFont',
          ),
          home: RepaintBoundary(
            key: boundary,
            child: AppFlowyTheme(
              data: variant.dark
                  ? AppFlowyDefaultTheme().dark()
                  : AppFlowyDefaultTheme().light(),
              child: AgentArtifactLibrary(
                embedded: variant.name.startsWith('desktop'),
                load: () async => visible,
                delete: (item) async {
                  deleted.add(item);
                  visible = visible.where((entry) => entry != item).toList();
                },
              ),
            ),
          ),
        ),
      );
      await settleArtifactFiles(tester);
      expect(find.text('共 1 个文件'), findsOneWidget);
      expect(find.text('我的产物'), findsOneWidget);
      if (variant.name.startsWith('desktop')) {
        expect(find.text('HTML自我介绍页面'), findsOneWidget);
        expect(find.text('文件预览'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      Future<void> capture(String state) =>
          captureLibrary(tester, boundary, 'artifact-$state-${variant.name}');
      await capture('library');
      visible = [...files];
      await tester.tap(find.byTooltip('刷新产物'));
      await settleArtifactFiles(tester);
      expect(find.text('共 3 个文件'), findsOneWidget);
      await capture('files');
      await tester.tap(find.text('网页'));
      await settleArtifactFiles(tester);
      expect(find.text('共 1 个文件'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '自我介绍');
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(ListTile, 'about-weknora.html'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), '数据整理');
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的产物'), findsWidgets);
      await tester.ensureVisible(find.text('数据'));
      await tester.tap(find.text('数据'));
      await settleArtifactFiles(tester);
      await tester.tap(find.widgetWithText(ListTile, '分析结果.json'));
      await settleArtifactFiles(tester);
      expect(find.byType(Drawer), findsNothing);
      expect(
        find.text('{\n  "status": "ready",\n  "tasks": 3\n}'),
        findsOneWidget,
      );
      expect(find.text('下载'), findsOneWidget);
      expect(find.text('数据整理'), findsWidgets);
      final labels = [
        for (final label in ['生成', '大小', '类型', '成员'])
          tester.getTopLeft(find.text(label)),
      ];
      for (var i = 1; i < labels.length; i++) {
        expect(labels[i].dx, labels.first.dx);
        expect(labels[i].dy, greaterThan(labels[i - 1].dy));
      }
      await capture('detail');
      if (variant.name.startsWith('desktop')) {
        await tester.tap(find.byTooltip('放大预览'));
        await settleArtifactFiles(tester);
        expect(find.byTooltip('退出放大预览'), findsOneWidget);
        expect(find.text('基本信息'), findsNothing);
        expect(find.textContaining('"status": "ready"'), findsOneWidget);
        await capture('expanded');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settleArtifactFiles(tester);
        expect(find.text('基本信息'), findsOneWidget);
        expect(find.text('共 1 个文件'), findsOneWidget);
        expect(find.text('数据整理'), findsWidgets);
      }
      await tester.tap(find.byTooltip('删除本地产物'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(deleted, isEmpty);
      await tester.tap(find.byTooltip('删除本地产物'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(deleted, [files[1]]);
      expect(find.text('共 0 个文件'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'ABOUT-WEKNORA');
      await tester.pump();
      await tester.tap(find.text('网页'));
      await settleArtifactFiles(tester);
      await tester.tap(find.widgetWithText(ListTile, 'about-weknora.html'));
      await settleArtifactFiles(tester);
      expect(find.byType(ArtifactRichPreview), findsOneWidget);
      expect(find.text('WeKnora', findRichText: true), findsOneWidget);
      await AgentController.revokeAll();
      await tester.pumpAndSettle();
      expect(find.byType(ArtifactRichPreview), findsNothing);
      expect(find.text('about-weknora.html'), findsNothing);
      expect(find.text('账号已切换，请重新打开全部产物'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('local HTML and Office files render as structured previews',
      (tester) async {
    tester.view.physicalSize = const Size(800, 550);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final samples = [
      (
        extension: 'html',
        label: '项目进度',
        part: '',
        xml: '<style>.summary { font-weight: bold; color: #3565a0; }</style>'
            '<h1>项目进度</h1><p class="summary">本周已完成两项。</p>'
            '<ul><li>界面调整</li><li>文档交付</li></ul>',
      ),
      (
        extension: 'docx',
        label: '交付纪要',
        part: 'word/document.xml',
        xml: '<document><body>'
            '<p><pPr><pStyle val="Heading1"/></pPr><r><t>交付纪要</t></r></p>'
            '<p><r><t>周五提交方案，以下为本轮交付项。</t></r></p>'
            '<tbl><tr><tc><p><r><t>接口联调</t></r></p></tc>'
            '<tc><p><r><t>已完成</t></r></p></tc></tr></tbl>'
            '</body></document>',
      ),
      (
        extension: 'xlsx',
        label: '完成率',
        part: 'xl/worksheets/sheet1.xml',
        xml: '<worksheet><sheetData>'
            '<row r="1"><c r="A1" t="inlineStr"><is><t>团队</t></is></c>'
            '<c r="B1" t="inlineStr"><is><t>完成率</t></is></c></row>'
            '<row r="2"><c r="A2" t="inlineStr"><is><t>设计</t></is></c>'
            '<c r="B2"><v>96</v></c></row>'
            '<row r="3"><c r="A3" t="inlineStr"><is><t>开发</t></is></c>'
            '<c r="B3"><v>84</v></c></row>'
            '</sheetData></worksheet>',
      ),
      (
        extension: 'pptx',
        label: '下一步安排',
        part: 'ppt/slides/slide1.xml',
        xml: '<slide><p><r><t>下一步安排</t></r></p>'
            '<p><r><t>先完成验收，再安排发版。</t></r></p></slide>',
      ),
    ];
    for (final sample in samples) {
      final file = File('${folder.path}/preview.${sample.extension}');
      if (sample.part.isEmpty) {
        file.writeAsStringSync(sample.xml);
      } else {
        file.writeAsBytesSync(office({sample.part: sample.xml}));
      }
      final boundary = GlobalKey();
      final dark = sample.extension == 'xlsx';
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            brightness: dark ? Brightness.dark : Brightness.light,
            fontFamily: 'AgentTestFont',
          ),
          home: Scaffold(
            body: RepaintBoundary(
              key: boundary,
              child: Material(
                color: dark ? const Color(0xff202020) : Colors.white,
                child: AgentArtifactPreview(
                  key: ValueKey(sample.extension),
                  artifact: AgentArtifact(
                    document: 'doc',
                    message: 'answer',
                    index: 0,
                    name: '项目交付.${sample.extension}',
                    size: file.lengthSync(),
                    file: file,
                    createdAt: DateTime(2026),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await settleArtifactFiles(tester);
      expect(find.text(sample.label, findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
      await captureLibrary(tester, boundary, 'preview-${sample.extension}');
    }
  });

  testWidgets('upload progress follows the file while switching previews',
      (tester) async {
    final pending = Completer<void>();
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: AgentArtifactLibrary(
          embedded: true,
          load: () async => files,
          sync: (item) {
            calls.add(item.key);
            return pending.future;
          },
        ),
      ),
    );
    await settleArtifactFiles(tester);
    await tester.tap(find.byIcon(Icons.cloud_upload_outlined));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.byTooltip('放大预览'));
    await tester.pump();
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
    await tester.tap(find.byTooltip('退出放大预览'));
    await tester.pump();
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, files[1].name));
    await settleArtifactFiles(tester);
    expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, files[0].name));
    await tester.pump();
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
    pending.complete();
    await settleArtifactFiles(tester);
    expect(calls, [files.first.key]);
  });

  testWidgets(
      'conversation visibility groups artifacts regardless of author or upload',
      (tester) async {
    tester.view.physicalSize = const Size(1180, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final boundary = GlobalKey();
    final calls = <String>[];
    var privateSynced = false;
    var otherMemberDeleted = false;
    AgentArtifact cloud(
      AgentArtifact item, {
      required bool shared,
      bool mine = true,
    }) =>
        AgentArtifact(
          document: item.document,
          message: item.message,
          index: item.index,
          name: item.name,
          size: item.size,
          file: item.file,
          createdAt: item.createdAt,
          documentName: item.documentName,
          cloudUrl: 'https://cloud.test/a',
          mine: mine,
          shared: shared,
          member: mine ? '我' : '小东',
        );
    Widget library(bool members) => MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'AgentTestFont'),
          home: RepaintBoundary(
            key: boundary,
            child: AgentArtifactLibrary(
              key: ValueKey(members),
              embedded: true,
              members: members,
              load: () async => [
                if (!privateSynced)
                  files.first
                else
                  cloud(files.first, shared: false),
                if (!otherMemberDeleted)
                  cloud(files[1], shared: true, mine: false),
                cloud(files.last, shared: true),
              ],
              sync: (item) async {
                calls.add(item.key);
                privateSynced = true;
              },
              delete: (item) async {
                expect(item.cloudUrl, isNotNull);
                if (item.shared) {
                  expect(item.mine, isFalse);
                  otherMemberDeleted = true;
                } else {
                  privateSynced = false;
                }
              },
            ),
          ),
        );
    await tester.pumpWidget(library(false));
    await settleArtifactFiles(tester);
    expect(find.text('共 1 个文件'), findsOneWidget);
    expect(find.text(files.last.name), findsNothing);
    expect(find.text('分析结果.json'), findsNothing);
    final upload = find.byIcon(Icons.cloud_upload_outlined);
    final ink = Color.alphaBlend(tester.widget<Icon>(upload).color!, Colors.white);
    expect(
      (Colors.white.computeLuminance() + .05) / (ink.computeLuminance() + .05),
      greaterThanOrEqualTo(3),
    );
    expect(find.byTooltip('删除本地产物'), findsOneWidget);
    await captureLibrary(tester, boundary, 'artifact-local');
    await tester.tap(upload);
    await settleArtifactFiles(tester);
    expect(calls, [files.first.key]);
    expect(find.text('共 1 个文件'), findsOneWidget);
    expect(find.text('项目会议记录'), findsOneWidget);
    expect(find.byTooltip('已同步至云端'), findsOneWidget);
    expect(
        tester.widget<Icon>(find.byIcon(Icons.cloud_done_outlined).last).color,
        const Color(0xFF159448));
    await captureLibrary(tester, boundary, 'artifact-synced');
    await tester.tap(find.byTooltip('删除云端产物'));
    await tester.pumpAndSettle();
    expect(find.text('删除云端产物？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '删除'));
    await settleArtifactFiles(tester);
    expect(find.text('共 1 个文件'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);
    expect(find.byTooltip('删除本地产物'), findsOneWidget);
    await tester.pumpWidget(library(true));
    await settleArtifactFiles(tester);
    expect(find.text('共 2 个文件'), findsOneWidget);
    expect(find.text('小东'), findsOneWidget);
    expect(find.text('数据整理'), findsOneWidget);
    expect(find.text('项目行动清单.md'), findsNothing);
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
    expect(find.byTooltip('已同步至云端'), findsOneWidget);
    await captureLibrary(tester, boundary, 'artifact-members');
    expect(find.byTooltip('删除本地产物'), findsNothing);
    await tester.tap(find.byTooltip('删除云端产物'));
    await tester.pumpAndSettle();
    expect(find.text('删除云端产物？'), findsOneWidget);
    expect(find.textContaining('所有成员'), findsOneWidget);
    await captureLibrary(tester, boundary, 'artifact-members-delete');
    await tester.tap(find.widgetWithText(TextButton, '删除'));
    await settleArtifactFiles(tester);
    expect(find.text('共 1 个文件'), findsOneWidget);
    expect(find.text(files[1].name), findsNothing);
    expect(await tester.runAsync(files[1].file.exists), isTrue);
    await tester.tap(find.widgetWithText(ListTile, files.last.name));
    await settleArtifactFiles(tester);
    expect(find.text('我'), findsOneWidget);
    expect(find.text(files.last.documentName), findsOneWidget);
    expect(find.byTooltip('已同步至云端'), findsOneWidget);
    expect(calls, [files.first.key]);
  });

  testWidgets('row download saves the original bytes with the file name',
      (tester) async {
    final copy = File('${folder.path}/downloaded.html');
    final picker = LibraryPicker(copy);
    FilePicker.platform = picker;

    await tester.pumpWidget(
      ToastificationWrapper(
        child: MaterialApp(
          home: AgentArtifactLibrary(load: () async => [files.last]),
        ),
      ),
    );
    await settleArtifactFiles(tester);
    await tester.runAsync(() async {
      await tester.tap(find.text('下载'));
    });
    await settleArtifactFiles(tester);
    expect(picker.suggestedName, 'about-weknora.html');
    expect(copy.readAsBytesSync(), files.last.file.readAsBytesSync());
    expect(find.text('下载成功：about-weknora.html'), findsOneWidget);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 4)),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('row download reports cancel and failure prompts',
      (tester) async {
    await tester.pumpWidget(
      ToastificationWrapper(
        child: MaterialApp(
          home: AgentArtifactLibrary(load: () async => [files.last]),
        ),
      ),
    );
    await settleArtifactFiles(tester);
    FilePicker.platform = LibraryPicker(null);
    await tester.runAsync(() async {
      await tester.tap(find.text('下载'));
    });
    await settleArtifactFiles(tester);
    expect(find.textContaining('下载成功'), findsNothing);
    expect(find.textContaining('下载失败'), findsNothing);
    expect(find.textContaining('保存失败'), findsNothing);

    FilePicker.platform = LibraryPicker(
      File('${folder.path}/never-written.html'),
      error: const FileSystemException('denied'),
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('下载'));
    });
    await settleArtifactFiles(tester);
    expect(find.text('保存失败，请检查目标文件夹是否可写后重试'), findsOneWidget);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 4)),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('source mode returns to preview and resets when the file changes',
      (tester) async {
    Widget preview(AgentArtifact artifact) => MaterialApp(
          home: Scaffold(body: AgentArtifactPreview(artifact: artifact)),
        );
    await tester.pumpWidget(preview(files.last));
    await settleArtifactFiles(tester);
    expect(find.text('WeKnora', findRichText: true), findsOneWidget);
    await tester.tap(find.text('查看源码'));
    await settleArtifactFiles(tester);
    expect(find.text('<h1>WeKnora</h1>'), findsOneWidget);
    await tester.tap(find.text('返回预览'));
    await settleArtifactFiles(tester);
    expect(find.text('WeKnora', findRichText: true), findsOneWidget);

    await tester.tap(find.text('查看源码'));
    await settleArtifactFiles(tester);
    final next = files[1];
    await tester.pumpWidget(preview(next));
    await settleArtifactFiles(tester);
    expect(find.text('<h1>WeKnora</h1>'), findsNothing);
    expect(
      find.text('{\n  "status": "ready",\n  "tasks": 3\n}'),
      findsOneWidget,
    );
  });

  testWidgets('sidebar and Ask AI entries open the same artifact plugin',
      (tester) async {
    final tabs = _ArtifactTabs();
    getIt.registerSingleton<PluginSandbox>(PluginSandbox());
    final initial = TabsState();
    final active = StreamController<TabsState>();
    whenListen(tabs, active.stream, initialState: initial);
    final semantics = tester.ensureSemantics();
    getIt.registerSingleton<TabsBloc>(tabs);
    registerPlugin(
      builder: AgentArtifactPluginBuilder(),
      config: AgentArtifactPluginConfig(),
    );
    registerPlugin(
      builder: FileLibraryPluginBuilder(),
      config: FileLibraryPluginConfig(),
    );
    addTearDown(() async {
      await getIt.unregister<TabsBloc>();
      await getIt.unregister<PluginSandbox>();
      await tabs.close();
      await active.close();
      initial.dispose();
    });
    await tester.pumpWidget(
      BlocProvider<TabsBloc>.value(
        value: tabs,
        child: AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: const MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  SidebarArtifactsButton(),
                  AllAgentArtifactsButton(),
                  SidebarFileLibraryButton.cloud(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('成员的产物'), findsOneWidget);
    await tester.tap(find.text('产物'));
    await tester.pumpAndSettle();
    expect(find.text('我的产物'), findsNothing);
    await tester.tap(find.text('产物'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的产物'));
    await tester.tap(find.text('成员的产物'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部产物'));
    await tester.pumpAndSettle();
    expect(tabs.events.length, 3);
    for (final event in tabs.events) {
      event.maybeWhen(
        openPlugin: (plugin, _, __) =>
            expect(plugin.pluginType, PluginType.agentArtifacts),
        orElse: () => fail('Expected artifact plugin navigation'),
      );
    }
    final library = find.text('资料库');
    expect(tester.getSemantics(library), containsSemantics(isSelected: false));
    await tester.tap(library);
    await tester.pumpAndSettle();
    expect(tabs.events, hasLength(4));
    tabs.events.last.maybeWhen(
      openPlugin: (plugin, _, __) {
        expect(plugin.id, 'cloud_library');
        expect(plugin.widgetBuilder.viewName, '资料库');
        initial.currentPageManager.setPlugin(plugin, false);
      },
      orElse: () => fail('Expected the personal cloud library'),
    );
    active.add(initial.copyWith());
    await tester.pumpAndSettle();
    expect(tester.getSemantics(library), containsSemantics(isSelected: true));
    semantics.dispose();
    expect(makePlugin(pluginType: PluginType.fileLibrary).id, 'file_library');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'missing local files and unsupported formats keep a clear recovery path',
      (tester) async {
    final missing = AgentArtifact(
      document: 'document',
      message: 'answer',
      index: 0,
      name: 'missing.txt',
      size: 10,
      file: File('${folder.path}/missing.txt'),
      createdAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AgentArtifactPreview(artifact: missing)),
      ),
    );
    await settleArtifactFiles(tester);
    expect(find.text('本地文件已移走或删除，请回到来源对话重新下载'), findsOneWidget);
    final unsupported = AgentArtifact(
      document: 'document',
      message: 'answer',
      index: 1,
      name: 'output.bin',
      size: files[1].size,
      file: files[1].file,
      createdAt: DateTime(2026),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AgentArtifactPreview(
            key: const ValueKey('binary'),
            artifact: unsupported,
          ),
        ),
      ),
    );
    await settleArtifactFiles(tester);
    expect(find.text('此格式可用关联应用打开，原始文件已保存在本地'), findsOneWidget);
  });

  testWidgets('load failures retry and an empty library offers a useful state',
      (tester) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AgentArtifactLibrary(
          load: () async {
            if (attempts++ == 0) throw const FileSystemException('unavailable');
            return [];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('无法加载本地产物'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('还没有文件产物'), findsOneWidget);
  });
}
