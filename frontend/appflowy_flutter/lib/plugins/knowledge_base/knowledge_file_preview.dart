part of 'knowledge_base_document_detail.dart';

const _markdownExtensions = {'md', 'markdown', 'mdown', 'mkd'};

int? _knowledgePreviewLimit(String? extension) {
  if (_markdownExtensions.contains(extension)) return 512 * 1024;
  if (artifactOfficeExtensions.contains('.$extension')) {
    return officePreviewLimit;
  }
  if (extension == 'pdf' || artifactImageExtensions.contains('.$extension')) {
    return 32 * 1024 * 1024;
  }
  return null;
}

class _KnowledgeFilePreview extends StatelessWidget {
  const _KnowledgeFilePreview({
    required this.extension,
    required this.size,
    required this.load,
    required this.retry,
    required this.fallback,
    required this.referencedImage,
  });

  final String extension;
  final int? size;
  final Future<Uint8List> Function() load;
  final VoidCallback retry;
  final Widget fallback;
  final ImgBuilder referencedImage;

  Widget _alternative(BuildContext context, {bool large = false}) => Column(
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
        if (_markdownExtensions.contains(extension)) {
          try {
            final text = utf8.decode(bytes);
            if (text.trim().isEmpty) return _alternative(context);
            return _panel(
              context,
              knowledgeBaseMarkdown(
                context,
                text,
                imageBuilder: _inlineImage,
              ),
            );
          } on FormatException {
            return _alternative(context);
          }
        }
        final height =
            (MediaQuery.sizeOf(context).height * .72).clamp(320.0, 900.0);
        if (artifactImageExtensions.contains('.$extension')) {
          return Image(
            image: ResizeImage(
              MemoryImage(bytes),
              width: 2048,
              height: 2048,
              policy: ResizeImagePolicy.fit,
            ),
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => _alternative(context),
            frameBuilder: (_, child, frame, __) => frame == null
                ? const LinearProgressIndicator()
                : GestureDetector(
                    onTap: () => showDialog<void>(
                      context: context,
                      builder: (context) => Dialog.fullscreen(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            InteractiveViewer(
                              maxScale: 8,
                              child: Image.memory(
                                bytes,
                                fit: BoxFit.contain,
                              ),
                            ),
                            const PositionedDirectional(
                              top: 12,
                              end: 12,
                              child: CloseButton(),
                            ),
                          ],
                        ),
                      ),
                    ),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.zoomIn,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: height),
                        child: child,
                      ),
                    ),
                  ),
          );
        }
        final alternative = SingleChildScrollView(child: _alternative(context));
        return SizedBox(
          height: height,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: extension == 'pdf'
                ? PdfViewer.data(
                    bytes,
                    sourceName: 'kb-${identityHashCode(bytes)}',
                    params: PdfViewerParams(
                      errorBannerBuilder: (_, __, ___, ____) => alternative,
                    ),
                  )
                : AgentOfficePreview.memory(
                    key: ObjectKey(bytes),
                    bytes: bytes,
                    extension: '.$extension',
                    fallback: alternative,
                  ),
          ),
        );
      },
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
          errorBuilder: (_, __, ___) => alt,
        );
      }
    } on FormatException {
      return alt;
    }
    return alt;
  }
}
