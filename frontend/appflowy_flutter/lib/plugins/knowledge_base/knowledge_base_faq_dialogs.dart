part of 'knowledge_base_faq.dart';

typedef _FaqRequest = Future<Map<String, dynamic>> Function(
  String operation, [
  Map<String, dynamic> params,
]);

Future<(int, String)?> _pickTag(BuildContext context, _FaqRequest read) =>
    showDialog<(int, String)>(
      context: context,
      builder: (_) => _FaqTagPicker(read: read),
    );

class _FaqTagPicker extends StatefulWidget {
  const _FaqTagPicker({required this.read});
  final _FaqRequest read;

  @override
  State<_FaqTagPicker> createState() => _FaqTagPickerState();
}

class _FaqTagPickerState extends State<_FaqTagPicker> {
  int _page = 1;
  late Future<Map<String, dynamic>> _tags =
      widget.read('tags', {'page': _page});

  void _move(int page) => setState(() {
        _page = page;
        _tags = widget.read('tags', {'page': page});
      });

  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => kbText(context, zh, en);
    return AlertDialog(
      title: Text(t('选择标签', 'Select tag')),
      content: SizedBox(
        width: 360,
        height: 300,
        child: FutureBuilder(
          future: _tags,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                child: TextButton(
                  onPressed: () => _move(_page),
                  child: Text(
                    '${kbError(context, snapshot.error)} ${t('重试', 'Retry')}',
                  ),
                ),
              );
            }
            final tags = _faqRows(snapshot.data?['data']);
            final total = snapshot.data?['total'] as int? ?? 0;
            return ListView(
              children: [
                if (_page == 1)
                  ListTile(
                    title: Text(t('无标签', 'No tag')),
                    onTap: () => Navigator.pop(context, (0, '')),
                  ),
                for (final tag in tags)
                  ListTile(
                    title: Text(tag['name'] as String),
                    onTap: () => Navigator.pop(
                      context,
                      (tag['seq_id'] as int, tag['name'] as String),
                    ),
                  ),
                if (_page > 1)
                  TextButton(
                    onPressed: () => _move(_page - 1),
                    child: Text(t('上一页', 'Previous page')),
                  ),
                if (_page * 50 < total)
                  TextButton(
                    onPressed: () => _move(_page + 1),
                    child: Text(t('下一页', 'Next page')),
                  ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
      ],
    );
  }
}

class _FaqEditor extends StatefulWidget {
  const _FaqEditor({
    super.key,
    this.entry,
    required this.read,
    required this.onSave,
    required this.onSaved,
    required this.onCancel,
    this.onSaving,
  });

  final Map<String, dynamic>? entry;
  final _FaqRequest read;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> values)?
      onSave;
  final ValueChanged<Map<String, dynamic>> onSaved;
  final VoidCallback onCancel;
  final ValueChanged<bool>? onSaving;

  @override
  State<_FaqEditor> createState() => _FaqEditorState();
}

class _FaqEditorState extends State<_FaqEditor> {
  late final _question = TextEditingController(
    text: widget.entry?['standard_question'] as String?,
  );
  late final _values = {
    for (final field in _drafts.keys) field: _faqTexts(widget.entry?[field]),
  };
  final _drafts = {
    'similar_questions': TextEditingController(),
    'negative_questions': TextEditingController(),
    'answers': TextEditingController(),
  };
  late int _tagId = widget.entry?['tag_id'] as int? ?? 0;
  late String _tagName = widget.entry?['tag_name'] as String? ?? '';
  bool _saving = false;
  String? _error;

  bool get _editable => widget.onSave != null;
  String _t(String zh, String en) => kbText(context, zh, en);

  @override
  void dispose() {
    _question.dispose();
    for (final controller in _drafts.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final question = _question.text.trim();
    final answers = _listValues('answers');
    if (question.isEmpty || answers.isEmpty) {
      setState(
        () => _error = _t(
          '请填写标准问和至少一个答案。',
          'Enter the standard question and at least one answer.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    widget.onSaving?.call(true);
    try {
      final saved = await widget.onSave!({
        'standard_question': question,
        'similar_questions': _listValues('similar_questions'),
        'negative_questions': _listValues('negative_questions'),
        'answers': answers,
        'tag_id': _tagId,
        if (widget.entry?['answer_strategy'] case final String strategy)
          'answer_strategy': strategy,
      });
      if (mounted) widget.onSaved(saved);
    } catch (error) {
      if (mounted) setState(() => _error = kbError(context, error));
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        widget.onSaving?.call(false);
      }
    }
  }

  List<String> _listValues(String field) {
    final draft = _drafts[field]!.text.trim();
    return {
      ..._values[field]!,
      if (draft.isNotEmpty) draft,
    }.toList();
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    return PopScope(
      canPop: !_saving,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 12),
            child: Text(
              widget.entry == null
                  ? _t('新增 FAQ 条目', 'New FAQ entry')
                  : _editable
                      ? _t('编辑 FAQ 条目', 'Edit FAQ entry')
                      : _t('FAQ 条目详情', 'FAQ entry details'),
              style: style.title,
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              children: [
                _section(
                  _t('标准问', 'Standard question'),
                  _t(
                    '用户最常用的提问方式。',
                    'The most common way users ask this question.',
                  ),
                  TextField(
                    controller: _question,
                    enabled: !_saving,
                    readOnly: !_editable,
                    minLines: 1,
                    maxLines: 4,
                    decoration: _faqInput(
                      style,
                      _t('请输入标准问', 'Enter the standard question'),
                    ),
                  ),
                  required: true,
                ),
                _listSection(
                  'similar_questions',
                  _t('相似问', 'Similar questions'),
                  _t(
                    '添加含义相同、表达不同的问题。',
                    'Add other ways to ask the same question.',
                  ),
                ),
                _listSection(
                  'negative_questions',
                  _t('反例', 'Negative examples'),
                  _t(
                    '添加不应匹配此答案的问题。',
                    'Add questions that should not match this answer.',
                  ),
                  green: true,
                ),
                _listSection(
                  'answers',
                  _t('答案', 'Answers'),
                  _t('添加可用于回答此问题的内容。', 'Add answers to this question.'),
                  answers: true,
                ),
                _section(
                  _t('标签', 'Tag'),
                  _t('为 FAQ 条目选择标签。', 'Choose a tag for this FAQ entry.'),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      onPressed: _editable && !_saving
                          ? () async {
                              final tag = await _pickTag(context, widget.read);
                              if (tag != null && mounted) {
                                setState(() {
                                  _tagId = tag.$1;
                                  _tagName = tag.$2;
                                });
                              }
                            }
                          : null,
                      icon: const Icon(Icons.sell_outlined, size: 16),
                      label: Text(
                        _tagName.isEmpty ? _t('选择标签', 'Select tag') : _tagName,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_editable) ...[
            if (_saving) const LinearProgressIndicator(minHeight: 2),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 4),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            _FaqFooter(
              actions: [
                OutlinedButton(
                  onPressed: _saving ? null : widget.onCancel,
                  child: Text(_t('取消', 'Cancel')),
                ),
                FilledButton(
                  style: _faqButton(style),
                  onPressed: _saving ? null : _save,
                  child: Text(_t('保存', 'Save')),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _section(
    String label,
    String hint,
    Widget body, {
    bool required = false,
    bool green = false,
  }) {
    final style = KnowledgeBaseStyle.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Container(
        decoration: BoxDecoration(
          border: BorderDirectional(
            start: BorderSide(
              color: green ? _faqGreen(style) : style.accent,
              width: 2,
            ),
          ),
        ),
        padding: const EdgeInsetsDirectional.only(start: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text.rich(
              TextSpan(
                text: label,
                style: style.label.copyWith(
                  color: style.primary,
                  fontWeight: FontWeight.w600,
                ),
                children: [
                  if (required)
                    TextSpan(text: ' *', style: TextStyle(color: style.accent)),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Text(hint, style: style.caption),
            const SizedBox(height: 8),
            body,
          ],
        ),
      ),
    );
  }

  Widget _listSection(
    String field,
    String label,
    String hint, {
    bool answers = false,
    bool green = false,
  }) {
    final style = KnowledgeBaseStyle.of(context);
    final values = _values[field]!;
    final controller = _drafts[field]!;
    return _section(
      label,
      hint,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_editable && (!answers || values.length < 5))
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    enabled: !_saving,
                    minLines: answers ? 4 : 1,
                    maxLines: answers ? 8 : 1,
                    decoration: _faqInput(
                      style,
                      answers ? _t('请输入答案', 'Enter an answer') : label,
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: answers ? null : (_) => _add(field),
                  ),
                ),
                const SizedBox(width: 6),
                AFIconButton.filledTonal(
                  tooltip: _t('添加', 'Add'),
                  onPressed: _saving || controller.text.trim().isEmpty
                      ? null
                      : () => _add(field),
                  icon: const Icon(Icons.add, size: 18),
                ),
              ],
            ),
          if (answers && _editable)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child:
                  Text('${_listValues(field).length}/5', style: style.caption),
            ),
          for (var index = 0; index < values.length; index++)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: style.controlFill,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: SelectableText(
                          values[index],
                          style: style.label.copyWith(color: style.primary),
                        ),
                      ),
                    ),
                    if (_editable)
                      AFIconButton(
                        tooltip: _t('移除', 'Remove'),
                        visualDensity: VisualDensity.compact,
                        onPressed: _saving
                            ? null
                            : () => setState(() => values.removeAt(index)),
                        icon: const Icon(Icons.close, size: 15),
                      ),
                  ],
                ),
              ),
            ),
          if (!_editable && values.isEmpty) Text('—', style: style.caption),
        ],
      ),
      required: answers,
      green: green,
    );
  }

  void _add(String field) {
    final controller = _drafts[field]!;
    final text = controller.text.trim();
    if (text.isEmpty) return;
    setState(() {
      final values = _values[field]!;
      if (!values.contains(text)) values.add(text);
      controller.clear();
    });
  }
}

class _FaqSearch extends StatefulWidget {
  const _FaqSearch({required this.read});
  final _FaqRequest read;

  @override
  State<_FaqSearch> createState() => _FaqSearchState();
}

class _FaqSearchState extends State<_FaqSearch> {
  final _query = TextEditingController();
  double _threshold = .7;
  int _count = 10;
  bool _searching = false;
  Object? _error;
  List<Map<String, dynamic>>? _results;

  String _t(String zh, String en) => kbText(context, zh, en);

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.isEmpty || _searching) return;
    setState(() {
      _searching = true;
      _error = null;
      _results = null;
    });
    try {
      final data = await widget.read('search', {
        'query_text': query,
        'vector_threshold': _threshold,
        'match_count': _count,
      });
      if (mounted) setState(() => _results = _faqRows(data['results']));
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    return Dialog(
      alignment: Alignment.centerRight,
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      backgroundColor: style.dialogSurface,
      surfaceTintColor: style.isDark ? Colors.transparent : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 390, maxHeight: 825),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                _t('FAQ 检索测试', 'FAQ retrieval test'),
                style: style.title,
              ),
            ),
            Divider(height: 1, color: style.border),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  Text(_t('查询内容', 'Query'), style: style.label),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _query,
                    enabled: !_searching,
                    decoration: _faqInput(
                      style,
                      _t('请输入要检索的问题', 'Enter a question to retrieve'),
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _search(),
                  ),
                  const SizedBox(height: 18),
                  _slider(
                    _t('相似度阈值', 'Similarity threshold'),
                    _t(
                      '范围 0–1，默认 0.7（0 使用默认值）',
                      'Range 0–1, default 0.7 (0 uses the default)',
                    ),
                    _threshold,
                    _threshold.toStringAsFixed(2),
                    0,
                    1,
                    10,
                    (value) => setState(() => _threshold = value),
                  ),
                  _slider(
                    _t('结果数量', 'Result count'),
                    _t('范围 1–50，默认 10', 'Range 1–50, default 10'),
                    _count.toDouble(),
                    '$_count',
                    1,
                    50,
                    49,
                    (value) => setState(() => _count = value.round()),
                  ),
                  FilledButton(
                    style: _faqButton(style),
                    onPressed: _searching || _query.text.trim().isEmpty
                        ? null
                        : _search,
                    child: Text(
                      _searching
                          ? _t('检索中…', 'Searching…')
                          : _t('开始检索', 'Search'),
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(kbError(context, _error)),
                    ),
                  if (_results case final results?) ...[
                    const SizedBox(height: 22),
                    Text(_t('检索结果', 'Results'), style: style.label),
                    const SizedBox(height: 8),
                    if (results.isEmpty)
                      Text(
                        _t('暂无匹配结果', 'No matching results'),
                        style: style.caption,
                      ),
                    for (final (index, entry) in results.indexed)
                      _result(style, index, entry),
                  ],
                ],
              ),
            ),
            _FaqFooter(
              actions: [
                OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(_t('关闭', 'Close')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _slider(
    String label,
    String hint,
    double value,
    String valueLabel,
    double min,
    double max,
    int divisions,
    ValueChanged<double> onChanged,
  ) {
    final style = KnowledgeBaseStyle.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(color: style.border),
        Text(label, style: style.label),
        Text(hint, style: style.caption),
        Row(
          children: [
            Expanded(
              child: Slider(
                value: value,
                min: min,
                max: max,
                divisions: divisions,
                activeColor: style.accent,
                label: valueLabel,
                semanticFormatterCallback: (_) => '$label $valueLabel',
                onChanged: _searching ? null : onChanged,
              ),
            ),
            SizedBox(
              width: 34,
              child: Text(valueLabel, textAlign: TextAlign.end),
            ),
          ],
        ),
      ],
    );
  }

  Widget _result(
    KnowledgeBaseStyle style,
    int index,
    Map<String, dynamic> entry,
  ) {
    final question = entry['standard_question'] as String? ?? '';
    final matched = entry['matched_question'] as String?;
    final score = (entry['score'] as num?)?.toStringAsFixed(3);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: ExpansionTile(
        key: ValueKey((index, entry['id'])),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        collapsedShape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        backgroundColor: style.controlFill,
        collapsedBackgroundColor: style.controlFill,
        tilePadding: const EdgeInsets.symmetric(horizontal: 10),
        childrenPadding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        title: Row(
          children: [
            Expanded(
              child: Text(
                '${index + 1}. $question',
                style: style.label.copyWith(color: style.primary),
              ),
            ),
            if (score != null) ...[
              const SizedBox(width: 6),
              Text(score, style: style.caption),
            ],
          ],
        ),
        subtitle: matched == null || matched.isEmpty
            ? null
            : Text(
                '${_t('命中问题', 'Matched question')} · $matched',
                style: style.caption.copyWith(color: style.accent),
              ),
        children: [
          for (final (key, title) in [
            ('answers', _t('答案', 'Answers')),
            ('similar_questions', _t('相似问', 'Similar questions')),
          ])
            if (_faqTexts(entry[key]) case final values when values.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: style.caption),
                      for (final value in values)
                        SelectableText(value, style: style.label),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _FaqImport extends StatefulWidget {
  const _FaqImport({required this.write});
  final _FaqRequest write;

  @override
  State<_FaqImport> createState() => _FaqImportState();
}

class _FaqImportState extends State<_FaqImport> {
  PlatformFile? _file;
  String? _task;
  Map<String, dynamic>? _result;
  String? _error;
  bool _busy = false;
  bool _submitted = false;

  String _t(String zh, String en) => kbText(context, zh, en);

  Future<void> _pick() async {
    try {
      final result = await getIt<FilePickerService>().pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json', 'csv'],
        withData: true,
      );
      if (!mounted || result == null) return;
      setState(() {
        _file = result.files.single;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = kbError(context, error));
    }
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_task == null) {
        final bytes = _file!.bytes;
        if (bytes == null || bytes.length > 1024 * 1024) {
          throw const FormatException();
        }
        final text = utf8.decode(bytes).replaceFirst(RegExp(r'^\uFEFF'), '');
        final Map<String, dynamic> payload;
        if (_file!.extension?.toLowerCase() == 'csv') {
          payload = {'csv': text};
        } else {
          final values = jsonDecode(text);
          final entries = _faqRows(values);
          if (values is! List ||
              entries.isEmpty ||
              entries.length != values.length ||
              entries.length > 1000) {
            throw const FormatException();
          }
          payload = {'entries': entries};
        }
        final data = await widget.write('import', payload);
        _submitted = true;
        _task = data['task_id'] as String;
      }
      for (var attempt = 0; mounted && attempt < 60; attempt++) {
        final result =
            await widget.write('import_progress', {'task_id': _task});
        if (!mounted) return;
        setState(() => _result = result);
        if (const {'completed', 'failed'}.contains(result['status'])) return;
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      if (mounted) {
        setState(
          () => _error = _t(
            '导入仍在处理，可继续查看进度。',
            'Import is still running. Check progress again.',
          ),
        );
      }
    } on FormatException {
      if (mounted) {
        setState(
          () => _error = _t(
            '请选择有效的 WeKnora FAQ JSON 或 CSV，最多 1 MB、1000 条。',
            'Select a valid WeKnora FAQ JSON or CSV file with up to 1 MB and 1,000 entries.',
          ),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = kbError(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final done = const {'completed', 'failed'}.contains(result?['status']);
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(_t('导入 FAQ', 'Import FAQ')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _t(
                  '选择 WeKnora 格式的 FAQ JSON 或 CSV 文件，追加到当前知识库。',
                  'Append a WeKnora FAQ JSON or CSV file to this knowledge base.',
                ),
              ),
              if (_task == null)
                TextButton.icon(
                  onPressed: _busy ? null : _pick,
                  icon: const Icon(Icons.upload_file),
                  label: Text(
                    _file?.name ?? _t('选择文件', 'Choose file'),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (_busy) const LinearProgressIndicator(),
              if (result != null)
                Text(
                  done
                      ? result['status'] == 'completed'
                          ? _t(
                              '成功 ${result['success_count'] ?? 0} 条，部分失败 ${result['partial_failed_count'] ?? 0} 条，失败 ${result['failed_count'] ?? 0} 条，跳过 ${result['skipped_count'] ?? 0} 条',
                              '${result['success_count'] ?? 0} succeeded, ${result['partial_failed_count'] ?? 0} partly failed, ${result['failed_count'] ?? 0} failed, ${result['skipped_count'] ?? 0} skipped',
                            )
                          : _t('WeKnora 导入失败。', 'WeKnora import failed.')
                      : '${result['progress'] ?? 0}%',
                ),
              if (_error case final error?) Text(error),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context, _submitted),
            child: Text(_t('关闭', 'Close')),
          ),
          if (!done)
            FilledButton(
              style: _faqButton(KnowledgeBaseStyle.of(context)),
              onPressed: _busy || _file == null ? null : _submit,
              child: Text(
                _task == null
                    ? _t('导入', 'Import')
                    : _t('查询进度', 'Check progress'),
              ),
            ),
        ],
      ),
    );
  }
}

InputDecoration _faqInput(KnowledgeBaseStyle style, String hint) {
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(9),
    borderSide:
        style.isDark ? BorderSide(color: style.controlBorder) : BorderSide.none,
  );
  return InputDecoration(
    hintText: hint,
    filled: true,
    fillColor: style.controlFill,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    border: border,
    enabledBorder: style.isDark ? border : null,
  );
}

ButtonStyle _faqButton(KnowledgeBaseStyle style) => FilledButton.styleFrom(
      backgroundColor: style.accent,
      foregroundColor: style.isDark ? Colors.black : Colors.white,
    );

class _FaqFooter extends StatelessWidget {
  const _FaqFooter({required this.actions});
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: KnowledgeBaseStyle.of(context).border),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 6,
            children: actions,
          ),
        ),
      );
}
