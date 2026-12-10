import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_folder_import_dialog.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_import_dialog.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_manual_editor.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_web_import_dialog.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

export 'knowledge_base_import_dialog.dart' show KnowledgeBaseAddition;

Future<bool?> showKnowledgeBaseAddition(
  BuildContext context,
  KnowledgeBase base,
  KnowledgeBaseService service,
  KnowledgeBaseAddition addition, {
  String? documentId,
}) async {
  if (addition == KnowledgeBaseAddition.folder && (kIsWeb || !base.canWrite)) {
    return false;
  }
  final workspaceBloc = addition == KnowledgeBaseAddition.notes ||
          addition == KnowledgeBaseAddition.folder
      ? context.read<UserWorkspaceBloc?>()
      : null;
  final state = workspaceBloc?.state;
  final workspaceName = [
    if (state?.currentWorkspace case final current?) current,
    ...?state?.workspaces
  ]
      .where((workspace) =>
          workspace.workspaceId == base.workspaceId &&
          workspace.name.isNotEmpty)
      .firstOrNull
      ?.name;
  if (addition == KnowledgeBaseAddition.notes &&
      workspaceBloc?.state.currentWorkspace?.workspaceId != base.workspaceId) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(knowledgeBaseImportWorkspaceError(context))),
    );
    return false;
  }
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => switch (addition) {
      KnowledgeBaseAddition.editor => KnowledgeBaseManualEditor(
          base: base,
          service: service,
          documentId: documentId,
        ),
      KnowledgeBaseAddition.folder => KnowledgeBaseFolderImportDialog(
          base: base,
          service: service,
          workspaceName: workspaceName,
        ),
      KnowledgeBaseAddition.files => KnowledgeBaseFileImportDialog(
          base: base,
          service: service,
        ),
      KnowledgeBaseAddition.notes => KnowledgeBaseImportDialog(
          base: base,
          service: service,
          workspaceBloc: workspaceBloc,
        ),
    },
  );
}

class KnowledgeBaseAddMenu extends StatelessWidget {
  const KnowledgeBaseAddMenu({
    super.key,
    required this.canManage,
    required this.canAddContent,
    required this.onAddContent,
    required this.onImportWebPage,
    required this.onLinkDataSource,
    this.onOpenChanged,
    this.iconColor,
  });

  final bool canManage;
  final bool canAddContent;
  final ValueChanged<KnowledgeBaseAddition> onAddContent;
  final VoidCallback onImportWebPage;
  final VoidCallback onLinkDataSource;
  final ValueChanged<bool>? onOpenChanged;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    VoidCallback? add(KnowledgeBaseAddition type) =>
        canAddContent ? () => onAddContent(type) : null;

    final theme = AppFlowyTheme.of(context);
    final materialTheme = Theme.of(context);
    return PopupMenuButton<String>(
      tooltip: kbText(context, '添加资料', 'Add content'),
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(minWidth: 216, maxWidth: 280),
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: materialTheme.colorScheme.onSurface.withValues(alpha: 0.07),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      color: theme.surfaceColorScheme.layer01,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.black.withValues(alpha: 0.14),
      elevation: 4,
      icon: Icon(
        Icons.add,
        size: 18,
        color: iconColor ?? theme.iconColorScheme.primary,
      ),
      onOpened: () => onOpenChanged?.call(true),
      onCanceled: () => onOpenChanged?.call(false),
      itemBuilder: (context) => [
        for (final (id, zh, en, icon, action) in [
          (
            'notes',
            '选择笔记',
            'Select notes',
            FlowySvgs.icon_document_s,
            add(KnowledgeBaseAddition.notes)
          ),
          (
            'files',
            '上传文件',
            'Upload files',
            FlowySvgs.file_upload_s,
            add(KnowledgeBaseAddition.files)
          ),
          (
            'folder',
            '上传文件夹',
            'Upload folder',
            FlowySvgs.file_s,
            kIsWeb ? null : add(KnowledgeBaseAddition.folder)
          ),
          (
            'web',
            '导入网页',
            'Import web page',
            FlowySvgs.ft_link_s,
            onImportWebPage
          ),
          (
            'editor',
            '在线编辑',
            'Edit online',
            FlowySvgs.toolbar_link_edit_m,
            add(KnowledgeBaseAddition.editor),
          ),
          (
            'source',
            '链接数据源',
            'Link data source',
            FlowySvgs.settings_page_earth_m,
            canManage ? onLinkDataSource : null,
          ),
        ])
          PopupMenuItem<String>(
            value: id,
            enabled: action != null,
            onTap: action,
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                FlowySvg(
                  icon,
                  size: const Size.square(16),
                  color: action == null
                      ? materialTheme.disabledColor
                      : theme.iconColorScheme.primary,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    kbText(context, zh, en),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: action == null
                          ? materialTheme.disabledColor
                          : theme.textColorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
      onSelected: (_) => onOpenChanged?.call(false),
    );
  }
}
