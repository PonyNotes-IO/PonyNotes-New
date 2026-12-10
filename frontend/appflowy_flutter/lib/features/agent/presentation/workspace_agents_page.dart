import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../application/agent_definition.dart';
import '../application/workspace_agent_catalog.dart';
import 'workspace_agent_actions.dart';

class WorkspaceAgentsPage extends StatefulWidget {
  const WorkspaceAgentsPage({super.key, required this.catalog});
  final WorkspaceAgentCatalog catalog;

  @override
  State<WorkspaceAgentsPage> createState() => _WorkspaceAgentsPageState();
}

class _WorkspaceAgentsPageState extends State<WorkspaceAgentsPage> {
  String _query = '';
  WorkspaceAgentCatalog get catalog => widget.catalog;

  @override
  Widget build(BuildContext context) {
    if (context.select(workspaceAgentScope) != catalog.scope) {
      return const SizedBox.shrink();
    }
    return Material(
      color: homeContentBackgroundColor(context),
      child: ListenableBuilder(
        listenable: catalog,
        builder: (context, _) => FutureBuilder(
          future: catalog.items,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator.adaptive());
            }
            if (snapshot.hasError) {
              return Center(
                child: TextButton(
                  onPressed: catalog.refresh,
                  child: const Text('智能体加载失败，点击重试'),
                ),
              );
            }
            final agents = snapshot.requireData;
            final explicitlySelected = agents
                .where((agent) => agent.id == catalog.selectedId)
                .firstOrNull;
            final selected = explicitlySelected ??
                agents.where((agent) => agent.group == 'private').firstOrNull ??
                agents.firstOrNull;
            return LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 560;
                final list = _list(context, agents, selected);
                final detail = _detail(context, selected, compact);
                if (compact) {
                  return explicitlySelected == null ? list : detail;
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      key: const ValueKey('workspace-agent-middle-pane'),
                      width: constraints.maxWidth < 680 ? 210 : 270,
                      child: list,
                    ),
                    VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: _border(context),
                    ),
                    Expanded(child: detail),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Color _accent(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFFFF967A)
          : const Color(0xFFFF3800);

  Color _border(BuildContext context) =>
      Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.09);

  Color _muted(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7)
          : const Color(0xFF666666);

  Widget _list(
    BuildContext context,
    List<AgentDefinition> agents,
    AgentDefinition? selected,
  ) {
    final query = _query.trim().toLowerCase();
    final filtered = agents.where((agent) {
      return agent.name.toLowerCase().contains(query) ||
          agent.description.toLowerCase().contains(query);
    }).toList();
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: _border(context), width: 0.5),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '智能体',
                  style: TextStyle(
                    fontSize: 18,
                    height: 25 / 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              SizedBox(
                width: 36,
                height: 36,
                child: PopupMenuButton<String>(
                  tooltip: '创建智能体',
                  icon: const Icon(Icons.add, size: 20),
                  onSelected: (group) =>
                      showWorkspaceAgentSettings(context, catalog, group),
                  itemBuilder: (_) => [
                    for (final group in WorkspaceAgentCatalog.groups.entries)
                      PopupMenuItem(
                        value: group.key,
                        child: Text('创建${group.value}'),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 13),
          TextFormField(
            initialValue: _query,
            onChanged: (query) => setState(() => _query = query),
            style: const TextStyle(fontSize: 16, height: 22 / 16),
            decoration: InputDecoration(
              hintText: '搜索智能体',
              hintStyle: TextStyle(
                color: Theme.of(context).brightness == Brightness.dark
                    ? _muted(context)
                    : const Color(0xFFAAAAAA),
              ),
              prefixIcon: const Icon(Icons.search, size: 17),
              prefixIconConstraints: const BoxConstraints(minWidth: 34),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
              border: border,
              enabledBorder: border,
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: ListView(
              children: [
                for (final group in WorkspaceAgentCatalog.groups.entries) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 10),
                    child: Text(
                      '${group.value}（${filtered.where((agent) => agent.group == group.key).length}）',
                      style: TextStyle(
                        fontSize: 14,
                        height: 20 / 14,
                        fontWeight: FontWeight.w500,
                        color: _muted(context),
                      ),
                    ),
                  ),
                  for (final agent
                      in filtered.where((agent) => agent.group == group.key))
                    _card(context, agent, selected?.id == agent.id),
                  if (!filtered.any((agent) => agent.group == group.key))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        query.isEmpty ? '暂无智能体' : '无匹配结果',
                        style: TextStyle(fontSize: 12, color: _muted(context)),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, AgentDefinition agent, bool selected) {
    final accent = _accent(context);
    final theme = Theme.of(context);
    final color = selected
        ? accent
        : theme.brightness == Brightness.dark
            ? theme.colorScheme.onSurface
            : const Color(0xFF333333);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        key: ValueKey('workspace-agent-card:${agent.id}'),
        color: selected
            ? homeContentBackgroundColor(context)
            : theme.brightness == Brightness.dark
                ? theme.colorScheme.surfaceContainer
                : const Color(0xFFF9F9F9),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: selected ? accent.withValues(alpha: 0.5) : _border(context),
            width: 0.5,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => catalog.select(agent.id),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 26),
                  child: Row(
                    children: [
                      Icon(Icons.smart_toy_outlined, size: 16, color: color),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          agent.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: color,
                            fontSize: 16,
                            height: 22 / 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (agent.canEdit)
                        _smallAction(
                          '编辑智能体',
                          Icons.more_horiz,
                          () => showWorkspaceAgentSettings(
                            context,
                            catalog,
                            agent.group,
                            agent: agent,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 5),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 42),
                  child: Text(
                    agent.description.isEmpty
                        ? _mode(agent)
                        : agent.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _muted(context),
                      fontSize: 14,
                      height: 1.5,
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    if (agent.knowledgeScope == 'all')
                      Tooltip(
                        message: '全部知识库',
                        child: Icon(
                          Icons.menu_book_outlined,
                          size: 15,
                          color: _muted(context),
                        ),
                      ),
                    if (agent.webSearch) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: '网络搜索',
                        child: Icon(
                          Icons.language,
                          size: 15,
                          color: _muted(context),
                        ),
                      ),
                    ],
                    const Spacer(),
                    _smallAction(
                      '新建对话',
                      Icons.add_comment_outlined,
                      () => openWorkspaceAgentConversation(
                        context,
                        catalog,
                        agent,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _smallAction(String tooltip, IconData icon, VoidCallback onPressed) =>
      IconButton(
        tooltip: tooltip,
        icon: Icon(icon, size: 16),
        onPressed: onPressed,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 26, height: 26),
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );

  String _mode(AgentDefinition agent) => agent.smart ? '智能推理' : '快速回答';

  Widget _detail(BuildContext context, AgentDefinition? agent, bool compact) {
    if (agent == null) {
      return Center(
        child: Text('选择或创建智能体', style: TextStyle(color: _muted(context))),
      );
    }
    final rows = <(String, String)>[
      ('运行模式', _mode(agent)),
      ('可见范围', WorkspaceAgentCatalog.groups[agent.group] ?? agent.group),
      (
        '知识库范围',
        switch (agent.knowledgeScope) {
          'all' => '全部知识库',
          'none' => '无',
          'selected' => '已选知识库',
          _ => agent.knowledgeScope,
        }
      ),
      ('网络搜索', agent.webSearch ? '已开启' : '未开启'),
      ('多轮对话', agent.multiTurn ? '已开启' : '未开启'),
      ('图片上传', agent.imageUpload ? '已开启' : '未开启'),
    ];
    final inset = compact ? 18.0 : 39.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: SizedBox(
            height: 62,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (compact)
                  TextButton.icon(
                    onPressed: () => catalog.select(null),
                    icon: const Icon(Icons.arrow_back, size: 17),
                    label: const Text('智能体列表'),
                  ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () =>
                      openWorkspaceAgentConversation(context, catalog, agent),
                  icon: const Icon(Icons.add_comment_outlined, size: 17),
                  label: const Text('新建对话'),
                  style:
                      TextButton.styleFrom(foregroundColor: _accent(context)),
                ),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: _border(context)),
        Expanded(child: _agentProperties(context, agent, inset, rows)),
      ],
    );
  }

  Widget _agentProperties(
    BuildContext context,
    AgentDefinition agent,
    double inset,
    List<(String, String)> rows,
  ) {
    return SingleChildScrollView(
      key: ValueKey('workspace-agent-detail:${agent.id}'),
      padding: EdgeInsets.fromLTRB(inset, 17, inset, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: _accent(context).withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.smart_toy_outlined,
                  color: _accent(context),
                  size: 21,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      agent.name,
                      style: const TextStyle(
                        fontSize: 18,
                        height: 25 / 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (agent.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        agent.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 20 / 14,
                          color: _muted(context),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (agent.canEdit) ...[
                OutlinedButton.icon(
                  onPressed: () => showWorkspaceAgentSettings(
                    context,
                    catalog,
                    agent.group,
                    agent: agent,
                  ),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('编辑'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _accent(context),
                    side: BorderSide(color: _border(context)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '删除智能体',
                  onPressed: () =>
                      deleteWorkspaceAgent(context, catalog, agent),
                  icon: const Icon(Icons.delete_outline, size: 18),
                ),
              ],
            ],
          ),
          const SizedBox(height: 18),
          Divider(height: 1, color: _border(context)),
          for (final (label, value) in rows) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 30),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 18,
                        height: 25 / 18,
                        color: _muted(context),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      value,
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        fontSize: 18,
                        height: 25 / 18,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: _border(context)),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '智能体指令',
                  style: TextStyle(fontSize: 14, color: _muted(context)),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  agent.description.isEmpty ? '暂无指令' : agent.description,
                  style: const TextStyle(fontSize: 14, height: 1.55),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
