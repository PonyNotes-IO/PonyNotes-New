import 'dart:typed_data';

import 'package:appflowy/plugins/knowledge_base/knowledge_base_contents.dart'
    show KnowledgeBaseSearchField;
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

class KnowledgeBaseGallery extends StatefulWidget {
  const KnowledgeBaseGallery({
    super.key,
    required this.base,
    required this.firstPage,
    required this.service,
    required this.onOpenDocument,
  });

  final KnowledgeBase base;
  final Future<Map<String, dynamic>> firstPage;
  final KnowledgeBaseService service;
  final ValueChanged<String> onOpenDocument;

  @override
  State<KnowledgeBaseGallery> createState() => _KnowledgeBaseGalleryState();
}

class _KnowledgeBaseGalleryState extends State<KnowledgeBaseGallery> {
  final _images = <String, Map<String, dynamic>>{};
  final _documents = <String, String>{};
  Map<String, dynamic>? _next;
  Object? _error;
  bool _syncing = false;
  bool _loading = true;
  String _query = '';
  String? _document;
  int _captionFilter = 0;
  bool _sortByName = false;

  @override
  void initState() {
    super.initState();
    _load(widget.firstPage);
  }

  Future<void> _load([Future<Map<String, dynamic>>? firstPage]) async {
    try {
      // ponytail: index captions locally for whole-library filters. Move filtering
      // to the gallery API if metadata paging dominates large-library loads.
      do {
        final data = await (firstPage ??
            widget.service.post('gallery', {
              ...widget.base.target,
              ...?_next,
            }));
        if (!mounted) return;
        firstPage = null;
        final images =
            (data['images'] as List? ?? []).cast<Map<String, dynamic>>();
        setState(() {
          for (final image in images) {
            _images[image['id'] as String] = image;
            _documents[image['document_id'] as String] =
                image['title'] as String;
          }
          _next = data['next'] as Map<String, dynamic>?;
          _loading = _next != null;
          _syncing = data['status'] == 'awaiting_sync';
        });
      } while (_next != null);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (error is KnowledgeBaseException &&
            const {401, 403, 404}.contains(error.status)) {
          _images.clear();
          _documents.clear();
          _document = null;
          _next = null;
        }
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final images = _images.values.where((image) {
      final title = image['title'] as String;
      final caption = image['caption'] as String;
      return (_document == null || image['document_id'] == _document) &&
          (_captionFilter == 0 ||
              caption.trim().isNotEmpty == (_captionFilter == 1)) &&
          (caption.toLowerCase().contains(_query) ||
              (image['ocr_text'] as String? ?? '')
                  .toLowerCase()
                  .contains(_query) ||
              title.toLowerCase().contains(_query));
    }).toList();
    if (_sortByName) {
      images.sort(
        (a, b) => (a['title'] as String).compareTo(b['title'] as String),
      );
    }
    final count = images.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: kbText(context, '全部图片', 'All images'),
                      style: style.body,
                    ),
                    TextSpan(
                      text: _loading
                          ? kbText(
                              context,
                              '   已加载 $count 张',
                              '   $count loaded',
                            )
                          : kbText(
                              context,
                              '   共 $count 张',
                              '   $count images',
                            ),
                      style: style.label,
                    ),
                  ],
                ),
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  SizedBox(
                    width: 216,
                    child: KnowledgeBaseSearchField(
                      hint: kbText(
                        context,
                        '搜索描述、识别文字或文件名',
                        'Search captions, OCR or files',
                      ),
                      onChanged: (text) =>
                          setState(() => _query = text.trim().toLowerCase()),
                    ),
                  ),
                  _menu<String>(
                    Icons.description_outlined,
                    _documents[_document] ??
                        kbText(context, '按文档', 'By document'),
                    {
                      '': kbText(context, '全部文档', 'All documents'),
                      ..._documents,
                    },
                    _document ?? '',
                    (value) => setState(
                      () => _document = value.isEmpty ? null : value,
                    ),
                  ),
                  _menu<int>(
                    Icons.filter_alt_outlined,
                    kbText(context, '筛选', 'Filter'),
                    {
                      0: kbText(context, '全部图片', 'All images'),
                      1: kbText(context, '有描述', 'With caption'),
                      2: kbText(context, '无描述', 'Without caption'),
                    },
                    _captionFilter,
                    (value) => setState(() => _captionFilter = value),
                  ),
                  _menu<bool>(
                    Icons.sort,
                    _sortByName
                        ? kbText(context, '排序 · 文件名', 'Sort · File name')
                        : kbText(context, '默认排序', 'Default order'),
                    {
                      false: kbText(context, '默认排序', 'Default order'),
                      true: kbText(context, '文件名', 'File name'),
                    },
                    _sortByName,
                    (value) => setState(() => _sortByName = value),
                  ),
                ],
              ),
            ],
          ),
        ),
        Divider(height: 1, color: style.border),
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        if (_error != null)
          Center(
            child: TextButton.icon(
              icon: const Icon(Icons.refresh),
              label: Text(
                '${kbError(context, _error)}  ${kbText(context, '重试', 'Retry')}',
              ),
              onPressed: () {
                setState(() {
                  _error = null;
                  _loading = true;
                });
                _load();
              },
            ),
          ),
        Expanded(
          child: images.isEmpty
              ? Center(
                  child: _loading || _error != null
                      ? const SizedBox.shrink()
                      : Text(
                          _syncing
                              ? kbText(context, '等待知识库同步', 'Awaiting sync')
                              : _images.isEmpty
                                  ? kbText(
                                      context,
                                      '此知识库暂无已解析的图片',
                                      'No extracted images in this library yet',
                                    )
                                  : kbText(
                                      context,
                                      '没有匹配的图片',
                                      'No matching images',
                                    ),
                        ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) => MasonryGridView.count(
                    padding: const EdgeInsets.all(16),
                    crossAxisCount: ((constraints.maxWidth - 16) / 200)
                        .round()
                        .clamp(1, 20),
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                    itemCount: images.length,
                    itemBuilder: (context, index) {
                      final image = images[index];
                      final document = image['document_id'] as String;
                      final id = image['id'] as String;
                      return _GalleryTile(
                        key: ValueKey((document, id)),
                        image: image,
                        load: () => widget.service
                            .galleryImage(widget.base, document, id),
                        onOpenDocument: () => widget.onOpenDocument(document),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _menu<T>(
    IconData icon,
    String label,
    Map<T, String> choices,
    T selected,
    ValueChanged<T> onSelected,
  ) {
    final style = KnowledgeBaseStyle.of(context);
    return PopupMenuButton<T>(
      tooltip: label,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final entry in choices.entries)
          CheckedPopupMenuItem<T>(
            value: entry.key,
            checked: entry.key == selected,
            child: Text(entry.value),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(maxWidth: 170),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(
          border: Border.all(color: style.border),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: style.secondary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style.label,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GalleryTile extends StatefulWidget {
  const _GalleryTile({
    super.key,
    required this.image,
    required this.load,
    required this.onOpenDocument,
  });

  final Map<String, dynamic> image;
  final Future<Uint8List> Function() load;
  final VoidCallback onOpenDocument;

  @override
  State<_GalleryTile> createState() => _GalleryTileState();
}

class _GalleryTileState extends State<_GalleryTile> {
  late Future<Uint8List> _image = widget.load();

  String get _title => widget.image['title'] as String;
  String get _caption => widget.image['caption'] as String;

  Future<void> _open(Uint8List bytes) async {
    final ocr = widget.image['ocr_text'] as String? ?? '';
    final openDocument = await showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800, maxHeight: 640),
          child: Column(
            children: [
              ListTile(
                title:
                    Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  tooltip: kbText(context, '关闭', 'Close'),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ),
              Expanded(
                child: InteractiveViewer(
                  maxScale: 5,
                  child: Center(
                    child: Image.memory(
                      bytes,
                      fit: BoxFit.contain,
                      semanticLabel: _caption.isEmpty ? _title : _caption,
                      errorBuilder: (_, __, ___) => _unavailable(context, null),
                    ),
                  ),
                ),
              ),
              if (_caption.isNotEmpty || ocr.isNotEmpty)
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_caption.isNotEmpty) SelectableText(_caption),
                        if (ocr.isNotEmpty) ...[
                          Text(kbText(context, '识别文字', 'Recognized text')),
                          SelectableText(ocr),
                        ],
                      ],
                    ),
                  ),
                ),
              TextButton.icon(
                onPressed: () => Navigator.pop(context, true),
                icon: const Icon(Icons.description_outlined, size: 16),
                label: Text(kbText(context, '查看来源文档', 'Open source document')),
              ),
            ],
          ),
        ),
      ),
    );
    if (openDocument == true && mounted) widget.onOpenDocument();
  }

  Widget _unavailable(BuildContext context, Object? error) {
    final status = error is KnowledgeBaseException ? error.status : null;
    final message = switch (status) {
      403 => kbError(context, error),
      413 => kbText(context, '图片过大', 'Image too large'),
      _ => kbText(context, '图片无法预览', 'Image unavailable'),
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(message, textAlign: TextAlign.center),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    return Material(
      color: style.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: style.border),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: FutureBuilder<Uint8List>(
        future: _image,
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          final busy = snapshot.connectionState != ConnectionState.done;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints:
                    const BoxConstraints(minHeight: 96, maxHeight: 400),
                child: InkWell(
                  onTap: busy
                      ? null
                      : bytes == null
                          ? () => setState(() {
                                _image = widget.load();
                              })
                          : () => _open(bytes),
                  child: busy
                      ? const Center(child: CircularProgressIndicator())
                      : bytes == null
                          ? _unavailable(context, snapshot.error)
                          : Image.memory(
                              bytes,
                              fit: BoxFit.contain,
                              cacheWidth: 480,
                              semanticLabel:
                                  _caption.isEmpty ? _title : _caption,
                              errorBuilder: (_, __, ___) =>
                                  _unavailable(context, null),
                            ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    InkWell(
                      onTap: bytes == null ? null : () => _open(bytes),
                      child: Text(
                        _caption.trim().isEmpty
                            ? kbText(
                                context,
                                '暂无图片描述',
                                'No image description',
                              )
                            : _caption,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: style.label.copyWith(color: style.primary),
                      ),
                    ),
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: widget.onOpenDocument,
                      child: Row(
                        children: [
                          Icon(
                            Icons.insert_drive_file_outlined,
                            color: style.muted,
                            size: 14,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Tooltip(
                              message: _title,
                              child: Text(
                                _title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: style.caption,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
