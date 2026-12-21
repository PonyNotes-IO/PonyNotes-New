import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/agent/application/workspace_agent_catalog.dart';
import 'package:appflowy/features/agent/presentation/workspace_agent_actions.dart';
import 'package:appflowy/features/agent/presentation/workspace_agents_plugin.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_unsaved_guard.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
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
  bool expanded = true;
  final _expandedGroups = <String>{};

  Future<void> _open(WorkspaceAgentScope scope, String group) async {
    final tabs = context.read<TabsBloc?>();
    if (tabs == null ||
        !await CalendarUnsavedGuard.instance.maybeConfirmLeaveAsync(context) ||
        !mounted ||
        WorkspaceAccess.maybeOf(context)?.agent == FeatureRole.none ||
        !isWorkspaceAgentScopeActive(context, scope)) {
      return;
    }

    final plugin = tabs.state.pageManagers
            .map((manager) => manager.plugin)
            .whereType<WorkspaceAgentsPlugin>()
            .where((plugin) => plugin.catalog.scope == scope)
            .firstOrNull ??
        WorkspaceAgentsPlugin(WorkspaceAgentCatalog(scope, service));
    plugin.catalog.openDirectory(directoryGroup: group);
    tabs.add(TabsEvent.openPlugin(plugin: plugin, setLatest: false));
  }

  @override
  Widget build(BuildContext context) {
    final canUse = WorkspaceAccess.maybeOf(context)?.agent != FeatureRole.none;
    final scope = canUse ? context.select(workspaceAgentScope) : null;
    final theme = AppFlowyTheme.of(context);
    final style = sidebarEntryTextStyle(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          expanded: expanded,
          child: AFGhostIconTextButton.primary(
            text: '智能体',
            mainAxisAlignment: MainAxisAlignment.start,
            textStyle: sidebarTextStyle(context),
            padding: EdgeInsetsDirectional.fromSTEB(
              sidebarEntryPaddingNoIcon.left + theme.spacing.m,
              7,
              6,
              7,
            ),
            iconTextGap: 0,
            showExpandArrow: true,
            isExpanded: expanded,
            iconBuilder: (_, __, ___) => const SizedBox.shrink(),
            expandArrowBuilder: (_, __, ___) => Icon(
              expanded ? Icons.keyboard_arrow_down : Icons.chevron_right,
              size: 14,
              color: theme.textColorScheme.secondary,
            ),
            onTap: () => setState(() => expanded = !expanded),
          ),
        ),
        if (expanded && (!canUse || scope != null))
          for (final group in WorkspaceAgentCatalog.groups.entries)
            AFGhostIconTextButton.primary(
              text: group.value,
              mainAxisAlignment: MainAxisAlignment.start,
              padding: sidebarEntryPadding,
              borderRadius: theme.borderRadius.s,
              textStyle: style,
              iconTextGap: sidebarEntryIconTextGap,
              iconBuilder: (_, __, ___) => Icon(
                group.key == 'shared'
                    ? Icons.group_outlined
                    : Icons.smart_toy_outlined,
                size: 18,
                color: sidebarIconColor(context),
              ),
              showExpandArrow: !canUse,
              isExpanded: !canUse && _expandedGroups.contains(group.key),
              onTap: () {
                if (scope != null) {
                  _open(scope, group.key);
                  return;
                }
                setState(() {
                  if (!_expandedGroups.remove(group.key)) {
                    _expandedGroups.add(group.key);
                  }
                });
              },
            ),
      ],
    );
  }
}
