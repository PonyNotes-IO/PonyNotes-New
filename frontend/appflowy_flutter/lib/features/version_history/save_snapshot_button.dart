import 'package:appflowy/features/page_access_level/logic/page_access_level_bloc.dart';
import 'package:appflowy/features/version_history/version_history_service.dart';
import 'package:appflowy/plugins/space_hub/space_hub_selection.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/application/view_info/view_info_bloc.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_symbols_icons/symbols.dart';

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
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 4),
      child: Tooltip(
        message: 'versionHistory.saveSnapshot'.tr(),
        preferBelow: true,
        verticalOffset: 16,
        waitDuration: const Duration(milliseconds: 300),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [
            BoxShadow(
              color: Color(0x18000000),
              blurRadius: 9,
              offset: Offset(0, 2),
            ),
          ],
        ),
        textStyle: theme.textTheme.bodyMedium?.copyWith(fontSize: 13),
        child: AFIconButton(
          padding: EdgeInsets.zero,
          hoverColor: Colors.transparent,
          splashRadius: 15,
          constraints: const BoxConstraints.tightFor(width: 30, height: 30),
          onPressed: saving ? null : save,
          icon: saving
              ? const SizedBox.square(
                  dimension: 15,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                )
              : const Icon(Symbols.save_rounded, size: 21, weight: 300),
        ),
      ),
    );
  }
}
