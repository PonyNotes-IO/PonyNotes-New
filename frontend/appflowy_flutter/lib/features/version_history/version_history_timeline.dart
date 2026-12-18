import 'package:appflowy/features/version_history/version_history_diff_view.dart';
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
    this.tooltip = '',
  });

  final String date;
  final String label;
  final bool active;
  final bool expanded;
  final VoidCallback? onSelect;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = colors.onSurface.withValues(alpha: .67);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: active
            ? colors.onSurface.withValues(alpha: expanded ? .05 : .035)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          selected: active,
          expanded: expanded,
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
                  SizedBox(
                    width: 28,
                    child: Icon(
                      expanded
                          ? Icons.keyboard_arrow_down
                          : Icons.chevron_right,
                      semanticLabel: (expanded
                              ? 'versionHistory.collapse'
                              : 'versionHistory.expand')
                          .tr(),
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
    );
  }
}

class SnapshotTimelineTile extends StatelessWidget {
  const SnapshotTimelineTile({
    super.key,
    required this.edits,
    required this.time,
    required this.fallback,
    required this.legacyType,
    required this.selected,
    required this.onTap,
  });

  final List<DocumentBlockEditPB> edits;
  final String time;
  final String fallback;
  final String Function(String id) legacyType;
  final bool selected;
  final ValueChanged<List<DocumentBlockEditPB>>? onTap;

  String _summary(BuildContext context, List<DocumentBlockEditPB> activity) {
    if (activity.isEmpty) return fallback;
    final editor = activity.first;
    final separator = context.locale.languageCode == 'zh' ? '、' : ', ';
    final types = activity
        .map(
          (edit) => _typeLabel(
            edit.blockType.isNotEmpty
                ? edit.blockType
                : legacyType(edit.blockId),
          ),
        )
        .toSet()
        .join(separator);
    if (editor.editorName.isEmpty) {
      return '$types · ${'versionHistory.unknownEditor'.tr()}';
    }
    final action =
        editor.deleted ? 'versionHistory.deleted' : 'versionHistory.edited';
    return action.tr(namedArgs: {'name': editor.editorName, 'block': types});
  }

  Widget _line(BuildContext context, List<DocumentBlockEditPB> activity) {
    final title = _summary(context, activity);
    return Tooltip(
      message: title,
      child: InkWell(
        onTap: onTap == null ? null : () => onTap!(activity),
        child: Text(
          title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final name = edits.firstOrNull?.editorName ?? '';
    final url = edits.firstOrNull?.avatarUrl ?? '';
    final groups = <({String name, String avatar, bool deleted}),
        List<DocumentBlockEditPB>>{};
    for (final edit in edits) {
      final key = (
        name: edit.editorName,
        avatar: edit.avatarUrl,
        deleted: edit.deleted,
      );
      (groups[key] ??= []).add(edit);
    }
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
            onTap: onTap == null
                ? null
                : () => onTap!(groups.values.firstOrNull ?? edits),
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
                        if (groups.isEmpty)
                          _line(context, edits)
                        else
                          for (final activity in groups.values)
                            _line(context, activity),
                        const SizedBox(height: 4),
                        Text(
                          time,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.4,
                            color: colors.onSurface.withValues(alpha: .64),
                          ),
                        ),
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
