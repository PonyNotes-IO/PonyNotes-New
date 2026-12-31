part of 'knowledge_base_settings.dart';

extension _ChunkSettings on _KnowledgeBaseSettingsState {
  Widget _chunkStrategyField(
    String strategy,
    Map<String, String> labels,
    ValueChanged<String> onChanged,
  ) {
    final style = KnowledgeBaseStyle.of(context);
    final theme = Theme.of(context);
    final options = {
      ...labels,
      if (!labels.containsKey(strategy)) strategy: strategy,
    };
    return Theme(
      data: theme.copyWith(
        // Each option paints its own rounded highlight.
        hoverColor: Colors.transparent,
        focusColor: Colors.transparent,
        highlightColor: Colors.transparent,
        splashFactory:
            _dropdownPressedColor == null ? null : NoSplash.splashFactory,
      ),
      child: DropdownButtonFormField<String>(
        initialValue: strategy,
        isExpanded: true,
        borderRadius: style.menuBorderRadius,
        dropdownColor: style.menuBackground,
        decoration: _compactDropdownDecoration.copyWith(
          hoverColor: theme.hoverColor,
        ),
        selectedItemBuilder: (_) => [
          for (final option in options.entries)
            DropdownMenuItem(value: option.key, child: Text(option.value)),
        ],
        items: [
          for (final option in options.entries)
            DropdownMenuItem(
              value: option.key,
              child: _ChunkStrategyMenuItem(
                label: option.value,
                selected: option.key == strategy,
                pressedColor: _dropdownPressedColor,
              ),
            ),
        ],
        onChanged: (value) {
          if (value != null) onChanged(value);
        },
      ),
    );
  }

  List<Widget> _chunkFields() {
    final style = KnowledgeBaseStyle.of(context);
    final defaults = <String, dynamic>{
      'strategy': '',
      'chunk_size': 512,
      'chunk_overlap': 80,
      'separators': const ['\n\n', '\n', '。', '！', '？', ';', '；'],
      'enable_parent_child': false,
      'parent_chunk_size': 4096,
      'child_chunk_size': 384,
      'token_limit': 0,
      'languages': <String>[],
    };
    final config = {
      for (final entry in defaults.entries)
        entry.key: value('chunking_config.${entry.key}', entry.value),
    };
    // Older native records use zero for an unset size. Explicit zero overlap
    // and token limits have meaning and must pass through unchanged.
    for (final key in ['chunk_size', 'parent_chunk_size', 'child_chunk_size']) {
      if (config[key] == 0) config[key] = defaults[key];
    }
    void change(String name, dynamic next) =>
        _set('chunking_config.$name', next);
    final strategy = config['strategy'] as String;
    final parentChild = config['enable_parent_child'] == true;
    final token = config['token_limit'] as int;
    final tokenInput = _controllers.putIfAbsent(
      'chunking_config.token_limit',
      () => TextEditingController(text: '$token'),
    );
    void stepToken(int amount) {
      final next = (token + amount).clamp(0, 8192);
      tokenInput.text = '$next';
      change('token_limit', next);
    }

    final labels = {
      '': t('默认（按长度切分）', 'Default (by length)'),
      'auto': t('自动', 'Automatic'),
      'heading': t('按标题切分', 'By heading'),
      'heuristic': t('结构感知', 'Structure-aware'),
      if (strategy == 'recursive')
        'recursive': t('按长度切分（旧版递归）', 'By length (recursive alias)'),
      'legacy': t('按长度切分', 'By length'),
    };
    final descriptions = {
      '': t(
        '未指定策略时，WeKnora 按字符数和分隔符切分。',
        'With no strategy selected, WeKnora splits by length and separators.',
      ),
      'auto': t(
        '根据文档结构选择合适的切分方式。',
        'Choose a splitting method based on the document structure.',
      ),
      'heading':
          t('沿标题边界切分，保留章节上下文。', 'Split at headings to keep sections together.'),
      'heuristic': t(
        '识别段落和列表等结构，尽量保持内容完整。',
        'Use paragraph and list boundaries to keep related content together.',
      ),
      'recursive': t(
        '按分隔符逐级切分过长的段落。',
        'Split long passages recursively using separators.',
      ),
      'legacy':
          t('按字符预算和分隔符切分文档。', 'Split using character limits and separators.'),
    };
    Widget row(String name, String help, Widget control) => Container(
          padding: const EdgeInsets.symmetric(vertical: 19),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: style.border, width: .6)),
          ),
          child: _settingsRow(name, help, control),
        );
    Widget slider(
        String key, String label, String help, List<int> marks, int step) {
      final current = config[key] as int;
      final lo = marks.first, hi = marks.last;
      return row(
        label,
        help,
        Row(
          children: [
            Expanded(
              child: Column(
                children: [
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 5,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape:
                          const RoundSliderOverlayShape(overlayRadius: 10),
                      trackShape: const RoundedRectSliderTrackShape(),
                    ),
                    child: Slider(
                      key: ValueKey('chunking_config.$key'),
                      min: lo.toDouble(),
                      max: hi.toDouble(),
                      value: current.clamp(lo, hi).toDouble(),
                      activeColor: style.accent,
                      inactiveColor: style.fill,
                      semanticFormatterCallback: (v) => '$label ${v.round()}',
                      onChanged: (v) => change(
                          key,
                          (lo + ((v - lo) / step).round() * step)
                              .clamp(lo, hi)),
                    ),
                  ),
                  SizedBox(
                    height: 20,
                    child: Stack(
                      children: [
                        for (final mark in marks)
                          Align(
                            alignment:
                                Alignment(2 * (mark - lo) / (hi - lo) - 1, 0),
                            child: Text(
                              '$mark',
                              style: style.caption.copyWith(fontSize: 10),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              t('$current 字符', '$current chars'),
              style: TextStyle(color: style.primary, fontSize: 14),
            ),
          ],
        ),
      );
    }

    Widget tags(
      String key,
      String title,
      String help,
      Map<String, String> options,
      String placeholder,
    ) =>
        row(
          title,
          help,
          KnowledgeBaseChunkChoices(
            key: ValueKey(key),
            title: title,
            placeholder: placeholder,
            options: options,
            selected: (config[key] as List).whereType<String>().toList(),
            enabled: key != 'languages' || strategy != 'legacy',
            allowCustom: key == 'separators',
            onChanged: (items) => change(key, items),
          ),
        );
    return [
      _hint(
        t(
          '控制上传文档在嵌入前的切分方式。默认值适用于大多数文档。',
          'Choose how uploaded documents are split before embedding. The defaults work for most documents.',
        ),
      ),
      const SizedBox(height: 12),
      row(
        t('分块策略', 'Chunking strategy'),
        t(
          '选择文档的切分方式，或让引擎根据内容自动选择。',
          'Choose a method or let the engine decide based on the content.',
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: SizedBox(
            width: 304,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _chunkStrategyField(
                  strategy,
                  labels,
                  (value) => change('strategy', value),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: style.accent,
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    textStyle: const TextStyle(fontSize: 13),
                  ),
                  icon: const Icon(Icons.play_circle_outline, size: 16),
                  label: Text(t('测试分块效果', 'Test chunking')),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => _ChunkPreview(
                      run: (sample) => _request(
                        'preview_chunking',
                        {'text': sample, 'chunking_config': config},
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Icon(Icons.info, size: 16, color: style.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                [labels[strategy] ?? strategy, descriptions[strategy] ?? '']
                    .join('  '),
                style: style.caption.copyWith(color: style.secondary),
              ),
            ),
          ],
        ),
      ),
      Divider(height: 1, color: style.border),
      slider(
        'chunk_size',
        t('分块大小', 'Chunk size'),
        t(
          '每个分块的最大字符数。常见问答可用 200–400，叙述较长的文档可用 1000–2000。',
          'Maximum characters per chunk. Try 200–400 for FAQs or 1000–2000 for long narratives.',
        ),
        [100, 1000, 2000, 4000],
        50,
      ),
      slider(
        'chunk_overlap',
        t('分块重叠', 'Chunk overlap'),
        t(
          '相邻分块共享的字符数。增加重叠可以保留切分处的上下文。',
          'Characters shared between adjacent chunks to preserve context at each boundary.',
        ),
        [0, 250, 500],
        20,
      ),
      tags(
        'separators',
        t('分隔符', 'Separators'),
        t(
          '按所选顺序寻找切分边界。留空使用引擎默认值。',
          'Look for boundaries in the selected order. Leave empty for engine defaults.',
        ),
        knowledgeBaseChunkSeparatorLabels(context),
        t('引擎默认', 'Engine defaults'),
      ),
      row(
        t('父子分块', 'Parent-child chunking'),
        t(
          '用较小的子块匹配检索结果，再将所属父块作为上下文返回。适合长文档。',
          'Match smaller child chunks during search and return their parent for context. Useful for long documents.',
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Switch(
            value: parentChild,
            activeTrackColor: style.accent,
            activeThumbColor: Colors.white,
            onChanged: (v) => change('enable_parent_child', v),
          ),
        ),
      ),
      if (parentChild) ...[
        slider(
          'parent_chunk_size',
          t('父块大小', 'Parent chunk size'),
          t(
            '返回给模型的上下文长度。较大的父块可保留更多原文。',
            'Length of the context returned to the model. Larger parents include more surrounding text.',
          ),
          [512, 2048, 4096, 8192],
          64,
        ),
        slider(
          'child_chunk_size',
          t('子块大小', 'Child chunk size'),
          t(
            '用于向量匹配的文本长度。较小的子块有助于定位具体段落。',
            'Length of the text used for vector matching. Smaller chunks can pinpoint specific passages.',
          ),
          [64, 384, 1024, 2048],
          32,
        ),
      ],
      ExpansionTile(
        key: const PageStorageKey('chunk-advanced'),
        tilePadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        shape: const Border(),
        title: Text(t('高级选项', 'Advanced options'), style: style.label),
        children: [
          row(
            t('每块 Token 上限', 'Token limit per chunk'),
            t(
              '限制每个分块的 Token 数量。设为 0 时仅按字符数切分。',
              'Limit the tokens per chunk. Set to 0 to use the character limit alone.',
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                AFIconButton(
                  tooltip: t('减少上限', 'Decrease limit'),
                  icon: const Icon(Icons.remove),
                  onPressed: strategy == 'legacy' || token <= 0
                      ? null
                      : () => stepToken(-64),
                ),
                Flexible(
                  child: SizedBox(
                    width: 98,
                    child: TextField(
                      key: const PageStorageKey('chunking_config.token_limit'),
                      controller: tokenInput,
                      enabled: strategy != 'legacy',
                      textAlign: TextAlign.center,
                      keyboardType: TextInputType.number,
                      decoration: _decoration,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        TextInputFormatter.withFunction(
                          (old, next) => next.text.isEmpty ||
                                  (int.tryParse(next.text) ?? 8193) <= 8192
                              ? next
                              : old,
                        ),
                      ],
                      onChanged: (s) =>
                          change('token_limit', int.tryParse(s) ?? 0),
                    ),
                  ),
                ),
                AFIconButton(
                  tooltip: t('增加上限', 'Increase limit'),
                  icon: const Icon(Icons.add),
                  color: style.accent,
                  onPressed: strategy == 'legacy' || token >= 8192
                      ? null
                      : () => stepToken(64),
                ),
              ],
            ),
          ),
          tags(
            'languages',
            t('文档语言', 'Document languages'),
            t(
              '为结构识别指定语言。留空时由引擎自动检测。',
              'Choose language hints for structure detection. Leave empty for automatic detection.',
            ),
            knowledgeBaseChunkLanguageLabels(context),
            t('自动检测', 'Auto-detect'),
          ),
        ],
      ),
    ];
  }
}

Map<String, String> knowledgeBaseChunkSeparatorLabels(BuildContext context) {
  String t(String zh, String en) => kbText(context, zh, en);
  return {
    '\n\n': t(r'双换行（\n\n）', r'Blank line (\n\n)'),
    '\n': t(r'单换行（\n）', r'Newline (\n)'),
    '。': t('中文句号（。）', 'Period (。)'),
    '？': t('问号（？）', 'Question mark (？)'),
    ';': t('英文分号（;）', 'Semicolon (;)'),
    '；': t('中文分号（；）', 'Semicolon (；)'),
    '！': t('感叹号（！）', 'Exclamation mark (！)'),
    ' ': t('空格', 'Space'),
  };
}

Map<String, String> knowledgeBaseChunkLanguageLabels(BuildContext context) => {
      'zh': kbText(context, '中文', 'Chinese'),
      'en': kbText(context, '英语', 'English'),
      'de': kbText(context, '德语', 'German'),
    };

class _ChunkStrategyMenuItem extends StatefulWidget {
  const _ChunkStrategyMenuItem({
    required this.label,
    required this.selected,
    required this.pressedColor,
  });

  final String label;
  final bool selected;
  final Color? pressedColor;

  @override
  State<_ChunkStrategyMenuItem> createState() => _ChunkStrategyMenuItemState();
}

class _ChunkStrategyMenuItemState extends State<_ChunkStrategyMenuItem> {
  bool _hovered = false;
  bool _pressed = false;

  void _endPress(PointerEvent event) {
    if (_pressed) setState(() => _pressed = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final focused = Focus.maybeOf(context)?.hasFocus ?? false;
    final fill = theme.fillColorScheme;
    final hover = widget.selected
        ? fill.contentVisibleHover
        : _hovered || focused
            ? fill.contentHover
            : null;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: widget.pressedColor == null
            ? null
            : (event) {
                if (event.buttons == kPrimaryButton) {
                  setState(() => _pressed = true);
                }
              },
        onPointerUp: _endPress,
        onPointerCancel: _endPress,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: theme.spacing.xs),
          child: Container(
            alignment: AlignmentDirectional.centerStart,
            constraints: const BoxConstraints(
              minHeight: roundedDropdownOptionMinHeight,
            ),
            padding: EdgeInsets.symmetric(horizontal: theme.spacing.m),
            decoration: BoxDecoration(
              color: _pressed ? widget.pressedColor ?? hover : hover,
              borderRadius: BorderRadius.circular(theme.borderRadius.m),
            ),
            child: Text(widget.label),
          ),
        ),
      ),
    );
  }
}

class KnowledgeBaseChunkChoices extends StatefulWidget {
  const KnowledgeBaseChunkChoices({
    super.key,
    required this.title,
    required this.placeholder,
    required this.options,
    required this.selected,
    required this.enabled,
    required this.allowCustom,
    required this.onChanged,
    this.maxSelections,
    this.maxCustomLength,
  });
  final String title, placeholder;
  final Map<String, String> options;
  final List<String> selected;
  final bool enabled;
  final bool allowCustom;
  final int? maxSelections, maxCustomLength;
  final ValueChanged<List<String>> onChanged;
  @override
  State<KnowledgeBaseChunkChoices> createState() => _ChunkChoicesState();
}

class _ChunkChoicesState extends State<KnowledgeBaseChunkChoices> {
  bool open = false;
  final custom = TextEditingController();
  bool get canAdd =>
      widget.maxSelections == null ||
      widget.selected.length < widget.maxSelections!;
  @override
  void dispose() {
    custom.dispose();
    super.dispose();
  }

  void toggle(String key) {
    final items = [...widget.selected];
    if (items.contains(key)) {
      items.remove(key);
    } else if (canAdd) {
      items.add(key);
    }
    widget.onChanged(items);
  }

  void addCustom() {
    final key = custom.text;
    if (key.isEmpty || !canAdd) return;
    if (!widget.selected.contains(key)) {
      widget.onChanged([...widget.selected, key]);
    }
    custom.clear();
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final expanded = open && widget.enabled;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: style.fill,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.selected.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final key in widget.selected)
                    InputChip(
                      label: Text(
                        widget.options[key] ?? key,
                        overflow: TextOverflow.ellipsis,
                      ),
                      labelStyle: TextStyle(fontSize: 12, color: style.primary),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(5),
                      ),
                      backgroundColor: style.surface,
                      side: BorderSide(color: style.border),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: EdgeInsets.zero,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 5),
                      visualDensity: VisualDensity.compact,
                      deleteIcon: const Icon(Icons.close, size: 14),
                      onDeleted: widget.enabled ? () => toggle(key) : null,
                    ),
                ],
              ),
            ),
          TextButton(
            onPressed:
                widget.enabled ? () => setState(() => open = !open) : null,
            style: TextButton.styleFrom(
              foregroundColor: style.secondary,
              minimumSize: const Size(0, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ).dropdownTrigger(expanded),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.selected.isEmpty)
                  Expanded(child: Text(widget.placeholder)),
                DropdownArrow(
                  open: expanded,
                  child: Icon(
                    Icons.expand_more,
                    semanticLabel: widget.title,
                    size: 16,
                  ),
                ),
              ],
            ),
          ),
          if (expanded) ...[
            Wrap(
              spacing: 4,
              children: [
                for (final item in widget.options.entries)
                  FilterChip(
                    label: Text(item.value),
                    selected: widget.selected.contains(item.key),
                    onSelected: canAdd || widget.selected.contains(item.key)
                        ? (_) => toggle(item.key)
                        : null,
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            if (widget.allowCustom)
              TextField(
                key: PageStorageKey('custom-${widget.title}'),
                controller: custom,
                enabled: canAdd,
                maxLength: widget.maxCustomLength,
                onSubmitted: (_) => addCustom(),
                decoration: InputDecoration(
                  counterText: '',
                  hintText: kbText(context, '添加自定义项', 'Add custom value'),
                  suffixIcon: AFIconButton(
                    icon: const Icon(Icons.add),
                    tooltip: kbText(context, '添加', 'Add'),
                    onPressed: canAdd ? addCustom : null,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _ChunkPreview extends StatefulWidget {
  const _ChunkPreview({required this.run});
  final Future<Map<String, dynamic>> Function(String) run;
  @override
  State<_ChunkPreview> createState() => _ChunkPreviewState();
}

class _ChunkPreviewState extends State<_ChunkPreview> {
  String sample = '';
  bool busy = false;
  Object? error;
  Map<String, dynamic>? result;
  Future<void> preview() async {
    setState(() {
      busy = true;
      error = null;
      result = null;
    });
    try {
      final data = await widget.run(sample);
      if (mounted) setState(() => result = data);
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String zh, String en) => kbText(context, zh, en);
    final style = KnowledgeBaseStyle.of(context);
    final chunks = (result?['chunks'] as List?) ?? [];
    final count = result?['stats']?['count'] ?? chunks.length;
    return AlertDialog(
      backgroundColor: style.surface,
      title: Text(t('测试分块效果', 'Test chunking')),
      content: SizedBox(
        width: 560,
        height: 420,
        child: ListView.builder(
          itemCount: chunks.length + 1,
          itemBuilder: (_, index) {
            if (index == 0)
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    t(
                      '粘贴一段原文，使用当前设置查看切分结果。',
                      'Paste a sample to see how the current settings split it.',
                    ),
                    style: style.label,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    minLines: 3,
                    maxLines: 6,
                    maxLength: 65536,
                    readOnly: busy,
                    decoration: InputDecoration(
                      labelText: t('样本文本', 'Sample text'),
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (v) => setState(() {
                      sample = v;
                      result = null;
                      error = null;
                    }),
                  ),
                  if (busy) const LinearProgressIndicator(),
                  if (error != null)
                    Text(
                      kbError(context, error),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (result != null)
                    Text(
                      t('共 $count 个分块', '$count chunks'),
                      style: style.body,
                    ),
                  if (count > chunks.length)
                    Text(
                      t(
                        '显示前 ${chunks.length} 个',
                        'Showing the first ${chunks.length}',
                      ),
                      style: style.caption,
                    ),
                ],
              );
            final chunk = chunks[index - 1];
            return Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t(
                      '分块 $index · ${chunk['size_chars']} 字符',
                      'Chunk $index · ${chunk['size_chars']} chars',
                    ),
                    style: style.caption,
                  ),
                  SelectableText(chunk['content'] as String),
                  Divider(color: style.border),
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('关闭', 'Close')),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: style.accent),
          onPressed: busy || sample.trim().isEmpty ? null : preview,
          child: Text(t('运行测试', 'Run preview')),
        ),
      ],
    );
  }
}
