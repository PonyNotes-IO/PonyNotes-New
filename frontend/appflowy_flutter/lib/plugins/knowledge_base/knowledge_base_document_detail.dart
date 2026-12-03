import 'dart:convert';

import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:url_launcher/url_launcher.dart';

class KnowledgeBaseDocumentDetail extends StatelessWidget {
  const KnowledgeBaseDocumentDetail({
    super.key,
    required this.entry,
    required this.preview,
    required this.onBack,
    required this.onRefresh,
    required this.loadChunks,
  });

  final Map<String, dynamic> entry;
  final Future<Map<String, dynamic>>? preview;
  final VoidCallback onBack;
  final VoidCallback onRefresh;
  final Future<Map<String, dynamic>> Function(int page) loadChunks;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = constraints.maxWidth < 460 ? 16.0 : 28.0;
        final back = kbText(context, '返回', 'Back');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(inset - 8, 7, inset - 8, 0),
              child: Row(
                children: [
                  Tooltip(
                    message: back,
                    child: TextButton.icon(
                      onPressed: onBack,
                      icon: const Icon(Icons.arrow_back_rounded, size: 17),
                      label: Text(back),
                      style: TextButton.styleFrom(
                        foregroundColor: theme.textColorScheme.secondary,
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: onRefresh,
                    tooltip: kbText(context, '刷新详情', 'Refresh details'),
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                  ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<Map<String, dynamic>>(
                future: preview,
                builder: (context, snapshot) {
                  final ready =
                      snapshot.connectionState == ConnectionState.done;
                  final data = ready ? snapshot.data : null;
                  return SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(inset, 12, inset, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _heading(context, data),
                        if (!ready)
                          const Padding(
                            padding: EdgeInsets.only(top: 16),
                            child: LinearProgressIndicator(minHeight: 2),
                          )
                        else if (snapshot.hasError)
                          Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: _panel(
                              context,
                              _message(
                                context,
                                kbError(context, snapshot.error),
                                retry: onRefresh,
                              ),
                            ),
                          )
                        else
                          ..._sections(context, data ?? const {}),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _heading(BuildContext context, Map<String, dynamic>? data) {
    final theme = AppFlowyTheme.of(context);
    final accent = _accent(context);
    final title = _text(data?['title']) ?? entry['title'] as String;
    final tags = (data?['tags'] as List? ?? const []).whereType<String>();
    final type = _text(data?['type']) ?? entry['type'];
    final icon = entry['is_note'] == true
        ? Icons.note_outlined
        : switch (type) {
            'url' => Icons.language_outlined,
            'folder' => Icons.folder_outlined,
            _ => _fileType(data) == 'PDF'
                ? Icons.picture_as_pdf_outlined
                : Icons.description_outlined,
          };
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(10),
            ),
            child: SizedBox.square(
              dimension: 48,
              child: Icon(icon, color: accent, size: 27),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: SelectableText(
                    title,
                    style: TextStyle(
                      color: theme.textColorScheme.primary,
                      fontSize: 21,
                      height: 1.35,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [for (final tag in tags) _badge(context, tag)],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _sections(BuildContext context, Map<String, dynamic> data) {
    final status = _text(data['status']) ?? _text(entry['status']);
    final (statusLabel, statusColor) = _documentStatus(context, status);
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
                'folder' => kbText(context, '文件夹', 'Folder'),
                _ => kbText(context, '文档', 'Document'),
              });
    final metadata = data['custom_metadata'];
    final summary = _text(data['summary']);
    return [
      _section(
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
      if (data.containsKey('custom_metadata'))
        _section(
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
        _section(
          context,
          kbText(context, '摘要', 'Summary'),
          _panel(
            context,
            summary != null
                ? _markdown(context, summary)
                : _message(
                    context,
                    switch (data['summary_status']) {
                      'pending' ||
                      'processing' =>
                        kbText(context, '正在生成摘要…', 'Generating summary…'),
                      'failed' => kbText(
                          context,
                          '摘要生成失败。',
                          'Summary generation failed.',
                        ),
                      _ => kbText(context, '暂无摘要。', 'No summary yet.'),
                    },
                  ),
          ),
        ),
      _DocumentContent(data: data, loadChunks: loadChunks),
    ];
  }

  String? _fileType(Map<String, dynamic>? data) {
    if ((_text(data?['type']) ?? entry['type']) != 'file' ||
        entry['is_note'] == true) {
      return null;
    }
    final title = entry['title'] as String;
    return (_text(data?['file_type']) ??
            _text(entry['file_type']) ??
            RegExp(r'\.([a-zA-Z][a-zA-Z0-9]{0,7})$')
                .firstMatch(title)
                ?.group(1))
        ?.toUpperCase();
  }
}

class _DocumentContent extends StatefulWidget {
  const _DocumentContent({required this.data, required this.loadChunks});

  final Map<String, dynamic> data;
  final Future<Map<String, dynamic>> Function(int page) loadChunks;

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
          return _section(
            context,
            kbText(context, '文件内容', 'Document content'),
            _showChunks || _content == null
                ? _chunkContent(context, snapshot)
                : _panel(
                    context,
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _markdown(context, _content!),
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

  Widget _modeButton(BuildContext context, String label, bool chunks) {
    final selected = _showChunks == chunks;
    final accent = _accent(context);
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        onPressed: () => _selectMode(chunks),
        style: OutlinedButton.styleFrom(
          foregroundColor: selected
              ? accent
              : AppFlowyTheme.of(context).textColorScheme.secondary,
          backgroundColor: selected ? accent.withValues(alpha: 0.09) : null,
          side: BorderSide(
            color: selected
                ? accent.withValues(alpha: 0.35)
                : AppFlowyTheme.of(context).borderColorScheme.primary,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          minimumSize: const Size(0, 32),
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
                    _markdown(context, chunk['content'] as String),
                  ],
                ),
              ),
            )
        else
          _panel(
            context,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, chunk) in chunks.indexed) ...[
                  if (i != 0) const SizedBox(height: 12),
                  _markdown(context, chunk['content'] as String),
                ],
              ],
            ),
          ),
        if (_page > 1 || hasNext)
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                onPressed: _page > 1 ? () => _loadPage(_page - 1) : null,
                tooltip: kbText(context, '上一页', 'Previous page'),
                icon: const Icon(Icons.chevron_left),
              ),
              Text(kbText(context, '第 $_page 页', 'Page $_page')),
              IconButton(
                onPressed: hasNext ? () => _loadPage(_page + 1) : null,
                tooltip: kbText(context, '下一页', 'Next page'),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ],
    );
  }
}

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

Color _accent(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFF967A)
        : const Color(0xFFCD3D1B);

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
          _accent(context)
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

Widget _section(
  BuildContext context,
  String title,
  Widget body, {
  Widget? count,
  List<Widget> actions = const [],
}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Divider(
            height: 1,
            color: AppFlowyTheme.of(context).borderColorScheme.primary,
          ),
          const SizedBox(height: 19),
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
                          color: _accent(context),
                          borderRadius: BorderRadius.circular(2),
                        ),
                        child: const SizedBox(width: 3, height: 15),
                      ),
                      const SizedBox(width: 8),
                      Semantics(
                        header: true,
                        child: Text(
                          title,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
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
          const SizedBox(height: 11),
          body,
        ],
      ),
    );

Widget _panel(BuildContext context, Widget child) {
  final theme = AppFlowyTheme.of(context);
  return Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: theme.surfaceColorScheme.primary,
      border: Border.all(color: theme.borderColorScheme.primary),
      borderRadius: BorderRadius.circular(10),
    ),
    child: child,
  );
}

Widget _badge(BuildContext context, String text, {Color? color}) {
  final theme = AppFlowyTheme.of(context);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: color?.withValues(alpha: 0.09) ??
          theme.fillColorScheme.contentVisible,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: color ?? theme.textColorScheme.primary,
      ),
    ),
  );
}

Widget _fact(BuildContext context, String label, Widget value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            flex: 2,
            child: SizedBox(
              width: 92,
              child: Text(
                label,
                style: TextStyle(
                  color: AppFlowyTheme.of(context).textColorScheme.secondary,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(flex: 5, child: value),
        ],
      ),
    );

Widget _message(BuildContext context, String text, {VoidCallback? retry}) {
  final message = Text(
    text,
    style: TextStyle(
      fontSize: 13,
      color: AppFlowyTheme.of(context).textColorScheme.secondary,
    ),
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

Widget _markdown(BuildContext context, String text) {
  final theme = AppFlowyTheme.of(context);
  final dark = Theme.of(context).brightness == Brightness.dark;
  return MarkdownBlock(
    data: text,
    config:
        (dark ? MarkdownConfig.darkConfig : MarkdownConfig.defaultConfig).copy(
      configs: [
        PConfig(
          textStyle: TextStyle(
            color: theme.textColorScheme.primary,
            fontSize: 14,
            height: 1.65,
          ),
        ),
        ImgConfig(builder: (_, attributes) => Text(attributes['alt'] ?? '')),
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
  );
}
