import 'dart:convert';

import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/features/agent/application/agent_conversations.dart';
import 'package:appflowy/features/agent/application/agent_definition.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/application/agent_reference.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/agent/presentation/agent_conversations_page.dart';
import 'package:appflowy/features/agent/presentation/agent_model_settings.dart';
import 'package:appflowy/features/agent/presentation/agent_reference_field.dart';
import 'package:appflowy/features/agent/presentation/agent_workspace.dart';
import 'package:appflowy/features/agent/presentation/ai_mode_button.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _base = AgentReference(kind: 'base', id: 'kb', name: '受限资料库');
const _file = AgentReference(kind: 'file', id: 'doc', name: '受限文件');
const _note = AgentReference(kind: 'note', id: 'note', name: '个人笔记');
const _privateAgent = AgentDefinition(
  id: 'workspace-private',
  name: '受限智能体',
  mode: 'smart-reasoning',
  group: 'private',
);
const _sharedAgent = AgentDefinition(
  id: 'workspace-shared',
  name: '协作助手',
  group: 'shared',
  mode: 'smart-reasoning',
);
const _personalBase = AgentReference(
    kind: 'base', id: 'private', name: '本人资料库', visibility: 'private');
const _personalFile = AgentReference(
    kind: 'file', id: 'personal-doc', name: '本人文件', visibility: 'private');
const _account = AgentCloudAccount(
  baseUrl: 'https://cloud.test',
  accessToken: 'token',
  userId: 'one',
);

class _Fixture {
  bool selected = false;
  bool agentSelected = false;
  AgentDefinition? savedAgent;
  bool? sharedKnowledge;
  int catalogs = 0;
  final tools = <String>{};
  bool reject = false;
  int creates = 0;
  final turns = <Map>[];
  late final service = AgentService(
    account: () async => _account,
    client: MockClient((request) async {
      final endpoint = request.url.pathSegments.last;
      if (endpoint == 'tools') {
        if (request.method == 'POST') {
          final payload = jsonDecode(request.body) as Map;
          for (final tool in (payload['tools'] as List).cast<Map>()) {
            tools.add(tool['name'] as String);
          }
        }
        return http.Response('{"calls":[]}', 200);
      }
      if (endpoint == 'references') {
        return http.Response(
            jsonEncode({
              'items': [
                for (final item in [
                  _personalBase,
                  _personalFile,
                  _base,
                  _file,
                  _note
                ])
                  {
                    ...item.toJson(),
                    'visibility': item.visibility ?? 'shared',
                    'name': item.id,
                    'space_name': 'space',
                    'knowledge_ids': ['doc'],
                  },
              ],
            }),
            200);
      }
      if (endpoint == 'agents') {
        catalogs++;
        return http.Response.bytes(
            utf8.encode(jsonEncode({
              'items': [
                AgentDefinition.quick.toJson(),
                AgentDefinition.smartReasoning.toJson(),
                _privateAgent.toJson(),
                _sharedAgent.toJson()
              ]
            })),
            200,
            headers: {'content-type': 'application/json'});
      }
      if (endpoint == 'suggested-questions') {
        final body = jsonDecode(request.body) as Map;
        final agent = body['agent'] as Map;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'items': [
                if (agent['id'] == _privateAgent.id)
                  {'question': '个人开场白', 'source': 'agent_config'},
                if (agent['id'] == _sharedAgent.id)
                  {'question': '协作开场白', 'source': 'agent_config'},
              ],
            }),
          ),
          200,
        );
      }
      if (endpoint == 'workspace') {
        if (request.method == 'POST') creates++;
        return http.Response('{"conversations":[]}', 200);
      }
      if (endpoint == 'messages') {
        expect(
          request.url.path,
          '/api/ai/agent/conversations/workspace/history/messages',
        );
        final turn = jsonDecode(request.body) as Map;
        turns.add(turn);
        if (reject) return http.Response('failed', 503);
        if (turn['dismiss_knowledge'] == true) selected = false;
        if (turn['dismiss_agent'] == true) agentSelected = false;
        return http.Response(
          'data: {"response_type":"scope","data":{"sources":{}}}\n\n'
          'data: {"response_type":"complete"}\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }
      return http.Response(
        jsonEncode({
          'messages': [],
          'sources': {},
          'knowledge_selected': selected,
          'agent_selected': agentSelected,
          if (savedAgent != null) 'selected_agent': savedAgent!.toJson(),
          if (sharedKnowledge != null)
            'knowledge_shared_selected': sharedKnowledge,
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }),
  );
  late final controller = AgentController(
    chatId: 'history',
    independent: true,
    service: service,
    workspaceId: () async => 'workspace',
    internalService: AgentInternalService(
      account: () async => _account,
      client: MockClient(
        (_) async => http.Response(
          '{"unit":"USD","remaining":1,"credits_per_usd":100}',
          200,
        ),
      ),
    ),
  )..providerConfig =
      const AiProviderConfig(modelName: 'test', isInternal: true);
}

Widget _app(
  FeatureRole knowledge,
  Widget child, {
  FeatureRole agent = FeatureRole.member,
}) =>
    AppFlowyTheme(
      data: AppFlowyDefaultTheme().light(),
      child: WorkspaceAccess(
        roles: (knowledge: knowledge, agent: agent, owner: false),
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test(
      'revoking shared knowledge keeps private references and accessible notes',
      () async {
    final controller = _Fixture().controller;
    addTearDown(controller.dispose);
    expect(await controller.loadReferences(), hasLength(5));
    controller.canUseSharedKnowledge = false;
    expect((await controller.loadReferences()).map((item) => item.key),
        [_personalBase.key, _personalFile.key, _note.key]);
  });

  testWidgets(
      'revoked history selections require separate explicit dismissal and keep Agent tools',
      (tester) async {
    final f = _Fixture()
      ..agentSelected = true
      ..selected = true;
    await tester.pumpWidget(
      _app(
        FeatureRole.none,
        AgentWorkspace(
          controller: f.controller,
          initialReferences: const [_note],
          initialAttachments: [
            PlatformFile(
              name: 'own.txt',
              size: 1,
              bytes: Uint8List.fromList([97]),
            ),
          ],
        ),
        agent: FeatureRole.none,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AgentModelSettingsButton), findsOneWidget);
    expect(find.byTooltip('添加图片或文件'), findsOneWidget);
    expect(find.byTooltip('对话设置'), findsOneWidget);
    expect(find.byType(AiModeButton), findsOneWidget);
    expect((await f.controller.loadAgents()).map((a) => a.id),
        ['builtin-quick-answer', 'builtin-smart-reasoning', _privateAgent.id]);
    expect(f.catalogs, 1);
    expect(() => f.controller.configureAgent(_sharedAgent), throwsStateError);
    expect(find.text('智能推理'), findsOneWidget);
    expect(find.text('快速问答'), findsNothing);
    expect(find.byTooltip('选择智能体'), findsOneWidget);
    expect(find.byTooltip('引用知识库、文件或笔记'), findsOneWidget);
    expect(find.text('智能体（无权限）'), findsOneWidget);
    expect(find.text('知识库（无权限）'), findsOneWidget);
    expect(f.tools, contains('search_notes'));
    await tester.enterText(find.byType(TextField), '保留草稿和附件');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(f.turns, isEmpty);
    expect(find.text(AgentController.agentDenied), findsOneWidget);
    await tester.tap(find.byTooltip('取消选择智能体'));
    await tester.pumpAndSettle();
    expect(find.text('智能体（无权限）'), findsNothing);
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.text(AgentController.knowledgeDenied), findsOneWidget);
    expect(f.turns, isEmpty);
    await tester.tap(find.byTooltip('取消选择知识库'));
    await tester.pumpAndSettle();
    expect(f.turns, isEmpty);
    expect(find.text('保留草稿和附件'), findsOneWidget);
    expect(find.text('own.txt'), findsOneWidget);
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    final sent = f.turns.single;
    expect(sent['dismiss_agent'], isTrue);
    expect(sent['dismiss_knowledge'], isTrue);
    expect(sent.containsKey('agent'), isFalse);
    expect(sent['mode'], 'smart-reasoning');
    expect(sent['model']['model_name'], 'test');
    expect(sent['query'], '保留草稿和附件');
    expect(sent['references'], [_note.toJson()]);
    expect((sent['attachments'] as List).single['file_name'], 'own.txt');
    await tester.pumpWidget(const SizedBox.shrink());
    await f.controller.disconnect();
    f.controller.dispose();
  });

  testWidgets(
      'revoking a selected workspace agent hides its name and suggestions without removing knowledge access',
      (tester) async {
    final f = _Fixture();
    final store = AgentConversations(
      service: f.service,
      workspace: () async => 'workspace',
    );
    final page = AgentConversationsPage(conversations: store);
    await tester.pumpWidget(_app(FeatureRole.member, page));
    await tester.pumpAndSettle();
    tester
        .widget<AiModeButton>(find.byType(AiModeButton))
        .onAgentSelected!(_sharedAgent);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pumpAndSettle();
    expect(find.text(_sharedAgent.name), findsOneWidget);
    expect(find.text('协作开场白'), findsOneWidget);
    tester
        .widget<AgentReferenceField>(find.byType(AgentReferenceField))
        .onChanged([_base]);
    await tester.enterText(find.byType(TextField), '这份草稿要保留');
    await tester
        .pumpWidget(_app(FeatureRole.member, page, agent: FeatureRole.none));
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pumpAndSettle();
    expect(find.text(_sharedAgent.name), findsNothing);
    expect(find.text('协作开场白'), findsNothing);
    expect(find.text(_base.name), findsOneWidget);
    expect(find.text('智能体（无权限）'), findsOneWidget);
    await tester.tap(find.byTooltip('发送消息'));
    await tester.pumpAndSettle();
    expect(find.text(AgentController.agentDenied), findsOneWidget);
    expect(f.creates, 0);
    await tester.tap(find.byTooltip('取消选择智能体'));
    await tester.pumpAndSettle();
    expect(f.creates, 0);
    expect(find.text('这份草稿要保留'), findsOneWidget);
    expect(find.text(_base.name), findsOneWidget);
    expect(find.text(AgentController.agentDenied), findsNothing);
    expect(f.catalogs, 0);
    expect(find.text(_sharedAgent.name), findsNothing);
    expect(find.text('智能推理'), findsOneWidget);
    expect(find.text('快速问答'), findsNothing);
    expect(find.byTooltip('选择智能体'), findsOneWidget);
    expect(find.byType(AgentModelSettingsButton), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });

  testWidgets(
      'revoking collaboration keeps built-in quick answer and the draft',
      (tester) async {
    final f = _Fixture();
    final chat = AgentWorkspace(controller: f.controller);
    await tester.pumpWidget(_app(FeatureRole.member, chat));
    await tester.pumpAndSettle();
    f.controller.configureAgent(AgentDefinition.quick);
    await tester.pumpAndSettle();
    expect(find.text('快速问答'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '继续处理笔记');
    await tester.pumpWidget(
      _app(FeatureRole.none, chat, agent: FeatureRole.none),
    );
    await tester.pumpAndSettle();
    expect(find.text('快速问答'), findsOneWidget);
    expect(find.text('智能体（无权限）'), findsNothing);
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(f.turns.single['query'], '继续处理笔记');
    expect(f.turns.single['mode'], 'quick-answer');
    expect(f.turns.single['agent']['id'], AgentDefinition.quick.id);
    await tester.pumpWidget(const SizedBox.shrink());
    await f.controller.disconnect();
    f.controller.dispose();
  });

  test(
      'allowed knowledge remains usable with no agent role, including after retry',
      () async {
    final f = _Fixture()
      ..selected = true
      ..agentSelected = true
      ..reject = true;
    final controller = f.controller..canUseSharedAgents = false;
    expect(await controller.send('未取消智能体'), isFalse);
    expect(f.turns, isEmpty);
    controller.dismissUnavailableAgent();
    expect(
      await controller.send('带上知识库', contextReferences: const [_base]),
      isFalse,
    );
    expect(f.turns.single['dismiss_agent'], isTrue);
    f.reject = false;
    expect(await controller.retryUpload(), isTrue);
    expect(f.turns.last['dismiss_agent'], isTrue);
    expect(f.turns.last.containsKey('dismiss_knowledge'), isFalse);
    expect(f.turns.last['references'], [_base.toJson()]);
    await Future<void>.delayed(Duration.zero);
    expect(await controller.send('继续'), isTrue);
    expect(f.turns.last.containsKey('dismiss_agent'), isFalse);
    await controller.disconnect();
    controller.dispose();
  });

  testWidgets(
      'revocation masks file and library selections without losing notes or drafts',
      (tester) async {
    final f = _Fixture()..selected = true;
    final chat = AgentWorkspace(
      controller: f.controller,
      initialReferences: const [
        _base,
        _file,
        _note,
        _personalBase,
        _personalFile
      ],
    );
    await tester.pumpWidget(_app(FeatureRole.member, chat));
    await tester.pumpAndSettle();
    expect(find.text(_base.name), findsOneWidget);
    await tester.enterText(find.byType(TextField), '保留这份草稿');
    await tester.pumpWidget(_app(FeatureRole.none, chat));
    await tester.pumpAndSettle();
    expect(find.text(_base.name), findsNothing);
    expect(find.text(_file.name), findsNothing);
    expect(find.text(_note.name), findsOneWidget);
    expect(find.text('知识库（无权限）'), findsOneWidget);
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.text(AgentController.knowledgeDenied), findsOneWidget);
    expect(find.text('保留这份草稿'), findsOneWidget);
    expect(f.turns, isEmpty);
    await tester.tap(find.byTooltip('取消选择知识库'));
    await tester.pumpAndSettle();
    expect(find.text('知识库（无权限）'), findsNothing);
    expect(find.text(_note.name), findsOneWidget);
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(f.turns.single['dismiss_knowledge'], isTrue);
    expect(f.turns.single['references'],
        [_note.toJson(), _personalBase.toJson(), _personalFile.toJson()]);
    expect(f.turns.single['query'], '保留这份草稿');
    await tester.enterText(find.byType(TextField), '继续聊天');
    await tester.pumpAndSettle();
    expect(f.controller.error, isNull);
    expect(f.controller.submitting, isFalse);
    expect(f.controller.running, isFalse);
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(f.controller.error, isNull);
    expect(f.turns, hasLength(2));
    expect(f.turns.last.containsKey('dismiss_knowledge'), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await f.controller.disconnect();
    f.controller.dispose();
  });

  testWidgets(
      'history selection blocks automatic first send without explicit references',
      (tester) async {
    final f = _Fixture()..selected = true;
    await tester.pumpWidget(
      _app(
        FeatureRole.none,
        AgentWorkspace(
          controller: f.controller,
          initialMessage: '自动发送',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(f.turns, isEmpty);
    expect(find.text('自动发送'), findsOneWidget);
    expect(find.text('知识库（无权限）'), findsOneWidget);
    expect(f.controller.error, AgentController.knowledgeDenied);
    await tester.pumpWidget(const SizedBox.shrink());
    await f.controller.disconnect();
    f.controller.dispose();
  });

  testWidgets('revoked welcome draft cannot create a conversation',
      (tester) async {
    final f = _Fixture();
    final store = AgentConversations(
      service: f.service,
      workspace: () async => 'workspace',
    );
    final page = AgentConversationsPage(conversations: store);
    await tester.pumpWidget(_app(FeatureRole.member, page));
    await tester.pumpAndSettle();
    tester
        .widget<AgentReferenceField>(find.byType(AgentReferenceField))
        .onChanged([_file, _note]);
    await tester.enterText(find.byType(TextField), '草稿');
    await tester.pumpWidget(_app(FeatureRole.none, page));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('发送消息'));
    await tester.pumpAndSettle();
    expect(f.creates, 0);
    expect(find.text('草稿'), findsOneWidget);
    expect(find.text(AgentController.knowledgeDenied), findsOneWidget);
    expect(find.text(_file.name), findsNothing);
    await tester.tap(find.byTooltip('取消选择知识库'));
    await tester.pumpAndSettle();
    expect(find.text(_note.name), findsOneWidget);
    expect(find.text(AgentController.knowledgeDenied), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });

  test('private and builtin history continue without dismissals at none',
      () async {
    for (final selected in [
      _privateAgent,
      AgentDefinition.smartReasoning,
      AgentDefinition.builtins.last
    ]) {
      final f = _Fixture()
        ..selected = true
        ..sharedKnowledge = false
        ..agentSelected = true
        ..savedAgent = selected;
      final controller = f.controller
        ..canUseSharedAgents = false
        ..canUseSharedKnowledge = false;
      expect(
          await controller.send('个人资料',
              contextReferences: const [_personalBase, _personalFile]),
          isTrue,
          reason: '${selected.id}: ${controller.error}');
      expect(f.turns.single['agent']['id'], selected.id);
      expect(f.turns.single.containsKey('dismiss_agent'), isFalse);
      expect(f.turns.single.containsKey('dismiss_knowledge'), isFalse);
      await controller.disconnect();
      controller.dispose();
    }
  });

  testWidgets(
      'picker keeps builtins and personal agents and removes shared choices after revocation',
      (tester) async {
    final f = _Fixture();
    final store = AgentConversations(
        service: f.service, workspace: () async => 'workspace');
    final page = AgentConversationsPage(conversations: store);
    await tester.pumpWidget(_app(FeatureRole.member, page));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('选择智能体'));
    await tester.pumpAndSettle();
    expect(find.text(_sharedAgent.name), findsWidgets);
    await tester
        .pumpWidget(_app(FeatureRole.none, page, agent: FeatureRole.none));
    await tester.pumpAndSettle();
    expect(find.text('协作智能体'), findsNothing);
    expect(find.text(_sharedAgent.name), findsNothing);
    expect(find.text('配置智能体'), findsNothing);
    expect(find.text('快速问答'), findsWidgets);
    await tester.tap(find.text(_privateAgent.name).first);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pumpAndSettle();
    expect(find.text(_privateAgent.name), findsOneWidget);
    expect(find.text('个人开场白'), findsOneWidget);
    expect(find.text('智能体（无权限）'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });

  test('dismissal survives a failed delivery and clears after acceptance',
      () async {
    final f = _Fixture()
      ..selected = true
      ..reject = true;
    final controller = f.controller..canUseSharedKnowledge = false;
    expect(await controller.send('禁止发送'), isFalse);
    expect(f.turns, isEmpty);
    controller.dismissUnavailableKnowledge();
    expect(await controller.send('发送失败'), isFalse);
    expect(f.turns.single['dismiss_knowledge'], isTrue);
    f.reject = false;
    expect(await controller.retryUpload(), isTrue);
    expect(f.turns.last['dismiss_knowledge'], isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(await controller.send('继续聊天'), isTrue);
    expect(f.turns.last.containsKey('dismiss_knowledge'), isFalse);
    await controller.disconnect();
    controller.dispose();
  });

  test(
      'upload retry respects revocation and only retries selected notes after removal',
      () async {
    final f = _Fixture()..reject = true;
    final controller = f.controller;
    expect(
      await controller.send(
        '文件',
        contextReferences: const [_base, _note],
        attachments: [
          {'file_name': 'own.txt', 'file_size': 1, 'data': 'YQ=='},
        ],
      ),
      isFalse,
    );
    controller.canUseSharedKnowledge = false;
    f.reject = false;
    expect(await controller.retryUpload(), isFalse);
    expect(controller.canRetryUpload, isTrue);
    expect(f.turns, hasLength(1));
    controller.dismissUnavailableKnowledge();
    expect(await controller.retryUpload(), isTrue);
    expect(f.turns, hasLength(2));
    expect(f.turns.last.containsKey('dismiss_knowledge'), isFalse);
    expect(f.turns.last['references'], [_note.toJson()]);
    await controller.disconnect();
    controller.dispose();
  });
}
