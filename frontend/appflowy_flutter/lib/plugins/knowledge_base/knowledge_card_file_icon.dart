import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:flowy_svg/flowy_svg.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;

/// Adapts WeKnora's DocumentFileIcon to the desktop document card.
class KnowledgeCardFileIcon extends StatelessWidget {
  const KnowledgeCardFileIcon({
    super.key,
    required this.fileName,
    this.fileType,
    this.sourceType,
  });

  final String fileName;
  final String? fileType;
  final String? sourceType;

  static const _assets = 'assets/images/icons';
  static final _shortExtension = RegExp(r'^[a-z0-9]{1,4}$');

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final declared = fileType?.trim().toLowerCase() ?? '';
    final source = sourceType ?? (declared == 'manual' ? 'manual' : null);
    final suffix = declared.isEmpty || declared == 'manual'
        ? path.extension(fileName).toLowerCase()
        : declared;
    final extension = suffix.startsWith('.') ? suffix.substring(1) : suffix;
    final sourceBadge = switch (source) {
      'manual' => '$_assets/weknora_document_edit.svg',
      'url' => '$_assets/weknora_document_link.svg',
      _ => null,
    };
    final color = switch (source) {
      'manual' => const Color(0xFF7885AD),
      'url' => const Color(0xFF53978E),
      _ => switch (extension) {
          'doc' || 'docx' || 'wps' => const Color(0xFF5381C4),
          'xls' || 'xlsx' || 'et' || 'csv' => const Color(0xFF419781),
          'ppt' || 'pptx' || 'dps' => const Color(0xFFC18A4E),
          'pdf' => const Color(0xFFC56868),
          _ when _imageAndVideoExtensions.contains(extension) =>
            const Color(0xFF9273BD),
          _ when _audioAndCodeExtensions.contains(extension) =>
            const Color(0xFF5D95AD),
          _ => style.secondary,
        },
    };

    return ExcludeSemantics(
      child: SizedBox(
        width: 24,
        height: 28,
        child: FittedBox(
          child: SizedBox(
            width: 32,
            height: 38,
            child: Stack(
              children: [
                Positioned.fill(
                  child: SvgPicture.asset(
                    '$_assets/weknora_document_sheet.svg',
                    theme: SvgTheme(currentColor: color),
                    colorMapper: _SheetFill(style.surface),
                  ),
                ),
                Positioned(
                  left: sourceBadge == null ? 5 : 7,
                  top: sourceBadge == null ? 23 : 21,
                  width: 24,
                  height: sourceBadge == null ? 11 : 16,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Center(
                      child: sourceBadge == null
                          ? Text(
                              _shortExtension.hasMatch(extension)
                                  ? extension.toUpperCase()
                                  : 'FILE',
                              textScaler: TextScaler.noScaling,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 7,
                                height: 1,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.2,
                              ),
                            )
                          : SvgPicture.asset(
                              sourceBadge,
                              width: 13,
                              height: 13,
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const _imageAndVideoExtensions = {
    'png',
    'jpg',
    'jpeg',
    'gif',
    'webp',
    'bmp',
    'svg',
    'mp4',
    'mov',
    'webm',
    'mkv',
    'avi',
  };
  static const _audioAndCodeExtensions = {
    'mp3',
    'wav',
    'm4a',
    'flac',
    'ogg',
    'aac',
    'py',
    'pyc',
    'pyo',
    'js',
    'mjs',
    'cjs',
    'ts',
    'tsx',
    'jsx',
    'go',
    'rs',
    'java',
    'c',
    'cc',
    'cpp',
    'h',
    'hpp',
    'sh',
    'bash',
    'rb',
    'php',
    'sql',
    'html',
    'htm',
  };
}

class _SheetFill extends ColorMapper {
  const _SheetFill(this.fill);

  final Color fill;

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) =>
      id == 'file-sheet' && attributeName == 'fill' ? fill : color;

  @override
  bool operator ==(Object other) => other is _SheetFill && other.fill == fill;

  @override
  int get hashCode => fill.hashCode;
}
