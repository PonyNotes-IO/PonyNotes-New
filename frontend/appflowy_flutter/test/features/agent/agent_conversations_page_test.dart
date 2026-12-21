import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:appflowy/features/agent/application/agent_conversations.dart';
import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/features/agent/application/agent_definition.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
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
                  : [],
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
                      ? FeatureRole.admin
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
      expect(store.error, isNull);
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
      await tester.tap(find.text('帮我总结最近的笔记，提炼重点'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '帮我总结最近的笔记，提炼重点',
      );
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.arrow_upward),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byTooltip('换一组问题'));
      await tester.pumpAndSettle();
      expect(find.text('梳理笔记中的关键观点和结论'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '帮我总结最近的笔记，提炼重点',
      );
      await tester.enterText(find.byType(TextField), '保留输入草稿');
      await tester.tap(find.byType(AiModeButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('agent-mode-quick')));
      await tester.pumpAndSettle();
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
        variant.name == 'desktop' ? findsOneWidget : findsNothing,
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
      expect(created, 1);
      expect(find.byType(AgentComposer), findsOneWidget);
      expect(tester.getCenter(welcomeTitle), welcomeTitlePosition);
      expect(find.text('你可以这样问我'), findsOneWidget);
      await screenshot('agent-new-conversation');
      final newConversationInput = tester.widget<TextField>(
        find.byType(TextField),
      );
      final suggestion = find.text('帮我总结最近的笔记，提炼重点');
      await tester.ensureVisible(suggestion);
      await tester.tap(suggestion);
      await tester.pumpAndSettle();
      expect(newConversationInput.controller!.text, '帮我总结最近的笔记，提炼重点');
      expect(newConversationInput.focusNode!.hasFocus, isTrue);
      expect(find.byKey(const Key('agent-timeline')), findsNothing);
      await tester.tap(find.byTooltip('换一组问题'));
      await tester.pumpAndSettle();
      expect(find.text('梳理笔记中的关键观点和结论'), findsOneWidget);
      expect(newConversationInput.controller!.text, '帮我总结最近的笔记，提炼重点');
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
