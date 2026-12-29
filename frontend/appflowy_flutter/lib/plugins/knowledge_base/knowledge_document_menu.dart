import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart'
    show
        AppFlowyPopover,
        PopoverContainer,
        PopoverController,
        PopoverDirection,
        PopoverTriggerFlags;
import 'package:flutter/material.dart';

enum KnowledgeDocumentAction {
  tags('编辑标签', 'Edit tags', Icons.sell_outlined),
  download('下载', 'Download', Icons.download_outlined),
  edit('在线编辑', 'Edit online', Icons.edit_outlined),
  rebuild('重建知识', 'Rebuild knowledge', Icons.refresh),
  directory('展开目录', 'Expand directory', Icons.folder_outlined),
  move('移动', 'Move', Icons.swap_horiz),
  batch('批量管理', 'Batch manage', Icons.library_add_outlined),
  delete('删除', 'Delete', Icons.delete_outline);

  const KnowledgeDocumentAction(this.zh, this.en, this.icon);
  final String zh, en;
  final IconData icon;
  String label(BuildContext context) => kbText(context, zh, en);
}

class DocumentQuickMenu extends StatefulWidget {
  const DocumentQuickMenu({
    super.key,
    required this.icon,
    required this.onOpen,
    this.onAddTag,
    required this.onDelete,
  });

  final Icon icon;
  final VoidCallback onOpen;
  final VoidCallback? onAddTag;
  final VoidCallback? onDelete;

  @override
  State<DocumentQuickMenu> createState() => _DocumentQuickMenuState();
}

class _DocumentQuickMenuState extends State<DocumentQuickMenu> {
  final _controller = PopoverController();

  @override
  Widget build(BuildContext context) => AppFlowyPopover(
        key: ValueKey((widget.onAddTag != null, widget.onDelete != null)),
        controller: _controller,
        triggerActions: PopoverTriggerFlags.none,
        direction: PopoverDirection.bottomWithRightAligned,
        constraints: const BoxConstraints.tightFor(width: 156),
        decorationColor: Theme.of(context).brightness == Brightness.dark
            ? AppFlowyPrimitiveTokens.neutral900
            : null,
        popupBuilder: (menuContext) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AFTextMenuItem(
              title: kbText(context, '打开文档', 'Open document'),
              onTap: () {
                PopoverContainer.of(menuContext).closeAll();
                widget.onOpen();
              },
            ),
            AFTextMenuItem(
              title: kbText(context, '添加标签', 'Add tag'),
              onTap: widget.onAddTag == null
                  ? null
                  : () {
                      PopoverContainer.of(menuContext).closeAll();
                      widget.onAddTag?.call();
                    },
            ),
            const Divider(height: 9, indent: 10, endIndent: 10),
            AFTextMenuItem(
              title: kbText(context, '删除文档', 'Delete document'),
              titleColor: widget.onDelete == null
                  ? null
                  : Theme.of(context).colorScheme.error,
              onTap: widget.onDelete == null
                  ? null
                  : () {
                      PopoverContainer.of(menuContext).closeAll();
                      widget.onDelete?.call();
                    },
            ),
          ],
        ),
        child: SizedBox.square(
          dimension: 28,
          child: AFIconButton(
            tooltip: kbText(context, '更多操作', 'More actions'),
            padding: EdgeInsets.zero,
            icon: widget.icon,
            onPressed: _controller.toggle,
          ),
        ),
      );
}

class DocumentMoreButton extends StatelessWidget {
  const DocumentMoreButton({
    super.key,
    required this.entry,
    required this.base,
    required this.deleting,
    required this.onSelected,
  });
  final Map<String, dynamic> entry;
  final KnowledgeBase base;
  final bool deleting;
  final ValueChanged<KnowledgeDocumentAction> onSelected;

  @override
  Widget build(BuildContext context) {
    final canWrite = base.canWrite;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final button = SizedBox.square(
      dimension: 28,
      child: AFPopupMenuButton<KnowledgeDocumentAction>(
        tooltip: '',
        icon: Icon(
          Icons.more_horiz,
          size: 19,
          semanticLabel: kbText(context, '更多操作', 'More actions'),
        ),
        padding: EdgeInsets.zero,
        position: PopupMenuPosition.under,
        constraints: const BoxConstraints(minWidth: 196, maxWidth: 260),
        color: colors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 5,
        shadowColor: Colors.black26,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colors.onSurface.withAlpha(16)),
        ),
        clipBehavior: Clip.antiAlias,
        menuPadding: const EdgeInsets.symmetric(vertical: 6),
        onSelected: onSelected,
        itemBuilder: (_) {
          final items = <PopupMenuEntry<KnowledgeDocumentAction>>[];
          for (final action in KnowledgeDocumentAction.values) {
            final isDelete = action == KnowledgeDocumentAction.delete;
            final enabled = switch (action) {
              KnowledgeDocumentAction.directory => true,
              KnowledgeDocumentAction.delete =>
                canWrite && !deleting && canDeleteDocument(entry),
              KnowledgeDocumentAction.download => canWrite &&
                  (entry['can_download'] ??
                          (entry['type'] != 'url' &&
                              entry['type'] != 'folder')) ==
                      true,
              KnowledgeDocumentAction.edit => entry['is_note'] == true
                  ? base.sourceNoteId(entry) != null
                  : canWrite &&
                      entry['status'] != 'deleting' &&
                      (entry['can_edit'] ?? entry['type'] == 'manual') == true,
              _ => canWrite,
            };
            if (isDelete) {
              items.add(PopupMenuDivider(
                height: 10,
                indent: 14,
                endIndent: 14,
                color: colors.onSurface.withAlpha(20),
              ));
            }
            items.add(PopupMenuItem(
              value: action,
              enabled: enabled,
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Icon(
                    action.icon,
                    size: 18,
                    color: !enabled
                        ? theme.disabledColor
                        : isDelete
                            ? colors.error
                            : colors.onSurface.withAlpha(170),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      action.label(context),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: enabled ? colors.onSurface : theme.disabledColor,
                      ),
                    ),
                  ),
                ],
              ),
            ));
          }
          return items;
        },
      ),
    );
    return Theme(
      data: theme.copyWith(hoverColor: Colors.transparent),
      child: button,
    );
  }
}

bool canDeleteDocument(Map<String, dynamic> entry) =>
    entry['status'] != 'deleting' && entry['status'] != 'moving';

Future<bool?> confirmDocumentDeletion(
  BuildContext context,
  List<Map<String, dynamic>> documents,
) {
  final subject = documents.length == 1
      ? kbText(
          context,
          '「${documents.single['title']}」',
          '“${documents.single['title']}”',
        )
      : kbText(
          context,
          '选中的 ${documents.length} 个文档',
          'the ${documents.length} selected documents',
        );
  return showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(kbText(dialog, '删除文档', 'Delete document')),
      content: Text(
        kbText(
          dialog,
          '确认删除知识库中的$subject？删除后无法恢复。',
          'Delete $subject from this knowledge base? This cannot be undone.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(kbText(dialog, '取消', 'Cancel')),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialog).colorScheme.error,
            foregroundColor: Theme.of(dialog).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(kbText(dialog, '确认删除', 'Confirm deletion')),
        ),
      ],
    ),
  );
}

Future<List<String>?> editKnowledgeTags(
  BuildContext context,
  List<String> tags,
) {
  var value = tags.join('\n');
  return showDialog<List<String>>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(KnowledgeDocumentAction.tags.label(context)),
      content: TextFormField(
        initialValue: value,
        autofocus: true,
        minLines: 3,
        maxLines: 8,
        decoration: InputDecoration(
          labelText: kbText(context, '每行一个标签', 'One tag per line'),
        ),
        onChanged: (text) => value = text,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(kbText(context, '取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            dialog,
            value
                .split('\n')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toSet()
                .toList(),
          ),
          child: Text(kbText(context, '保存', 'Save')),
        ),
      ],
    ),
  );
}

Future<Map<String, dynamic>?> browseKnowledgeDirectory(
  BuildContext context,
  String baseName,
  Map<String, dynamic> entry,
  List<Map<String, dynamic>> documents,
) {
  String folder(Map<String, dynamic> item) =>
      ((item['note_directory'] ?? item['folder_path']) as String? ?? '')
          .split('/')
          .where((p) => p.isNotEmpty)
          .join('/');
  var path = folder(entry);
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (_, update) {
        final prefix = path.isEmpty ? '' : '$path/';
        final folders = <String>{};
        final files = <Map<String, dynamic>>[];
        for (final item in documents) {
          final location = folder(item);
          if (location == path) {
            files.add(item);
          } else if (location.startsWith(prefix)) {
            folders.add(location.substring(prefix.length).split('/').first);
          }
        }
        final names = folders.toList()..sort();
        return AlertDialog(
          title: Text([baseName, if (path.isNotEmpty) path].join(' / ')),
          content: SizedBox(
            width: 440,
            height: 350,
            child: ListView(
              children: [
                if (path.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.arrow_upward),
                    title: Text(kbText(context, '上一级', 'Parent folder')),
                    onTap: () => update(
                      () => path = path
                          .split('/')
                          .take(path.split('/').length - 1)
                          .join('/'),
                    ),
                  ),
                for (final name in names)
                  ListTile(
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(name),
                    onTap: () => update(() => path = '$prefix$name'),
                  ),
                for (final item in files)
                  ListTile(
                    selected: entry['id'] == item['id'],
                    leading: const Icon(Icons.description_outlined),
                    title: Text(item['title'] as String),
                    onTap: () => Navigator.pop(dialog, item),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(kbText(context, '关闭', 'Close')),
            ),
          ],
        );
      },
    ),
  );
}

Future<(KnowledgeDocumentAction, List<String>)?> selectKnowledgeDocuments(
  BuildContext context,
  String id,
  List<Map<String, dynamic>> documents, {
  required bool deleting,
}) {
  final selected = {id};
  final blocked = {
    for (final doc in documents)
      if (!canDeleteDocument(doc)) doc['id'] as String,
  };
  return showDialog<(KnowledgeDocumentAction, List<String>)>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (_, update) => AlertDialog(
        title: Text(KnowledgeDocumentAction.batch.label(context)),
        content: SizedBox(
          width: 440,
          height: 350,
          child: ListView.builder(
            itemCount: documents.length,
            itemBuilder: (_, i) {
              final doc = documents[i];
              final key = doc['id'] as String;
              return CheckboxListTile(
                value: selected.contains(key),
                title: Text(doc['title'] as String),
                onChanged: selected.length >= 200 && !selected.contains(key)
                    ? null
                    : (value) => update(() {
                          if (value == true) {
                            selected.add(key);
                          } else {
                            selected.remove(key);
                          }
                        }),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(kbText(context, '取消', 'Cancel')),
          ),
          for (final action in [
            KnowledgeDocumentAction.rebuild,
            KnowledgeDocumentAction.move,
            KnowledgeDocumentAction.delete,
          ])
            TextButton(
              onPressed: selected.isEmpty ||
                      (action == KnowledgeDocumentAction.delete &&
                          (deleting || selected.any(blocked.contains)))
                  ? null
                  : () => Navigator.pop(
                        dialog,
                        (action, selected.toList()),
                      ),
              child: Text(action.label(context)),
            ),
        ],
      ),
    ),
  );
}
