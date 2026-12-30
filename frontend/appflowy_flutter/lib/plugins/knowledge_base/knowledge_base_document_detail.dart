import 'dart:convert';
import 'dart:typed_data';

import 'package:appflowy/features/agent/application/agent_artifact_preview.dart';
import 'package:appflowy/features/agent/presentation/agent_artifact_panel.dart'
    show ArtifactRichPreview;
import 'package:appflowy/features/agent/presentation/agent_office_preview.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_audio_player.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_gallery_viewer.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:appflowy_ui/platform_font.dart';
import 'package:dotted_border/dotted_border.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:pdfrx/pdfrx.dart'
    show PdfViewer, PdfViewerController, PdfViewerParams, PdfViewerScrollThumb;
import 'package:url_launcher/url_launcher.dart';

import 'knowledge_markdown_details.dart';

part 'knowledge_file_preview.dart';

class KnowledgeBaseDocumentDetail extends StatelessWidget {
  const KnowledgeBaseDocumentDetail({
    super.key,
    required this.entry,
    required this.preview,
    required this.showProperties,
    required this.onAddTag,
    required this.onDownload,
    required this.downloading,
    required this.onRefresh,
    required this.generatingSummary,
    required this.onGenerateSummary,
    required this.loadChunks,
    required this.loadImage,
    this.loadOriginal,
    this.loadAudio,
    this.onEdit,
    this.onSaveSummary,
  });

  final Map<String, dynamic> entry;
  final Future<Map<String, dynamic>>? preview;
  final bool showProperties;
  final VoidCallback? onAddTag;
  final ValueChanged<Map<String, dynamic>>? onDownload;
  final bool downloading;
  final VoidCallback onRefresh;
  final bool generatingSummary;
  final VoidCallback? onGenerateSummary;
  final Future<void> Function(String expected, String summary)? onSaveSummary;
  final VoidCallback? onEdit;
  final Future<Map<String, dynamic>> Function(int page) loadChunks;
  final Future<Uint8List> Function(String chunkId, String reference) loadImage;
  final Future<Uint8List> Function()? loadOriginal;
  final Future<Uint8List> Function()? loadAudio;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 460;
          final inset = compact ? 16.0 : 30.0;
          return FutureBuilder<Map<String, dynamic>>(
            future: preview,
            builder: (context, snapshot) {
              final ready = snapshot.connectionState == ConnectionState.done;
              final data = snapshot.data;
              return SingleChildScrollView(
                padding:
                    EdgeInsets.fromLTRB(inset, compact ? 20 : 30, inset, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _heading(context, data, compact: compact),
                    Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: compact ? 0 : 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            height: 2,
                            child: ready
                                ? null
                                : const LinearProgressIndicator(minHeight: 2),
                          ),
                          if (snapshot.hasError)
                            _panel(
                              context,
                              _message(
                                context,
                                kbError(context, snapshot.error),
                                retry: onRefresh,
                              ),
                            )
                          else if (data != null || ready)
                            ..._sections(context, data ?? const {}),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      );

  Widget _heading(
    BuildContext context,
    Map<String, dynamic>? data, {
    required bool compact,
  }) {
    final style = KnowledgeBaseStyle.of(context);
    const buttonLabelStyle = TextStyle(fontSize: 14, height: 20 / 14);
    final title = _text(data?['title']) ?? entry['title'] as String;
    final tags = (data?['tags'] as List? ?? const []).whereType<String>();
    final type = _text(data?['type']) ?? entry['type'];
    final extension = _fileType(data);
    final note = entry['is_note'] == true || type == 'manual';
    final audio = _audioType(data) != null;
    final canDownload = onDownload != null &&
        data != null &&
        (data['can_download'] == true ||
            (data['can_download'] == null && (type == 'file' || note)));
    final tint = extension == 'PDF'
        ? (style.isDark ? const Color(0xFFED989B) : const Color(0xFFC46D70))
        : style.secondary;
    return Padding(
      padding: EdgeInsets.only(bottom: compact ? 20 : 26),
      child: Row(
        children: [
          ExcludeSemantics(
            child: SizedBox(
              width: 40,
              height: 50,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Icon(
                    audio
                        ? Icons.audio_file_outlined
                        : type == 'url'
                            ? Icons.language
                            : Icons.insert_drive_file_outlined,
                    size: 42,
                    color: tint.withValues(alpha: 0.55),
                  ),
                  if (type != 'url')
                    Positioned(
                      bottom: 4,
                      left: 4,
                      right: 4,
                      child: Container(
                        height: 15,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: tint,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            extension ?? (note ? 'MD' : 'DOC'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 7,
                              height: 8 / 7,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(width: compact ? 8 : 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: SelectableText(
                    title,
                    style: style.title.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                if (tags.isNotEmpty || onAddTag != null) ...[
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final tag in tags) _badge(context, tag),
                      if (onAddTag != null)
                        DottedBorder(
                          borderType: BorderType.RRect,
                          radius: const Radius.circular(6),
                          color: style.muted.withValues(alpha: 0.55),
                          dashPattern: const [4, 3],
                          padding: EdgeInsets.zero,
                          child: TextButton.icon(
                            onPressed: data == null ? null : onAddTag,
                            style: TextButton.styleFrom(
                              foregroundColor: style.secondary,
                              minimumSize: const Size(0, 25),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 7),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            icon: const Icon(Icons.add, size: 14),
                            label: Text(
                              kbText(context, '添加标签', 'Add tag'),
                              style: buttonLabelStyle,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 4),
          if (onEdit != null &&
              (data?['can_edit'] == true || entry['is_note'] == true))
            AFIconButton(
              onPressed: onEdit,
              tooltip: kbText(context, '在线编辑', 'Edit online'),
              icon: const Icon(Icons.edit_outlined, size: 18),
            ),
          if (canDownload)
            OutlinedButton.icon(
              onPressed: downloading ? null : () => onDownload!(data),
              style: OutlinedButton.styleFrom(
                foregroundColor: style.accent,
                minimumSize: const Size(0, 36),
                side: BorderSide(color: style.border),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: downloading
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.file_download_outlined, size: 18),
              label: Text(
                kbText(context, '下载', 'Download'),
                style: buttonLabelStyle,
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _sections(BuildContext context, Map<String, dynamic> data) {
    final status = _text(data['status']) ?? _text(entry['status']);
    final (statusLabel, statusColor) = _documentStatus(context, status);
    final parseFailure = switch (data['parse_failure_reason']) {
      'unsupported_format' => kbText(
          context,
          '当前解析引擎不支持此格式。可以转换文件格式，或移除失败条目后换一个引擎重新上传。',
          'The parser does not accept this format. Convert the file, or remove the failed entry and upload it with another parser.',
        ),
      'parser_unavailable' => kbText(
          context,
          '文件已上传，但文档解析服务不可用。请联系管理员恢复后重试解析。',
          'The file was uploaded, but the parser is unavailable. Ask your administrator to restore it before retrying.',
        ),
      'parser_timeout' => kbText(
          context,
          '文件已上传，但文档解析超时。请稍后重试解析。',
          'The file was uploaded, but parsing timed out. Try parsing it again later.',
        ),
      'speech_model_unavailable' => kbText(
          context,
          '文件已上传，但语音识别模型不可用。请检查模型配置。',
          'The file was uploaded, but the speech recognition model is unavailable. Check the model settings.',
        ),
      'transcription_failed' => kbText(
          context,
          '文件已上传，但转写失败。请检查音频及语音识别模型。',
          'The file was uploaded, but transcription failed. Check the audio file and speech recognition model.',
        ),
      'failed' => kbText(
          context,
          '文件上传完成，但解析未成功。请检查文件后重试解析。',
          'The file was uploaded, but parsing failed. Check the file before retrying.',
        ),
      _ => null,
    };
    final type = _text(data['type']) ?? entry['type'];
    final created = DateTime.tryParse(_text(data['created_at']) ?? '');
    final size = data['file_size'];
    final upload = [
      if (type == 'file' && size is int && size >= 0) _fileSize(size),
      if (created != null)
        DateFormat('yyyy-MM-dd HH:mm').format(created.toLocal()),
    ].join('  ·  ');
    final typeLabel = _fileType(data) ??
        (entry['is_note'] == true
            ? kbText(context, '笔记', 'Note')
            : switch (type) {
                'url' => kbText(context, '网页', 'Web page'),
                'folder' => kbText(
                    context,
                    '文件夹',
                    'Folder',
                  ),
                _ => kbText(context, '文档', 'Document'),
              });
    final metadata = data['custom_metadata'];
    final audioType = _audioType(data);
    final audioSource = loadAudio ?? loadOriginal;
    final extension = _fileType(data)?.toLowerCase();
    final original = data['can_download'] == true ? loadOriginal : null;
    return [
      if (type == 'file' && parseFailure != null)
        _message(context, parseFailure),
      if (showProperties)
        knowledgeDocumentSection(
          context,
          kbText(context, '基本信息', 'Overview'),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (statusLabel != null)
                _fact(
                  context,
                  kbText(context, '状态', 'Status'),
                  _badge(context, statusLabel, color: statusColor),
                ),
              if (upload.isNotEmpty)
                _fact(
                  context,
                  type == 'file'
                      ? kbText(context, '上传', 'Uploaded')
                      : kbText(context, '添加时间', 'Added'),
                  Text(upload),
                ),
              _fact(
                context,
                kbText(context, '类型', 'Type'),
                _badge(context, typeLabel),
              ),
            ],
          ),
        ),
      if (showProperties && data.containsKey('custom_metadata'))
        knowledgeDocumentSection(
          context,
          kbText(context, '自定义元数据', 'Custom metadata'),
          metadata is Map && metadata.isNotEmpty
              ? _panel(
                  context,
                  Column(
                    children: [
                      for (final field in metadata.entries)
                        _fact(
                          context,
                          field.key.toString(),
                          SelectableText(
                            field.value is String
                                ? field.value as String
                                : jsonEncode(field.value),
                          ),
                        ),
                    ],
                  ),
                )
              : _message(
                  context,
                  kbText(context, '暂无自定义元数据。', 'No custom metadata yet.'),
                ),
        ),
      if (data.containsKey('summary'))
        _DocumentSummary(
          key: const ValueKey('document-summary'),
          data: data,
          generating: generatingSummary,
          onGenerate:
              data['can_generate_summary'] == true ? onGenerateSummary : null,
          onSave: data['can_edit_summary'] == true ? onSaveSummary : null,
        ),
      _DocumentContent(
        key: ValueKey((
          extension,
          original != null,
          data['file_name'],
          size,
          data['file_revision'],
        )),
        extension: extension,
        loadOriginal: original,
        data: data,
        isAudio: audioType != null,
        audio: audioType != null &&
                audioSource != null &&
                data['can_download'] == true
            ? KnowledgeAudioPlayer(extension: audioType, load: audioSource)
            : null,
        loadChunks: loadChunks,
        loadImage: loadImage,
      ),
    ];
  }

  String? _audioType(Map<String, dynamic>? data) {
    final type = _fileType(data)?.toLowerCase();
    return KnowledgeAudioPlayer.extensions.contains(type) ? type : null;
  }

  String? _fileType(Map<String, dynamic>? data) {
    if ((_text(data?['type']) ?? entry['type']) != 'file' ||
        entry['is_note'] == true) {
      return null;
    }
    final suffix = RegExp(r'\.([a-zA-Z][a-zA-Z0-9]{0,7})$');
    final name = _text(data?['file_name']) ?? _text(entry['file_name']);
    final type = _text(data?['file_type']) ?? _text(entry['file_type']);
    final ext = suffix.firstMatch(name?.trim() ?? '')?.group(1) ??
        (type != null && !type.contains('/')
            ? type.replaceFirst('.', '')
            : null) ??
        suffix.firstMatch(entry['title'] as String)?.group(1);
    return ext?.toUpperCase();
  }
}

class _DocumentSummary extends StatefulWidget {
  const _DocumentSummary({
    super.key,
    required this.data,
    required this.generating,
    required this.onGenerate,
    required this.onSave,
  });

  final Map<String, dynamic> data;
  final bool generating;
  final VoidCallback? onGenerate;
  final Future<void> Function(String expected, String summary)? onSave;

  @override
  State<_DocumentSummary> createState() => _DocumentSummaryState();
}

class _DocumentSummaryState extends State<_DocumentSummary> {
  String? _original;
  String _draft = '';
  bool _saving = false;
  Object? _error;

  Future<void> _save() async {
    final save = widget.onSave;
    if (_saving || save == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    var saved = false;
    try {
      await save(_original!, _draft);
      saved = true;
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) {
        setState(() {
          if (saved) _original = null;
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final status = data['summary_status'];
    final summary = _text(data['summary']);
    final busy =
        widget.generating || const {'pending', 'processing'}.contains(status);
    final message = busy
        ? kbText(context, '正在生成摘要…', 'Generating summary…')
        : status == 'failed'
            ? _summaryFailure(context, data['summary_failure_reason'])
            : null;
    final style = KnowledgeBaseStyle.of(context);
    final editing = _original != null;
    final title = kbText(context, '摘要', 'Summary');
    return knowledgeDocumentSection(
      context,
      title,
      editing
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  initialValue: _original,
                  onChanged: (value) => _draft = value,
                  autofocus: true,
                  readOnly: _saving,
                  minLines: 4,
                  maxLines: 10,
                  style: style.readingBody,
                  decoration: InputDecoration(
                    labelText: title,
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _message(context, kbError(context, error)),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => setState(() => _original = null),
                      child: Text(kbText(context, '取消', 'Cancel')),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: style.accent,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _saving || busy || widget.onSave == null
                          ? null
                          : _save,
                      child: Text(
                        _saving
                            ? kbText(context, '保存中…', 'Saving…')
                            : kbText(context, '保存', 'Save'),
                      ),
                    ),
                  ],
                ),
              ],
            )
          : _panel(
              context,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (message != null) _message(context, message),
                  if (summary != null)
                    knowledgeBaseMarkdown(context, summary)
                  else if (message == null)
                    _message(
                      context,
                      kbText(context, '暂无摘要。', 'No summary yet.'),
                    ),
                ],
              ),
              // Markdown adds 8 px above and below each block.
              padding: summary != null && message == null
                  ? const EdgeInsets.fromLTRB(15, 7, 15, 9)
                  : const EdgeInsets.all(16),
            ),
      actions: [
        if (!editing && widget.onSave != null)
          AFIconButton(
            onPressed: busy
                ? null
                : () => setState(() {
                      final current = data['summary'];
                      _draft = current is String ? current : '';
                      _original = _draft;
                      _error = null;
                    }),
            tooltip: kbText(context, '编辑摘要', 'Edit summary'),
            icon: const Icon(Icons.edit_outlined, size: 18),
          ),
        if (!editing && widget.onGenerate != null)
          AFIconButton(
            onPressed: busy ? null : widget.onGenerate,
            tooltip: status == 'failed'
                ? kbText(context, '重试生成摘要', 'Retry summary')
                : summary == null
                    ? kbText(context, '生成摘要', 'Generate summary')
                    : kbText(context, '重新生成摘要', 'Regenerate summary'),
            icon: const Icon(Icons.refresh, size: 18),
          ),
      ],
    );
  }
}

String _summaryFailure(BuildContext context, Object? reason) {
  final (zh, en) = switch (reason) {
    'insufficient_balance' => (
        '摘要模型的 API 账户余额不足。请充值或更换摘要模型后重试。',
        'The summary model’s API account has insufficient balance. Add funds or switch the summary model, then retry.',
      ),
    'quota_exceeded' => (
        '摘要模型的 API 配额已用完。请检查服务商配额或更换摘要模型后重试。',
        'The summary model’s API quota has been exhausted. Check the provider quota or switch the summary model, then retry.',
      ),
    'payment_required' => (
        '摘要模型服务商要求付款。请检查 API 账户的账单状态后重试。',
        'The summary model provider requires payment. Check the API account’s billing status, then retry.',
      ),
    'authentication' => (
        '摘要模型的身份验证失败。请检查模型配置中的 API 密钥后重试。',
        'The summary model could not authenticate. Check its API key, then retry.',
      ),
    'rate_limited' => (
        '摘要模型的请求频率已达上限。请稍后重试。',
        'The summary model’s rate limit was reached. Try again later.',
      ),
    'timeout' => (
        '摘要模型请求超时。请稍后重试。',
        'The summary model request timed out. Try again later.',
      ),
    'model_missing' => (
        '此知识库尚未配置摘要模型。请在知识库的模型配置中选择摘要模型后重试。',
        'This library has no summary model. Choose one in the library’s model settings, then retry.',
      ),
    'insufficient_text' => (
        '可用于生成摘要的正文不足。请检查文档的文本分块。',
        'There is too little text to summarize. Check the document’s text chunks.',
      ),
    _ => ('暂时无法确定具体原因，请重试。', 'The cause is unavailable. Please retry.'),
  };
  return kbText(context, '摘要生成失败。$zh', 'Summary generation failed. $en');
}

class _DocumentContent extends StatefulWidget {
  const _DocumentContent({
    super.key,
    required this.data,
    required this.extension,
    required this.loadOriginal,
    required this.isAudio,
    this.audio,
    required this.loadChunks,
    required this.loadImage,
  });

  final Map<String, dynamic> data;
  final String? extension;
  final Future<Uint8List> Function()? loadOriginal;
  final bool isAudio;
  final Widget? audio;
  final Future<Map<String, dynamic>> Function(int page) loadChunks;
  final Future<Uint8List> Function(String chunkId, String reference) loadImage;

  @override
  State<_DocumentContent> createState() => _DocumentContentState();
}

class _DocumentContentState extends State<_DocumentContent> {
  Future<Map<String, dynamic>>? _chunks;
  int _page = 1;
  bool _showChunks = false;

  String? get _content => _text(widget.data['content']);
  bool get _canLoadChunks => widget.data['has_chunks'] == true;

  @override
  void initState() {
    super.initState();
    if (_content == null && _canLoadChunks) _chunks = widget.loadChunks(_page);
  }

  @override
  void didUpdateWidget(covariant _DocumentContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data['has_chunks'] != true &&
        _canLoadChunks &&
        _content == null &&
        _chunks == null) {
      _chunks = widget.loadChunks(_page);
    }
  }

  void _loadPage(int page) {
    setState(() {
      _page = page;
      _chunks = widget.loadChunks(page);
    });
  }

  void _selectMode(bool showChunks) {
    setState(() {
      _showChunks = showChunks;
      if (showChunks) _chunks ??= widget.loadChunks(_page);
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
        future: _chunks,
        builder: (context, snapshot) {
          final total = snapshot.data?['total'];
          return knowledgeDocumentSection(
            context,
            kbText(context, '文件内容', 'Document content'),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.audio case final audio?) ...[
                  Text(
                    kbText(context, '原音频', 'Original audio'),
                    style: KnowledgeBaseStyle.of(context).label,
                  ),
                  const SizedBox(height: 8),
                  _panel(context, audio),
                  const SizedBox(height: 16),
                ],
                if (widget.isAudio) ...[
                  Text(
                    kbText(context, '转写文本', 'Transcript'),
                    style: KnowledgeBaseStyle.of(context).label,
                  ),
                  const SizedBox(height: 8),
                ],
                if (widget.loadOriginal != null &&
                    _knowledgePreviewLimit(widget.extension) != null)
                  Offstage(
                    offstage: _showChunks,
                    child: KnowledgeFilePreview(
                      name: _text(widget.data['file_name']) ??
                          _text(widget.data['title']),
                      extension: widget.extension!,
                      size: widget.data['file_size'] as int?,
                      load: widget.loadOriginal!,
                      literalTextStyle:
                          KnowledgeBaseStyle.of(context).readingBody,
                      fallback: _showChunks
                          ? const SizedBox.shrink()
                          : _textPreview(context, snapshot),
                      referencedImage: (url, attrs) => _imageInChunks(
                        snapshot.data?['chunks'] as List? ?? const [],
                        url,
                        attrs,
                      ),
                    ),
                  )
                else if (!_showChunks)
                  _scrollingDocument(context, _textPreview(context, snapshot)),
                if (_showChunks)
                  _scrollingDocument(context, _chunkContent(context, snapshot)),
              ],
            ),
            count: total is int && total > 0
                ? _badge(
                    context,
                    kbText(context, '共 $total 个分块', '$total chunks'),
                  )
                : null,
            actions: _canLoadChunks
                ? [
                    _modeButton(
                      context,
                      kbText(context, '预览', 'Preview'),
                      false,
                    ),
                    _modeButton(
                      context,
                      kbText(context, '查看分块', 'View chunks'),
                      true,
                    ),
                  ]
                : const [],
          );
        },
      );

  Widget _textPreview(
    BuildContext context,
    AsyncSnapshot<Map<String, dynamic>> snapshot,
  ) =>
      _content == null
          ? _chunkContent(context, snapshot)
          : _readingPanel(
              context,
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _previewText(context, _content!),
                  if (widget.data['truncated'] == true) ...[
                    const SizedBox(height: 12),
                    _message(
                      context,
                      kbText(
                        context,
                        '预览仅显示部分正文。',
                        'This is a partial preview.',
                      ),
                    ),
                  ],
                ],
              ),
            );

  Widget _previewText(
    BuildContext context,
    String text, {
    ImgBuilder? imageBuilder,
  }) {
    if (widget.isAudio ||
        widget.extension == 'txt' ||
        widget.extension == 'json') {
      return _literalText(
        context,
        text,
        widget.extension!,
        textStyle: KnowledgeBaseStyle.of(context).readingBody,
      );
    }
    if (!_showChunks && _spreadsheetTypes.contains(widget.extension)) {
      final table = _parsedSheet(context, text);
      if (table != null) return table;
    }
    return knowledgeBaseMarkdown(context, text, imageBuilder: imageBuilder);
  }

  Widget _modeButton(BuildContext context, String label, bool chunks) {
    final selected = _showChunks == chunks;
    final style = KnowledgeBaseStyle.of(context);
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        onPressed: () => _selectMode(chunks),
        style: OutlinedButton.styleFrom(
          foregroundColor: selected
              ? (style.isDark ? const Color(0xFF29150F) : Colors.white)
              : style.primary,
          backgroundColor: selected ? style.accent : style.surface,
          side: BorderSide(color: selected ? style.accent : style.border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          minimumSize: const Size(0, 30),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: style.label.copyWith(
            fontFamily: DefaultTextStyle.of(context).style.fontFamily,
          ),
        ),
        child: Text(label),
      ),
    );
  }

  Widget _chunkContent(
    BuildContext context,
    AsyncSnapshot<Map<String, dynamic>> snapshot,
  ) {
    if (snapshot.connectionState == ConnectionState.waiting) {
      return _panel(context, const LinearProgressIndicator(minHeight: 2));
    }
    if (snapshot.hasError) {
      return _panel(
        context,
        _message(
          context,
          kbError(context, snapshot.error),
          retry: () => _loadPage(_page),
        ),
      );
    }
    final chunks = (snapshot.data?['chunks'] as List? ?? const [])
        .whereType<Map>()
        .where((chunk) => _text(chunk['content']) != null)
        .toList();
    final total = snapshot.data?['total'];
    final pageSize = snapshot.data?['page_size'];
    final hasNext = total is int && pageSize is int && _page * pageSize < total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (chunks.isEmpty)
          _panel(
            context,
            _message(
              context,
              widget.data['status'] == 'awaiting_sync'
                  ? kbText(context, '等待知识库同步', 'Awaiting sync')
                  : _showChunks
                      ? kbText(context, '暂无文本分块。', 'No text chunks yet.')
                      : kbText(
                          context,
                          '暂无文本预览。',
                          'No text preview available.',
                        ),
            ),
          )
        else if (_showChunks)
          for (final chunk in chunks)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _panel(
                context,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (chunk['index'] case final int index) ...[
                      _badge(
                        context,
                        kbText(
                          context,
                          '分块 ${index + 1}',
                          'Chunk ${index + 1}',
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    _chunkMarkdown(context, chunk),
                  ],
                ),
              ),
            )
        else
          _readingPanel(context, _parsedPreview(context, chunks)),
        if (_page > 1 || hasNext)
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AFIconButton(
                onPressed: _page > 1 ? () => _loadPage(_page - 1) : null,
                tooltip: kbText(context, '上一页', 'Previous page'),
                icon: const Icon(Icons.chevron_left),
              ),
              Text(kbText(context, '第 $_page 页', 'Page $_page')),
              AFIconButton(
                onPressed: hasNext ? () => _loadPage(_page + 1) : null,
                tooltip: kbText(context, '下一页', 'Next page'),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ],
    );
  }

  Widget _parsedPreview(BuildContext context, List<Map> chunks) {
    if (chunks.length == 1) return _chunkMarkdown(context, chunks.first);
    if (widget.isAudio ||
        widget.extension == null ||
        widget.extension == 'txt') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, chunk) in chunks.indexed) ...[
            if (i != 0) const SizedBox(height: 12),
            _chunkMarkdown(context, chunk),
          ],
        ],
      );
    }
    final text = _joinPreviewBlocks(chunks);
    return _previewText(
      context,
      text,
      imageBuilder: (url, attrs) => _imageInChunks(chunks, url, attrs),
    );
  }

  Widget _imageInChunks(List chunks, String url, Map<String, String> attrs) {
    for (final chunk in chunks.whereType<Map>()) {
      if (_text(chunk['content'])?.contains(url) == true) {
        return _referencedImage(_text(chunk['id']), url, attrs);
      }
    }
    return Text(attrs['alt'] ?? '');
  }

  Widget _chunkMarkdown(BuildContext context, Map chunk) {
    if (widget.isAudio &&
        (chunk['content'] as String).trim() ==
            '[No speech detected in audio file]') {
      return _message(
        context,
        kbText(context, '未检测到人声。', 'No speech detected.'),
      );
    }
    final id = _text(chunk['id']);
    return _previewText(
      context,
      chunk['content'] as String,
      imageBuilder: (url, attributes) => _referencedImage(id, url, attributes),
    );
  }

  Widget _referencedImage(
    String? id,
    String url,
    Map<String, String> attributes,
  ) {
    final label = attributes['alt'] ?? '';
    if (id == null ||
        !const {
          'resource',
          'storage',
          'local',
          'minio',
          'cos',
          'tos',
          's3',
          'oss',
          'ks3',
          'obs',
        }.contains(Uri.tryParse(url)?.scheme)) {
      return Text(label);
    }
    return _DocumentImage(
      key: ValueKey((id, url)),
      label: label,
      load: () => widget.loadImage(id, url),
    );
  }
}

class _DocumentImage extends StatefulWidget {
  const _DocumentImage({
    required super.key,
    required this.label,
    required this.load,
  });

  final String label;
  final Future<Uint8List> Function() load;

  @override
  State<_DocumentImage> createState() => _DocumentImageState();
}

class _DocumentImageState extends State<_DocumentImage> {
  late final _image = widget.load();

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
        future: _image,
        builder: (context, snapshot) {
          final fallback = Text(widget.label);
          final bytes = snapshot.data;
          return bytes == null
              ? fallback
              : Image.memory(
                  bytes,
                  fit: BoxFit.scaleDown,
                  cacheWidth: 1440,
                  semanticLabel: widget.label,
                  errorBuilder: (_, __, ___) => fallback,
                );
        },
      );
}

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

String _fileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}

(String?, Color?) _documentStatus(BuildContext context, String? status) =>
    switch (status) {
      'completed' || 'ready' => (
          kbText(context, '解析已完成', 'Parsed'),
          KnowledgeBaseStyle.of(context).accent,
        ),
      'pending' || 'queued' => (kbText(context, '等待解析', 'Queued'), null),
      'processing' || 'finalizing' => (kbText(context, '解析中', 'Parsing'), null),
      'awaiting_sync' => (kbText(context, '等待同步', 'Awaiting sync'), null),
      'failed' => (
          kbText(context, '解析失败', 'Parsing failed'),
          Theme.of(context).colorScheme.error,
        ),
      'draft' => (kbText(context, '草稿', 'Draft'), null),
      'cancelled' => (kbText(context, '已取消', 'Cancelled'), null),
      'deleting' => (kbText(context, '删除中', 'Deleting'), null),
      _ => (null, null),
    };

Widget knowledgeDocumentSection(
  BuildContext context,
  String title,
  Widget body, {
  Widget? count,
  bool dense = false,
  List<Widget> actions = const [],
}) {
  final style = KnowledgeBaseStyle.of(context);
  return Padding(
    padding: EdgeInsets.only(bottom: dense ? 16 : 28),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(
          height: 1,
          color: style.border,
        ),
        SizedBox(height: dense ? 16 : 28),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 9,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: style.accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: const SizedBox(width: 3, height: 16),
                    ),
                    const SizedBox(width: 8),
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: style.body,
                      ),
                    ),
                  ],
                ),
                if (count != null) count,
              ],
            ),
            if (actions.isNotEmpty)
              Wrap(spacing: 7, runSpacing: 3, children: actions),
          ],
        ),
        SizedBox(height: dense ? 10 : 16),
        body,
      ],
    ),
  );
}

Widget _panel(
  BuildContext context,
  Widget child, {
  EdgeInsetsGeometry padding = const EdgeInsets.all(16),
}) {
  final style = KnowledgeBaseStyle.of(context);
  return Container(
    padding: padding,
    decoration: BoxDecoration(
      color: style.surface,
      border: Border.all(color: style.border),
      borderRadius: BorderRadius.circular(8),
    ),
    child: child,
  );
}

Widget _badge(BuildContext context, String text, {Color? color}) {
  final style = KnowledgeBaseStyle.of(context);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color?.withValues(alpha: 0.08) ?? style.fill,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: style.label.copyWith(color: color ?? style.primary),
    ),
  );
}

Widget _fact(BuildContext context, String label, Widget value) {
  final style = KnowledgeBaseStyle.of(context);
  return ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 34),
    child: Row(
      children: [
        Flexible(
          flex: 2,
          child: SizedBox(
            width: 97,
            child: Text(
              label,
              style: style.label,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          flex: 5,
          child: DefaultTextStyle.merge(
            style: style.label.copyWith(color: style.primary),
            child: value,
          ),
        ),
      ],
    ),
  );
}

Widget _message(BuildContext context, String text, {VoidCallback? retry}) {
  final message = Text(
    text,
    style: KnowledgeBaseStyle.of(context).label,
  );
  return retry == null
      ? message
      : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            message,
            TextButton(
              onPressed: retry,
              child: Text(kbText(context, '重试', 'Retry')),
            ),
          ],
        );
}

Widget knowledgeBaseMarkdown(
  BuildContext context,
  String text, {
  ImgBuilder? imageBuilder,
}) {
  final theme = AppFlowyTheme.of(context);
  final style = KnowledgeBaseStyle.of(context);
  return SelectionArea(
    child: MarkdownBlock(
      data: text,
      generator: knowledgeMarkdownGenerator,
      config: (style.isDark
              ? MarkdownConfig.darkConfig
              : MarkdownConfig.defaultConfig)
          .copy(
        configs: [
          PConfig(textStyle: style.readingBody),
          H1Config(
            style:
                style.title.copyWith(fontSize: 24, fontWeight: FontWeight.w600),
          ),
          H2Config(
            style:
                style.title.copyWith(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          H3Config(style: style.title.copyWith(fontWeight: FontWeight.w600)),
          const ListConfig(marginLeft: 22),
          TableConfig(
            defaultColumnWidth: _columnWidth,
            border: TableBorder.all(color: style.border),
            headerRowDecoration: BoxDecoration(color: style.fill),
            headPadding: _cellPadding,
            bodyPadding: _cellPadding,
            wrapper: (table) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: table,
            ),
          ),
          ImgConfig(
            builder: imageBuilder ??
                (_, attributes) => Text(attributes['alt'] ?? ''),
          ),
          LinkConfig(
            style: TextStyle(color: theme.textColorScheme.action),
            onTap: (value) async {
              final uri = Uri.tryParse(value);
              if (uri != null &&
                  uri.host.isNotEmpty &&
                  (uri.scheme == 'https' || uri.scheme == 'http')) {
                await launchUrl(uri);
              }
            },
          ),
        ],
      ),
    ),
  );
}
