part of 'workspace_agent_settings_dialog.dart';

extension on _WorkspaceAgentSettingsDialogState {
  Widget _setting(
    String title,
    String description,
    Widget control, {
    double width = 423,
    double height = 115,
    String? titleSuffix,
  }) =>
      _row(
        title,
        description,
        control,
        height: height,
        controlWidth: width,
        titleSuffix: titleSuffix,
      );

  Widget _switchSetting(
    String title,
    String description,
    String key, {
    bool fallback = false,
  }) =>
      _row(
        title,
        description,
        _toggle(title, _value(key, fallback), (value) => _change(key, value)),
        height: 115,
      );

  Widget _number(
    String title,
    int value,
    int minimum,
    int maximum,
    ValueChanged<int> onChanged,
  ) =>
      Semantics(
        label: title,
        child: TextFormField(
          key: ValueKey('workspace-agent-$title'),
          initialValue: '$value',
          style: _WorkspaceAgentSettingsDialogState._controlTextStyle,
          enabled: !saving,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (text) {
            final value = text.isEmpty && minimum == 0 ? 0 : int.tryParse(text);
            if (value == null || value < minimum || value > maximum) {
              _edit(() => invalidNumbers.add(title));
              return;
            }
            _edit(() => invalidNumbers.remove(title));
            onChanged(value);
          },
          decoration: InputDecoration(
            filled: true,
            fillColor: _field,
            isDense: true,
            border: _fieldBorder(_fieldOutline),
            enabledBorder: _fieldBorder(_fieldOutline),
            errorText:
                invalidNumbers.contains(title) ? '$minimum–$maximum' : null,
          ),
        ),
      );

  Widget _numberSetting(
    String title,
    String description,
    String key,
    int fallback,
    int minimum,
    int maximum,
  ) =>
      _setting(
        title,
        description,
        _number(
          title,
          _value(key, fallback),
          minimum,
          maximum,
          (value) => _change(key, value),
        ),
        width: 198,
      );

  Widget _sliderSetting(
    String title,
    String description,
    String key,
    num fallback,
    double min,
    double max, {
    double step = 1,
  }) {
    final current = _value<num>(key, fallback).toDouble();
    final decimals = step < 0.1 ? 2 : (step < 1 ? 1 : 0);
    return _setting(
      title,
      description,
      Row(
        children: [
          Expanded(
            child: Semantics(
              label: title,
              child: Slider(
                value: current.clamp(min, max),
                min: min,
                max: max,
                divisions: ((max - min) / step).round(),
                activeColor: _WorkspaceAgentSettingsDialogState._accent,
                onChanged: saving
                    ? null
                    : (value) => _change(
                          key,
                          step == 1
                              ? value.round()
                              : double.parse(value.toStringAsFixed(decimals)),
                        ),
              ),
            ),
          ),
          SizedBox(
            width: 42,
            child: Text(
              current.toStringAsFixed(decimals),
              style: _WorkspaceAgentSettingsDialogState._controlTextStyle,
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }

  Widget _catalog(
    String kind,
    Widget Function(List<Map<String, dynamic>>) ready, {
    String? sandboxId,
  }) {
    final cacheKey = sandboxId == null ? kind : '$kind/$sandboxId';
    return FutureBuilder(
      key: ValueKey(cacheKey),
      future: options.putIfAbsent(
        cacheKey,
        () => widget.loadOptions(kind, sandboxId: sandboxId),
      ),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: saving
                  ? null
                  : () => _edit(() {
                        options.remove(cacheKey);
                      }),
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('加载失败，重试'),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: LinearProgressIndicator(minHeight: 2),
          );
        }
        return ready(snapshot.requireData);
      },
    );
  }

  Widget _catalogDropdown(
    String kind,
    String title,
    String current,
    String defaultLabel,
    ValueChanged<String> onChanged, {
    bool Function(Map<String, dynamic>)? include,
    String? currentLabel,
  }) =>
      _catalog(kind, (items) {
        final choices = {
          '': defaultLabel,
          for (final item in items)
            if (include == null || include(item))
              item['id'] as String:
                  item['name'] as String? ?? item['id'] as String,
        };
        return _dropdown(
          title,
          choices.containsKey(current) ? current : null,
          choices,
          onChanged,
          hint: currentLabel ?? '当前配置不可用',
        );
      });

  Widget _modelSetting(
    String title,
    String description,
    String key, {
    String? type,
    String defaultLabel = '使用默认模型',
  }) =>
      _setting(
        title,
        description,
        _catalogDropdown(
          type == null ? 'chat-models' : 'library-models',
          title,
          _value(key, ''),
          defaultLabel,
          (value) => _change(key, value),
          include: type == null ? null : (item) => item['type'] == type,
        ),
      );

  List<Widget> _prompt() => [
        SliverList.list(
          children: [
            const SizedBox(height: 34),
            Row(
              children: [
                _heading('系统提示词'),
                ExcludeSemantics(
                  child: Text(
                    ' *',
                    style: _WorkspaceAgentSettingsDialogState
                        ._fieldTitleTextStyle
                        .copyWith(
                      color: _WorkspaceAgentSettingsDialogState._accent,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '自定义系统提示词，定义智能体的角色、回答规则和工作要求。\n'
              '留空时使用默认提示词，也可以从模板开始编辑。智能推理模式下，工具权限与本轮来源由系统单独控制。',
              style: _WorkspaceAgentSettingsDialogState._descriptionTextStyle,
            ),
            const SizedBox(height: 20),
          ],
        ),
        SliverLayoutBuilder(
          builder: (context, constraints) {
            const bottomGap = 32.0;
            final availableHeight = constraints.viewportMainAxisExtent -
                constraints.precedingScrollExtent;
            return SliverPadding(
              padding: const EdgeInsets.only(bottom: bottomGap),
              sliver: SliverToBoxAdapter(
                child: SizedBox(
                  height: (availableHeight - bottomGap).clamp(160.0, 504.0),
                  child: _systemPromptEditor(),
                ),
              ),
            );
          },
        ),
        if (mode == _WorkspaceAgentSettingsDialogState._quick)
          SliverList.list(children: _quickAnswerPrompts()),
      ];

  Widget _systemPromptEditor() => DecoratedBox(
        decoration: BoxDecoration(
          color: _field,
          border: Border.all(color: _fieldOutline, width: 0.5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Semantics(
                label: '系统提示词',
                child: TextFormField(
                  key: const ValueKey('workspace-agent-系统提示词'),
                  controller: instructions,
                  enabled: !saving,
                  maxLength: 4000,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: _WorkspaceAgentSettingsDialogState._controlTextStyle
                      .copyWith(color: _ink),
                  decoration: InputDecoration(
                    hintText: '输入系统提示词，或从模板开始',
                    hintStyle: _WorkspaceAgentSettingsDialogState
                        ._descriptionTextStyle
                        .copyWith(
                      color: _muted,
                      fontWeight: FontWeight.w400,
                    ),
                    counterText: '',
                    border: InputBorder.none,
                    focusedBorder: _fieldBorder(
                      _WorkspaceAgentSettingsDialogState._accent,
                    ),
                    contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: _muted,
                      minimumSize: const Size(0, 42),
                      textStyle:
                          _WorkspaceAgentSettingsDialogState._controlTextStyle,
                    ),
                    onPressed: saving
                        ? null
                        : () => _edit(() {
                              instructions.clear();
                              final preset = _map(presets[type]?['config']);
                              changes['system_prompt_id'] = mode ==
                                      _WorkspaceAgentSettingsDialogState._smart
                                  ? preset['system_prompt_id'] as String? ?? ''
                                  : '';
                            }),
                    icon: const Icon(Icons.undo, size: 18),
                    label: const Text('恢复默认'),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      backgroundColor: _surface,
                      foregroundColor: _ink,
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      textStyle: Theme.of(context).textTheme.bodyLarge?.merge(
                            _WorkspaceAgentSettingsDialogState._controlTextStyle
                                .copyWith(fontWeight: FontWeight.w600),
                          ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: saving ? null : _chooseSystemPromptTemplate,
                    icon: const Icon(Icons.grid_view_outlined, size: 18),
                    label: const Text('使用模板'),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  List<Widget> _quickAnswerPrompts() => [
        _nativePromptField(
          '上下文模板',
          'context_template',
          templateGroup: 'context_template',
        ),
        if (multiTurn && _value('enable_rewrite', true)) ...[
          _nativePromptField(
            '改写系统提示词',
            'rewrite_prompt_system',
            templateGroup: 'rewrite',
          ),
          _nativePromptField('改写用户提示词', 'rewrite_prompt_user'),
        ],
        if (scope != 'none') ...[
          _setting(
            '兜底策略',
            '知识库检索未找到可用结果时采用的回答方式。',
            _dropdown(
              '兜底策略',
              _value<String>('fallback_strategy', 'model'),
              const {'model': '模型回答', 'fixed': '固定回复'},
              (value) => _change('fallback_strategy', value),
            ),
          ),
          if (_value('fallback_strategy', 'model') == 'fixed')
            _nativePromptField(
              '固定回复',
              'fallback_response',
              templateGroup: 'fallback',
            )
          else
            _nativePromptField(
              '兜底提示词',
              'fallback_prompt',
              templateGroup: 'fallback',
            ),
        ],
      ];

  Widget _nativePromptField(
    String title,
    String field, {
    String? templateGroup,
  }) =>
      Padding(
        padding: const EdgeInsets.only(top: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _heading(title),
                if (templateGroup != null)
                  TextButton(
                    onPressed: saving
                        ? null
                        : () async {
                            final template = await _choosePromptTemplate(
                              title,
                              templateGroup,
                              fallbackMode: field == 'fallback_prompt'
                                  ? 'model'
                                  : 'fixed',
                            );
                            if (!mounted || template == null) return;
                            _edit(() {
                              changes[field] = template['content'];
                              if (field == 'context_template') {
                                changes['context_template_id'] = template['id'];
                              }
                              if (field == 'rewrite_prompt_system' &&
                                  template['user'] is String) {
                                changes['rewrite_prompt_user'] =
                                    template['user'];
                              }
                              promptTemplateRevision++;
                            });
                          },
                    child: const Text(
                      '使用模板',
                      style:
                          _WorkspaceAgentSettingsDialogState._controlTextStyle,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: ValueKey('workspace-agent-$field-$promptTemplateRevision'),
              initialValue: _value(field, ''),
              enabled: !saving,
              minLines: 3,
              maxLines: 6,
              maxLength: 64000,
              style: _WorkspaceAgentSettingsDialogState._controlTextStyle,
              decoration: InputDecoration(
                hintText: '留空时使用 WeKnora 默认配置',
                counterText: '',
                filled: true,
                fillColor: _field,
                border: _fieldBorder(_fieldOutline),
              ),
              onChanged: (value) => _edit(() {
                changes[field] = value;
                if (field == 'context_template' && value.isEmpty) {
                  changes['context_template_id'] = '';
                }
              }),
            ),
          ],
        ),
      );

  Future<void> _chooseSystemPromptTemplate() async {
    final group = mode == _WorkspaceAgentSettingsDialogState._smart
        ? 'agent_system_prompt'
        : 'system_prompt';
    final template = await _choosePromptTemplate('系统提示词', group);
    if (!mounted || template == null) return;
    _edit(() {
      final content = template['content'] as String;
      instructions.text = content.characters.take(4000).join();
      changes['system_prompt_id'] = template['id'];
    });
  }

  Future<Map<String, dynamic>?> _choosePromptTemplate(
    String title,
    String group, {
    String? fallbackMode,
  }) =>
      showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialogContext) => SimpleDialog(
          title: Text('选择$title模板'),
          children: [
            _catalog('prompts', (items) {
              final templates = items.where(
                (item) =>
                    item['group'] == group &&
                    (group != 'fallback' ||
                        (item['mode'] ?? 'fixed') == fallbackMode),
              );
              return SizedBox(
                width: 480,
                height: 320,
                child: ListView(
                  children: [
                    if (templates.isEmpty)
                      const ListTile(title: Text('没有可用模板')),
                    for (final item in templates)
                      ListTile(
                        title: Text(
                          item['name'] as String? ?? item['id'] as String,
                        ),
                        subtitle: Text(
                          item['content'] as String,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => Navigator.pop(dialogContext, item),
                      ),
                  ],
                ),
              );
            }),
          ],
        ),
      );

  List<Widget> _model() {
    final tokens = _value('max_completion_tokens', 0);
    final iterations = _value('max_iterations', 0);
    final defaultTokens =
        mode == _WorkspaceAgentSettingsDialogState._smart ? 24576 : 2048;
    return [
      _setting(
        '模型',
        '从「设置 → 模型管理 → 对话」中选择可用模型。',
        _catalogDropdown(
          'chat-models',
          '模型',
          _value('model_id', ''),
          '使用默认模型',
          (value) => _change('model_id', value),
          currentLabel: agent?.modelName,
        ),
      ),
      _sliderSetting(
        '温度',
        '控制输出的随机性，0 更稳定，1 更随机。',
        'temperature',
        0.7,
        0,
        1,
        step: 0.1,
      ),
      _setting(
        '最大生成 Token 数',
        '限制每轮生成的 Token 数。',
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _segmented(
              tokens == 0 ? 'default' : 'custom',
              const [('default', '默认'), ('custom', '自定义')],
              (value) => _edit(() {
                invalidNumbers.remove('生成 Token 数');
                changes['max_completion_tokens'] =
                    value == 'default' ? 0 : defaultTokens;
              }),
              prominentSelection: true,
            ),
            const SizedBox(height: 8),
            if (tokens > 0)
              _number(
                '生成 Token 数',
                tokens,
                100,
                100000,
                (value) => _change('max_completion_tokens', value),
              )
            else
              Text(
                '$defaultTokens',
                style: _WorkspaceAgentSettingsDialogState._controlTextStyle
                    .copyWith(
                  color: _muted,
                  fontWeight: FontWeight.w500,
                ),
              ),
          ],
        ),
        width: 198,
        height: 136,
      ),
      _setting(
        '思考模式',
        '需要模型支持扩展思考。',
        _dropdown(
          '思考模式',
          _value<String>('reasoning_effort', ''),
          const {
            '': '模型默认',
            'off': '关闭',
            'auto': '自动',
            'minimal': '最少',
            'low': '低',
            'medium': '中',
            'high': '高',
            'xhigh': '很高',
            'max': '最大',
          },
          (value) => _change('reasoning_effort', value),
        ),
      ),
      _switchSetting(
        '输出来源引用',
        '在回答中展示知识库和网页来源。',
        'citation_enabled',
        fallback: true,
      ),
      _modelSetting(
        'ReRank 模型',
        '对知识库检索结果重新排序。',
        'rerank_model_id',
        type: 'Rerank',
        defaultLabel: '使用默认 ReRank 模型',
      ),
      if (mode == _WorkspaceAgentSettingsDialogState._quick &&
          multiTurn &&
          _value('enable_rewrite', true))
        _modelSetting(
          '问题理解模型',
          '用于多轮对话中的问题改写。',
          'query_understand_model_id',
          defaultLabel: '使用对话模型',
        ),
      if (mode == _WorkspaceAgentSettingsDialogState._smart) ...[
        _setting(
          '最大迭代次数',
          '限制智能体单次任务的推理步数。',
          Column(
            children: [
              _segmented(
                iterations < 0 ? 'none' : 'limit',
                const [('limit', '限制'), ('none', '不限制')],
                (value) => _edit(() {
                  invalidNumbers.remove('迭代次数');
                  changes['max_iterations'] = value == 'none' ? -1 : 10;
                }),
                prominentSelection: true,
              ),
              if (iterations >= 0) ...[
                const SizedBox(height: 8),
                _number(
                  '迭代次数',
                  iterations == 0 ? 10 : iterations,
                  2,
                  50,
                  (value) => _change('max_iterations', value),
                ),
              ],
            ],
          ),
          width: 198,
          height: 152,
        ),
        _numberSetting(
          'LLM 调用超时',
          '单次 LLM 调用的最长等待时间（秒）。0 使用系统默认。',
          'llm_call_timeout',
          120,
          0,
          3600,
        ),
      ],
    ];
  }

  List<Widget> _multiTurn() => [
        if (mode == _WorkspaceAgentSettingsDialogState._quick) ...[
          _row(
            '多轮对话',
            '结合历史消息理解本轮问题。',
            _toggle(
              '多轮对话',
              multiTurn,
              (value) => _edit(() => multiTurn = value),
            ),
            height: 115,
          ),
          _numberSetting(
            '历史保留轮数',
            '保留多少轮消息。',
            'history_turns',
            5,
            1,
            100,
          ),
          _switchSetting(
            '问题改写',
            '结合历史对话补全本轮问题。',
            'enable_rewrite',
            fallback: true,
          ),
        ],
        if (mode == _WorkspaceAgentSettingsDialogState._smart)
          _switchSetting(
            '保留检索结果',
            '延续前轮知识库检索结果。关闭时每轮重新检索。',
            'retain_retrieval_history',
          ),
      ];

  String get _recommendation => followUp ? 'follow_ups' : 'starters';

  Map<String, dynamic> _recommendationValues(String kind) => {
        ..._map(_map(advanced['question_suggestions'])[kind]),
        ..._map(_map(changes['question_suggestions'])[kind]),
      };

  Iterable<String> get _questionList =>
      (_recommendationValues('starters')['items'] as List? ?? const [])
          .whereType<String>();

  void _setRecommendation(String kind, String key, Object value) {
    final patch = _map(changes['question_suggestions']);
    _change('question_suggestions', {
      ...patch,
      kind: {..._map(patch[kind]), key: value},
    });
  }

  void _saveStarterQuestions() => _setRecommendation(
        'starters',
        'items',
        starterQuestions
            .map((c) => c.text.trim())
            .where((s) => s.isNotEmpty)
            .toList(),
      );

  List<Widget> _questions() {
    final kind = _recommendation;
    final current = _recommendationValues(kind);
    final title = followUp ? '生成回答后推荐' : '展示开场问题';
    final countLabel = '$title展示数量';
    final enabled = current['enabled'] as bool? ??
        (!followUp && advanced['question_suggestions'] == null);
    final sourceMode = current['mode'] as String? ?? 'hybrid';
    const accent = _WorkspaceAgentSettingsDialogState._accent;
    final categories =
        _strings(current['categories'] ?? ['clarify', 'deepen', 'action']);
    final instruction = current['additional_instruction'] as String? ?? '';
    const instructionLimit = 2000;

    Widget checkbox(String label, bool value, ValueChanged<bool>? onChanged) =>
        ListTileTheme.merge(
          horizontalTitleGap: 0,
          minLeadingWidth: 0,
          child: CheckboxListTile(
            title: Text(
              label,
              style:
                  _WorkspaceAgentSettingsDialogState._controlTextStyle.copyWith(
                color: value && !saving ? _ink : null,
              ),
            ),
            value: value,
            onChanged: saving || onChanged == null
                ? null
                : (checked) => onChanged(checked!),
            fillColor: WidgetStateProperty.resolveWith(
              (states) => !saving && states.contains(WidgetState.selected)
                  ? accent
                  : null,
            ),
            checkColor: Colors.white,
            checkboxShape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            dense: true,
          ),
        );

    Widget tab(bool isFollowUp, String label) {
      final selected = followUp == isFollowUp;
      return Semantics(
        selected: selected,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: selected
                ? const Border(bottom: BorderSide(color: accent, width: 2))
                : null,
          ),
          child: TextButton(
            onPressed: saving
                ? null
                : () {
                    if (selected) return;
                    _edit(() {
                      invalidNumbers.removeAll([countLabel, '上下文轮数']);
                      followUp = isFollowUp;
                    });
                  },
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 46),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(8)),
              ),
              foregroundColor: selected ? accent : _muted,
              textStyle: Theme.of(context).textTheme.bodyLarge?.merge(
                    _WorkspaceAgentSettingsDialogState._fieldTitleTextStyle
                        .copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
            ),
            child: Text(label),
          ),
        ),
      );
    }

    final enabledToggle = _toggle(
      title,
      enabled,
      (value) {
        if (!followUp && !value) invalidNumbers.remove(countLabel);
        _setRecommendation(kind, 'enabled', value);
      },
    );
    return [
      const SizedBox(height: 20),
      Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Divider(height: 1, thickness: 1, color: _line),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 52,
              children: [tab(false, '开场推荐'), tab(true, '回答后推荐')],
            ),
          ),
        ],
      ),
      _row(
        title,
        followUp ? 'WeKnora 完整回答后异步生成，不阻塞主回答，可能增加模型调用。' : '在用户首次提问前展示建议问题。',
        followUp
            ? Theme(
                data: ThemeData.from(
                  colorScheme: Theme.of(context).colorScheme,
                  useMaterial3: true,
                ),
                child: enabledToggle,
              )
            : enabledToggle,
        height: 115,
      ),
      if (followUp || enabled) ...[
        _setting(
          '内容来源',
          '',
          _dropdown(
            '内容来源',
            sourceMode,
            {
              'hybrid': '混合',
              'knowledge': '知识库',
              if (followUp) 'generated': '模型生成' else 'curated': '运营配置',
            },
            (value) => _setRecommendation(kind, 'mode', value),
          ),
          height: followUp ? 110 : 115,
        ),
        _setting(
          '展示数量',
          '',
          _number(
            countLabel,
            current['count'] as int? ?? (followUp ? 3 : 6),
            1,
            followUp ? 5 : 8,
            (value) => _setRecommendation(kind, 'count', value),
          ),
          width: 198,
          height: followUp ? 110 : 115,
        ),
      ],
      if (followUp) ...[
        if (sourceMode != 'knowledge')
          _setting(
            '生成模型',
            '未指定时使用本轮对话模型。',
            _catalogDropdown(
              'chat-models',
              '生成模型',
              current['model_id'] as String? ?? '',
              '使用对话模型',
              (value) => _setRecommendation(kind, 'model_id', value),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 28),
          child: Text(
            '高级生成设置',
            style: _WorkspaceAgentSettingsDialogState._fieldTitleTextStyle
                .copyWith(color: _muted),
          ),
        ),
        _setting(
          '上下文轮数',
          '',
          _number(
            '上下文轮数',
            current['max_context_turns'] as int? ?? 2,
            1,
            5,
            (value) => _setRecommendation(kind, 'max_context_turns', value),
          ),
          width: 198,
          height: 78,
        ),
        _setting(
          '问题类型',
          '',
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              for (final (id, label) in const [
                ('clarify', '澄清'),
                ('deepen', '深入'),
                ('action', '下一步'),
              ])
                SizedBox(
                  width: id == 'action' ? 100 : 84,
                  child: checkbox(
                    label,
                    categories.contains(id),
                    categories.length == 1 && categories.contains(id)
                        ? null
                        : (checked) => _setRecommendation(
                              kind,
                              'categories',
                              checked
                                  ? [...categories, id]
                                  : categories
                                      .where((item) => item != id)
                                      .toList(),
                            ),
                  ),
                ),
            ],
          ),
          width: 268,
          height: 86,
        ),
        const SizedBox(height: 28),
        _heading('附加生成要求'),
        const SizedBox(height: 20),
        Stack(
          children: [
            Semantics(
              label: '附加生成要求',
              child: TextFormField(
                key: const ValueKey('workspace-agent-follow-up-instructions'),
                initialValue: instruction,
                enabled: !saving,
                maxLength: instructionLimit,
                maxLines: 5,
                style: _WorkspaceAgentSettingsDialogState._controlTextStyle
                    .copyWith(color: _ink),
                decoration: InputDecoration(
                  hintText: '例如：优先推荐能帮助用户落地执行的问题，避免宽泛问题或重复当前回答…',
                  hintStyle: TextStyle(color: _muted),
                  counterText: '',
                  filled: true,
                  fillColor: _field,
                  contentPadding: const EdgeInsets.fromLTRB(20, 18, 20, 38),
                  border: _fieldBorder(_fieldOutline),
                  enabledBorder: _fieldBorder(_fieldOutline),
                  focusedBorder: _fieldBorder(accent),
                ),
                onChanged: (value) =>
                    _setRecommendation(kind, 'additional_instruction', value),
              ),
            ),
            PositionedDirectional(
              end: 12,
              bottom: 12,
              child: IgnorePointer(
                child: Text(
                  '${instruction.characters.length}/$instructionLimit',
                  style: _WorkspaceAgentSettingsDialogState
                      ._descriptionTextStyle
                      .copyWith(color: _muted),
                ),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 30),
          child: Divider(height: 1, thickness: 1, color: _line),
        ),
        _heading('展示与兜底规则'),
        const SizedBox(height: 10),
        for (final (key, label, fallback) in const [
          ('suppress_on_fallback', '兜底回答后不展示', true),
          ('suppress_when_answer_asks_question', '回答本身以提问结尾时不展示', true),
          ('knowledge_fallback', '模型生成失败时使用知识库候选', true),
          ('allow_regenerate', '允许用户换一批', false),
        ])
          checkbox(
            label,
            current[key] as bool? ?? fallback,
            (value) => _setRecommendation(kind, key, value),
          ),
        const SizedBox(height: 36),
      ] else if (enabled && sourceMode != 'knowledge') ...[
        const SizedBox(height: 20),
        _heading('运营配置问题  ${starterQuestions.length}/8'),
        const SizedBox(height: 8),
        Text(
          sourceMode == 'hybrid' ? '与知识库推荐一起展示。' : '只展示在这里配置的问题。',
          style: _WorkspaceAgentSettingsDialogState._descriptionTextStyle,
        ),
        const SizedBox(height: 12),
        for (final controller in starterQuestions)
          Padding(
            key: ObjectKey(controller),
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    enabled: !saving,
                    maxLength: 200,
                    decoration: InputDecoration(
                      hintText: '输入开场问题',
                      counterText: '',
                      filled: true,
                      fillColor: _field,
                      border: _fieldBorder(_fieldOutline),
                    ),
                    onChanged: (_) => _saveStarterQuestions(),
                  ),
                ),
                AFIconButton(
                  tooltip: '删除问题',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: saving
                      ? null
                      : () {
                          _edit(() => starterQuestions.remove(controller));
                          WidgetsBinding.instance.addPostFrameCallback(
                            (_) => controller.dispose(),
                          );
                          _saveStarterQuestions();
                        },
                ),
              ],
            ),
          ),
        OutlinedButton.icon(
          onPressed: saving || starterQuestions.length >= 8
              ? null
              : () =>
                  _edit(() => starterQuestions.add(TextEditingController())),
          icon: const Icon(Icons.add),
          label: const Text('添加问题'),
        ),
      ],
    ];
  }

  List<Widget> _web() => [
        _row(
          '网络搜索',
          '允许智能体在对话中搜索网页。',
          _toggle(
            '网络搜索',
            webSearch,
            (value) => _edit(() => webSearch = value),
          ),
          height: 115,
        ),
        if (webSearch) ...[
          _setting(
            '搜索引擎',
            '选择智能体使用的搜索引擎。',
            _catalogDropdown(
              'web',
              '搜索引擎',
              _value('web_search_provider_id', ''),
              '使用默认搜索引擎',
              (value) => _change('web_search_provider_id', value),
            ),
          ),
          _sliderSetting(
            '最大搜索结果数',
            '每次搜索返回的最大结果数量。',
            'web_search_max_results',
            5,
            1,
            10,
          ),
          _switchSetting('自动抓取页面内容', '抓取排序靠前的网页完整内容。', 'web_fetch_enabled'),
          if (_value('web_fetch_enabled', false))
            _sliderSetting(
              '最大抓取页面数',
              '每次搜索后最多抓取的页面数量。',
              'web_fetch_top_n',
              3,
              1,
              10,
            ),
        ],
      ];

  List<Widget> _attachments() => [
        _switchSetting('图片上传', '允许在对话中上传图片并由视觉模型理解。', 'image_upload_enabled'),
        _modelSetting('VLM 模型', '用于图片分析和扫描件识别。', 'vlm_model_id', type: 'VLLM'),
        _switchSetting(
          '附件图片理解 / 扫描件 OCR',
          '在文件缺少可提取的文字时，尝试通过视觉模型识别。',
          'attachment_image_understanding',
        ),
        _numberSetting(
          '扫描件 OCR 最大页数',
          '0 使用系统默认。',
          'attachment_ocr_max_pages',
          0,
          0,
          64,
        ),
        _setting(
          '图片存储',
          '选择存储图片文件的引擎。',
          _catalogDropdown(
            'storage',
            '图片存储',
            _value('image_storage_provider', ''),
            '系统默认',
            (value) => _change('image_storage_provider', value),
          ),
        ),
        _switchSetting('语音上传', '允许上传音频并使用 ASR 模型转写。', 'audio_upload_enabled'),
        _modelSetting('ASR 模型', '用于音频转文字。', 'asr_model_id', type: 'ASR'),
        _numberSetting(
          '附件解析等待超时（秒）',
          '超时后跳过未完成的附件，0 使用系统默认。',
          'attachment_parse_wait_timeout_sec',
          0,
          0,
          600,
        ),
        const SizedBox(height: 18),
        _heading('聊天附件解析策略'),
        const SizedBox(height: 8),
        Text(
          '按文件类型选择解析引擎，仅用于当前智能体的聊天附件。',
          style: _WorkspaceAgentSettingsDialogState._descriptionTextStyle,
        ),
        _catalog('parsers', _parserRules),
      ];

  Widget _parserRules(List<Map<String, dynamic>> engines) {
    final rules = _value<List>('chat_parser_engine_rules', const []);
    final byExtension = <String, String>{
      for (final row in rules.whereType<Map<String, dynamic>>())
        for (final ext in _strings(row['file_types']))
          ext: row['engine'] as String,
    };
    return Column(
      children: [
        for (final (ext, title) in const [
          ('pdf', 'PDF 文档'),
          ('docx', 'Word 文档'),
          ('doc', 'Word 旧版文档'),
          ('pptx', '演示文档'),
          ('ppt', '旧版演示文档'),
          ('xlsx', 'Excel 表格'),
          ('xls', '旧版 Excel 表格'),
          ('epub', '电子书'),
          ('html', '网页归档'),
          ('csv', 'CSV 文件'),
          ('md', 'Markdown'),
          ('txt', '纯文本'),
          ('json', 'JSON 文件'),
          ('png', 'PNG 图片'),
          ('jpg', 'JPEG 图片'),
          ('mp3', 'MP3 音频'),
          ('wav', 'WAV 音频'),
          ('docm', 'DOCM'),
          ('htm', 'HTM'),
          ('odp', 'ODP'),
          ('odt', 'ODT'),
        ])
          _setting(
            title,
            '',
            _dropdown('解析 .$ext', byExtension[ext] ?? '', {
              '': '系统默认',
              if (byExtension[ext] case final selected?) selected: selected,
              for (final engine in engines)
                if (_strings(engine['file_types']).contains(ext))
                  engine['id'] as String:
                      engine['name'] as String? ?? engine['id'] as String,
            }, (value) {
              final kept = [
                for (final row in rules.whereType<Map<String, dynamic>>())
                  if (_strings(row['file_types']).any((item) => item != ext))
                    {
                      ...row,
                      'file_types': _strings(row['file_types'])
                          .difference({ext}).toList(),
                    },
                if (value.isNotEmpty)
                  {
                    'file_types': [ext],
                    'engine': value,
                  },
              ];
              _change('chat_parser_engine_rules', kept);
            }),
            height: 88,
            titleSuffix: '.$ext',
          ),
      ],
    );
  }

  Widget _heading(String title) => Text(
        title,
        style: _WorkspaceAgentSettingsDialogState._fieldTitleTextStyle
            .copyWith(color: _ink),
      );

  Widget _cards(
    List<Map<String, dynamic>> items,
    Set<String> selected,
    ValueChanged<Set<String>> apply,
  ) =>
      LayoutBuilder(
        builder: (context, bounds) {
          final width = bounds.maxWidth < 680
              ? bounds.maxWidth
              : (bounds.maxWidth - 12) / 2;
          const accent = _WorkspaceAgentSettingsDialogState._accent;
          final tools = section == _Section.tools;
          final (fill, selectedFill, border) = switch ((tools, _light)) {
            (true, true) => (
                _surface,
                const Color(0xFFFFF5F3),
                const BorderSide(color: Color(0xFFDDDDDD)),
              ),
            (true, false) => (
                _field,
                accent.withValues(alpha: .10),
                // Reserve the inset so toggling a tool never moves the row.
                const BorderSide(color: Colors.transparent),
              ),
            (false, _) => (
                null,
                accent.withValues(alpha: .06),
                BorderSide(color: _line),
              ),
          };
          final shape = RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: border,
          );
          final selectedShape = tools
              ? shape.copyWith(
                  side: BorderSide(
                    color: _light ? accent : accent.withValues(alpha: .5),
                  ),
                )
              : shape;
          return Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              for (final item in items)
                SizedBox(
                  width: width,
                  child: CheckboxListTile(
                    value: selected.contains(item['id']),
                    onChanged: saving
                        ? null
                        : (checked) {
                            final id = item['id'] as String;
                            checked == true
                                ? selected.add(id)
                                : selected.remove(id);
                            apply({...selected});
                          },
                    title: Text(
                      item['name'] as String? ?? item['id'] as String,
                      style: item['danger'] == true
                          ? TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            )
                          : null,
                    ),
                    subtitle: item['description'] is String
                        ? Text(
                            item['description'] as String,
                            style: const TextStyle(
                              color: _WorkspaceAgentSettingsDialogState
                                  ._descriptionColor,
                            ),
                          )
                        : null,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: accent,
                    checkColor: tools ? Colors.white : null,
                    tileColor: fill,
                    selectedTileColor: selectedFill,
                    selected: selected.contains(item['id']),
                    shape: selected.contains(item['id']) ? selectedShape : shape,
                  ),
                ),
            ],
          );
        },
      );

  Widget _knowledgeCount(int count, String kind) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$count',
            style: const TextStyle(
              color: _WorkspaceAgentSettingsDialogState._accent,
              fontSize: 20,
              fontWeight: FontWeight.w500,
              height: 1.4,
            ),
          ),
          const SizedBox(width: 8),
          Text('$kind 知识库', style: TextStyle(color: _ink, fontSize: 16)),
        ],
      );

  Widget _toolGroupHeading(String label, int count) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 12),
        child: Row(
          children: [
            Container(
              width: 3,
              height: 16,
              decoration: BoxDecoration(
                color: _WorkspaceAgentSettingsDialogState._accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  color: _ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
              decoration: ShapeDecoration(
                color: _field,
                shape: const StadiumBorder(),
              ),
              child: Text(
                '$count',
                style: TextStyle(color: _ink, fontSize: 14, height: 18 / 14),
              ),
            ),
          ],
        ),
      );

  Widget _toolSummary() => FutureBuilder(
        future: baseChoices ??= widget.loadKnowledgeBases(),
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const SizedBox.shrink();
          var rag = 0;
          var wiki = 0;
          for (final base in snapshot.requireData) {
            if (scope != 'all' && !knowledgeBases.contains(base['id'])) continue;
            if (base['rag_enabled'] == true) rag++;
            if (base['wiki_enabled'] == true) wiki++;
          }
          return Container(
            margin: const EdgeInsets.only(top: 36),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 19),
            decoration: BoxDecoration(
              color: _field,
              border: Border.all(
                color: _light
                    ? const Color(0xFFDDDDDD)
                    : const Color(0xFF484848),
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Wrap(
              spacing: 40,
              runSpacing: 8,
              children: [
                _knowledgeCount(rag, 'RAG'),
                _knowledgeCount(wiki, 'Wiki'),
              ],
            ),
          );
        },
      );

  List<Widget> _tools() => [
        _catalog('tools', (items) {
          final selected = _strings(
            _value<Object>(
              'allowed_tools',
              items
                  .where((item) => item['default'] == true)
                  .map((item) => item['id'])
                  .toList(),
            ),
          );
          final groups = <String, List<Map<String, dynamic>>>{};
          for (final item in items) {
            final group = item['group'] as String? ?? '';
            (groups[group] ??= []).add(item);
          }
          const labels = {
            'base': '基础',
            'rag': '知识库检索（RAG）',
            'wiki_read': 'Wiki 读取',
            'wiki_edit': 'Wiki 编辑',
            'wiki_issue': 'Wiki 巡检',
            'data': '数据分析',
          };
          return Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (items.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 24),
                    child: Text('没有可用的工具'),
                  ),
                for (final group in groups.entries) ...[
                  _toolGroupHeading(
                    labels[group.key] ?? (group.key.isEmpty ? '其他' : group.key),
                    group.value.length,
                  ),
                  _cards(
                    group.value,
                    selected,
                    (value) => _change('allowed_tools', value.toList()),
                  ),
                ],
              ],
            ),
          );
        }),
      ];

  List<Widget> _selection(
    String title,
    String description,
    String kind,
    String modeKey,
    String idsKey, {
    String? sandboxId,
  }) {
    final selection = _value(modeKey, 'none');
    return [
      _setting(
        title,
        description,
        _segmented(
          selection,
          const [('all', '全部'), ('selected', '指定'), ('none', '禁用')],
          (value) => _change(modeKey, value),
          prominentSelection: kind == 'mcp',
        ),
        width: 250,
      ),
      if (selection == 'selected' && sandboxId != '')
        _catalog(
          kind,
          (items) {
            final selected = _strings(_value<List>(idsKey, const []));
            return items.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child:
                        Text('当前没有可用的$title', style: TextStyle(color: _muted)),
                  )
                : _cards(
                    items,
                    selected,
                    (value) => _change(idsKey, value.toList()),
                  );
          },
          sandboxId: sandboxId,
        ),
    ];
  }

  List<Widget> _mcp() => [
        ..._selection(
          'MCP 服务',
          '选择 WeKnora 原生智能体可调用的服务。小马笔记会话使用当前对话的工具连接。',
          'mcp',
          'mcp_selection_mode',
          'mcp_services',
        ),
        _numberSetting(
          '授权等待超时（秒）',
          '等待 OAuth 授权的最长时间，0 使用系统默认。',
          'mcp_auth_wait_timeout',
          600,
          0,
          3600,
        ),
        _setting(
          '执行权限上限',
          '限制 WeKnora 原生智能体的执行权限。小马笔记内的修改仍由应用审批。',
          _dropdown(
            '执行权限上限',
            _value<String>('access_level', 'auto_write'),
            const {
              'read_only': '只读',
              'confirm': '修改前确认',
              'auto_write': '自动执行',
            },
            (value) => _change('access_level', value),
          ),
        ),
      ];

  List<Widget> _skills() {
    final sandboxId = _value('sandbox_config_id', '');
    return [
      _setting(
        '沙箱',
        '技能在此 WeKnora 沙箱中运行。',
        _catalogDropdown(
          'sandboxes',
          '沙箱',
          sandboxId,
          '选择沙箱',
          (value) {
            if (value == sandboxId) return;
            _edit(() {
              changes['sandbox_config_id'] = value;
              changes['selected_skills'] = <String>[];
              if (value.isEmpty) changes['skills_selection_mode'] = 'none';
            });
          },
        ),
      ),
      if (sandboxId.isNotEmpty)
        ..._selection(
          '技能',
          '选择所选沙箱中可用的技能。',
          'skills',
          'skills_selection_mode',
          'selected_skills',
          sandboxId: sandboxId,
        ),
    ];
  }
}
