import 'dart:math' as math;

import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_actions.dart'
    show KnowledgeBaseIcon;
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/settings/dropdown_overlay.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/agent_definition.dart';

part 'workspace_agent_settings_sections.dart';

enum _Section {
  basic('基本信息', 'kb_basic'),
  prompt('提示词', 'agent_settings_prompt'),
  model('模型配置', 'kb_models'),
  multiTurn('多轮对话', 'agent_settings_chat'),
  questions('问题推荐', 'agent_settings_help'),
  knowledge('知识库', 'agent_settings_folder'),
  web('网络搜索', 'agent_settings_globe'),
  attachments('附件上传', 'agent_settings_attachment'),
  tools('工具配置', 'agent_settings_tools'),
  mcp('MCP 服务', 'agent_settings_server'),
  skills('技能', 'agent_settings_skills');

  const _Section(this.label, this.icon);

  final String label;
  final String icon;
}

class WorkspaceAgentSettingsDialog extends StatefulWidget {
  const WorkspaceAgentSettingsDialog({
    super.key,
    required this.agent,
    this.copy = false,
    this.scopeLabel,
    required this.presets,
    required this.loadKnowledgeBases,
    required this.loadOptions,
    required this.save,
  });

  final Map<String, dynamic>? agent;
  final bool copy;
  final String? scopeLabel;
  final List<Map<String, dynamic>> presets;
  final Future<List<Map<String, dynamic>>> Function() loadKnowledgeBases;
  final Future<List<Map<String, dynamic>>> Function(
    String kind, {
    String? sandboxId,
  }) loadOptions;
  final Future<void> Function(Map<String, dynamic>) save;

  @override
  State<WorkspaceAgentSettingsDialog> createState() =>
      _WorkspaceAgentSettingsDialogState();
}

class _WorkspaceAgentSettingsDialogState
    extends State<WorkspaceAgentSettingsDialog> {
  static const _accent = Color(0xFFFF3800);
  static const _fieldTitleTextStyle = TextStyle(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w600,
  );
  static const _controlTextStyle = TextStyle(fontSize: 13, height: 18 / 13);
  static const _descriptionColor = Color(0xFF999999);
  static const _descriptionTextStyle = TextStyle(
    fontSize: 12,
    height: 17 / 12,
    color: _descriptionColor,
  );
  static const _quick = 'quick-answer';
  static const _smart = 'smart-reasoning';

  final _basePicker = GlobalKey();
  final _basePickerFocus = FocusNode();

  late final agent =
      widget.agent == null ? null : AgentDefinition.fromJson(widget.agent!);
  late final presets = {
    for (final preset in widget.presets) preset['id'] as String: preset,
  };
  late final originalType = widget.agent?['agent_type'] as String? ?? 'custom';
  late String type =
      agent == null && presets.containsKey('rag-qa') ? 'rag-qa' : originalType;
  late final originalMemory = widget.agent?['memory_enabled'] as bool? ?? true;
  late bool memory = originalMemory;
  late final name = TextEditingController(
    text: widget.copy
        ? '${agent!.name} 副本'
        : agent?.name ?? (type == 'rag-qa' ? '我的${_presetLabel(type)}' : ''),
  );
  late final description = TextEditingController(
    text: agent == null
        ? _presetDescription(type)
        : agent!.instructions == null
            ? ''
            : agent!.description,
  );
  late final instructions = TextEditingController(
    text: agent?.instructions ?? agent?.description ?? '',
  );
  late String mode = agent?.mode ?? _smart;
  late String scope = agent?.knowledgeScope ?? 'all';
  late final Set<String> originalBases =
      _strings(widget.agent?['knowledge_base_ids']);
  late Set<String> knowledgeBases = {...originalBases};
  late final Set<String> originalFileTypes =
      agent?.supportedFileTypes.toSet() ?? <String>{};
  late Set<String> fileTypes = {...originalFileTypes};
  late final originalMentionOnly =
      widget.agent?['retrieve_kb_only_when_mentioned'] == true;
  late bool mentionOnly = originalMentionOnly;
  Future<List<Map<String, dynamic>>>? baseChoices;
  late bool multiTurn = agent?.multiTurn ?? true;
  late bool webSearch = agent?.webSearch ?? false;
  late final advanced = _map(widget.agent?['advanced_settings']);
  final changes = <String, dynamic>{};
  final options = <String, Future<List<Map<String, dynamic>>>>{};
  final invalidNumbers = <String>{};
  var promptTemplateRevision = 0;
  bool followUp = false;
  late final starterQuestions = [
    for (final question in _questionList) TextEditingController(text: question),
  ];
  var section = _Section.basic;
  var presetChanged = false;
  var saving = false;
  String? error;

  bool get _light => Theme.of(context).brightness == Brightness.light;
  Color get _surface =>
      _light ? Colors.white : AppFlowyPrimitiveTokens.neutralBlack19;
  Color get _sidebar =>
      _light ? const Color(0xFFF5F5F5) : AppFlowyPrimitiveTokens.neutralBlack20;
  Color get _field =>
      _light ? const Color(0xFFF7F7F7) : AppFlowyPrimitiveTokens.neutral900;
  Color get _line =>
      _light ? const Color(0xFFF0F0F0) : AppFlowyPrimitiveTokens.neutralBlack31;
  Color get _divider => _light ? _line : const Color(0xFF252525);
  Color get _footerDivider => _light ? _line : const Color(0xFF222222);
  Color get _selectedFill => AppFlowyPrimitiveTokens.neutralBlack31;
  Color get _menuSelection => _light ? const Color(0xFFEEECEB) : _selectedFill;
  Color get _ink => _light
      ? const Color(0xFF333333)
      : Theme.of(context).colorScheme.onSurface;
  Color get _muted => _light
      ? const Color(0xFF737373)
      : Theme.of(context).colorScheme.onSurfaceVariant;
  Color get _headingInk => _light ? _ink : Colors.white;
  Color get _secondaryInk => _light ? _muted : const Color(0xFFC5C5C5);
  Color get _captionInk => _light ? _muted : const Color(0xFF999999);

  @override
  void dispose() {
    _basePickerFocus.dispose();
    name.dispose();
    description.dispose();
    instructions.dispose();
    for (final controller in starterQuestions) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _localizedPreset(String id, String field) {
    final translations = presets[id]?['i18n'] as Map?;
    return (translations?['zh-CN']?[field] ?? translations?['default']?[field])
        as String?;
  }

  String _presetLabel(String id) =>
      _localizedPreset(id, 'label') ?? (id == 'custom' ? '自定义' : id);

  String _presetDescription(String id) =>
      _localizedPreset(id, 'description') ?? '';

  Set<String> _strings(Object? values) =>
      values is List ? values.whereType<String>().toSet() : <String>{};

  Map<String, dynamic> _map(Object? value) =>
      value is Map<String, dynamic> ? value : <String, dynamic>{};

  void _edit(VoidCallback edit) => setState(edit);

  T _value<T>(String field, T fallback) {
    final value = changes[field] ?? advanced[field];
    return value is T ? value : fallback;
  }

  void _change(String key, Object value) =>
      setState(() => changes[key] = value);

  bool _sameChoices(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  bool get _saveKnowledgeScope =>
      widget.copy ||
      agent?.knowledgeScope != scope ||
      (scope == 'selected' && !_sameChoices(knowledgeBases, originalBases));

  void _selectPreset(String value) {
    final config = presets[value]?['config'] as Map?;
    setState(() {
      if (name.text.isEmpty || name.text == '我的${_presetLabel(type)}') {
        name.text = '我的${_presetLabel(value)}';
      }
      if (description.text.isEmpty ||
          description.text == _presetDescription(type)) {
        description.text = _presetDescription(value);
      }
      type = value;
      presetChanged = true;
      if (config != null) {
        if (config['system_prompt_id'] != null) {
          instructions.clear();
          changes['system_prompt_id'] = config['system_prompt_id'];
        }
        if (config['allowed_tools'] is List) {
          changes['allowed_tools'] = config['allowed_tools'];
        }
        scope = config['kb_selection_mode'] as String? ?? scope;
        fileTypes = _strings(config['supported_file_types']);
        mentionOnly =
            config['retrieve_kb_only_when_mentioned'] as bool? ?? mentionOnly;
        webSearch = config['web_search_enabled'] as bool? ?? webSearch;
      }
    });
  }

  Future<void> _save() async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final recommendationChanges = _map(changes['question_suggestions']);
      final advancedSettings = {
        if (widget.copy) ...advanced,
        ...changes,
        if (widget.copy && recommendationChanges.isNotEmpty)
          'question_suggestions': {
            ..._map(advanced['question_suggestions']),
            for (final kind in recommendationChanges.keys)
              kind: _recommendationValues(kind),
          },
      };
      await widget.save({
        'name': name.text.trim(),
        'description': description.text.trim(),
        'instructions': instructions.text.trim(),
        'mode': mode,
        if (presets.containsKey(type) &&
            (agent == null ? mode == _smart : widget.copy || presetChanged))
          'agent_type': type,
        if (agent == null || widget.copy || memory != originalMemory)
          'memory_enabled': memory,
        if (_saveKnowledgeScope) 'knowledge_scope': scope,
        if (scope == 'selected' && _saveKnowledgeScope)
          'knowledge_base_ids': knowledgeBases.toList(),
        if (widget.copy ||
            !_sameChoices(fileTypes, originalFileTypes) ||
            presetChanged)
          'supported_file_types': fileTypes.toList(),
        if (widget.copy || mentionOnly != originalMentionOnly || presetChanged)
          'retrieve_kb_only_when_mentioned': mentionOnly,
        'multi_turn': mode == _smart || multiTurn,
        'web_search': webSearch,
        if (advancedSettings.isNotEmpty) 'advanced_settings': advancedSettings,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !saving,
        child: Dialog(
          key: const ValueKey('workspace-agent-settings'),
          insetPadding: const EdgeInsets.all(24),
          constraints: BoxConstraints.tightFor(
            width:
                1261 * math.min(1.0, MediaQuery.sizeOf(context).width / 1440),
            height:
                800 * math.min(1.0, MediaQuery.sizeOf(context).height / 980),
          ),
          backgroundColor: _surface,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 780;
              final content = _content(compact ? 20 : 40);
              final navigation = _navigation(compact, constraints.maxHeight);
              return compact
                  ? Column(
                      children: [
                        navigation,
                        Expanded(child: content),
                      ],
                    )
                  : Row(
                      children: [
                        navigation,
                        Expanded(child: content),
                      ],
                    );
            },
          ),
        ),
      );

  Widget _navigation(bool compact, double height) {
    final groups = {
      '基础': const [
        _Section.basic,
        _Section.prompt,
        _Section.model,
        _Section.multiTurn,
        _Section.questions,
      ],
      '知识检索': const [_Section.knowledge, _Section.web],
      '能力扩展': [
        _Section.attachments,
        if (mode == _smart) ...[_Section.tools, _Section.mcp, _Section.skills],
      ],
    };

    // Reserve the header, group labels and bottom inset before sizing rows.
    final rowHeight = compact
        ? 32.0
        : ((height - 49 - groups.length * 29 - 8) / _Section.values.length)
            .floorToDouble()
            .clamp(26.0, 36.0);
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 2),
          child: Text(
            text,
            style: _descriptionTextStyle.copyWith(
              color: _light ? _muted : const Color(0xFF999999),
            ),
          ),
        );
    Widget item(_Section target) {
      final selected = target == section;
      final color = _light
          ? (selected ? _accent : const Color(0xFF666666))
          : (selected ? Colors.white : const Color(0xFFC5C5C5));
      final button = TextButton.icon(
        key: ValueKey('workspace-agent-section-${target.name}'),
        onPressed: saving
            ? null
            : () {
                setState(() => section = target);
                if (target == _Section.knowledge &&
                    scope != 'none' &&
                    baseChoices == null) {
                  _loadBases();
                }
              },
        icon: FlowySvg(
          FlowySvgData('assets/flowy_icons/16x/${target.icon}.svg'),
          size: Size.square(compact ? 15 : 17),
          color: saving ? _muted : color,
        ),
        label: Text(target.label),
        style: TextButton.styleFrom(
          alignment: Alignment.centerLeft,
          padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 10),
          minimumSize: Size(0, rowHeight),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: color,
          disabledForegroundColor: _muted,
          backgroundColor: selected ? _menuSelection : null,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: Theme.of(context).textTheme.bodyLarge?.copyWith(
                fontSize: compact ? _controlTextStyle.fontSize : 14,
                height: compact ? _controlTextStyle.height : 20 / 14,
                fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
              ),
        ),
      );
      return Semantics(
        selected: selected,
        child: button,
      );
    }

    if (compact) {
      return ColoredBox(
        color: _sidebar,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 112),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final group in groups.values)
                  for (final target in group) item(target),
              ],
            ),
          ),
        ),
      );
    }
    return ColoredBox(
      key: const ValueKey('workspace-agent-settings-sidebar'),
      color: _sidebar,
      child: SizedBox(
        width: 206,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 8),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 14, 12),
              child: Text(
                '智能体设置',
                style: TextStyle(
                  fontSize: 16,
                  height: 22 / 16,
                  fontWeight: FontWeight.w500,
                  color: _light ? _ink : Colors.white,
                ),
              ),
            ),
            Divider(height: 1, color: _line),
            for (final group in groups.entries) ...[
              heading(group.key),
              for (final target in group.value)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: item(target),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _content(double inset) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: CustomScrollView(
              key: ValueKey(section),
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: inset),
                  sliver: SliverMainAxisGroup(
                    slivers: [
                      if (section == _Section.tools && scope != 'none')
                        SliverToBoxAdapter(child: _toolSummary()),
                      SliverToBoxAdapter(child: _sectionHeader()),
                      if (section == _Section.prompt)
                        ..._prompt()
                      else
                        SliverList.list(
                          children: switch (section) {
                            _Section.basic => _basic(),
                            _Section.model => _model(),
                            _Section.multiTurn => _multiTurn(),
                            _Section.questions => _questions(),
                            _Section.knowledge => _knowledge(),
                            _Section.web => _web(),
                            _Section.attachments => _attachments(),
                            _Section.tools => _tools(),
                            _Section.mcp => _mcp(),
                            _Section.skills => _skills(),
                            _Section.prompt => const [],
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: _footerDivider),
          if (error != null)
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 8, inset, 0),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  error!,
                  style: _controlTextStyle.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: inset, vertical: 20),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 20,
              runSpacing: 8,
              children: [
                if (widget.scopeLabel case final scopeLabel?)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    child: Text('生效范围 · $scopeLabel', style: _controlTextStyle),
                  ),
                OutlinedButton(
                  onPressed: saving ? null : () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _secondaryInk,
                    side: BorderSide(
                      color: _light
                          ? const Color(0xFFD0D0D0)
                          : const Color(0xFF979797),
                      width: _light ? 1 : 0.5,
                    ),
                    minimumSize: const Size(99, 38),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text('取消', style: _controlTextStyle),
                ),
                FilledButton(
                  onPressed: saving ||
                          invalidNumbers.isNotEmpty ||
                          name.text.trim().isEmpty ||
                          (scope == 'selected' &&
                              _saveKnowledgeScope &&
                              knowledgeBases.isEmpty)
                      ? null
                      : _save,
                  style: FilledButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(157, 38),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    saving
                        ? '正在保存…'
                        : agent == null
                            ? '创建智能体'
                            : '保存',
                    style: _controlTextStyle,
                  ),
                ),
              ],
            ),
          ),
        ],
      );

  Widget _sectionHeader() => Padding(
        padding: const EdgeInsets.only(top: 30, bottom: 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              switch (section) {
                _Section.questions => '对话问题推荐',
                _Section.tools => '允许的工具',
                _ => section.label,
              },
              style: TextStyle(
                fontSize: 18,
                height: 25 / 18,
                fontWeight: FontWeight.w600,
                color: _ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              switch (section) {
                _Section.basic => '配置智能体的名称、描述与运行模式',
                _Section.prompt => '配置系统提示词，定义智能体的行为和角色',
                _Section.model => '配置对话模型、ReRank 等辅助模型及生成参数',
                _Section.multiTurn => mode == _smart
                    ? '智能推理始终保留历史对话，超出模型上下文窗口时会压缩较早的内容。'
                    : '配置对话历史保留与问题改写',
                _Section.questions => '配置开场问题与回答后的上下文追问',
                _Section.knowledge => '配置智能体可访问的知识库范围与 FAQ 策略',
                _Section.web => '配置智能体的联网搜索能力',
                _Section.attachments => '配置对话中图片、语音及其他附件的上传和解析',
                _Section.tools => '选择 Agent 可以使用的工具',
                _Section.mcp => '选择智能体可以调用的 MCP 服务',
                _Section.skills => '选择智能体可以使用的技能',
              },
              style: _controlTextStyle.copyWith(color: _descriptionColor),
            ),
          ],
        ),
      );

  static const _fileLabels = {
    'pdf': 'PDF',
    'docx': 'Word',
    'txt': '文本',
    'md': 'Markdown',
    'csv': 'CSV',
    'xlsx': 'Excel',
    'jpg': '图片',
  };

  List<Widget> _knowledge() => [
        _row(
          '关联知识库',
          '选择智能体可访问的知识库范围',
          _segmented(
            scope,
            const [
              ('all', '全部知识库'),
              ('selected', '指定知识库'),
              ('none', '不使用知识库'),
            ],
            _selectKnowledgeScope,
            prominentSelection: true,
          ),
          height: 122,
          controlWidth: 408,
        ),
        if (scope == 'selected')
          _row(
            '选择知识库',
            '可多选当前工作空间中有权访问的知识库。',
            _picker(
              label: '选择知识库',
              knowledge: true,
              anchorKey: _basePicker,
              focusNode: _basePickerFocus,
              value: Text(
                knowledgeBases.isEmpty
                    ? '选择知识库'
                    : '已选择 ${knowledgeBases.length} 个知识库',
              ),
              onOpen: () {
                if (baseChoices == null) _loadBases();
              },
              options: [_baseOptions()],
            ),
            height: 115,
            controlWidth: 423,
          ),
        if (scope != 'none') ...[
          _row(
            '支持的文件类型',
            '限制可选择的文件类型，留空表示支持所有类型',
            _picker(
              label: '支持的文件类型',
              value: fileTypes.isEmpty ? const Text('所有文件类型') : _fileChips(),
              startPadding: fileTypes.isEmpty ? 12 : 6,
              options: [
                for (final type in {..._fileLabels.keys, ...fileTypes})
                  _option(
                    _fileLabels[type] ?? type,
                    fileTypes.contains(type),
                    () => _toggleChoice(fileTypes, type),
                  ),
              ],
            ),
            height: 115,
            controlWidth: 423,
          ),
          _row(
            '仅在 @ 提及时检索',
            '关闭时自动检索已配置的知识库，开启后仅在用户 @ 提及时检索',
            _toggle(
              '仅在 @ 提及时检索',
              mentionOnly,
              (value) => setState(() => mentionOnly = value),
            ),
            height: 115,
          ),
          FutureBuilder(
            future: baseChoices,
            builder: (context, snapshot) {
              final bases = snapshot.data ?? const [];
              final hasFaq = bases.any(
                (base) =>
                    base['faq_enabled'] == true &&
                    (scope == 'all' || knowledgeBases.contains(base['id'])),
              );
              if (!hasFaq) return const SizedBox.shrink();
              return Column(children: _faqSettings());
            },
          ),
        ],
      ];

  List<Widget> _faqSettings() => [
        _switchSetting('FAQ 优先', '', 'faq_priority_enabled', fallback: true),
        if (_value('faq_priority_enabled', true)) ...[
          _sliderSetting(
            'FAQ 直接回答阈值',
            '相似度达到阈值时直接使用 FAQ 答案。',
            'faq_direct_answer_threshold',
            0.9,
            0.7,
            1,
            step: 0.05,
          ),
          _sliderSetting(
            'FAQ 分数加权',
            '',
            'faq_score_boost',
            1.2,
            1,
            2,
            step: 0.1,
          ),
        ],
      ];

  void _selectKnowledgeScope(String value) {
    setState(() => scope = value);
    if (value != 'none' && baseChoices == null) _loadBases();
    if (value != 'selected') return;

    // The scope change inserts the menu anchor into the next layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _basePicker.currentContext;
      if (anchor == null || saving || scope != 'selected') return;
      Scrollable.ensureVisible(
        anchor,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
      final controller = MenuController.maybeOf(anchor);
      if (controller != null && !controller.isOpen) controller.open();
    });
  }

  void _loadBases() {
    final request = widget.loadKnowledgeBases();
    setState(() {
      baseChoices = request;
    });
  }

  void _toggleChoice(Set<String> choices, String value) => setState(() {
        if (!choices.remove(value)) choices.add(value);
      });

  static const _menuOffset = Offset(0, 6);

  TextStyle? get _menuTextStyle => Theme.of(context)
      .textTheme
      .bodyLarge
      ?.merge(_controlTextStyle)
      .copyWith(color: _ink);

  MenuStyle _menuStyle(double width, {bool knowledge = false}) => MenuStyle(
        alignment: AlignmentDirectional.bottomStart,
        visualDensity: VisualDensity.standard,
        minimumSize: WidgetStatePropertyAll(Size(width, 0)),
        maximumSize: WidgetStatePropertyAll(
          Size(
            width,
            math.min(
              knowledge ? 360 : 320,
              MediaQuery.sizeOf(context).height * .4,
            ),
          ),
        ),
        backgroundColor: WidgetStatePropertyAll(_field),
        elevation: const WidgetStatePropertyAll(2),
        shadowColor: WidgetStatePropertyAll(Colors.black.withValues(alpha: .12)),
        side: WidgetStatePropertyAll(BorderSide(
          color: knowledge && !_light ? const Color(0xFF484848) : _line,
          width: knowledge ? 1 : .5,
        )),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        padding: WidgetStatePropertyAll(EdgeInsets.all(knowledge ? 10 : 8)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );

  ButtonStyle _optionStyle(bool selected) => MenuItemButton.styleFrom(
        textStyle: _menuTextStyle,
        foregroundColor: _ink,
        backgroundColor: selected ? _menuSelection : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ).copyWith(overlayColor: WidgetStatePropertyAll(_menuSelection));

  Widget _picker({
    required String label,
    required Widget value,
    required List<Widget> options,
    double startPadding = 12,
    bool knowledge = false,
    Key? anchorKey,
    FocusNode? focusNode,
    VoidCallback? onOpen,
  }) =>
      LayoutBuilder(
        builder: (context, constraints) {
          final width = knowledge
              ? math.min(500.0, MediaQuery.sizeOf(context).width - 48)
              : constraints.maxWidth;
          return MenuAnchor(
            childFocusNode: focusNode,
            onOpen: onOpen,
            alignmentOffset: knowledge
                ? Offset(constraints.maxWidth - width, 10)
                : _menuOffset,
            style: _menuStyle(width, knowledge: knowledge),
            crossAxisUnconstrained: false,
            menuChildren: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: options,
              ),
            ],
            builder: (context, controller, _) => Actions(
              actions: {
                if (controller.isOpen)
                  DismissIntent: DismissMenuAction(controller: controller),
              },
              child: Semantics(
                key: anchorKey,
                label: label,
                expanded: controller.isOpen,
                child: TextButton(
                  key: ValueKey('workspace-agent-picker-$label'),
                  focusNode: focusNode,
                  onPressed: saving
                      ? null
                      : () => controller.isOpen
                          ? controller.close()
                          : controller.open(),
                  style: TextButton.styleFrom(
                    textStyle: _menuTextStyle,
                    foregroundColor: _ink,
                    backgroundColor: _field,
                    side: BorderSide(color: _fieldOutline, width: .5),
                    fixedSize: const Size.fromHeight(48),
                    padding: EdgeInsetsDirectional.only(
                      start: startPadding,
                      end: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ).dropdownTrigger(controller.isOpen),
                  child: Row(
                    children: [
                      Expanded(child: value),
                      DropdownArrow(
                        open: controller.isOpen,
                        child: Icon(
                          Icons.keyboard_arrow_down,
                          size: 20,
                          color: _muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );

  Widget _fileChips() => LayoutBuilder(
        builder: (context, constraints) {
          final limit = constraints.maxWidth >= 300 ? 3 : 1;
          final fill =
              _light ? _surface : AppFlowyPrimitiveTokens.neutralBlack31;
          final shape = RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: _light ? _fieldOutline : const Color(0xFF404040),
            ),
          );
          final style = TextStyle(color: _ink, fontSize: 15, height: 20 / 15);
          return Row(
            children: [
              for (final type in fileTypes.take(limit))
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InputChip(
                      label: Text(
                        _fileLabels[type] ?? type,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onDeleted:
                          saving ? null : () => _toggleChoice(fileTypes, type),
                      backgroundColor: fill,
                      shape: shape,
                      side: shape.side,
                      padding:
                          const EdgeInsetsDirectional.only(start: 6, end: 2),
                      labelPadding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1,
                      ),
                      labelStyle: style,
                      deleteIcon: const Icon(Icons.close, size: 16),
                      deleteIconColor: _descriptionColor,
                      deleteIconBoxConstraints:
                          const BoxConstraints.tightFor(width: 28, height: 34),
                      deleteButtonTooltipMessage:
                          '移除 ${_fileLabels[type] ?? type}',
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.standard,
                    ),
                  ),
                ),
              if (fileTypes.length > limit)
                DecoratedBox(
                  decoration: ShapeDecoration(color: fill, shape: shape),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Text('+${fileTypes.length - limit}', style: style),
                  ),
                ),
            ],
          );
        },
      );

  Widget _baseOptions() => FutureBuilder(
        future: baseChoices,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return TextButton(
              onPressed: _loadBases,
              child: const Text('加载知识库失败，点击重试'),
            );
          }
          if (!snapshot.hasData) {
            return const Padding(
              padding: EdgeInsets.all(12),
              child: Text('正在加载知识库…'),
            );
          }
          final items = snapshot.requireData;
          if (items.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(12),
              child: Text('当前工作空间暂无可用知识库'),
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (group, title) in const [
                ('private', '私有知识库'),
                ('shared', '协作知识库'),
              ])
                if (items.any((base) => base['visibility'] == group)) ...[
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      8,
                      group == 'shared' &&
                              items.any((base) => base['visibility'] == 'private')
                          ? 20
                          : 6,
                      8,
                      10,
                    ),
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 14,
                        height: 18 / 14,
                        color: _light ? _muted : const Color(0xFFC5C5C5),
                      ),
                    ),
                  ),
                  for (final base
                      in items.where((base) => base['visibility'] == group))
                    _option(
                      base['name'] as String,
                      knowledgeBases.contains(base['id']),
                      () => _toggleChoice(knowledgeBases, base['id'] as String),
                      base: base,
                    ),
                ],
            ],
          );
        },
      );

  Widget _option(
    String name,
    bool selected,
    VoidCallback onPressed, {
    Map<String, dynamic>? base,
  }) =>
      Semantics(
        checked: selected,
        child: MenuItemButton(
          closeOnActivate: false,
          onPressed: onPressed,
          style: base == null
              ? _optionStyle(selected)
              : _optionStyle(selected).copyWith(
                  minimumSize: const WidgetStatePropertyAll(Size(0, 42)),
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 9),
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
          leadingIcon: SizedBox.square(
            dimension: 16,
            child: !selected
                ? null
                : base == null
                    ? Icon(Icons.check_circle, color: _ink, size: 16)
                    : const DecoratedBox(
                        decoration: BoxDecoration(
                          color: _accent,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.check, color: Colors.white, size: 13),
                      ),
          ),
          child: Row(
            children: [
              if (base != null) ...[
                FlowySvg(
                  KnowledgeBaseIcon.defaultIcon,
                  size: const Size.square(18),
                  color: _ink,
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  name,
                  style: base == null ? null : const TextStyle(fontSize: 16),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (base?['rag_enabled'] == true)
                _baseBadge(
                  'RAG',
                  _light ? const Color(0xFF007D8B) : const Color(0xFF00E5FF),
                ),
              if (base?['wiki_enabled'] == true)
                _baseBadge(
                  'Wiki',
                  _light ? const Color(0xFF168332) : const Color(0xFF00C031),
                ),
              if (base?['knowledge_count'] case final int count)
                _baseBadge('$count', _ink),
            ],
          ),
        ),
      );

  Widget _baseBadge(String value, Color color) => Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        decoration: BoxDecoration(
          color: _light ? const Color(0x10000000) : const Color(0x22FFFFFF),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          value,
          style: TextStyle(fontSize: 12, height: 17 / 12, color: color),
        ),
      );

  List<Widget> _basic() => [
        _row(
          '运行模式',
          mode == _smart ? '多步思考，深度分析复杂问题' : '基于知识库检索，快速回答问题',
          _segmented(
            mode,
            const [(_quick, '快速问答'), (_smart, '智能推理')],
            (value) => setState(() {
              mode = value;
              // Hidden fields keep their last valid value in changes.
              if (mode == _quick) {
                invalidNumbers.removeAll(['迭代次数', 'LLM 调用超时', '授权等待超时（秒）']);
              } else {
                invalidNumbers.remove('历史保留轮数');
              }
            }),
            prominentSelection: true,
            outlinedSelection: !_light,
          ),
          height: 122,
          controlWidth: 230,
          requiredField: true,
        ),
        if (mode == _smart)
          _row(
            '智能体类型',
            '选择预设将自动填充系统提示词、工具列表和推荐的知识库范围。\n${_presetDescription(type)}',
            _dropdown(
              '智能体类型',
              type,
              {
                if (!presets.containsKey(type)) type: _presetLabel(type),
                for (final id in presets.keys) id: _presetLabel(id),
              },
              _selectPreset,
            ),
            height: 135,
            controlWidth: 423,
          ),
        _row(
          '名称',
          '为智能体设置一个易于识别的名称',
          Row(
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF4FACFE), Color(0xFF00F2FE)],
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: name.text.trim().isEmpty
                      ? const Icon(
                          Icons.smart_toy_outlined,
                          color: Colors.white,
                          size: 24,
                        )
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            name.text.trim().characters.first,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: _fieldInput('名称', name, 100, minHeight: 48)),
            ],
          ),
          height: 115,
          controlWidth: 480,
          requiredField: true,
        ),
        _row(
          '描述',
          '简要描述智能体的用途和特点',
          _fieldInput('描述', description, 1000, minHeight: 72, lines: 2),
          height: 134,
          controlWidth: 423,
        ),
        _row(
          '长期记忆',
          '允许该智能体在 WeKnora 中读取并补充你的长期记忆。关闭后，与它在 WeKnora 中的对话将停止读写记忆。空间或个人设置关闭时，此开关不会生效。',
          _memorySwitch(),
          height: 153,
          divider: false,
        ),
      ];

  Widget _memorySwitch() {
    final control = _toggle(
      '长期记忆',
      memory,
      (value) => setState(() => memory = value),
    );
    if (_light) return control;
    return Theme(
      data: ThemeData.from(colorScheme: Theme.of(context).colorScheme),
      child: Transform.translate(
        // The Material 3 track has 4 px of horizontal space on each side.
        offset: const Offset(4, 0),
        child: Transform.scale(scaleY: 30 / 32, child: control),
      ),
    );
  }

  Widget _row(
    String title,
    String subtitle,
    Widget control, {
    required double height,
    double? controlWidth,
    String? titleSuffix,
    bool requiredField = false,
    bool divider = true,
  }) =>
      LayoutBuilder(
        builder: (context, constraints) {
          final basic = section == _Section.basic;
          final stacked = constraints.maxWidth < (basic ? 760 : 680);
          final label = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  text: title,
                  children: [
                    if (requiredField)
                      const TextSpan(
                        text: ' *',
                        style: TextStyle(color: _accent),
                      ),
                    if (titleSuffix != null)
                      TextSpan(
                        text: '  $titleSuffix',
                        style: const TextStyle(fontSize: 11, height: 15 / 11),
                      ),
                  ],
                ),
                style: (titleSuffix == null
                        ? _fieldTitleTextStyle
                        : _controlTextStyle)
                    .copyWith(
                  color: basic ? _headingInk : _ink,
                  fontWeight:
                      basic && !_light ? FontWeight.w500 : FontWeight.w600,
                ),
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  subtitle.trimRight(),
                  style: _descriptionTextStyle.copyWith(
                      color: basic ? _captionInk : _muted),
                ),
              ],
            ],
          );
          final input = SizedBox(width: controlWidth, child: control);
          return Column(
            children: [
              Container(
                constraints: BoxConstraints(
                  minHeight: stacked ? 0 : height - (divider ? 1 : 0),
                ),
                padding: EdgeInsets.symmetric(vertical: stacked ? 14 : 10),
                alignment: Alignment.centerLeft,
                child: stacked
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [label, const SizedBox(height: 10), input],
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 440),
                                child: label,
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          input,
                        ],
                      ),
              ),
              if (divider)
                Divider(
                  height: 1,
                  thickness: 1,
                  color: basic ? _divider : _line,
                ),
            ],
          );
        },
      );

  Widget _segmented(
    String selected,
    List<(String, String)> choices,
    ValueChanged<String> onChanged, {
    bool prominentSelection = false,
    bool outlinedSelection = false,
  }) =>
      Container(
        height: 46,
        padding: EdgeInsets.all(outlinedSelection ? 2 : 3),
        decoration: BoxDecoration(
          color: _light ? const Color(0xFFF4F3F3) : _field,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          crossAxisAlignment: prominentSelection && !outlinedSelection
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.center,
          children: [
            for (final (value, label) in choices)
              Expanded(
                child: Semantics(
                  selected: selected == value,
                  child: TextButton(
                    onPressed: saving ? null : () => onChanged(value),
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: outlinedSelection ? const Size(0, 42) : null,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      backgroundColor: selected == value
                          ? (_light ? _surface : _selectedFill)
                          : null,
                      foregroundColor: selected == value
                          ? (_light
                              ? _accent
                              : (outlinedSelection ? _headingInk : _ink))
                          : outlinedSelection
                              ? const Color(0xFF808080)
                              : _muted,
                      side: outlinedSelection && selected == value
                          ? const BorderSide(
                              color: Color(0x1AE9E9E9),
                              width: 0.5,
                            )
                          : null,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      textStyle: Theme.of(context).textTheme.bodyLarge?.merge(
                            _controlTextStyle.copyWith(
                              fontWeight: prominentSelection &&
                                      !outlinedSelection &&
                                      selected == value
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                    ),
                    child: Text(label, textAlign: TextAlign.center),
                  ),
                ),
              ),
          ],
        ),
      );

  OutlineInputBorder _fieldBorder(Color color) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: 0.5),
      );

  Color get _fieldOutline => _light
      ? const Color(0xFFE9E9E9)
      : section == _Section.basic
          ? const Color(0x4DFFFFFF)
          : _line;

  Widget _fieldInput(
    String label,
    TextEditingController controller,
    int maxLength, {
    required double minHeight,
    int lines = 1,
  }) =>
      Semantics(
        label: label,
        child: TextFormField(
          key: ValueKey('workspace-agent-$label'),
          controller: controller,
          enabled: !saving,
          maxLength: maxLength,
          maxLines: lines,
          minLines: lines,
          onChanged: controller == name ? (_) => setState(() {}) : null,
          style: TextStyle(
            color: _headingInk,
            fontSize: 16,
            height: lines == 1 ? 22 / 16 : 24 / 16,
          ),
          decoration: InputDecoration(
            constraints: BoxConstraints(minHeight: minHeight),
            hintText: label,
            counterText: '',
            filled: true,
            fillColor: _field,
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            border: _fieldBorder(_fieldOutline),
            enabledBorder: _fieldBorder(_fieldOutline),
            focusedBorder: _fieldBorder(_accent),
          ),
        ),
      );

  Widget _dropdown(
    String label,
    String? value,
    Map<String, String> choices,
    ValueChanged<String> onChanged, {
    String? hint,
  }) {
    final normal = _optionStyle(false);
    final selected = _optionStyle(true);
    return Semantics(
      key: ValueKey('workspace-agent-$label'),
      label: label,
      child: LayoutBuilder(
        builder: (context, constraints) => DropdownMenu<String>(
          key: ValueKey(value),
          enabled: !saving,
          requestFocusOnTap: false,
          enableSearch: false,
          initialSelection: value,
          hintText: hint,
          expandedInsets: EdgeInsets.zero,
          textStyle: _menuTextStyle,
          trailingIcon: Icon(Icons.keyboard_arrow_down, size: 20, color: _muted),
          selectedTrailingIcon:
              Icon(Icons.keyboard_arrow_up, size: 20, color: _muted),
          inputDecorationTheme: InputDecorationThemeData(
            constraints: const BoxConstraints.tightFor(height: 48),
            filled: true,
            fillColor: _field,
            contentPadding: const EdgeInsets.only(left: 20),
            enabledBorder: _fieldBorder(_fieldOutline),
            focusedBorder: _fieldBorder(_accent),
          ),
          alignmentOffset: _menuOffset,
          menuStyle: _menuStyle(constraints.maxWidth),
          dropdownMenuEntries: [
            for (final entry in choices.entries)
              DropdownMenuEntry(
                value: entry.key,
                label: entry.value,
                style: entry.key == value ? selected : normal,
              ),
          ],
          onSelected: (value) {
            if (value != null) onChanged(value);
          },
        ),
      ),
    );
  }

  Widget _toggle(String label, bool value, ValueChanged<bool>? onChanged) =>
      Semantics(
        label: label,
        child: Switch(
          key: ValueKey('workspace-agent-$label'),
          value: value,
          onChanged: saving ? null : onChanged,
          activeThumbColor: Colors.white,
          activeTrackColor: _accent,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );
}
