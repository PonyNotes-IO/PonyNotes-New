part of 'knowledge_base_faq.dart';

String _faqEntryCount(BuildContext context, Map<String, dynamic> entry) =>
    '${_faqTexts(entry['similar_questions']).length} ${kbText(context, '相似问', 'similar')}  '
    '${_faqTexts(entry['negative_questions']).length} ${kbText(context, '反例', 'negative')}  '
    '${_faqTexts(entry['answers']).length} ${kbText(context, '答案', 'answers')}';

DateTime? _faqEntryUpdatedAt(Map<String, dynamic> entry) =>
    DateTime.tryParse(entry['updated_at']?.toString() ?? '')?.toLocal();

String _faqEntryDate(BuildContext context, Map<String, dynamic> entry) {
  final date = _faqEntryUpdatedAt(entry);
  return date == null
      ? ''
      : MaterialLocalizations.of(context).formatCompactDate(date);
}

Future<bool> _confirmFaqDelete(BuildContext context, int count) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(kbText(context, '删除 FAQ 条目', 'Delete FAQ entries')),
        content: Text(
          kbText(
            context,
            '确定删除选中的 $count 条问答？',
            'Delete the $count selected entries?',
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: Text(kbText(context, '取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(kbText(context, '删除', 'Delete')),
          ),
        ],
      ),
    ) ==
    true;

class _FaqBatchDialog extends StatefulWidget {
  const _FaqBatchDialog({
    required this.initialEntry,
    required this.initialPage,
    required this.initialKeyword,
    required this.read,
    required this.write,
    required this.onChanged,
  });

  final Map<String, dynamic> initialEntry;
  final int initialPage;
  final String initialKeyword;
  final _FaqRequest read;
  final _FaqRequest write;
  final void Function(String operation, List<int> ids) onChanged;

  @override
  State<_FaqBatchDialog> createState() => _FaqBatchDialogState();
}

class _FaqBatchDialogState extends State<_FaqBatchDialog> {
  // Keep each mutation within the Cloud API's 50-entry limit.
  static const _maxSelection = 50;
  late final _selected = <int, bool>{
    widget.initialEntry['id'] as int: widget.initialEntry['is_enabled'] == true,
  };
  late int _page = widget.initialPage;
  late String _keyword = widget.initialKeyword;
  late Future<Map<String, dynamic>> _entries = _list();
  Timer? _search;
  String? _error;
  bool _busy = false;

  String _t(String zh, String en) => kbText(context, zh, en);

  @override
  void dispose() {
    _search?.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>> _list() =>
      widget.read('list', {'page': _page, 'keyword': _keyword});

  void _goTo(int page) => setState(() {
        _page = page;
        _entries = _list();
      });

  Future<void> _apply(String operation, {int? row}) async {
    final ids = row == null ? _selected.keys.toList() : [row];
    if (_busy || ids.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      int? tag;
      if (operation == 'tag') {
        tag = await showDialog<int>(
          context: context,
          builder: (_) =>
              _FaqBatchTagDialog(read: widget.read, count: ids.length),
        );
        if (tag == null) return;
      }
      if (!mounted) return;
      if (operation == 'delete' &&
          !await _confirmFaqDelete(context, ids.length)) {
        return;
      }
      if (!mounted) return;
      await widget
          .write(operation, {'ids': ids, if (tag != null) 'tag_id': tag});
      if (!mounted) return;
      setState(() {
        if (row == null) {
          _selected.clear();
        } else if (_selected.containsKey(row)) {
          _selected[row] = operation == 'enable';
        }
        if (operation == 'delete') _page = 1;
        _entries = _list();
      });
      widget.onChanged(operation, ids);
    } catch (error) {
      if (mounted) setState(() => _error = kbError(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    return PopScope(
      canPop: !_busy,
      child: Dialog(
        insetPadding: const EdgeInsets.all(16),
        backgroundColor: style.dialogSurface,
        surfaceTintColor: style.isDark ? Colors.transparent : null,
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 720,
          height: 710,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 14, 14, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _t('批量处理', 'Batch actions'),
                        style: style.title,
                      ),
                    ),
                    AFIconButton(
                      tooltip: _t('关闭', 'Close'),
                      onPressed: _busy ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: KnowledgeBaseSearchField(
                  initialQuery: _keyword,
                  hint: _t('搜索问题和答案…', 'Search questions and answers…'),
                  onChanged: (value) {
                    _search?.cancel();
                    _search = Timer(const Duration(milliseconds: 300), () {
                      _keyword = value.trim();
                      _goTo(1);
                    });
                  },
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: FutureBuilder(
                  future: _entries,
                  builder: (_, snapshot) => _listBody(snapshot, style),
                ),
              ),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              _footer(style),
            ],
          ),
        ),
      ),
    );
  }

  Widget _listBody(
    AsyncSnapshot<Map<String, dynamic>> snapshot,
    KnowledgeBaseStyle style,
  ) {
    if (snapshot.connectionState == ConnectionState.waiting) {
      return const Center(child: CircularProgressIndicator());
    }
    if (snapshot.hasError) {
      return Center(
        child: TextButton(
          onPressed: () => _goTo(_page),
          child:
              Text('${kbError(context, snapshot.error)} ${_t('重试', 'Retry')}'),
        ),
      );
    }
    final entries = _faqRows(snapshot.data?['data']);
    final total = snapshot.data?['total'] as int? ?? 0;
    final lastPage = math.max(1, (total / 50).ceil());
    return Column(
      children: [
        Expanded(
          child: entries.isEmpty
              ? Center(
                  child: Text(
                    _t('无匹配条目', 'No matching entries'),
                    style: style.label,
                  ),
                )
              : ListView.builder(
                  key: ValueKey((_page, _keyword)),
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  itemCount: entries.length,
                  itemBuilder: (_, index) => _row(entries[index], style),
                ),
        ),
        if (_page > 1 || lastPage > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AFIconButton(
                tooltip: _t('上一页', 'Previous page'),
                onPressed: _page > 1 ? () => _goTo(_page - 1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text('$_page / $lastPage', style: style.caption),
              AFIconButton(
                tooltip: _t('下一页', 'Next page'),
                onPressed: _page < lastPage ? () => _goTo(_page + 1) : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ],
    );
  }

  Widget _row(Map<String, dynamic> entry, KnowledgeBaseStyle style) {
    final id = entry['id'] as int;
    final question = entry['standard_question'] as String? ?? '';
    final enabled = entry['is_enabled'] == true;
    final tag = entry['tag_name'] as String? ?? '';
    final selected = _selected.containsKey(id);
    final radius =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        key: PageStorageKey(id),
        shape: radius,
        collapsedShape: radius,
        backgroundColor: style.controlFill,
        collapsedBackgroundColor: style.controlFill,
        tilePadding: const EdgeInsets.symmetric(horizontal: 8),
        leading: Checkbox(
          value: selected,
          activeColor: _faqGreen(style),
          semanticLabel: question,
          onChanged: _busy
              ? null
              : (value) => setState(() {
                    if (value != true) {
                      _selected.remove(id);
                      _error = null;
                    } else if (_selected.length < _maxSelection) {
                      _selected[id] = enabled;
                      _error = null;
                    } else {
                      _error = _t(
                        '每次最多选择 50 条 FAQ。',
                        'Select up to 50 FAQ entries at a time.',
                      );
                    }
                  }),
        ),
        title: Text(
          question,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: style.label
              .copyWith(color: style.primary, fontWeight: FontWeight.w600),
        ),
        subtitle: Wrap(
          spacing: 10,
          runSpacing: 2,
          children: [
            Text(
              tag.isEmpty ? _t('无标签', 'No tag') : tag,
              style: style.caption.copyWith(color: _faqGreen(style)),
            ),
            Text(_faqEntryCount(context, entry), style: style.caption),
            if (_faqEntryDate(context, entry) case final date
                when date.isNotEmpty)
              Text(_t('更新时间 $date', 'Updated $date'), style: style.caption),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              label: _t('启用 $question', 'Enable $question'),
              child: afSwitch(
                context,
                size: AFSwitchSize.compact,
                value: enabled,
                onChanged: _busy
                    ? null
                    : (value) => _apply(value ? 'enable' : 'disable', row: id),
              ),
            ),
            const Icon(Icons.expand_more, size: 16),
          ],
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        childrenPadding: const EdgeInsets.fromLTRB(46, 0, 16, 12),
        children: [
          Divider(color: style.border),
          for (final (field, label) in [
            ('similar_questions', _t('相似问', 'Similar questions')),
            ('negative_questions', _t('反例', 'Negative examples')),
            ('answers', _t('答案', 'Answers')),
          ])
            if (_faqTexts(entry[field]) case final values
                when values.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(label, style: style.label),
              for (final value in values) Text(value, style: style.caption),
            ],
        ],
      ),
    );
  }

  Widget _footer(KnowledgeBaseStyle style) {
    final count = _selected.length;
    final canApply = !_busy && count > 0;
    return DecoratedBox(
      decoration:
          BoxDecoration(border: Border(top: BorderSide(color: style.border))),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 18, 8),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(_t('已选 $count 项', '$count selected'), style: style.label),
                if (count > 0)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                              _selected.clear();
                              _error = null;
                            }),
                    child: Text(
                      _t('取消选择', 'Clear selection'),
                      style: TextStyle(color: style.accent),
                    ),
                  ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton(
                  onPressed: canApply ? () => _apply('tag') : null,
                  child: Text(_t('批量设置标签', 'Set tags in bulk')),
                ),
                if (_selected.containsValue(false))
                  OutlinedButton(
                    onPressed: canApply ? () => _apply('enable') : null,
                    child: Text(_t('批量启用', 'Enable in bulk')),
                  ),
                if (_selected.containsValue(true))
                  OutlinedButton(
                    onPressed: canApply ? () => _apply('disable') : null,
                    child: Text(_t('批量禁用', 'Disable in bulk')),
                  ),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: canApply ? () => _apply('delete') : null,
                  child: Text(_t('批量删除', 'Delete in bulk')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FaqBatchTagDialog extends StatefulWidget {
  const _FaqBatchTagDialog({required this.read, required this.count});

  final _FaqRequest read;
  final int count;

  @override
  State<_FaqBatchTagDialog> createState() => _FaqBatchTagDialogState();
}

class _FaqBatchTagDialogState extends State<_FaqBatchTagDialog> {
  late Future<List<Map<String, dynamic>>> _tags = _loadTags();
  int? _tag;

  Future<List<Map<String, dynamic>>> _loadTags() async {
    final tags = <Map<String, dynamic>>[];
    for (var page = 1; mounted; page++) {
      final data = await widget.read('tags', {'page': page});
      final rows = _faqRows(data['data']);
      tags.addAll(rows);
      if (rows.isEmpty || tags.length >= (data['total'] as int? ?? 0)) break;
    }
    return tags;
  }

  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => kbText(context, zh, en);
    final style = KnowledgeBaseStyle.of(context);
    final count = widget.count;
    return AlertDialog(
      backgroundColor: style.dialogSurface,
      surfaceTintColor: style.isDark ? Colors.transparent : null,
      scrollable: true,
      title: Text(t('批量设置标签', 'Set tags in bulk')),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: style.accent.withValues(alpha: .10),
                border: Border.all(color: style.accent.withValues(alpha: .30)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(Icons.info, size: 17, color: style.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t(
                        '将为 $count 个选中的条目设置标签',
                        'Set the tag for $count selected entries',
                      ),
                      style: style.label.copyWith(
                        color: style.accent,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Text(t('标签', 'Tag'), style: style.label),
                const SizedBox(width: 14),
                Expanded(
                  child: FutureBuilder(
                    future: _tags,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return TextButton(
                          onPressed: () => setState(() => _tags = _loadTags()),
                          child: Text(
                            '${kbError(context, snapshot.error)} ${t('重试', 'Retry')}',
                          ),
                        );
                      }
                      return roundedDropdownFormField<int>(
                        context: context,
                        initialValue: _tag,
                        decoration: _faqInput(style, ''),
                        isExpanded: true,
                        menuMaxHeight: 300,
                        hint: Text(t('请选择标签', 'Select a tag')),
                        onChanged: snapshot.hasData
                            ? (value) => setState(() => _tag = value)
                            : null,
                        items: [
                          DropdownMenuItem(
                            value: 0,
                            child: Text(t('无标签', 'No tag')),
                          ),
                          for (final tag in snapshot.data ?? const [])
                            DropdownMenuItem(
                              value: tag['seq_id'] as int,
                              child: Text(
                                tag['name'] as String,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          style: _faqButton(style),
          onPressed: _tag == null ? null : () => Navigator.pop(context, _tag),
          child: Text(t('确定', 'Confirm')),
        ),
      ],
    );
  }
}
