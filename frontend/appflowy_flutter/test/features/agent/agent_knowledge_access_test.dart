import 'dart:convert';

import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/features/agent/application/agent_conversations.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/application/agent_reference.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/agent/presentation/agent_conversations_page.dart';
import 'package:appflowy/features/agent/presentation/agent_reference_field.dart';
import 'package:appflowy/features/agent/presentation/agent_workspace.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _base = AgentReference(kind: 'base', id: 'kb', name: '受限资料库');
const _file = AgentReference(kind: 'file', id: 'doc', name: '受限文件');
const _note = AgentReference(kind: 'note', id: 'note', name: '个人笔记');
const _account = AgentCloudAccount(
  baseUrl: 'https://cloud.test',
  accessToken: 'token',
  userId: 'one',
);

class _Fixture {
  bool selected = false;
  bool reject = false;
  int creates = 0;
  final turns = <Map>[];
  late final service = AgentService(
    account: () async => _account,
    client: MockClient((request) async {
      final endpoint = request.url.pathSegments.last;
      if (endpoint == 'tools') return http.Response('{"calls":[]}', 200);
      if (endpoint == 'workspace') {
        if (request.method == 'POST') creates++;
        return http.Response('{"conversations":[]}', 200);
      }
      if (endpoint == 'messages') {
        final turn = jsonDecode(request.body) as Map;
        turns.add(turn);
        if (reject) return http.Response('failed', 503);
        if (turn['dismiss_knowledge'] == true) selected = false;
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
        }),
        200,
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

Widget _app(FeatureRole knowledge, Widget child) => AppFlowyTheme(
      data: AppFlowyDefaultTheme().light(),
      child: WorkspaceAccess(
        roles: (knowledge: knowledge, agent: FeatureRole.member, owner: false),
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets(
      'revocation masks file and library selections without losing notes or drafts',
      (tester) async {
    final f = _Fixture()..selected = true;
    final chat = AgentWorkspace(
      controller: f.controller,
      initialReferences: const [_base, _file, _note],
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
    expect(f.turns.single['references'], [_note.toJson()]);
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

  test('dismissal survives a failed delivery and clears after acceptance', () async {
    final f = _Fixture()
      ..selected = true
      ..reject = true;
    final controller = f.controller..canUseKnowledge = false;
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
    controller.canUseKnowledge = false;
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
