import 'dart:convert';

import 'package:appflowy/features/agent/application/agent_definition.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/agent/application/workspace_agent_catalog.dart';
import 'package:appflowy/features/agent/presentation/workspace_agents_page.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Workspace extends MockBloc<UserWorkspaceEvent, UserWorkspaceState>
    implements UserWorkspaceBloc {}

void main() {
  testWidgets('revoking shared access keeps personal management and builtins',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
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
    // Simulate a stale response that includes agents from the previous role.
    final service = AgentService(
      account: () async => const AgentCloudAccount(
        baseUrl: 'https://cloud.example',
        accessToken: 'token',
        userId: '0',
      ),
      client: MockClient((request) async {
        final items = [
          AgentDefinition.quick.toJson(),
          for (final group in ['private', 'shared'])
            {
              'id': 'workspace-$group',
              'group': group,
              'name': '$group agent',
              'mode': 'smart-reasoning',
              'is_creator': true,
              'can_edit': true,
              'can_delete': true,
            },
        ];
        return http.Response.bytes(
          utf8.encode(jsonEncode({'items': items})),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final catalog = WorkspaceAgentCatalog(
      (workspace: 'team', user: '0'),
      service,
    )..openDirectory(directoryGroup: 'shared');
    addTearDown(catalog.dispose);
    Future<void> show(FeatureRole role) async {
      await tester.pumpWidget(
        BlocProvider<UserWorkspaceBloc>.value(
          value: workspace,
          child: AppFlowyTheme(
            data: AppFlowyDefaultTheme().light(),
            child: MaterialApp(
              home: WorkspaceAccess(
                roles: (knowledge: FeatureRole.none, agent: role, owner: false),
                child: WorkspaceAgentsPage(catalog: catalog),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await show(FeatureRole.member);
    expect(find.text('shared agent'), findsWidgets);
    expect(find.text('编辑'), findsNothing);
    expect(find.byTooltip('创建智能体'), findsNothing);
    await catalog.toggleFavorite('workspace-shared');
    catalog.select('workspace-shared');
    await tester.pumpAndSettle();

    await show(FeatureRole.none);
    expect(catalog.directoryGroup, 'private');
    expect(find.text('shared agent'), findsNothing);
    expect(find.text('收藏 0'), findsOneWidget);
    expect(find.text('私有智能体'), findsWidgets);
    expect(find.text('private agent'), findsWidgets);
    expect(find.byTooltip('创建智能体'), findsOneWidget);
    expect(find.text('编辑'), findsOneWidget);
    expect(find.byTooltip('删除智能体'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('workspace-agent-card:builtin-quick-answer')),
    );
    await tester.pumpAndSettle();
    expect(find.text('新建对话'), findsOneWidget);
    expect(find.text('编辑'), findsNothing);
    expect(find.byTooltip('删除智能体'), findsNothing);

    await show(FeatureRole.member);
    expect(find.byTooltip('创建智能体'), findsOneWidget);
    catalog.openDirectory(directoryGroup: 'shared');
    await tester.pumpAndSettle();
    expect(find.text('shared agent'), findsWidgets);
    expect(find.text('编辑'), findsNothing);
    await show(FeatureRole.admin);
    expect(find.text('编辑'), findsOneWidget);
  });
}
