import 'dart:convert';
import 'dart:io';

import 'package:appflowy/plugins/document/presentation/editor_plugins/parsers/sub_page_node_parser.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/plugins.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import 'markdown_details.dart';

Document customMarkdownToDocument(
  String markdown, {
  double? tableWidth,
  List<md.InlineSyntax> inlineSyntaxes = const [],
}) {
  final normalizedMarkdown = _normalizeMathDelimiters(markdown);
  if (inlineSyntaxes.isNotEmpty ||
      normalizedMarkdown.toLowerCase().contains('<details')) {
    final elements = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
      blockSyntaxes: const [MarkdownDetailsSyntax()],
      inlineSyntaxes: [
        ...inlineSyntaxes,
        MarkdownInlineMathSyntax(),
        MarkdownInlineMarkSyntax(),
      ],
    ).parse(normalizedMarkdown);
    final parsers = <CustomMarkdownParser>[
      const _MarkdownToggleParser(),
      const MarkdownMathBlockParser(),
      const MarkdownCodeBlockParser(),
      MarkdownSimpleTableParser(tableWidth: tableWidth),
      const MarkdownParagraphParserV2(),
      const MarkdownHeadingParserV2(),
      const MarkdownTodoListParserV2(),
      const MarkdownUnorderedListParserV2(),
      const MarkdownOrderedListParserV2(),
      const MarkdownUnorderedListItemParserV2(),
      const MarkdownOrderedListItemParserV2(),
      const MarkdownBlockQuoteParserV2(),
      const MarkdownTableListParserV2(),
      const MarkdownDividerParserV2(),
      const MarkdownImageParserV2(),
    ];
    return Document(
      root: pageNode(children: _decodeMarkdownNodes(elements, parsers)),
    );
  }
  return markdownToDocument(
    normalizedMarkdown,
    markdownParsers: [
      const MarkdownMathBlockParser(),
      const MarkdownCodeBlockParser(),
      MarkdownSimpleTableParser(tableWidth: tableWidth),
    ],
    inlineSyntaxes: [
      MarkdownInlineMathSyntax(),
      MarkdownInlineMarkSyntax(),
    ],
  );
}

List<Node> _decodeMarkdownNodes(
  Iterable<md.Node> nodes,
  List<CustomMarkdownParser> parsers,
) =>
    [
      for (final node in nodes) ..._decodeMarkdownNode(node, parsers),
    ];

List<Node> _decodeMarkdownNode(
  md.Node node,
  List<CustomMarkdownParser> parsers,
) {
  for (final parser in parsers) {
    final blocks = parser.transform(node, parsers);
    if (blocks.isNotEmpty) return blocks;
  }
  return node is md.Text ? [paragraphNode(text: node.text)] : [];
}

class _MarkdownToggleParser extends CustomMarkdownParser {
  const _MarkdownToggleParser();

  @override
  List<Node> transform(
    md.Node element,
    List<CustomMarkdownParser> parsers, {
    MarkdownListType listType = MarkdownListType.unknown,
    int? startNumber,
  }) {
    if (element is! md.Element || element.tag != 'details') return [];
    final children = element.children!;
    return [
      toggleListBlockNode(
        delta: DeltaMarkdownDecoder().convertNodes(
          (children.first as md.Element).children,
        ),
        collapsed: element.attributes['open'] != 'true',
        children: _decodeMarkdownNodes(children.skip(1), parsers),
      ),
    ];
  }
}

String _normalizeMathDelimiters(String markdown) {
  // Normalize common AI LaTeX delimiters before Markdown consumes escapes.
  // 在 Markdown 解析前归一化 AI 常见 LaTeX 分隔符，避免 \[...\] 变成普通方括号文本。
  final withDisplayMath = markdown.replaceAllMapped(
    RegExp(r'\\\[(.*?)\\\]', dotAll: true),
    (match) {
      final formula = match.group(1)?.trim();
      if (formula == null || formula.isEmpty) {
        return match.group(0)!;
      }
      return '\n\n\$\$\n$formula\n\$\$\n\n';
    },
  );

  return withDisplayMath.replaceAllMapped(
    RegExp(r'\\\((.*?)\\\)'),
    (match) {
      final formula = match.group(1)?.trim();
      if (formula == null || formula.isEmpty) {
        return match.group(0)!;
      }
      return '\$$formula\$';
    },
  );
}

String renderDocumentMarkdown(
  Document document, {
  required List<NodeParser> blockParsers,
  String lineBreak = '',
}) =>
    documentToMarkdown(
      document,
      lineBreak: lineBreak,
      customParsers: [
        const MathEquationNodeParser(),
        const CalloutNodeParser(),
        const ToggleListNodeParser(),
        const SimpleTableNodeParser(),
        ...blockParsers,
      ],
    );

Future<String> customDocumentToMarkdown(
  Document document, {
  String path = '',
  AsyncValueSetter<Archive>? onArchive,
  String lineBreak = '',

  /// When true, image nodes emit raw URLs (local paths) instead of
  /// archive-relative paths.  Used by PDF export where the encoder
  /// reads images directly from disk, not from an archive.
  bool useSimpleImageParser = false,
}) async {
  final List<Future<ArchiveFile>> fileFutures = [];

  /// create root Archive and directory
  final id = document.root.id,
      archive = Archive(),
      resourceDir = ArchiveFile('$id/', 0, const <int>[])..isFile = false,
      fileName = p.basenameWithoutExtension(path),
      dirName = resourceDir.name;

  String markdown = '';
  try {
    markdown = renderDocumentMarkdown(
      document,
      lineBreak: lineBreak,
      blockParsers: [
        if (useSimpleImageParser)
          const CustomImageNodeParser()
        else
          CustomImageNodeFileParser(fileFutures, dirName),
        if (useSimpleImageParser)
          const SimpleMultiImageNodeParser()
        else
          CustomMultiImageNodeFileParser(fileFutures, dirName),
        GridNodeParser(fileFutures, dirName),
        BoardNodeParser(fileFutures, dirName),
        CalendarNodeParser(fileFutures, dirName),
        const CustomParagraphNodeParser(),
        const SubPageNodeParser(),
        const LinkPreviewNodeParser(),
        const FileBlockNodeParser(),
      ],
    );
  } catch (e) {
    Log.error('documentToMarkdown error: $e');
  }

  /// create resource directory
  if (fileFutures.isNotEmpty) archive.addFile(resourceDir);

  for (final fileFuture in fileFutures) {
    archive.addFile(await fileFuture);
  }

  /// add markdown file to Archive
  final dataBytes = utf8.encode(markdown);
  archive.addFile(ArchiveFile('$fileName-$id.md', dataBytes.length, dataBytes));

  if (archive.isNotEmpty && path.isNotEmpty) {
    if (onArchive == null) {
      final zipEncoder = ZipEncoder();
      final zip = zipEncoder.encode(archive);
      final zipFile = await File(path).writeAsBytes(zip);
      if (Platform.isIOS) {
        await Share.shareUri(zipFile.uri);
        await zipFile.delete();
      } else if (Platform.isAndroid) {
        await Share.shareXFiles([XFile(zipFile.path)]);
        await zipFile.delete();
      }
      Log.info('documentToMarkdownFiles to $path');
    } else {
      await onArchive.call(archive);
    }
  }
  return markdown;
}
