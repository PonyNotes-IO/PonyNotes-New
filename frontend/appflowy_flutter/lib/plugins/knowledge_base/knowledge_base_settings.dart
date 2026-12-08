import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'knowledge_base_data_sources.dart';
import 'knowledge_base_model_panel.dart';
import 'knowledge_base_service.dart';
import 'knowledge_base_style.dart';

enum _Panel {
  basic('基础', 'General', '基本信息', 'Basic information', Icons.info_outline),
  models(
    '基础',
    'General',
    '模型配置',
    'Model configuration',
    Icons.view_in_ar_outlined,
  ),
  vector('基础', 'General', '向量存储', 'Vector storage', Icons.storage_outlined),
  parser(
    '索引与解析',
    'Indexing & parsing',
    '解析引擎',
    'Parser engines',
    Icons.find_in_page_outlined,
  ),
  chunk(
    '索引与解析',
    'Indexing & parsing',
    '分块设置',
    'Chunk settings',
    Icons.content_copy_outlined,
  ),
  image(
    '索引与解析',
    'Indexing & parsing',
    '图像处理',
    'Image processing',
    Icons.image_outlined,
  ),
  audio(
    '索引与解析',
    'Indexing & parsing',
    '音频处理',
    'Audio processing',
    Icons.volume_up_outlined,
  ),
  graph(
    '索引与解析',
    'Indexing & parsing',
    '知识图谱',
    'Knowledge graph',
    Icons.schema_outlined,
  ),
  advanced(
    '索引与解析',
    'Indexing & parsing',
    '高级设置',
    'Advanced settings',
    Icons.tune,
  ),
  storage(
    '存储与数据',
    'Storage & data',
    '存储引擎',
    'Storage engine',
    Icons.cloud_outlined,
  ),
  sources(
    '存储与数据',
    'Storage & data',
    '数据源同步',
    'Data source sync',
    Icons.cloud_sync_outlined,
  ),
  activity(
    '管理与审计',
    'Management & audit',
    '活动记录',
    'Activity log',
    Icons.history,
  );

  const _Panel(this.group, this.groupEn, this.zh, this.en, this.icon);
  final String group, groupEn, zh, en;
  final IconData icon;
}

class KnowledgeBaseSettings extends StatefulWidget {
  const KnowledgeBaseSettings({
    super.key,
    required this.base,
    required this.service,
    required this.onVisibility,
  });
  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final Future<bool> Function() onVisibility;
  @override
  State<KnowledgeBaseSettings> createState() => _KnowledgeBaseSettingsState();
}

class _KnowledgeBaseSettingsState extends State<KnowledgeBaseSettings> {
  _Panel _panel = _Panel.basic;
  Map<String, dynamic>? _original;
  final _changes = <String, dynamic>{};
  final _invalid = <String, String>{};
  final _controllers = <String, TextEditingController>{};
  final _catalogs = <String, Future<List<Map<String, dynamic>>>>{};
  final _events = <Map<String, dynamic>>[];
  bool _loading = true,
      _saving = false,
      _locked = true,
      _changed = false,
      _activityBusy = false;
  int? _cursor;
  Object? _error, _activityError;

  @override
  void initState() {
    super.initState();
    _load();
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
      widget.service.post(action, {...widget.base.target, ...body});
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
    if (_saving || _changes.isEmpty || _invalid.isNotEmpty) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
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

  Future<void> _activity({bool refresh = false}) async {
    if (_activityBusy) return;
    setState(() {
      _activityBusy = true;
      _activityError = null;
    });
    try {
      final res = await _request(
        'base_activity',
        {if (!refresh && _cursor != null) 'after_id': _cursor},
      );
      if (!mounted) return;
      setState(() {
        if (refresh) _events.clear();
        _events.addAll((res['events'] as List).cast<Map<String, dynamic>>());
        _cursor = res['next_cursor'] as int? ?? 0;
      });
    } catch (e) {
      if (mounted) setState(() => _activityError = e);
    } finally {
      if (mounted) setState(() => _activityBusy = false);
    }
  }

  String t(String zh, String en) => kbText(context, zh, en);
  dynamic value(String path, [dynamic fallback]) =>
      _changes[path] ?? _original?[path] ?? fallback;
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
    if (panel == _Panel.activity && _cursor == null) _activity();
  }

  Widget _label(String s) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(
          s,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      );
  Widget _hint(String s) =>
      Text(s, style: KnowledgeBaseStyle.of(context).caption);
  InputDecoration get _decoration => InputDecoration(
        isDense: true,
        filled: true,
        fillColor: KnowledgeBaseStyle.of(context).fill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
      );

  Widget _input(
    String path,
    String label, {
    int lines = 1,
    int? limit,
    int? min,
    int? max,
    bool json = false,
    dynamic fallback,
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label(label),
        TextField(
          key: ValueKey(path),
          controller: controller,
          minLines: lines,
          maxLines: lines,
          maxLength: limit,
          decoration: _decoration.copyWith(errorText: _invalid[path]),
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
        ),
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
  }) {
    final selected = value(path, fallback) as String;
    final items = {
      ...options,
      if (!options.containsKey(selected))
        selected: selected.isEmpty ? t('默认', 'Default') : selected,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label(label),
        DropdownButtonFormField<String>(
          key: ValueKey('$path/$selected'),
          isExpanded: true,
          initialValue: selected,
          decoration: _decoration,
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
        ),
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
  }) =>
      _catalog(
        'models',
        (list) => _selectField(
          path,
          label,
          {
            if (kind != 'Embedding') '': t('使用默认配置', 'Use default'),
            for (final m in list.where((m) => m['type'] == kind))
              m['id'] as String: m['name'] as String,
          },
          disabled: disabled,
          extra: (id) {
            if (path == 'vlm_config.model_id') {
              _set('vlm_config.enabled', id.isNotEmpty);
            }
            if (path == 'asr_config.model_id') {
              _set('asr_config.enabled', id.isNotEmpty);
            }
          },
        ),
      );
  Widget _segments(
    String label,
    String selected,
    Map<String, String> labels,
    ValueChanged<String>? onChanged,
  ) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(label),
          Wrap(
            spacing: 4,
            children: [
              for (final entry in labels.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: selected == entry.key,
                  showCheckmark: false,
                  onSelected:
                      onChanged == null ? null : (_) => onChanged(entry.key),
                ),
            ],
          ),
        ],
      );
  Widget _policyCard(
    String title,
    String description,
    bool checked,
    ValueChanged<bool> onChange,
  ) {
    final style = KnowledgeBaseStyle.of(context);
    return Material(
      color: checked ? style.accent.withValues(alpha: .05) : style.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: checked ? style.accent : style.border),
      ),
      child: CheckboxListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        activeColor: style.accent,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(title),
        subtitle: Text(description, style: style.caption),
        value: checked,
        onChanged: _locked ? null : (v) => onChange(v!),
      ),
    );
  }

  List<Widget> _basic() {
    final type = value('type', 'document') as String;
    return [
      _hint(
        t(
          '设置知识库的名称和描述信息',
          'Set the name and description of this knowledge base.',
        ),
      ),
      _label(t('知识库 ID', 'Knowledge base ID')),
      _hint(t('API 集成时可使用此 ID 指定知识库', 'Use this ID in WeKnora API requests.')),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: SelectableText(value('id') as String),
        trailing: IconButton(
          tooltip: t('复制 ID', 'Copy ID'),
          icon: const Icon(Icons.copy_outlined, size: 18),
          onPressed: () => Clipboard.setData(
            ClipboardData(text: value('id') as String),
          ),
        ),
      ),
      _segments(
        t('知识库类型', 'Knowledge base type'),
        type,
        {
          'document': t('文档', 'Document'),
          'faq': t('问答', 'FAQ'),
          if (type == 'wiki') 'wiki': 'Wiki',
        },
        null,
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
          fallback: 'question_answer',
        ),
        _selectField(
          'faq_config.question_index_mode',
          t('问题索引方式', 'Question indexing'),
          {'combined': t('合并', 'Combined'), 'separate': t('独立', 'Separate')},
          fallback: 'combined',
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
        if (_locked)
          _hint(
            t(
              '知识库已有内容，索引策略已锁定。',
              'Indexing is locked because the knowledge base contains documents.',
            ),
          ),
        if (value('indexing_strategy.wiki_enabled') == true) ...[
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
        ],
      ],
      _input('name', t('知识库名称 *', 'Knowledge base name *'), limit: 100),
      _input('description', t('知识库描述', 'Description'), lines: 3),
    ];
  }

  Widget _imagePipeline(List<Map<String, dynamic>> pipelines) {
    const path = 'image_processing_config.image_pipeline';
    const paramsPath = 'image_processing_config.image_pipeline_params';
    final raw = value(path) as String?;
    final selected = switch (raw) {
      null || '' => value('image_processing_config.image_attrs_enabled') == true
          ? 'smartocr'
          : 'default',
      'caption_ocr' => 'default',
      'ob_cap_ocr' => 'smartocr',
      _ => raw,
    };
    final spec = pipelines.where((p) => p['id'] == selected).firstOrNull;
    final params = Map<String, dynamic>.from(value(paramsPath, {}) as Map);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label(t('图像处理方案', 'Image pipeline')),
        DropdownButtonFormField<String>(
          key: ValueKey('pipeline/$selected'),
          initialValue: selected,
          items: [
            for (final e in {
              for (final p in pipelines) p['id'] as String: p['name'] as String,
              if (spec == null) selected: selected,
            }.entries)
              DropdownMenuItem(
                value: e.key,
                child: Text(
                  e.key == 'smartocr'
                      ? t('智能 OCR', 'Smart OCR')
                      : e.key == 'default'
                          ? t('默认', 'Default')
                          : e.value,
                ),
              ),
          ],
          onChanged: (id) {
            if (id == null) return;
            _set(path, id);
            _set(
              'image_processing_config.image_attrs_enabled',
              id == 'smartocr',
            );
          },
        ),
        for (final field in (spec?['fields'] as List? ?? []).cast<Map>())
          Builder(
            builder: (_) {
              final key = '$selected.${field['key']}';
              final label = field['label'] as String;
              final current = params[key] ?? field['default'];
              void update(dynamic v) => _set(paramsPath, {...params, key: v});
              if (field['type'] == 'bool') {
                return CheckboxListTile(
                  title: Text(label),
                  value: current == true,
                  onChanged: update,
                );
              }
              if (field['type'] == 'enum') {
                return DropdownButtonFormField<String>(
                  key: ValueKey('$key/$current'),
                  initialValue: current?.toString(),
                  decoration: InputDecoration(labelText: label),
                  items: [
                    for (final v in field['options'] as List)
                      DropdownMenuItem(value: v as String, child: Text(v)),
                  ],
                  onChanged: update,
                );
              }
              if (field['type'] == 'string') {
                return TextFormField(
                  key: ValueKey(key),
                  initialValue: current?.toString(),
                  decoration: InputDecoration(labelText: label),
                  onChanged: update,
                );
              }
              return const SizedBox.shrink();
            },
          ),
      ],
    );
  }

  List<Widget> _fields() {
    switch (_panel) {
      case _Panel.basic:
        return _basic();
      case _Panel.models:
        return [
          _hint(t(
              '为知识库选择合适的 AI 模型', 'Choose AI models for this knowledge base.')),
          KnowledgeBaseModelPanel(
            base: widget.base,
            service: widget.service,
            summary: value('summary_model_id', '') as String,
            embedding: value('embedding_model_id', '') as String,
            wiki: value('wiki_config.synthesis_model_id', '') as String,
            showWiki: value('type') != 'faq',
            locked: _locked,
            embeddingRequired:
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
          _catalog('parsers', (engines) {
            final byType = <String, Map<String, String>>{};
            for (final e in engines) {
              for (final ext in e['file_types'] as List? ?? []) {
                (byType[ext as String] ??= {})[e['id'] as String] =
                    e['id'] as String;
              }
            }
            final rules =
                (value('chunking_config.parser_engine_rules', []) as List)
                    .cast<Map>();
            final extensions = {
              ...byType.keys,
              for (final r in rules)
                ...(r['file_types'] as List).cast<String>(),
            }.toList()
              ..sort();
            return Column(
              children: [
                for (final ext in extensions)
                  Builder(
                    builder: (_) {
                      final selected = rules
                          .where((r) => (r['file_types'] as List).contains(ext))
                          .firstOrNull;
                      final engine = selected?['engine'] as String? ?? '';
                      void update(String next, {bool? header}) {
                        final updated = <Map>[];
                        for (final r in rules) {
                          final types = (r['file_types'] as List)
                              .where((v) => v != ext)
                              .toList();
                          if (types.isNotEmpty) {
                            updated.add({...r, 'file_types': types});
                          }
                        }
                        if (next.isNotEmpty) {
                          updated.add({
                            ...?selected,
                            'file_types': [ext],
                            'engine': next,
                            if (header != null)
                              'xlsx_first_row_as_header': header,
                          });
                        }
                        _set('chunking_config.parser_engine_rules', updated);
                      }

                      return Column(
                        children: [
                          DropdownButtonFormField<String>(
                            key: ValueKey('$ext/$engine'),
                            initialValue: engine,
                            decoration:
                                InputDecoration(labelText: ext.toUpperCase()),
                            items: [
                              for (final e in {
                                '': t('自动选择', 'Automatic'),
                                ...?byType[ext],
                                if (engine.isNotEmpty) engine: engine,
                              }.entries)
                                DropdownMenuItem(
                                  value: e.key,
                                  child: Text(e.value),
                                ),
                            ],
                            onChanged: (v) {
                              if (v != null) update(v);
                            },
                          ),
                          if (ext == 'xlsx' && engine.isNotEmpty)
                            CheckboxListTile(
                              title:
                                  Text(t('首行作为表头', 'Use first row as header')),
                              value: selected?['xlsx_first_row_as_header'] !=
                                  false,
                              onChanged: (v) => update(engine, header: v),
                            ),
                        ],
                      );
                    },
                  ),
                if (extensions.isEmpty)
                  Text(t('没有可用的解析引擎', 'No parser engines available')),
              ],
            );
          }),
        ];
      case _Panel.chunk:
        return [
          _selectField(
              'chunking_config.strategy', t('分块策略', 'Chunking strategy'), {
            '': t('默认', 'Default'),
            'auto': t('自动', 'Auto'),
            'heading': t('按标题', 'Headings'),
            'heuristic': t('启发式', 'Heuristic'),
            'recursive': t('递归', 'Recursive'),
            'legacy': t('传统', 'Legacy'),
          }),
          _input(
            'chunking_config.chunk_size',
            t('分块大小', 'Chunk size'),
            min: 100,
            max: 10000,
          ),
          _input(
            'chunking_config.chunk_overlap',
            t('重叠长度', 'Chunk overlap'),
            min: 0,
            max: 5000,
          ),
          _input(
            'chunking_config.separators',
            t('分隔符（JSON 数组）', 'Separators (JSON array)'),
            json: true,
            fallback: [],
            lines: 3,
          ),
          _switch(
            'chunking_config.enable_parent_child',
            t('启用父子分块', 'Enable parent-child chunking'),
          ),
          if (value('chunking_config.enable_parent_child') == true) ...[
            _input(
              'chunking_config.parent_chunk_size',
              t('父块大小', 'Parent chunk size'),
              min: 1,
              max: 20000,
            ),
            _input(
              'chunking_config.child_chunk_size',
              t('子块大小', 'Child chunk size'),
              min: 1,
              max: 10000,
            ),
          ],
          _input(
            'chunking_config.token_limit',
            t('Token 上限', 'Token limit'),
            min: 0,
            max: 100000,
            fallback: 0,
          ),
          _input(
            'chunking_config.languages',
            t('语言（JSON 数组）', 'Languages (JSON array)'),
            json: true,
            fallback: [],
          ),
        ];
      case _Panel.image:
        return [
          _switch(
            'vlm_config.enabled',
            t('启用图像处理', 'Enable image processing'),
            extra: (v) {
              if (!v) _set('vlm_config.model_id', '');
            },
          ),
          _model('vlm_config.model_id', t('视觉模型', 'Vision model'), 'VLLM'),
          _catalog('image', _imagePipeline),
          _switch(
            'image_processing_config.image_vector_enabled',
            t('图像向量索引', 'Image vector indexing'),
          ),
          _input(
            'vlm_config.description_language',
            t('图像描述语言', 'Description language'),
          ),
          _input(
            'vlm_config.custom_instructions',
            t('图像描述要求', 'Image description instructions'),
            lines: 3,
            limit: 4000,
          ),
          _input(
            'image_processing_config.image_actions',
            t('OCR 触发条件（JSON）', 'OCR conditions (JSON)'),
            json: true,
            fallback: {},
            lines: 4,
          ),
        ];
      case _Panel.audio:
        return [
          _switch('asr_config.enabled', t('启用语音转写', 'Enable transcription')),
          _model(
            'asr_config.model_id',
            t('语音识别模型', 'Speech recognition model'),
            'ASR',
          ),
          _input('asr_config.language', t('转写语言', 'Transcription language')),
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
                  disabled: _locked,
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
        return [
          if (value('type') != 'faq')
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
          _switch(
            'question_generation_config.enabled',
            t('AI 问题生成', 'Generate questions'),
          ),
          _input(
            'question_generation_config.question_count',
            t('每块问题数量', 'Questions per chunk'),
            min: 1,
            max: 10,
            fallback: 3,
          ),
          _input(
            'question_generation_config.custom_instructions',
            t('问题生成要求', 'Question instructions'),
            lines: 3,
            limit: 4000,
          ),
          _switch('auto_tag_config.enabled', t('自动标签', 'Auto-tag documents')),
          _model(
            'auto_tag_config.model_id',
            t('标签模型', 'Tagging model'),
            'KnowledgeQA',
          ),
          _input(
            'auto_tag_config.max_tags',
            t('标签数量上限', 'Maximum tags'),
            min: 1,
            max: 10,
            fallback: 3,
          ),
          _switch(
            'auto_tag_config.skip_if_tagged',
            t('跳过已有标签的文档', 'Skip tagged documents'),
            fallback: true,
          ),
          _switch(
            'profile_config.enabled',
            t('生成知识库画像', 'Generate a knowledge base profile'),
          ),
          _model(
            'profile_config.model_id',
            t('画像模型', 'Profile model'),
            'KnowledgeQA',
          ),
          _input(
            'profile_config.custom_instructions',
            t('画像生成要求', 'Profile instructions'),
            lines: 3,
            limit: 4000,
          ),
          _input(
            'chunking_config.table_metadata_instructions',
            t('表格元数据提取要求', 'Table metadata instructions'),
            lines: 3,
            limit: 4000,
          ),
        ];
      case _Panel.storage:
        return [
          _catalog(
            'storage',
            (list) => _selectField(
              'storage_backend_id',
              t('存储实例', 'Storage instance'),
              {
                for (final m in list) m['id'] as String: m['name'] as String,
              },
              disabled: _locked,
            ),
          ),
          if (value('storage_provider_config.provider') != null)
            Text(value('storage_provider_config.provider') as String),
          if (_locked)
            _hint(
              t(
                '已有内容，存储实例已锁定。',
                'Storage is locked because the knowledge base contains documents.',
              ),
            ),
        ];
      case _Panel.activity:
        return [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _activityBusy ? null : () => _activity(refresh: true),
              icon: const Icon(Icons.refresh),
              label: Text(t('刷新', 'Refresh')),
            ),
          ),
          for (final event in _events)
            ListTile(
              title: Text('${event['action']}'),
              subtitle: Text('${event['created_at']} · ${event['outcome']}'),
            ),
          if (_activityBusy)
            const LinearProgressIndicator()
          else if (_activityError != null)
            _retry(_activityError, () => _activity())
          else if (_events.isEmpty)
            Text(t('暂无活动记录', 'No activity recorded'))
          else if ((_cursor ?? 0) > 0)
            TextButton(
              onPressed: _activity,
              child: Text(t('加载更多', 'Load more')),
            ),
        ];
      case _Panel.sources:
        return [];
    }
  }

  Widget _body() {
    if (_panel == _Panel.sources) {
      return KnowledgeBaseDataSources(
        base: widget.base,
        service: widget.service,
        embedded: true,
        onClose: () => _select(_Panel.basic),
        onChanged: () => _changed = true,
      );
    }
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_original == null) return Center(child: _retry(_error, _load));
    return ListView(
      key: PageStorageKey('${_panel.name}-settings-content'),
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 24),
      children: [
        Text(
          t(_panel.zh, _panel.en),
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        ..._fields(),
      ],
    );
  }

  Iterable<_Panel> get _panels => value('type') == 'faq'
      ? const [
          _Panel.basic,
          _Panel.models,
          _Panel.vector,
          _Panel.activity,
        ]
      : _Panel.values;
  Widget _nav(KnowledgeBaseStyle style) => ColoredBox(
        color: style.fill,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                t('知识库设置', 'Knowledge base settings'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(8),
                children: [
                  for (final panel in _panels) ...[
                    if (panel.index == 0 ||
                        _Panel.values[panel.index - 1].group != panel.group)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 12, 4, 4),
                        child: _hint(t(panel.group, panel.groupEn)),
                      ),
                    ListTile(
                      key: ValueKey('settings-${panel.name}'),
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                      horizontalTitleGap: 6,
                      minLeadingWidth: 18,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                      selected: panel == _panel,
                      selectedColor: style.primary,
                      selectedTileColor: style.border,
                      leading: Icon(panel.icon, size: 17),
                      title: Text(t(panel.zh, panel.en)),
                      onTap: () => _select(panel),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    return PopScope(
      canPop: !_saving && !_changed,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !_saving && _changed) Navigator.pop(context, true);
      },
      child: Dialog(
        clipBehavior: Clip.antiAlias,
        backgroundColor: style.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 810),
          child: LayoutBuilder(
            builder: (_, box) => AbsorbPointer(
              absorbing: _saving,
              child: Row(
                children: [
                  if (box.maxWidth >= 650)
                    SizedBox(width: 178, child: _nav(style)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (box.maxWidth < 650)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                            ),
                            child: DropdownButton<_Panel>(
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
                        Expanded(child: _body()),
                        if (_error != null && _original != null)
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(
                              kbError(context, _error),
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
                        const Divider(height: 1),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Flexible(
                                child: TextButton(
                                  onPressed: () async {
                                    if (await widget.onVisibility()) {
                                      _changed = true;
                                    }
                                  },
                                  child: Text(
                                    t('可见性', 'Visibility'),
                                  ),
                                ),
                              ),
                              const Spacer(),
                              TextButton(
                                onPressed: () =>
                                    Navigator.pop(context, _changed),
                                child: Text(t('关闭', 'Close')),
                              ),
                              const SizedBox(width: 6),
                              FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: style.accent,
                                ),
                                onPressed: _changes.isEmpty ||
                                        _invalid.isNotEmpty ||
                                        _saving
                                    ? null
                                    : _save,
                                child: Text(
                                  _saving
                                      ? t('保存中…', 'Saving…')
                                      : t('保存', 'Save'),
                                ),
                              ),
                            ],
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
      ),
    );
  }
}
