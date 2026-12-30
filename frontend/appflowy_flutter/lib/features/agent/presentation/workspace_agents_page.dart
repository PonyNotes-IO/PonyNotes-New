import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../application/agent_definition.dart';
import '../application/workspace_agent_catalog.dart';
import 'workspace_agent_actions.dart';

enum _AgentUpdateSort {
  newest('最近更新'),
  oldest('最早更新');

  const _AgentUpdateSort(this.label);

  final String label;

  int compare(AgentDefinition a, AgentDefinition b) {
    final aDate = a.updatedAt;
    final bDate = b.updatedAt;
    if (aDate == null) return bDate == null ? 0 : 1;
    if (bDate == null) return -1;
    return this == newest ? bDate.compareTo(aDate) : aDate.compareTo(bDate);
  }
}

class WorkspaceAgentsPage extends StatefulWidget {
  const WorkspaceAgentsPage({super.key, required this.catalog});
  final WorkspaceAgentCatalog catalog;

  @override
  State<WorkspaceAgentsPage> createState() => _WorkspaceAgentsPageState();
}

class _WorkspaceAgentsPageState extends State<WorkspaceAgentsPage> {
  static const _filterTabHeight = 32.0;
  static const _filterTabsPadding = 3.0;

  FeatureRole? _role;
  bool get _admin => _role == FeatureRole.admin;
  bool _canEdit(AgentDefinition agent) =>
      canManageWorkspaceAgent(context, agent.group, agent);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = WorkspaceAccess.maybeOf(context)?.agent;
    if (_role != next) {
      _role = next;
      catalog.invalidateAccess(privateOnly: next == FeatureRole.none);
    }
  }

  String _query = '';
  String? _queryDirectory;
  _AgentUpdateSort _sort = _AgentUpdateSort.newest;
  final _sortPopover = AFPopoverController();
  WorkspaceAgentCatalog get catalog => widget.catalog;

  @override
  void dispose() {
    _sortPopover.dispose();
    super.dispose();
  }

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
          future: catalog.pageItems,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator.adaptive());
            }
            if (snapshot.hasError) {
              return Center(
                child: TextButton(
                  onPressed: () => catalog.refresh(),
                  child: const Text('智能体加载失败，点击重试'),
                ),
              );
            }
            final agents = snapshot.requireData;
            final workspace = catalog.agentWorkspace;
            final group =
                _role == FeatureRole.none ? 'private' : catalog.directoryGroup;
            final directory = workspace?.id ?? group;
            if (_queryDirectory != directory) {
              _queryDirectory = directory;
              _query = '';
            }
            final accessible = {
              for (final agent in agents)
                if (switch (group) {
                  'private' => agent.isPersonalOrBuiltin &&
                      (agent.isSystemBuiltin ||
                          (agent.privateWorkspaceAgent && agent.isCreator)),
                  'shared' => agent.group == 'shared',
                  _ => agent.isBuiltin ||
                      (agent.id.startsWith('workspace-') &&
                          (workspace == null ||
                              agent.agentWorkspaceId == workspace.id ||
                              agent.agentWorkspaceId == null)),
                })
                  agent.id: agent,
            };
            final builtins =
                accessible.values.where((agent) => agent.isBuiltin);
            final own = accessible.values.where(
              (agent) => agent.id.startsWith('workspace-') && agent.isCreator,
            );
            final all = group == 'shared'
                ? accessible.values.toList()
                : [...builtins, ...own];
            final favorites =
                catalog.favoriteIds.map((id) => accessible[id]).nonNulls;
            final recent =
                catalog.recentIds.map((id) => accessible[id]).nonNulls;
            final filter = catalog.filter;
            final shown = switch (filter) {
              WorkspaceAgentFilter.all => all,
              WorkspaceAgentFilter.favorites => favorites,
              WorkspaceAgentFilter.recent => recent,
            };
            final explicitlySelected = filter == WorkspaceAgentFilter.all
                ? accessible[catalog.selectedId]
                : shown
                    .where((agent) => agent.id == catalog.selectedId)
                    .firstOrNull;
            final workspaceOwn = workspace == null
                ? null
                : own
                    .where((agent) => agent.agentWorkspaceId == workspace.id)
                    .firstOrNull;
            final selected = explicitlySelected ??
                (filter == WorkspaceAgentFilter.all
                    ? workspaceOwn ??
                        own
                            .where((agent) => agent.group == 'private')
                            .firstOrNull ??
                        own.firstOrNull ??
                        all.firstOrNull
                    : shown.firstOrNull);
            return LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 560;
                final sections = switch (filter) {
                  WorkspaceAgentFilter.all when group == 'shared' => {
                      '协作智能体': all,
                    },
                  WorkspaceAgentFilter.all => {
                      '内置': builtins,
                      '我创建的': own,
                    },
                  WorkspaceAgentFilter.favorites => {'收藏': shown},
                  WorkspaceAgentFilter.recent => {'最近': shown},
                };
                final list =
                    _list(context, workspace, group, sections, selected);
                final toolbar = Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _tabs(context, all.length, favorites.length, recent.length),
                    _sortMenu(context),
                  ],
                );
                final detail = _detail(
                  context,
                  selected,
                  compact,
                  toolbar: compact ? null : toolbar,
                );
                if (compact) {
                  return explicitlySelected != null
                      ? detail
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                              child: toolbar,
                            ),
                            Expanded(child: list),
                          ],
                        );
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

  Color _accent(BuildContext context) => const Color(0xFFFF3800);

  Color _border(BuildContext context) =>
      Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.09);

  Color _muted(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7)
          : const Color(0xFF666666);

  Widget _tabs(BuildContext context, int all, int favorites, int recent) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final selectedBackground = dark
        ? AppFlowyPrimitiveTokens.neutralBlack31
        : homeContentBackgroundColor(context);
    final selectedForeground = dark ? Colors.white : _accent(context);
    final unselectedForeground =
        dark ? const Color(0xFF999999) : _muted(context);
    return Material(
      color: dark
          ? const Color(0xFF262626)
          : theme.colorScheme.onSurface.withValues(alpha: 0.055),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.all(_filterTabsPadding),
        child: Wrap(
          children: [
            (WorkspaceAgentFilter.all, '全部', all),
            (WorkspaceAgentFilter.favorites, '收藏', favorites),
            (WorkspaceAgentFilter.recent, '最近', recent),
          ].map((tab) {
            final (filter, label, count) = tab;
            final selected = catalog.filter == filter;
            return Semantics(
              selected: selected,
              child: TextButton(
                onPressed: () => catalog.setFilter(filter),
                style: TextButton.styleFrom(
                  foregroundColor:
                      selected ? selectedForeground : unselectedForeground,
                  backgroundColor:
                      selected ? selectedBackground : Colors.transparent,
                  side: dark && selected
                      ? const BorderSide(color: Color(0x1AE9E9E9), width: 0.5)
                      : null,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  minimumSize: const Size(76, _filterTabHeight),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(dark ? 8 : 6),
                  ),
                ),
                child: Text('$label $count'),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _sortMenu(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final foreground = dark ? Colors.white : theme.colorScheme.onSurface;
    final selectedBackground =
        dark ? AppFlowyPrimitiveTokens.neutralBlack31 : const Color(0xFFF4F3F3);
    final border = BorderRadius.circular(8);
    return AFPopover(
      controller: _sortPopover,
      anchor: const AFAnchorAuto(
        targetAnchor: Alignment.bottomLeft,
        followerAnchor: Alignment.bottomRight,
        offset: Offset(0, 4),
      ),
      padding: EdgeInsets.zero,
      decoration: const BoxDecoration(),
      popover: (_) => FocusScope(
        autofocus: true,
        child: AFMenu(
          width: 180,
          children: [
            for (final sort in _AgentUpdateSort.values) ...[
              if (sort != _AgentUpdateSort.values.first)
                SizedBox(height: AppFlowyTheme.of(context).spacing.xs),
              Semantics(
                selected: sort == _sort,
                child: AFTextMenuItem(
                  title: sort.label,
                  selected: sort == _sort,
                  selectedBackgroundColor: selectedBackground,
                  leading: SizedBox(
                    width: 16,
                    child: sort == _sort
                        ? const Icon(Icons.check, size: 16)
                        : null,
                  ),
                  onTap: () {
                    _sortPopover.hide();
                    setState(() => _sort = sort);
                  },
                ),
              ),
            ],
          ],
        ),
      ),
      child: Tooltip(
        message: '排序',
        child: InkWell(
          onTap: _sortPopover.toggle,
          borderRadius: border,
          child: Ink(
            height: _filterTabHeight + 2 * _filterTabsPadding,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: dark
                  ? const Color(0xFF262626)
                  : theme.colorScheme.onSurface.withValues(alpha: 0.055),
              borderRadius: border,
              border: Border.all(color: _border(context), width: 0.5),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.filter_alt_outlined, size: 18, color: foreground),
                const SizedBox(width: 8),
                Text(
                  '排序·${_sort.label}',
                  style: theme.textTheme.bodyLarge?.copyWith(color: foreground),
                ),
                const SizedBox(width: 10),
                const Icon(
                  Icons.keyboard_arrow_down,
                  size: 18,
                  color: Color(0xFF767676),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _list(
    BuildContext context,
    AgentWorkspaceEntry? workspace,
    String? group,
    Map<String, Iterable<AgentDefinition>> groups,
    AgentDefinition? selected,
  ) {
    final query = _query.trim().toLowerCase();
    bool matches(AgentDefinition agent) {
      return agent.name.toLowerCase().contains(query) ||
          agent.description.toLowerCase().contains(query);
    }

    final sections = groups.map((label, agents) {
      final matchesInGroup = agents.where(matches).toList();
      mergeSort(matchesInGroup, compare: _sort.compare);
      return MapEntry(label, matchesInGroup);
    });
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final searchBorder = OutlineInputBorder(
      borderRadius: const BorderRadius.all(Radius.circular(10)),
      borderSide: BorderSide(
        color: dark ? const Color(0xFF444444) : const Color(0xFFE9E9E9),
      ),
    );
    const searchStyle = TextStyle(
      fontSize: 16,
      height: 22 / 16,
      fontWeight: FontWeight.w400,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  workspace?.name ??
                      WorkspaceAgentCatalog.groups[group] ??
                      '智能体',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    height: 25 / 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (_admin || (workspace?.group ?? group) == 'private')
                SizedBox(
                  width: 36,
                  height: 36,
                  child: workspace != null || group != null
                      ? AFIconButton(
                          tooltip: workspace != null ? '在此工作区创建智能体' : '创建智能体',
                          icon: const Icon(Icons.add, size: 20),
                          onPressed: () => showWorkspaceAgentSettings(
                            context,
                            catalog,
                            workspace?.group ?? group!,
                            agentWorkspaceId: workspace?.id,
                          ),
                        )
                      : AFPopupMenuButton<String>(
                          tooltip: '创建智能体',
                          icon: const Icon(Icons.add, size: 20),
                          onSelected: (group) => showWorkspaceAgentSettings(
                            context,
                            catalog,
                            group,
                          ),
                          itemBuilder: (_) => [
                            for (final group
                                in WorkspaceAgentCatalog.groups.entries)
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
            key: ValueKey(workspace?.id ?? group),
            initialValue: _query,
            onChanged: (query) => setState(() => _query = query),
            style: searchStyle,
            decoration: InputDecoration(
              hintText: '搜索智能体',
              hintStyle: searchStyle.copyWith(
                color: dark ? const Color(0xFFAAAAAA) : _muted(context),
              ),
              prefixIcon: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: FlowySvg(
                  FlowySvgs.search_icon_m,
                  size: const Size.square(16),
                  color: dark ? const Color(0xFF999999) : _muted(context),
                ),
              ),
              prefixIconConstraints: const BoxConstraints(),
              isDense: true,
              filled: true,
              fillColor: dark ? const Color(0xFF353535) : Colors.white,
              contentPadding:
                  const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
              border: searchBorder,
              enabledBorder: searchBorder,
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: ListView(
              children: [
                for (final section in sections.entries) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 10),
                    child: Text(
                      '${section.key}（${section.value.length}）',
                      style: TextStyle(
                        fontSize: 14,
                        height: 20 / 14,
                        fontWeight: FontWeight.w500,
                        color: _muted(context),
                      ),
                    ),
                  ),
                  for (final agent in section.value)
                    _card(context, agent, selected?.id == agent.id),
                  if (section.value.isEmpty)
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
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final selectedForeground = dark ? Colors.white : _accent(context);
    final foreground =
        dark ? theme.colorScheme.onSurface : const Color(0xFF333333);
    final color = selected ? selectedForeground : foreground;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        key: ValueKey('workspace-agent-card:${agent.id}'),
        color: dark
            ? const Color(0xFF262626)
            : selected
                ? homeContentBackgroundColor(context)
                : const Color(0xFFF9F9F9),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: selected
                ? selectedForeground.withValues(alpha: dark ? 1 : 0.5)
                : _border(context),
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
                      if (_canEdit(agent)) _cardMenu(context, agent),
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

  Widget _cardMenu(BuildContext context, AgentDefinition agent) {
    const menuWidth = 218.0;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final light = theme.brightness == Brightness.light;
    final canManage = agent.canEdit && !agent.isBuiltin;
    final favorite = catalog.favoriteIds.contains(agent.id);
    final itemStyle = MenuItemButton.styleFrom(
      foregroundColor: light ? const Color(0xFF333333) : colors.onSurface,
      minimumSize: const Size(menuWidth - 20, 42),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: theme.textTheme.bodyMedium?.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );

    return MenuAnchor(
      consumeOutsideTap: true,
      alignmentOffset: const Offset(6 - menuWidth, 2),
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomEnd,
        backgroundColor: WidgetStatePropertyAll(
          light ? Colors.white : AppFlowyPrimitiveTokens.neutral900,
        ),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: const WidgetStatePropertyAll(Color(0x26000000)),
        elevation: const WidgetStatePropertyAll(9),
        minimumSize: const WidgetStatePropertyAll(Size(menuWidth, 0)),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(10)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: _border(context), width: 0.5),
          ),
        ),
      ),
      menuChildren: [
        MenuItemButton(
          autofocus: true,
          style: itemStyle,
          leadingIcon:
              Icon(favorite ? Icons.star : Icons.star_border, size: 19),
          onPressed: () => _toggleFavorite(context, agent),
          child: Text(favorite ? '取消收藏' : '收藏'),
        ),
        MenuItemButton(
          style: itemStyle,
          leadingIcon: const Icon(Icons.edit_outlined, size: 19),
          onPressed: () => _editAgent(context, agent),
          child: const Text('编辑'),
        ),
        if (canManage) ...[
          MenuItemButton(
            style: itemStyle,
            leadingIcon: const Icon(Icons.copy_outlined, size: 19),
            onPressed: () => showWorkspaceAgentSettings(
              context,
              catalog,
              agent.group,
              agent: agent,
              agentWorkspaceId: agent.agentWorkspaceId,
              copy: true,
            ),
            child: const Text('复制'),
          ),
          Tooltip(
            message: '当前工作空间暂不支持停用智能体',
            child: MenuItemButton(
              style: itemStyle,
              leadingIcon: const Icon(Icons.power_settings_new, size: 19),
              child: const Text('停用'),
            ),
          ),
        ],
        if (canManage && agent.canDelete) ...[
          Divider(height: 16, thickness: 0.5, color: _border(context)),
          MenuItemButton(
            style: itemStyle,
            leadingIcon: Icon(
              Icons.delete_outline,
              size: 19,
              color: light ? const Color(0xFFFF3280) : colors.error,
            ),
            onPressed: () => deleteWorkspaceAgent(context, catalog, agent),
            child: const Text('删除'),
          ),
        ],
      ],
      builder: (context, controller, _) => _smallAction(
        '智能体操作',
        Icons.more_vert,
        () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }

  Future<void> _toggleFavorite(
    BuildContext context,
    AgentDefinition agent,
  ) async {
    try {
      await catalog.toggleFavorite(agent.id);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('保存收藏失败，请重试')),
        );
      }
    }
  }

  Future<void> _editAgent(BuildContext context, AgentDefinition agent) async {
    final group = agent.isBuiltin
        ? catalog.agentWorkspace?.group ?? catalog.directoryGroup
        : agent.group;
    final visibility = group ??
        await showDialog<String>(
          context: context,
          builder: (context) => SimpleDialog(
            title: const Text('设置生效范围'),
            children: [
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, 'private'),
                child: const Text('私有 · 仅自己'),
              ),
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, 'shared'),
                child: const Text('协作 · 当前工作空间成员'),
              ),
            ],
          ),
        );
    if (visibility != null && context.mounted) {
      await showWorkspaceAgentSettings(
        context,
        catalog,
        visibility,
        agent: agent,
      );
    }
  }

  Widget _smallAction(String tooltip, IconData icon, VoidCallback onPressed) =>
      AFIconButton(
        tooltip: tooltip,
        icon: Icon(icon, size: 16),
        onPressed: onPressed,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 26, height: 26),
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );

  String _mode(AgentDefinition agent) => agent.smart ? '智能推理' : '快速问答';

  Widget _moveMenu(BuildContext context, AgentDefinition agent) {
    return FutureBuilder(
      future: catalog.directory,
      builder: (context, snapshot) {
        final workspaces = snapshot.data?.workspaces.where(
          (workspace) =>
              workspace.group == agent.group &&
              workspace.id != agent.agentWorkspaceId,
        );
        if (workspaces == null ||
            (workspaces.isEmpty && agent.agentWorkspaceId == null)) {
          return const SizedBox.shrink();
        }
        return AFPopupMenuButton<String>(
          tooltip: '移动到智能体工作区',
          icon: const Icon(Icons.drive_file_move_outline, size: 18),
          itemBuilder: (_) => [
            if (agent.agentWorkspaceId != null)
              const PopupMenuItem(value: '', child: Text('取消工作区归属')),
            for (final workspace in workspaces)
              PopupMenuItem(value: workspace.id, child: Text(workspace.name)),
          ],
          onSelected: (workspaceId) async {
            bool isActive() =>
                isWorkspaceAgentScopeActive(context, catalog.scope) &&
                _canEdit(agent);
            try {
              await catalog.moveAgent(
                agent,
                workspaceId.isEmpty ? null : workspaceId,
                isActive,
              );
            } catch (error) {
              if (isActive() && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('移动智能体失败：$error')),
                );
              }
            }
          },
        );
      },
    );
  }

  Widget _detail(
    BuildContext context,
    AgentDefinition? agent,
    bool compact, {
    Widget? toolbar,
  }) {
    final inset = compact ? 18.0 : 39.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding:
              EdgeInsets.symmetric(horizontal: compact ? 12 : 24, vertical: 7),
          child: Wrap(
            spacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (toolbar != null) toolbar,
              if (compact)
                TextButton.icon(
                  onPressed: () => catalog.select(null),
                  icon: const Icon(Icons.arrow_back, size: 17),
                  label: const Text('智能体列表'),
                ),
              if (agent != null && _canEdit(agent) && !agent.isBuiltin)
                _moveMenu(context, agent),
            ],
          ),
        ),
        Divider(height: 1, color: _border(context)),
        Expanded(
          child: agent == null
              ? Center(
                  child: Text(
                    switch (catalog.filter) {
                      WorkspaceAgentFilter.all =>
                        _admin ? '选择或创建智能体' : '暂无可用智能体',
                      WorkspaceAgentFilter.favorites => '暂无收藏的智能体',
                      WorkspaceAgentFilter.recent => '暂无最近查看的智能体',
                    },
                    style: TextStyle(color: _muted(context)),
                  ),
                )
              : _agentProperties(context, agent, inset),
        ),
      ],
    );
  }

  Widget _agentProperties(
    BuildContext context,
    AgentDefinition agent,
    double inset,
  ) {
    final user = context.read<UserWorkspaceBloc>().state.userProfile;
    final creator = agent.creatorName?.trim();
    final avatar = Uri.tryParse(
      agent.creatorAvatarUrl ?? (agent.isCreator ? user.iconUrl : ''),
    );
    final creatorName = switch (creator) {
      final name? when name.isNotEmpty => name,
      _ when agent.group == 'builtin' => '系统内置',
      _ when agent.isCreator && user.name.isNotEmpty => user.name,
      _ => '未提供',
    };
    final favorite = catalog.favoriteIds.contains(agent.id);
    final starter = agent.starterSuggestions ?? 0;
    final followUp = agent.followUpSuggestions ?? 0;
    final valueStyle = DefaultTextStyle.of(context).style.copyWith(
          color: Theme.of(context).colorScheme.onSurface,
          fontSize: 16,
          height: 24 / 16,
          fontWeight: FontWeight.w500,
        );
    final rows = <(String, Widget)>[
      (
        '创建人',
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (creatorName != '未提供' && agent.group != 'builtin') ...[
              AFAvatar(
                name: creatorName,
                url: avatar != null &&
                        avatar.hasAuthority &&
                        (avatar.scheme == 'https' || avatar.scheme == 'http')
                    ? avatar.toString()
                    : null,
              ),
              const SizedBox(width: 10),
            ],
            Flexible(child: Text(creatorName, textAlign: TextAlign.end)),
          ],
        ),
      ),
      (
        '收藏',
        TextButton.icon(
          onPressed: () => _toggleFavorite(context, agent),
          icon: Icon(favorite ? Icons.star : Icons.star_border, size: 18),
          label: Text(favorite ? '已收藏' : '加入收藏'),
          style: TextButton.styleFrom(
            foregroundColor: favorite ? _accent(context) : _muted(context),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            minimumSize: const Size(0, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: valueStyle.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ),
      ('运行模式', Text(_mode(agent))),
      (
        '智能体类型',
        Text(
          switch (agent.agentType) {
            _ when !agent.smart => 'RAG 问答',
            'rag-qa' => 'RAG 问答',
            'wiki-qa' => 'Wiki 问答',
            'hybrid-rag-wiki' => 'Wiki + RAG 混合',
            'data-analysis' => '数据分析',
            'custom' => '自定义',
            final type => type ?? '未设置',
          },
        ),
      ),
      (
        '对话模型',
        Tooltip(
          message: '显示智能体的模型配置，实际对话使用会话内选择的模型',
          child: Text(
            agent.modelName ??
                (agent.modelConfigured ? '已配置 · 名称不可用' : '随会话选择'),
          ),
        ),
      ),
      (
        '知识库范围',
        Text(
          switch (agent.knowledgeScope) {
            'all' => '全部知识库',
            'none' => '无',
            'selected' => '指定知识库',
            _ => agent.knowledgeScope,
          },
        ),
      ),
      ('网络搜索', _statusBadge(context, agent.webSearch)),
      (
        '多轮对话',
        Text(
          !agent.multiTurn
              ? '未开启'
              : [
                  '开启',
                  if (agent.smart) '按模型上下文保留',
                  if (!agent.smart && (agent.historyTurns ?? 0) > 0)
                    '保留 ${agent.historyTurns} 轮',
                  if (!agent.smart && agent.rewriteQuestions) '问题改写',
                ].join(' · '),
        ),
      ),
      (
        '长期记忆',
        Tooltip(
          message: '显示 WeKnora 的长期记忆配置，小马笔记会话当前停用此能力',
          child: agent.memoryEnabled == null
              ? const Text('跟随空间设置')
              : _statusBadge(context, agent.memoryEnabled!),
        ),
      ),
      (
        '问题推荐',
        Text(
          starter > 0 || followUp > 0
              ? [
                  '开启',
                  if (starter > 0) '$starter 条',
                  if (followUp > 0) '追问 $followUp 条',
                ].join(' · ')
              : agent.starterSuggestions == null &&
                      agent.followUpSuggestions == null
                  ? '未提供'
                  : '未开启',
        ),
      ),
      if (agent.group != 'builtin')
        (
          '可见范围',
          Text(WorkspaceAgentCatalog.groups[agent.group] ?? agent.group),
        ),
      ('图片上传', _statusBadge(context, agent.imageUpload)),
    ];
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
              if (_canEdit(agent))
                OutlinedButton.icon(
                  onPressed: () => _editAgent(context, agent),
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
              if (_canEdit(agent) && agent.canDelete && !agent.isBuiltin)
                AFIconButton(
                  tooltip: '删除智能体',
                  onPressed: () =>
                      deleteWorkspaceAgent(context, catalog, agent),
                  icon: const Icon(Icons.delete_outline, size: 18),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Divider(height: 1, color: _border(context)),
          for (final (label, value) in rows) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 79),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 16,
                          height: 24 / 16,
                          color: _muted(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: DefaultTextStyle(
                        style: valueStyle,
                        textAlign: TextAlign.end,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: value,
                        ),
                      ),
                    ),
                  ],
                ),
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
                  (agent.instructions ?? agent.description).isEmpty
                      ? '暂无指令'
                      : agent.instructions ?? agent.description,
                  style: const TextStyle(fontSize: 14, height: 1.55),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusBadge(BuildContext context, bool enabled) {
    final color = enabled
        ? Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF86D8AB)
            : const Color(0xFF25734E)
        : _muted(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        child: Text(
          enabled ? '● 开启' : '● 未开启',
          style: TextStyle(fontSize: 13, height: 1.25, color: color),
        ),
      ),
    );
  }
}
