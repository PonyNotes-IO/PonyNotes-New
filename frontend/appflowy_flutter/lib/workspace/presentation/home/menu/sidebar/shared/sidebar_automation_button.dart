import 'package:appflowy/features/agent/presentation/agent_automation_plugin.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_unsaved_guard.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_entry_style.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class SidebarAutomationButton extends StatelessWidget {
  const SidebarAutomationButton({super.key});
  @override
  Widget build(BuildContext context) {
    if (WorkspaceAccess.maybeOf(context)?.agent == FeatureRole.none) {
      return const SizedBox.shrink();
    }
    return BlocSelector<TabsBloc, TabsState, bool>(
        selector: (state) =>
            state.currentPageManager.plugin.pluginType ==
            PluginType.agentAutomations,
        builder: (context, selected) => Semantics(
          selected: selected,
          child: AFGhostIconTextButton(
            text: '自动化',
            backgroundColor: (context, hovered, _) => selected || hovered
                ? AppFlowyTheme.of(context).fillColorScheme.contentHover
                : Colors.transparent,
            mainAxisAlignment: MainAxisAlignment.start,
            padding: sidebarEntryPadding,
            borderRadius: AppFlowyTheme.of(context).borderRadius.s,
            textStyle: sidebarEntryTextStyle(context).copyWith(
              fontWeight: selected ? FontWeight.w600 : null,
            ),
            iconTextGap: sidebarEntryIconTextGap,
            iconBuilder: sidebarArtworkIcon(
              'assets/images/icons/sidebar_automation.svg',
              color: selected
                  ? AppFlowyTheme.of(context).textColorScheme.primary
                  : null,
            ),
            onTap: () =>
                CalendarUnsavedGuard.instance.maybeConfirmLeave(context, () {
              if (context.mounted) {
                AgentAutomationPlugin.open(context.read<TabsBloc>());
              }
            }),
          ),
        ),
      );
  }
}
