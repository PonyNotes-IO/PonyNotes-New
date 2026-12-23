import 'dart:math' as math;

import 'package:appflowy/plugins/document/presentation/editor_plugins/image/multi_image_block_component/layouts/photo_gallery_browser.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/multi_image_block_component/layouts/photo_gallery_grid.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/simple_table/simple_table_style.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

class PublishedSimpleTable extends StatelessWidget {
  const PublishedSimpleTable({super.key, required this.snapshot, this.asset});

  final Map<String, dynamic> snapshot;
  final Widget? Function(Object?)? asset;

  @override
  Widget build(BuildContext context) {
    final rows = _list(snapshot['rows']);
    final widths = _list(snapshot['widths']);
    var columns = 0;
    for (final row in rows) {
      columns = math.max(columns, _list(row).length);
    }
    if (columns == 0) return const Center(child: Text('表格暂无单元格'));

    return SingleChildScrollView(
      primary: false,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth:
              const FixedColumnWidth(simpleTableDefaultColumnWidth),
          columnWidths: {
            for (var i = 0; i < math.min(columns, widths.length); i++)
              if (widths[i] is num && (widths[i] as num) > 0)
                i: FixedColumnWidth((widths[i] as num).toDouble()),
          },
          border: TableBorder.all(color: simpleTableLineColor(context)),
          children: [
            for (final row in rows.whereType<List>())
              TableRow(
                children: [
                  for (var i = 0; i < columns; i++)
                    _PublishedTableCell(
                      asset: asset,
                      data: i < row.length && row[i] is Map<String, dynamic>
                          ? row[i] as Map<String, dynamic>
                          : const {},
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _PublishedTableCell extends StatefulWidget {
  const _PublishedTableCell({required this.data, required this.asset});

  final Map<String, dynamic> data;
  final Widget? Function(Object?)? asset;

  @override
  State<_PublishedTableCell> createState() => _PublishedTableCellState();
}

class _PublishedTableCellState extends State<_PublishedTableCell> {
  final _recognizers = <Uri, TapGestureRecognizer>{};

  @override
  void didUpdateWidget(covariant _PublishedTableCell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.data != oldWidget.data) _disposeRecognizers();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers.values) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final colors = Theme.of(context).colorScheme;
    final header = data['header'] == true;
    final attachment = widget.asset?.call(data['assets']);
    final runs = _list(data['runs']);
    final text = Text.rich(
      TextSpan(
        children: [
          for (final run in runs.whereType<Map>())
            if (run['text'] is String) _span(run, colors.primary),
        ],
      ),
      textAlign: switch (data['align']) {
        'center' => TextAlign.center,
        'right' => TextAlign.right,
        _ => TextAlign.left,
      },
      style: TextStyle(
        color: _cssColor(data['color']),
        fontWeight: header || data['bold'] == true ? FontWeight.bold : null,
      ),
    );
    return Semantics(
      header: header,
      child: Container(
        color: _cssColor(data['background']) ??
            (header ? colors.onSurface.withAlpha(14) : null),
        constraints:
            const BoxConstraints(minHeight: simpleTableDefaultRowHeight),
        padding: simpleTableDesktopCellPadding,
        child: attachment == null
            ? text
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [if (runs.isNotEmpty) text, attachment],
              ),
      ),
    );
  }

  TextSpan _span(Map run, Color linkColor) {
    final link = approvedPublishedLink(run['href']);
    return TextSpan(
      text: run['text'] as String,
      style: TextStyle(
        color: link == null ? null : linkColor,
        fontWeight: run['bold'] == true ? FontWeight.bold : null,
        fontStyle: run['italic'] == true ? FontStyle.italic : null,
        fontFamily: run['code'] == true ? 'monospace' : null,
        decoration: TextDecoration.combine([
          if (link != null || run['underline'] == true)
            TextDecoration.underline,
          if (run['strike'] == true) TextDecoration.lineThrough,
        ]),
      ),
      recognizer: link == null
          ? null
          : _recognizers.putIfAbsent(
              link,
              () => TapGestureRecognizer()..onTap = () => launchUrl(link),
            ),
    );
  }
}

class PublishedPhotoGallery extends StatelessWidget {
  const PublishedPhotoGallery({
    super.key,
    required this.snapshot,
    required this.asset,
    this.thumbnail,
  });

  final Map<String, dynamic> snapshot;
  final Widget? Function(Object?) asset;
  final Widget? Function(Object?)? thumbnail;

  @override
  Widget build(BuildContext context) {
    final photos = _list(snapshot['photos']);
    if (photos.isEmpty) return const Center(child: Text('图片库暂无图片'));

    Widget photo(int index, {bool preview = false}) {
      final descriptor = photos[index];
      final image = (preview ? thumbnail ?? asset : asset)(descriptor);
      if (image != null) return ClipRect(child: image);
      final name = descriptor is Map ? descriptor['name'] : null;
      return Center(
        child: Text(
          name is String && name.isNotEmpty ? name : '图片不可用',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
        ),
      );
    }

    if (snapshot['gallery_layout'] == 1) {
      return SingleChildScrollView(
        primary: false,
        child: PhotoGalleryGrid(count: photos.length, buildPhoto: photo),
      );
    }
    return PhotoGalleryBrowser(
      key: ValueKey(photos.length),
      count: photos.length,
      buildPhoto: photo,
      buildThumbnail: (index) => ExcludeFocus(
        child: IgnorePointer(child: photo(index, preview: true)),
      ),
    );
  }
}

List<dynamic> _list(Object? value) => value is List ? value : const [];

final _cssHex = RegExp(r'^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$');

Color? _cssColor(Object? value) {
  if (value is! String || !_cssHex.hasMatch(value)) return null;
  final bits = int.parse(value.substring(1), radix: 16);
  return Color(
    value.length == 7
        ? 0xff000000 | bits
        : ((bits & 0xff) << 24) | (bits >>> 8),
  );
}

Uri? approvedPublishedLink(Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value);
  if (uri == null) return null;
  if (!uri.hasScheme && !uri.hasAuthority &&
      (value.startsWith('/') || value.startsWith('#'))) {
    final base = Uri.base;
    if (base.scheme != 'https' && base.scheme != 'http') return null;
    final resolved = base.resolveUri(uri);
    return resolved.origin == base.origin ? resolved : null;
  }
  return switch (uri.scheme) {
    'http' || 'https' when uri.host.isNotEmpty => uri,
    'mailto' when uri.path.isNotEmpty && !uri.hasAuthority => uri,
    _ => null,
  };
}
