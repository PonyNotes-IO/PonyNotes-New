import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

class KnowledgeBaseAddMenu extends StatelessWidget {
  const KnowledgeBaseAddMenu({
    super.key,
    required this.canManage,
    required this.onImportWebPage,
    required this.onLinkDataSource,
    this.onOpenChanged,
    this.iconColor,
  });

  final bool canManage;
  final VoidCallback onImportWebPage;
  final VoidCallback onLinkDataSource;
  final ValueChanged<bool>? onOpenChanged;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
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
          ('notes', '选择笔记', 'Select notes', FlowySvgs.icon_document_s, null),
          ('files', '上传文件', 'Upload files', FlowySvgs.file_upload_s, null),
          ('folder', '上传文件夹', 'Upload folder', FlowySvgs.file_s, null),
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
            null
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
