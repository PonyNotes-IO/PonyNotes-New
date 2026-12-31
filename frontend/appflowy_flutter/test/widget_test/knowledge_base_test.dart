import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';

import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/base/emoji/emoji_picker.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_actions.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_add_menu.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_contents.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_cubit.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_data_source_editor.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_data_sources.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_page.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_plugin.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_web_import_dialog.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_workspace_listener.dart';
import 'package:appflowy/plugins/knowledge_graph/presentation/knowledge_graph_canvas.dart';
import 'package:appflowy/shared/icon_emoji_picker/flowy_icon_emoji_picker.dart';
import 'package:appflowy/shared/icon_emoji_picker/icon_color_picker.dart';
import 'package:appflowy/shared/icon_emoji_picker/icon_picker.dart';
import 'package:appflowy/shared/icon_emoji_picker/recent_icons.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/settings/appearance/base_appearance.dart';
import 'package:appflowy/workspace/application/settings/appearance/desktop_appearance.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_knowledge_base_button.dart';
import 'package:appflowy/workspace/presentation/widgets/edit_panel/panel_animation.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:easy_localization/src/localization.dart';
import 'package:easy_localization/src/translations.dart';
import 'package:flowy_infra/file_picker/file_picker_service.dart';
import 'package:flowy_infra/theme.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_asset_bundle.dart';

class _CapturingTabs extends MockBloc<TabsEvent, TabsState>
    implements TabsBloc {
  _CapturingTabs() {
    whenListen(this, _states.stream, initialState: TabsState());
  }

  final _states = StreamController<TabsState>.broadcast(sync: true);
  final events = <TabsEvent>[];

  @override
  void add(TabsEvent event) {
    events.add(event);
    event.maybeWhen(
      openPlugin: (plugin, _, __) =>
          _states.add(state.openPlugin(plugin: plugin)),
      orElse: () {},
    );
  }

  Future<void> dispose() async {
    state.dispose();
    await _states.close();
    await close();
  }
}

class _Workspace extends MockBloc<UserWorkspaceEvent, UserWorkspaceState>
    implements UserWorkspaceBloc {}

class _KnowledgeFolderPicker extends FilePickerService {
  _KnowledgeFolderPicker(this.folder);
  final String folder;

  @override
  Future<String?> getDirectoryPath({String? title}) async => folder;
}

class _KnowledgeFilesPicker extends FilePickerService {
  int calls = 0;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
  }) async {
    expect(type, FileType.custom);
    expect(allowedExtensions, containsAll(['txt', 'docx', 'tiff', 'ogg']));
    expect(allowedExtensions, isNot(contains('mp4')));
    if (calls >= 2) {
      final names = calls++ == 2 ? ['first.txt', 'second.txt'] : ['first.txt'];
      return FilePickerResult([
        for (final name in names)
          PlatformFile(name: name, size: 5, bytes: utf8.encode('hello')),
      ]);
    }
    return FilePickerResult(
      calls++ == 0
          ? [
              PlatformFile(name: 'empty.docx', size: 0, bytes: Uint8List(0)),
              PlatformFile(
                  name: 'valid.txt', size: 5, bytes: utf8.encode('hello')),
              PlatformFile(
                  name: 'notes.tiff', size: 5, bytes: utf8.encode('image')),
              PlatformFile(
                  name: 'video.mp4', size: 5, bytes: utf8.encode('video')),
            ]
          : [
              PlatformFile(
                  name: 'record.ogg', size: 5, bytes: utf8.encode('audio'))
            ],
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> selectCategory(WidgetTester tester, String label) async {
    await tester.tap(find.byTooltip('知识库分类'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    getIt.registerSingleton<PluginSandbox>(PluginSandbox());
    registerPlugin(builder: KnowledgeBasePluginBuilder());
  });
  tearDownAll(() => getIt.unregister<PluginSandbox>());

  final brightness = ValueVariant<Brightness>(Brightness.values.toSet());
  testWidgets(
    'knowledge base panes match the workspace page background',
    (tester) async {
      final isDark = brightness.currentValue == Brightness.dark;
      final expected = isDark ? const Color(0xFF191919) : Colors.white;
      final theme = AppFlowyDefaultTheme();
      final cubit = KnowledgeBaseCubit(
        KnowledgeBaseService(
          () async => ('https://notes.example/', 'session-token'),
          client: MockClient((request) async {
            final data = switch (request.url.pathSegments.last) {
              'bases' => {
                  'bases': [
                    {
                      'workspace_id': 'team',
                      'name': 'Team library',
                      'visibility': 'shared',
                      'ready': true,
                    },
                  ],
                },
              'documents' => {'documents': [], 'status': 'ready'},
              'sources' => {'sources': [], 'status': 'ready'},
              final action => throw StateError(action),
            };
            return http.Response(
              jsonEncode({'success': true, 'data': data}),
              200,
            );
          }),
        ),
      );
      addTearDown(cubit.close);
      await tester.pumpWidget(
        BlocProvider.value(
          value: cubit,
          child: AppFlowyTheme(
            data: isDark ? theme.dark() : theme.light(),
            child: MaterialApp(
              theme: ThemeData(brightness: brightness.currentValue),
              home: const KnowledgeBaseView(
                category: KnowledgeBaseCategory.shared,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      void expectPaneBackground(String text) {
        final pane = tester.element(find.text(text));
        expect(pane.findAncestorWidgetOfExactType<Material>()?.color, expected);
      }

      expectPaneBackground('Knowledge bases');
      expectPaneBackground('Select a knowledge base to browse its files.');
      await tester.tap(find.text('Team library'));
      await tester.pumpAndSettle();
      expectPaneBackground('No accessible files');
      expectPaneBackground('This library has no files');
    },
    variant: brightness,
  );

  testWidgets('sidebar FAQ menu works on hovered and already open libraries',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1180, 830));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final entries = <Map<String, dynamic>>[];
    final writes = <Map<String, dynamic>>[];
    final cubit = KnowledgeBaseCubit(
      KnowledgeBaseService(
        () async => ('https://notes.example', 'session-token'),
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final Map<String, dynamic> data;
          switch (request.url.pathSegments.last) {
            case 'bases':
              data = {
                'bases': [
                  for (final id in ['faq', 'readonly', 'pending'])
                    {
                      'id': id,
                      'workspace_id': 'team',
                      'name': id,
                      'type': 'faq',
                      'visibility': 'private',
                      'can_write': id != 'readonly',
                      'ready': id != 'pending',
                    },
                ],
              };
            case 'faq_read':
              expect(body['base_id'], 'faq');
              data = body['operation'] == 'get'
                  ? entries.single
                  : {'data': entries, 'total': entries.length};
            case 'faq_write':
              writes.add(body);
              data = {'id': 42, ...body['entry'] as Map<String, dynamic>};
              entries.add(data);
            default:
              throw StateError('Unexpected request: ${request.url}');
          }
          return http.Response(
            jsonEncode({'success': true, 'data': data}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      ),
    );
    addTearDown(cubit.close);
    final tabs = _CapturingTabs();
    addTearDown(tabs.dispose);
    final workspace = _Workspace();
    final team = UserWorkspacePB(workspaceId: 'team', name: 'Team');
    whenListen(
      workspace,
      const Stream<UserWorkspaceState>.empty(),
      initialState: UserWorkspaceState(
        userProfile: UserProfilePB(),
        currentWorkspace: team,
        workspaces: [team],
      ),
    );
    addTearDown(workspace.close);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<UserWorkspaceBloc>.value(value: workspace),
          BlocProvider<KnowledgeBaseCubit>.value(value: cubit),
        ],
        child: AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(
                    width: 220,
                    child: SidebarKnowledgeBaseButton(),
                  ),
                  Expanded(
                    child: BlocBuilder<TabsBloc, TabsState>(
                      builder: (_, state) {
                        final plugin = state.currentPageManager.plugin;
                        return plugin is KnowledgeBasePlugin
                            ? plugin.widgetBuilder.buildWidget(
                                context: PluginContext(),
                                shrinkWrap: false,
                              )
                            : const SizedBox.shrink();
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final sidebar = find.byType(SidebarKnowledgeBaseButton);
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(1100, 750));
    addTearDown(mouse.removePointer);
    Future<void> hover(Finder finder) async {
      await mouse.moveTo(tester.getCenter(finder));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.descendant(of: sidebar, matching: find.text('知识库')));
    await tester.pumpAndSettle();
    await hover(find.text('readonly'));
    expect(find.byTooltip('添加 FAQ'), findsNothing);
    await hover(find.text('pending'));
    await tester.tap(find.byTooltip('知识库正在准备'));
    await tester.pumpAndSettle();
    expect(find.text('新增 FAQ 条目'), findsNothing);

    final add = find.byKey(const ValueKey('knowledge-base-add-private-faq'));
    await hover(find.text('faq'));
    await tester.tap(add);
    await tester.pumpAndSettle();
    await hover(find.text('导入 FAQ'));
    expect(find.text('新增 FAQ 条目'), findsOneWidget);
    await tester.tap(find.text('导入 FAQ'));
    await tester.pumpAndSettle();
    expect(find.text('选择文件'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(tabs.events, hasLength(1));
    expect(writes, isEmpty);

    await tester.tap(find.text('faq'));
    await tester.pumpAndSettle();
    expect(find.text('暂无 FAQ 条目'), findsOneWidget);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增 FAQ 条目'));
    await tester.pumpAndSettle();
    Finder field(String hint) => find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == hint,
        );
    await tester.enterText(field('请输入标准问'), '如何导入？');
    await tester.enterText(field('请输入答案'), '选择文件');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(writes.single, containsPair('operation', 'create'));
    expect(writes.single, containsPair('workspace_id', 'team'));
    expect(writes.single, containsPair('base_id', 'faq'));
    expect(find.text('如何导入？'), findsOneWidget);
    expect(tabs.events, hasLength(2));

    await tester.tap(
      find.descendant(
        of: find.byType(KnowledgeBaseView),
        matching: find.byTooltip('添加 FAQ'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('导入 FAQ'), findsOneWidget);
    await tester.tapAt(const Offset(1050, 730));
    await tester.pumpAndSettle();
    expect(find.text('新增 FAQ 条目'), findsNothing);
  });

  testWidgets(
      'FAQ batch dialog selects entries and confirms native tag changes',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1120, 830));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final entries = [
      {
        'id': 42,
        'standard_question': 'First question',
        'answers': ['First answer'],
        'is_enabled': true
      },
      {
        'id': 43,
        'standard_question': 'Second question',
        'answers': ['Second answer'],
        'is_enabled': false
      },
    ];
    final writes = <Map<String, dynamic>>[];
    final requests = <Map<String, dynamic>>[];
    final cubit = KnowledgeBaseCubit(KnowledgeBaseService(
      () async => ('https://notes.example', 'session-token'),
      client: MockClient((request) async {
        final data = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(data);
        final Map<String, dynamic> response;
        switch (request.url.pathSegments.last) {
          case 'bases':
            response = {
              'bases': [
                {
                  'id': 'faq-library',
                  'workspace_id': 'team',
                  'name': 'FAQ library',
                  'type': 'faq',
                  'visibility': 'shared',
                  'can_write': true,
                  'ready': true,
                },
              ],
            };
          case 'faq_read':
            expect(data['base_id'], 'faq-library');
            if (data['operation'] == 'tags') {
              response = {
                'total': 1,
                'data': [
                  {'seq_id': 17, 'name': 'Support'}
                ]
              };
            } else {
              final matches =
                  data['keyword'] == 'Second' ? [entries.last] : entries;
              response = {'total': matches.length, 'data': matches};
            }
          case 'faq_write':
            writes.add(data);
            for (final entry in entries
                .where((e) => (data['ids'] as List).contains(e['id']))) {
              if (data['operation'] == 'tag') entry['tag_name'] = 'Support';
              if (data['operation'] == 'disable') entry['is_enabled'] = false;
            }
            response = {};
          default:
            throw StateError('Unexpected request: ${request.url}');
        }
        return http.Response(
            jsonEncode({'success': true, 'data': response}), 200);
      }),
    ));
    addTearDown(cubit.close);
    await tester.pumpWidget(
      BlocProvider.value(
        value: cubit,
        child: AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: const MaterialApp(
            home: Scaffold(
              body: KnowledgeBaseView(
                category: KnowledgeBaseCategory.shared,
                currentBaseId: 'faq-library',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Entry actions').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Batch actions'));
    await tester.pumpAndSettle();

    final dialog = find.byType(Dialog);
    Finder inBatch(Finder matching) =>
        find.descendant(of: dialog, matching: matching);
    expect(inBatch(find.text('1 selected')), findsOneWidget);
    await tester.tap(inBatch(find.text('First question')));
    await tester.pumpAndSettle();
    expect(inBatch(find.text('First answer')), findsOneWidget);
    await tester.tap(inBatch(find.byType(Checkbox)).last);
    await tester.pumpAndSettle();
    expect(inBatch(find.text('2 selected')), findsOneWidget);

    await tester.tap(inBatch(find.text('Set tags in bulk')));
    await tester.pumpAndSettle();
    expect(find.text('Set the tag for 2 selected entries'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm'))
            .onPressed,
        isNull);
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Support').last);
    await tester.pumpAndSettle();
    expect(writes, isEmpty);
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(writes.single, containsPair('operation', 'tag'));
    expect(writes.single, containsPair('ids', [42, 43]));
    expect(writes.single, containsPair('tag_id', 17));
    expect(inBatch(find.text('Support')), findsNWidgets(2));
    expect(inBatch(find.text('0 selected')), findsOneWidget);

    final firstSwitch = inBatch(find.byType(CupertinoSwitch)).first;
    await tester.tap(firstSwitch);
    await tester.pumpAndSettle();
    expect(writes.last, containsPair('operation', 'disable'));
    expect(writes.last, containsPair('ids', [42]));
    expect(tester.widget<CupertinoSwitch>(firstSwitch).value, isFalse);

    await tester.enterText(inBatch(find.byType(TextField)), 'Second');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(requests.last, containsPair('keyword', 'Second'));
    expect(inBatch(find.text('First question')), findsNothing);
    expect(inBatch(find.text('Second question')), findsOneWidget);
  });

  testWidgets('Wiki page opened from graph returns to the same graph',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final pages = [
      {'id': 'a', 'title': 'Alpha', 'page_type': 'concept'},
      {'id': 'b', 'title': 'Beta', 'page_type': 'concept'},
    ];
    final cubit = KnowledgeBaseCubit(
      KnowledgeBaseService(
        () async => ('https://notes.example/', 'session-token'),
        client: MockClient((request) async {
          final data = switch (request.url.pathSegments.last) {
            'wiki_graph' => {
                'nodes': pages,
                'pages': pages,
                'edges': [
                  {'source': 'a', 'target': 'b'},
                ],
              },
            'wiki' => {'pages': pages},
            'wiki_page' => {'content': 'Page body'},
            _ => {'documents': [], 'sources': [], 'tasks': []},
          };
          return http.Response(jsonEncode({'success': true, 'data': data}), 200);
        }),
      ),
    );
    addTearDown(cubit.close);
    await tester.pumpWidget(
      BlocProvider.value(
        value: cubit,
        child: AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: EasyLocalization(
            supportedLocales: const [Locale('en', 'US')],
            path: 'assets/translations',
            assetLoader: const TestBundleAssetLoader(),
            child: Builder(
              builder: (context) => MaterialApp(
                locale: context.locale,
                supportedLocales: context.supportedLocales,
                localizationsDelegates: context.localizationDelegates,
                home: Scaffold(
                  body: KnowledgeBaseContents(
                    base: KnowledgeBase.fromJson({
                      'workspace_id': 'team',
                      'name': 'Library',
                      'visibility': 'shared',
                      'ready': true,
                    }),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Graph'));
    await tester.pumpAndSettle();
    final graph = find.byType(KnowledgeGraphCanvas);
    final canvas = tester.widget<KnowledgeGraphCanvas>(graph);
    canvas.onOpen(canvas.data.nodes.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Wiki page'));
    await tester.pumpAndSettle();
    expect(graph, findsNothing);
    await tester.tap(find.text('Back to graph'));
    await tester.pumpAndSettle();
    expect(graph, findsOneWidget);
  });

  testWidgets('finished parsing refreshes the list and selected document',
      (tester) async {
    var status = 'processing';
    final documentRequests = <Object?>[];
    final cubit = KnowledgeBaseCubit(
      KnowledgeBaseService(
        () async => ('https://notes.example', 'token'),
        client: MockClient((request) async {
          final entry = {
            'id': 'license',
            'title': 'License.pdf',
            'type': 'file',
            'status': status,
          };
          final action = request.url.pathSegments.last;
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          if (action == 'gallery_image') {
            expect(payload['workspace_id'], 'team');
            expect(payload['document_id'], 'license');
            expect(payload['image_id'], 'license-chunk');
            expect(request.headers['Authorization'], 'Bearer token');
            if (payload['reference'] == 'resource://missing') {
              return http.Response('', 404);
            }
            expect(payload['reference'], 'resource://license-page');
            return http.Response.bytes(
              base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGN4HWoDAAOrAX10h8h4AAAAAElFTkSuQmCC',
              ),
              200,
              headers: {'content-type': 'image/png'},
            );
          }
          final ids = payload['document_ids'];
          if (action == 'documents') {
            documentRequests.add(ids);
            if (documentRequests.length == 2) return http.Response('{}', 503);
          }
          final data = switch (action) {
            'documents' => {
                'documents': [
                  if (ids == null)
                    {
                      'id': 'ready',
                      'title': 'Guide.pdf',
                      'type': 'file',
                      'status': 'completed',
                    },
                  entry,
                ],
              },
            'sources' => {'sources': []},
            'document' when payload['chunks_page'] == 1 => {
                'chunks': [
                  {
                    'id': 'license-chunk',
                    'index': 0,
                    'content': 'Parsed license content.\n\n'
                        '![License_page_1.jpg](resource://license-page)\n\n'
                        '![Unavailable image](resource://missing)',
                  },
                ],
                'total': 1,
              },
            'document' => {
                ...entry,
                'has_chunks': status == 'completed',
              },
            _ => throw StateError(action),
          };
          return http.Response(
            jsonEncode({'success': true, 'data': data}),
            200,
          );
        }),
      ),
    );
    addTearDown(cubit.close);
    cubit.markUploaded('team', {'license'});
    await tester.pumpWidget(
      BlocProvider.value(
        value: cubit,
        child: AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: MaterialApp(
            home: KnowledgeBaseContents(
              base: KnowledgeBase.fromJson({
                'workspace_id': 'team',
                'name': 'Team library',
                'visibility': 'shared',
                'ready': true,
              }),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final license = find.widgetWithText(ListTile, 'License.pdf');
    expect(tester.widget<ListTile>(license).tileColor, isNotNull);
    expect(find.text('Parsing'), findsOneWidget);
    await tester.tap(license);
    await tester.pumpAndSettle();
    expect(find.text('Processing'), findsOneWidget);
    expect(find.text('Parsing'), findsOneWidget);

    status = 'completed';
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(license).tileColor, isNull);
    expect(find.text('Parsing'), findsOneWidget);
    expect(find.text('Guide.pdf'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Processing'), findsNothing);
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, 'License.pdf'),
        matching: find.text('PDF'),
      ),
      findsOneWidget,
    );
    expect(find.text('Parsed'), findsOneWidget);
    expect(find.text('Guide.pdf'), findsOneWidget);
    expect(
      find.text('Parsed license content.', findRichText: true),
      findsOneWidget,
    );
    final pageImage = find.byWidgetPredicate(
      (widget) =>
          widget is Image && widget.semanticLabel == 'License_page_1.jpg',
    );
    expect(pageImage, findsOneWidget);
    await tester.runAsync(
      () => precacheImage(
        tester.widget<Image>(pageImage).image,
        tester.element(pageImage),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<RawImage>(
            find.descendant(of: pageImage, matching: find.byType(RawImage)),
          )
          .image,
      isNotNull,
    );
    expect(find.text('License_page_1.jpg'), findsNothing);
    expect(find.text('Unavailable image'), findsOneWidget);
    await tester.ensureVisible(find.text('View chunks'));
    await tester.tap(find.text('View chunks'));
    await tester.pumpAndSettle();
    expect(find.text('Chunk 1'), findsOneWidget);
    expect(pageImage, findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    expect(documentRequests, [
      null,
      ['license'],
      ['license'],
    ]);
  });

  testWidgets(
      'whole knowledge bases support categories, favorites, access and preview',
      (tester) async {
    tester.view.physicalSize = const Size(1180, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const screenshot = String.fromEnvironment('KB_SCREENSHOT');
    if (screenshot.isNotEmpty) {
      final font = FontLoader('Microsoft YaHei')
        ..addFont(
          Future.value(
            ByteData.sublistView(
              File('C:/Windows/Fonts/msyh.ttc').readAsBytesSync(),
            ),
          ),
        );
      await font.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(
          Future.value(
            ByteData.sublistView(
              File(
                'E:/fly/FlyEnv-Data/env/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
              ).readAsBytesSync(),
            ),
          ),
        );
      await icons.load();
    }
    final bases = <Map<String, dynamic>>[
      {
        'workspace_id': 'team',
        'name': '产品资料',
        'visibility': 'shared',
        'is_favorite': false,
        'can_manage': true,
        'ready': true,
      },
      {
        'workspace_id': 'personal',
        'name': '我的研究',
        'visibility': 'private',
        'is_favorite': false,
        'can_manage': true,
        'ready': false,
      },
      {
        'workspace_id': 'member',
        'name': '团队手册',
        'visibility': 'shared',
        'is_favorite': false,
        'can_manage': false,
        'ready': true,
      },
    ];
    var updates = 0;
    final service = KnowledgeBaseService(
      () async => ('https://notes.example/', 'session-token'),
      client: MockClient((request) async {
        expectSync(request.headers['Authorization'], 'Bearer session-token');
        expectSync(request.url.path, startsWith('/api/knowledge/'));
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        final action = request.url.path.split('/').last;
        final Map<String, dynamic> data;
        if (action == 'bases') {
          data = {'bases': bases};
        } else if (action == 'favorite' || action == 'visibility') {
          final base = bases.firstWhere(
            (base) => base['workspace_id'] == payload['workspace_id'],
          );
          expectSync(
            base['can_manage'] == true || action == 'favorite',
            isTrue,
          );
          final field = action == 'favorite' ? 'is_favorite' : 'visibility';
          base[field] = payload[field];
          updates++;
          data = {'updated': true};
        } else if (action == 'documents') {
          data = {
            'status': 'ready',
            'documents': [
              {'id': 'doc', 'title': '项目计划'},
            ],
          };
        } else if (action == 'document') {
          expectSync(payload['workspace_id'], 'team');
          expectSync(payload['document_id'], 'doc');
          data = {'content': '下周完成知识库联调。', 'truncated': false};
        } else if (action == 'sources') {
          data = {'sources': [], 'status': 'ready'};
        } else if (action == 'folder_imports') {
          data = {'folders': []};
        } else {
          throw StateError(action);
        }
        return http.Response(
          jsonEncode({'success': true, 'data': data}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final cubit = KnowledgeBaseCubit(service);
    unawaited(cubit.load());
    addTearDown(cubit.close);
    final tabs = _CapturingTabs();
    addTearDown(tabs.dispose);
    final workspace = _Workspace();
    final team = UserWorkspacePB(workspaceId: 'team', name: 'Team');
    whenListen(workspace, const Stream<UserWorkspaceState>.empty(),
        initialState: UserWorkspaceState(
            userProfile: UserProfilePB(),
            currentWorkspace: team,
            workspaces: [team]));
    addTearDown(workspace.close);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<UserWorkspaceBloc>.value(value: workspace),
          BlocProvider<KnowledgeBaseCubit>.value(value: cubit),
        ],
        child: AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: ThemeData(
              fontFamily: screenshot.isEmpty ? null : 'Microsoft YaHei',
              colorSchemeSeed: const Color(0xFFEF633F),
              scaffoldBackgroundColor: Colors.white,
            ),
            home: RepaintBoundary(
              key: boundary,
              child: Scaffold(
                body: Row(
                  children: [
                    Container(
                      width: 220,
                      color: const Color(0xFFF8F8F8),
                      padding: const EdgeInsets.all(10),
                      alignment: Alignment.topLeft,
                      child: const SidebarKnowledgeBaseButton(),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: const KnowledgeBaseView(
                        category: KnowledgeBaseCategory.shared,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      cubit.state.hasError,
      isFalse,
      reason: '${cubit.state.error}\n${cubit.state.stackTrace}',
    );
    final sidebar = find.byType(SidebarKnowledgeBaseButton);
    Finder inMiddlePane(String label) => find.descendant(
          of: find.byType(KnowledgeBaseView),
          matching: find.text(label),
        );
    expect(
      find.descendant(of: sidebar, matching: find.text('私有知识库')),
      findsNothing,
    );
    await tester.tap(find.descendant(of: sidebar, matching: find.text('知识库')));
    await tester.pumpAndSettle();
    expect(tabs.events, hasLength(1));
    tabs.events.single.maybeWhen(
      openPlugin: (plugin, _, __) =>
          expect(plugin.pluginType, PluginType.knowledgeBase),
      orElse: () => fail('Clicking Knowledge bases must open the middle pane'),
    );
    expect(
      find.descendant(of: sidebar, matching: find.text('私有知识库')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sidebar, matching: find.text('协作知识库')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sidebar, matching: find.text('最爱知识库')),
      findsOneWidget,
    );
    expect(find.text('产品资料'), findsOneWidget);
    expect(find.text('团队手册'), findsOneWidget);
    expect(inMiddlePane('我的研究'), findsNothing);
    expect(find.byTooltip('知识库权限'), findsOneWidget); // owner only
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byType(TabBar), findsNothing);

    await tester.tap(find.byTooltip('加入最爱').first);
    await tester.pumpAndSettle();
    await selectCategory(tester, '最爱知识库  1');
    expect(find.text('产品资料'), findsOneWidget);
    expect(find.text('团队手册'), findsNothing);

    if (screenshot.isNotEmpty) {
      await tester.runAsync(() async {
        final render = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await render.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(screenshot).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    await tester.tap(find.byTooltip('知识库权限'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设为私有（仅自己可见）'));
    await tester.pumpAndSettle();
    await selectCategory(tester, '共享知识库  1');
    expect(inMiddlePane('产品资料'), findsNothing);
    await selectCategory(tester, '私有知识库  2');
    expect(inMiddlePane('产品资料'), findsOneWidget);
    expect(inMiddlePane('我的研究'), findsOneWidget);
    expect(find.textContaining('等待同步'), findsOneWidget);
    await tester.tap(find.byTooltip('取消最爱'));
    await tester.pumpAndSettle();
    await selectCategory(tester, '最爱知识库  0');
    expect(find.textContaining('暂无最爱知识库'), findsOneWidget);
    expect(updates, 3);

    await selectCategory(tester, '私有知识库  2');
    await tester.tap(inMiddlePane('产品资料'));
    await tester.pumpAndSettle();
    final title = inMiddlePane('产品资料');
    expect(title, findsOneWidget);
    expect(find.byTooltip('知识库操作'), findsNothing);
    expect(find.byTooltip('添加资料'), findsWidgets);
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, '项目计划'));
    await tester.pumpAndSettle();
    expect(find.text('下周完成知识库联调。', findRichText: true), findsOneWidget);
    expect(
        tester.widget<ListTile>(find.widgetWithText(ListTile, '项目计划')).selected,
        isTrue);

    await tester.tap(find.descendant(of: sidebar, matching: find.text('产品资料')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('管理知识库'));
    await tester.pumpAndSettle();
    expect(find.text('设置'), findsOneWidget);
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(bases.first['is_favorite'], isTrue);
    expect(updates, 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'sidebar categories expand libraries and open the selected library',
      (tester) async {
    tester.view.physicalSize = const Size(1180, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bases = <Map<String, dynamic>>[
      {
        'id': 'personal',
        'workspace_id': 'team',
        'name': '我的研究',
        'visibility': 'private',
        'can_manage': true,
        'ready': true,
      },
      {
        'workspace_id': 'team',
        'name': '团队手册',
        'visibility': 'shared',
        'can_manage': true,
        'ready': true,
      },
    ];
    var denied = false;
    Completer<void>? pendingBases;
    final creationFailures = [404, 503];
    final creations = <Map<String, dynamic>>[];
    final changes = <(String, Map<String, dynamic>)>[];
    var rejectDeletion = true;
    final requests = <(String, String?)>[];
    final cubit = KnowledgeBaseCubit(
      KnowledgeBaseService(
        () async => ('https://notes.example', 'token'),
        client: MockClient((request) async {
          final action = request.url.path.split('/').last;
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          final id = (payload['base_id'] ?? payload['workspace_id']) as String?;
          requests.add((action, id));
          if (action == 'bases') await pendingBases?.future;
          if (denied) return http.Response('', 403);
          Map<String, dynamic>? created;
          if (action == 'create_configured') {
            creations.add(payload);
            if (creationFailures.isNotEmpty) {
              return http.Response('', creationFailures.removeAt(0));
            }
            created = {
              'id': 'created-${payload['visibility']}',
              'workspace_id': payload['workspace_id'],
              'name': payload['name'],
              'visibility': payload['visibility'],
              'can_manage': true,
              'ready': true,
            };
            bases.add(created);
          }
          if ([
            'favorite',
            'rename',
            'icon',
            'visibility',
            'duplicate',
            'delete',
          ].contains(action)) {
            changes.add((action, payload));
            final record = bases.singleWhere((base) => base['id'] == id);
            switch (action) {
              case 'favorite':
                record['is_favorite'] = payload['is_favorite'];
              case 'rename':
                record['name'] = payload['name'];
              case 'icon':
                record['icon'] = payload['icon'] == null
                    ? null
                    : {
                        'name': payload['icon'],
                        if (payload.containsKey('icon_color'))
                          'color': payload['icon_color'],
                      };
              case 'visibility':
                record['visibility'] = payload['visibility'];
              case 'duplicate':
                created = {
                  ...record,
                  'id': 'copy',
                  'visibility': 'private',
                  'name': payload['name'],
                  'is_favorite': false,
                };
                bases.add(created);
              case 'delete':
                if (rejectDeletion) {
                  rejectDeletion = false;
                  return http.Response('', 503);
                }
                bases.remove(record);
            }
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'data': switch (action) {
                'bases' => {'bases': bases},
                'create_configured' || 'duplicate' => {'base': created},
                'base_settings' => {
                    'values': bases.singleWhere((base) => base['id'] == id),
                    'locked': false,
                  },
                'favorite' ||
                'rename' ||
                'icon' ||
                'visibility' ||
                'delete' =>
                  {'updated': true},
                'documents' => {
                    'status': 'ready',
                    'documents': [
                      {'id': id, 'title': '$id 的文件'},
                    ],
                  },
                'sources' => {'status': 'ready', 'sources': []},
                'folder_imports' => {'folders': []},
                'wiki' => {'status': 'ready', 'pages': []},
                'data_source' || 'base_sync' => payload['operation'] == 'types'
                    ? {
                        'types': [
                          for (final (type, name) in const [
                            ('feishu', 'Feishu'),
                            ('lark', 'Lark'),
                            ('feishu_drive', 'Feishu Drive'),
                            ('lark_drive', 'Lark Drive'),
                            ('notion', 'Notion'),
                            ('confluence', 'Confluence'),
                            ('yuque', 'Yuque'),
                            ('dingtalk', 'DingTalk'),
                            ('ima', 'Tencent IMA'),
                            ('rss', 'RSS / Atom'),
                            ('gitlab', 'GitLab'),
                            ('seafile', 'Seafile'),
                          ])
                            {
                              'type': type,
                              'name': name,
                              'description': name,
                              'fields': [
                                {
                                  'key': 'api_key',
                                  'label': 'API Token',
                                  'required': true,
                                  'secret': true,
                                },
                              ],
                            },
                        ],
                      }
                    : {'sources': []},
                _ => throw StateError(action),
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      ),
    );
    addTearDown(cubit.close);
    final tabs = _CapturingTabs();
    addTearDown(tabs.dispose);
    final workspace = _Workspace();
    final workspaceUpdates = StreamController<UserWorkspaceState>();
    addTearDown(workspaceUpdates.close);
    final team = UserWorkspacePB(workspaceId: 'team', name: 'Team');
    final personal = UserWorkspacePB(workspaceId: 'personal', name: 'Personal');
    whenListen(
      workspace,
      workspaceUpdates.stream,
      initialState: UserWorkspaceState(
        userProfile: UserProfilePB(),
        currentWorkspace: team,
        workspaces: [team, personal],
      ),
    );
    addTearDown(workspace.close);
    final selected = ValueNotifier<Plugin?>(null);
    addTearDown(selected.dispose);
    final sidebarVisible = ValueNotifier(true);
    addTearDown(sidebarVisible.dispose);
    final boundary = GlobalKey();
    const screenshot = String.fromEnvironment('KB_TREE_SCREENSHOT');
    const menuScreenshot = String.fromEnvironment('KB_MENU_SCREENSHOT');
    final menuBoundary = GlobalKey();
    const dataSourceScreenshot =
        String.fromEnvironment('KB_DATA_SOURCES_SCREENSHOT');
    final screenshotRequested = screenshot.isNotEmpty ||
        dataSourceScreenshot.isNotEmpty ||
        menuScreenshot.isNotEmpty;
    if (screenshotRequested) {
      for (final (name, path) in [
        ('Microsoft YaHei', 'C:/Windows/Fonts/msyh.ttc'),
        (
          'MaterialIcons',
          'E:/fly/FlyEnv-Data/env/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'
        ),
        (
          'packages/font_awesome_flutter/FontAwesomeBrands',
          'C:/Users/hudii/AppData/Local/Pub/Cache/hosted/pub.dev/font_awesome_flutter-10.9.1/lib/fonts/fa-brands-400.ttf'
        ),
      ]) {
        final font = FontLoader(name)
          ..addFont(
            Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
          );
        await font.load();
      }
    }
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<UserWorkspaceBloc>.value(value: workspace),
          BlocProvider<KnowledgeBaseCubit>.value(value: cubit),
        ],
        child: AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: menuScreenshot.isEmpty
                ? null
                : (_, child) =>
                    RepaintBoundary(key: menuBoundary, child: child),
            theme: ThemeData(
              fontFamily: screenshotRequested ? 'Microsoft YaHei' : null,
              scaffoldBackgroundColor: Colors.white,
              extensions: DesktopAppearance()
                  .getThemeData(
                    AppTheme.fallback,
                    Brightness.light,
                    defaultFontFamily,
                    builtInCodeFontFamily,
                  )
                  .extensions
                  .values,
            ),
            home: RepaintBoundary(
              key: boundary,
              child: Scaffold(
                body: Row(
                  children: [
                    Container(
                      width: 220,
                      color: const Color(0xFFF8F8F8),
                      padding: const EdgeInsets.all(10),
                      alignment: Alignment.topLeft,
                      child: KnowledgeBaseWorkspaceListener(
                        child: ValueListenableBuilder<bool>(
                          valueListenable: sidebarVisible,
                          builder: (_, visible, child) => AnimatedPanel(
                            maintainState: true,
                            isClosed: !visible,
                            closedX: -220,
                            child: child,
                          ),
                          child: const WorkspaceAccess(
                            roles: (
                              knowledge: FeatureRole.admin,
                              agent: FeatureRole.none,
                              owner: false,
                            ),
                            child: SidebarKnowledgeBaseButton(),
                          ),
                        ),
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: ValueListenableBuilder<Plugin?>(
                        valueListenable: selected,
                        builder: (_, plugin, __) =>
                            plugin?.widgetBuilder.buildWidget(
                              context: PluginContext(),
                              shrinkWrap: false,
                            ) ??
                            const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final sidebar = find.byType(SidebarKnowledgeBaseButton);
    Finder named(String label) => find
        .byWidgetPredicate((widget) => widget is Text && widget.data == label);
    Finder entry(String label) =>
        find.descendant(of: sidebar, matching: named(label));
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(1000, 700));
    addTearDown(mouse.removePointer);
    Future<void> hover(String label) async {
      await mouse.moveTo(tester.getCenter(entry(label)));
      await tester.pumpAndSettle();
    }

    expect(requests, isEmpty);
    await tester.tap(entry('知识库'));
    await tester.pumpAndSettle();
    expect(cubit.state.hasError, isFalse, reason: '${cubit.state.error}');
    expect(entry('我的研究'), findsOneWidget);
    expect(entry('团队手册'), findsNothing);
    expect(find.byTooltip('创建私有知识库'), findsNothing);
    expect(find.byTooltip('创建协作知识库'), findsNothing);
    await hover('私有知识库');
    expect(find.byTooltip('创建私有知识库'), findsOneWidget);
    expect(tabs.events, hasLength(1));
    await mouse.moveTo(tester.getCenter(find.byTooltip('创建私有知识库')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('创建私有知识库'), findsOneWidget);
    await hover('我的研究');
    expect(find.byTooltip('创建私有知识库'), findsNothing);
    final privateAdd =
        find.byKey(const ValueKey('knowledge-base-add-private-personal'));
    final sharedAdd =
        find.byKey(const ValueKey('knowledge-base-add-shared-team'));
    expect(privateAdd, findsOneWidget);
    await mouse.moveTo(tester.getCenter(privateAdd));
    await tester.pumpAndSettle();
    expect(privateAdd, findsOneWidget);
    expect(tester.getSize(privateAdd), const Size(28, 28));
    await tester.tap(privateAdd);
    await tester.pumpAndSettle();
    await mouse.moveTo(tester.getCenter(find.text('上传文件')));
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsNWidgets(6));
    for (final label in [
      '选择笔记',
      '上传文件',
      '上传文件夹',
      '导入网页',
      '在线编辑',
      '链接数据源',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    for (final label in ['选择笔记', '上传文件', '上传文件夹', '在线编辑']) {
      expect(
        tester
            .widget<PopupMenuItem<String>>(
              find.ancestor(
                of: find.text(label),
                matching: find.byType(PopupMenuItem<String>),
              ),
            )
            .enabled,
        isTrue,
      );
    }
    expect(find.byType(AlertDialog), findsNothing);
    expect(tabs.events, hasLength(1));
    expect(creations, isEmpty);
    await tester.tap(find.text('导入网页'));
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeBaseWebImportDialog), findsOneWidget);
    expect(find.text('URL 地址'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsNothing);
    await hover('协作知识库');
    expect(privateAdd, findsNothing);
    expect(find.byTooltip('创建协作知识库'), findsOneWidget);
    expect(find.byTooltip('创建私有知识库'), findsNothing);
    expect(tabs.events, hasLength(1));
    expect(entry('团队手册'), findsNothing);
    await tester.tap(entry('协作知识库'));
    await tester.pumpAndSettle();
    expect(entry('我的研究'), findsOneWidget);
    expect(entry('团队手册'), findsOneWidget);
    expect(find.byTooltip('创建协作知识库'), findsOneWidget);
    expect(find.byTooltip('创建私有知识库'), findsNothing);
    expect(
      tester
          .getSize(find.byKey(const ValueKey('knowledge-base-create-shared')))
          .height,
      lessThanOrEqualTo(32),
    );
    expect(sharedAdd, findsNothing);
    await hover('团队手册');
    expect(sharedAdd, findsOneWidget);
    expect(privateAdd, findsNothing);
    expect(find.byTooltip('创建协作知识库'), findsNothing);
    await mouse.moveTo(const Offset(1000, 700));
    await tester.pumpAndSettle();
    expect(sharedAdd, findsNothing);
    expect(find.byTooltip('创建协作知识库'), findsNothing);

    Future<void> open(String name, String id) async {
      await tester.tap(entry(name));
      await tester.pumpAndSettle();
      final plugin = tabs.events.last.maybeWhen<Plugin>(
        openPlugin: (plugin, _, __) => plugin,
        orElse: () => throw StateError('Expected a knowledge base plugin'),
      );
      expect(plugin.id, 'knowledge_base:$id');
      expect(plugin.widgetBuilder.viewName, name);
      selected.value = plugin;
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, '$id 的文件'), findsOneWidget);
    }

    await open('我的研究', 'personal');
    expect(privateAdd, findsOneWidget);
    if (screenshot.isNotEmpty) {
      await tester.runAsync(() async {
        final render = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await render.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(screenshot).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
    await open('团队手册', 'team');
    expect(find.text('personal 的文件'), findsNothing);
    expect(sharedAdd, findsOneWidget);
    expect(requests.where((request) => request.$1 == 'bases'), hasLength(1));
    final middle = find.byKey(const ValueKey('knowledge-base-middle-pane'));
    final middleBounds = tester.getRect(middle);
    final libraryContents = tester.element(middle);
    final previousContent =
        find.byKey(const ValueKey('knowledge-base-file-cards-team'));
    expect(previousContent, findsOneWidget);
    await hover('团队手册');
    await tester.tap(sharedAdd);
    await tester.pumpAndSettle();
    await tester.tap(find.text('链接数据源'));
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<String>), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    final sources = find.byType(KnowledgeBaseDataSources);
    expect(sources, findsOneWidget);
    expect(cubit.dataSourceBaseId.value, 'team');
    expect(tester.element(middle), same(libraryContents));
    expect(tester.getRect(middle), middleBounds);
    expect(tester.getRect(sources).left, greaterThan(middleBounds.right));
    expect(previousContent, findsNothing);
    expect(find.text('数据源管理'), findsOneWidget);
    expect(find.text('连接外部应用'), findsOneWidget);
    final notion = find.byKey(const ValueKey('sync-notion'));
    await tester.tap(notion);
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeBaseDataSourceEditor), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: find.byKey(const ValueKey('source-api_key')),
              matching: find.byType(TextField),
            ),
          )
          .obscureText,
      isTrue,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    if (dataSourceScreenshot.isNotEmpty) {
      await tester.runAsync(() async {
        final render = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await render.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(dataSourceScreenshot)
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
    // A narrower right pane keeps all types reachable without overflowing.
    tester.view.physicalSize = const Size(900, 740);
    await tester.pumpAndSettle();
    final other = find.byTooltip('添加其他连接');
    await Scrollable.ensureVisible(tester.element(other), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(other);
    await tester.pumpAndSettle();
    expect(find.text('Seafile'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.widgetWithText(OutlinedButton, '关闭'));
    await tester.pumpAndSettle();
    expect(sources, findsNothing);
    expect(previousContent, findsOneWidget);
    tester.view.physicalSize = const Size(1180, 740);
    await tester.pumpAndSettle();
    await hover('团队手册');
    await tester.tap(sharedAdd);
    await tester.pumpAndSettle();
    await tester.tap(find.text('链接数据源'));
    await tester.pumpAndSettle();
    expect(sources, findsOneWidget);
    await tester.tap(find.byTooltip('关闭数据源设置'));
    await tester.pumpAndSettle();
    expect(previousContent, findsOneWidget);
    await mouse.moveTo(const Offset(1100, 700));
    await tester.pumpAndSettle();
    await tester.tap(entry('私有知识库'));
    await tester.pumpAndSettle();
    expect(entry('我的研究'), findsNothing);
    expect(entry('团队手册'), findsOneWidget);
    await tester.tap(entry('私有知识库'));
    await tester.pumpAndSettle();
    expect(entry('我的研究'), findsOneWidget);

    // Neither opening the section again nor hiding the whole sidebar reloads it.
    await tester.tap(entry('知识库'));
    await tester.pumpAndSettle();
    expect(entry('团队手册'), findsNothing);
    await tester.tap(entry('知识库'));
    await tester.pumpAndSettle();
    expect(entry('团队手册'), findsOneWidget);
    sidebarVisible.value = false;
    await tester.pumpAndSettle();
    expect(entry('团队手册'), findsNothing);
    sidebarVisible.value = true;
    await tester.pumpAndSettle();
    expect(entry('团队手册'), findsOneWidget);

    final refreshedTeam = UserWorkspacePB(
      workspaceId: team.workspaceId,
      name: team.name,
      icon: 'updated-icon',
    );
    workspaceUpdates.add(
      workspace.state.copyWith(
        currentWorkspace: refreshedTeam,
        workspaces: [personal, refreshedTeam],
      ),
    );
    await tester.pumpAndSettle();
    expect(requests.where((request) => request.$1 == 'bases'), hasLength(1));

    // A permission change reloads the list without replacing its visible rows.
    final sharedRow = tester.element(entry('团队手册'));
    final completedRefresh = pendingBases = Completer<void>();
    bases.first['visibility'] = 'shared';
    workspaceUpdates
        .add(workspace.state.copyWith(currentUserRole: AFRolePB.Guest));
    await tester.pump();
    expect(requests.where((request) => request.$1 == 'bases'), hasLength(2));
    expect(entry('我的研究'), findsOneWidget);
    expect(tester.element(entry('团队手册')), same(sharedRow));
    expect(
      find.descendant(
        of: sidebar,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
    completedRefresh.complete();
    await tester.pumpAndSettle();
    expect(entry('暂无知识库'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('knowledge-base-private-personal')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('knowledge-base-shared-personal')),
      findsOneWidget,
    );
    expect(tester.element(entry('团队手册')), same(sharedRow));
    denied = true;
    await cubit.load();
    await tester.pumpAndSettle();
    expect(entry('我的研究'), findsNothing);
    expect(entry('团队手册'), findsNothing);
    expect(find.text('team 的文件'), findsNothing);
    denied = false;
    bases.removeLast();
    await tester.tap(entry('重试').first);
    await tester.pumpAndSettle();
    expect(entry('我的研究'), findsOneWidget);
    expect(entry('团队手册'), findsNothing);
    expect(find.text('personal 的文件'), findsNothing);
    expect(requests.where((request) => request.$1 == 'bases'), hasLength(4));

    final otherLibrary = {
      'id': 'other-library',
      'workspace_id': personal.workspaceId,
      'name': '另一个工作区的库',
      'visibility': 'shared',
      'ready': true,
    };
    bases.add(otherLibrary);
    await cubit.load();
    await tester.pumpAndSettle();
    expect(entry('另一个工作区的库'), findsNothing);
    await open('我的研究', 'personal');
    workspaceUpdates.add(workspace.state.copyWith(currentWorkspace: personal));
    await tester.pumpAndSettle();
    expect(entry('我的研究'), findsNothing);
    expect(find.text('personal 的文件'), findsNothing);
    expect(entry('另一个工作区的库'), findsOneWidget);
    await open('另一个工作区的库', 'other-library');
    workspaceUpdates.add(workspace.state.copyWith(currentWorkspace: team));
    await tester.pumpAndSettle();
    expect(entry('另一个工作区的库'), findsNothing);
    expect(find.text('other-library 的文件'), findsNothing);
    expect(entry('我的研究'), findsOneWidget);
    bases.remove(otherLibrary);

    await tester.tap(entry('私有知识库'));
    await tester.pumpAndSettle();
    await hover('私有知识库');
    await tester.tap(find.byTooltip('创建私有知识库'));
    await tester.pumpAndSettle();
    final createDialog = find.byType(Dialog);
    final name = find.byKey(const ValueKey('knowledge-base-create-name'));
    final createButton = find.widgetWithText(FilledButton, '创建知识库');
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.enterText(name, '   ');
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(creations, isEmpty);
    await hover('私有知识库');
    await tester.tap(find.byTooltip('创建私有知识库'));
    await tester.pumpAndSettle();
    await tester.enterText(name, '  私有项目  ');
    await tester.pumpAndSettle();
    await tester.tap(createButton);
    await tester.pumpAndSettle();
    expect(createDialog, findsOneWidget);
    expect(find.text('当前知识库服务尚不支持创建，请联系管理员更新。'), findsOneWidget);
    expect(find.text('知识库暂时无法连接，请稍后重试。'), findsNothing);
    expect(tester.widget<TextField>(name).controller!.text, '  私有项目  ');
    await tester.tap(createButton);
    await tester.pumpAndSettle();
    expect(createDialog, findsOneWidget);
    expect(find.text('知识库暂时无法连接，请稍后重试。'), findsOneWidget);
    expect(tester.widget<TextField>(name).controller!.text, '  私有项目  ');
    await tester.tap(createButton);
    await tester.pumpAndSettle();
    expect(createDialog, findsNothing);
    expect(creations, hasLength(3));
    expect(creations[0]['request_id'], creations[1]['request_id']);
    expect(creations[1]['request_id'], creations[2]['request_id']);
    expect(creations.last['name'], '私有项目');
    expect(creations.last['visibility'], 'private');
    expect(creations.last['workspace_id'], 'team');
    expect(entry('私有项目'), findsOneWidget);
    tabs.events.last.maybeWhen(
      openPlugin: (plugin, _, __) =>
          expect(plugin.id, 'knowledge_base:created-private'),
      orElse: () => fail('Creating a library must open it'),
    );
    await open('私有项目', 'created-private');
    await tester.tap(entry('协作知识库'));
    await tester.pumpAndSettle();
    await hover('协作知识库');
    await tester.tap(find.byTooltip('创建协作知识库'));
    await tester.pumpAndSettle();
    await tester.enterText(name, '团队项目');
    await tester.pumpAndSettle();
    await tester.tap(createButton);
    await tester.pumpAndSettle();
    expect(creations.last['visibility'], 'shared');
    expect(entry('团队项目'), findsOneWidget);
    await open('团队项目', 'created-shared');
    expect(find.text('created-private 的文件'), findsNothing);
    await tester.tap(entry('最爱知识库'));
    await tester.pumpAndSettle();
    await hover('最爱知识库');
    expect(
      find.descendant(of: sidebar, matching: find.byIcon(Icons.add)),
      findsNothing,
    );
    final navigationCount = tabs.events.length;
    await tester.tap(entry('知识库'));
    await tester.pumpAndSettle();
    expect(entry('私有知识库'), findsNothing);
    expect(tabs.events, hasLength(navigationCount));
    await tester.tap(entry('知识库'));
    await tester.pumpAndSettle();
    expect(entry('私有知识库'), findsOneWidget);
    expect(tabs.events, hasLength(navigationCount));

    Future<void> showActions(String category, String id, String label) async {
      final row = find.byKey(ValueKey('knowledge-base-$category-$id'));
      expect(find.descendant(of: row, matching: named(label)), findsOneWidget);
      await mouse.moveTo(tester.getCenter(row));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(ValueKey('knowledge-base-more-$category-$id')));
      await tester.pumpAndSettle();
    }

    await open('私有项目', 'created-private');
    final disableShadows = debugDisableShadows;
    try {
      if (menuScreenshot.isNotEmpty) debugDisableShadows = false;
      await showActions('private', 'created-private', '私有项目');
      if (menuScreenshot.isNotEmpty) {
        await tester.runAsync(() async {
          final render = menuBoundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final image = await render.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(menuScreenshot).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
    } finally {
      debugDisableShadows = disableShadows;
    }
    final dialog = find.byType(AlertDialog);
    final menuItems = ['收藏', '重命名', '创建副本', '更改图标', '设置', '删除'];
    final positions = menuItems
        .map((label) => tester.getTopLeft(find.text(label)).dy)
        .toList();
    expect(positions, orderedEquals([...positions]..sort()));
    expect(find.byType(PopupMenuDivider), findsOneWidget);
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(changes.last.$2['is_favorite'], true);
    expect(
      find.byKey(const ValueKey('knowledge-base-favorites-created-private')),
      findsOneWidget,
    );
    await tester.tap(entry('最爱知识库'));
    await tester.pumpAndSettle();
    await showActions('private', 'created-private', '私有项目');
    expect(find.text('取消收藏'), findsOneWidget);
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '新知识库名称');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(entry('新知识库名称'), findsOneWidget);
    expect(named('新知识库名称'), findsNWidgets(2));

    Localization.load(
      const Locale('zh', 'CN'),
      translations: Translations(
        jsonDecode(File('assets/translations/zh-CN.json').readAsStringSync()),
      ),
    );
    final recentEnabled = RecentIcons.enable;
    RecentIcons.enable = false;
    addTearDown(() => RecentIcons.enable = recentEnabled);
    await tester.runAsync(() async {
      kCachedEmojiData ??= await loadEmojiData();
      await loadIconGroups();
    });
    final picker = find.byType(FlowyIconEmojiPicker);
    Future<void> changeIcon(String category) async {
      await showActions(category, 'created-private', '新知识库名称');
      await tester.tap(find.text('更改图标'));
      await tester.pumpAndSettle();
      expect(picker, findsOneWidget);
      expect(dialog, findsNothing);
    }

    await changeIcon('private');
    await tester.tap(find.text('😀').first);
    await tester.pumpAndSettle();
    expect(picker, findsNothing);
    expect(changes.last.$2['icon'], '😀');
    expect(
      find.descendant(of: sidebar, matching: find.text('😀')),
      findsOneWidget,
    );

    await changeIcon('private');
    await tester.tap(find.text('Icons'));
    await tester.pumpAndSettle();
    final chosenIcon = find.byWidgetPredicate(
      (widget) => widget is FlowySvg && widget.svgString != null,
    );
    final firstIcon = find.descendant(of: picker, matching: chosenIcon).first;
    final svg = tester.widget<FlowySvg>(firstIcon).svgString;
    await tester.tapAt(tester.getCenter(firstIcon));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(IconColorPicker),
        matching: find.byType(GestureDetector),
      ).first,
    );
    await tester.pumpAndSettle();
    expect(picker, findsNothing);
    expect(kIconGroups!.findSvgContent(changes.last.$2['icon'] as String), svg);
    final saved = tester.widget<FlowySvg>(
      find.descendant(of: sidebar, matching: chosenIcon),
    );
    expect(saved.svgString, svg);
    expect(
      saved.color,
      Color(int.parse(changes.last.$2['icon_color'] as String)),
    );

    await showActions('private', 'created-private', '新知识库名称');
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('可见性'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('私有 · 仅自己可见'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('共享 · 空间成员可见').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(changes.last.$2['visibility'], 'shared');
    await tester.tap(find.widgetWithText(OutlinedButton, '取消'));
    await tester.pumpAndSettle();

    await changeIcon('shared');
    await tester.tap(find.text(LocaleKeys.button_remove.tr()));
    await tester.pumpAndSettle();
    expect(changes.last.$2, containsPair('icon', null));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('knowledge-base-shared-created-private')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is FlowySvg && widget.svg == KnowledgeBaseIcon.defaultIcon,
        ),
      ),
      findsOneWidget,
    );

    await showActions('shared', 'created-private', '新知识库名称');
    await tester.tap(find.text('创建副本'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '创建'));
    await tester.pumpAndSettle();
    expect(changes.last.$2['request_id'], isNotEmpty);
    expect(entry('新知识库名称 副本'), findsOneWidget);

    await open('新知识库名称 副本', 'copy');
    await showActions('private', 'copy', '新知识库名称 副本');
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(changes.last.$1, 'duplicate');
    await showActions('private', 'copy', '新知识库名称 副本');
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(dialog, findsOneWidget);
    expect(entry('新知识库名称 副本'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(find.text('新知识库名称 副本'), findsNothing);
    expect(find.text('copy 的文件'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the toolbar switches library views and restores file details',
      (tester) async {
    tester.view.physicalSize = const Size(1180, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var sourceFails = true;
    var wikiEnabled = false;
    var boundWikiModel = false;
    final pages = [
      {'id': 'concept/product', 'title': '产品概览', 'page_type': 'concept'},
      {'id': 'concept/research', 'title': '用户研究', 'page_type': 'concept'},
    ];
    final calls = <(String, String?)>[];
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'token'),
      client: MockClient((request) async {
        final action = request.url.path.split('/').last;
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        final wid = payload['workspace_id'] as String?;
        calls.add((action, wid));
        if (action == 'sources' && sourceFails) {
          return http.Response('', 503);
        }
        final Map<String, dynamic> data;
        switch (action) {
          case 'bases':
            data = {
              'bases': [
                for (final id in ['other', 'current'])
                  {
                    'workspace_id': id,
                    'name': id == 'current' ? '产品知识库' : '另一知识库',
                    'visibility': id == 'current' ? 'private' : 'shared',
                    'can_manage': id == 'current',
                    'ready': true,
                  },
              ],
            };
          case 'documents':
            data = {
              'status': 'ready',
              'documents': wid == 'current'
                  ? [
                      {
                        'id': 'roadmap',
                        'title': '产品路线图',
                        'type': 'file',
                        'file_type': 'pdf',
                        'status': 'completed',
                      },
                      {
                        'id': 'interview',
                        'title': '访谈记录.md',
                        'status': 'processing',
                        'is_note': true,
                      },
                      {'id': 'folder', 'title': '产品资料夹', 'type': 'folder'},
                      {
                        'id': 'website',
                        'title': '官网参考',
                        'type': 'url',
                        'status': 'completed',
                      },
                    ]
                  : [
                      {'id': 'other-file', 'title': '另一库的文件'},
                    ],
            };
          case 'folder_imports':
            return http.Response('', 404); // Older Cloud compatibility.
          case 'sources':
            data = {
              'status': 'ready',
              'sources': wid == 'current'
                  ? [
                      {
                        'id': 'feishu',
                        'name': '飞书',
                        'type': 'feishu',
                        'status': 'active',
                      },
                      {
                        'id': 'confluence',
                        'name': 'Confluence',
                        'type': 'confluence',
                        'status': 'active',
                        'total_items_synced': 12,
                      },
                      {
                        'id': 'notion',
                        'name': 'Notion',
                        'type': 'notion',
                        'status': 'syncing',
                      },
                      {
                        'id': 'gitlab',
                        'name': 'GitLab',
                        'type': 'gitlab',
                        'status': 'paused',
                      },
                    ]
                  : [],
            };
          case 'document':
            expectSync(wid, 'current');
            if (payload['document_id'] == 'website') {
              data = payload['chunks_page'] == 1
                  ? {
                      'chunks': [
                        {'index': 0, 'content': '官网正文由解析分块提供。'},
                      ],
                      'total': 1,
                      'page_size': 12,
                    }
                  : {'content': '', 'has_chunks': true};
              break;
            }
            expectSync(payload['document_id'], 'roadmap');
            data = switch (payload['chunks_page']) {
              1 => {
                  'chunks': [
                    {'index': 0, 'content': '第三季度的第一项计划。'},
                  ],
                  'total': 13,
                  'page_size': 12,
                },
              2 => {
                  'chunks': [
                    {'index': 12, 'content': '最后一个里程碑。'},
                  ],
                  'total': 13,
                  'page_size': 12,
                },
              _ => {
                  'content': '第三季度产品规划与里程碑。\n\n- **里程碑**：发布协作看板。',
                  'status': 'completed',
                  'created_at': '2026-10-30T15:40:31',
                  'file_size': 163021,
                  'tags': ['产品规划', '第三季度'],
                  'summary': '这份路线图列出第三季度的产品目标、交付节点与跨团队依赖，涵盖知识库检索、协作看板和用户反馈。',
                  'custom_metadata': {'负责团队': '产品与研发', '版本': 3},
                  'has_chunks': true,
                },
            };
          case 'data_source':
            data = switch (payload['operation']) {
              'types' => {'types': []},
              'list' => {'sources': []},
              final op => throw StateError('Unexpected operation: $op'),
            };
          case 'wiki_graph':
            expectSync(payload['base_id'], 'current');
            data = {
              'pages': pages,
              'nodes': pages,
              'edges': [
                {'source': 'concept/product', 'target': 'concept/research'},
              ],
            };
          case 'wiki':
            expectSync(wid, 'current');
            expectSync(payload['base_id'], 'current');
            expectSync(payload.containsKey('document_id'), isFalse);
            data = {
              'status': wikiEnabled
                  ? 'ready'
                  : boundWikiModel
                      ? 'wiki_setup'
                      : 'wiki_model_required',
              'pages': wikiEnabled ? pages : [],
            };
          case 'wiki_enable':
            expectSync(wid, 'current');
            expectSync(payload['base_id'], 'current');
            wikiEnabled = true;
            data = {'updated': true};
          case 'models':
            data = {
              'models': [
                {'id': 'chat', 'name': 'Wiki 对话模型', 'type': 'KnowledgeQA'},
              ],
            };
          case 'model_settings':
            expectSync(payload['base_id'], 'current');
            data = {
              'settings': {'rerank_top_k': 10},
              'embedding_locked': true,
            };
          case 'model_bind':
            expectSync(payload['base_id'], 'current');
            expectSync(payload['settings']['summary_model_id'], 'chat');
            boundWikiModel = true;
            data = {'updated': true};
          case 'gallery':
            expectSync(wid, 'current');
            expectSync(payload['base_id'], 'current');
            expectSync(payload.containsKey('document_id'), isFalse);
            final firstPage = payload['page'] != 2;
            data = {
              'images': [
                if (firstPage)
                  {
                    'id': 'chunk#0',
                    'document_id': 'roadmap',
                    'title': '路线图插图',
                    'caption': '研发流程图',
                  },
              ],
              'next': firstPage ? {'batch': 0, 'page': 2} : null,
              'status': 'ready',
            };
          case 'gallery_image':
            expectSync(payload['document_id'], 'roadmap');
            expectSync(payload['image_id'], 'chunk#0');
            expectSync(request.headers['Authorization'], 'Bearer token');
            return http.Response.bytes(
              base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGN4HWoDAAOrAX10h8h4AAAAAElFTkSuQmCC',
              ),
              200,
              headers: {'content-type': 'image/png'},
            );
          case 'wiki_page':
            expectSync(wid, 'current');
            expectSync(payload['base_id'], 'current');
            data = {
              'content': switch (payload['slug']) {
                'concept/product' => '产品概览的 Wiki 正文。',
                'concept/research' => '用户研究的 Wiki 正文。',
                final slug => throw StateError('Unexpected Wiki page: $slug'),
              },
            };
          default:
            throw StateError(action);
        }
        return http.Response(
          jsonEncode({'success': true, 'data': data}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final cubit = KnowledgeBaseCubit(service);
    await cubit.load();
    addTearDown(cubit.close);
    final boundary = GlobalKey();
    const screenshot = String.fromEnvironment('KB_MIDDLE_SCREENSHOT');
    await tester.runAsync(() async {
      await rootBundle.loadString('assets/translations/zh-CN.json');
      if (screenshot.isNotEmpty) {
        for (final (family, asset) in [
          ('KnowledgePreview', 'assets/fonts/chinese.ttf'),
          (
            'KnowledgePreviewLatin',
            'assets/google_fonts/Poppins/Poppins-Regular.ttf',
          ),
          ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
        ]) {
          await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
        }
      }
    });
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('zh', 'CN')],
        startLocale: const Locale('zh', 'CN'),
        fallbackLocale: const Locale('zh', 'CN'),
        path: 'assets/translations',
        child: Builder(
          builder: (context) => AppFlowyTheme(
            data: AppFlowyDefaultTheme().light(),
            child: MaterialApp(
              locale: const Locale('zh', 'CN'),
              supportedLocales: const [Locale('zh', 'CN')],
              localizationsDelegates: context.localizationDelegates,
              theme: ThemeData(
                fontFamily: screenshot.isEmpty ? null : 'KnowledgePreview',
                fontFamilyFallback:
                    screenshot.isEmpty ? null : ['KnowledgePreviewLatin'],
                colorSchemeSeed: const Color(0xFFEF633F),
                scaffoldBackgroundColor: Colors.white,
              ),
              home: RepaintBoundary(
                key: boundary,
                child: Scaffold(
                  body: BlocProvider.value(
                    value: cubit,
                    child: const KnowledgeBaseView(
                      category: KnowledgeBaseCategory.shared,
                      currentBaseId: 'current',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (var attempt = 0;
        attempt < 50 && find.byType(KnowledgeBaseView).evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pumpAndSettle();
    }

    expect(find.text('产品知识库'), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
    expect(find.byTooltip('文件设置'), findsNothing);
    for (final label in ['文档', 'Wiki', '图谱', '画廊']) {
      expect(find.byTooltip(label), findsOneWidget);
    }
    expect(find.byType(TextField), findsNothing);
    final middle = find.byKey(const ValueKey('knowledge-base-middle-pane'));
    Finder inPane(String text) =>
        find.descendant(of: middle, matching: find.text(text));
    final fileRow = find.widgetWithText(ListTile, '产品路线图');
    expect(fileRow, findsOneWidget);
    for (final label in ['文件名', '笔记', '文件夹', '网页', '数据源']) {
      expect(inPane(label), findsOneWidget);
    }
    expect(
      tester.getTopLeft(inPane('产品资料夹')).dy,
      lessThan(tester.getTopLeft(inPane('官网参考')).dy),
    );
    expect(inPane('已完成'), findsNothing);
    expect(inPane('PDF'), findsOneWidget);
    expect(find.text('知识库暂时无法连接，请稍后重试。'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(calls.where((call) => call.$1 == 'wiki'), isEmpty);
    sourceFails = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('数据源'), findsOneWidget);
    expect(find.text('飞书'), findsOneWidget);
    expect(find.text('Notion'), findsOneWidget);
    expect(find.text('GitLab'), findsOneWidget);

    await tester.tap(find.text('网页'));
    await tester.pumpAndSettle();
    expect(inPane('官网参考'), findsNothing);
    await tester.tap(find.text('网页'));
    await tester.pumpAndSettle();
    expect(inPane('官网参考'), findsOneWidget);

    await tester.tap(fileRow);
    await tester.pumpAndSettle();
    expect(find.byTooltip('文件设置'), findsOneWidget);
    expect(tester.widget<ListTile>(fileRow).selected, isTrue);
    final documentText = find.text('第三季度产品规划与里程碑。', findRichText: true);
    expect(
      tester.getRect(documentText).left,
      greaterThan(tester.getRect(middle).right),
    );
    for (final text in ['基本信息', '自定义元数据', '摘要', '文件内容', '解析已完成', '负责团队']) {
      expect(find.text(text), findsOneWidget);
    }
    expect(find.textContaining('159.2 KB'), findsOneWidget);
    expect(find.textContaining('**里程碑**', findRichText: true), findsNothing);
    if (screenshot.isNotEmpty) {
      await tester.runAsync(() async {
        for (final provider in ['feishu', 'notion', 'gitlab']) {
          await precacheImage(
            AssetImage('assets/images/icons/sync_$provider.png'),
            tester.element(middle),
          );
        }
      });
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final render = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await render.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(screenshot).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
    final viewChunks = find.text('查看分块');
    await tester.ensureVisible(viewChunks);
    await tester.tap(viewChunks);
    await tester.pumpAndSettle();
    expect(find.text('共 13 个分块'), findsOneWidget);
    expect(find.text('分块 1'), findsOneWidget);
    final nextPage = find.byTooltip('下一页');
    await tester.ensureVisible(nextPage);
    await tester.tap(nextPage);
    await tester.pumpAndSettle();
    expect(find.text('分块 13'), findsOneWidget);
    final preview = find.text('预览');
    await tester.ensureVisible(preview);
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(documentText, findsOneWidget);
    tester.view.physicalSize = const Size(680, 740);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(1180, 740);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加资料'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('链接数据源'));
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeBaseDataSources), findsOneWidget);
    await tester.tap(find.byTooltip('关闭数据源设置'));
    await tester.pumpAndSettle();
    expect(documentText, findsOneWidget);
    await tester.tap(find.text('官网参考'));
    await tester.pumpAndSettle();
    expect(documentText, findsNothing);
    expect(find.text('官网正文由解析分块提供。', findRichText: true), findsOneWidget);
    expect(find.text('共 1 个分块'), findsOneWidget);
    await tester.tap(inPane('飞书'));
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeBaseDataSources), findsOneWidget);
    await tester.tap(inPane('Confluence'));
    await tester.pumpAndSettle();
    expect(find.text('已同步条目：12'), findsOneWidget);

    await tester.tap(find.widgetWithText(ListTile, '产品路线图'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Wiki'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('模型绑定'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('binding-summary_model_id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wiki 对话模型').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('保存使用设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存使用设置'));
    await tester.pumpAndSettle();
    expect(boundWikiModel, isTrue);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开启自动 Wiki'));
    await tester.pumpAndSettle();
    expect(inPane('产品概览'), findsOneWidget);
    expect(find.text('产品概览的 Wiki 正文。', findRichText: true), findsOneWidget);
    expect(calls.where((call) => call.$1 == 'wiki_page'), hasLength(1));

    await tester.tap(find.byTooltip('图谱'));
    await tester.pumpAndSettle();
    final canvas =
        tester.widget<KnowledgeGraphCanvas>(find.byType(KnowledgeGraphCanvas));
    expect(
      canvas.data.nodes.map((node) => node.id),
      ['concept/product', 'concept/research'],
    );
    expect(canvas.data.edges, hasLength(1));
    expect(calls.where((call) => call.$1 == 'wiki_graph'), hasLength(1));
    expect(middle, findsNothing);
    await tester.tap(find.byTooltip('文档'));
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeGraphCanvas), findsNothing);
    expect(tester.widget<ListTile>(fileRow).selected, isTrue);
    await tester.tap(inPane('官网参考'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Wiki'));
    await tester.pumpAndSettle();
    expect(find.text('产品概览的 Wiki 正文。', findRichText: true), findsOneWidget);
    await tester.tap(find.byTooltip('图谱'));
    await tester.pumpAndSettle();
    final restoredCanvas =
        tester.widget<KnowledgeGraphCanvas>(find.byType(KnowledgeGraphCanvas));
    restoredCanvas.onOpen(restoredCanvas.data.nodes.last);
    await tester.pumpAndSettle();
    expect(find.text('用户研究的 Wiki 正文。', findRichText: true), findsOneWidget);
    expect(calls.where((call) => call.$1 == 'wiki_enable'), hasLength(1));

    await tester.tap(find.byTooltip('画廊'));
    await tester.pumpAndSettle();
    expect(find.text('路线图插图'), findsOneWidget);
    expect(find.text('图片无法预览'), findsNothing);
    expect(calls.where((call) => call.$1 == 'gallery_image'), hasLength(1));
    expect(calls.where((call) => call.$1 == 'gallery'), hasLength(2));
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is Image && widget.semanticLabel == '研发流程图',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('查看来源文档'), findsOneWidget);
    await tester.tap(find.text('查看来源文档'));
    await tester.pumpAndSettle();
    expect(find.text('基本信息'), findsOneWidget);
    await tester.tap(find.byTooltip('文件设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('显示文件属性'));
    await tester.pumpAndSettle();
    expect(find.text('基本信息'), findsNothing);
    expect(documentText, findsOneWidget);
    await tester.tap(find.text('官网参考'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('文档'));
    await tester.pumpAndSettle();
    expect(find.text('基本信息'), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, '产品路线图'));
    await tester.pumpAndSettle();
    expect(find.text('基本信息'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('web import validates URLs, confirms parsing and handles retries',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const screenshot = String.fromEnvironment('KB_WEB_IMPORT_SCREENSHOT');
    if (screenshot.isNotEmpty) {
      for (final (name, path) in [
        ('Microsoft YaHei', 'C:/Windows/Fonts/msyh.ttc'),
        (
          'MaterialIcons',
          'E:/fly/FlyEnv-Data/env/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'
        ),
      ]) {
        final font = FontLoader(name)
          ..addFont(
            Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
          );
        await font.load();
      }
    }
    final defaults = <String, dynamic>{
      'summary_enabled': true,
      'parser_engine_rules': [
        {
          'file_types': ['html'],
          'engine': '',
        }
      ],
      'chunking_config': {
        'chunk_size': 640,
        'chunk_overlap': 80,
        'strategy': 'auto',
        'enable_parent_child': false,
        'parent_chunk_size': 4096,
        'child_chunk_size': 384,
      },
      'enable_multimodel': false,
      'vlm_config': {
        'enabled': false,
        'model_id': '',
        'description_language': '',
        'custom_instructions': '',
      },
      'asr_config': {'enabled': false, 'model_id': '', 'language': ''},
      'question_generation_config': {
        'enabled': false,
        'question_count': 3,
        'custom_instructions': '',
      },
    };
    final calls = <(String, Map<String, dynamic>)>[];
    var optionsFail = true;
    var pending = Completer<http.Response>();
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'token'),
      client: MockClient((request) async {
        final action = request.url.path.split('/').last;
        calls.add((action, jsonDecode(request.body) as Map<String, dynamic>));
        if (action == 'import_url') return pending.future;
        expect(action, 'web_import_options');
        if (optionsFail) return http.Response('', 404);
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'version': 2,
              'process_config': defaults,
              'tags': [
                {'id': 'tag', 'name': '学习'},
              ],
              'models': [
                {'id': 'vision', 'name': '视觉模型', 'type': 'VLLM'},
              ],
              'engines': [
                {'id': 'builtin', 'name': '内置解析'},
              ],
              'summary_available': true,
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    addTearDown(service.close);
    final boundary = GlobalKey();
    bool? imported;
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: ThemeData(
              fontFamily: screenshot.isEmpty ? null : 'Microsoft YaHei',
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    imported = await showDialog<bool>(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => KnowledgeBaseWebImportDialog(
                        service: service,
                        base: KnowledgeBase.fromJson({
                          'id': 'base',
                          'workspace_id': 'workspace',
                          'name': '我的知识库',
                          'visibility': 'shared',
                        }),
                      ),
                    );
                  },
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> capture(String suffix) async {
      if (screenshot.isEmpty) return;
      await tester.runAsync(() async {
        final render = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await render.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$screenshot-$suffix.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await capture('url');
    final confirm = find.byType(FilledButton);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text('请输入有效的 HTTP 或 HTTPS 网页地址'), findsOneWidget);
    for (final url in [
      'ftp://example.com',
      'https://',
      'https://example.com/a b',
    ]) {
      await tester.enterText(find.byType(TextFormField), url);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.text('请输入有效的 HTTP 或 HTTPS 网页地址'), findsOneWidget);
    }
    expect(calls, isEmpty);
    await tester.enterText(
      find.byType(TextFormField),
      '  https://example.com/article  ',
    );
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text('当前知识库服务尚不支持网页导入，请联系管理员更新。'), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    optionsFail = false;
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.text('上传确认'), findsOneWidget);
    expect(find.text('https://example.com/article'), findsOneWidget);
    expect(
      calls.map((call) => call.$1),
      ['web_import_options', 'web_import_options'],
    );
    await tester.tap(find.text('学习'));
    Future<void> section(String label) async {
      final tile = find.widgetWithText(ListTile, label);
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    await section('分块设置');
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).first)
          .controller!
          .text,
      '640',
    );
    await capture('parse');
    final parentChild = find.byKey(const ValueKey('enable_parent_child'));
    await tester.ensureVisible(parentChild);
    await tester.tap(parentChild);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('parent_chunk_size')),
      'invalid',
    );
    await tester.ensureVisible(parentChild);
    await tester.tap(parentChild);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('chunk_size')), '100');
    await tester.enterText(find.byKey(const ValueKey('chunk_overlap')), '100');
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    await tester.enterText(find.byKey(const ValueKey('chunk_size')), '800');
    await tester.enterText(find.byKey(const ValueKey('chunk_overlap')), '0');
    await section('解析引擎');
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('内置').last);
    await tester.pumpAndSettle();
    await section('图像处理');
    await tester.tap(find.byType(CupertinoSwitch));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('vlm_config-model')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('视觉模型').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('vlm_config-custom_instructions')),
      '保留图片里的文字',
    );
    await section('音频处理');
    expect(
      tester
          .widget<CupertinoSwitch>(find.byKey(const ValueKey('asr-enabled')))
          .onChanged,
      isNull,
    );
    await section('文档摘要');
    await tester.tap(find.byKey(const ValueKey('import-summary-switch')));
    await section('AI 问题生成');
    await tester.tap(find.byKey(const ValueKey('generate_questions')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('question_count')), '5');
    await section('分块设置');
    expect(
      tester
          .widget<TextFormField>(find.byKey(const ValueKey('chunk_size')))
          .controller!
          .text,
      '800',
    );
    for (final status in [503, 409, 200]) {
      await tester.tap(confirm);
      await tester.pump();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(
        tester
            .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '取消'))
            .onPressed,
        isNull,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      pending.complete(
        http.Response(
          status == 200
              ? jsonEncode({
                  'success': true,
                  'data': {'document_id': 'document'},
                })
              : '',
          status,
        ),
      );
      await tester.pumpAndSettle();
      if (status != 200) {
        expect(find.text('https://example.com/article'), findsOneWidget);
        expect(
          find.text(status == 409 ? '该网页已存在于知识库中。' : '知识库暂时无法连接，请稍后重试。'),
          findsOneWidget,
        );
      }
      pending = Completer<http.Response>();
    }
    expect(imported, isTrue);
    expect(find.byType(KnowledgeBaseWebImportDialog), findsNothing);
    expect(calls, hasLength(5));
    expect(calls.last.$2, {
      'workspace_id': 'workspace',
      'base_id': 'base',
      'url': 'https://example.com/article',
      'tag_ids': ['tag'],
      'process_config': {
        ...defaults,
        'summary_enabled': false,
        'parser_engine_rules': [
          {
            'file_types': ['html'],
            'engine': 'builtin',
          }
        ],
        'chunking_config': {
          ...defaults['chunking_config'] as Map,
          'chunk_size': 800,
          'chunk_overlap': 0,
        },
        'enable_multimodel': true,
        'vlm_config': {
          'enabled': true,
          'model_id': 'vision',
          'description_language': '',
          'custom_instructions': '保留图片里的文字',
        },
        'question_generation_config': {
          'enabled': true,
          'question_count': 5,
          'custom_instructions': '',
        },
      },
    });
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'https://example.com');
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    await section('分块设置');
    expect(
      tester
          .widget<TextFormField>(find.byKey(const ValueKey('chunk_size')))
          .controller!
          .text,
      '640',
    );
    // Settings remain usable on a narrow window, including validation navigation.
    tester.view.physicalSize = const Size(390, 740);
    await tester.pumpAndSettle();
    expect(find.text('分块策略'), findsOneWidget);
    await capture('narrow');
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('修改网页地址'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('清空'));
    expect(
      tester.widget<TextFormField>(find.byType(TextFormField)).controller!.text,
      isEmpty,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeBaseWebImportDialog), findsNothing);
    expect(calls, hasLength(6));
    expect(tester.takeException(), isNull);
  });

  final additionBase = KnowledgeBase.fromJson({
    'id': 'library',
    'workspace_id': 'workspace',
    'name': 'Knowledge',
    'visibility': 'shared',
    'can_write': true,
    'ready': true,
  });

  http.Response ok(Map<String, dynamic> data) => http.Response(
        jsonEncode({'success': true, 'data': data}),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  testWidgets('note selection searches title and path and submits scoped IDs',
      (tester) async {
    final workspace = _Workspace();
    final updates = StreamController<UserWorkspaceState>();
    addTearDown(updates.close);
    addTearDown(workspace.close);
    whenListen(
      workspace,
      updates.stream,
      initialState: UserWorkspaceState(
        userProfile: UserProfilePB(),
        currentWorkspace: UserWorkspacePB(workspaceId: 'workspace'),
      ),
    );
    var optionRequests = 0;
    var submissions = 0;
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'token'),
      client: MockClient((request) async {
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        expect(payload['workspace_id'], 'workspace');
        expect(payload['base_id'], 'library');
        expect(payload['source_workspace_id'], 'workspace');
        if (request.url.path.endsWith('/note_import_options')) {
          optionRequests++;
          return ok({
            'notes': [
              {'id': 'a', 'title': 'Alpha', 'path': 'Workspace / Alpha'},
              {'id': 'b', 'title': '每周计划', 'path': 'Workspace / Beta'},
            ],
          });
        }
        expect(request.url.path, '/api/knowledge/import_notes');
        expect(payload['note_ids'], ['b']);
        submissions++;
        return ok({
          'results': [
            {'id': 'b', 'outcome': 'created'},
          ],
        });
      }),
    );
    addTearDown(service.close);
    bool? result;
    await tester.pumpWidget(
      AppFlowyTheme(
        data: AppFlowyDefaultTheme().light(),
        child: MaterialApp(
          home: BlocProvider<UserWorkspaceBloc>.value(
            value: workspace,
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showKnowledgeBaseAddition(
                      context,
                      additionBase,
                      service,
                      KnowledgeBaseAddition.notes,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final search = find.byType(TextField);
    await tester.enterText(search, '  每周计划  ');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Workspace / Alpha'), findsNothing);
    expect(find.byTooltip('Workspace / Beta'), findsOneWidget);
    await tester.enterText(search, 'WORKSPACE / BETA');
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsNothing);
    await tester.tap(find.text('每周计划'));
    await tester.pump();
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();
    expect(find.text('Submitted for indexing'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(result, isTrue);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('每周计划'));
    updates.add(workspace.state.copyWith(
      currentWorkspace: UserWorkspacePB(workspaceId: 'other'),
    ));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Workspace / Beta'), findsNothing);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(result, isFalse);
    expect(optionRequests, 2);
    expect(submissions, 1);
  });

  testWidgets('file confirmation validates media and forwards batch choices',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 760);
    addTearDown(tester.view.reset);
    const capture = String.fromEnvironment('KB_FILE_SCREENSHOT');
    const fonts = String.fromEnvironment('KB_TEST_FONTS');
    if (capture.isNotEmpty && fonts.isNotEmpty) {
      await tester.runAsync(() async {
        for (final (family, name) in [
          ('Roboto', 'roboto-regular.ttf'),
          ('MaterialIcons', 'materialicons-regular.otf'),
        ]) {
          final loader = FontLoader(family)
            ..addFont(
                File('$fonts/$name').readAsBytes().then(ByteData.sublistView));
          await loader.load();
        }
      });
    }
    getIt.registerSingleton<FilePickerService>(_KnowledgeFilesPicker());
    addTearDown(() => getIt.unregister<FilePickerService>());
    final uploaded = <String>[];
    final boundary = GlobalKey();
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'token'),
      client: MockClient((request) async {
        if (request.url.pathSegments.last == 'file_import_options') {
          expect(jsonDecode(request.body), additionBase.target);
          return ok({
            'max_file_bytes': 50 * 1024 * 1024,
            'formats': [
              {'extension': 'txt', 'kind': 'document', 'engine': 'simple'},
              {'extension': 'docx', 'kind': 'document', 'engine': 'builtin'},
              {'extension': 'tiff', 'kind': 'image', 'engine': 'simple'},
              {'extension': 'ogg', 'kind': 'audio', 'engine': 'simple'},
            ],
            'engines': [
              {
                'id': 'simple',
                'name': 'Simple',
                'file_types': ['txt', 'tiff', 'ogg']
              },
            ],
            'models': [
              {'id': 'vision', 'name': 'Vision', 'type': 'VLLM'},
              {'id': 'speech', 'name': 'Speech', 'type': 'ASR'},
            ],
            'tags': [
              {'id': 'tag', 'name': 'Reference'}
            ],
            'summary_available': true,
            'process_config': {
              'parser_engine_rules': [],
              'chunking_config': {
                'chunk_size': 512,
                'chunk_overlap': 64,
                'strategy': 'auto',
                'enable_parent_child': false,
                'parent_chunk_size': 4096,
                'child_chunk_size': 384,
              },
              'summary_enabled': true,
              'enable_multimodel': false,
              'vlm_config': {
                'enabled': false,
                'model_id': '',
                'description_language': '',
                'custom_instructions': '',
              },
              'asr_config': {'enabled': false, 'model_id': '', 'language': ''},
              'question_generation_config': {
                'enabled': false,
                'question_count': 3,
                'custom_instructions': '',
              },
            },
          });
        }
        expect(
            request.url.path, '/api/knowledge/workspace/library/upload_file');
        if (request.body.contains('first.txt') || request.body.contains('second.txt')) {
          final name = request.body.contains('first.txt') ? 'first.txt' : 'second.txt';
          uploaded.add(name);
          if (name == 'second.txt' && uploaded.length == 2) {
            return http.Response('', 503);
          }
          return ok({'document_id': name});
        }
        expect(request.body, isNot(contains('empty.docx')));
        expect(request.body, isNot(contains('video.mp4')));
        expect(request.body, contains('"tag_ids":["tag"]'));
        expect(request.body, contains('"model_id":"vision"'));
        expect(request.body, contains('"model_id":"speech"'));
        uploaded.add(RegExp(r'name="name"[^\r]*\r\n\r\n([^\r]+)')
            .firstMatch(request.body)!
            .group(1)!);
        return ok({'document_id': uploaded.last});
      }),
    );
    addTearDown(service.close);
    bool? changed;
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: fonts.isEmpty ? null : 'Roboto'),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async => changed = await showKnowledgeBaseAddition(
                    context,
                    additionBase,
                    service,
                    KnowledgeBaseAddition.files,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final submit = find.byType(FilledButton);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    expect(find.text('Image processing'), findsNWidgets(2));
    tester.view.physicalSize = const Size(390, 760);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Add more files'), findsOneWidget);
    expect(find.text('Parsing settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(1200, 760);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enable image processing'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add more files'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('asr-enabled')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Document tags'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reference'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(submit).style!.backgroundColor!.resolve({}),
        const Color(0xFFFF3800));
    Future<void> captureUpload(String path) async {
      if (capture.isEmpty) return;
      await tester.runAsync(() async {
        final image = await (boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary)
            .toImage();
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await File(path).writeAsBytes(bytes.buffer.asUint8List());
        image.dispose();
      });
    }
    await captureUpload(capture);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(uploaded, ['valid.txt', 'notes.tiff', 'record.ogg']);
    expect(find.text('Submitted for indexing'), findsNWidgets(3));
    expect(find.text('Empty file (0 bytes)'), findsOneWidget);
    expect(find.text('Unsupported file format. Video is not supported.'),
        findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();
    expect(changed, true);
    expect(find.text('3 files uploaded'), findsNothing);
    uploaded.clear();
    changed = null;
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.text('1 uploaded, 1 not uploaded'), findsOneWidget);
    await captureUpload('$capture.retry.png');
    expect(changed, isNull);
    await tester.tap(find.text('Retry failed (1)'));
    await tester.pumpAndSettle();
    expect(uploaded, ['first.txt', 'second.txt', 'second.txt']);
    expect(changed, isTrue);
    expect(find.byType(KnowledgeBaseFileImportDialog), findsNothing);
    expect(find.text('2 files uploaded'), findsOneWidget);
    await captureUpload('$capture.success.png');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('2 files uploaded'), findsNothing);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeBaseFileImportDialog), findsNothing);
    expect(find.text('first.txt uploaded'), findsOneWidget);
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.text('first.txt uploaded'), findsNothing);
  });

  testWidgets(
      'folder upload resends one identical archive after transport failure',
      (tester) async {
    final directory = Directory.systemTemp.createTempSync('kb-folder-test-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final nested = Directory('${directory.path}/子目录')..createSync();
    Directory('${nested.path}/empty').createSync();
    final source = File('${nested.path}/a.md')..writeAsStringSync('alpha file');
    final hidden = Directory('${directory.path}/.hidden')..createSync();
    File('${hidden.path}/unwanted.md').writeAsStringSync('hidden');
    getIt.registerSingleton<FilePickerService>(
        _KnowledgeFolderPicker(directory.path));
    addTearDown(() => getIt.unregister<FilePickerService>());
    final manifests = <Map<String, dynamic>>[];
    final archives = <List<int>>[];
    final firstResponse = Completer<http.Response>();
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'token'),
      client: MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer token');
        if (request.url.pathSegments.last == 'folder_import_options') {
          expect(jsonDecode(request.body), additionBase.target);
          return ok({
            'tags': [
              {'id': 'label', 'name': 'Target label'}
            ]
          });
        }
        expect(
            request.url.path, '/api/knowledge/workspace/library/upload_folder');
        final body = latin1.decode(request.bodyBytes);
        final boundary = body.substring(2, body.indexOf('\r\n'));
        final parts = body.split('--$boundary\r\n');
        expect(parts, hasLength(3));
        final manifest = parts[1];
        expect(manifest, contains('name="manifest"'));
        manifests.add(jsonDecode(utf8.decode(latin1.encode(
          manifest.substring(manifest.indexOf('\r\n\r\n') + 4).trim(),
        ))) as Map<String, dynamic>);
        final zip = parts[2];
        expect(zip, contains('name="archive"; filename="folder.zip"'));
        archives.add(latin1.encode(zip.substring(
          zip.indexOf('\r\n\r\n') + 4,
          zip.lastIndexOf('\r\n--$boundary--'),
        )));
        if (archives.length == 1) return firstResponse.future;
        return ok({'id': 'task', 'knowledge_base_id': 'library'});
      }),
    );
    addTearDown(service.close);
    bool? result;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      return TextButton(
        onPressed: () async => result = await showKnowledgeBaseAddition(
          context,
          additionBase,
          service,
          KnowledgeBaseAddition.folder,
        ),
        child: const Text('Open'),
      );
    })));
    await tester.runAsync(() async {
      Future<void> waitFor(bool Function() done) async {
        for (var i = 0; i < 100 && !done(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(done(), isTrue);
      }

      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final button = find.widgetWithText(FilledButton, 'Upload folder archive');
      await waitFor(() =>
          button.evaluate().isNotEmpty &&
          tester.widget<FilledButton>(button).onPressed != null);
      expect(find.text('Target knowledge base: Knowledge'), findsOneWidget);
      expect(find.text('Target workspace: workspace'), findsOneWidget);
      await tester.tap(find.text('Target label'));
      await tester.tap(button);
      await waitFor(() =>
          find.text('Waiting for server confirmation…').evaluate().isNotEmpty &&
          archives.length == 1);
      expect(
          tester
              .widget<LinearProgressIndicator>(
                  find.byType(LinearProgressIndicator))
              .value,
          1);
      firstResponse.completeError(http.ClientException('response lost'));
      await waitFor(() => find.text('Retry upload').evaluate().isNotEmpty);
      source.writeAsStringSync('changed after first request');
      await tester.tap(find.text('Retry upload'));
      await waitFor(() => archives.length == 2);
      await tester.pumpAndSettle();
    });
    expect(result, isTrue);
    expect(manifests.last, manifests.first);
    expect(archives.last, archives.first);
    expect(manifests.first, containsPair('tag_ids', ['label']));
    expect(
        manifests.first['request_id'],
        matches(RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        )));
    expect(
        manifests.first,
        containsPair(
            'name', directory.uri.pathSegments.reversed.skip(1).first));
    expect(manifests.first['entries'], [
      {'path': '子目录', 'kind': 'directory'},
      {
        'path': '子目录/a.md',
        'kind': 'file',
        'size': 10,
        'sha256': matches(RegExp(r'^[0-9a-f]{64}$'))
      },
      {'path': '子目录/empty', 'kind': 'directory'},
    ]);
    final zip = ZipDecoder().decodeBytes(archives.first);
    expect(zip.map((file) => file.name), ['子目录/', '子目录/a.md', '子目录/empty/']);
    expect(utf8.decode(zip.findFile('子目录/a.md')!.content), 'alpha file');
  });

  testWidgets('folder task cards resize, show nested paths, and retry import',
      variant: brightness, (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 650);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var status = 'partially_failed';
    var retryCount = 0;
    var fileLoads = 0;
    var addedTag = false;
    Map<String, dynamic> task() => {
          'id': 'imported-folder',
          'knowledge_base_id': 'library',
          'name': 'Imported handbook',
          'status': status,
          'tag_ids': ['label'],
          'entries': [
            {'path': 'dept/empty', 'kind': 'directory'},
            {
              'path': 'dept/handbook.md',
              'kind': 'file',
              'status': 'completed',
              'document_id': 'handbook',
            },
            {
              'path': 'README.md',
              'kind': 'file',
              'status': status,
              'document_id': 'readme',
            },
          ],
        };
    final cubit = KnowledgeBaseCubit(KnowledgeBaseService(
      () async => ('https://notes.example', 'token'),
      client: MockClient((request) async {
        final action = request.url.pathSegments.last;
        final payload = jsonDecode(request.body);
        expect(
            payload,
            switch (action) {
              'retry_folder_import' => {
                  ...additionBase.target,
                  'folder_id': 'imported-folder',
                },
              'add_document_tag' => {
                  ...additionBase.target,
                  'document_id': 'handbook',
                  'name': 'Review',
                },
              'document' => {...additionBase.target, 'document_id': 'handbook'},
              _ => additionBase.target,
            });
        switch (action) {
          case 'documents':
            fileLoads++;
            return ok({
              'documents': [
                {
                  'id': 'existing-file',
                  'title': 'Existing file.md',
                  'status': 'completed'
                },
                {
                  'id': 'handbook',
                  'title': 'handbook.md',
                  'status': 'completed',
                  'summary': 'An overview of department procedures.',
                  'created_at': '2026-10-30T15:41:00',
                  'tags': [if (addedTag) 'Review'],
                },
              ]
            });
          case 'add_document_tag':
            addedTag = true;
            return ok({'document_id': 'handbook'});
          case 'document':
            return ok({
              'title': 'Handbook preview',
              'status': 'completed',
              'tags': [if (addedTag) 'Review'],
            });
          case 'folder_imports':
            return ok({
              'folders': [
                task(),
                {
                  ...task(),
                  'knowledge_base_id': 'other',
                  'name': 'Foreign folder'
                }
              ]
            });
          case 'sources':
            return ok({'sources': []});
          case 'retry_folder_import':
            retryCount++;
            status = 'queued';
            return ok(task());
          default:
            throw StateError('Unexpected action $action');
        }
      }),
    ));
    addTearDown(cubit.close);
    final currentBrightness = brightness.currentValue!;
    final theme = AppFlowyDefaultTheme();
    await tester.pumpWidget(
      BlocProvider.value(
        value: cubit,
        child: AppFlowyTheme(
          data: currentBrightness == Brightness.dark
              ? theme.dark()
              : theme.light(),
          child: MaterialApp(
            theme: ThemeData(brightness: currentBrightness),
            home: Scaffold(
              body: KnowledgeBaseContents(
                base: additionBase,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Folders'), findsOneWidget);
    expect(find.text('Foreign folder'), findsNothing);
    expect(find.text('Existing file.md'), findsNWidgets(2));
    expect(find.text('handbook.md'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'Imported handbook'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('dept/empty/'), findsOneWidget);
    expect(find.text('Tags: 1'), findsNothing);
    expect(find.byTooltip('dept/handbook.md'), findsOneWidget);
    expect(find.text('dept'), findsNothing);
    expect(tester.getSize(find.byTooltip('dept/handbook.md')).height, 114);
    expect(
      find.descendant(of: find.byType(SliverGrid), matching: find.text('MD')),
      findsNWidgets(2),
    );
    final empty = find.byTooltip('dept/empty/');
    final handbook = find.byTooltip('dept/handbook.md');
    final readme = find.byTooltip('README.md');
    final card = find.descendant(of: handbook, matching: find.byType(InkWell));
    final ink = tester.widget<InkWell>(card.first);
    expect(
      ink.overlayColor!.resolve({WidgetState.hovered}),
      AppFlowyTheme.of(tester.element(card.first)).fillColorScheme.contentHover,
    );
    expect(ink.splashFactory, NoSplash.splashFactory);
    final row = tester.getTopLeft(empty).dy;
    expect(tester.getTopLeft(handbook).dy, row);
    expect(tester.getTopLeft(readme).dy, row);
    expect(find.text('An overview of department procedures.'), findsOneWidget);
    expect(find.text('26-10-30 15:41'), findsOneWidget);
    await tester.tap(find.text('Add tag'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Review');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Review'), findsOneWidget);
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(find.text('Edit tags'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    expect(find.text('Open document'), findsOneWidget);
    await tester.tap(find.text('Open document'));
    await tester.pumpAndSettle();
    final preview = find.descendant(
      of: find.byType(Dialog),
      matching: find.text('Handbook preview'),
    );
    expect(preview, findsOneWidget);
    expect(handbook, findsOneWidget);
    await tester.tap(find.byType(CloseButtonIcon));
    await tester.pumpAndSettle();
    expect(preview, findsNothing);
    expect(tester.getTopLeft(handbook).dy, row);
    await tester.tap(find.text('handbook.md'));
    await tester.pumpAndSettle();
    expect(preview, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(handbook, findsOneWidget);
    tester.view.physicalSize = const Size(800, 650);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(handbook).dy, tester.getTopLeft(empty).dy);
    expect(tester.getTopLeft(readme).dy, greaterThan(row));
    tester.view.physicalSize = const Size(650, 650);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(handbook).dx, tester.getTopLeft(empty).dx);
    expect(tester.getTopLeft(handbook).dy, greaterThan(row));
    expect(tester.takeException(), isNull);
    expect(find.text('Import status: Partially failed'), findsNothing);
    await tester.tap(find.text('Retry import'));
    await tester.pumpAndSettle();
    expect(retryCount, 1);
    expect(find.text('Import status: Pending'), findsNothing);
    expect(find.text('Retry import'), findsNothing);
    final loadsBeforeCompletion = fileLoads;
    status = 'completed';
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Import status: Ready'), findsNothing);
    expect(fileLoads, loadsBeforeCompletion + 1);
    expect(find.text('Existing file.md'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'handbook.md'), findsNothing);
  });

  testWidgets(
      'manual editor creates a draft and publishes an existing revision',
      (tester) async {
    final saves = <Map<String, dynamic>>[];
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'token'),
      client: MockClient((request) async {
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        if (request.url.path.endsWith('/manual_edit')) {
          expect(payload['document_id'], 'existing');
          return ok(
            {'title': 'Draft', 'content': '**Previous**', 'revision': 'v1'},
          );
        }
        expect(request.url.path, '/api/knowledge/save_manual');
        saves.add(payload);
        return ok({'document_id': 'existing'});
      }),
    );
    addTearDown(service.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: Column(
                children: [
                  for (final action in ['New', 'Edit'])
                    TextButton(
                      onPressed: () => showKnowledgeBaseAddition(
                        context,
                        additionBase,
                        service,
                        KnowledgeBaseAddition.editor,
                        documentId: action == 'Edit' ? 'existing' : null,
                      ),
                      child: Text(action),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('New'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Title'),
      'Draft',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Markdown'),
      '**Previous**',
    );
    await tester.tap(find.text('Save draft'));
    await tester.pumpAndSettle();
    expect(saves.single['status'], 'draft');
    expect(saves.single['document_id'], isNull);
    expect(saves.single['request_id'], isA<String>());

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('**Previous**'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Markdown'),
      '**Updated**',
    );
    await tester.tap(find.text('Publish'));
    await tester.pumpAndSettle();
    expect(saves.last, containsPair('content', '**Updated**'));
    expect(saves.last, containsPair('status', 'publish'));
    expect(saves.last, containsPair('revision', 'v1'));
  });

  test('workspace switch hides old libraries and ignores a late list response',
      () async {
    final pending = Completer<http.Response>();
    final requested = <String>[];
    final rows = {
      'bases': [
        for (final id in ['old', 'new'])
          {
            'workspace_id': id,
            'name': id,
            'visibility': 'shared',
            'is_favorite': true,
          },
      ],
    };
    final cubit = KnowledgeBaseCubit(KnowledgeBaseService(
      () async => ('https://notes.example', 'token'),
      client: MockClient((request) async {
        final id = (jsonDecode(request.body) as Map)['workspace_id'] as String;
        requested.add(id);
        if (requested.length == 2) return pending.future;
        return ok(rows);
      }),
    ));
    addTearDown(cubit.close);
    cubit.setWorkspace('old');
    await cubit.load();
    expect(cubit.state.data!.single.workspaceId, 'old');
    final late = cubit.load();
    await Future<void>.delayed(Duration.zero);
    final loaded = cubit.stream.firstWhere((snapshot) => snapshot.hasData);
    cubit.setWorkspace('new');
    expect(cubit.state.hasData, isFalse);
    final current = await loaded;
    expect(
        current.data!
            .where(KnowledgeBaseCategory.favorites.includes)
            .single
            .workspaceId,
        'new');
    pending.complete(ok(rows));
    await late;
    expect(cubit.state.data!.single.workspaceId, 'new');
    expect(requested, ['old', 'old', 'new']);
  });

  test(
      'failed refresh clears inaccessible libraries and late requests cannot restore them',
      () async {
    final pending = Completer<http.Response>();
    var requests = 0;
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'token'),
      client: MockClient((_) async {
        if (++requests == 1) return pending.future;
        return http.Response('', 403);
      }),
    );
    final cubit = KnowledgeBaseCubit(service);
    final first = cubit.load();
    await Future<void>.delayed(Duration.zero);
    await cubit.load();
    expect((cubit.state.error! as KnowledgeBaseException).status, 403);
    pending.complete(
      http.Response(
        jsonEncode({
          'success': true,
          'data': {'bases': []},
        }),
        200,
      ),
    );
    await first;
    expect(cubit.state.hasError, isTrue);
    expect(cubit.state.data, isNull);
    await cubit.close();
  });
}
