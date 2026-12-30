import 'package:appflowy/workspace/presentation/widgets/user_avatar.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

String historyTime(BuildContext context, DateTime time) => DateFormat(
      context.locale.languageCode == 'zh' ? 'M月d日 HH:mm' : 'MMM d, HH:mm',
      context.locale.toString(),
    ).format(time);

String _typeKey(String type) => switch (type) {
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

WidgetStateProperty<Color?> _timelineOverlay(BuildContext context) {
  final ink = Theme.of(context).brightness == Brightness.dark
      ? Colors.white
      : Colors.black;
  return WidgetStateProperty.resolveWith((states) {
    if (states.contains(WidgetState.focused)) {
      return ink.withValues(alpha: .10);
    }
    return states.contains(WidgetState.hovered)
        ? ink.withValues(alpha: .05)
        : null;
  });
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
            ? colors.brightness == Brightness.dark
                ? AppFlowyPrimitiveTokens.neutral900
                : colors.onSurface.withValues(alpha: expanded ? .05 : .035)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          selected: active,
          expanded: expanded,
          button: true,
          child: InkWell(
            onTap: onSelect,
            overlayColor: _timelineOverlay(context),
            splashFactory: NoSplash.splashFactory,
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
                            fontSize: 15,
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
                              Icon(
                                Icons.circle,
                                color: muted,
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
                                    fontSize: 12,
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
  final VoidCallback? onTap;

  String _summary(String author) {
    final types = <String>{};
    var deletedOnly = true;
    for (final edit in edits) {
      if (!edit.deleted) deletedOnly = false;
      if (types.length < 3) {
        final type = edit.blockType.isNotEmpty
            ? edit.blockType
            : legacyType(edit.blockId);
        types.add(_typeKey(type));
      }
      if (types.length >= 3 && !deletedOnly) break;
    }
    final action = deletedOnly ? 'deleted' : 'edited';
    if (types.length >= 3) {
      return 'versionHistory.${action}Multiple'.tr(namedArgs: {'name': author});
    }

    final first = types.contains('heading') ? 'heading' : types.first;
    final label = 'versionHistory.$first'.tr();
    final content = types.length == 1
        ? label
        : 'versionHistory.contentPair'.tr(
            namedArgs: {
              'first': label,
              'second':
                  'versionHistory.${types.firstWhere((t) => t != first)}'.tr(),
            },
          );
    return 'versionHistory.$action'.tr(
      namedArgs: {'name': author, 'block': content},
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final editor = edits.where((e) => e.editorName.isNotEmpty).firstOrNull;
    final name = editor?.editorName ?? '';
    final url = editor?.avatarUrl ?? '';
    final names =
        edits.map((e) => e.editorName).where((s) => s.isNotEmpty).toSet();
    final author = names.length > 1
        ? 'versionHistory.editorGroup'.tr(namedArgs: {'name': name})
        : name;
    final title = editor == null ? fallback : _summary(author);
    return Stack(
      children: [
        if (selected && colors.brightness == Brightness.dark)
          Positioned.fill(
            child: Ink(
              decoration: BoxDecoration(
                color: AppFlowyPrimitiveTokens.neutral900,
                borderRadius: BorderRadius.circular(7),
              ),
            ),
          ),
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
            overlayColor: _timelineOverlay(context),
            splashFactory: NoSplash.splashFactory,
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
                          message: names.length > 1
                              ? names.join(
                                  context.locale.languageCode == 'zh'
                                      ? '、'
                                      : ', ',
                                )
                              : title,
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.45,
                              fontWeight:
                                  selected ? FontWeight.w500 : FontWeight.w400,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          time,
                          style: TextStyle(
                            fontSize: 15,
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
