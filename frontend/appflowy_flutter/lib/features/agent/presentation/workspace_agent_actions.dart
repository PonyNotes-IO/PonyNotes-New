import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_unsaved_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

import '../application/agent_definition.dart';
import '../application/workspace_agent_catalog.dart';
import 'ai_mode_button.dart';
import 'workspace_agent_settings_dialog.dart';

WorkspaceAgentScope? workspaceAgentScope(UserWorkspaceBloc bloc) {
  final state = bloc.state;
  final workspace = state.currentWorkspace?.workspaceId;
  if (workspace == null || workspace.isEmpty) return null;
  return (workspace: workspace, user: state.userProfile.id.toString());
}

bool isWorkspaceAgentScopeActive(
  BuildContext context,
  WorkspaceAgentScope scope,
) =>
    context.mounted &&
    workspaceAgentScope(context.read<UserWorkspaceBloc>()) == scope;

bool canManageWorkspaceAgent(
  BuildContext context,
  String group,
  AgentDefinition? agent,
) {
  if (agent != null && !agent.isBuiltin && !agent.canEdit) return false;
  final role =
      context.getInheritedWidgetOfExactType<WorkspaceAccess>()?.roles.agent;
  return role == FeatureRole.admin ||
      (group == 'private' &&
          (agent == null ||
              (agent.privateWorkspaceAgent &&
                  agent.isCreator &&
                  agent.sourceTenantId == null)));
}

Future<bool> showWorkspaceAgentSettings(
  BuildContext context,
  WorkspaceAgentCatalog catalog,
  String group, {
  AgentDefinition? agent,
  String? agentWorkspaceId,
  bool copy = false,
}) async {
  assert(!copy || (agent != null && !agent.isBuiltin));
  final bloc = context.read<UserWorkspaceBloc>();
  final builtin = agent?.isBuiltin == true;
  final sourcePath = agent == null
      ? null
      : builtin
          ? '/builtins/${agent.id}'
          : '/${agent.id.substring('workspace-'.length)}';
  final path =
      copy ? '/${const Uuid().v4()}' : sourcePath ?? '/${const Uuid().v4()}';
  final query = builtin ? '?visibility=$group' : '';
  bool isActive() =>
      isWorkspaceAgentScopeActive(context, catalog.scope) &&
      canManageWorkspaceAgent(context, group, agent);
  bool canUseSharedKnowledge() =>
      context.mounted &&
      context
              .getInheritedWidgetOfExactType<WorkspaceAccess>()
              ?.roles
              .knowledge !=
          FeatureRole.none;
  if (!isActive()) return false;
  final settings = Future.wait([
    if (sourcePath != null)
      catalog.request(path: '$sourcePath$query', isActive: isActive),
    catalog.request(
      path: builtin
          ? '/type-presets'
          : '/type-presets?template_id=${path.substring(1)}',
      isActive: isActive,
    ),
  ]);
  final saved = await showDialog<bool>(
    context: context,
    barrierColor: Theme.of(context).brightness == Brightness.dark
        ? const Color(0x80000000)
        : null,
    builder: (dialogContext) =>
        BlocListener<UserWorkspaceBloc, UserWorkspaceState>(
      bloc: bloc,
      listener: (_, __) {
        if (workspaceAgentScope(bloc) != catalog.scope) {
          final route = ModalRoute.of(dialogContext);
          if (route != null && route.isActive) {
            Navigator.of(dialogContext).removeRoute(route);
          }
        }
      },
      child: FutureBuilder(
        future: settings,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return AlertDialog(
              title: const Text('读取智能体设置失败'),
              content: Text('${snapshot.error}'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('关闭'),
                ),
              ],
            );
          }
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator.adaptive());
          }
          final data = snapshot.requireData;
          return WorkspaceAgentSettingsDialog(
            agent: agent == null ? null : data.first,
            copy: copy,
            scopeLabel:
                builtin ? (group == 'shared' ? '当前工作空间成员' : '仅自己') : null,
            presets: (data.last['items'] as List).cast<Map<String, dynamic>>(),
            loadKnowledgeBases: () async {
              if (group == 'shared' && !canUseSharedKnowledge()) return [];
              final result = await catalog.request(
                path: '/knowledge-bases?visibility=$group',
                isActive: isActive,
              );
              final shared = canUseSharedKnowledge();
              return (result['items'] as List)
                  .cast<Map<String, dynamic>>()
                  .where(
                    (base) => base['visibility'] == 'shared'
                        ? shared
                        : group == 'private' && base['visibility'] == 'private',
                  )
                  .toList();
            },
            loadOptions: (kind, {sandboxId}) async {
              if (kind == 'library-models') {
                return catalog.libraryModelOptions(isActive);
              }
              final query = Uri(
                queryParameters: {
                  if (!builtin) 'template_id': path.substring(1),
                  if (kind == 'chat-models') 'visibility': group,
                  if (sandboxId != null) 'sandbox_config_id': sandboxId,
                },
              ).query;
              final result = await catalog.request(
                path:
                    '/settings-options/$kind${query.isEmpty ? '' : '?$query'}',
                isActive: isActive,
              );
              return (result['items'] as List).cast<Map<String, dynamic>>();
            },
            save: (settings) async {
              await catalog.request(
                method: 'PUT',
                path: path,
                body: {
                  ...settings,
                  'visibility': group,
                  if (agentWorkspaceId != null) 'folder_id': agentWorkspaceId,
                },
                isActive: isActive,
              );
              if (isActive()) catalog.refresh(builtinsOnly: builtin);
            },
          );
        },
      ),
    ),
  );
  return saved == true;
}

Future<void> deleteWorkspaceAgent(
  BuildContext context,
  WorkspaceAgentCatalog catalog,
  AgentDefinition agent,
) async {
  bool isActive() =>
      isWorkspaceAgentScopeActive(context, catalog.scope) &&
      agent.canDelete &&
      !agent.isBuiltin &&
      canManageWorkspaceAgent(context, agent.group, agent);
  if (!isActive()) return;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('删除智能体'),
      content: Text('删除「${agent.name}」及其对应的 WeKnora 智能体？已有对话记录会保留。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('确认删除'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted || !isActive()) {
    return;
  }
  try {
    await catalog.request(
      method: 'DELETE',
      path: '/${agent.id.substring('workspace-'.length)}',
      isActive: isActive,
    );
    if (context.mounted &&
        isWorkspaceAgentScopeActive(context, catalog.scope)) {
      catalog.refresh();
      if (catalog.selectedId == agent.id) catalog.select(null);
    }
  } catch (error) {
    if (context.mounted &&
        isWorkspaceAgentScopeActive(context, catalog.scope)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$error')));
    }
  }
}

Future<void> openWorkspaceAgentConversation(
  BuildContext context,
  WorkspaceAgentCatalog catalog,
  AgentDefinition agent,
) async {
  bool isActive() =>
      isWorkspaceAgentScopeActive(context, catalog.scope) &&
      (agent.isPersonalOrBuiltin ||
          context
                  .getInheritedWidgetOfExactType<WorkspaceAccess>()
                  ?.roles
                  .agent !=
              FeatureRole.none);
  try {
    if (!await CalendarUnsavedGuard.instance.maybeConfirmLeaveAsync(context) ||
        !isActive()) {
      return;
    }
    final chat = await catalog.startConversation(agent, isActive);
    if (chat != null && context.mounted && isActive()) {
      openIndependentAiConversation(context, chat);
    }
  } catch (error) {
    if (context.mounted && isActive()) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$error')));
    }
  }
}
