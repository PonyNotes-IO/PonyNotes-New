import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:appflowy/features/agent/application/agent_conversations.dart';
import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/features/agent/application/agent_definition.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/agent/application/agent_reference.dart';
import 'package:appflowy/features/agent/application/agent_starter_question.dart';
import 'package:appflowy/features/agent/presentation/agent_starter_welcome.dart';
import 'package:appflowy/features/agent/presentation/agent_conversations_page.dart';
import 'package:appflowy/features/agent/presentation/agent_workspace.dart';
import 'package:appflowy/features/agent/presentation/agent_composer.dart';
import 'package:appflowy/features/agent/presentation/ai_mode_button.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/plugins/standalone_ai_chat/presentation/ai_welcome_page.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  setUpAll(() async {
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
    final font = File('C:/Windows/Fonts/msyh.ttc');
    if (await font.exists()) {
      await (FontLoader('AgentTestFont')
            ..addFont(font.readAsBytes().then(ByteData.sublistView)))
          .load();
    }
  });
  testWidgets(
      'opening independent conversations exits the retained legacy mode',
      (tester) async {
    await tester.pumpWidget(
      AppFlowyTheme(
        data: AppFlowyDefaultTheme().light(),
        child: MaterialApp(
          home: AIWelcomePage(
            onMessageSent: (_, __, ___, ____, _____, ______) {},
          ),
        ),
      ),
    );
    tester
        .widget<AgentConversationsPage>(find.byType(AgentConversationsPage))
        .onLegacy!();
    AgentConversations.requestOpen();
    await tester.pumpAndSettle();
    expect(find.byType(AgentConversationsPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('starter questions ignore stale scope and can retry', (tester) async {
    final stale = Completer<AgentStarterSet>();
    final current = Completer<AgentStarterSet>();
    final picked = <String>[];
    final references = <AgentReference>[];
    var scopedLoads = 0;
    Future<void> show() => tester.pumpWidget(
          AppFlowyTheme(
            data: AppFlowyDefaultTheme().light(),
            child: MaterialApp(
              home: Scaffold(
                body: AgentStarterWelcome(
                  pageHeight: 600,
                  enabled: true,
                  scope: 'agent',
                  references: references,
                  load: () {
                    if (references.isEmpty) return stale.future;
                    return scopedLoads++ == 0
                        ? current.future
                        : Future.value((
                            enabled: true,
                            items: const [AgentStarterQuestion('限定资料的问题')],
                          ));
                  },
                  onPrompt: (item) => picked.add(item.question),
                ),
              ),
            ),
          ),
        );
    await show();
    references.add(const AgentReference(kind: 'file', id: 'doc', name: '资料'));
    await show();
    stale.complete((
      enabled: true,
      items: const [AgentStarterQuestion('旧范围的问题')],
    ));
    await tester.pump(const Duration(milliseconds: 310));
    expect(find.text('旧范围的问题'), findsNothing);
    current.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.text('推荐问题暂不可用'), findsOneWidget);
    await tester.tap(find.byTooltip('重试加载推荐问题'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('限定资料的问题'));
    expect(picked, ['限定资料的问题']);
  });

  testWidgets('empty starters offer retry, disabled starters stay hidden',
      (tester) async {
    const account = AgentCloudAccount(
      baseUrl: 'https://cloud.test',
      accessToken: 'token',
      userId: 'one',
    );
    var enabled = true;
    var scope = 0;
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return http.Response.bytes(
        utf8.encode(jsonEncode({
          'enabled': enabled,
          'items': [
            if (enabled && requests == 2)
              {'question': '帮我把任务拆成几个步骤', 'source': 'builtin_default'},
          ],
        })),
        200,
      );
    });
    addTearDown(client.close);
    final service = AgentService(client: client, account: () async => account);
    final identity = await service.identity('workspace');
    Future<void> show() => tester.pumpWidget(
          AppFlowyTheme(
            data: AppFlowyDefaultTheme().light(),
            child: MaterialApp(
              home: Scaffold(
                body: AgentStarterWelcome(
                  pageHeight: 600,
                  enabled: true,
                  scope: scope,
                  references: const [],
                  load: () => service.starterQuestions(
                    workspace: 'workspace',
                    identity: identity,
                    agent: AgentDefinition.smartReasoning,
                    references: const [],
                  ),
                  onPrompt: (_) {},
                ),
              ),
            ),
          ),
        );
    await show();
    await tester.pumpAndSettle();
    expect(find.text('当前范围暂无推荐问题'), findsOneWidget);
    await tester.tap(find.byTooltip('重试加载推荐问题'));
    await tester.pumpAndSettle();
    expect(find.text('帮我把任务拆成几个步骤'), findsOneWidget);

    enabled = false;
    scope++;
    await show();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('帮我把任务拆成几个步骤'), findsNothing);
    expect(find.text('当前范围暂无推荐问题'), findsNothing);
    expect(find.byTooltip('重试加载推荐问题'), findsNothing);
  });

  for (final variant in [
    (name: 'desktop', size: const Size(1360, 900)),
    (name: 'reference', size: const Size(927, 754)),
    (name: 'phone', size: const Size(390, 844)),
    (name: 'compact', size: const Size(320, 640)),
  ]) {
    testWidgets(
        'standalone conversations create and restore without note calls on ${variant.name}',
        (tester) async {
      tester.view.physicalSize = variant.size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const account = AgentCloudAccount(
        baseUrl: 'https://cloud.test',
        accessToken: 'token',
        userId: 'one',
      );
      var created = 0;
      const firstStarter = '项目计划由谁负责？';
      const refreshedStarter = '项目有哪些里程碑？';
      const quickStarter = '快速了解项目进度';
      const inConversationStarter = '该项目当前有哪些风险？';
      final suggestionRequests = <Map>[];
      final submissions = <Map>[];
      final transcripts = <String, List<Map<String, dynamic>>>{};
      String? forkedId;
      final registeredTools = <String>{};
      Completer<void>? refresh;
      final rows = <Map<String, dynamic>>[
        {'id': 'history', 'title': '最新的笔记是什么'},
        {'id': 'week', 'title': '将第一篇笔记整理为周笔记'},
      ];
      final service = AgentService(
        account: () async => account,
        client: MockClient((request) async {
          expectSync(
            request.url.path,
            startsWith('/api/ai/agent/conversations/workspace'),
          );
          if (request.url.path.endsWith('/suggested-questions')) {
            final data = jsonDecode(request.body) as Map;
            suggestionRequests.add(data);
            final question = data['conversation_id'] != null
                ? inConversationStarter
                : data['agent']['id'] == 'builtin-quick-answer'
                    ? quickStarter
                    : suggestionRequests.length == 1
                        ? firstStarter
                        : refreshedStarter;
            return http.Response.bytes(
              utf8.encode(jsonEncode({
                'items': [
                  {
                    'question': question,
                    'source': 'document',
                    'reference': {
                      'kind': 'file',
                      'id': 'file',
                      'name': '项目资料',
                      'visibility': 'private',
                      'knowledge_ids': ['file'],
                    },
                  },
                  for (final text in [
                    '我们的交付流程是什么？',
                    '如何跟踪项目依赖？',
                    '项目评审需要准备什么材料？',
                    '如何区分产品需求与验收标准？',
                    '项目进入交付阶段前，需要与哪些团队对齐进度和验收时间？',
                  ])
                    {'question': text, 'source': 'agent_config'},
                ],
              })),
              200,
            );
          }
          if (request.url.path.endsWith('/messages')) {
            final submitted = jsonDecode(request.body) as Map;
            submissions.add(submitted);
            transcripts[request.url.pathSegments.reversed.elementAt(1)] = [
              {'id': 'user', 'role': 'user', 'content': submitted['query']},
              {'id': 'reply', 'role': 'assistant', 'content': '已查阅项目资料。'},
            ];
            return http.Response(
              'data: {"response_type":"scope","data":{"sources":{}}}\n\n'
              'data: {"response_type":"complete"}\n\n',
              200,
              headers: {'content-type': 'text/event-stream'},
            );
          }
          if (request.url.path.endsWith('/history/fork')) {
            final data = jsonDecode(request.body) as Map<String, dynamic>;
            expectSync(data['message_id'], 'a');
            expectSync(data['title'], '最新的笔记是什么（分支）');
            forkedId = data['id'] as String;
            rows.insert(0, {'id': forkedId, 'title': data['title']});
            return http.Response(jsonEncode({'id': forkedId}), 200);
          }
          if (request.url.path.endsWith('/tools')) {
            if (request.method == 'POST') {
              final payload = jsonDecode(request.body) as Map;
              registeredTools.addAll((payload['tools'] as List).map((tool) => tool['name'] as String));
            }
            return http.Response(
              request.method == 'GET' ? '{"calls":[]}' : '',
              request.method == 'GET' ? 200 : 204,
            );
          }
          if (request.url.path.endsWith('/agents')) {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'items': [
                    AgentDefinition.quick.toJson(),
                    AgentDefinition.smartReasoning.toJson(),
                  ],
                }),
              ),
              200,
            );
          }
          if (request.method == 'DELETE') {
            rows.removeWhere(
              (row) => row['id'] == request.url.pathSegments.last,
            );
            return http.Response('', 204);
          }
          if (request.url.path == '/api/ai/agent/conversations/workspace') {
            if (request.method == 'POST') {
              created++;
              final row =
                  Map<String, dynamic>.from(jsonDecode(request.body) as Map);
              row['creator_name'] = '小马';
              row['can_delete'] = true;
              rows.insert(0, row);
              return http.Response(
                jsonEncode(row),
                200,
                headers: {
                  'content-type': 'application/json; charset=utf-8',
                },
              );
            }
            await refresh?.future;
            return http.Response(
              jsonEncode({'conversations': rows}),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response(
            jsonEncode({
              'messages': request.url.path.endsWith('/history')
                  ? [
                      {
                        'id': 'u',
                        'role': 'user',
                        'content': '最新的笔记是什么？',
                        'library_search': {
                          'documents': variant.name == 'desktop' ? 1 : 0,
                          'faq': variant.name == 'compact' ? 0 : 2,
                        },
                        'created_at': DateTime.now()
                            .copyWith(hour: 11, minute: 52)
                            .toIso8601String(),
                      },
                      {
                        'id': 'a',
                        'role': 'assistant',
                        'content': '最近更新的是 **项目会议记录**。\n\n记录包含产品方案评审和接口联调两项待办。',
                        if (variant.name == 'desktop')
                          'agent_steps': [
                            {
                              'tool_calls': [
                                {
                                  'id': 'search',
                                  'name': 'mcp_registered_name',
                                  'target': {'tool_name': 'search_library'},
                                  'result': {'success': true, 'output': '项目会议记录'},
                                },
                              ],
                            },
                          ],
                      },
                    ]
                  : transcripts[request.url.pathSegments.last] ?? [],
              'sources': {},
              'mode': 'smart-reasoning',
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final store = AgentConversations(
        service: service,
        workspace: () async => 'workspace',
      );
      addTearDown(store.dispose);
      AgentController controller(AgentConversation row, String workspace) =>
          AgentController(
            chatId: row.id,
            documentName: row.title,
            independent: true,
            collaborative: row.shared,
            workspaceId: () async => workspace,
            service: service,
            internalService: AgentInternalService(
              account: () async => account,
              client: MockClient(
                (_) async => http.Response(
                  '{"unit":"USD","remaining":1,"credits_per_usd":100}',
                  200,
                ),
              ),
            ),
          )..providerConfig =
              const AiProviderConfig(modelName: 'DeepSeek', isInternal: true);
      final capture = GlobalKey();
      Future<void> screenshot(String name) async {
        final output = Platform.environment['PONYNOTES_AGENT_SCREENSHOTS'];
        if (output == null) return;
        await tester.runAsync(() async {
          final image = await (capture.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(output).create(recursive: true);
          await File('$output/$name-${variant.name}.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await tester.pumpWidget(
        RepaintBoundary(
          key: capture,
          child: AppFlowyTheme(
            data: AppFlowyDefaultTheme().light(),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(fontFamily: 'AgentTestFont'),
              builder: (context, child) => WorkspaceAccess(
                roles: (
                  knowledge: variant.name == 'desktop'
                      ? FeatureRole.none
                      : FeatureRole.member,
                  agent: FeatureRole.member,
                  owner: false,
                ),
                child: child!,
              ),
              home: AgentConversationsPage(
                conversations: store,
                controllerFactory: controller,
                initialAttachments: [
                  if (variant.name != 'reference')
                    PlatformFile(
                      name: 'draft.txt',
                      size: 3,
                      bytes: Uint8List.fromList([1, 2, 3]),
                    ),
                ],
                onLegacy: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 310));
      await tester.pumpAndSettle();
      expect(store.error, isNull);
      expect(find.text(firstStarter), findsOneWidget);
      final composer = find.byType(AgentComposer);
      final welcomeTitle = find.text('小马笔记AI，让你的知识触手可及');
      final welcomeTitlePosition = tester.getCenter(welcomeTitle);
      expect(composer, findsOneWidget);
      for (final control in [
        find.byTooltip('上传文件'),
        find.byTooltip('发送消息'),
        find.byType(AiModeButton),
        if (variant.name != 'reference') find.text('draft.txt'),
      ]) {
        expect(
          tester.getRect(composer).contains(tester.getCenter(control)),
          isTrue,
        );
      }
      await screenshot('agent-welcome');
      expect(
        tester.getBottomRight(composer).dy,
        greaterThan(variant.size.height - 90),
      );
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.arrow_upward),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField), '保留输入草稿');
      await tester.tap(find.byTooltip('换一组问题'));
      await tester.pumpAndSettle();
      expect(find.text(firstStarter), findsNothing);
      expect(find.text(refreshedStarter), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '保留输入草稿',
      );
      await tester.tap(find.byType(AiModeButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('agent-mode-quick')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 310));
      await tester.pumpAndSettle();
      expect(find.text(quickStarter), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '保留输入草稿',
      );
      expect(
        find.text('draft.txt'),
        variant.name == 'reference' ? findsNothing : findsOneWidget,
      );
      if (variant.size.width < 820) {
        await tester.tap(find.byTooltip('AI 历史会话'));
        await tester.pumpAndSettle();
      }
      expect(find.text('私有对话'), findsOneWidget);
      expect(find.text('我的AI会话'), findsNothing);
      expect(find.text('全部产物'), findsNothing);
      expect(find.text('旧对话（保留）'), findsNothing);
      await tester.tap(find.text('最新的笔记是什么'));
      await tester.pumpAndSettle();
      if (variant.name == 'compact') {
        await tester.drag(
          find.byKey(const Key('agent-timeline')),
          const Offset(0, 300),
        );
        await tester.pumpAndSettle();
      }
      expect(find.text('最新的笔记是什么？'), findsOneWidget);
      expect(
        find.text(switch (variant.name) {
          'desktop' => '知识库命中：1 条文档片段、2 条问答',
          'compact' => '已检索知识库，未找到相关资料',
          _ => '知识库命中：2 条问答',
        }),
        findsOneWidget,
      );
      expect(find.byType(AgentWorkspace), findsOneWidget);
      expect(
        find.byTooltip('加入知识库'),
        findsOneWidget,
      );
      if (variant.name == 'desktop') {
        expect(find.text('今天 11:52'), findsOneWidget);
        expect(find.text('检索完成'), findsOneWidget);
        final question = find.text('最新的笔记是什么？');
        final copy = find.byTooltip('复制回复');
        expect(tester.getTopRight(question).dx, greaterThan(tester.getTopRight(copy).dx));
        expect(tester.getTopLeft(question).dy, lessThan(tester.getTopLeft(copy).dy));
        expect(find.byTooltip('从此回复创建分支'), findsOneWidget);
        await screenshot('agent-reply-toolbar');
        await tester.tap(find.text('检索完成'));
        await tester.pumpAndSettle();
        expect(find.text('检索知识库'), findsOneWidget);
        await screenshot('agent-library-search');
        await tester.tap(find.text('检索完成'));
        await tester.pumpAndSettle();
        final platform = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        String? copied;
        platform.setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
        addTearDown(() => platform.setMockMethodCallHandler(SystemChannels.platform, null));
        await tester.tap(copy);
        await tester.pumpAndSettle();
        expect(copied, contains('**项目会议记录**'));
        await tester.tap(find.byTooltip('请求信息'));
        await tester.pumpAndSettle();
        expect(find.text('消息 ID  a'), findsOneWidget);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
      }
      expect(welcomeTitle, findsNothing);
      final active =
          tester.widget<AgentWorkspace>(find.byType(AgentWorkspace)).controller;
      expect(active.mode, 'smart-reasoning');
      await tester.enterText(find.byType(TextField), '会话内草稿');
      await tester.tap(find.byType(AiModeButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('agent-mode-quick')));
      await tester.pumpAndSettle();
      expect(active.mode, 'quick-answer');
      expect(active.chatId, 'history');
      expect(active.messages.length, 2);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '会话内草稿',
      );
      active.running = true;
      active.changed();
      await tester.pump();
      await tester.tap(find.byType(AiModeButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const ValueKey('agent-mode-smart')));
      await tester.pump(const Duration(milliseconds: 350));
      expect(active.mode, 'smart-reasoning');
      expect(active.running, true);
      expect(active.chatId, 'history');
      active.running = false;
      active.changed();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await screenshot('independent-conversations');
      if (variant.size.width < 820) {
        await tester.tap(find.byTooltip('AI 历史会话'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('新建对话'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 310));
      await tester.pumpAndSettle();
      expect(created, 1);
      expect(find.byType(AgentComposer), findsOneWidget);
      expect(tester.getCenter(welcomeTitle), welcomeTitlePosition);
      expect(find.text('你可以这样问我'), findsOneWidget);
      await screenshot('agent-new-conversation');
      final suggestion = find.text(inConversationStarter);
      expect(suggestionRequests.last['conversation_id'], store.entries.first.id);
      await tester.ensureVisible(suggestion);
      await tester.tap(suggestion);
      await tester.pumpAndSettle();
      expect(submissions.single['query'], inConversationStarter);
      expect(submissions.single['references'], [
        {'kind': 'file', 'id': 'file'},
      ]);
      expect(find.text('你可以这样问我'), findsNothing);
      expect(store.entries.first.title, '新对话');
      final newConversation =
          tester.widget<AgentWorkspace>(find.byType(AgentWorkspace)).controller;
      expect(newConversation.mode, 'quick-answer');
      expect(newConversation.chatId, store.entries.first.id);
      refresh = Completer<void>();
      newConversation.running = true;
      newConversation.changed();
      newConversation.running = false;
      newConversation.changed();
      await tester.pump();
      expect(store.loading, isTrue);
      final automation = variant.name == 'desktop';
      AgentConversations.requestedPrompt.value = (
        text: '整理摘要',
        files: [],
        automation: automation,
      );
      expect(AgentConversations.requestedPrompt.value, isNotNull);
      refresh.complete();
      await tester.pumpAndSettle();
      expect(AgentConversations.requestedPrompt.value, isNull);
      expect(created, 2);
      expect(store.entries.first.title, '整理摘要');
      if (automation) {
        expect(
          tester.widget<AgentWorkspace>(find.byType(AgentWorkspace)).controller.mode,
          'smart-reasoning',
        );
        expect(registeredTools, contains('create_agent_automation'));
      }
      expect(tester.takeException(), isNull);
      if (variant.size.width < 820) {
        await tester.tap(find.byTooltip('AI 历史会话'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('新建协作对话'));
      await tester.pumpAndSettle();
      expect(created, 3);
      expect(store.entries.first.shared, true);
      expect(
        tester
            .widget<AgentWorkspace>(find.byType(AgentWorkspace))
            .controller
            .collaborative,
        true,
      );
      if (variant.size.width < 820) {
        await tester.tap(find.byTooltip('AI 历史会话'));
        await tester.pumpAndSettle();
      }
      await screenshot('agent-shared-conversation');
      final sharedId = store.entries.first.id;
      final previousShadows = debugDisableShadows;
      try {
        debugDisableShadows = false;
        await tester.tap(find.byTooltip('对话选项').last);
        await tester.pumpAndSettle();
        await screenshot('agent-conversation-menu');
      } finally {
        debugDisableShadows = previousShadows;
      }
      await tester.tap(find.text('删除对话'));
      await tester.pumpAndSettle();
      expect(find.text('删除协作对话？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(rows.first['id'], sharedId);
      await tester.tap(find.byTooltip('对话选项').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.byType(AgentWorkspace), findsNothing);
      await store.load();
      expect(store.entries.any((row) => row.id == sharedId), false);
      if (variant.name == 'desktop') {
        await tester.pump(const Duration(milliseconds: 310));
        await tester.pumpAndSettle();
        // 发送后新建对话会回到默认的智能推理，删除协作对话后应加载该模式的推荐问题。
        await tester.tap(find.text(refreshedStarter));
        await tester.pumpAndSettle();
        expect(created, 4);
        expect(store.entries.first.title, refreshedStarter);
        expect(submissions.last['query'], refreshedStarter);
        expect(submissions.last['references'], [
          {'kind': 'file', 'id': 'file'},
        ]);
        await tester.tap(find.text('最新的笔记是什么'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('从此回复创建分支'));
        await tester.pumpAndSettle();
        expect(forkedId, isNotNull);
        expect(
          tester.widget<AgentWorkspace>(find.byType(AgentWorkspace)).controller.chatId,
          forkedId,
        );
      }
      await AgentController.revokeAll();
      await tester.pumpAndSettle();
      expect(find.text('账号或工作区已切换，请重新打开问 AI'), findsOneWidget);
      expect(find.text('最新的笔记是什么？'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
