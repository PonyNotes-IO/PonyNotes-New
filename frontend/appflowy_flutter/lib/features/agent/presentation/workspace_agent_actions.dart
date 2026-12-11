import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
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

Future<bool> showWorkspaceAgentSettings(
  BuildContext context,
  WorkspaceAgentCatalog catalog,
  String group, {
  AgentDefinition? agent,
  String? agentWorkspaceId,
}) async {
  final bloc = context.read<UserWorkspaceBloc>();
  final id = agent?.id.substring('workspace-'.length) ?? const Uuid().v4();
  bool isActive() => isWorkspaceAgentScopeActive(context, catalog.scope);
  if (!isActive()) return false;
  final settings = Future.wait([
    if (agent != null) catalog.request(path: '/$id', isActive: isActive),
    catalog.request(path: '/type-presets', isActive: isActive),
  ]);
  final saved = await showDialog<bool>(
    context: context,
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
            presets: (data.last['items'] as List).cast<Map<String, dynamic>>(),
            loadKnowledgeBases: () async {
              final result = await catalog.request(
                path: '/knowledge-bases',
                isActive: isActive,
              );
              return (result['items'] as List).cast<Map<String, dynamic>>();
            },
            loadOptions: (kind, {sandboxId}) async {
              final query = sandboxId == null
                  ? ''
                  : '?sandbox_config_id=${Uri.encodeQueryComponent(sandboxId)}';
              final result = await catalog.request(
                path: '/settings-options/$kind$query',
                isActive: isActive,
              );
              return (result['items'] as List).cast<Map<String, dynamic>>();
            },
            save: (settings) async {
              await catalog.request(
                method: 'PUT',
                path: '/$id',
                body: {
                  'visibility': group,
                  if (agentWorkspaceId != null) 'folder_id': agentWorkspaceId,
                  ...settings,
                },
                isActive: isActive,
              );
              if (isActive()) catalog.refresh();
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
  if (confirmed != true ||
      !context.mounted ||
      !isWorkspaceAgentScopeActive(context, catalog.scope)) {
    return;
  }
  try {
    await catalog.request(
      method: 'DELETE',
      path: '/${agent.id.substring('workspace-'.length)}',
      isActive: () => isWorkspaceAgentScopeActive(context, catalog.scope),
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
  bool isActive() => isWorkspaceAgentScopeActive(context, catalog.scope);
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
