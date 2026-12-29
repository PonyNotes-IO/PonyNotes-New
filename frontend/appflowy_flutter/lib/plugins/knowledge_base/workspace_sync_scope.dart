part of 'knowledge_base_data_source_editor.dart';

extension on _KnowledgeBaseDataSourceEditorState {
  String get _scopeLimitMessage =>
      text('最多选择 50 项同步内容。', 'Select up to 50 items.');

  bool _scopeSelectable(String id) =>
      !_explicitPages || _resources[id]?['type'] == 'page';

  String? _scopeParent(String id) => _resources[id]?['parent_id'] as String?;

  Future<void> _expandScope(Map<String?, List<String>> children) =>
      _run(() async {
        // Only expand the branches already in the tree; don't crawl remote descendants.
        final branches = [
          for (final entry in _resources.entries)
            if (children.containsKey(entry.key) ||
                entry.value['has_children'] == true)
              entry.key,
        ];
        for (final id in branches) {
          if (_expanded.contains(id)) continue;
          if (children.containsKey(id) || _loaded.contains(id)) {
            _expanded.add(id);
          } else {
            await _fetchResources(id);
            if (!mounted) return;
          }
        }
      });

  Widget _workspaceScopePicker() {
    final children = <String?, List<String>>{};
    for (final id in _resources.keys) {
      final parent = _scopeParent(id);
      (children[_resources.containsKey(parent) ? parent : null] ??= []).add(id);
    }
    final roots = children[null] ?? const <String>[];
    final selectable = (_explicitPages ? _resources.keys : roots)
        .where(_scopeSelectable)
        .toSet();
    final allSelected = selectable.isNotEmpty && selectable.every(_covered);
    final selectedAncestors = <String>{};
    for (final id in _ids) {
      var parent = _scopeParent(id);
      while (parent != null && selectedAncestors.add(parent)) {
        parent = _scopeParent(parent);
      }
    }

    final rows = <(String, int)>[];
    final visited = <String>{};
    void append(String id, int depth) {
      if (!visited.add(id)) return;
      rows.add((id, depth));
      if (_expanded.contains(id)) {
        for (final child in children[id] ?? const <String>[]) {
          append(child, depth + 1);
        }
      }
    }

    for (final id in roots) {
      append(id, 0);
    }
    final unresolved = _ids.where((id) => !_resources.containsKey(id));
    final hasUnexpanded = _resources.entries.any(
      (entry) =>
          !_expanded.contains(entry.key) &&
          (children.containsKey(entry.key) ||
              entry.value['has_children'] == true),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _workspaceSectionTitle(text('选择范围', 'Choose scope')),
            Text(
              text('选择要同步的内容空间/文件夹', 'Choose the spaces or folders to sync'),
              style: _typeStyle(12, color: _muted),
            ),
          ],
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                text('已选${_ids.length}项', '${_ids.length} selected'),
                style: _typeStyle(12, color: _muted),
              ),
            ),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Tooltip(
                  message: text(
                    '仅选择已加载的内容，最多 50 项。',
                    'Select loaded items only, up to 50.',
                  ),
                  child: _scopeAction(
                    allSelected
                        ? text('取消全选', 'Clear all')
                        : text('全选', 'Select all'),
                    selectable.isEmpty
                        ? null
                        : () => _updateWorkspace(() {
                              _error = null;
                              if (allSelected) {
                                _ids.removeWhere(_resources.containsKey);
                              } else {
                                for (final id in selectable) {
                                  if (_covered(id)) continue;
                                  if (_ids.length >= 50) {
                                    _error = _scopeLimitMessage;
                                    break;
                                  }
                                  _ids.add(id);
                                }
                              }
                              _dirty = true;
                            }),
                    primary: true,
                  ),
                ),
                Text('·', style: _typeStyle(12, color: _muted)),
                _scopeAction(
                  text('展开子项', 'Expand subitems'),
                  hasUnexpanded ? () => _expandScope(children) : null,
                ),
                Text('·', style: _typeStyle(12, color: _muted)),
                _scopeAction(
                  text('收起子项', 'Collapse subitems'),
                  _expanded.isEmpty
                      ? null
                      : () => _updateWorkspace(_expanded.clear),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: _dark
                  ? _ink.withValues(alpha: 0.045)
                  : const Color(0xFFF7F7F7),
              borderRadius: BorderRadius.circular(18),
            ),
            child: !_loaded.contains('') || rows.isEmpty
                ? SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_busy)
                          Text(text('正在加载资源…', 'Loading resources…'))
                        else if (_loaded.contains(''))
                          Text(
                            text(
                              '没有可访问资源，请检查应用授权范围。',
                              'No accessible resources. Check the app permissions.',
                            ),
                          ),
                        if (!_busy)
                          _scopeAction(
                            text('加载资源', 'Load resources'),
                            _loadResources,
                          ),
                        _unloadedScopeSelections(unresolved),
                      ],
                    ),
                  )
                : ListView.builder(
                    key: const ValueKey('workspace-scope-tree'),
                    padding: const EdgeInsets.fromLTRB(4, 9, 8, 9),
                    itemCount: rows.length + 1,
                    itemBuilder: (context, index) {
                      if (index == rows.length) {
                        return _unloadedScopeSelections(unresolved);
                      }
                      final (id, depth) = rows[index];
                      final hasChildren = children.containsKey(id);
                      return _scopeRow(
                        id,
                        depth,
                        hasChildren: hasChildren,
                        partiallySelected: selectedAncestors.contains(id),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  Widget _unloadedScopeSelections(Iterable<String> ids) {
    if (ids.isEmpty || (_explicitPages && !_loaded.contains(''))) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Wrap(
        spacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            _explicitPages
                ? text(
                    '以下页面不在已加载的列表中，仍保留在同步范围内。',
                    'These pages are not in the current list and remain selected.',
                  )
                : text('未加载的已选内容', 'Selected items not loaded'),
            style: _typeStyle(12, color: _muted),
          ),
          for (final (index, id) in ids.indexed)
            InputChip(
              tooltip: _explicitPages ? id : null,
              label: Text(
                _explicitPages
                    ? text('未找到页面 ${index + 1}', 'Unlisted page ${index + 1}')
                    : id,
                overflow: TextOverflow.ellipsis,
              ),
              onDeleted: _busy ? null : () => _select(id, false),
            ),
        ],
      ),
    );
  }

  Widget _scopeAction(
    String label,
    VoidCallback? action, {
    bool primary = false,
  }) =>
      TextButton(
        onPressed: _busy ? null : action,
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 27),
          foregroundColor: primary ? _accent : _muted,
          disabledForegroundColor: _muted.withValues(alpha: 0.72),
          overlayColor: _ink,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
          textStyle: _typeStyle(12, strong: true),
        ),
        child: Text(label),
      );

  Widget _scopeRow(
    String id,
    int depth, {
    required bool hasChildren,
    required bool partiallySelected,
  }) {
    final resource = _resources[id]!;
    final name = resource['name'] as String;
    final expandable = hasChildren || resource['has_children'] == true;
    final expanded = _expanded.contains(id);
    final parent = _scopeParent(id);
    final inherited = !_explicitPages && parent != null && _covered(parent);
    final checked = _covered(id);
    final green = _dark ? const Color(0xFF8ACBAB) : const Color(0xFF459D73);
    final folder = (depth == 0 && expandable) ||
        const ['folder', 'space', 'database'].contains(resource['type']);
    final toggle = _busy || inherited || !_scopeSelectable(id)
        ? null
        : (bool? _) => _select(id, !checked);
    return Padding(
      padding: EdgeInsetsDirectional.only(start: depth.clamp(0, 6) * 20.0),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Row(
          children: [
            SizedBox(
              width: 16,
              child: expandable
                  ? AFIconButton(
                      tooltip: expanded
                          ? text('收起 $name', 'Collapse $name')
                          : text('展开 $name', 'Expand $name'),
                      onPressed: _busy
                          ? null
                          : () {
                              if (expanded) {
                                _updateWorkspace(() => _expanded.remove(id));
                              } else if (hasChildren || _loaded.contains(id)) {
                                _updateWorkspace(() => _expanded.add(id));
                              } else {
                                unawaited(_loadResources(id));
                              }
                            },
                      icon: Icon(
                        expanded ? Icons.expand_more : Icons.chevron_right,
                      ),
                      iconSize: 14,
                      color: _muted,
                      hoverColor: _ink.withValues(alpha: 0.08),
                      focusColor: _ink.withValues(alpha: 0.16),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minHeight: 32),
                    )
                  : null,
            ),
            SizedBox.square(
              dimension: 24,
              child: Transform.scale(
                scale: 0.88,
                child: Checkbox(
                  key: ValueKey('scope-$id'),
                  semanticLabel: name,
                  tristate: true,
                  value: checked ? true : (partiallySelected ? null : false),
                  onChanged: toggle,
                  shape: const CircleBorder(),
                  side: BorderSide(color: _ink.withValues(alpha: 0.17)),
                  fillColor: WidgetStateProperty.resolveWith(
                    (states) => states.contains(WidgetState.selected)
                        ? green
                        : Colors.transparent,
                  ),
                  overlayColor:
                      WidgetStatePropertyAll(_ink.withValues(alpha: 0.10)),
                  checkColor: _dark ? const Color(0xFF18352A) : Colors.white,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              folder ? Icons.folder_outlined : Icons.description_outlined,
              size: 18,
              color: _muted,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Tooltip(
                message: name,
                child: Text(name, style: _typeStyle(14, strong: true)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
