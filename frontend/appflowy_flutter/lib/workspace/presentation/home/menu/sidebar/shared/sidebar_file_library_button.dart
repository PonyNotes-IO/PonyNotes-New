import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_unsaved_guard.dart';
import 'package:appflowy/plugins/file_library/file_library_plugin.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_entry_style.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:appflowy_ui/appflowy_ui.dart';

class SidebarFileLibraryButton extends StatelessWidget {
  const SidebarFileLibraryButton({super.key})
      : source = FileLibrarySource.local;
  const SidebarFileLibraryButton.cloud({super.key})
      : source = FileLibrarySource.cloud;

  final FileLibrarySource source;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final cloud = source == FileLibrarySource.cloud;
    final selected = cloud &&
        context.select((TabsBloc bloc) {
          final plugin = bloc.state.currentPageManager.plugin;
          return plugin is FileLibraryPlugin && plugin.source == source;
        });
    final style = sidebarViewItemStyle(context);
    return Padding(
      padding:
          cloud ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 8),
      child: Semantics(
        button: cloud ? true : null,
        selected: cloud ? selected : null,
        child: AFGhostIconTextButton(
          text: cloud ? '资料库' : '文件库',
          textStyle: cloud
              ? sidebarEntryTextStyle(context).copyWith(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? Colors.white
                      : selected ? style.selectedTextColor : null,
                  fontWeight: selected ? FontWeight.w600 : null,
                )
              : null,
          textColor: (_, __, ___) => theme.textColorScheme.secondary,
          backgroundColor: (_, hovered, __) => selected
              ? style.selectedBackgroundColor!
              : hovered
                  ? theme.fillColorScheme.contentHover
                  : Colors.transparent,
          mainAxisAlignment: MainAxisAlignment.start,
          size: cloud ? AFButtonSize.m : AFButtonSize.l,
          onTap: () => _openFileLibrary(context),
          padding: cloud
              ? sidebarEntryPadding
              : const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          borderRadius: theme.borderRadius.s,
          iconTextGap: cloud ? sidebarEntryIconTextGap : null,
          iconBuilder: sidebarEntryIcon(
            FlowySvgs.icon_file_library_s,
            footer: true,
            size: const Size(18, 14),
          ),
        ),
      ),
    );
  }

  void _openFileLibrary(BuildContext context) {
    try {
      // 若当前在日历且存在未保存的新建/编辑，先弹窗确认再离开
      CalendarUnsavedGuard.instance.maybeConfirmLeave(context, () {
        // 创建文件库插件
        final fileLibraryPlugin = makePlugin(
          pluginType: PluginType.fileLibrary,
          data: source,
        );

        // 在新标签页中打开文件库
        getIt<TabsBloc>().add(
          TabsEvent.openPlugin(
            plugin: fileLibraryPlugin,
          ),
        );
      });
    } catch (e) {
      showToastNotification(
        message: '无法打开${source == FileLibrarySource.cloud ? '资料库' : '文件库'}：$e',
      );
    }
  }
}
