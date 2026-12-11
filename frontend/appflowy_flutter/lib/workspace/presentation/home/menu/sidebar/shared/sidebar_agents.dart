import 'package:appflowy/features/agent/application/agent_definition.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/agent/application/workspace_agent_catalog.dart';
import 'package:appflowy/features/agent/presentation/workspace_agent_actions.dart';
import 'package:appflowy/features/agent/presentation/workspace_agents_plugin.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_unsaved_guard.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/widgets/dialog_v2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'sidebar_entry_style.dart';

class SidebarAgents extends StatefulWidget {
  const SidebarAgents({super.key, this.service});
  final AgentService? service;

  @override
  State<SidebarAgents> createState() => _SidebarAgentsState();
}

class _SidebarAgentsState extends State<SidebarAgents> {
  late final service = widget.service ?? AgentService();
  WorkspaceAgentCatalog? _catalog;
  bool expanded = false;

  WorkspaceAgentsPlugin? _findPlugin(
    TabsBloc? tabs,
    WorkspaceAgentScope scope,
  ) =>
      tabs?.state.pageManagers
          .map((manager) => manager.plugin)
          .whereType<WorkspaceAgentsPlugin>()
          .where((plugin) => plugin.catalog.scope == scope)
          .firstOrNull;

  Future<void> _show(
    WorkspaceAgentCatalog catalog, {
    String? agentId,
    AgentWorkspaceEntry? agentWorkspace,
  }) async {
    final tabs = context.read<TabsBloc?>();
    if (tabs == null ||
        !await CalendarUnsavedGuard.instance.maybeConfirmLeaveAsync(context) ||
        !mounted ||
        !isWorkspaceAgentScopeActive(context, catalog.scope)) {
      return;
    }
    final plugin =
        _findPlugin(tabs, catalog.scope) ?? WorkspaceAgentsPlugin(catalog);
    plugin.catalog.openDirectory(
      agentId: agentId,
      agentWorkspace: agentWorkspace,
    );
    tabs.add(TabsEvent.openPlugin(plugin: plugin, setLatest: false));
  }

  @override
  Widget build(BuildContext context) {
    final scope = context.select(workspaceAgentScope);
    if (_catalog?.scope != scope) {
      _catalog = scope == null
          ? null
          : _findPlugin(context.read<TabsBloc?>(), scope)?.catalog ??
              WorkspaceAgentCatalog(scope, service);
    }
    final catalog = _catalog;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: catalog == null
                    ? null
                    : () {
                        if (!expanded) setState(() => expanded = true);
                        _show(catalog);
                      },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                  child: Text('智能体', style: sidebarTextStyle(context)),
                ),
              ),
            ),
            if (catalog != null)
              _action(
                expanded ? '折叠智能体' : '展开智能体',
                expanded ? Icons.expand_more : Icons.chevron_right,
                () => setState(() => expanded = !expanded),
              ),
          ],
        ),
        if (expanded && catalog != null)
          _SidebarAgentDirectory(
            key: ValueKey(catalog.scope),
            catalog: catalog,
            onSelect: (agent, workspace) =>
                _show(catalog, agentId: agent.id, agentWorkspace: workspace),
            onWorkspace: (workspace) =>
                _show(catalog, agentWorkspace: workspace),
          ),
      ],
    );
  }
}

class _SidebarAgentDirectory extends StatefulWidget {
  const _SidebarAgentDirectory({
    super.key,
    required this.catalog,
    required this.onSelect,
    required this.onWorkspace,
  });
  final WorkspaceAgentCatalog catalog;
  final void Function(AgentDefinition, AgentWorkspaceEntry?) onSelect;
  final ValueChanged<AgentWorkspaceEntry> onWorkspace;

  @override
  State<_SidebarAgentDirectory> createState() => _SidebarAgentDirectoryState();
}

class _SidebarAgentDirectoryState extends State<_SidebarAgentDirectory> {
  final expanded = {'private', 'shared'};
  WorkspaceAgentCatalog get catalog => widget.catalog;

  Future<void> _createWorkspace(String group, String label) async {
    final name = await showAFTextFieldDialog(
      context: context,
      title: '创建$label工作区',
      initialValue: '',
      hintText: '工作区名称',
      maxLength: 100,
    );
    bool isActive() =>
        mounted && isWorkspaceAgentScopeActive(context, catalog.scope);
    if (name == null || !isActive()) return;
    try {
      final workspace =
          await catalog.createAgentWorkspace(group, name, isActive);
      if (!isActive()) return;
      setState(() => expanded.add(group));
      widget.onWorkspace(workspace);
    } catch (error) {
      if (mounted && isWorkspaceAgentScopeActive(context, catalog.scope)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('创建智能体工作区失败：$error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: catalog,
        builder: (context, _) => FutureBuilder(
          future: catalog.directory,
          builder: (context, snapshot) {
            final ready = snapshot.connectionState == ConnectionState.done &&
                snapshot.hasData;
            final agents = snapshot.data?.agents ?? const <AgentDefinition>[];
            final workspaces =
                snapshot.data?.workspaces ?? const <AgentWorkspaceEntry>[];
            final rootAgents =
                agents.where((agent) => agent.agentWorkspaceId == null);
            final activeWorkspace = catalog.agentWorkspace;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (snapshot.connectionState != ConnectionState.done)
                  const LinearProgressIndicator(minHeight: 2),
                if (snapshot.hasError)
                  TextButton(
                    onPressed: catalog.refresh,
                    child: Tooltip(
                      message: '${snapshot.error}',
                      child: const Text('智能体目录加载失败，重试'),
                    ),
                  ),
                for (final group in WorkspaceAgentCatalog.groups.entries) ...[
                  Row(
                    children: [
                      Expanded(
                        child: _Header(
                          label: group.value,
                          expanded: expanded.contains(group.key),
                          onTap: () => setState(() {
                            if (!expanded.remove(group.key)) {
                              expanded.add(group.key);
                            }
                          }),
                        ),
                      ),
                      if (ready)
                        _action(
                          '创建${group.value}工作区',
                          Icons.add,
                          () => _createWorkspace(group.key, group.value),
                        ),
                    ],
                  ),
                  if (expanded.contains(group.key)) ...[
                    for (final workspace in workspaces
                        .where((workspace) => workspace.group == group.key))
                      ListTile(
                        key: ValueKey('agent-workspace:${workspace.id}'),
                        title: Text(
                          workspace.name,
                          overflow: TextOverflow.ellipsis,
                          style: sidebarEntryTextStyle(context),
                        ),
                        leading: const Icon(Icons.workspaces_outline, size: 16),
                        minLeadingWidth: 16,
                        minTileHeight: 28,
                        horizontalTitleGap: 5,
                        contentPadding:
                            const EdgeInsets.only(left: 16, right: 6),
                        visualDensity: VisualDensity.compact,
                        selected: catalog.agentWorkspace?.id == workspace.id,
                        onTap: () => widget.onWorkspace(workspace),
                      ),
                    for (final agent in [
                      if (activeWorkspace != null &&
                          activeWorkspace.group == group.key)
                        ...agents.where(
                          (agent) =>
                              !agent.canEdit &&
                              agent.agentWorkspaceId == activeWorkspace.id,
                        ),
                      ...rootAgents.where((agent) => agent.group == group.key),
                    ])
                      Row(
                        children: [
                          Expanded(
                            child: Tooltip(
                              message: agent.name,
                              child: InkWell(
                                onTap: () => widget.onSelect(
                                  agent,
                                  agent.agentWorkspaceId == null
                                      ? null
                                      : activeWorkspace,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    5,
                                    0,
                                    5,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        group.key == 'shared'
                                            ? Icons.group_outlined
                                            : Icons.smart_toy_outlined,
                                        size: 16,
                                      ),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: Text(
                                          agent.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: sidebarEntryTextStyle(
                                            context,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (agent.canEdit)
                            _action(
                              '编辑智能体',
                              Icons.more_horiz,
                              () => showWorkspaceAgentSettings(
                                context,
                                catalog,
                                group.key,
                                agent: agent,
                              ),
                            ),
                          _action(
                            '新建对话',
                            Icons.add,
                            () => openWorkspaceAgentConversation(
                              context,
                              catalog,
                              agent,
                            ),
                          ),
                        ],
                      ),
                    if (ready &&
                        !rootAgents.any((agent) => agent.group == group.key) &&
                        !workspaces
                            .any((workspace) => workspace.group == group.key))
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 2, 0, 6),
                        child: Text('暂无智能体', style: sidebarTextStyle(context)),
                      ),
                  ],
                ],
              ],
            );
          },
        ),
      );
}

Widget _action(String label, IconData icon, VoidCallback tap) => IconButton(
      tooltip: label,
      icon: Icon(icon, size: 16),
      onPressed: tap,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 26, height: 28),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );

class _Header extends StatelessWidget {
  const _Header({
    required this.label,
    required this.expanded,
    required this.onTap,
  });
  final String label;
  final bool expanded;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        expanded: expanded,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(13, 6, 4, 6),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: sidebarEntryTextStyle(context),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  expanded ? Icons.expand_more : Icons.chevron_right,
                  size: 14,
                  color: sidebarTextStyle(context).color,
                ),
              ],
            ),
          ),
        ),
      );
}
