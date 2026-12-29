part of 'knowledge_base_document_detail.dart';

const _markdownExtensions = {'md', 'markdown', 'mdown', 'mkd'};
const _tiffExtensions = {'tif', 'tiff'};

// Macro-enabled packages use the same static OOXML parts. Never execute macros.
String? _officeLayout(String? extension) => switch (extension) {
      'docm' => 'docx',
      'xlsm' => 'xlsx',
      'pptm' => 'pptx',
      _ => extension,
    };

int? _knowledgePreviewLimit(String? extension) {
  if (extension == 'csv' || extension == 'tsv') return delimitedPreviewLimit;
  if (_markdownExtensions.contains(extension) ||
      artifactTextExtensions.contains('.$extension') ||
      artifactHtmlExtensions.contains('.$extension')) {
    return 512 * 1024;
  }
  if (extension == 'epub' ||
      artifactOfficeExtensions.contains('.${_officeLayout(extension)}')) {
    return officePreviewLimit;
  }
  if (extension == 'pdf' ||
      _tiffExtensions.contains(extension) ||
      artifactImageExtensions.contains('.$extension')) {
    return 32 * 1024 * 1024;
  }
  return null;
}

Uint8List _tiffPreview(Uint8List bytes) {
  final decoder = img.TiffDecoder();
  final info = decoder.startDecode(bytes);
  if (info == null || info.width * info.height > 16000000) {
    throw const FormatException('Unsupported TIFF size');
  }
  final frame = decoder.decodeFrame(0);
  if (frame == null) throw const FormatException('Invalid TIFF');
  return img.encodePng(frame, level: 1);
}

String _previewHtml(Uint8List bytes) =>
    sanitizeArtifactHtml(decodeArtifactText(bytes, allowMalformed: false));

Future<Uint8List> _loadPreview(
  Future<Uint8List> Function() load,
  String extension,
) async {
  final bytes = await load();
  if (bytes.isEmpty || bytes.length > _knowledgePreviewLimit(extension)!) {
    return bytes;
  }
  if (_tiffExtensions.contains(extension)) return compute(_tiffPreview, bytes);
  if (extension == 'epub') {
    return utf8.encode(await compute(extractOfficeArtifact, (bytes, '.epub')));
  }
  if (artifactHtmlExtensions.contains('.$extension')) {
    return utf8.encode(await compute(_previewHtml, bytes));
  }
  return bytes;
}

Widget _literalText(
  BuildContext context,
  String text,
  String extension, {
  TextStyle? textStyle,
}) {
  final body = KnowledgeBaseStyle.of(context).body;
  final json = extension == 'json';
  final prose =
      extension == 'txt' || KnowledgeAudioPlayer.extensions.contains(extension);
  final contentStyle = textStyle ??
      (prose
          ? body.copyWith(height: 1.7)
          : body.copyWith(fontSize: 14, height: 1.55));
  final content = Text(
    json ? formatArtifactJson(text) : text,
    softWrap: !json,
    style: prose
        ? contentStyle
        : contentStyle.copyWith(
            fontFamily: 'RobotoMono',
            fontFamilyFallback: [
              if (DefaultTextStyle.of(context).style.fontFamily
                  case final font?)
                font,
              ...?platformFontFamilyFallback,
            ],
          ),
  );
  return SelectionArea(
    child: json
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: content,
          )
        : content,
  );
}

Widget _readingPanel(BuildContext context, Widget child) => _panel(
      context,
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    );

const _columnWidth = MinColumnWidth(
  FixedColumnWidth(280),
  MaxColumnWidth(FixedColumnWidth(72), IntrinsicColumnWidth()),
);
const _cellPadding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
const _spreadsheetTypes = {'xls', 'xlsx', 'xlsm', 'ods', 'csv', 'tsv'};

// DocReader emits one line per row, e.g. "A: 001,B: 1,200".
Widget? _parsedSheet(BuildContext context, String text) {
  final rows = <Map<String, String>>[];
  final headers = <String>{};
  final column = RegExp('(?:^|,)([A-Z]{1,3}): ');
  for (final line in const LineSplitter().convert(text)) {
    if (line.trim().isEmpty) continue;
    final keys = column.allMatches(line).take(41).toList();
    if (keys.isEmpty || keys.first.start != 0) return null;
    final row = <String, String>{};
    for (final (i, key) in keys.indexed) {
      final name = key[1]!;
      if (row.containsKey(name)) return null;
      final end = i + 1 < keys.length ? keys[i + 1].start : line.length;
      row[name] = line.substring(key.end, end);
      headers.add(name);
    }
    if (headers.length > 40 || rows.length >= 120) return null;
    rows.add(row);
  }
  if (headers.length < 2) return null;
  final names = headers.toList()
    ..sort(
      (a, b) =>
          a.length == b.length ? a.compareTo(b) : a.length.compareTo(b.length),
    );
  final style = KnowledgeBaseStyle.of(context);
  return LayoutBuilder(
    builder: (context, constraints) {
      final width = (constraints.maxWidth - 1 - 72 * (names.length - 1))
          .clamp(160.0, 280.0);
      return SelectionArea(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            border: TableBorder.all(color: style.border),
            defaultColumnWidth:
                MinColumnWidth(FixedColumnWidth(width), _columnWidth),
            children: [
              for (final row in [null, ...rows])
                TableRow(
                  decoration:
                      row == null ? BoxDecoration(color: style.fill) : null,
                  children: [
                    for (final name in names)
                      Padding(
                        padding: _cellPadding,
                        child: Text(
                          row == null ? name : row[name] ?? '',
                          style: style.label.copyWith(
                            color: style.primary,
                            fontWeight: row == null
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      );
    },
  );
}

String _joinPreviewBlocks(List<Map> chunks) {
  final output = StringBuffer();
  var previous = '';
  final list = RegExp(r'^\s*(?:[-*+]|\d+\.)\s');
  for (final chunk in chunks) {
    final block = chunk['content'] as String;
    if (previous.isNotEmpty) {
      final continuation = (previous.trimRight().endsWith('|') &&
              block.trimLeft().startsWith('|')) ||
          list.hasMatch(block);
      if (!previous.endsWith('\n') && !block.startsWith('\n')) output.writeln();
      if (!continuation &&
          !previous.endsWith('\n\n') &&
          !block.startsWith('\n')) {
        output.writeln();
      }
    }
    output.write(block);
    previous = block;
  }
  return output.toString();
}

double _previewHeight(BuildContext context) =>
    (MediaQuery.sizeOf(context).height * .72).clamp(320.0, 900.0);

Widget _documentWheelRegion(Widget child) => Listener(
      behavior: HitTestBehavior.opaque,
      onPointerSignal: (event) {
        // Inner scrollables get first choice. PDF and WebView handle the wheel directly.
        if (event is PointerScrollEvent) {
          GestureBinding.instance.pointerSignalResolver.register(event, (_) {});
        }
      },
      child: child,
    );

Widget _scrollingDocument(BuildContext context, Widget child) =>
    _documentWheelRegion(
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: _previewHeight(context)),
        child: SingleChildScrollView(primary: false, child: child),
      ),
    );

class KnowledgeFilePreview extends StatefulWidget {
  const KnowledgeFilePreview({
    super.key,
    required this.name,
    required this.extension,
    required this.size,
    required this.load,
    this.fallback = const SizedBox.shrink(),
    this.referencedImage,
    this.literalTextStyle,
  });
  final String? name;
  final String extension;
  final int? size;
  final Future<Uint8List> Function() load;
  final Widget fallback;
  final ImgBuilder? referencedImage;
  final TextStyle? literalTextStyle;
  @override
  State<KnowledgeFilePreview> createState() => _KnowledgeFilePreviewState();
}

class _KnowledgeFilePreviewState extends State<KnowledgeFilePreview> {
  Future<Uint8List>? _original;
  late final _pdfController = PdfViewerController();

  @override
  Widget build(BuildContext context) {
    final extension = widget.extension;
    if (KnowledgeAudioPlayer.extensions.contains(extension)) {
      // Audio is buffered in memory; cloud attachments can be several GB.
      if ((widget.size ?? 0) > 50 * 1024 * 1024) {
        return _message(
          context,
          kbText(
            context,
            '文件较大，请下载原文件查看。',
            'Download this large file to view it.',
          ),
        );
      }
      return KnowledgeAudioPlayer(extension: extension, load: widget.load);
    }
    if (_knowledgePreviewLimit(extension) == null) {
      return _message(
        context,
        kbText(
          context,
          '此格式暂不支持预览，请下载原文件查看。',
          'Download the original to view this format.',
        ),
      );
    }
    return _KnowledgeFilePreview(
      name: widget.name,
      extension: extension,
      size: widget.size,
      load: () => _original ??= _loadPreview(widget.load, extension),
      pdfController: extension == 'pdf' ? _pdfController : null,
      retry: () => setState(() => _original = null),
      fallback: widget.fallback,
      referencedImage:
          widget.referencedImage ?? (_, attrs) => Text(attrs['alt'] ?? ''),
      literalTextStyle: widget.literalTextStyle,
    );
  }
}

class _KnowledgeFilePreview extends StatelessWidget {
  const _KnowledgeFilePreview({
    required this.name,
    required this.extension,
    required this.size,
    required this.load,
    required this.pdfController,
    required this.retry,
    required this.fallback,
    required this.referencedImage,
    required this.literalTextStyle,
  });

  final String? name;
  final String extension;
  final int? size;
  final Future<Uint8List> Function() load;
  final PdfViewerController? pdfController;
  final VoidCallback retry;
  final Widget fallback;
  final ImgBuilder referencedImage;
  final TextStyle? literalTextStyle;

  Widget _alternative(BuildContext context, {bool large = false}) =>
      _scrollingDocument(
        context,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _message(
              context,
              large
                  ? kbText(
                      context,
                      '文件较大，请下载原文件查看。',
                      'Download this large file to view it.',
                    )
                  : kbText(
                      context,
                      '无法预览原文件。',
                      'Original preview unavailable.',
                    ),
              retry: large ? null : retry,
            ),
            const SizedBox(height: 8),
            fallback,
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final limit = _knowledgePreviewLimit(extension)!;
    if ((size ?? 0) > limit) return _alternative(context, large: true);
    return FutureBuilder<Uint8List>(
      future: load(),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final bytes = snapshot.data;
        if (bytes == null || bytes.isEmpty) return _alternative(context);
        if (bytes.length > limit) return _alternative(context, large: true);
        final height = _previewHeight(context);
        if (extension == 'epub' ||
            artifactHtmlExtensions.contains('.$extension')) {
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: _documentWheelRegion(
              ArtifactRichPreview(html: utf8.decode(bytes)),
            ),
          );
        }
        if (_markdownExtensions.contains(extension) ||
            (artifactTextExtensions.contains('.$extension') &&
                extension != 'csv' &&
                extension != 'tsv')) {
          try {
            final text = decodeArtifactText(bytes, allowMalformed: false);
            if (text.trim().isEmpty) return _alternative(context);
            final body = _markdownExtensions.contains(extension)
                ? knowledgeBaseMarkdown(
                    context,
                    text,
                    imageBuilder: _inlineImage,
                  )
                : _literalText(
                    context,
                    text,
                    extension,
                    textStyle: literalTextStyle,
                  );
            return _scrollingDocument(context, _readingPanel(context, body));
          } on FormatException {
            return _alternative(context);
          }
        }
        if (_tiffExtensions.contains(extension) ||
            artifactImageExtensions.contains('.$extension')) {
          final image = Image(
            image: ResizeImage(
              MemoryImage(bytes),
              width: 2048,
              height: 2048,
              policy: ResizeImagePolicy.fit,
            ),
            fit: BoxFit.scaleDown,
            semanticLabel: name,
            errorBuilder: (_, __, ___) => _alternative(context),
            frameBuilder: (_, child, frame, __) => frame == null
                ? const LinearProgressIndicator()
                : GestureDetector(
                    onTap: () => showDialog<void>(
                      context: context,
                      useSafeArea: false,
                      barrierColor: Colors.black54,
                      builder: (_) => KnowledgeBaseGalleryViewer(
                        images: [
                          {'title': name ?? extension.toUpperCase()},
                        ],
                        initialIndex: 0,
                        load: (_) async => bytes,
                      ),
                    ),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.zoomIn,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: height),
                          child: child,
                        ),
                      ),
                    ),
                  ),
          );
          if (!_tiffExtensions.contains(extension)) return image;
          return Column(
            children: [
              image,
              Text(
                kbText(context, 'TIFF · 首页预览', 'TIFF · First page'),
                style: KnowledgeBaseStyle.of(context).caption,
              ),
            ],
          );
        }
        final alternative = _alternative(context);
        return _documentWheelRegion(
          SizedBox(
            height: height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: extension == 'pdf'
                  ? _pdf(context, bytes, alternative)
                  : AgentOfficePreview.memory(
                      key: ObjectKey(bytes),
                      bytes: bytes,
                      extension: '.${_officeLayout(extension)}',
                      fallback: alternative,
                    ),
            ),
          ),
        );
      },
    );
  }

  Widget _pdf(BuildContext context, Uint8List bytes, Widget alternative) {
    final controller = pdfController!;
    return PdfViewer.data(
      bytes,
      sourceName: 'kb-${identityHashCode(bytes)}',
      controller: controller,
      params: PdfViewerParams(
        backgroundColor: KnowledgeBaseStyle.of(context).fill,
        pageDropShadow: const BoxShadow(color: Colors.black12, blurRadius: 3),
        calculateInitialZoom: (_, viewer, __, ___) =>
            viewer.viewSize.width / viewer.documentSize.width,
        viewerOverlayBuilder: (_, __, ___) => [
          PdfViewerScrollThumb(controller: controller),
          Positioned(
            left: 8,
            bottom: 8,
            child: Material(
              elevation: 2,
              borderRadius: BorderRadius.circular(8),
              child: Row(
                children: [
                  AFIconButton(
                    tooltip: kbText(context, '缩小', 'Zoom out'),
                    onPressed: controller.zoomDown,
                    icon: const Icon(Icons.remove, size: 18),
                  ),
                  AFIconButton(
                    tooltip: kbText(context, '适应页面', 'Fit page'),
                    onPressed: () => controller.setZoom(
                      controller.centerPosition,
                      controller.alternativeFitScale ?? controller.coverScale,
                    ),
                    icon: const Icon(Icons.fit_screen_outlined, size: 18),
                  ),
                  AFIconButton(
                    tooltip: kbText(context, '放大', 'Zoom in'),
                    onPressed: controller.zoomUp,
                    icon: const Icon(Icons.add, size: 18),
                  ),
                ],
              ),
            ),
          ),
        ],
        errorBannerBuilder: (_, __, ___, ____) => alternative,
      ),
    );
  }

  Widget _inlineImage(String url, Map<String, String> attributes) {
    final alt = Text(attributes['alt'] ?? '');
    if (!url.startsWith('data:image/')) return referencedImage(url, attributes);
    try {
      final data = UriData.parse(url);
      if (data.isBase64) {
        return Image.memory(
          data.contentAsBytes(),
          fit: BoxFit.scaleDown,
          errorBuilder: (_, __, ___) => alt,
        );
      }
    } on FormatException {
      return alt;
    }
    return alt;
  }
}
