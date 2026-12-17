import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_unsaved_guard.dart';
import 'package:appflowy/plugins/file_library/file_library_plugin.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_entry_style.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:flutter/material.dart';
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
    return Padding(
      padding:
          cloud ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 8),
      child: AFGhostIconTextButton.primary(
        text: cloud ? '资料库' : '文件库',
        mainAxisAlignment: MainAxisAlignment.start,
        size: cloud ? AFButtonSize.m : AFButtonSize.l,
        onTap: () => _openFileLibrary(context),
        padding: cloud
            ? sidebarEntryPadding
            : const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        borderRadius: theme.borderRadius.s,
        iconBuilder: (context, isHover, disabled) => FlowySvg(
          FlowySvgs.icon_file_library_s,
          size: const Size.square(18.0),
          color: Theme.of(context).textTheme.bodyMedium?.color,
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
