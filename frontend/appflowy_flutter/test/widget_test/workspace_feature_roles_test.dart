import 'dart:async';
import 'dart:convert';

import 'package:fixnum/fixnum.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/plugins/standalone_ai_chat/presentation/chat_transcript.dart';
import 'package:appflowy/plugins/standalone_ai_chat/presentation/plain_chat_page.dart';

import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/presentation/agent_composer.dart';
import 'package:appflowy/features/agent/presentation/agent_conversations_page.dart';
import 'package:appflowy/features/agent/presentation/agent_welcome.dart';
import 'package:appflowy/features/agent/presentation/ai_mode_button.dart';
import 'package:appflowy/plugins/standalone_ai_chat/presentation/ai_welcome_page.dart';
import 'package:appflowy/plugins/standalone_ai_chat/presentation/widgets/ai_welcome_header.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/plugins/ai_chat/chat_page.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_add_menu.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_cubit.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_page.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/protobuf/dart-ffi/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_agents.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_knowledge_base_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Workspace extends MockBloc<UserWorkspaceEvent, UserWorkspaceState>
    implements UserWorkspaceBloc {}

class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc {
  @override
  void add(TabsEvent event) => fail('Unexpected tab navigation');
}

Widget sidebar(FeatureRoles roles, {bool sectionsOnly = false}) =>
    AppFlowyTheme(
      data: AppFlowyDefaultTheme().light(),
      child: MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: WorkspaceAccess(
            roles: roles,
            child: Column(
              children: [
                const SidebarAgents(),
                const SidebarKnowledgeBaseButton(),
                if (!sectionsOnly) ...const [
                  AiModeButton(agentMode: true),
                  KnowledgeBasePage(category: null, baseId: 'hidden'),
                ],
              ],
            ),
          ),
        ),
      ),
    );

FeatureRoleService service(MockClientHandler handler) => FeatureRoleService(
      client: MockClient(handler),
      account: () async => const AgentCloudAccount(
        baseUrl: 'https://cloud.example',
        accessToken: 'token',
        userId: '11',
      ),
    );

http.Response grants(String workspace, String knowledge, String agent) =>
    http.Response(
      jsonEncode({
        'data': [
          {
            'workspace_id': workspace,
            'uid': '11',
            'knowledge_role': knowledge,
            'agent_role': agent,
          }
        ],
      }),
      200,
    );

void main() {
  test('reads only the active workspace and rejects a stale account', () async {
    var calls = 0;
    final roles = service((request) async {
      calls++;
      expect(request.headers['Authorization'], 'Bearer token');
      expect(request.url.path, '/api/feature-roles');
      return grants('A', 'member', 'none');
    });
    expect(
      await roles.mine('11', 'A'),
      (knowledge: FeatureRole.member, agent: FeatureRole.none, owner: false),
    );
    expect(await roles.mine('11', 'B'), noFeatureAccess);
    await expectLater(roles.mine('12', 'A'), throwsStateError);
    expect(calls, 2);
  });

  test('a save sends only the feature being changed and checks the result',
      () async {
    var allowed = true;
    final roles = service((request) async {
      expect(request.url.path, '/api/feature-roles/A/12');
      expect(request.method, 'PUT');
      expect(jsonDecode(request.body), {'feature': 'agent', 'role': 'admin'});
      return allowed
          ? http.Response('{"data":"admin"}', 200)
          : http.Response('', 403);
    });
    Future<void> update() => roles.update(
          '11',
          'A',
          '12',
          WorkspaceFeature.agent,
          FeatureRole.admin,
        );
    await update();
    allowed = false;
    await expectLater(update(), throwsStateError);
  });

  testWidgets(
      'switching workspace drops slow responses and refresh revokes access',
      (tester) async {
    final lateResponse = Completer<http.Response>();
    var calls = 0;
    var invalidations = 0;
    final roles = service((_) async {
      calls++;
      if (calls == 1) return lateResponse.future;
      if (calls == 2) return grants('B', 'member', 'admin');
      if (calls == 3) return grants('B', 'none', 'member');
      return http.Response('', 403);
    });
    Widget scope(String id) => WorkspaceRoleListener(
          user: '11',
          workspace: id,
          service: roles,
          onKnowledgeChanged: () => invalidations++,
          child: Builder(
            builder: (context) {
              final access = WorkspaceAccess.maybeOf(context)!;
              return Text(
                '${access.knowledge.name}/${access.agent.name}',
                textDirection: TextDirection.ltr,
              );
            },
          ),
        );
    await tester.pumpWidget(scope('A'));
    expect(find.text('none/none'), findsOneWidget);
    await tester.pumpWidget(scope('B'));
    await tester.pump();
    expect(find.text('member/admin'), findsOneWidget);
    lateResponse.complete(grants('A', 'admin', 'admin'));
    await tester.pumpAndSettle();
    expect(find.text('member/admin'), findsOneWidget);
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(find.text('none/member'), findsOneWidget);
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(find.text('none/none'), findsOneWidget);
    expect(invalidations, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  const categories = ['私有知识库', '协作知识库', '私有智能体', '协作智能体'];

  testWidgets('none keeps empty sections without loading or opening content',
      (tester) async {
    await tester.pumpWidget(sidebar(noFeatureAccess));
    await tester.pumpAndSettle();
    for (final name in categories) {
      final button = find.ancestor(
        of: find.text(name),
        matching: find.byType(AFGhostIconTextButton),
      );
      bool expanded() =>
          tester.widget<AFGhostIconTextButton>(button).isExpanded;
      final initial = expanded();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(expanded(), !initial);
      expect(find.text('暂无知识库'), findsNothing);
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(expanded(), initial);
    }
    for (final visible in [false, true]) {
      for (final name in ['知识库', '智能体']) {
        expect(find.text(name), findsOneWidget);
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
      }
      for (final name in categories) {
        expect(find.text(name), visible ? findsOneWidget : findsNothing);
      }
      expect(tester.takeException(), isNull);
    }
    expect(find.text('最爱知识库'), findsNothing);
    expect(find.byIcon(Icons.add), findsNothing);
    expect(find.byType(MenuAnchor), findsNothing);
    expect(find.byType(KnowledgeBaseView), findsNothing);
    expect(find.text('当前没有知识库访问权限'), findsOneWidget);
  });

  testWidgets('grant and revoke each expanded section independently',
      (tester) async {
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
    getIt.registerSingleton<PluginSandbox>(PluginSandbox());
    addTearDown(() => getIt.unregister<PluginSandbox>());
    final tabs = _Tabs();
    final state = TabsState();
    whenListen(tabs, const Stream<TabsState>.empty(), initialState: state);
    addTearDown(tabs.close);
    addTearDown(state.dispose);
    var calls = 0;
    final cubit = KnowledgeBaseCubit(
      KnowledgeBaseService(
        () async => ('https://notes.example/', 'session'),
        client: MockClient((request) async {
          calls++;
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'bases': [
                  {
                    'workspace_id': 'team',
                    'name': 'Cached base',
                    'visibility': 'private',
                  },
                ],
              },
            }),
            200,
          );
        }),
      ),
    );
    addTearDown(cubit.close);
    Future<void> grant(FeatureRole knowledge, FeatureRole agent) async {
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<UserWorkspaceBloc>.value(value: workspace),
            BlocProvider<KnowledgeBaseCubit>.value(value: cubit),
          ],
          child: sidebar(
            (knowledge: knowledge, agent: agent, owner: false),
            sectionsOnly: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('知识库'), findsOneWidget);
      expect(find.text('智能体'), findsOneWidget);
    }

    await grant(FeatureRole.none, FeatureRole.none);
    await tester.tap(find.text('知识库'));
    await tester.pumpAndSettle();
    expect(find.text('私有知识库'), findsNothing);
    await tester.tap(find.text('知识库'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    await grant(FeatureRole.member, FeatureRole.none);
    expect(find.text('Cached base'), findsOneWidget);
    expect(find.text('最爱知识库'), findsOneWidget);
    for (final name in categories) {
      expect(find.text(name), findsOneWidget);
    }
    await grant(FeatureRole.none, FeatureRole.admin);
    expect(cubit.state.hasData, isTrue);
    expect(find.text('Cached base'), findsNothing);
    expect(find.text('最爱知识库'), findsNothing);
    for (final name in ['私有知识库', '协作知识库']) {
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(find.text('Cached base'), findsNothing);
    }
    expect(find.text('私有智能体'), findsOneWidget);
    expect(find.text('协作智能体'), findsOneWidget);
    await grant(FeatureRole.none, FeatureRole.none);
    for (final name in categories) {
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(find.text('Cached base'), findsNothing);
    }
    expect(tester.takeException(), isNull);
    expect(calls, 1);
  });

  for (final width in [1360.0, 320.0]) {
    testWidgets('downgraded Ask AI continues cloud history at width $width',
        (tester) async {
      tester.view.physicalSize = Size(width, 750);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Dispatch.requestProxy = (bytes) async {
        final event = FFIRequest.fromBuffer(bytes).event;
        if (event != 'ReadPrivateViews') throw StateError(event);
        return FFIResponse(
          code: FFIStatusCode.Ok,
          payload: RepeatedViewPB().writeToBuffer(),
        ).writeToBuffer();
      };
      addTearDown(() {
        Dispatch.requestProxy = null;
        UserBackendService.clearCurrentUserProfileCache();
      });
      var failed = true;
      var changed = false;
      final sent = <Map>[];
      var uid = '11';
      final paths = <String>[];
      final history = AgentService(
        account: () async => AgentCloudAccount(
          baseUrl: 'https://cloud.example',
          accessToken: 'token',
          userId: uid,
        ),
        client: MockClient((request) async {
          paths.add('${request.method} ${request.url.path}');
          if (failed) return http.Response('', 503);
          if (request.method == 'POST') {
            sent.add(jsonDecode(utf8.decode(request.bodyBytes)) as Map);
            return http.Response('', 204);
          }
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(
                request.url.query == 'offset=0'
                    ? {
                        'conversations': [
                          {
                            'id': 'a',
                            'title': '成员时的私有对话',
                            'visibility': 'private',
                            'can_delete': false,
                          },
                          {
                            'id': 'b',
                            'title': '原协作聊天',
                            'visibility': 'shared',
                            'can_delete': false,
                          },
                        ],
                      }
                    : {
                        'scope_changed': changed,
                        'knowledge_selected': changed && sent.isEmpty,
                        'agent_selected': changed && sent.isEmpty,
                        'models': [
                          {'id': 'qwen', 'name': '通义千问'},
                        ],
                        'messages': [
                          if (!changed) ...[
                            {'role': 'user', 'content': '过去的问题'},
                            {'role': 'assistant', 'content': '过去的回答'},
                            {'role': 'tool', 'content': '工具数据'},
                          ],
                          for (final msg in sent) ...[
                            {'role': 'user', 'content': msg['query']},
                            {'role': 'assistant', 'content': '普通模型回复'},
                          ],
                        ],
                      },
              ),
            ),
            200,
          );
        }),
      );
      Future<void> show(FeatureRole knowledge) async {
        await tester.pumpWidget(
          AppFlowyTheme(
            data: AppFlowyDefaultTheme().light(),
            child: MaterialApp(
              home: WorkspaceAccess(
                roles: (
                  knowledge: knowledge,
                  agent: FeatureRole.none,
                  owner: false
                ),
                child: PlainChatPage(
                  key: ValueKey((uid, 'test')),
                  userId: Int64.parseInt(uid),
                  workspaceId: 'test',
                  historyService: history,
                  onMessageSent: (_, __, ___, ____, _____, ______) =>
                      fail('should not send'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> drawer() async {
        if (width < 820) {
          await tester.tap(find.byTooltip('AI 历史会话'));
          await tester.pumpAndSettle();
        }
      }

      await show(FeatureRole.member);
      await tester.enterText(find.byType(TextField), '未发草稿');
      await tester.pumpAndSettle();
      await drawer();
      failed = false;
      await tester.tap(find.text('重新加载历史'));
      await tester.pumpAndSettle();
      expect(find.text('原协作聊天'), findsOneWidget);
      expect(find.byTooltip('新建协作对话'), findsNothing);
      await tester.tap(find.text('成员时的私有对话'));
      await tester.pumpAndSettle();
      expect(find.text('过去的问题'), findsOneWidget);
      expect(find.text('过去的回答'), findsOneWidget);
      expect(find.text('只读'), findsNothing);
      expect(find.text('工具数据'), findsNothing);
      expect(find.byTooltip('发送消息'), findsOneWidget);
      await tester.tap(find.byTooltip('返回问 AI'));
      await tester.pumpAndSettle();
      expect(find.text('未发草稿'), findsOneWidget);
      await drawer();
      await tester.tap(find.text('原协作聊天'));
      await tester.pumpAndSettle();
      expect(find.text('过去的回答'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '请继续');
      changed = true;
      await show(FeatureRole.none);
      expect(find.text('过去的回答'), findsNothing);
      expect(find.textContaining('引用内容的访问权限已变化'), findsOneWidget);
      expect(find.text('请继续'), findsOneWidget);
      await tester.tap(find.byTooltip('发送消息'));
      await tester.pumpAndSettle();
      expect(find.textContaining('没有智能体和知识库权限'), findsOneWidget);
      expect(sent, isEmpty);
      await tester.tap(find.byTooltip('取消选中智能体'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('发送消息'));
      await tester.pumpAndSettle();
      expect(find.textContaining('没有知识库权限'), findsOneWidget);
      expect(sent, isEmpty);
      await tester.tap(find.byTooltip('取消选中知识库'));
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
      expect(find.text('请继续'), findsOneWidget);
      await tester.tap(find.byTooltip('发送消息'));
      await tester.pumpAndSettle();
      expect(sent.single['query'], '请继续');
      expect(sent.single['dismiss_agent'], isTrue);
      expect(sent.single['dismiss_knowledge'], isTrue);
      expect(
        sent.single.keys,
        unorderedEquals(
          ['request_id', 'query', 'dismiss_agent', 'dismiss_knowledge'],
        ),
      );
      expect(find.text('普通模型回复'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '不带资源再问');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('发送消息'));
      await tester.pumpAndSettle();
      expect(sent.last.keys, unorderedEquals(['request_id', 'query']));
      const base = 'GET /api/ai/agent/conversations/test';
      expect(paths, [
        '$base/history',
        '$base/history',
        '$base/a/history',
        '$base/b/history',
        '$base/b/history',
        'POST /api/ai/agent/conversations/test/b/history/messages',
        '$base/b/history',
        'POST /api/ai/agent/conversations/test/b/history/messages',
        '$base/b/history',
      ]);
      uid = '12';
      failed = true;
      await show(FeatureRole.none);
      await drawer();
      expect(find.text('成员时的私有对话'), findsNothing);
      expect(find.text('原协作聊天'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ordinary Ask AI keeps the current UI at width $width',
        (tester) async {
      tester.view.physicalSize = Size(width, 750);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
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
      Dispatch.requestProxy = (bytes) async {
        final event = FFIRequest.fromBuffer(bytes).event;
        final result = switch (event) {
          'ReadPrivateViews' => RepeatedViewPB(
              items: [
                ViewPB(
                  id: 'private',
                  name: '我的AI会话',
                  extra: '{"is_space":true}',
                ),
              ],
            ),
          'GetView' => ViewPB(
              id: 'private',
              childViews: [
                ViewPB(id: '1', layout: ViewLayoutPB.Chat, name: '普通历史'),
                ViewPB(
                  id: '2',
                  layout: ViewLayoutPB.Chat,
                  name: '受限历史',
                  extra: '{"ai_mode":"agent"}',
                ),
                ViewPB(
                  id: '3',
                  layout: ViewLayoutPB.Chat,
                  name: '受限历史',
                  extra: '{"ai_engine":"weknora"}',
                ),
              ],
            ),
          'GetUserProfile' =>
            throw StateError('No subscription service in widget tests'),
          _ => throw StateError('Unexpected event: $event'),
        };
        return FFIResponse(
          code: FFIStatusCode.Ok,
          payload: result.writeToBuffer(),
        ).writeToBuffer();
      };
      addTearDown(() {
        Dispatch.requestProxy = null;
        UserBackendService.clearCurrentUserProfileCache();
      });
      final sent = <String>[];
      Future<void> show(FeatureRole knowledge, FeatureRole agent) async {
        await tester.pumpWidget(
          BlocProvider<UserWorkspaceBloc>.value(
            value: workspace,
            child: AppFlowyTheme(
              data: AppFlowyDefaultTheme().light(),
              child: MaterialApp(
                home: WorkspaceAccess(
                  roles: (knowledge: knowledge, agent: agent, owner: false),
                  child: AIWelcomePage(
                    onMessageSent:
                        (text, model, images, thinking, search, library) {
                      expect(model?.name, '通义千问');
                      expect(library, text == '授权检索');
                      sent.add(text);
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AgentWelcome), findsOneWidget);
        expect(find.byType(AgentComposer), findsOneWidget);
        expect(find.byType(AIWelcomeHeader), findsNothing);
        expect(tester.takeException(), isNull);
      }

      await show(FeatureRole.none, FeatureRole.none);
      expect(find.byType(AgentConversationsPage), findsNothing);
      expect(find.byType(AiModeButton), findsNothing);
      expect(find.text('从知识库中查找相关资料'), findsNothing);
      expect(find.text('知识库检索'), findsNothing);
      if (width < 820) {
        await tester.tap(find.byTooltip('AI 历史会话'));
        await tester.pumpAndSettle();
      }
      expect(find.text('私有对话'), findsOneWidget);
      expect(find.text('普通历史'), findsOneWidget);
      expect(find.text('受限历史'), findsNothing);
      expect(find.text('协作对话'), findsOneWidget);
      expect(find.byTooltip('新建协作对话'), findsNothing);
      expect(find.text('旧对话（保留）'), findsNothing);
      if (width < 820) {
        await tester.tap(find.byTooltip('新建对话'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('选择模型'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('通义千问'));
      await tester.pumpAndSettle();
      expect(find.text('通义千问'), findsOneWidget);
      const question = '帮我总结最近的笔记，提炼重点';
      await tester.tap(find.text(question));
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        question,
      );
      await tester.tap(find.byTooltip('发送消息'));
      await tester.pumpAndSettle();
      expect(sent, [question]);
      await show(FeatureRole.member, FeatureRole.none);
      expect(find.text('知识库检索'), findsOneWidget);
      await tester.tap(find.text('知识库检索'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), '授权检索');
      await tester.pump();
      await tester.tap(find.byTooltip('发送消息'));
      await tester.pumpAndSettle();
      await show(FeatureRole.none, FeatureRole.none);
      await tester.enterText(find.byType(TextField), '普通问题');
      await tester.pump();
      await tester.tap(find.byTooltip('发送消息'));
      await tester.pumpAndSettle();
      expect(sent, [question, '授权检索', '普通问题']);
      await show(FeatureRole.none, FeatureRole.member);
      expect(find.byType(AgentConversationsPage), findsOneWidget);
      await show(FeatureRole.none, FeatureRole.none);
      expect(find.byType(AgentConversationsPage), findsNothing);
      expect(find.byType(AiModeButton), findsNothing);
    });
  }

  testWidgets(
      'ordinary continuation checks only revoked selections and keeps a failed draft',
      (tester) async {
    final submissions = <Map<String, dynamic>>[];
    await tester.pumpWidget(
      AppFlowyTheme(
        data: AppFlowyDefaultTheme().light(),
        child: MaterialApp(
          home: Scaffold(
            body: ChatTranscript(
              title: '历史对话',
              knowledgeAllowed: true,
              onBack: () {},
              load: () async => {
                'messages': [],
                'agent_selected': submissions.isEmpty,
                'knowledge_selected': submissions.isEmpty,
                'knowledge_blocked': false,
              },
              send: (data) async {
                submissions.add(data);
                if (submissions.length == 1) throw StateError('offline');
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '继续普通问答');
    await tester.pumpAndSettle();
    Future<void> send() async {
      await tester.tap(find.byTooltip('发送消息'));
      await tester.pumpAndSettle();
    }

    await send();
    expect(submissions, isEmpty);
    expect(find.textContaining('没有智能体权限'), findsOneWidget);
    expect(find.byTooltip('取消选中知识库'), findsNothing);
    await tester.tap(find.byTooltip('取消选中智能体'));
    await tester.pumpAndSettle();
    expect(submissions, isEmpty);
    await send();
    expect(find.text('继续普通问答'), findsOneWidget);
    expect(find.textContaining('草稿已保留'), findsOneWidget);
    await send();
    expect(submissions, hasLength(2));
    expect(submissions.first, submissions.last);
    expect(submissions.last['dismiss_agent'], isTrue);
    expect(submissions.last.containsKey('dismiss_knowledge'), isFalse);
    expect(find.text('继续普通问答'), findsNothing);
  });

  testWidgets('revocation blocks note-backed agent chat before connecting',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceAccess(
          roles: noFeatureAccess,
          child: AIChatPage(
            view: ViewPB(id: 'blocked', extra: '{"ai_mode":"agent"}'),
            userProfile: UserProfilePB(),
            onDeleted: () {},
          ),
        ),
      ),
    );
    expect(find.text('当前没有智能体访问权限'), findsOneWidget);
  });

  testWidgets('readers have no add or import menu', (tester) async {
    await tester.pumpWidget(
      KnowledgeBaseAddMenu(
        canManage: false,
        canAddContent: false,
        onAddContent: (_) => fail('unexpected content change'),
        onImportWebPage: () => fail('unexpected import'),
        onLinkDataSource: () => fail('unexpected link'),
      ),
    );
    expect(find.byType(PopupMenuButton<String>), findsNothing);
  });
}
