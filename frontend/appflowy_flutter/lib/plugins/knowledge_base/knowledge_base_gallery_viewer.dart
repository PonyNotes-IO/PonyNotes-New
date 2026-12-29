import 'dart:ui' as ui;

import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

typedef GalleryAsset = Map<String, dynamic>;

class KnowledgeBaseGalleryViewer extends StatefulWidget {
  const KnowledgeBaseGalleryViewer({
    super.key,
    required this.images,
    required this.initialIndex,
    required this.load,
  });
  final List<GalleryAsset> images;
  final int initialIndex;
  final Future<Uint8List> Function(GalleryAsset) load;

  @override
  State<KnowledgeBaseGalleryViewer> createState() =>
      _KnowledgeBaseGalleryViewerState();
}

class _KnowledgeBaseGalleryViewerState
    extends State<KnowledgeBaseGalleryViewer> {
  static const _extent = 120.0;
  final _transform = TransformationController();
  late int _index = widget.initialIndex;
  late final _strip = ScrollController(
    initialScrollOffset: (_index > 3 ? _index - 3 : 0) * _extent,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _centerThumbnail(animate: false);
    });
  }

  late bool _info =
      _asset['document_id'] != null && MediaQuery.sizeOf(context).width >= 820;
  GalleryAsset get _asset => widget.images[_index];
  late Future<Uint8List> _bytes = widget.load(_asset);
  late Future<String> _size = _dimensions(_bytes);

  Future<String> _dimensions(Future<Uint8List> bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(await bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final result = '${descriptor.width} × ${descriptor.height}';
      descriptor.dispose();
      return result;
    } finally {
      buffer.dispose();
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    _strip.dispose();
    super.dispose();
  }

  void _select(int index) {
    if (index < 0 || index >= widget.images.length) return;
    setState(() {
      _index = index;
      _bytes = widget.load(_asset);
      _size = _dimensions(_bytes)..ignore();
      _transform.value = Matrix4.identity();
    });
    _centerThumbnail();
  }

  void _centerThumbnail({bool animate = true}) {
    if (_strip.hasClients) {
      final position = _strip.position;
      final target =
          8 + _index * _extent + (_extent - position.viewportDimension) / 2;
      if (!animate) {
        _strip.jumpTo(target.clamp(0.0, position.maxScrollExtent));
        return;
      }
      _strip.animateTo(
        target.clamp(0.0, position.maxScrollExtent),
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  }

  void _zoom(double factor, Size viewport) {
    final matrix = _transform.value;
    final scale = matrix.getMaxScaleOnAxis();
    final next = (scale * factor).clamp(1.0, 8.0);
    if (next == 1) {
      _transform.value = Matrix4.identity();
      return;
    }
    final center = viewport.center(Offset.zero);
    final point = _transform.toScene(center);
    _transform.value = Matrix4.identity()
      ..setEntry(0, 0, next)
      ..setEntry(1, 1, next)
      ..setEntry(
        0,
        3,
        (center.dx - point.dx * next).clamp(viewport.width * (1 - next), 0.0),
      )
      ..setEntry(
        1,
        3,
        (center.dy - point.dy * next).clamp(viewport.height * (1 - next), 0.0),
      );
  }

  String t(String zh, String en) => kbText(context, zh, en);

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 820;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _select(_index - 1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _select(_index + 1),
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.pop(context),
      },
      child: Focus(
        autofocus: true,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Material(
            color: const Color(0x80101318),
            child: SafeArea(
              child: Stack(
                children: [
                  Positioned.fill(
                    right: _info && !narrow ? 372 : 0,
                    child: _stage(),
                  ),
                  if (_info && narrow)
                    Positioned.fill(
                      child: GestureDetector(
                        onTap: () => setState(() => _info = false),
                        child: const ColoredBox(color: Colors.black38),
                      ),
                    ),
                  if (_info)
                    Positioned(
                      right: 10,
                      top: 10,
                      bottom: 10,
                      width: (MediaQuery.sizeOf(context).width - 20)
                          .clamp(0.0, 356.0),
                      child: _InfoPanel(
                        asset: _asset,
                        dimensions: _size,
                        onClose: () => setState(() => _info = false),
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

  Widget _stage() => LayoutBuilder(
        builder: (context, bounds) {
          final multiple = widget.images.length > 1;
          final thumbnails = multiple && bounds.maxHeight >= 280;
          final inset = bounds.maxWidth > 600 ? 60.0 : 0.0;
          final top = bounds.maxHeight > 400 ? 32.0 : 0.0;
          final viewport = Size(
            bounds.maxWidth - 2 * inset,
            (bounds.maxHeight - top - (thumbnails ? 152 : 60))
                .clamp(0.0, double.infinity),
          );
          return Column(
            children: [
              Expanded(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      top: top,
                      left: inset,
                      right: inset,
                      child: FutureBuilder<Uint8List>(
                        key: ValueKey(_bytes),
                        future: _bytes,
                        builder: (context, snapshot) {
                          if (snapshot.hasError) return _error(snapshot.error);
                          if (!snapshot.hasData) {
                            return const Center(
                              child: CircularProgressIndicator(
                                color: Colors.white,
                              ),
                            );
                          }
                          return InteractiveViewer(
                            key: ValueKey(_index),
                            transformationController: _transform,
                            maxScale: 8,
                            child: Image.memory(
                              snapshot.requireData,
                              fit: BoxFit.contain,
                              semanticLabel: _asset['title'] as String,
                              errorBuilder: (_, error, ___) => _error(error),
                            ),
                          );
                        },
                      ),
                    ),
                    if (_index > 0) _arrow(-1),
                    if (_index < widget.images.length - 1) _arrow(1),
                  ],
                ),
              ),
              SizedBox(
                height: 60,
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _control(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _button(
                                Icons.remove,
                                t('缩小', 'Zoom out'),
                                () => _zoom(0.8, viewport),
                              ),
                              ValueListenableBuilder<Matrix4>(
                                valueListenable: _transform,
                                builder: (_, value, __) => TextButton(
                                  style: TextButton.styleFrom(
                                    foregroundColor: Colors.white,
                                  ),
                                  onPressed: () => _zoom(0, viewport),
                                  child: Text(
                                    '${(value.getMaxScaleOnAxis() * 100).round()}%',
                                  ),
                                ),
                              ),
                              _button(
                                Icons.add,
                                t('放大', 'Zoom in'),
                                () => _zoom(1.25, viewport),
                              ),
                            ],
                          ),
                        ),
                        if (_asset['document_id'] != null) ...[
                          const SizedBox(width: 10),
                          _control(
                            _button(
                              _info ? Icons.info : Icons.info_outline,
                              t('图片信息', 'Image information'),
                              () => setState(() => _info = !_info),
                            ),
                          ),
                        ],
                        const SizedBox(width: 10),
                        _control(
                          _button(
                            Icons.close,
                            t('关闭', 'Close'),
                            () => Navigator.pop(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (thumbnails)
                SizedBox(
                  height: 92,
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(
                      dragDevices: ui.PointerDeviceKind.values.toSet(),
                    ),
                    child: ListView.builder(
                      controller: _strip,
                      scrollDirection: Axis.horizontal,
                      itemExtent: _extent,
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
                      itemCount: widget.images.length,
                      itemBuilder: (_, i) => _Thumbnail(
                        key: ValueKey(i),
                        bytes: i == _index
                            ? _bytes
                            : widget.load(widget.images[i]),
                        selected: i == _index,
                        label:
                            '${i + 1} / ${widget.images.length} · ${widget.images[i]['title']}',
                        onTap: () => _select(i),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      );

  Widget _error(Object? error) => Center(
        child: TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: Colors.white),
          onPressed: () => _select(_index),
          icon: const Icon(Icons.refresh),
          label: Text(
            error is KnowledgeBaseException
                ? kbError(context, error)
                : t('图片无法预览，重试', 'Image unavailable. Retry'),
          ),
        ),
      );

  Widget _arrow(int direction) => Align(
        alignment: direction < 0 ? Alignment.centerLeft : Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: _control(
            _button(
              direction < 0 ? Icons.chevron_left : Icons.chevron_right,
              direction < 0
                  ? t('上一张', 'Previous image')
                  : t('下一张', 'Next image'),
              () => _select(_index + direction),
            ),
          ),
        ),
      );

  Widget _control(Widget child) => Material(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(10),
        child: child,
      );
  Widget _button(IconData icon, String tooltip, VoidCallback action) =>
      AFIconButton(
        color: Colors.white,
        iconSize: 21,
        tooltip: tooltip,
        onPressed: action,
        icon: Icon(icon),
      );
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({
    super.key,
    required this.bytes,
    required this.selected,
    required this.label,
    required this.onTap,
  });
  final Future<Uint8List> bytes;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const missing = Icon(Icons.broken_image_outlined, color: Colors.white70);
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 5),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Colors.black26,
            borderRadius: BorderRadius.circular(10),
          ),
          foregroundDecoration: BoxDecoration(
            color: selected ? null : Colors.black38,
            border: selected ? Border.all(color: Colors.white, width: 2) : null,
            borderRadius: BorderRadius.circular(10),
          ),
          child: FutureBuilder<Uint8List>(
            future: bytes,
            builder: (_, snapshot) => snapshot.hasData
                ? Image.memory(
                    snapshot.requireData,
                    cacheWidth: 220,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => missing,
                  )
                : snapshot.hasError
                    ? missing
                    : const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}

class _InfoPanel extends StatelessWidget {
  const _InfoPanel({
    required this.asset,
    required this.dimensions,
    required this.onClose,
  });
  final GalleryAsset asset;
  final Future<String> dimensions;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    String t(String zh, String en) => kbText(context, zh, en);
    final caption = (asset['caption'] as String? ?? '').trim();
    final ocr = (asset['ocr_text'] as String? ?? '').trim();
    final created = DateTime.tryParse(asset['created_at'] as String? ?? '');
    final enabled = asset['is_enabled'] as bool?;
    Widget row(String label, Widget value) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 100, child: Text(label, style: style.label)),
              Expanded(child: value),
            ],
          ),
        );
    return Material(
      color: style.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: CustomScrollView(
        key: ValueKey(asset['id']),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            sliver: SliverList.list(
              children: [
                _Section(
                  title: t('图片描述', 'Description'),
                  copy: caption,
                  close: onClose,
                  child: SelectableText(
                    caption.isEmpty
                        ? t('暂无图片描述', 'No image description')
                        : caption,
                  ),
                ),
                _Section(
                  title: t('图示文字', 'Text in image'),
                  copy: ocr,
                  child: SelectableText(
                    ocr.isEmpty ? t('暂无识别文字', 'No recognized text') : ocr,
                  ),
                ),
              ],
            ),
          ),
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: _Section(
                  title: t('基本信息', 'Details'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      row(
                        t('来源文档', 'Source'),
                        SelectableText(
                          asset['title'] as String,
                          style: TextStyle(color: style.accent),
                        ),
                      ),
                      row(
                        t('尺寸', 'Dimensions'),
                        FutureBuilder<String>(
                          future: dimensions,
                          builder: (_, value) => Text(value.data ?? '—'),
                        ),
                      ),
                      if (enabled != null)
                        row(
                          t('状态', 'Status'),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: style.accent.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                enabled
                                    ? t('已启用', 'Enabled')
                                    : t('已停用', 'Disabled'),
                                style: TextStyle(color: style.accent),
                              ),
                            ),
                          ),
                        ),
                      if (created != null)
                        row(
                          t('创建时间', 'Created'),
                          Text(
                            DateFormat('yyyy/MM/dd HH:mm:ss')
                                .format(created.toLocal()),
                          ),
                        ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: style.secondary,
                        ),
                        onPressed: () => Navigator.pop(
                          context,
                          asset['document_id'] as String,
                        ),
                        icon: const Icon(Icons.description_outlined, size: 16),
                        label: Text(t('查看来源文档', 'Open source document')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatefulWidget {
  const _Section({
    required this.title,
    required this.child,
    this.copy = '',
    this.close,
  });
  final String title;
  final Widget child;
  final String copy;
  final VoidCallback? close;
  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  bool expanded = true;
  bool copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.copy));
    if (!mounted) return;
    setState(() => copied = true);
    await Future<void>.delayed(const Duration(seconds: 1));
    if (mounted) setState(() => copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: () => setState(() => expanded = !expanded),
                child: SizedBox(
                  height: 48,
                  child: Row(
                    children: [
                      Container(width: 3, height: 16, color: style.accent),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          widget.title,
                          style:
                              style.body.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Icon(
                        expanded ? Icons.expand_more : Icons.chevron_right,
                        size: 19,
                        color: style.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (widget.copy.isNotEmpty)
              AFIconButton(
                tooltip: kbText(
                  context,
                  '复制${widget.title}',
                  'Copy ${widget.title}',
                ),
                onPressed: _copy,
                icon: Icon(
                  copied ? Icons.check : Icons.copy_outlined,
                  size: 16,
                  color: copied ? style.accent : style.secondary,
                ),
              ),
            if (widget.close != null)
              AFIconButton(
                tooltip: kbText(context, '收起信息', 'Hide information'),
                onPressed: widget.close,
                icon: Icon(Icons.last_page, size: 20, color: style.secondary),
              ),
          ],
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: DefaultTextStyle.merge(
              style: style.label.copyWith(color: style.primary, height: 1.55),
              child: widget.child,
            ),
          ),
        Divider(height: 1, color: style.border),
      ],
    );
  }
}
