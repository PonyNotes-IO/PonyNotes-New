import 'dart:convert';
import 'dart:math' as math;

import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/settings/dropdown_overlay.dart';
import 'package:appflowy/shared/settings/rounded_dropdown.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import 'knowledge_base_data_sources.dart';
import 'knowledge_base_activity.dart';
import 'knowledge_base_model_panel.dart';
import 'knowledge_base_service.dart';
import 'knowledge_base_style.dart';

part 'knowledge_base_chunk_settings.dart';

const _compactDropdownPadding = EdgeInsets.symmetric(
  horizontal: 12,
  vertical: 8,
);

enum _Panel {
  basic('基础', 'General', '基本信息', 'Basic information'),
  models(
    '基础',
    'General',
    '模型配置',
    'Model configuration',
  ),
  faq('基础', 'General', 'FAQ 设置', 'FAQ settings'),
  vector('基础', 'General', '向量存储', 'Vector storage'),
  parser(
    '索引与解析',
    'Indexing & parsing',
    '解析引擎',
    'Parser engines',
  ),
  chunk(
    '索引与解析',
    'Indexing & parsing',
    '分块设置',
    'Chunk settings',
  ),
  image(
    '索引与解析',
    'Indexing & parsing',
    '图像处理',
    'Image processing',
  ),
  audio(
    '索引与解析',
    'Indexing & parsing',
    '音频处理',
    'Audio processing',
  ),
  graph(
    '索引与解析',
    'Indexing & parsing',
    '关系图谱',
    'Relationship graph',
  ),
  advanced(
    '索引与解析',
    'Indexing & parsing',
    '高级设置',
    'Advanced settings',
  ),
  storage(
    '存储与数据',
    'Storage & data',
    '存储引擎',
    'Storage engine',
  ),
  sources(
    '存储与数据',
    'Storage & data',
    '数据源同步',
    'Data source sync',
  ),
  activity(
    '管理与审计',
    'Management & audit',
    '活动记录',
    'Activity log',
  );

  const _Panel(this.group, this.groupEn, this.zh, this.en);
  final String group, groupEn, zh, en;

  Widget icon(BuildContext context) => this == faq
      ? const Icon(Icons.help_outline, size: 17)
      : FlowySvg(
          FlowySvgData('assets/flowy_icons/16x/kb_$name.svg'),
          size: const Size.square(17),
          color: IconTheme.of(context).color,
        );
}

class _ParserEnginePicker extends StatefulWidget {
  const _ParserEnginePicker({
    super.key,
    required this.selected,
    required this.labels,
    required this.onSelected,
  });

  final String selected;
  final Map<String, String> labels;
  final ValueChanged<String> onSelected;

  @override
  State<_ParserEnginePicker> createState() => _ParserEnginePickerState();
}

class _ParserEnginePickerState extends State<_ParserEnginePicker> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final textStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
        );
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(4));
    return LayoutBuilder(
      builder: (context, box) => MenuAnchor(
        childFocusNode: _focus,
        alignmentOffset: const Offset(0, 8),
        crossAxisUnconstrained: false,
        style: MenuStyle(
          alignment: AlignmentDirectional.bottomStart,
          fixedSize: WidgetStatePropertyAll(Size.fromWidth(box.maxWidth)),
          backgroundColor: WidgetStatePropertyAll(style.surface),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shadowColor: const WidgetStatePropertyAll(Colors.black38),
          elevation: const WidgetStatePropertyAll(6),
          padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
        menuChildren: [
          for (final entry in widget.labels.entries)
            MenuItemButton(
              onPressed: () => widget.onSelected(entry.key),
              style: MenuItemButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.standard,
                foregroundColor: style.primary,
                backgroundColor:
                    entry.key == widget.selected ? style.fill : null,
                textStyle: textStyle,
                shape: shape,
              ).copyWith(overlayColor: dropdownOverlay),
              trailingIcon: entry.key == widget.selected
                  ? Icon(Icons.check, color: style.primary, size: 18)
                  : null,
              child: Text(entry.value,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
        builder: (context, controller, _) {
          final open = controller.isOpen;
          return OutlinedButton(
            focusNode: _focus,
            onPressed: widget.labels.length == 1
                ? null
                : () => open ? controller.close() : controller.open(),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(
                KnowledgeBaseStyle.settingsDropdownHeight,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              foregroundColor: style.primary,
              disabledForegroundColor: style.muted,
              backgroundColor: style.fill,
              disabledBackgroundColor: style.fill,
              textStyle: textStyle,
              side: const BorderSide(color: Colors.transparent),
              shape: shape,
            ).dropdownTrigger(open),
            child: Row(children: [
              Expanded(
                  child: Text(widget.labels[widget.selected]!,
                      maxLines: 1, overflow: TextOverflow.ellipsis)),
              DropdownArrow(
                open: open,
                child: Icon(Icons.expand_more, size: 18, color: style.muted),
              ),
            ]),
          );
        },
      ),
    );
  }
}

class KnowledgeBaseSettings extends StatefulWidget {
  const KnowledgeBaseSettings({
    super.key,
    required this.base,
    required this.service,
    required this.onVisibility,
  }) : createCategory = null;

  const KnowledgeBaseSettings.create({
    super.key,
    required this.base,
    required this.service,
    required KnowledgeBaseCategory category,
  }) : createCategory = category, onVisibility = null;
  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final Future<bool> Function()? onVisibility;
  final KnowledgeBaseCategory? createCategory;
  @override
  State<KnowledgeBaseSettings> createState() => _KnowledgeBaseSettingsState();
}

class _KnowledgeBaseSettingsState extends State<KnowledgeBaseSettings> {
  Color? get _dropdownPressedColor =>
      Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF383838)
          : null;

  _Panel _panel = _Panel.basic;
  Map<String, dynamic>? _original;
  final _changes = <String, dynamic>{};
  final _invalid = <String, String>{};
  final _controllers = <String, TextEditingController>{};
  final _catalogs = <String, Future<List<Map<String, dynamic>>>>{};
  bool _loading = true, _saving = false, _locked = true, _changed = false;
  Object? _error;
  KnowledgeBase? _created;
  String? _requestBody, _requestId;
  bool get _creating => widget.createCategory != null;
  bool get _faq =>
      value('type', _creating ? 'document' : widget.base.type) == 'faq';
  bool get _editingFaq => !_creating && _faq;
  bool get _rag => value('indexing_strategy.vector_enabled', true) == true;
  bool get _wiki => value('indexing_strategy.wiki_enabled') == true;
  String get _title => switch (widget.createCategory) {
    KnowledgeBaseCategory.private => t('创建私有知识库', 'Create private knowledge base'),
    KnowledgeBaseCategory.shared => t('创建共享知识库', 'Create shared knowledge base'),
    _ => t('知识库设置', 'Knowledge base settings'),
  };

  @override
  void initState() {
    super.initState();
    if (_creating) {
      _original = const {};
      _loading = _locked = false;
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<Map<String, dynamic>> _request(
    String action, [
    Map<String, dynamic> body = const {},
  ]) =>
      widget.service.post(action, {
        if (!_creating) ...widget.base.target
        else ...{'workspace_id': widget.base.workspaceId, 'creating': true},
        ...body,
      });
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await _request('base_settings');
      if (!mounted) return;
      setState(() {
        _original = Map<String, dynamic>.from(response['values'] as Map);
        _locked = response['locked'] != false;
        if (!_panels.contains(_panel)) _panel = _Panel.basic;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (_creating) {
        final base = await _create();
        if (mounted) Navigator.pop(context, base);
        return;
      }
      await _request('save_base_settings', {
        'changes': _changes,
        'original': {for (final path in _changes.keys) path: _original![path]},
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<KnowledgeBase> _create() async {
    final payload = {
      'workspace_id': widget.base.workspaceId,
      'visibility': widget.createCategory!.name,
      'type': _faq ? 'faq' : 'document',
      'name': (value('name', '') as String).trim(),
      'description': (value('description', '') as String).trim(),
      if (_faq)
        'faq_config': {
          'index_mode': value('faq_config.index_mode', 'question_only'),
          'question_index_mode': value('faq_config.question_index_mode', 'separate'),
        }
      else
        'indexing_strategy': {
          'vector_enabled': _rag,
          'keyword_enabled': _rag,
          'wiki_enabled': _wiki,
        },
    };
    final encoded = jsonEncode(payload);
    if (_requestBody != encoded) {
      _requestBody = encoded;
      _requestId = const Uuid().v4();
    }
    if (_created == null) {
      final result = await widget.service.post('create_configured', {
        ...payload,
        'request_id': _requestId,
      });
      _created = KnowledgeBase.fromJson(result['base'] as Map<String, dynamic>);
    }
    final base = _created!;
    final extras = Map<String, dynamic>.of(_changes)
      ..removeWhere((path, _) =>
          const {'name', 'description', 'type',
            'indexing_strategy.vector_enabled', 'indexing_strategy.keyword_enabled',
            'indexing_strategy.wiki_enabled',
          }.contains(path) || path.startsWith('faq_config.'));
    if (!_wiki) {
      extras.removeWhere((path, _) => path.startsWith('wiki_config.'));
    }
    if (extras.isNotEmpty) {
      final result = await widget.service.post('base_settings', base.target);
      final values = result['values'] as Map;
      extras.removeWhere((k, v) => jsonEncode(values[k]) == jsonEncode(v));
      if (extras.isNotEmpty) {
        await widget.service.post('save_base_settings', {
          ...base.target,
          'changes': extras,
          'original': {for (final path in extras.keys) path: values[path]},
        });
      }
    }
    return base;
  }

  void _close() => Navigator.pop(context, _creating ? _created : _changed);

  String t(String zh, String en) => kbText(context, zh, en);
  dynamic value(String path, [dynamic fallback]) =>
      _changes[path] ?? _original?[path] ?? fallback;
  bool get _hasIndexing =>
      value('indexing_strategy.vector_enabled', true) == true ||
      value('indexing_strategy.keyword_enabled', true) == true ||
      value('indexing_strategy.wiki_enabled') == true ||
      value('indexing_strategy.graph_enabled') == true;

  bool get _canSave =>
      !_saving &&
      (_creating
          ? (value('name', '') as String).trim().isNotEmpty && (_faq || _rag || _wiki)
          : _changes.isNotEmpty) &&
      _invalid.isEmpty &&
      (!_changes.keys.any((path) =>
              path.startsWith('vlm_config.') ||
              path.startsWith('image_processing_config.')) ||
          value('vlm_config.enabled') != true ||
          (value('vlm_config.model_id', '') != '' && _imageActionsValid)) &&
      (!_changes.keys.any((k) => k.startsWith('indexing_strategy.')) ||
          _hasIndexing) &&
      !(value('asr_config.enabled') == true &&
          value('asr_config.model_id', '') == '' &&
          _changes.containsKey('asr_config.enabled'));
  void _set(String path, dynamic next) => setState(() {
        _invalid.remove(path);
        if (jsonEncode(next) == jsonEncode(_original?[path])) {
          _changes.remove(path);
        } else {
          _changes[path] = next;
        }
      });
  void _select(_Panel panel) {
    setState(() => _panel = panel);
  }

  Widget _label(String s, {bool requiredField = false}) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text.rich(
          TextSpan(
            text: s,
            children: [
              if (requiredField)
                TextSpan(
                  text: ' *',
                  style: TextStyle(color: KnowledgeBaseStyle.of(context).accent),
                ),
            ],
          ),
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      );
  Widget _hint(String s) =>
      Text(s, style: KnowledgeBaseStyle.of(context).caption);
  Widget _fieldLabel(String label, String help) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          _hint(help),
        ],
      );
  InputDecoration get _decoration => InputDecoration(
        isDense: true,
        filled: true,
        fillColor: KnowledgeBaseStyle.of(context).controlFill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
      );

  InputDecoration get _compactDropdownDecoration =>
      _decoration.copyWith(contentPadding: _compactDropdownPadding);

  Widget _input(
    String path,
    String label, {
    int lines = 1,
    int? limit,
    int? min,
    int? max,
    bool json = false,
    String? help,
    String? hint,
    dynamic fallback,
    bool requiredField = false,
    bool showCounter = true,
  }) {
    final current = value(path, fallback);
    final controller = _controllers.putIfAbsent(
      path,
      () => TextEditingController(
        text: json
            ? const JsonEncoder.withIndent('  ').convert(current)
            : current?.toString() ?? '',
      ),
    );
    final field = TextField(
      key: ValueKey(_creating && (path == 'name' || path == 'description')
          ? 'knowledge-base-create-$path' : path),
      readOnly: _creating && _created != null && (path == 'name' || path == 'description'),
      controller: controller,
      minLines: lines,
      maxLines: lines,
      maxLength: limit,
      buildCounter: showCounter
          ? null
          : (_, {required currentLength, required isFocused, maxLength}) => null,
      textAlign:
          help != null && min != null ? TextAlign.center : TextAlign.start,
      decoration: _decoration.copyWith(
        errorText: _invalid[path],
        hintText: hint,
        hintStyle: _editingFaq
            ? TextStyle(color: KnowledgeBaseStyle.of(context).muted)
            : null,
        contentPadding: _editingFaq
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
            : null,
      ),
      keyboardType: min != null ? TextInputType.number : null,
      onChanged: (s) {
        dynamic parsed = s;
        try {
          if (json) {
            parsed = jsonDecode(s);
            if (fallback is List && parsed is! List ||
                fallback is Map && parsed is! Map) {
              throw const FormatException();
            }
          } else if (min != null) {
            parsed = int.tryParse(s);
            if (parsed == null ||
                parsed < min ||
                (max != null && parsed > max)) {
              throw const FormatException();
            }
          } else if (path == 'name' && s.trim().isEmpty) {
            throw const FormatException();
          }
          _set(path, parsed);
        } on FormatException {
          setState(
            () => _invalid[path] = json
                ? t('请输入有效的 JSON', 'Enter valid JSON')
                : min != null
                    ? t(
                        '请输入 $min–$max 的整数',
                        'Enter an integer from $min to $max',
                      )
                    : t('名称不能为空', 'Enter a name'),
          );
        }
      },
    );
    if (help != null && min != null) {
      return Row(
        children: [
          Expanded(child: _fieldLabel(label, help)),
          const SizedBox(width: 12),
          SizedBox(width: 112, child: field),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (help == null)
          _label(label, requiredField: requiredField)
        else ...[
          _fieldLabel(label, help),
          const SizedBox(height: 12),
        ],
        field,
      ],
    );
  }

  Widget _switch(
    String path,
    String label, {
    bool fallback = false,
    bool disabled = false,
    ValueChanged<bool>? extra,
  }) =>
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(label),
        value: value(path, fallback) == true,
        onChanged: disabled
            ? null
            : (v) {
                _set(path, v!);
                extra?.call(v);
              },
      );

  Widget _selectField(
    String path,
    String label,
    Map<String, String> options, {
    String fallback = '',
    bool disabled = false,
    ValueChanged<String>? extra,
    String? help,
    bool inline = false,
    String? placeholder,
    bool roundedMenu = false,
    bool compact = false,
  }) {
    final menuStyle = roundedMenu ? KnowledgeBaseStyle.of(context) : null;
    final selected = value(path, fallback) as String;
    final items = {
      ...options,
      if (!options.containsKey(selected) && (selected.isNotEmpty || placeholder == null))
        selected: selected.isEmpty ? t('默认', 'Default') : selected,
    };
    final dropdown = roundedDropdownFormField<String>(
      context: context,
      pressedColor: _dropdownPressedColor,
      key: ValueKey('$path/$selected'),
      isExpanded: true,
      initialValue: placeholder != null && selected.isEmpty ? null : selected,
      hint: placeholder == null ? null : Text(placeholder),
      decoration: compact ? _compactDropdownDecoration : _decoration,
      borderRadius: menuStyle?.menuBorderRadius,
      dropdownColor: menuStyle?.isDark == true
          ? menuStyle?.surface
          : menuStyle?.menuBackground,
      items: [
        for (final e in items.entries)
          DropdownMenuItem(
            value: e.key,
            child: Text(e.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: disabled
          ? null
          : (s) {
              if (s != null) {
                _set(path, s);
                extra?.call(s);
              }
            },
    );
    if (inline && help != null) return _settingsRow(label, help, dropdown);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (help == null)
          _label(label)
        else ...[
          _fieldLabel(label, help),
          const SizedBox(height: 12),
        ],
        dropdown,
      ],
    );
  }

  Widget _catalog(
    String kind,
    Widget Function(List<Map<String, dynamic>>) build,
  ) =>
      FutureBuilder<List<Map<String, dynamic>>>(
        future: _catalogs.putIfAbsent(kind, () async {
          final result = await _request('settings_catalog', {'kind': kind});
          return (result['options'] as List).cast<Map<String, dynamic>>();
        }),
        builder: (context, snap) {
          if (snap.hasError) {
            return _retry(
              snap.error,
              () => setState(() => _catalogs.remove(kind)),
            );
          }
          if (!snap.hasData) return const LinearProgressIndicator();
          return build(snap.data!);
        },
      );
  Widget _retry(Object? e, VoidCallback retry) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(kbError(context, e)),
          TextButton(onPressed: retry, child: Text(t('重试', 'Retry'))),
        ],
      );
  Widget _model(
    String path,
    String label,
    String kind, {
    bool disabled = false,
    String? help,
    String? emptyLabel,
    bool inline = false,
    bool requiredModel = false,
  }) =>
      _catalog(
        'models',
        (list) => _selectField(
          path,
          label,
          {
            if (kind != 'Embedding' && !requiredModel)
              '': emptyLabel ?? t('使用默认配置', 'Use default'),
            for (final m in list.where((m) => m['type'] == kind))
              m['id'] as String: m['name'] as String,
          },
          disabled: disabled,
          placeholder: requiredModel
              ? list.any((m) => m['type'] == kind)
                  ? t('请选择视觉模型', 'Select a vision model')
                  : t('暂无可用视觉模型', 'No vision models available')
              : null,
          help: help,
          inline: inline,
          roundedMenu: true,
          compact: true,
        ),
      );
  Widget _segments(
    String label,
    String selected,
    Map<String, String> labels,
    ValueChanged<String>? onChanged, {
    bool requiredField = false,
    String? help,
  }) {
    final style = KnowledgeBaseStyle.of(context);
    final radius = BorderRadius.circular(6);
    final selectedFill = style.isDark ? style.controlHighlight : style.surface;
    final selectedText = style.isDark ? Colors.white : style.accent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label(label, requiredField: requiredField),
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: style.controlFill,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Wrap(
            children: [
              for (final entry in labels.entries)
                Semantics(
                  selected: selected == entry.key,
                  button: true,
                  enabled: onChanged != null,
                  child: Material(
                    color: selected == entry.key
                        ? selectedFill
                        : Colors.transparent,
                    borderRadius: radius,
                    child: InkWell(
                      borderRadius: radius,
                      onTap:
                          onChanged == null ? null : () => onChanged(entry.key),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        child: Text(
                          entry.value,
                          style: style.label.copyWith(
                            color: selected == entry.key
                                ? selectedText
                                : style.secondary,
                            fontWeight: selected == entry.key
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (help != null) ...[const SizedBox(height: 8), _hint(help)],
      ],
    );
  }

  Widget _policyCard(
    String title,
    String description,
    bool checked,
    ValueChanged<bool> onChange,
  ) {
    final style = KnowledgeBaseStyle.of(context);
    final selectedFill = style.isDark
        ? const Color(0xFF262626)
        : style.accent.withValues(alpha: .05);
    final selectedBorder = style.isDark ? const Color(0xFF666666) : style.accent;
    return Material(
      color: checked ? selectedFill : style.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: checked ? selectedBorder : style.border),
      ),
      child: CheckboxListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        activeColor: style.isDark ? style.primary : style.accent,
        checkColor: style.isDark ? const Color(0xFF282828) : null,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(title),
        subtitle: Text(description, style: style.caption),
        value: checked,
        onChanged: _saving || _created != null ? null : (v) => onChange(v!),
      ),
    );
  }

  Future<void> _changeVisibility() async {
    if (await widget.onVisibility!() && mounted) _changed = true;
  }

  List<Widget> _idSection() {
    final style = KnowledgeBaseStyle.of(context);
    final id = value('id', widget.base.id) as String;
    return [
      _label(t('知识库 ID', 'Knowledge base ID')),
      _hint(
        t('API 集成时可使用此 ID 指定知识库', 'Use this ID in WeKnora API requests.'),
      ),
      const SizedBox(height: 14),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: style.surface,
              border: Border.all(color: style.border),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      id,
                      style: style.body.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  AFIconButton(
                    tooltip: t('复制 ID', 'Copy ID'),
                    visualDensity: VisualDensity.compact,
                    icon: FlowySvg(
                      FlowySvgs.copy_s,
                      size: const Size.square(16),
                      color: style.muted,
                    ),
                    onPressed: () => Clipboard.setData(ClipboardData(text: id)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 6),
    ];
  }

  List<Widget> _faqBasic() {
    return [
      _hint(
        t(
          '设置知识库的名称和描述信息',
          'Set the name and description of this knowledge base.',
        ),
      ),
      ..._idSection(),
      _segments(
        t('知识库类型', 'Knowledge base type'),
        'faq',
        {'document': t('文档', 'Document'), 'faq': t('问答', 'FAQ')},
        null,
        help: t(
          '问答库适合管理结构化的问答数据。',
          'FAQ libraries organize structured questions and answers.',
        ),
      ),
      const SizedBox(height: 6),
      _input(
        'name',
        t('知识库名称', 'Knowledge base name'),
        requiredField: true,
        limit: 100,
        showCounter: false,
        hint: t('请输入知识库名称', 'Enter a knowledge base name'),
      ),
      const SizedBox(height: 8),
      _input(
        'description',
        t('知识库描述', 'Description'),
        lines: 3,
        limit: 4000,
        hint: t('请输入知识库描述', 'Enter a knowledge base description'),
      ),
    ];
  }

  List<Widget> _faqSettings() {
    const indexMode = 'faq_config.index_mode';
    const questionMode = 'faq_config.question_index_mode';
    final style = KnowledgeBaseStyle.of(context);
    return [
      _hint(
        t(
          '设置 FAQ 知识库的索引策略和问答组织方式',
          'Choose what to index and how to group questions in this FAQ library.',
        ),
      ),
      const SizedBox(height: 14),
      _segments(
        t('索引方式', 'Indexing mode'),
        value(indexMode, 'question_answer') as String,
        {
          'question_only': t('仅标准问/相似问', 'Standard and similar questions'),
          'question_answer': t('标准问 + 答案', 'Standard question + answers'),
        },
        (next) => _set(indexMode, next),
        requiredField: true,
        help: t(
          '仅索引问题可提升精度，索引问答可提高召回率。',
          'Indexing questions alone can improve precision. Adding answers can improve recall.',
        ),
      ),
      const SizedBox(height: 6),
      _segments(
        t('问题索引方式', 'Question indexing'),
        value(questionMode, 'combined') as String,
        {
          'combined': t('合并索引', 'Combined'),
          'separate': t('分别索引', 'Separate'),
        },
        (next) => _set(questionMode, next),
        requiredField: true,
        help: t(
          '合并索引会将标准问和相似问放在一起。分别索引会单独索引每个问题，检索更精确，需要更多存储。',
          'Combined indexing groups the standard and similar questions. Separate indexing can improve precision and uses more storage.',
        ),
      ),
      const SizedBox(height: 32),
      DecoratedBox(
        decoration: BoxDecoration(
          color: style.controlFill,
          border: style.isDark ? Border.all(color: style.controlBorder) : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Text(
            t(
              'FAQ 条目支持标准问、相似问、反例和多个答案。可在知识库详情中编辑条目或批量导入。',
              'FAQ entries support a standard question, similar questions, counterexamples, and multiple answers. Edit or bulk import entries from the library.',
            ),
            style: style.label,
          ),
        ),
      ),
    ];
  }

  List<Widget> _basic() {
    if (_editingFaq) return _faqBasic();
    final type = value('type', 'document') as String;
    return [
      _hint(
        t(
          '设置知识库的名称和描述信息',
          'Set the name and description of this knowledge base.',
        ),
      ),
      if (!_creating) ...[
        if (widget.base.canChangeVisibility)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(t('可见性', 'Visibility')),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: _changeVisibility,
          ),
        ..._idSection(),
      ],
      _segments(
        t('知识库类型', 'Knowledge base type'),
        type,
        {
          'document': t('文档', 'Document'),
          'faq': t('问答', 'FAQ'),
          if (type == 'wiki') 'wiki': 'Wiki',
        },
        _creating && _created == null ? (next) {
          if (next == 'faq') {
            final keep = {'name', 'description', 'summary_model_id', 'embedding_model_id'};
            _changes.removeWhere((k, _) => !keep.contains(k));
            _invalid.removeWhere((k, _) => !keep.contains(k));
            for (final key in _controllers.keys.toList()) {
              if (!keep.contains(key)) _controllers.remove(key)?.dispose();
            }
          } else {
            _changes.removeWhere((k, _) => k.startsWith('faq_config.'));
          }
          _set('type', next);
        } : null,
      ),
      _hint(t('知识库类型在创建时确定。', 'The knowledge base type is set at creation.')),
      if (type == 'faq') ...[
        _selectField(
          'faq_config.index_mode',
          t('索引内容', 'Index content'),
          {
            'question_only': t('仅问题', 'Questions'),
            'question_answer': t('问题与答案', 'Questions and answers'),
          },
          fallback: _creating ? 'question_only' : 'question_answer',
        ),
        _selectField(
          'faq_config.question_index_mode',
          t('问题索引方式', 'Question indexing'),
          {'combined': t('合并', 'Combined'), 'separate': t('独立', 'Separate')},
          fallback: _creating ? 'separate' : 'combined',
        ),
      ] else ...[
        _label(t('索引策略 *', 'Indexing strategy *')),
        LayoutBuilder(
          builder: (_, box) {
            final rag = _policyCard(
                t('RAG 检索', 'RAG search'),
                t(
                  '分块、向量化和关键词索引，支持混合检索',
                  'Chunk documents for vector and keyword search.',
                ),
                value('indexing_strategy.vector_enabled', true) == true, (v) {
              _set('indexing_strategy.vector_enabled', v);
              _set('indexing_strategy.keyword_enabled', v);
            });
            final wiki = _policyCard(
              t('Wiki 知识库', 'Wiki knowledge base'),
              t(
                '自动生成相互关联的 Wiki 知识页面',
                'Generate linked Wiki pages from documents.',
              ),
              value('indexing_strategy.wiki_enabled') == true,
              (v) => _set('indexing_strategy.wiki_enabled', v),
            );
            return box.maxWidth < 520
                ? Column(children: [rag, const SizedBox(height: 6), wiki])
                : Row(
                    children: [
                      Expanded(child: rag),
                      const SizedBox(width: 10),
                      Expanded(child: wiki),
                    ],
                  );
          },
        ),
        if (!_hasIndexing)
          _hint(t('请至少启用一种索引策略。', 'Enable at least one indexing strategy.')),
        if (!_creating && _wiki) ..._wikiFields(),
      ],
      _input('name', t('知识库名称 *', 'Knowledge base name *'), limit: 100,
          hint: _creating ? t('请输入知识库名称', 'Enter a knowledge base name') : null),
      _input('description', t('知识库描述', 'Description'), lines: 3,
          limit: _creating ? 200 : null,
          hint: _creating ? t('请输入知识库描述（可选）', 'Enter a description (optional)') : null),
    ];
  }

  List<Widget> _wikiFields() => [
    _segments(
      t('提取粒度', 'Extraction granularity'),
      value('wiki_config.extraction_granularity', 'standard') as String,
      {
        'focused': t('聚焦', 'Focused'),
        'standard': t('标准', 'Standard'),
        'exhaustive': t('详尽', 'Exhaustive'),
      },
      (s) => _set('wiki_config.extraction_granularity', s),
    ),
    _input(
      'wiki_config.content_instructions',
      t('Wiki 内容生成要求', 'Wiki content instructions'),
      limit: 4000,
      lines: 4,
    ),
    _input(
      'wiki_config.extraction_instructions',
      t('Wiki 提取重点', 'Wiki extraction instructions'),
      limit: 4000,
      lines: 4,
    ),
      ];

  Widget _settingsRow(String label, String help, Widget control, {
    CrossAxisAlignment alignment = CrossAxisAlignment.center,
  }) => LayoutBuilder(
        builder: (_, box) {
          final info = _fieldLabel(label, help);
          if (box.maxWidth < 520) {
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  info,
                  const SizedBox(height: 10),
                  control,
                ]);
          }
          return Row(crossAxisAlignment: alignment, children: [
            Expanded(flex: 5, child: info),
            const SizedBox(width: 24),
            Expanded(flex: 4, child: control),
          ]);
        },
      );

  void _discardInvalidImageConditions() {
    const path = 'image_processing_config.image_actions';
    if (_invalid.remove(path) != null) {
      _controllers[path]?.text =
          const JsonEncoder.withIndent('  ').convert(value(path, {}));
    }
  }

  String get _imagePipelineId {
    final raw = value('image_processing_config.image_pipeline') as String?;
    return switch (raw) {
      null || '' => value('image_processing_config.image_attrs_enabled') == true
          ? 'smartocr'
          : 'default',
      'caption_ocr' => 'default',
      'ob_cap_ocr' => 'smartocr',
      _ => raw,
    };
  }

  bool get _imageActionsValid {
    final params = value('image_processing_config.image_pipeline_params') as Map?;
    return _imagePipelineId != 'default' ||
        params?['default.caption_enabled'] != false ||
        params?['default.ocr_enabled'] != false;
  }

  Widget _imagePipeline(List<Map<String, dynamic>> pipelines) {
    const path = 'image_processing_config.image_pipeline';
    const paramsPath = 'image_processing_config.image_pipeline_params';
    final selected = _imagePipelineId;
    final spec = pipelines.where((p) => p['id'] == selected).firstOrNull;
    final params = Map<String, dynamic>.from(value(paramsPath, {}) as Map);
    final fields = (spec?['fields'] as List? ?? []).cast<Map>();
    final groups = <String, List<Widget>>{};
    for (final field in fields) {
      final name = field['key'] as String;
      final key = name.startsWith('$selected.') ? name : '$selected.$name';
      final current = params[key] ?? field['default'];
      final originalLabel = field['label'] as String;
      final originalHelp = field['description'] as String? ?? '';
      final (label, help) = switch ((selected, name)) {
        ('default', 'caption_enabled') => (
            t('图片描述', 'Image caption'),
            t('让模型为每张图片生成一句内容描述，作为图片的说明文字。', originalHelp)
          ),
        ('default', 'ocr_enabled') => (
            t('文字识别', 'Text recognition'),
            t('提取图片中出现的文字。', originalHelp)
          ),
        (_, 'caption.thinking_enabled') => (
            t('图片描述时开启思考', originalLabel),
            t('生成描述前先进行推理。耗时会增加，过长的推理可能截断输出。', originalHelp)
          ),
        (_, 'ocr.thinking_enabled') => (
            t('文字识别时开启思考', originalLabel),
            t('提取文字前先进行推理。耗时会增加，过长的推理可能截断输出。', originalHelp)
          ),
        ('default', 'note_actions') => (
            t('两项动作互相独立', originalLabel),
            t('图片描述和文字识别可分别开启。请至少保留一项，以便处理图片。', originalHelp)
          ),
        ('smartocr', 'preprocess.mode') => (
            t('文档预处理', originalLabel),
            t('OCR 前可摆正并裁剪页面。自动模式按观察结果决定；处理不可用时使用原图。', originalHelp)
          ),
        ('smartocr', 'ocr_on_unobserved') => (
            t('图片属性观察失败时仍执行 OCR', originalLabel),
            t('无法判断图片属性时仍提取文字，避免遗漏正文。', originalHelp)
          ),
        ('smartocr', 'observation.thinking_enabled') => (
            t('描述时开启思考', originalLabel),
            t('描述图片和观察属性前先进行推理，可能增加耗时或截断输出。', originalHelp)
          ),
        ('smartocr', 'note_flow') => (
            t('由观察结果决定', originalLabel),
            t('先描述图片并观察属性，再根据观察结果决定是否进行文字识别。', originalHelp)
          ),
        _ => (originalLabel, originalHelp),
      };
      void update(dynamic v) => _set(paramsPath, {...params, key: v});
      final other = switch (name) {
        'caption_enabled' => 'ocr_enabled',
        'ocr_enabled' => 'caption_enabled',
        _ => '',
      };
      final lastAction = selected == 'default' &&
          other.isNotEmpty &&
          current == true &&
          (params['$selected.$other'] ??
                  fields
                      .where((f) => f['key'] == other)
                      .firstOrNull?['default']) ==
              false;
      final Widget control;
      switch (field['type']) {
        case 'bool':
          control = SwitchListTile(
            key: ValueKey(key),
            contentPadding: EdgeInsets.zero,
            title: _fieldLabel(label, help),
            value: current == true,
            activeTrackColor: KnowledgeBaseStyle.of(context).accent,
            activeThumbColor: Colors.white,
            onChanged: lastAction ? null : update,
          );
        case 'note':
          control = _fieldLabel(label, help);
        case 'enum':
          control = _settingsRow(
              label,
              help,
              roundedDropdownFormField<String>(
                context: context,
                pressedColor: _dropdownPressedColor,
                key: ValueKey('$key/$current'),
                initialValue: current?.toString(),
                decoration: _compactDropdownDecoration,
                isExpanded: true,
                items: [
                  for (final v in field['options'] as List)
                    DropdownMenuItem(value: v as String, child: Text(
                      (selected, name) == ('smartocr', 'preprocess.mode')
                          ? switch (v) {
                              'off' => t('关闭', 'Off'),
                              'auto' => t('自动', 'Automatic'),
                              'always' => t('总是', 'Always'),
                              _ => v,
                            }
                          : v,
                    ))
                ],
                onChanged: update,
              ));
        case 'string':
          control = _settingsRow(
              label,
              help,
              TextFormField(
                  key: ValueKey(key),
                  initialValue: current?.toString(),
                  decoration: _decoration,
                  onChanged: update));
        default:
          continue;
      }
      final group = field['group'];
      groups
          .putIfAbsent(
              group == 'advanced' || group == 'note'
                  ? group as String
                  : 'switch',
              () => [])
          .add(control);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _fieldLabel(t('图片解析方案', 'Image pipeline'),
            t('多模态解析开启后，可以根据需要选择图片的解析方案。',
                'Choose how to process images when multimodal processing is enabled.')),
        const SizedBox(height: 22),
        _settingsRow(
            t('选择解析方案', 'Select a pipeline'),
            switch (selected) {
              'default' => t('根据任务需要，手动选择图片描述和文字识别。', 'Choose which caption and OCR actions to run.'),
              'smartocr' => t('先描述图片并观察属性，再判断是否需要文字识别。', 'Observe and describe the image before deciding whether to run OCR.'),
              _ => spec?['description'] as String? ?? '',
            },
            roundedDropdownFormField<String>(
              context: context,
              pressedColor: _dropdownPressedColor,
              key: ValueKey('pipeline/$selected'),
              decoration: _compactDropdownDecoration,
              isExpanded: true,
              initialValue: selected,
              items: [
                for (final e in {
                  for (final p in pipelines)
                    p['id'] as String: p['name'] as String,
                  if (spec == null) selected: selected,
                }.entries)
                  DropdownMenuItem(
                    value: e.key,
                    child: Text(
                      e.key == 'smartocr'
                          ? t('智能模式', 'Smart OCR')
                          : e.key == 'default'
                              ? t('传统', 'Manual')
                              : e.value,
                    ),
                  ),
              ],
              onChanged: (id) {
                if (id == null) return;
                if (id != 'smartocr') _discardInvalidImageConditions();
                _set(path, id);
                _set(
                  'image_processing_config.image_attrs_enabled',
                  id == 'smartocr',
                );
              },
            )),
        const Divider(height: 32),
        ...?groups['switch'],
        if (!_imageActionsValid)
          _hint(t('请至少开启图片描述或文字识别。', 'Enable image captions or text recognition.')),
        if (selected == 'smartocr')
          _input('image_processing_config.image_actions',
              t('OCR 触发条件（JSON）', 'OCR conditions (JSON)'),
              json: true, fallback: {}, lines: 4),
        for (final group in ['advanced', 'note'])
          if (groups.containsKey(group))
            ExpansionTile(
              key: PageStorageKey('$selected/$group'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 12),
              controlAffinity: ListTileControlAffinity.leading,
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              title: Text(group == 'advanced'
                  ? t('高级设置', 'Advanced settings')
                  : t('附加说明', 'Additional notes')),
              children: groups[group]!,
            ),
      ],
    );
  }

  Widget _advancedToggle(
    String path,
    String title,
    String help, {
    bool fallback = false,
  }) =>
      SwitchListTile(
        key: ValueKey(path),
        contentPadding: EdgeInsets.zero,
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: _hint(help),
        activeTrackColor: KnowledgeBaseStyle.of(context).accent,
        activeThumbColor: Colors.white,
        value: value(path, fallback) == true,
        onChanged: (on) {
          if (!on && path.endsWith('.enabled')) {
            final group = path.substring(0, path.lastIndexOf('.') + 1);
            for (final key
                in _invalid.keys.where((k) => k.startsWith(group)).toList()) {
              // A hidden invalid number must not block saving the disabled feature.
              _controllers[key]?.text = value(key, 3).toString();
              _invalid.remove(key);
            }
          }
          _set(path, on);
        },
      );

  Widget _advancedCard(List<Widget> fields) => Card(
        margin: const EdgeInsets.only(top: 8),
        color: KnowledgeBaseStyle.of(context).surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: KnowledgeBaseStyle.of(context).border),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, field) in fields.indexed) ...[
                if (index > 0) const Divider(height: 32),
                field,
              ],
            ],
          ),
        ),
      );

  Widget _parserRows(List<Map<String, dynamic>> engines) {
    const path = 'chunking_config.parser_engine_rules';
    final rules = (value(path, []) as List).cast<Map>();
    final selected = <String, Map>{};
    for (final rule in rules) {
      for (final ext in (rule['file_types'] as List).cast<String>()) {
        selected.putIfAbsent(ext, () => rule);
      }
    }
    final available = <String, Set<String>>{};
    for (final engine in engines) {
      for (final ext in engine['file_types'] as List? ?? []) {
        (available[ext as String] ??= {}).add(engine['id'] as String);
      }
    }
    final families = {
      t('PDF 文档', 'PDF documents'): ['pdf'],
      t('Word 文档', 'Word documents'): ['docx', 'doc'],
      t('演示文档', 'Presentations'): ['pptx', 'ppt'],
      t('Excel 表格', 'Excel spreadsheets'): ['xlsx', 'xls'],
      t('电子书', 'E-books'): ['epub'],
      t('网页归档', 'Web archives'): ['html'],
      t('CSV 文件', 'CSV files'): ['csv'],
      'Markdown': ['md', 'markdown'],
      t('纯文本', 'Plain text'): ['txt'],
      t('JSON 文件', 'JSON files'): ['json'],
      t('图片', 'Images'): ['jpg', 'jpeg', 'png', 'gif', 'bmp', 'tiff', 'webp'],
    };
    final known = families.values.expand((types) => types).toSet();
    for (final ext
        in {...available.keys, ...selected.keys}.difference(known).toList()
          ..sort()) {
      families[ext.toUpperCase()] = [ext];
    }

    void update(List<String> types, String engine, {bool? header}) {
      final updated = <Map>[];
      for (final rule in rules) {
        final remaining = (rule['file_types'] as List)
            .where((ext) => !types.contains(ext))
            .toList();
        if (remaining.isNotEmpty)
          updated.add({...rule, 'file_types': remaining});
      }
      if (engine.isNotEmpty) {
        for (final ext in types) {
          updated.add({
            ...?selected[ext],
            'file_types': [ext],
            'engine': engine,
            if (ext == 'xlsx' && header != null)
              'xlsx_first_row_as_header': header,
          });
        }
      }
      _set(path, updated);
    }

    final style = KnowledgeBaseStyle.of(context);
    final rows = <Widget>[];
    for (final family in families.entries) {
      // Formats can share a selector only when their choices and current engine match.
      final groups = <String, List<String>>{};
      for (final ext in family.value) {
        final signature =
            jsonEncode([selected[ext]?['engine'] ?? '', ...?available[ext]]);
        (groups[signature] ??= []).add(ext);
      }
      for (final types in groups.values) {
        final ext = types.first;
        final engine = selected[ext]?['engine'] as String? ?? '';
        final options = {'', ...?available[ext], engine};
        final label = Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(family.key,
                style: TextStyle(fontSize: 14, color: style.primary)),
            for (final type in types)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                    color: style.fill, borderRadius: BorderRadius.circular(5)),
                child: Text('.$type',
                    style: TextStyle(fontSize: 11, color: style.secondary)),
              ),
          ],
        );
        final picker = Semantics(
          label: '${family.key} ${types.join(", ")}',
          child: _ParserEnginePicker(
            key: ValueKey('parser/$ext/$engine'),
            selected: engine,
            labels: {
              for (final id in options)
                id: switch (id) {
                  '' => t('内置（默认）', 'Built-in (default)'),
                  'markitdown' => 'MarkItDown',
                  'opendataloader' => 'OpenDataLoader',
                  _ => id,
                },
            },
            onSelected: (id) => update(types, id),
          ),
        );
        rows.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 15),
          child: LayoutBuilder(builder: (_, box) {
            if (box.maxWidth < 460) {
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [label, const SizedBox(height: 8), picker]);
            }
            return Row(children: [
              Expanded(child: label),
              const SizedBox(width: 16),
              SizedBox(width: box.maxWidth * .42, child: picker)
            ]);
          }),
        ));
        if (types.contains('xlsx') && engine.isNotEmpty) {
          rows.add(CheckboxListTile(
            title: Text(t('首行作为表头', 'Use first row as header')),
            value: selected['xlsx']?['xlsx_first_row_as_header'] != false,
            onChanged: (v) => update(['xlsx'], engine, header: v),
          ));
        }
        rows.add(Divider(height: 1, thickness: .5, color: style.border));
      }
    }
    return Column(children: rows);
  }

  Widget _storageControl(List<Map<String, dynamic>> instances) {
    const path = 'storage_backend_id';
    final style = KnowledgeBaseStyle.of(context);
    final selected = value(path, '') as String;
    final names = {
      for (final instance in instances)
        instance['id'] as String: instance['name'] as String,
    };
    final original = _original?[path] as String? ?? '';
    final originalLabel = original.isEmpty ? t('系统默认', 'System default') : original;
    final enabled = !_locked && names.isNotEmpty;
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide(color: style.border),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        roundedDropdownFormField<String>(
          context: context,
          pressedColor: _dropdownPressedColor,
          key: ValueKey('$path/$selected'),
          isExpanded: true,
          initialValue: selected,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontSize: 14,
            color: enabled ? style.primary : style.muted,
          ),
          dropdownColor: style.surface,
          icon: Icon(Icons.keyboard_arrow_down, size: 18, color: style.muted),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: enabled ? style.surface : style.fill,
            contentPadding: _compactDropdownPadding,
            enabledBorder: outline,
            disabledBorder: outline,
            focusedBorder: outline.copyWith(
              borderSide: BorderSide(color: style.secondary),
            ),
          ),
          items: [
            if (!names.containsKey(original))
              DropdownMenuItem(value: original, child: Text(originalLabel, overflow: TextOverflow.ellipsis)),
            for (final entry in names.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: enabled ? (id) { if (id != null) _set(path, id); } : null,
        ),
        if (_locked) ...[
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline, size: 15, color: style.muted),
              const SizedBox(width: 6),
              Expanded(child: Text(t(
                '知识库中已有文件，需通过存储迁移流程才能更换实例。',
                'This knowledge base contains files. Migrate them to change the storage instance.',
              ), style: style.caption.copyWith(color: style.secondary))),
            ],
          ),
        ],
        const SizedBox(height: 6),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: style.accent,
            padding: EdgeInsets.zero,
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: () async {
            final id = await showDialog<String>(
              context: context,
              builder: (dialogContext) => SimpleDialog(
                backgroundColor: style.surface,
                title: Text(t('管理存储实例', 'Manage storage instances')),
                children: [
                  if (instances.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(t('暂无可用存储实例', 'No storage instances available')),
                    ),
                  for (final instance in instances)
                    ListTile(
                      title: Text(instance['name'] as String),
                      subtitle: Text((instance['provider'] as String? ?? '').toUpperCase()),
                      trailing: instance['id'] == selected
                          ? Icon(Icons.check, color: style.primary)
                          : null,
                      onTap: _locked ? null : () => Navigator.pop(dialogContext, instance['id']),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      style: TextButton.styleFrom(foregroundColor: style.accent),
                      onPressed: () => Navigator.pop(dialogContext),
                      child: Text(t('关闭', 'Close')),
                    ),
                  ),
                ],
              ),
            );
            if (mounted && !_locked && id != null) _set(path, id);
          },
          child: Text(t('管理存储实例', 'Manage storage instances'),
              style: TextStyle(decoration: TextDecoration.underline, decorationColor: style.accent)),
        ),
      ],
    );
  }

  List<Widget> _fields() {
    switch (_panel) {
      case _Panel.basic:
        return _basic();
      case _Panel.faq:
        return _faqSettings();
      case _Panel.models:
        return [
          _hint(
            t(
              '为知识库选择合适的 AI 模型',
              'Choose AI models for this knowledge base.',
            ),
          ),
          KnowledgeBaseModelPanel(
            base: widget.base,
            service: widget.service,
            creating: _creating,
            summary: value('summary_model_id', '') as String,
            embedding: value('embedding_model_id', '') as String,
            wiki: value('wiki_config.synthesis_model_id', '') as String,
            showWiki: value('type') != 'faq',
            locked: _locked,
            embeddingRequired: _editingFaq ||
                value('indexing_strategy.vector_enabled', true) == true ||
                    value('indexing_strategy.keyword_enabled', true) == true,
            onChanged: _set,
          ),
        ];
      case _Panel.vector:
        return [
          _label(t('当前向量存储', 'Bound vector store')),
          SelectableText(
            value(
              'vector_store_name',
              value('vector_store_id', t('系统默认', 'System default')),
            ) as String,
          ),
          for (final (path, label) in [
            ('vector_store_engine_type', t('引擎', 'Engine')),
            ('vector_store_source', t('来源', 'Source')),
            ('vector_store_status', t('状态', 'Status')),
          ])
            if (value(path) != null) ...[
              _label(label),
              Text(value(path) as String),
            ],
          _hint(
            t(
              '向量存储绑定在建库时确定。',
              'The vector store binding is fixed at creation.',
            ),
          ),
        ];
      case _Panel.parser:
        return [
          _hint(t(
            '为不同文件类型选择文档解析引擎。未配置的文件类型将使用内置解析引擎。',
            'Choose a parser for each file type. Unconfigured types use the built-in parser.',
          )),
          const SizedBox(height: 16),
          _catalog('parsers', _parserRows),
        ];
      case _Panel.chunk:
        return _chunkFields();
      case _Panel.image:
        final enabled = value('vlm_config.enabled') == true;
        return [
          _hint(t('配置图像内容理解能力，启用后可解析和检索文档中的图片。',
              'Parse and search images in your documents.')),
          const SizedBox(height: 18),
          SwitchListTile(
              key: const ValueKey('vlm_config.enabled'),
              contentPadding: EdgeInsets.zero,
              title: _fieldLabel(t('多模态功能', 'Multimodal processing'),
                  t('启用图片等多模态内容的理解能力。', 'Enable visual understanding of images.')),
              activeTrackColor: KnowledgeBaseStyle.of(context).accent,
              activeThumbColor: Colors.white,
              value: enabled,
              onChanged: (on) {
                _set('vlm_config.enabled', on);
                if (!on) {
                  _discardInvalidImageConditions();
                  _set('vlm_config.model_id', '');
                }
              }),
          if (enabled) ...[
            const Divider(height: 36),
            _model(
                'vlm_config.model_id', t('VLLM 视觉模型 *', 'Vision model *'), 'VLLM',
                inline: true,
                requiredModel: true,
                help: t('启用多模态时，必须选择用于理解图片的视觉语言模型。',
                    'Select a vision-language model to enable multimodal processing.')),
            const Divider(height: 36),
            _selectField(
                'vlm_config.description_language',
                t('图片描述语言', 'Caption language'),
                {
                  '': t('自动跟随文档语言', 'Match document language'),
                  'Chinese': t('中文', 'Chinese'),
                  'English': t('英语', 'English'),
                  'Korean': t('韩语', 'Korean'),
                  'Russian': t('俄语', 'Russian'),
                },
                inline: true,
                compact: true,
                help: t('留空时，图片描述跟随文档语言。',
                    'Leave empty to follow the document language.')),
            const Divider(height: 36),
            _input('vlm_config.custom_instructions',
                t('图片解析要求', 'Image instructions'),
                help: t('补充需要重点识别的视觉信息，保留 OCR 和 Markdown 输出格式。',
                    'Specify visual details to focus on while keeping the OCR and Markdown output formats.'),
                hint: t('例如，重点识别设备铭牌、型号和表格中的单位。',
                    'For example, focus on equipment labels, model numbers and table units.'),
                lines: 6,
                limit: 4000),
            const Divider(height: 36),
            _advancedToggle(
                'image_processing_config.image_vector_enabled',
                t('图片向量检索', 'Image vector search'),
                t('为图片单独生成向量，以便检索描述中未提及的内容。需要支持图片输入的向量模型，每张图片增加一次模型调用。仅对之后入库或重新解析的文档生效，扫描件 PDF 页不生成图片向量。',
                    'Retrieve visual details missing from captions. Each image adds one call to an image-capable embedding model. Applies to new or reprocessed documents and excludes scanned PDF pages.')),
            const Divider(height: 36),
            _catalog('image', _imagePipeline),
          ],
        ];
      case _Panel.audio:
        final enabled = value('asr_config.enabled') == true;
        final style = KnowledgeBaseStyle.of(context);
        return [
          _hint(
            t(
              '配置语音识别（ASR），启用后可上传音频文件并整段转写为文本（常见格式：mp3、wav、m4a、flac、ogg 等）。暂不支持视频上传。',
              'Transcribe uploaded audio files such as MP3, WAV, M4A, FLAC and OGG. Video uploads are currently unsupported.',
            ),
          ),
          const SizedBox(height: 24),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            activeThumbColor: Colors.white,
            activeTrackColor: style.accent,
            title: Text(t('启用音频语音识别', 'Enable audio transcription')),
            subtitle: _hint(
              t(
                '启用后可上传音频到知识库，系统自动将语音转写为文本并参与解析与检索',
                'Uploaded audio is transcribed for parsing and search.',
              ),
            ),
            value: enabled,
            onChanged: (v) => _set('asr_config.enabled', v),
          ),
          if (enabled) ...[
            const Divider(height: 40),
            _catalog('models', (models) {
              final selected = value('asr_config.model_id', '') as String;
              final options = {
                for (final m in models.where((m) => m['type'] == 'ASR'))
                  m['id'] as String: m['name'] as String,
              };
              final label = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      text: t('ASR 模型', 'ASR model'),
                      children: [
                        TextSpan(
                          text: ' *',
                          style: TextStyle(color: style.accent),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  _hint(
                    t(
                      '用于音频中语音转文本的识别模型（如 OpenAI Whisper）',
                      'Speech-to-text model for audio, such as OpenAI Whisper.',
                    ),
                  ),
                ],
              );
              final field = roundedDropdownFormField<String>(
                context: context,
                pressedColor: _dropdownPressedColor,
                isExpanded: true,
                initialValue: selected.isEmpty ? null : selected,
                decoration: _compactDropdownDecoration,
                borderRadius: style.menuBorderRadius,
                dropdownColor: style.menuBackground,
                hint: Text(
                  options.isEmpty
                      ? t('暂无可用 ASR 模型', 'No ASR models available')
                      : t('请选择ASR 模型', 'Select an ASR model'),
                ),
                items: [
                  if (selected.isNotEmpty && !options.containsKey(selected))
                    DropdownMenuItem(
                      value: selected,
                      enabled: false,
                      child: Text(selected),
                    ),
                  for (final e in options.entries)
                    DropdownMenuItem(
                      value: e.key,
                      child: Text(e.value, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: options.isEmpty
                    ? null
                    : (id) {
                        if (id != null) _set('asr_config.model_id', id);
                      },
              );
              return LayoutBuilder(
                builder: (_, box) => box.maxWidth < 540
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [label, const SizedBox(height: 8), field],
                      )
                    : Row(
                        children: [
                          Expanded(flex: 5, child: label),
                          const SizedBox(width: 16),
                          Expanded(flex: 4, child: field),
                        ],
                      ),
              );
            }),
          ],
        ];
      case _Panel.graph:
        return [
          _catalog('graph', (options) {
            if (options.first['enabled'] != true) {
              return _hint(
                t(
                  'WeKnora 尚未启用图数据库。',
                  'The graph database is disabled in WeKnora.',
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _switch(
                  'indexing_strategy.graph_enabled',
                  t('图谱索引', 'Graph indexing'),
                  disabled: _saving,
                  extra: (v) => _set('extract_config.enabled', v),
                ),
                _switch(
                  'extract_config.enabled',
                  t('提取实体和关系', 'Extract entities and relations'),
                  disabled: value('indexing_strategy.graph_enabled') != true,
                ),
                _input(
                  'extract_config.custom_instructions',
                  t('提取要求', 'Extraction instructions'),
                  lines: 3,
                  limit: 4000,
                ),
                _input(
                  'extract_config.text',
                  t('示例文本', 'Example text'),
                  lines: 3,
                ),
                for (final (key, label) in [
                  ('tags', t('关系类型', 'Relation types')),
                  ('nodes', t('示例节点', 'Example nodes')),
                  ('relations', t('示例关系', 'Example relations')),
                ])
                  _input(
                    'extract_config.$key',
                    '$label (JSON)',
                    json: true,
                    fallback: [],
                    lines: 3,
                  ),
              ],
            );
          }),
        ];
      case _Panel.advanced:
        final summaryFallback = t(
          '留空时使用知识库摘要模型。',
          'Leave empty to use the knowledge base summary model.',
        );
        return [
          if (_creating && _wiki) ..._wikiFields(),
          _hint(
            t(
              '配置问题生成等高级功能',
              'Configure question generation and other advanced features.',
            ),
          ),
          const SizedBox(height: 24),
          _advancedToggle(
            'question_generation_config.enabled',
            t('AI 问题生成', 'Generate questions'),
            t(
              '解析文档时为每个分块生成相关问题，提高检索召回率。启用后会增加文档解析耗时。',
              'Generate questions for each chunk to improve retrieval recall. This adds processing time.',
            ),
          ),
          if (value('question_generation_config.enabled') == true)
            _advancedCard([
              _input(
                'question_generation_config.question_count',
                t('生成问题数量', 'Questions per chunk'),
                help: t(
                  '每个文档分块生成的问题数量（1–10）',
                  'Generate 1–10 questions per document chunk.',
                ),
                min: 1,
                max: 10,
                fallback: 3,
              ),
              _input(
                'question_generation_config.custom_instructions',
                t('问题生成要求', 'Question instructions'),
                help: t(
                  '指定问题面向的人群、场景和表达方式，系统仍维护稳定输出格式。',
                  'Specify the audience, scenario and wording. The output format stays fixed.',
                ),
                lines: 5,
                limit: 4000,
              ),
            ]),
          const Divider(height: 44),
          _advancedToggle(
            'auto_tag_config.enabled',
            t('自动关联标签', 'Auto-tag documents'),
            t(
              '文档解析完成后，从当前知识库已有标签中选择合适的标签自动关联。不会创建或删除标签，并会增加一次模型调用。',
              'After parsing, assign existing library tags with an additional model call. Tags are neither created nor deleted.',
            ),
          ),
          if (value('auto_tag_config.enabled') == true)
            _advancedCard([
              _model(
                'auto_tag_config.model_id',
                t('分类模型', 'Classification model'),
                'KnowledgeQA',
                help: summaryFallback,
                emptyLabel: t('请选择分类模型', 'Select a classification model'),
              ),
              _input(
                'auto_tag_config.max_tags',
                t('单篇文档最多标签数', 'Maximum tags per document'),
                help: t(
                  '每篇文档最多自动关联 1–10 个已有标签。',
                  'Assign up to 1–10 existing tags per document.',
                ),
                min: 1,
                max: 10,
                fallback: 3,
              ),
              _advancedToggle(
                'auto_tag_config.skip_if_tagged',
                t('跳过已有标签的文档', 'Skip tagged documents'),
                t(
                  '开启后，上传时已手动设置标签的文档将跳过自动打标签。',
                  'Skip automatic tagging for documents tagged at upload.',
                ),
                fallback: true,
              ),
            ]),
          const Divider(height: 44),
          _advancedToggle(
            'profile_config.enabled',
            t('自动生成知识库描述', 'Generate a knowledge base description'),
            t(
              '文档新增、删除或摘要更新后，从文档画像聚合生成知识库描述。仅在聚合结果变化时调用模型。',
              'Generate a description when documents or summaries change. The model runs only when the aggregated profile changes.',
            ),
          ),
          if (value('profile_config.enabled') == true)
            _advancedCard([
              _model(
                'profile_config.model_id',
                t('生成模型', 'Generation model'),
                'KnowledgeQA',
                help: summaryFallback,
                emptyLabel: t('请选择生成模型', 'Select a generation model'),
              ),
              _input(
                'profile_config.custom_instructions',
                t('描述生成要求', 'Description instructions'),
                help: t(
                  '补充面向的读者、需要保留的术语或表达风格，系统仍维护稳定的输出格式。',
                  'Specify readers, terminology or style. The output format stays fixed.',
                ),
                lines: 5,
                limit: 2000,
              ),
            ]),
          const Divider(height: 44),
          _input(
            'chunking_config.table_metadata_instructions',
            t('表格元数据生成要求', 'Table metadata instructions'),
            help: t(
              '为 CSV/Excel 摘要补充业务背景和字段语义，帮助后续检索理解表格内容。',
              'Provide business context and column meanings for CSV and Excel summaries.',
            ),
            lines: 5,
            limit: 4000,
          ),
          ExpansionTile(
            key: const PageStorageKey('advanced-other-options'),
            title: Text(t('其他选项', 'Other options')),
            children: [
              _input(
                'asr_config.language',
                t('音频转写语言', 'Audio transcription language'),
              ),
              _input(
                'wiki_config.max_pages_per_ingest',
                t(
                  '单次入库最多生成页数（0 使用默认值）',
                  'Maximum pages per ingest (0 for default)',
                ),
                min: 0,
                max: 1000,
                fallback: 0,
              ),
            ],
          ),
        ];
      case _Panel.storage:
        return [
          Text(
            t('选择此知识库绑定的具体存储实例。', 'Choose the storage instance for this knowledge base.'),
            style: KnowledgeBaseStyle.of(context).label,
          ),
          const SizedBox(height: 20),
          _settingsRow(
            t('存储实例', 'Storage instance'),
            t(
              '同一种存储类型可以配置多个不同 Endpoint、Bucket 或凭据的实例。',
              'Instances of the same storage type can use different endpoints, buckets, or credentials.',
            ),
            _catalog('storage', _storageControl),
            alignment: CrossAxisAlignment.start,
          ),
        ];
      case _Panel.activity:
      case _Panel.sources:
        return [];
    }
  }

  Widget _body() {
    if (_panel == _Panel.activity) {
      return KnowledgeBaseActivity(
        load: (query) => _request('base_activity', query),
        onClose: () => Navigator.pop(context, _changed),
      );
    }
    if (_panel == _Panel.sources) {
      return KnowledgeBaseDataSources(
        base: widget.base,
        service: widget.service,
        embedded: true,
        onClose: () => Navigator.pop(context, _changed),
        onChanged: () => _changed = true,
      );
    }
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_original == null) return Center(child: _retry(_error, _load));
    return ListView(
      key: PageStorageKey('${_panel.name}-settings-content'),
      padding: _editingFaq
          ? const EdgeInsets.fromLTRB(34, 24, 34, 24)
          : const EdgeInsets.fromLTRB(28, 22, 28, 24),
      children: [
        if (_editingFaq && _panel == _Panel.basic)
          Row(
            children: [
              Expanded(
                child: Text(
                  t(_panel.zh, _panel.en),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (widget.base.canChangeVisibility)
                TextButton(
                  onPressed: _changeVisibility,
                  style: TextButton.styleFrom(
                    foregroundColor: KnowledgeBaseStyle.of(context).secondary,
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(t('可见性', 'Visibility')),
                ),
            ],
          )
        else if (_creating || _panel == _Panel.storage)
          Row(children: [
            Expanded(child: Text(t(_panel.zh, _panel.en),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600))),
            AFIconButton(
              tooltip: t('关闭', 'Close'),
              visualDensity: VisualDensity.compact,
              color: KnowledgeBaseStyle.of(context).secondary,
              icon: const Icon(Icons.close, size: 19),
              onPressed: _close,
            ),
          ])
        else Text(
          _panel == _Panel.audio
              ? t('音频语音识别', 'Audio speech recognition')
              : _panel == _Panel.image
                  ? t('图像处理配置', 'Image processing settings')
                  : _panel == _Panel.chunk
                      ? t('分块处理', 'Chunk processing')
                      : _panel == _Panel.faq
                          ? t('问答', 'FAQ')
                          : t(_panel.zh, _panel.en),
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        ..._fields(),
      ],
    );
  }

  Iterable<_Panel> get _panels => _faq
      ? [
          _Panel.basic,
          _Panel.models,
          if (_creating) _Panel.vector else _Panel.faq,
          _Panel.activity,
        ].where((panel) => !_creating || panel != _Panel.activity)
      : _Panel.values.where(
          (panel) =>
              panel != _Panel.faq &&
              (!_creating ||
                  (panel != _Panel.sources && panel != _Panel.activity)),
        );
  Widget _nav(KnowledgeBaseStyle style, Color backgroundColor) {
    final editingDocument = !_creating && !_editingFaq;
    final fills = AppFlowyTheme.of(context).fillColorScheme;
    final panels = ListView(
      padding: _editingFaq
          ? const EdgeInsets.fromLTRB(10, 2, 10, 8)
          : editingDocument
              ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
              : const EdgeInsets.all(8),
      children: [
        for (final panel in _panels) ...[
          if (panel.index == 0 ||
              _Panel.values[panel.index - 1].group != panel.group)
            Padding(
              padding: EdgeInsets.fromLTRB(8, _editingFaq ? 8 : 12, 4, 4),
              child: _hint(t(panel.group, panel.groupEn)),
            ),
          ListTile(
            key: ValueKey('settings-${panel.name}'),
            dense: true,
            minTileHeight: _editingFaq ? 34 : (editingDocument ? 36 : null),
            visualDensity:
                _creating ? VisualDensity.compact : VisualDensity.standard,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            horizontalTitleGap: editingDocument ? 8 : 6,
            minLeadingWidth: 18,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
            ),
            selected: panel == _panel,
            selectedColor: style.isDark ? Colors.white : style.primary,
            selectedTileColor: style.isDark
                ? const Color(0xFF313131)
                : fills.contentVisibleHover,
            hoverColor: fills.contentHover,
            focusColor: fills.contentVisibleHover,
            splashColor: Colors.transparent,
            leading: Builder(builder: panel.icon),
            title: Text(t(panel.zh, panel.en)),
            onTap: () => _select(panel),
          ),
        ],
      ],
    );

    return Material(
      color: backgroundColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: _editingFaq
                ? const EdgeInsets.symmetric(horizontal: 20, vertical: 14)
                : editingDocument
                    ? const EdgeInsets.fromLTRB(18, 16, 18, 12)
                    : const EdgeInsets.all(16),
            child: Text(
              _title,
              style: TextStyle(
                color: style.primary,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Divider(
            height: 1,
            indent: editingDocument ? 10 : null,
            endIndent: editingDocument ? 10 : null,
            color: fills.contentVisibleHover,
          ),
          Expanded(
            // Keep scrolling ink effects below the fixed header.
            child: Material(
              type: MaterialType.transparency,
              clipBehavior: Clip.hardEdge,
              child: panels,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final useDarkSettingsColors = style.isDark && !_creating;
    final buttonShape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
    const designSize = Size(1261, 800);
    final viewport = MediaQuery.sizeOf(context);
    // The prototype has a 1440-wide canvas and about 90 px of dialog margin.
    final constraints = _creating
        ? const BoxConstraints(maxWidth: 1080, maxHeight: 810)
        : BoxConstraints(
            maxWidth: designSize.width * math.min(1.0, viewport.width / 1440),
            maxHeight: designSize.height * math.min(1.0, viewport.height / 980),
          );
    return PopScope(
      canPop: !_saving && !_changed && _created == null,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !_saving && (_changed || _created != null)) _close();
      },
      child: Dialog(
        clipBehavior: Clip.antiAlias,
        backgroundColor:
            useDarkSettingsColors ? style.dialogSurface : style.surface,
        surfaceTintColor: useDarkSettingsColors ? Colors.transparent : null,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: ConstrainedBox(
          constraints: constraints,
          child: LayoutBuilder(
            builder: (_, box) => AbsorbPointer(
              absorbing: _saving,
              child: Row(
                children: [
                  if (box.maxWidth >= 650)
                    SizedBox(
                      width: _editingFaq ? 194 : 178,
                      child: _nav(
                        style,
                        useDarkSettingsColors
                            ? const Color(0xFF202020)
                            : style.fill,
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (box.maxWidth < 650)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                            ),
                            child: roundedDropdownButton<_Panel>(
                              context: context,
                              pressedColor: _dropdownPressedColor,
                              isExpanded: true,
                              value: _panel,
                              items: [
                                for (final p in _panels)
                                  DropdownMenuItem(
                                    value: p,
                                    child: Text(t(p.zh, p.en)),
                                  ),
                              ],
                              onChanged: (p) {
                                if (p != null) _select(p);
                              },
                            ),
                          ),
                        Expanded(
                          child: ListTileTheme.merge(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                AppFlowyTheme.of(context).borderRadius.m,
                              ),
                            ),
                            child: _body(),
                          ),
                        ),
                        if (_panel != _Panel.sources &&
                            _panel != _Panel.activity) ...[
                          if (_error != null && _original != null)
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                _created == null ? kbError(context, _error) :
                                  t('知识库已创建，配置保存失败。请重试。', 'The knowledge base was created. Retry saving its settings.'),
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                          if (_invalid.isNotEmpty)
                            Text(
                              t(
                                '请检查标红的设置项',
                                'Check the highlighted settings',
                              ),
                              textAlign: TextAlign.center,
                            ),
                          Divider(height: 1, thickness: 1, color: style.border),
                          Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: _editingFaq ? 34 : 28,
                              vertical: _editingFaq ? 10 : 14,
                            ),
                            child: Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 16,
                              runSpacing: 8,
                              children: [
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: style.primary,
                                    side: BorderSide(color: style.border),
                                    shape: buttonShape,
                                    minimumSize: const Size(88, 36),
                                  ),
                                  onPressed: _close,
                                  child: Text(t('取消', 'Cancel')),
                                ),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: KnowledgeBaseStyle.orange,
                                    foregroundColor: Colors.white,
                                    shape: buttonShape,
                                    minimumSize: const Size(136, 36),
                                  ),
                                  onPressed: _canSave ? _save : null,
                                  child: Text(_saving
                                      ? t('保存中…', 'Saving…')
                                      : _creating
                                        ? (_created == null ? t('创建知识库', 'Create knowledge base')
                                            : t('重试保存', 'Retry save'))
                                        : t('保存并关闭', 'Save and close')),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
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
