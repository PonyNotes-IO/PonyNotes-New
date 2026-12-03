import 'dart:typed_data';

import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

class KnowledgeBaseGallery extends StatefulWidget {
  const KnowledgeBaseGallery({
    super.key,
    required this.base,
    required this.service,
    required this.onOpenDocument,
  });

  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final ValueChanged<Map<String, dynamic>> onOpenDocument;

  @override
  State<KnowledgeBaseGallery> createState() => _KnowledgeBaseGalleryState();
}

class _KnowledgeBaseGalleryState extends State<KnowledgeBaseGallery> {
  final _pages = <Map<String, dynamic>>[{}];
  late Future<Map<String, dynamic>> _gallery = _load();

  Future<Map<String, dynamic>> _load() => widget.service.post('gallery', {
        ...widget.base.target,
        ..._pages.last,
      });

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
        future: _gallery,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snapshot.data;
          final images =
              (data?['images'] as List? ?? []).cast<Map<String, dynamic>>();
          final next = data?['next'] as Map<String, dynamic>?;
          final empty = snapshot.hasError
              ? kbError(context, snapshot.error)
              : data?['status'] == 'awaiting_sync'
                  ? kbText(context, '等待知识库同步', 'Awaiting sync')
                  : next != null || _pages.length > 1
                      ? kbText(context, '本页暂无可预览的图片', 'No images on this page')
                      : kbText(
                          context,
                          '暂无已解析的图片',
                          'No extracted images yet',
                        );
          return Column(
            children: [
              Expanded(
                child: images.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.collections_outlined, size: 32),
                              const SizedBox(height: 12),
                              Text(empty, textAlign: TextAlign.center),
                              if (snapshot.hasError)
                                TextButton(
                                  onPressed: () => setState(() {
                                    _gallery = _load();
                                  }),
                                  child: Text(kbText(context, '重试', 'Retry')),
                                ),
                            ],
                          ),
                        ),
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 232,
                          mainAxisExtent: 174,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 12,
                        ),
                        itemCount: images.length,
                        itemBuilder: (context, index) {
                          final image = images[index];
                          return _GalleryTile(
                            key: ValueKey(image['id']),
                            image: image,
                            load: () => widget.service.galleryImage(
                              widget.base,
                              image['document_id'] as String,
                              image['id'] as String,
                            ),
                            onOpenDocument: () => widget.onOpenDocument({
                              'id': image['document_id'],
                              'title': image['title'],
                            }),
                          );
                        },
                      ),
              ),
              if (_pages.length > 1 || next != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: kbText(context, '上一页', 'Previous page'),
                        icon: const Icon(Icons.chevron_left),
                        onPressed: _pages.length == 1
                            ? null
                            : () => setState(() {
                                  _pages.removeLast();
                                  _gallery = _load();
                                }),
                      ),
                      Text('${_pages.length}'),
                      IconButton(
                        tooltip: kbText(context, '下一页', 'Next page'),
                        icon: const Icon(Icons.chevron_right),
                        onPressed: next == null
                            ? null
                            : () => setState(() {
                                  _pages.add(next);
                                  _gallery = _load();
                                }),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      );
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
              if (_caption.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(
                    _caption,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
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
    final theme = AppFlowyTheme.of(context);
    return Material(
      color: theme.surfaceColorScheme.layer01,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(10),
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
              Expanded(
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
                              fit: BoxFit.cover,
                              cacheWidth: 480,
                              semanticLabel:
                                  _caption.isEmpty ? _title : _caption,
                              errorBuilder: (_, __, ___) =>
                                  _unavailable(context, null),
                            ),
                ),
              ),
              InkWell(
                onTap: widget.onOpenDocument,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
                  child: Text(
                    _title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
