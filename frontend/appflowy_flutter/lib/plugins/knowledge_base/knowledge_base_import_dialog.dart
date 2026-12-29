import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

enum KnowledgeBaseAddition { notes, files, folder, editor }

enum _NoteScope { all, private, collaborative, other }

String knowledgeBaseImportWorkspaceError(BuildContext context) => kbText(
      context,
      '只能向当前工作区的知识库导入笔记。请在当前工作区重新打开导入。',
      'Notes can only be imported into a knowledge base in the current workspace. Reopen the import there.',
    );

class KnowledgeBaseImportDialog extends StatefulWidget {
  const KnowledgeBaseImportDialog({
    super.key,
    required this.base,
    required this.service,
    this.workspaceBloc,
  });

  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final UserWorkspaceBloc? workspaceBloc;

  @override
  State<KnowledgeBaseImportDialog> createState() =>
      _KnowledgeBaseImportDialogState();
}

class _KnowledgeBaseImportDialogState extends State<KnowledgeBaseImportDialog> {
  static const _batchLimit = 20;
  final _items = <_ImportItem>[];
  final _selected = <_ImportItem>{};
  final _finished = <_ImportItem, String>{};
  final _errors = <_ImportItem, String>{};
  final _collapsedSpaces = <(_NoteScope, String)>{};
  final _collapsedScopes = <_NoteScope>{};
  final _filterFocus = FocusNode();
  bool _busy = false;
  bool _changed = false;
  String _query = '';
  String? _error;
  _NoteScope _filter = _NoteScope.all;

  bool _workspaceChanged = false;
  bool get _canImportNotes =>
      !_workspaceChanged &&
      widget.workspaceBloc?.state.currentWorkspace?.workspaceId ==
          widget.base.workspaceId;
  Map<String, String> get _noteTarget => {
        ...widget.base.target,
        'source_workspace_id': widget.base.workspaceId,
      };
  String text(String zh, String en) => kbText(context, zh, en);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pick();
    });
  }

  @override
  void dispose() {
    _filterFocus.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_canImportNotes) return;
      final result =
          await widget.service.post('note_import_options', _noteTarget);
      if (!mounted || !_canImportNotes) return;
      setState(() {
        for (final note in (result['notes'] as List).cast<Map>()) {
          _items.add(
            _ImportItem(
              note['title'] as String,
              path: note['path'] as String,
              noteId: note['id'] as String,
              scope: switch (note['is_private']) {
                true => _NoteScope.private,
                false => _NoteScope.collaborative,
                _ when widget.base.visibility == 'shared' =>
                  _NoteScope.collaborative,
                _ => _NoteScope.other,
              },
              space: note['space_name'] as String?,
            ),
          );
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = kbError(context, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (!_canImportNotes) return;
    final batch = _selected.toList();
    setState(() {
      _busy = true;
      _error = null;
      for (final item in batch) {
        _errors.remove(item);
      }
    });
    try {
      final result = await widget.service.post('import_notes', {
        ..._noteTarget,
        'note_ids': [for (final item in batch) item.noteId],
      });
      if (!mounted) return;
      final outcomes = {
        for (final row in (result['results'] as List).cast<Map>())
          row['id']: row,
      };
      setState(() {
        for (final item in batch) {
          final row = outcomes[item.noteId];
          switch (row?['outcome']) {
            case 'created' || 'updated':
              _finish(item, text('已提交解析', 'Submitted for indexing'));
            case 'unchanged':
              _finish(
                item,
                text('内容未变更', 'Already up to date'),
                changed: false,
              );
            default:
              _errors[item] = kbError(
                context,
                KnowledgeBaseException(
                  row?['error'] as int? ?? 503,
                  action: 'import_notes',
                ),
              );
          }
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = kbError(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _finish(_ImportItem item, String message, {bool changed = true}) {
    _finished[item] = message;
    _selected.remove(item);
    _changed |= changed;
  }

  @override
  Widget build(BuildContext context) {
    final workspaceBloc = widget.workspaceBloc;
    if (workspaceBloc != null) {
      return BlocListener<UserWorkspaceBloc, UserWorkspaceState>(
        bloc: workspaceBloc,
        listenWhen: (previous, current) =>
            previous.currentWorkspace?.workspaceId !=
            current.currentWorkspace?.workspaceId,
        listener: (_, state) {
          if (state.currentWorkspace?.workspaceId == widget.base.workspaceId) {
            return;
          }
          setState(() {
            _workspaceChanged = true;
            _items.clear();
            _selected.clear();
          });
        },
        child: _buildDialog(context),
      );
    }
    return _buildDialog(context);
  }

  String _scopeLabel(_NoteScope scope) => switch (scope) {
        _NoteScope.all => text('全部笔记', 'All notes'),
        _NoteScope.private => text('私有笔记', 'Private notes'),
        _NoteScope.collaborative => text('协作笔记', 'Collaborative notes'),
        _NoteScope.other => text('工作区笔记', 'Workspace notes'),
      };

  Widget _buildScopeFilter(
    KnowledgeBaseStyle style, {
    required bool enabled,
    required double maxWidth,
  }) {
    final label = Theme.of(context).textTheme.labelLarge?.merge(style.label) ??
        style.label;
    final accentFill =
        style.accent.withValues(alpha: style.isDark ? 0.18 : 0.09);
    final accentBorder = style.accent.withValues(alpha: 0.45);
    final itemShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );

    return Padding(
      padding: const EdgeInsets.all(4),
      child: MenuAnchor(
        childFocusNode: _filterFocus,
        consumeOutsideTap: true,
        alignmentOffset: const Offset(0, 8),
        style: MenuStyle(
          alignment: AlignmentDirectional.bottomStart,
          padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
          backgroundColor: WidgetStatePropertyAll(style.surface),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shadowColor:
              WidgetStatePropertyAll(Colors.black.withValues(alpha: 0.24)),
          elevation: const WidgetStatePropertyAll(6),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: style.border),
            ),
          ),
        ),
        menuChildren: [
          for (final scope in const [
            _NoteScope.all,
            _NoteScope.private,
            _NoteScope.collaborative,
          ])
            Semantics(
              selected: scope == _filter,
              child: MenuItemButton(
                onPressed:
                    enabled ? () => setState(() => _filter = scope) : null,
                style: MenuItemButton.styleFrom(
                  minimumSize: const Size(154, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.standard,
                  backgroundColor: scope == _filter ? accentFill : null,
                  foregroundColor: style.primary,
                  overlayColor: style.secondary,
                  textStyle: label.copyWith(
                    fontWeight:
                        scope == _filter ? FontWeight.w600 : FontWeight.w400,
                  ),
                  shape: itemShape,
                ),
                trailingIcon: SizedBox(
                  width: 16,
                  child: scope == _filter
                      ? Icon(Icons.check_rounded, size: 16, color: style.accent)
                      : null,
                ),
                child: Text(_scopeLabel(scope)),
              ),
            ),
        ],
        builder: (context, controller, _) {
          final open = controller.isOpen;
          final active = enabled && (open || _filter != _NoteScope.all);
          return Tooltip(
            message: text('筛选笔记', 'Filter notes'),
            child: Semantics(
              expanded: open,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: TextButton(
                  focusNode: _filterFocus,
                  onPressed: enabled
                      ? () => open ? controller.close() : controller.open()
                      : null,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.standard,
                    foregroundColor: style.primary,
                    disabledForegroundColor: style.muted,
                    backgroundColor: active ? accentFill : style.surface,
                    disabledBackgroundColor: Colors.transparent,
                    overlayColor: active ? style.accent : style.secondary,
                    textStyle: label.copyWith(fontWeight: FontWeight.w600),
                    side:
                        BorderSide(color: active ? accentBorder : style.border),
                    shape: itemShape,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          _scopeLabel(_filter),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        open
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 16,
                        color: active ? style.accent : style.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDialog(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final unavailable = !_canImportNotes;
    final interactive = !_busy && !unavailable;
    final visible = unavailable
        ? <_ImportItem>[]
        : _items
            .where(
              (item) =>
                  (_filter == _NoteScope.all || item.scope == _filter) &&
                  item.matches(_query),
            )
            .toList();
    final panel = style.isDark ? style.fill : const Color(0xFFF7F7F7);
    final accent = style.accent;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );

    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: style.surface,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
        child: SizedBox(
          width: 760,
          height: 760,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  text('选择笔记', 'Select notes'),
                  style: style.title.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 20),
                Material(
                  color: panel,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: style.border),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) => Row(
                      children: [
                        _buildScopeFilter(
                          style,
                          enabled: interactive,
                          maxWidth: constraints.maxWidth * 0.55,
                        ),
                        Expanded(
                          child: TextField(
                            enabled: interactive,
                            onChanged: (value) => setState(
                              () => _query = value.trim().toLowerCase(),
                            ),
                            style: style.label.copyWith(color: style.primary),
                            decoration: InputDecoration(
                              hintText: text('搜索笔记', 'Search notes'),
                              hintStyle:
                                  style.label.copyWith(color: style.muted),
                              prefixIcon: Icon(
                                Icons.search,
                                size: 17,
                                color: style.muted,
                              ),
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 32,
                              ),
                              isDense: true,
                              contentPadding:
                                  const EdgeInsetsDirectional.fromSTEB(
                                0,
                                10,
                                10,
                                10,
                              ),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              disabledBorder: InputBorder.none,
                              filled: false,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: Material(
                    color: panel,
                    borderRadius: BorderRadius.circular(18),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_busy) const LinearProgressIndicator(),
                        Expanded(
                          child: _buildResults(style, visible, unavailable),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  overflowSpacing: 10,
                  children: [
                    Wrap(
                      spacing: 14,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: text('已选中 ', 'Selected ')),
                              TextSpan(
                                text: '${_selected.length}',
                                style: TextStyle(
                                  color: accent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              TextSpan(
                                text: _selected.length == _batchLimit
                                    ? text(
                                        ' 篇笔记（已达上限）',
                                        ' notes (limit reached)',
                                      )
                                    : text(' 篇笔记', ' notes'),
                              ),
                            ],
                          ),
                          style: style.label,
                          semanticsLabel: text(
                            '已选中 ${_selected.length} 篇笔记，最多 $_batchLimit 篇',
                            'Selected ${_selected.length} notes, up to $_batchLimit',
                          ),
                        ),
                        TextButton(
                          onPressed: interactive && _selected.isNotEmpty
                              ? () => setState(_selected.clear)
                              : null,
                          style: TextButton.styleFrom(
                            foregroundColor: accent,
                            minimumSize: const Size(0, 36),
                            padding: EdgeInsets.zero,
                          ),
                          child: Text(text('清空全部', 'Clear all')),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 12,
                      children: [
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => Navigator.of(context).pop(_changed),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: style.primary,
                            minimumSize: const Size(94, 36),
                            side: BorderSide(color: style.border),
                            shape: shape,
                          ),
                          child: Text(
                            _finished.isEmpty
                                ? text('取消', 'Cancel')
                                : text('关闭', 'Close'),
                          ),
                        ),
                        FilledButton(
                          onPressed: interactive && _selected.isNotEmpty
                              ? _submit
                              : null,
                          style: FilledButton.styleFrom(
                            backgroundColor: KnowledgeBaseStyle.orange,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(94, 36),
                            shape: shape,
                          ),
                          child: Text(text('导入', 'Import')),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildResults(
    KnowledgeBaseStyle style,
    List<_ImportItem> visible,
    bool unavailable,
  ) {
    final errorColor = Theme.of(context).colorScheme.error;
    final error =
        unavailable ? knowledgeBaseImportWorkspaceError(context) : _error;
    final groups = <_NoteScope, Map<String, List<_ImportItem>>>{};
    for (final item in visible) {
      final spaces = groups.putIfAbsent(item.scope, () => {});
      final space = item.space ??
          widget.workspaceBloc?.state.currentWorkspace?.name ??
          '';
      spaces.putIfAbsent(space, () => []).add(item);
    }
    final rows = <Widget>[
      if (error != null)
        Text(error, style: style.label.copyWith(color: errorColor)),
      if (!unavailable && !_busy && _error != null && _items.isEmpty)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: _pick,
            child: Text(text('重试', 'Retry')),
          ),
        ),
      if (visible.isEmpty && !_busy && error == null)
        Text(text('没有符合条件的笔记', 'No matching notes'), style: style.label),
    ];
    for (final scope in _NoteScope.values) {
      final spaces = groups[scope];
      if (spaces == null) continue;
      final expanded = _query.isNotEmpty || !_collapsedScopes.contains(scope);
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 14));
      rows.add(
        _disclosure(
          label: _scopeLabel(scope),
          expanded: expanded,
          style: style.label.copyWith(
            color: style.accent,
            fontWeight: FontWeight.w600,
          ),
          onTap: _query.isEmpty
              ? () => setState(() {
                    expanded
                        ? _collapsedScopes.add(scope)
                        : _collapsedScopes.remove(scope);
                  })
              : null,
        ),
      );
      if (!expanded) continue;
      for (final MapEntry(key: space, value: items) in spaces.entries) {
        final key = (scope, space);
        final spaceExpanded =
            _query.isNotEmpty || !_collapsedSpaces.contains(key);
        final available = items.where((item) => !_finished.containsKey(item));
        final selected = available.where(_selected.contains).length;
        final allSelected = selected > 0 && selected == available.length;
        final selectable = !_busy &&
            (selected > 0 ||
                (available.isNotEmpty && _selected.length < _batchLimit));
        rows.add(
          Row(
            children: [
              Semantics(
                label: text('选择分组中的笔记', 'Select notes in group'),
                checked: allSelected,
                mixed: selected > 0 && !allSelected,
                child: AFIconButton(
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints.tightFor(width: 32, height: 30),
                  padding: EdgeInsets.zero,
                  onPressed: selectable
                      ? () => setState(() {
                            if (allSelected ||
                                _selected.length == _batchLimit) {
                              _selected.removeAll(available);
                            } else {
                              _selected.addAll(
                                available
                                    .where((item) => !_selected.contains(item))
                                    .take(_batchLimit - _selected.length)
                                    .toList(),
                              );
                            }
                          })
                      : null,
                  icon: _selectionIcon(
                    style,
                    allSelected,
                    mixed: selected > 0 && !allSelected,
                  ),
                ),
              ),
              Expanded(
                child: _disclosure(
                  label: space.isEmpty
                      ? text('当前工作区', 'Current workspace')
                      : space,
                  expanded: spaceExpanded,
                  leading: Icons.folder_outlined,
                  style: style.label.copyWith(
                    color: style.primary,
                    fontWeight: FontWeight.w600,
                  ),
                  onTap: _query.isEmpty
                      ? () => setState(() {
                            spaceExpanded
                                ? _collapsedSpaces.add(key)
                                : _collapsedSpaces.remove(key);
                          })
                      : null,
                ),
              ),
            ],
          ),
        );
        if (spaceExpanded) {
          for (final item in items) {
            rows.add(_buildNoteRow(style, item, errorColor));
          }
        }
      }
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      itemCount: rows.length,
      itemBuilder: (context, index) => rows[index],
    );
  }

  Widget _disclosure({
    required String label,
    required bool expanded,
    required TextStyle style,
    required VoidCallback? onTap,
    IconData? leading,
  }) {
    return Semantics(
      expanded: expanded,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 30),
          child: Row(
            children: [
              if (leading != null) ...[
                Icon(leading, size: 16, color: style.color),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                expanded ? Icons.expand_more : Icons.chevron_right,
                size: 15,
                color: style.color?.withValues(alpha: 0.65),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNoteRow(
    KnowledgeBaseStyle style,
    _ImportItem item,
    Color errorColor,
  ) {
    final done = _finished[item];
    final error = _errors[item];
    final selected = _selected.contains(item);
    final enabled =
        !_busy && done == null && (selected || _selected.length < _batchLimit);
    return Semantics(
      checked: selected || done != null,
      enabled: enabled,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: enabled
            ? () => setState(() {
                  if (selected) {
                    _selected.remove(item);
                  } else {
                    _selected.add(item);
                  }
                })
            : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 30),
          child: Row(
            children: [
              SizedBox(
                width: 32,
                child: _selectionIcon(style, selected || done != null),
              ),
              Icon(Icons.description_outlined, size: 16, color: style.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Tooltip(
                        message: item.path ?? item.name,
                        child: Text(
                          item.name.isEmpty
                              ? text('未命名', 'Untitled')
                              : item.name,
                          style: style.label.copyWith(color: style.primary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (done != null || error != null)
                        Text(
                          done ?? error!,
                          style: style.caption.copyWith(
                            color: error == null ? style.secondary : errorColor,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _selectionIcon(
    KnowledgeBaseStyle style,
    bool checked, {
    bool mixed = false,
  }) =>
      Icon(
        checked
            ? Icons.check_circle
            : mixed
                ? Icons.remove_circle
                : Icons.radio_button_unchecked,
        color: checked || mixed
            ? (style.isDark ? const Color(0xFF8ACBAB) : const Color(0xFF459D73))
            : style.muted.withValues(alpha: 0.6),
        size: 18,
      );
}

class _ImportItem {
  const _ImportItem(
    this.name, {
    this.path,
    required this.noteId,
    required this.scope,
    this.space,
  });

  final String name;
  final String? path;
  final String noteId;
  final _NoteScope scope;
  final String? space;

  bool matches(String query) =>
      name.toLowerCase().contains(query) ||
      (path?.toLowerCase().contains(query) ?? false);
}
