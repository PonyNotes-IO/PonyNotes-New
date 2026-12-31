import 'package:appflowy/features/ai_internal/application/knowledge_model_service.dart';
import 'package:appflowy/features/ai_internal/presentation/knowledge_model_form.dart';
import 'package:appflowy/features/ai_internal/presentation/knowledge_model_form_controls.dart';
import 'package:flutter/material.dart';

import 'knowledge_base_service.dart';
import 'knowledge_base_style.dart';

class KnowledgeBaseModelPanel extends StatefulWidget {
  const KnowledgeBaseModelPanel({
    super.key,
    required this.base,
    required this.service,
    required this.summary,
    required this.embedding,
    required this.wiki,
    required this.locked,
    required this.showWiki,
    required this.embeddingRequired,
    required this.onChanged,
    this.creating = false,
  });

  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final String summary, embedding, wiki;
  final bool locked, showWiki, embeddingRequired, creating;
  final void Function(String path, String modelId) onChanged;

  @override
  State<KnowledgeBaseModelPanel> createState() =>
      _KnowledgeBaseModelPanelState();
}

class _KnowledgeBaseModelPanelState extends State<KnowledgeBaseModelPanel> {
  late final _service =
      KnowledgeModelService(widget.service, widget.base.workspaceId);
  late Future<List<KnowledgeModel>> _catalog =
      _service.bindingModels(baseId: widget.creating ? null : widget.base.id);
  String t(String zh, String en) => kbText(context, zh, en);

  void _refresh() =>
      setState(() => _catalog = _service.bindingModels(baseId: widget.creating ? null : widget.base.id));

  Future<void> _manage(KnowledgeModelType type) async {
    final models = await _catalog;
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 720),
          child: KnowledgeModelForm(
            service: _service,
            models: models,
            initialType: type,
            libraryModel: true,
            onCancel: () => Navigator.pop(context, false),
            onSaved: () => Navigator.pop(context, true),
          ),
        ),
      ),
    );
    if (saved == true && mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<KnowledgeModel>>(
        future: _catalog,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: LinearProgressIndicator(),
            );
          }
          if (snapshot.hasError) {
            return Column(
              children: [
                Text(kbError(context, snapshot.error)),
                TextButton(onPressed: _refresh, child: Text(t('重试', 'Retry'))),
              ],
            );
          }
          final models = (snapshot.data ?? []).where(
            (m) => m.data['status'] == null || m.data['status'] == 'active',
          );
          final chats = models.where((m) => m.type == KnowledgeModelType.chat);
          return Column(
            children: [
              _row(
                title: t('LLM 大语言模型', 'LLM language model'),
                help: t('用于总结和摘要的大语言模型', 'Used to summarize documents.'),
                path: 'summary_model_id',
                id: widget.summary,
                models: chats,
                requiredField: true,
                hint: t('选择用于摘要的 LLM 模型', 'Select a summary model'),
              ),
              Divider(height: 1, color: KnowledgeBaseStyle.of(context).border),
              _row(
                title: t('Embedding 嵌入模型', 'Embedding model'),
                help: t('用于文本向量化的嵌入模型', 'Used to convert text into vectors.'),
                path: 'embedding_model_id',
                id: widget.embedding,
                models:
                    models.where((m) => m.type == KnowledgeModelType.embedding),
                requiredField: widget.embeddingRequired,
                locked: widget.locked,
                hint: t('选择嵌入模型', 'Select an embedding model'),
              ),
              if (widget.showWiki) ...[
                Divider(
                    height: 1, color: KnowledgeBaseStyle.of(context).border),
                _row(
                  title: t('Wiki 合成模型', 'Wiki synthesis model'),
                  help: t(
                    '不设置时将回退使用摘要模型',
                    'Uses the summary model when left unset.',
                  ),
                  path: 'wiki_config.synthesis_model_id',
                  id: widget.wiki,
                  models: chats,
                  allowClear: true,
                  hint: t(
                    '选择用于 Wiki 生成的 LLM 模型',
                    'Select an LLM for Wiki generation',
                  ),
                ),
              ],
            ],
          );
        },
      );

  String? _capacity(KnowledgeModel model) {
    final parameters = model.parameters;
    final raw = parameters['context_window'] ??
        (parameters['spec'] as Map?)?['context_window'];
    if (raw is! int || raw <= 0) return null;
    if (raw >= 10000 &&
        raw % 10000 == 0 &&
        Localizations.localeOf(context).languageCode == 'zh') {
      return '${raw ~/ 10000} 万';
    }
    return modelThousands(raw);
  }

  Widget _row({
    required String title,
    required String help,
    required String path,
    required String id,
    required String hint,
    required Iterable<KnowledgeModel> models,
    bool locked = false,
    bool requiredField = false,
    bool allowClear = false,
  }) {
    final style = KnowledgeBaseStyle.of(context);
    final entries = <DropdownMenuEntry<String>>[];
    final headings = <String, String>{};
    for (final builtin in [true, false]) {
      final group = models.where((m) => m.builtin == builtin);
      if (group.isEmpty) continue;
      headings[group.first.id] = builtin
          ? t('小马笔记模型', 'PonyNotes models')
          : t('系统配置', 'System configuration');
      for (final m in group) {
        final capacity = _capacity(m);
        entries.add(
          DropdownMenuEntry(
            value: m.id,
            label: m.label,
            labelWidget: Row(
              children: [
                Flexible(
                  child: Text(
                    m.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (capacity != null) ...[
                  const SizedBox(width: 10),
                  Text(capacity, style: style.caption),
                ],
              ],
            ),
          ),
        );
      }
    }
    if (allowClear && id.isNotEmpty) {
      entries.add(
        DropdownMenuEntry(
          value: '',
          label: t('使用摘要模型', 'Use summary model'),
        ),
      );
    }
    final selected = models.where((m) => m.id == id).firstOrNull;
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            text: title,
            children: [
              if (requiredField)
                TextSpan(text: ' *', style: TextStyle(color: style.accent)),
            ],
          ),
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: style.primary,
          ),
        ),
        const SizedBox(height: 6),
        Text(help, style: style.caption),
      ],
    );
    final field = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ModelSelect(
          key: ValueKey('kb-model-$path'),
          entries: entries,
          value: id,
          groupLabels: headings,
          filled: true,
          minimumHeight: KnowledgeBaseStyle.settingsDropdownHeight,
          selectedChild: Text(
            selected?.label ?? (id.isEmpty ? hint : id),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              color: locked || id.isEmpty ? style.muted : style.primary,
            ),
          ),
          onChanged: locked
              ? null
              : (value) {
                  if (value != null) widget.onChanged(path, value);
                },
          menuFooter: MenuItemButton(
            onPressed: _service.canManage
                ? () => _manage(path == 'embedding_model_id'
                    ? KnowledgeModelType.embedding
                    : KnowledgeModelType.chat)
                : null,
            leadingIcon: Icon(Icons.add, size: 16, color: style.accent),
            child: Text(
              t('前往系统设置添加模型', 'Add a model in system settings'),
              style: TextStyle(color: style.accent),
            ),
          ),
        ),
        if (locked) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.lock_outline, size: 14, color: style.muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  t(
                    '知识库中已有文件，无法修改 Embedding 模型',
                    'This knowledge base contains files. Its embedding model is locked.',
                  ),
                  style: style.caption,
                ),
              ),
            ],
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 540
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 47, child: label),
                  const SizedBox(width: 16),
                  Expanded(flex: 53, child: field),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [label, const SizedBox(height: 10), field],
              ),
      ),
    );
  }
}
