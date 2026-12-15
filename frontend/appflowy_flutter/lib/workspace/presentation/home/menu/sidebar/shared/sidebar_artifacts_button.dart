import 'package:appflowy/plugins/database/calendar/application/calendar_unsaved_guard.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_entry_style.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class SidebarArtifactsButton extends StatefulWidget {
  const SidebarArtifactsButton({super.key});
  @override
  State<SidebarArtifactsButton> createState() => _SidebarArtifactsButtonState();
}

class _SidebarArtifactsButtonState extends State<SidebarArtifactsButton> {
  bool expanded = true;
  void _open(bool members) =>
      CalendarUnsavedGuard.instance.maybeConfirmLeave(context, () {
        context.read<TabsBloc>().add(
              TabsEvent.openPlugin(
                plugin: makePlugin(
                  pluginType: PluginType.agentArtifacts,
                  data: members,
                ),
              ),
            );
      });

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final style = sidebarEntryTextStyle(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          expanded: expanded,
          child: AFGhostIconTextButton.primary(
            text: '产物',
            mainAxisAlignment: MainAxisAlignment.start,
            textStyle: style.copyWith(color: theme.textColorScheme.secondary),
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
              color: theme.textColorScheme.tertiary,
            ),
            onTap: () => setState(() => expanded = !expanded),
          ),
        ),
        if (expanded)
          for (final members in [false, true])
            AFGhostIconTextButton.primary(
              text: members ? '成员的产物' : '我的产物',
              mainAxisAlignment: MainAxisAlignment.start,
              padding: sidebarEntryPadding,
              borderRadius: theme.borderRadius.s,
              textStyle: style,
              iconTextGap: sidebarEntryIconTextGap,
              iconBuilder: (_, __, ___) => Icon(
                members ? Icons.group_outlined : Icons.folder_open_outlined,
                size: 18,
                color: style.color,
              ),
              onTap: () => _open(members),
            ),
      ],
    );
  }
}
