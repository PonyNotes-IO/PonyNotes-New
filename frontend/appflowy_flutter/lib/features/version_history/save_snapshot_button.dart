import 'package:appflowy/features/page_access_level/logic/page_access_level_bloc.dart';
import 'package:appflowy/features/version_history/version_history_service.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/space_hub/space_hub_selection.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/application/view_info/view_info_bloc.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra_ui/style_widget/hover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

bool isHistoryDocument(ViewPB view) =>
    view.layout == ViewLayoutPB.Document &&
    !view.isSpace &&
    !isHandwritingNote(view);

bool canViewHistory(
  ViewPB view,
  WorkspaceTypePB? workspace,
  PageAccessLevelState? access,
) =>
    isHistoryDocument(view) &&
    workspace == WorkspaceTypePB.ServerW &&
    access != null &&
    access.view.id == view.id &&
    !access.isLoadingLockStatus &&
    !access.isReadOnly;

class SaveSnapshotButton extends StatefulWidget {
  const SaveSnapshotButton({super.key, required this.view});

  final ViewPB view;

  @override
  State<SaveSnapshotButton> createState() => _SaveSnapshotButtonState();
}

class _SaveSnapshotButtonState extends State<SaveSnapshotButton> {
  bool saving = false;

  Future<void> save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final snapshot = await VersionHistoryService().save(widget.view.id);
      if (mounted) showToastNotification(message: historySaveMessage(snapshot));
    } catch (error) {
      if (mounted) {
        showToastNotification(
          message: historyErrorText(error),
          type: ToastificationType.error,
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final workspace =
        context.select((ViewInfoBloc? bloc) => bloc?.state.workspaceType);
    final access = context.watch<PageAccessLevelBloc?>()?.state;
    if (!canViewHistory(widget.view, workspace, access) ||
        !access!.isEditable) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 4),
      child: Tooltip(
        message: 'versionHistory.saveSnapshot'.tr(),
        decoration: dark
            ? BoxDecoration(
                color: AppFlowyPrimitiveTokens.neutral900,
                borderRadius: BorderRadius.circular(6),
              )
            : null,
        textStyle: dark
            ? theme.tooltipTheme.textStyle?.copyWith(
                  color: theme.colorScheme.onSurface,
                ) ??
                TextStyle(color: theme.colorScheme.onSurface)
            : null,
        child: SizedBox.square(
          dimension: HomeSizes.topActionBarItemExtent,
          child: FlowyHover(
            child: IconButton(
              padding: EdgeInsets.zero,
              onPressed: saving ? null : save,
              icon: saving
                  ? const SizedBox.square(
                      dimension: 15,
                      child: CircularProgressIndicator(strokeWidth: 1.5),
                    )
                  : const FlowySvg(
                      FlowySvgs.save_snapshot_m,
                      size: Size.square(21),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
