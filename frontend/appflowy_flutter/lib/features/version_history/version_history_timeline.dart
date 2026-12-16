import 'package:appflowy/features/version_history/version_history_diff.dart';
import 'package:appflowy/features/version_history/version_history_diff_view.dart';
import 'package:appflowy/util/int64_extension.dart';
import 'package:appflowy/workspace/presentation/widgets/user_avatar.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

String historyTime(BuildContext context, DateTime time) => DateFormat(
      context.locale.languageCode == 'zh' ? 'M月d日 HH:mm' : 'MMM d, HH:mm',
      context.locale.toString(),
    ).format(time);

String _typeLabel(String type) {
  final key = switch (type) {
    'heading' => 'heading',
    'paragraph' => 'paragraph',
    'grid' || 'board' || 'calendar' => 'database',
    'image' || 'multi_image' => 'image',
    'simple_table' ||
    'table' ||
    'simple_table_cell' ||
    'simple_table_row' =>
      'table',
    'bulleted_list' ||
    'numbered_list' ||
    'todo_list' ||
    'toggle_list' =>
      'list',
    'code' => 'code',
    'quote' => 'quote',
    'file' => 'file',
    _ => 'block',
  };
  return 'versionHistory.$key'.tr();
}

class VersionTile extends StatelessWidget {
  const VersionTile({
    super.key,
    required this.date,
    required this.label,
    required this.active,
    required this.expanded,
    required this.onSelect,
    required this.onExpand,
    this.tooltip = '',
  });

  final String date;
  final String label;
  final bool active;
  final bool expanded;
  final VoidCallback? onSelect;
  final VoidCallback? onExpand;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = colors.onSurface.withValues(alpha: .67);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: expanded
              ? Border.all(color: colors.onSurface.withValues(alpha: .05))
              : null,
          boxShadow: expanded
              ? const [
                  BoxShadow(
                    color: Color(0x10000000),
                    blurRadius: 10,
                    offset: Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: expanded
              ? colors.surface
              : active
                  ? colors.onSurface.withValues(alpha: .035)
                  : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: Semantics(
            selected: active,
            button: true,
            child: InkWell(
              onTap: onSelect,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 4, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            date,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              height: 1.45,
                              letterSpacing: -.35,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Tooltip(
                            message: tooltip.isEmpty ? label : tooltip,
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.circle,
                                  color: historyAccent,
                                  size: 6,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: muted,
                                      fontSize: 13,
                                      height: 1.4,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (active)
                      IconButton(
                        key: const ValueKey('expand-version'),
                        constraints: const BoxConstraints.tightFor(
                          width: 28,
                          height: 34,
                        ),
                        padding: EdgeInsets.zero,
                        tooltip: (expanded
                                ? 'versionHistory.collapse'
                                : 'versionHistory.expand')
                            .tr(),
                        onPressed: onExpand,
                        icon: Icon(
                          expanded
                              ? Icons.keyboard_arrow_down
                              : Icons.chevron_right,
                          size: 17,
                          color: muted,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

typedef BlockRecord = ({
  HistoryBlock block,
  String type,
  DocumentBlockEditPB? edit
});

List<BlockRecord> blockRecords(
  DocumentDataPB data,
  DocumentDataPB? previous,
  HistoryDiff? diff,
  List<DocumentBlockEditPB> edits,
) {
  final records = <BlockRecord>[];
  final known = <String>{};
  void add(String id, DocumentBlockEditPB? edit) {
    if (id == data.pageId || id == previous?.pageId) return;
    final block = data.blocks[id] ?? previous?.blocks[id];
    if (block == null) return;
    known.add(id);
    records.add(
      (
        block: (id: id, previous: !data.blocks.containsKey(id)),
        type: block.ty,
        edit: edit
      ),
    );
  }

  for (final edit in edits) {
    add(edit.blockId, edit);
  }
  for (final line in diff?.lines ?? const <HistoryDiffLine>[]) {
    if (line.change == HistoryChange.unchanged) continue;
    final id = line.afterId ?? line.beforeId!;
    if (!known.contains(id)) add(id, null);
  }
  return records;
}

class BlockTimelineTile extends StatelessWidget {
  const BlockTimelineTile({
    super.key,
    required this.record,
    required this.selected,
    required this.onTap,
  });

  final BlockRecord record;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final edit = record.edit;
    final name = edit?.editorName ?? '';
    final url = edit?.avatarUrl ?? '';
    final type = _typeLabel(record.type);
    final action = edit?.deleted == true
        ? 'versionHistory.deleted'
        : 'versionHistory.edited';
    final title = name.isEmpty
        ? '$type · ${'versionHistory.unknownEditor'.tr()}'
        : action.tr(namedArgs: {'name': name, 'block': type});
    return Stack(
      children: [
        PositionedDirectional(
          start: 21,
          top: 0,
          bottom: 0,
          child: VerticalDivider(
            width: 1,
            color: colors.onSurface.withValues(alpha: .07),
          ),
        ),
        Semantics(
          selected: selected,
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: name.isEmpty
                        ? Icon(
                            Icons.person_outline,
                            size: 16,
                            color: colors.onSurfaceVariant,
                          )
                        : UserAvatar(
                            iconUrl: url.startsWith('https://') ||
                                    url.startsWith('http://')
                                ? url
                                : '',
                            name: name,
                            size: AFAvatarSize.xs,
                          ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Tooltip(
                          message: title,
                          child: Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.45,
                              fontWeight:
                                  selected ? FontWeight.w500 : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (edit != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            historyTime(context, edit.editedAt.toDateTime()),
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.4,
                              color: colors.onSurface.withValues(alpha: .64),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
