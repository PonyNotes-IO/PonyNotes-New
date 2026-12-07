import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:appflowy/plugins/import_page/import_page_widgets.dart';
import 'package:appflowy/plugins/import_page/import_sync_section.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_data_source_editor.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/workspace/application/settings/appearance/desktop_appearance.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra/theme.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EmptyTranslations extends AssetLoader {
  const _EmptyTranslations();

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async => {};
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
    final iconFont =
        FontLoader('packages/font_awesome_flutter/FontAwesomeRegular');
    iconFont.addFont(
      rootBundle.load(
        'packages/font_awesome_flutter/lib/fonts/fa-regular-400.ttf',
      ),
    );
    await iconFont.load();
    final font = File('C:/Windows/Fonts/msyh.ttc');
    if (await font.exists()) {
      await (FontLoader('ImportTestFont')
            ..addFont(font.readAsBytes().then(ByteData.sublistView)))
          .load();
    }
  });

  for (final variant in [
    (name: 'reference', size: const Size(1235, 836), dark: false, scale: 1.0),
    (name: 'desktop', size: const Size(1360, 900), dark: false, scale: 1.0),
    (name: 'tablet', size: const Size(600, 700), dark: false, scale: 1.0),
    (name: 'phone', size: const Size(390, 844), dark: false, scale: 1.0),
    (name: 'compact', size: const Size(320, 640), dark: false, scale: 1.6),
    (name: 'dark', size: const Size(1160, 702), dark: true, scale: 1.0),
  ]) {
    testWidgets('import actions and sync work on ${variant.name}',
        (tester) async {
      tester.view.physicalSize = variant.size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final capture = GlobalKey();
      final imports = <String>[];
      final operations = <String>[];
      var connected = true;
      List<Map<String, dynamic>>? visualSources;
      var failConnectivity = true;
      Completer<void>? pendingConnectivity;
      var noteStatus = <String, dynamic>{'status': 'idle'};
      Map<String, dynamic> source() => {
            'id': 'feishu',
            'type': 'feishu',
            'name': 'feishu',
            'status': 'paused',
            'note_sync': noteStatus,
            'config': {
              'resource_ids': ['test-id'],
            },
          };
      final service = KnowledgeBaseService(
        () async => ('https://knowledge.example', 'test'),
        client: MockClient((request) async {
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          final operation = payload['operation'];
          final sourceId = payload['source_id'] as String?;
          expect(request.url.path, '/api/knowledge/workspace_sync');
          expect(payload.containsKey('base_id'), isFalse);
          expect(payload['workspace_id'], 'workspace');
          operations.add('$operation:$sourceId');
          final Map<String, dynamic> data;
          switch (operation) {
            case 'list':
              data = {
                'sources': visualSources ?? [if (connected) source()],
              };
            case 'types':
              data = {
                'types': [
                  for (final kind in ['feishu', 'notion', 'yuque', 'gitlab'])
                    {
                      'type': kind,
                      'name': kind,
                      'fields': [
                        if (kind == 'feishu') ...[
                          {
                            'key': 'app_id',
                            'label': 'App ID',
                            'required': true,
                          },
                          {
                            'key': 'app_secret',
                            'label': 'App Secret',
                            'required': true,
                            'secret': true,
                          },
                        ],
                        if (kind == 'notion')
                          {
                            'key': 'api_key',
                            'label': 'Integration Token',
                            'required': true,
                            'secret': true,
                          },
                      ],
                    },
                ],
              };
            case 'test':
              expect(payload['type'], 'notion');
              if (payload['credentials']['api_key'] ==
                  'invalid-notion-test-fixture-token-not-a-real-credential') {
                return http.Response('', 400);
              }
              expect(
                payload['credentials'],
                {'api_key': 'notion-test-fixture-token-not-a-real-credential'},
              );
              data = {'connected': true};
            case 'create':
              expect(payload['type'], 'notion');
              data = {
                'source': {
                  'id': 'notion-source',
                  'name': payload['name'],
                  'type': 'notion',
                  'config': {'resource_ids': <String>[]},
                },
              };
            case 'resources':
              if (sourceId == 'feishu') {
                expect(payload['parent_id'], '');
                data = {
                  'resources': [
                    {'external_id': 'test-id', 'name': '项目笔记', 'type': 'page'},
                    {'external_id': 'other', 'name': '团队资料', 'type': 'page'},
                  ],
                };
                break;
              }
              expect(sourceId, 'notion-source');
              Map<String, dynamic> item(
                String id, {
                String? parent,
                String type = 'page',
                bool hasChildren = false,
              }) =>
                  {
                    'external_id': id,
                    'parent_id': parent,
                    'name': '小马笔记的一些账号',
                    'type': type,
                    'has_children': hasChildren,
                  };
              data = {
                'resources': switch (payload['parent_id']) {
                  '' => [
                      item('a', hasChildren: true),
                      item('a1', parent: 'a'),
                      item('a2', parent: 'a'),
                      item('b', type: 'database', hasChildren: true),
                      item('b1', parent: 'b', hasChildren: true),
                      item('c', type: 'folder', hasChildren: true),
                      item('c1', parent: 'c', hasChildren: true),
                      item('c2', parent: 'c1'),
                    ],
                  'b1' => [item('b2', parent: 'b1')],
                  _ => fail('Unexpected resource parent'),
                },
              };
            case 'validate':
              expect(sourceId, 'feishu');
              expect(payload.containsKey('credentials'), isFalse);
              await pendingConnectivity?.future;
              if (failConnectivity) {
                failConnectivity = false;
                return http.Response('', 400);
              }
              data = {};
            case 'note_sync':
              noteStatus = {'status': 'running'};
              data = noteStatus;
            case 'delete':
              connected = false;
              data = {'deleted': true};
            default:
              fail('Unexpected operation $operation');
          }
          return http.Response.bytes(
            utf8.encode(jsonEncode({'success': true, 'data': data})),
            200,
          );
        }),
      );
      addTearDown(service.close);
      final theme = DesktopAppearance().getThemeData(
        AppTheme.fallback,
        variant.dark ? Brightness.dark : Brightness.light,
        'ImportTestFont',
        'Consolas',
      );
      final previousShadows = debugDisableShadows;
      try {
        if (Platform.environment['PONYNOTES_IMPORT_SCREENSHOTS'] != null) {
          debugDisableShadows = false;
        }
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('zh', 'CN')],
            startLocale: const Locale('zh', 'CN'),
            path: 'assets/translations',
            assetLoader: const _EmptyTranslations(),
            saveLocale: false,
            child: Builder(
              builder: (context) => MaterialApp(
                debugShowCheckedModeBanner: false,
                locale: context.locale,
                localizationsDelegates: context.localizationDelegates,
                supportedLocales: context.supportedLocales,
                theme: theme.copyWith(
                  textTheme:
                      theme.textTheme.apply(fontFamily: 'ImportTestFont'),
                ),
                builder: (context, child) => RepaintBoundary(
                  key: capture,
                  child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: TextScaler.linear(variant.scale),
                    ),
                    child: child!,
                  ),
                ),
                home: Scaffold(
                  body: ImportPageContent(
                    onFileImport: imports.add,
                    onNotionImport: () => imports.add('notion'),
                    onObsidianImport: () => imports.add('obsidian'),
                    syncContent: ImportSyncSection(
                      workspaceId: 'workspace',
                      service: service,
                      workspaceSelector: const SizedBox(
                        width: 130,
                        child: Text('项目工作空间'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        String iconPath(String icon) {
          final suffix =
              variant.dark && icon.startsWith('sync_') ? '_dark' : '';
          return 'assets/images/icons/$icon$suffix.png';
        }

        Future<void> screenshot(
          String state, {
          List<String> icons = const [],
        }) async {
          final output = Platform.environment['PONYNOTES_IMPORT_SCREENSHOTS'];
          if (output == null) return;
          final imageContext = tester.element(find.byType(ImportPageContent));
          await tester.runAsync(
            () => Future.wait([
              for (final icon in icons)
                precacheImage(
                  AssetImage(iconPath(icon)),
                  imageContext,
                ),
            ]),
          );
          final previous = debugDisableShadows;
          final boundary = capture.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          try {
            debugDisableShadows = false;
            boundary.markNeedsPaint();
            await tester.pump();
            await tester.runAsync(() async {
              final image = await boundary.toImage();
              final bytes =
                  await image.toByteData(format: ui.ImageByteFormat.png);
              await Directory(output).create(recursive: true);
              await File('$output/import-${variant.name}-$state.png')
                  .writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          } finally {
            debugDisableShadows = previous;
          }
        }

        final desktop = variant.size.width >= 1102;
        final appCards = find.byType(ImportServiceCard);
        final notion = appCards.at(0);
        final obsidian = appCards.at(1);
        if (desktop) {
          expect(tester.getSize(notion), const Size(510, 100));
          expect(tester.getSize(obsidian), const Size(510, 100));
          expect(tester.getTopLeft(notion).dy, tester.getTopLeft(obsidian).dy);
        } else {
          expect(
            tester.getTopLeft(obsidian).dy,
            tester.getBottomLeft(notion).dy + 12,
          );
          expect(tester.getSize(notion).width, lessThanOrEqualTo(510));
        }
        await screenshot('files', icons: ['import_notion', 'obsidian']);
        if (variant.name == 'reference') {
          final csv =
              tester.getTopLeft(find.byKey(const ValueKey('import-file-csv')));
          final html =
              tester.getTopLeft(find.byKey(const ValueKey('import-file-html')));
          expect(csv.dy, html.dy);
          // Keyboard users can reach and activate a file card.
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(imports, ['csv']);
          imports.clear();
        }

        for (final type in ['csv', 'pdf', 'markdown', 'html']) {
          final card = find.byKey(ValueKey('import-file-$type'));
          await tester.ensureVisible(card);
          await tester.tap(card);
          await tester.pumpAndSettle();
        }
        for (final service in ['Notion', 'Obsidian']) {
          await tester.ensureVisible(find.text(service));
          await tester.tap(find.text(service));
          await tester.pumpAndSettle();
        }
        expect(
          imports,
          ['csv', 'pdf', 'markdown', 'html', 'notion', 'obsidian'],
        );
        await tester.ensureVisible(find.widgetWithText(TextButton, '同步'));
        await tester.tap(find.widgetWithText(TextButton, '同步'));
        await tester.pumpAndSettle();
        expect(find.text('同步到'), findsOneWidget);
        expect(find.text('项目工作空间'), findsOneWidget);
        expect(find.text('CSV'), findsNothing);
        expect(find.text('连接外部应用'), findsOneWidget);
        expect(find.text('已连接'), findsOneWidget);
        expect(find.text('手动同步 · 未同步', findRichText: true), findsOneWidget);
        await tester.pumpAndSettle();
        final feishu = find.byKey(const ValueKey('sync-feishu'));
        final syncNotion = find.byKey(const ValueKey('sync-notion'));
        if (desktop) {
          for (final provider in ['feishu', 'notion', 'yuque', 'gitlab']) {
            expect(
              tester.getSize(find.byKey(ValueKey('sync-$provider'))),
              const Size(510, 136),
            );
          }
          expect(
            tester.getTopLeft(feishu).dy,
            tester.getTopLeft(syncNotion).dy,
          );
          final ink = tester.widget<InkWell>(
            find.descendant(of: syncNotion, matching: find.byType(InkWell)),
          );
          final colors = Theme.of(tester.element(syncNotion)).colorScheme;
          expect(ink.hoverColor, colors.onSurface.withValues(alpha: 0.05));
          expect(ink.focusColor, colors.onSurface.withValues(alpha: 0.15));
        } else {
          expect(
            tester.getTopLeft(syncNotion).dy,
            tester.getBottomLeft(feishu).dy + 12,
          );
        }
        await screenshot(
          'sync',
          icons: ['sync_feishu', 'sync_notion', 'sync_yuque', 'sync_gitlab'],
        );
        void expectLogo(String provider, {Finder? inCard}) {
          expect(
            find.descendant(
              of: inCard ?? find.byType(Dialog),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Image &&
                    w.image == AssetImage(iconPath('sync_$provider')),
              ),
            ),
            findsOneWidget,
          );
        }

        const providers = ['feishu', 'notion', 'yuque', 'gitlab'];
        for (final provider in providers) {
          expectLogo(provider, inCard: find.byKey(ValueKey('sync-$provider')));
        }

        Future<void> checkNotionCredentials() async {
          final field = find.byKey(const ValueKey('source-api_key'));
          final input =
              find.descendant(of: field, matching: find.byType(TextField));
          expect(tester.widget<TextField>(input).obscureText, isTrue);
          expect(
            find.byKey(const ValueKey('source-name')).hitTestable(),
            findsOneWidget,
          );
          expect(find.text('请输入数据源名称'), findsOneWidget);
          await screenshot('notion-credentials', icons: ['sync_notion']);
          await tester.ensureVisible(field);
          await tester.enterText(field, 'dummy-token');
          await tester.tap(find.byTooltip('显示凭证'));
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(input).obscureText, isFalse);
          await tester.tap(find.byTooltip('隐藏凭证'));
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(input).obscureText, isTrue);
          await tester.tap(find.widgetWithText(OutlinedButton, '下一步'));
          await tester.pumpAndSettle();
          expect(operations, isNot(contains('create:null')));
          expect(find.text('请填写此项'), findsOneWidget);

          final name = find.byKey(const ValueKey('source-name'));
          if (variant.name != 'compact') {
            final nameField =
                find.descendant(of: name, matching: find.byType(TextField));
            final decoration = tester.widget<TextField>(nameField).decoration!;
            final hover = decoration.hoverColor!;
            expect(hover.r, hover.g);
            expect(hover.g, hover.b);
            expect(hover.a, lessThan(0.1));
            expect(decoration.errorBorder, isA<OutlineInputBorder>());
            final mouse =
                await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
            await mouse.addPointer(location: tester.getCenter(name));
            await tester.pumpAndSettle();
            await screenshot('notion-invalid-hover', icons: ['sync_notion']);
            await mouse.removePointer();
          }

          final dialog = find.byType(Dialog);
          final test = find.widgetWithText(OutlinedButton, '测试连接');
          final connectedBadge =
              find.descendant(of: dialog, matching: find.text('已连接'));
          final checkmark = find.descendant(
            of: test,
            matching: find.byIcon(Icons.check_circle),
          );
          expect(connectedBadge, findsNothing);
          await tester.ensureVisible(name);
          await tester.enterText(name, '谷谷谷谷谷谷谷');
          await tester.ensureVisible(field);
          await tester.enterText(
            field,
            'notion-test-fixture-token-not-a-real-credential',
          );
          await tester.tap(test);
          await tester.pumpAndSettle();
          expect(connectedBadge, findsOneWidget);
          expect(checkmark, findsOneWidget);
          await screenshot('notion-tested', icons: ['sync_notion']);
          await tester.ensureVisible(field);
          await tester.enterText(field, 'changed-token');
          await tester.pumpAndSettle();
          expect(connectedBadge, findsNothing);
          expect(checkmark, findsNothing);
          final failedBadge =
              find.descendant(of: dialog, matching: find.text('连接失败'));
          expect(failedBadge, findsNothing);
          await tester.enterText(
            field,
            'invalid-notion-test-fixture-token-not-a-real-credential',
          );
          await tester.tap(test);
          await tester.pumpAndSettle();
          expect(failedBadge, findsOneWidget);
          expect(
            find.descendant(
              of: test,
              matching: find.byIcon(Icons.error_outline),
            ),
            findsOneWidget,
          );
          expect(connectedBadge, findsNothing);
          expect(find.text('请检查数据源凭据和同步范围。'), findsOneWidget);
          await screenshot('notion-test-failed', icons: ['sync_notion']);

          await tester.enterText(
            field,
            'notion-test-fixture-token-not-a-real-credential',
          );
          await tester.tap(find.widgetWithText(OutlinedButton, '下一步'));
          await tester.pumpAndSettle();
          expect(operations, contains('resources:notion-source'));
          final tree = find.byKey(const ValueKey('workspace-scope-tree'));
          expect(tree, findsOneWidget);

          Future<void> clickScope(String id) async {
            final item = find.byKey(ValueKey('scope-$id'));
            await tester.scrollUntilVisible(
              item,
              40,
              scrollable: find.descendant(
                of: tree,
                matching: find.byType(Scrollable),
              ),
            );
            await tester.ensureVisible(item);
            await tester.pumpAndSettle();
            await tester.tap(item.hitTestable());
            await tester.pumpAndSettle();
          }

          await tester.tap(find.text('收起子项'));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('scope-a1')), findsNothing);
          await tester.tap(find.text('展开子项'));
          await tester.pumpAndSettle();
          expect(
            operations.where((op) => op == 'resources:notion-source'),
            hasLength(2),
          );
          await tester.tap(find.text('全选'));
          await tester.pumpAndSettle();
          expect(find.text('已选7项'), findsOneWidget);
          await tester.tap(find.text('取消全选'));
          await tester.pumpAndSettle();
          expect(find.text('已选0项'), findsOneWidget);
          for (final id in ['a', 'a1', 'b1']) {
            await clickScope(id);
          }
          if (variant.name != 'compact') {
            final database = find.byKey(const ValueKey('scope-b'));
            expect(tester.widget<Checkbox>(database).value, isNull);
            expect(tester.widget<Checkbox>(database).onChanged, isNull);
          }
          await clickScope('c1');
          expect(find.text('已选4项'), findsOneWidget);
          await screenshot('notion-scope', icons: ['sync_notion']);
          await tester.tap(find.text('下一步'));
          await tester.pumpAndSettle();
          expect(find.text('创建并立即同步'), findsOneWidget);
          await screenshot('create-sync-policy', icons: ['sync_notion']);
          final frequency = find.widgetWithText(OutlinedButton, '每 6 小时');
          await tester.ensureVisible(frequency);
          await tester.tap(frequency);
          await tester.pumpAndSettle();
          final menuItem = find.byType(MenuItemButton).first;
          expect(
            tester.getSize(menuItem).width,
            closeTo(tester.getSize(frequency).width - 16, 2),
          );
          await screenshot('create-sync-menu', icons: ['sync_notion']);
          await tester.tap(find.text('每 30 分钟'));
          await tester.pumpAndSettle();
        }

        if (variant.name == 'compact' || variant.dark) {
          await tester.ensureVisible(syncNotion);
          await tester.tap(syncNotion);
          await tester.pumpAndSettle();
          expectLogo('notion');
          await checkNotionCredentials();
          await tester.tap(find.widgetWithText(OutlinedButton, '取消'));
          await tester.pumpAndSettle();
        }
        if (variant.name == 'reference' || variant.dark) {
          final mouse =
              await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
          await mouse.addPointer(location: tester.getCenter(syncNotion));
          await tester.pumpAndSettle();
          await screenshot('sync-hover');
          await mouse.removePointer();
        }
        Finder action(String tooltip) => find.descendant(
              of: feishu,
              matching: find.byWidgetPredicate(
                (widget) => widget is IconButton && widget.tooltip == tooltip,
              ),
            );
        if (variant.name == 'reference' || variant.dark) {
          final shortcuts = ['立即同步', '编辑连接', '测试联通性'];
          for (final label in shortcuts) {
            final button = tester.widget<IconButton>(action(label));
            expect(tester.getSize(action(label)), const Size.square(26));
            expect(button.hoverColor!.a, closeTo(0.08, 0.01));
            expect(button.splashRadius, 13);
          }
          expect(action('断开连接'), findsNothing);
          final mouse =
              await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
          await mouse.addPointer();
          await mouse.moveTo(tester.getCenter(action('编辑连接')));
          await tester.pumpAndSettle();
          await screenshot('card-action-hover', icons: ['sync_feishu']);
          await mouse.removePointer();
          if (variant.name == 'reference' || variant.dark) {
            pendingConnectivity = Completer<void>();
            await tester.tap(action('测试联通性'));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 200));
            final testing = find.text('正在测试连接…');
            expect(
                find.descendant(of: feishu, matching: testing), findsOneWidget);
            expect(find.byKey(const ValueKey('sync-connection-spinner')),
                findsOneWidget);
            expect(
              tester.getTopLeft(testing).dy,
              greaterThan(tester.getBottomLeft(action('测试联通性')).dy),
            );
            expect(
                tester.widget<IconButton>(action('测试联通性')).onPressed, isNull);
            expect(find.byType(SnackBar), findsNothing);
            await screenshot('card-connection-testing', icons: ['sync_feishu']);
            pendingConnectivity!.complete();
            pendingConnectivity = null;
            await tester.pumpAndSettle();
            expect(find.text('连接失败'), findsOneWidget);
            expect(find.byType(Dialog), findsNothing);
            expect(find.byType(SnackBar), findsNothing);
            await screenshot('card-connection-failed', icons: ['sync_feishu']);
            await tester.tap(action('测试联通性'));
            await tester.pumpAndSettle();
            expect(
              operations.where((op) => op == 'validate:feishu'),
              hasLength(2),
            );
            expect(find.descendant(of: feishu, matching: find.text('已连接')),
                findsOneWidget);
            expect(find.text('连接测试成功'), findsNothing);
            expect(find.text('连接失败'), findsNothing);
            expect(find.byType(SnackBar), findsNothing);
            await screenshot('card-connection-passed', icons: ['sync_feishu']);
          }
          expect(find.text('暂未支持'), findsNothing);

          await tester.tap(action('编辑连接'));
          await tester.pumpAndSettle();
          final editor = tester.widget<KnowledgeBaseDataSourceEditor>(
            find.byType(KnowledgeBaseDataSourceEditor),
          );
          expectLogo('feishu');
          expect(editor.source?['id'], 'feishu');
          expect(editor.workspaceId, 'workspace');
          expect(editor.base, isNull);
          expect(find.text('同步计划'), findsNothing);
          final testConnection = find.widgetWithText(OutlinedButton, '测试连接');
          final close = find.widgetWithText(OutlinedButton, '返回数据源');
          Finder step(int number) =>
              find.byKey(ValueKey('workspace-step-$number'));
          expect(
            tester.getCenter(testConnection).dy,
            tester.getCenter(close).dy,
          );
          expect(
            tester.getTopLeft(testConnection).dx,
            tester.getTopLeft(step(1)).dx,
          );
          expect(find.text('feishu'), findsNothing);
          expect(find.text('更新凭据'), findsNothing);
          expect(find.text('删除连接'), findsNothing);
          expect(find.byKey(const ValueKey('source-app_secret')), findsNothing);
          await tester.tap(step(1));
          await tester.pumpAndSettle();
          expect(find.text('选择范围'), findsNWidgets(3));
          await tester.tap(find.text('加载资源'));
          await tester.pumpAndSettle();
          final selectAll = tester.widget<TextButton>(
            find.widgetWithText(TextButton, '全选'),
          );
          expect(
            selectAll.style!.foregroundColor!.resolve({}),
            variant.dark ? const Color(0xFFFF9A7A) : const Color(0xFFFF3800),
          );
          await screenshot('edit-scope-footer', icons: ['sync_feishu']);
          await tester.tap(step(4));
          await tester.pumpAndSettle();
          expect(find.text('每 6 小时'), findsOneWidget);
          expect(testConnection, findsOneWidget);
          await screenshot('sync-policy', icons: ['sync_feishu']);
          await tester.tap(find.text('每 6 小时'));
          await tester.pumpAndSettle();
          expect(find.byType(MenuItemButton), findsNWidgets(5));
          await screenshot('sync-frequency-menu', icons: ['sync_feishu']);
          await tester.tap(find.text('每 30 分钟'));
          await tester.pumpAndSettle();
          expect(find.text('每 30 分钟'), findsOneWidget);
          await tester.tap(step(2));
          await tester.pumpAndSettle();
          expect(find.text('配置凭证'), findsNWidgets(2));
          expect(
            find.byKey(const ValueKey('source-app_secret')),
            findsOneWidget,
          );
          final backToScope = find.widgetWithText(OutlinedButton, '返回范围');
          expect(
            tester.getCenter(testConnection).dy,
            tester.getCenter(backToScope).dy,
          );
          await screenshot('edit-credentials-footer', icons: ['sync_feishu']);
          await tester.tap(step(3));
          await tester.pumpAndSettle();
          expect(find.text('项目笔记'), findsOneWidget);
          expect(find.text('已选1项'), findsOneWidget);
          await tester.tap(close);
          await tester.pumpAndSettle();
        }
        if (variant.name == 'reference') {
          await tester.tap(action('立即同步'));
          await tester.pumpAndSettle();
          expect(operations, contains('note_sync:feishu'));
          expect(find.text('手动同步 · 同步中', findRichText: true), findsOneWidget);
          expect(tester.widget<IconButton>(action('立即同步')).onPressed, isNull);
          noteStatus = {
            'status': 'success',
            'saved': 2,
            'unchanged': 19,
            'view_id': 'private-page',
            'finished_at': DateTime(2026, 12, 4, 17, 15).toIso8601String(),
          };
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
          expect(
            tester.widget<IconButton>(action('立即同步')).onPressed,
            isNotNull,
          );
          expect(find.text('手动同步 · 成功', findRichText: true), findsOneWidget);
          expect(find.text('已保存 2 篇'), findsNothing);
          expect(find.text('19 篇无变化'), findsNothing);
          expect(find.text('打开同步笔记'), findsNothing);
          expect(tester.getSize(feishu), const Size(510, 136));
          expect(find.textContaining('最近同步：'), findsOneWidget);
          await screenshot('card-sync-result', icons: ['sync_feishu']);
          Future<void> chooseDisconnect() async {
            await tester.tap(feishu, buttons: kSecondaryMouseButton);
            await tester.pumpAndSettle();
            await tester.tap(find.widgetWithText(PopupMenuItem<bool>, '断开连接'));
            await tester.pumpAndSettle();
          }

          await chooseDisconnect();
          await tester.tap(find.widgetWithText(TextButton, '取消'));
          await tester.pumpAndSettle();
          expect(operations, isNot(contains('delete:feishu')));
          await chooseDisconnect();
          await tester.tap(find.widgetWithText(TextButton, '断开连接'));
          await tester.pumpAndSettle();
          expect(operations, contains('delete:feishu'));
          expect(find.text('未连接'), findsNWidgets(4));
        }
        if (variant.name == 'reference' || variant.dark) {
          for (final kind in variant.dark ? ['yuque', 'gitlab'] : providers) {
            final card = find.byKey(ValueKey('sync-$kind'));
            await tester.ensureVisible(card);
            await tester.tap(card);
            await tester.pumpAndSettle();
            final editorFinder = find.byType(KnowledgeBaseDataSourceEditor);
            expect(
              tester
                  .widget<KnowledgeBaseDataSourceEditor>(editorFinder)
                  .definition['type'],
              kind,
            );
            expect(find.text('选择目标知识库'), findsNothing);
            expectLogo(kind);
            if (kind == 'notion') {
              await checkNotionCredentials();
            } else {
              await screenshot('logo-$kind', icons: ['sync_$kind']);
            }
            await tester.tap(find.widgetWithText(OutlinedButton, '取消'));
            await tester.pumpAndSettle();
          }
        }
        await tester.ensureVisible(find.widgetWithText(TextButton, '导入'));
        await tester.tap(find.widgetWithText(TextButton, '导入'));
        await tester.pumpAndSettle();
        expect(find.text('CSV'), findsOneWidget);
        if (Platform.environment['PONYNOTES_IMPORT_SCREENSHOTS'] != null &&
            (variant.name == 'reference' || variant.dark)) {
          final today = DateTime.now();
          final finished = DateTime(today.year, today.month, today.day, 17, 15);
          visualSources = [
            for (final (kind, status) in [
              ('feishu', 'idle'),
              ('yuque', 'success'),
              ('gitlab', 'running'),
            ])
              {
                ...source(),
                'id': kind,
                'type': kind,
                'sync_interval_minutes': 360,
                'note_sync': {
                  'status': status,
                  'finished_at': finished.toIso8601String(),
                  'saved': 2,
                  'unchanged': 19,
                  'view_id': 'private-page',
                },
              },
          ];
          await tester.tap(find.widgetWithText(TextButton, '同步'));
          await tester.pumpAndSettle();
          expect(find.text('每 6 小时 · 未同步', findRichText: true), findsOneWidget);
          expect(find.text('每 6 小时 · 成功', findRichText: true), findsOneWidget);
          expect(find.text('每 6 小时 · 同步中', findRichText: true), findsOneWidget);
          expect(find.textContaining('最近同步：'), findsNWidgets(3));
          await screenshot(
            'sync-card-layout',
            icons: [for (final provider in providers) 'sync_$provider'],
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        debugDisableShadows = previousShadows;
      }
    });
  }
}
