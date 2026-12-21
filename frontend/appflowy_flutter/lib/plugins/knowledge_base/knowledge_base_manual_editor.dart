import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:flutter/material.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:uuid/uuid.dart';

import 'knowledge_markdown_details.dart';

class KnowledgeBaseManualEditor extends StatefulWidget {
  const KnowledgeBaseManualEditor({
    super.key,
    required this.base,
    required this.service,
    this.documentId,
    this.onFinished,
  });

  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final String? documentId;
  final ValueChanged<bool>? onFinished;

  @override
  State<KnowledgeBaseManualEditor> createState() =>
      _KnowledgeBaseManualEditorState();
}

class _KnowledgeBaseManualEditorState extends State<KnowledgeBaseManualEditor> {
  final _title = TextEditingController();
  final _content = TextEditingController();
  final _form = GlobalKey<FormState>();
  late final _requestId = const Uuid().v4();
  late bool _loading = widget.documentId != null;
  bool _saving = false;
  bool _preview = false;
  bool _uploadedMarkdown = false;
  String? _revision;
  String? _error;
  String text(String zh, String en) => kbText(context, zh, en);

  @override
  void initState() {
    super.initState();
    if (_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.service.post('manual_edit', {
        ...widget.base.target,
        'document_id': widget.documentId,
      });
      if (!mounted) return;
      _uploadedMarkdown = result['uploaded_markdown'] == true;
      _title.text = result['title'] as String;
      _content.text = result['content'] as String? ?? '';
      _revision = result['revision'] as String;
    } catch (error) {
      if (mounted) _error = kbError(context, error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _finish(bool saved) {
    final finish = widget.onFinished;
    if (finish != null) {
      finish(saved);
    } else {
      Navigator.of(context).pop(saved);
    }
  }

  Future<void> _save(String status) async {
    final message = _validateContent();
    if (!_form.currentState!.validate() || message != null) {
      if (message != null) setState(() => _error = message);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.service.post('save_manual', {
        ...widget.base.target,
        if (widget.documentId == null) 'request_id': _requestId,
        if (widget.documentId != null) ...{
          'document_id': widget.documentId,
          'revision': _revision,
        },
        if (_uploadedMarkdown)
          'uploaded_markdown': true
        else
          'title': _title.text.trim(),
        'content': _content.text,
        'status': status,
      });
      if (mounted) _finish(true);
    } catch (error) {
      if (mounted) setState(() => _error = kbError(context, error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _validateContent() {
    if (_content.text.trim().isEmpty) {
      return text('请输入正文。', 'Enter the document content.');
    }
    if (_content.text.runes.length > 200000) {
      return text('正文超过 20 万字符。', 'The content exceeds 200,000 characters.');
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final editable =
        !_loading && (widget.documentId == null || _revision != null);
    final errorColor = Theme.of(context).colorScheme.error;
    final title = Text(
      widget.documentId == null
          ? text('新建文档', 'New document')
          : text('在线编辑', 'Edit online'),
      style: widget.onFinished == null
          ? null
          : Theme.of(context).textTheme.titleMedium,
    );
    final form = Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_loading || _saving) const LinearProgressIndicator(),
          if (_error != null)
            Text(_error!, style: TextStyle(color: errorColor)),
          if (!editable && !_loading)
            TextButton(
              onPressed: _load,
              child: Text(text('重试', 'Retry')),
            ),
          if (editable) ...[
            if (_uploadedMarkdown)
              Text(_title.text, maxLines: 1, overflow: TextOverflow.ellipsis)
            else
              TextFormField(
                controller: _title,
                enabled: !_saving,
                maxLength: 100,
                decoration: InputDecoration(labelText: text('标题', 'Title')),
                validator: (value) => value == null || value.trim().isEmpty
                    ? text('请输入标题。', 'Enter a title.')
                    : null,
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed:
                    _saving ? null : () => setState(() => _preview = !_preview),
                icon: Icon(
                  _preview ? Icons.edit_outlined : Icons.visibility_outlined,
                ),
                label: Text(
                  _preview
                      ? text('编辑 Markdown', 'Edit Markdown')
                      : text('预览', 'Preview'),
                ),
              ),
            ),
            Expanded(
              child: _preview
                  ? MarkdownWidget(
                      data: _content.text,
                      markdownGenerator: knowledgeMarkdownGenerator,
                    )
                  : TextField(
                      controller: _content,
                      enabled: !_saving,
                      expands: true,
                      maxLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      decoration: const InputDecoration(
                        labelText: 'Markdown',
                        alignLabelWithHint: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
    final actions = <Widget>[
      TextButton(
        onPressed: _saving ? null : () => _finish(false),
        child: Text(text('取消', 'Cancel')),
      ),
      if (!_uploadedMarkdown && editable)
        OutlinedButton(
          onPressed: _saving ? null : () => _save('draft'),
          child: Text(text('保存草稿', 'Save draft')),
        ),
      FilledButton(
        onPressed: editable && !_saving ? () => _save('publish') : null,
        child: Text(
            _uploadedMarkdown ? text('保存', 'Save') : text('发布', 'Publish')),
      ),
    ];
    if (widget.onFinished != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            title,
            const SizedBox(height: 16),
            Expanded(child: form),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 6,
              children: actions,
            ),
          ],
        ),
      );
    }
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: title,
        content: SizedBox(width: 640, height: 400, child: form),
        actions: actions,
      ),
    );
  }
}
