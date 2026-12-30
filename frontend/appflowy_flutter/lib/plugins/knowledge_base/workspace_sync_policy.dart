part of 'knowledge_base_data_source_editor.dart';

extension on _KnowledgeBaseDataSourceEditorState {
  Map<int, String> get _frequencyLabels => {
        30: text('每 30 分钟', 'Every 30 minutes'),
        60: text('每 1 小时', 'Every hour'),
        360: text('每 6 小时', 'Every 6 hours'),
        720: text('每 12 小时', 'Every 12 hours'),
        1440: text('每天（24 小时）', 'Every 24 hours'),
      };

  List<Widget> _workspacePolicy() {
    final labels = _frequencyLabels;
    final surface =
        _dark ? Theme.of(context).colorScheme.surface : Colors.white;
    return [
      _workspaceField(
        text('同步频率', 'Sync frequency'),
        required: true,
        input: LayoutBuilder(
          builder: (context, constraints) => MenuAnchor(
            alignmentOffset: const Offset(0, 8),
            crossAxisUnconstrained: false,
            style: MenuStyle(
              backgroundColor: WidgetStatePropertyAll(surface),
              fixedSize:
                  WidgetStatePropertyAll(Size.fromWidth(constraints.maxWidth)),
              padding: const WidgetStatePropertyAll(EdgeInsets.all(8)),
              elevation: const WidgetStatePropertyAll(3),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: _line),
                ),
              ),
            ),
            menuChildren: [
              for (final entry in labels.entries)
                MenuItemButton(
                  onPressed: _busy
                      ? null
                      : () =>
                          _updateWorkspace(() => _intervalMinutes = entry.key),
                  style: MenuItemButton.styleFrom(
                    minimumSize: const Size(0, 39),
                    backgroundColor: _intervalMinutes == entry.key
                        ? _ink.withValues(alpha: 0.055)
                        : null,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  trailingIcon: _intervalMinutes == entry.key
                      ? Icon(Icons.check, size: 18, color: _ink)
                      : null,
                  child: Text(entry.value, style: _typeStyle(14)),
                ),
            ],
            builder: (context, controller, child) => OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => controller.isOpen
                      ? controller.close()
                      : controller.open(),
              style: OutlinedButton.styleFrom(
                backgroundColor: surface,
                foregroundColor: _ink,
                side: BorderSide(color: _line),
                minimumSize: const Size.fromHeight(40),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ).dropdownTrigger(controller.isOpen),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      labels[_intervalMinutes]!,
                      style: _typeStyle(14),
                    ),
                  ),
                  DropdownArrow(
                    open: controller.isOpen,
                    child: Icon(Icons.expand_more, size: 18, color: _muted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 26),
      Divider(height: 1, color: _line),
      const SizedBox(height: 24),
      _policySegments(
        text('同步模式', 'Sync mode'),
        _mode,
        {
          'incremental': text('增量同步', 'Incremental'),
          'full': text('全量同步', 'Full sync'),
        },
        (value) => _updateWorkspace(() => _mode = value),
      ),
      const SizedBox(height: 24),
      _policySegments(
        text('冲突策略', 'Conflict strategy'),
        _conflict,
        {
          'overwrite': text('覆盖更新', 'Update existing'),
          'skip': text('跳过已存在', 'Skip existing'),
        },
        (value) => _updateWorkspace(() => _conflict = value),
      ),
      const SizedBox(height: 16),
      if (_forWorkspace)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: _accent,
          checkColor: Colors.white,
          checkboxShape: const CircleBorder(),
          value: _deletions,
          onChanged: _busy
              ? null
              : (value) => _updateWorkspace(() => _deletions = value!),
          title: Text(
            text(
              '同步删除（源端确认删除后，将未改动的同步副本移到回收站）',
              'Sync deletions (move unchanged copies to Trash after confirmed source deletion)',
            ),
            style: _typeStyle(12, color: _muted),
          ),
        )
      else
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline, size: 16, color: _muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                text(
                  '源端文档删除后，知识库将保留已同步的文档。',
                  'The knowledge base keeps synced documents even if they are deleted at the source.',
                ),
                style: _typeStyle(12, color: _muted),
              ),
            ),
          ],
        ),
    ];
  }

  Widget _policySegments(
    String label,
    String selected,
    Map<String, String> options,
    ValueChanged<String> change,
  ) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '* ', style: TextStyle(color: _accent)),
                TextSpan(text: label),
              ],
            ),
            style: _typeStyle(14, strong: true),
          ),
          const SizedBox(height: 8),
          CupertinoSlidingSegmentedControl<String>(
            groupValue: selected,
            backgroundColor: _ink.withValues(alpha: 0.07),
            thumbColor: _dark ? const Color(0xFF383838) : Colors.white,
            onValueChanged: (value) {
              if (!_busy && value != null) change(value);
            },
            children: {
              for (final entry in options.entries)
                entry.key: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    entry.value,
                    style: _typeStyle(
                      14,
                      color: entry.key == selected ? _ink : _muted,
                    ),
                  ),
                ),
            },
          ),
        ],
      );
}
