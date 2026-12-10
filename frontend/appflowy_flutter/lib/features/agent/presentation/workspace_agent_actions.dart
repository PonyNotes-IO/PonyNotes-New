import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_unsaved_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

import '../application/agent_definition.dart';
import '../application/workspace_agent_catalog.dart';
import 'ai_mode_button.dart';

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
}) async {
  final bloc = context.read<UserWorkspaceBloc>();
  final id = agent?.id.substring('workspace-'.length) ?? const Uuid().v4();
  bool isActive() => isWorkspaceAgentScopeActive(context, catalog.scope);
  if (!isActive()) return false;
  final Future<AgentDefinition?> settings = agent == null
      ? Future.value()
      : catalog
          .request(path: '/$id', isActive: isActive)
          .then(AgentDefinition.fromJson);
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
          return _AgentSettings(
            label: WorkspaceAgentCatalog.groups[group]!,
            agent: snapshot.data,
            save: (settings) async {
              await catalog.request(
                method: 'PUT',
                path: '/$id',
                body: {'visibility': group, ...settings},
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

class _AgentSettings extends StatefulWidget {
  const _AgentSettings({
    required this.label,
    required this.agent,
    required this.save,
  });
  final String label;
  final AgentDefinition? agent;
  final Future<void> Function(Map<String, dynamic>) save;
  @override
  State<_AgentSettings> createState() => _AgentSettingsState();
}

class _AgentSettingsState extends State<_AgentSettings> {
  late String name = widget.agent?.name ?? '';
  late String instructions = widget.agent?.description ?? '';
  late String mode = widget.agent?.mode ?? 'smart-reasoning';
  late String scope = widget.agent?.knowledgeScope ?? 'all';
  late bool multiTurn = widget.agent?.multiTurn ?? true;
  late bool webSearch = widget.agent?.webSearch ?? false;
  bool saving = false;
  String? error;

  Future<void> _save() async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.save({
        'name': name.trim(),
        'instructions': instructions.trim(),
        'mode': mode,
        if (scope != 'selected') 'knowledge_scope': scope,
        'multi_turn': mode == 'smart-reasoning' || multiTurn,
        'web_search': webSearch,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !saving,
        child: AlertDialog(
          scrollable: true,
          title: Text('${widget.agent == null ? '创建' : '编辑'}${widget.label}'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: name,
                  autofocus: true,
                  enabled: !saving,
                  maxLength: 100,
                  decoration: const InputDecoration(labelText: '名称'),
                  onChanged: (v) => setState(() => name = v),
                ),
                TextFormField(
                  initialValue: instructions,
                  enabled: !saving,
                  maxLength: 4000,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(labelText: '智能体指令（选填）'),
                  onChanged: (v) => instructions = v,
                ),
                DropdownButtonFormField<String>(
                  initialValue: mode,
                  decoration: const InputDecoration(labelText: '运行模式'),
                  items: const [
                    DropdownMenuItem(
                      value: 'smart-reasoning',
                      child: Text('智能推理'),
                    ),
                    DropdownMenuItem(
                      value: 'quick-answer',
                      child: Text('快速回答'),
                    ),
                  ],
                  onChanged:
                      saving ? null : (value) => setState(() => mode = value!),
                ),
                DropdownButtonFormField<String>(
                  initialValue: scope,
                  decoration: const InputDecoration(labelText: '知识库范围'),
                  items: [
                    const DropdownMenuItem(value: 'all', child: Text('全部知识库')),
                    const DropdownMenuItem(value: 'none', child: Text('无')),
                    if (widget.agent?.knowledgeScope == 'selected')
                      const DropdownMenuItem(
                        value: 'selected',
                        child: Text('已选知识库'),
                      ),
                  ],
                  onChanged:
                      saving ? null : (value) => setState(() => scope = value!),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('多轮对话'),
                  value: mode == 'smart-reasoning' || multiTurn,
                  onChanged: saving || mode == 'smart-reasoning'
                      ? null
                      : (value) => setState(() {
                            multiTurn = value;
                          }),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('网络搜索'),
                  value: webSearch,
                  onChanged: saving
                      ? null
                      : (value) => setState(() => webSearch = value),
                ),
                if (error != null)
                  Text(
                    error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: saving || name.trim().isEmpty ? null : _save,
              child: const Text('保存'),
            ),
          ],
        ),
      );
}
