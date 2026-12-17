import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:csslib/parser.dart' as css;
import 'package:csslib/visitor.dart' show CssPrinter, Declaration, RuleSet;
import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

const artifactHtmlExtensions = {'.html', '.htm', '.xhtml'};
const artifactPageExtensions = {...artifactHtmlExtensions, '.svg'};
const artifactImageExtensions = {
  '.png',
  '.jpg',
  '.jpeg',
  '.webp',
  '.gif',
  '.bmp',
  '.wbmp',
};
const artifactTextExtensions = {
  '.txt',
  '.md',
  '.markdown',
  '.json',
  '.jsonl',
  '.csv',
  '.tsv',
  '.log',
  '.yaml',
  '.yml',
  '.xml',
  '.css',
  '.js',
  '.ts',
  '.dart',
  '.rs',
  '.py',
  '.sh',
  '.sql',
  '.toml',
  '.ini',
  '.cfg',
  '.conf',
  '.ndjson',
  '.jsonc',
  '.mjs',
  '.cjs',
  '.jsx',
  '.tsx',
  '.vue',
  '.go',
  '.java',
  '.kt',
  '.swift',
  '.c',
  '.h',
  '.cpp',
  '.hpp',
  '.cs',
  '.rb',
  '.ps1',
  '.diff',
  '.patch',
  '.rst',
  '.tex',
  '.ics',
  '.srt',
  '.vtt',
};
const artifactOfficeExtensions = {'.docx', '.xlsx', '.pptx'};

const _textLimit = 256 * 1024;
const officePreviewLimit = 16 * 1024 * 1024;
const delimitedPreviewLimit = 1024 * 1024;
const _escape = HtmlEscape();

Future<(String, bool)> _readText(File file, {int limit = _textLimit}) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead(0, limit + 1)) {
    bytes.add(chunk);
  }
  final buffer = bytes.takeBytes();
  final truncated = buffer.length > limit;
  final text = decodeArtifactText(
    truncated ? Uint8List.sublistView(buffer, 0, limit) : buffer,
  );
  return (text, truncated);
}

Future<String> readArtifactText(File file, {bool formatJson = false}) async {
  final (text, truncated) = await _readText(file);
  if (truncated) return '$text\n\n… 仅预览前 256 KB，完整内容请打开文件。';
  if (formatJson) return compute(formatArtifactJson, text);
  return text;
}

String formatArtifactJson(String text) {
  if (text.length > 32 * 1024) return text;
  // Keep number spellings and duplicate keys intact; format tokens, not values.
  final tokens = RegExp(r'"(?:[^"\\]|\\.)*"|[{}\[\],:]|[^\s{}\[\],:"]+')
      .allMatches(text)
      .map((match) => match.group(0)!)
      .toList();
  final output = StringBuffer();
  var depth = 0;
  void line() => output
    ..write('\n')
    ..write('  ' * depth);
  for (final (i, token) in tokens.indexed) {
    final previous = i == 0 ? '' : tokens[i - 1];
    switch (token) {
      case '{' || '[':
        output.write(token);
        if (++depth > 24) return text;
        if (i + 1 < tokens.length &&
            tokens[i + 1] != (token == '{' ? '}' : ']')) {
          line();
        }
      case '}' || ']':
        if (--depth < 0) return text;
        if (previous != (token == '}' ? '{' : '[')) line();
        output.write(token);
      case ',':
        output.write(',');
        line();
      case ':':
        output.write(': ');
      default:
        output.write(token);
    }
    if (output.length > _textLimit) return text;
  }
  try {
    jsonDecode(text);
    return output.toString();
  } on FormatException {
    return text;
  }
}

Future<String?> readArtifactPage(File file, String extension) async {
  final (source, truncated) = await _readText(file, limit: 512 * 1024);
  if (truncated) return null;
  final page = await compute(_buildArtifactPage, (source, extension));
  // WebView2 NavigateToString caps the UTF-16 payload at 2 MB.
  return page != null && page.length <= 900 * 1024 ? page : null;
}

String? _buildArtifactPage((String, String) input) {
  final (source, extension) = input;
  final document = html.parse(source);
  final body = document.body;
  if (body == null) return null;
  if (extension == '.svg') {
    final svg = body.children.singleOrNull;
    if (svg == null || svg.localName != 'svg') return null;
    body.nodes.clear();
    body.append(_svgImage(svg));
  } else {
    for (final node in document.querySelectorAll(
      'script, link, meta, base, iframe, frame, object, embed, portal, '
      'form, input, button, select, textarea, video, audio, source, '
      'track, canvas, template',
    )) {
      node.remove();
    }
    for (final svg in body.querySelectorAll('svg')) {
      svg.replaceWith(_svgImage(svg));
    }
  }
  for (final node in document.querySelectorAll('*')) {
    node.attributes.removeWhere((name, value) {
      if (name is! String) return true;
      if (name == 'src') {
        return node.localName != 'img' ||
            (!isEmbeddedArtifactImage(value) &&
                !value.startsWith(_svgImagePrefix));
      }
      return !const {
            'class',
            'id',
            'style',
            'title',
            'alt',
            'width',
            'height',
            'align',
            'colspan',
            'rowspan',
            'start',
            'reversed',
            'lang',
            'dir',
            'role',
            'hidden',
            'open',
            'scope',
            'datetime',
          }.contains(name) &&
          !name.startsWith('aria-') &&
          !name.startsWith('data-');
    });
  }
  if (body.innerHtml.trim().isEmpty) return null;
  final svgStyle = extension == '.svg'
      ? 'body { margin: 16px; min-height: calc(100vh - 32px); '
          'display: grid; place-items: center; } '
          'img { max-height: calc(100vh - 32px); object-fit: contain; }'
      : '';
  // The policy is parsed before any author markup and also covers CSS URLs.
  return '<!doctype html><html${_attributes(document.documentElement!)}><head>'
      '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; '
      'style-src \'unsafe-inline\'; img-src data:; base-uri \'none\'; form-action \'none\'">'
      '<meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width, initial-scale=1">'
      '<meta name="format-detection" content="telephone=no">'
      '<style>html { background: white; color: #1b1b1b; }'
      'img { max-width: 100%; height: auto; }$svgStyle</style>'
      '${document.head!.innerHtml}</head>${body.outerHtml}</html>';
}

String _attributes(dom.Element element) => element.attributes.entries
    .map((entry) => ' ${entry.key}="${_escape.convert(entry.value)}"')
    .join();

const _svgImagePrefix = 'data:image/svg+xml;base64,';

dom.Element _svgImage(dom.Element svg) {
  svg.attributes['xmlns'] = 'http://www.w3.org/2000/svg';
  // Loading SVG as an image keeps its scripts and external resources inert.
  return dom.Element.tag('img')
    ..attributes.addAll({
      for (final name in ['id', 'class', 'style', 'width', 'height'])
        if (svg.attributes[name] case final String value) name: value,
      'alt': svg.querySelector('title')?.text ?? 'SVG 图像',
      'src': '$_svgImagePrefix${base64Encode(utf8.encode(svg.outerHtml))}',
    });
}

String decodeArtifactText(Uint8List bytes, {bool allowMalformed = true}) {
  if (bytes.length >= 2) {
    final bom = (bytes[0] << 8) | bytes[1];
    if (bom == 0xfffe || bom == 0xfeff) {
      return String.fromCharCodes([
        for (var i = 2; i + 1 < bytes.length; i += 2)
          if (bom == 0xfffe)
            bytes[i] | (bytes[i + 1] << 8)
          else
            (bytes[i] << 8) | bytes[i + 1],
      ]);
    }
  }
  return utf8.decode(bytes, allowMalformed: allowMalformed);
}

Future<String> readArtifactRich(File file, String extension) async {
  if (artifactHtmlExtensions.contains(extension)) {
    final (text, truncated) = await _readText(file);
    final body = await compute(sanitizeArtifactHtml, text);
    return truncated ? '$body<p>仅预览前 256 KB，完整内容请打开文件。</p>' : body;
  }
  if (await file.length() > officePreviewLimit) {
    throw const FormatException('文件较大，请使用外部应用打开');
  }
  return compute(extractOfficeArtifact, (await file.readAsBytes(), extension));
}

/// Applies the same size policy before handing a package to an Office engine.
Future<String?> readFormattedOffice(File file, String extension) async {
  if (await file.length() > officePreviewLimit) {
    throw const FormatException('文件较大，请使用外部应用打开');
  }
  return compute(prepareFormattedOffice, (await file.readAsBytes(), extension));
}

String? prepareFormattedOffice((Uint8List, String) input) {
  if (input.$1.length > officePreviewLimit) return null;
  if (input.$2 == '.csv' || input.$2 == '.tsv') {
    return input.$1.length <= delimitedPreviewLimit
        ? base64Encode(input.$1)
        : null;
  }
  final directory = ZipDirectory()..read(InputMemoryStream(input.$1));
  final mainPart = switch (input.$2) {
    '.docx' => 'word/document.xml',
    '.xlsx' => 'xl/workbook.xml',
    '.pptx' => 'ppt/presentation.xml',
    _ => throw ArgumentError.value(input.$2),
  };
  final headers = directory.fileHeaders;
  if (!headers.any((header) => header.filename == mainPart) ||
      !headers.any((header) => header.filename == '[Content_Types].xml')) {
    return null;
  }
  if (headers.length > 2048) {
    throw const FormatException('文件较复杂，请使用外部应用打开');
  }
  var remaining = 32 * 1024 * 1024;
  final names = <String>{};
  for (final header in headers) {
    final part = header.file;
    if (part == null ||
        part.filename != header.filename ||
        p.posix.normalize(part.filename) !=
            part.filename.replaceFirst(RegExp(r'/$'), '') ||
        part.filename.contains(r'\') ||
        part.filename.startsWith('/') ||
        part.filename == '..' ||
        part.filename.startsWith('../') ||
        !names.add(part.filename)) {
      throw const FormatException('Office 文件结构无效，请打开原文件');
    }
    final method = switch (part.compressionMethod) {
      CompressionType.none => 0,
      CompressionType.deflate => 8,
      CompressionType.bzip2 => 12,
    };
    final limit =
        remaining < officePreviewLimit ? remaining : officePreviewLimit;
    if (part.uncompressedSize > limit ||
        header.compressionMethod != method ||
        part.uncompressedSize != header.uncompressedSize ||
        part.compressedSize != header.compressedSize) {
      throw const FormatException('文件较复杂或已损坏，请使用外部应用打开');
    }
    final length = _inflateOfficePart(part, limit).length;
    if (length != part.uncompressedSize) {
      throw const FormatException('Office 文件结构无效，请打开原文件');
    }
    remaining -= length;
  }
  return base64Encode(input.$1);
}

/// Only static HTML reaches the widget renderer; it has no browser or script runtime.
String sanitizeArtifactHtml(String source) {
  final document = html.parse(source);
  final body = document.body;
  if (body == null) return '';
  final stylesheet =
      document.querySelectorAll('style').map((e) => e.text).join('\n');
  for (final node in document.querySelectorAll(
    'script, style, link, meta, base, iframe, frame, object, embed, '
    'form, input, button, select, textarea, video, audio, svg, canvas, template',
  )) {
    node.remove();
  }
  // shortcut: basic embedded CSS rules only; use a browser for full layout.
  final styles = <dom.Element, String>{};
  var styleBudget = 128 * 1024;
  if (stylesheet.length <= 32 * 1024) {
    for (final rule
        in css.parse(stylesheet).topLevels.whereType<RuleSet>().take(64)) {
      final selector = rule.selectorGroup?.span?.text.trim();
      if (selector == null || selector.isEmpty) continue;
      final declarations = rule.declarationGroup.declarations
          .whereType<Declaration>()
          .where((entry) => entry.expression != null)
          .map((entry) => (CssPrinter()..visitDeclaration(entry)).toString())
          .join(';');
      if (declarations.isEmpty) continue;
      try {
        for (final node in document.querySelectorAll(selector)) {
          if (declarations.length > styleBudget) break;
          styles.update(
            node,
            (value) => '$value;$declarations',
            ifAbsent: () => declarations,
          );
          styleBudget -= declarations.length;
        }
      } on FormatException {
        continue;
      } on UnimplementedError {
        // The Flutter fallback only understands a subset of CSS selectors.
        continue;
      }
    }
  }
  for (final node in [body, ...body.querySelectorAll('*')]) {
    final rules = styles[node];
    if (rules != null) {
      node.attributes['style'] = '$rules;${node.attributes['style'] ?? ''}';
    }
    if (node.localName == 'img' && node.attributes.containsKey('width')) {
      node.attributes.remove('height');
    }
    final source = node.attributes['src'];
    if (source != null &&
        (node.localName != 'img' || !isEmbeddedArtifactImage(source))) {
      node.attributes.remove('src');
    }
    node.attributes.removeWhere(
      (name, _) => !{
        'style',
        'src',
        'alt',
        'title',
        'width',
        'height',
        'align',
        'colspan',
        'rowspan',
        'start',
        'reversed',
      }.contains(name),
    );
  }
  if (body.innerHtml.trim().isEmpty) return '';
  final pageStyle = body.attributes['style'];
  return pageStyle == null
      ? body.innerHtml
      : '<div style="${_escape.convert(pageStyle)}">${body.innerHtml}</div>';
}

bool isEmbeddedArtifactImage(String source) => RegExp(
      '^data:image/(?:png|jpeg|gif|webp);base64,',
      caseSensitive: false,
    ).hasMatch(source);

String extractOfficeArtifact((Uint8List, String) input) {
  final directory = ZipDirectory()..read(InputMemoryStream(input.$1));
  final parts = {
    for (final header in directory.fileHeaders)
      if (header.file case final ZipFile part) part.filename: part,
  };
  var budget = officePreviewLimit;
  String? readText(String path) {
    final entry = parts[path];
    if (entry == null) return null;
    final limit =
        budget < officePreviewLimit ~/ 2 ? budget : officePreviewLimit ~/ 2;
    if (entry.uncompressedSize > limit) {
      throw const FormatException('文件较复杂，请使用外部应用打开');
    }
    final bytes = _readOfficePart(entry, limit);
    budget -= bytes.length;
    return decodeArtifactText(bytes);
  }

  XmlElement? read(String path) {
    final text = readText(path);
    return text == null ? null : XmlDocument.parse(text).rootElement;
  }

  final output = StringBuffer();
  var partial = false;
  void append(String value) {
    if (output.length + value.length > _textLimit) {
      partial = true;
    } else if (!partial) {
      output.write(value);
    }
  }

  List<(String, String)> orderedParts(
    String root,
    String manifest,
    String tag,
    String directory,
    RegExp pattern,
  ) {
    final relations = read('$root/_rels/$manifest.rels');
    final targets = {
      for (final link in relations?.childElements ?? const <XmlElement>[])
        if (link.getAttribute('TargetMode') != 'External' &&
            link.getAttribute('Id') != null &&
            link.getAttribute('Target') != null)
          link.getAttribute('Id')!: link.getAttribute('Target')!,
    };
    final index = read('$root/$manifest');
    if (index != null) {
      return [
        for (final item in _elements(index, tag))
          if (targets[item.getAttribute(
                    'id',
                    namespace:
                        'http://schemas.openxmlformats.org/officeDocument/2006/relationships',
                  ) ??
                  item.getAttribute(
                    'id',
                    namespace:
                        'http://purl.oclc.org/ooxml/officeDocument/relationships',
                  )]
              case final String target)
            if (_officePartPath(root, target) case final String path)
              if (pattern.hasMatch(path) && parts.containsKey(path))
                (item.getAttribute('name') ?? '', path),
      ];
    }
    final paths = parts.keys
        .where((path) => path.startsWith(directory) && pattern.hasMatch(path))
        .toList()
      ..sort((a, b) => _partNumber(a).compareTo(_partNumber(b)));
    return [for (final path in paths) ('', path)];
  }

  switch (input.$2) {
    case '.epub':
      final container = read('META-INF/container.xml');
      final path = container == null
          ? null
          : _elements(container, 'rootfile')
              .firstOrNull
              ?.getAttribute('full-path');
      final book = path == null ? null : read(path);
      if (book == null || path == null) break;
      final chapters = {
        for (final item in _elements(book, 'item'))
          if (item.getAttribute('media-type') == 'application/xhtml+xml' &&
              item.getAttribute('id') != null)
            item.getAttribute('id')!: item.getAttribute('href'),
      };
      for (final item in _elements(book, 'itemref')) {
        final href = chapters[item.getAttribute('idref')];
        if (href == null) continue;
        final uri = Uri.parse(href);
        if (uri.hasScheme || uri.hasAuthority) continue;
        final chapter = readText(
          _officePartPath(
            p.posix.dirname(path),
            Uri.decodeComponent(uri.path),
          ),
        );
        if (chapter == null) continue;
        if (chapter.length > _textLimit - output.length) {
          partial = true;
          break;
        }
        final body = sanitizeArtifactHtml(chapter);
        if (body.isNotEmpty) append('<article>$body</article>');
        if (partial) break;
      }
    case '.docx':
      final document = read('word/document.xml');
      final body =
          document == null ? null : _elements(document, 'body').firstOrNull;
      for (final block in body?.childElements ?? const <XmlElement>[]) {
        if (partial) break;
        if (block.name.local == 'p') {
          append(_wordParagraph(block));
        } else if (block.name.local == 'tbl') {
          append(_wordTable(block));
        }
      }
    case '.xlsx':
      final shared = read('xl/sharedStrings.xml');
      final strings = shared == null
          ? const <String>[]
          : _elements(shared, 'si').map(_plainText).toList();
      final parts = orderedParts(
        'xl',
        'workbook.xml',
        'sheet',
        'xl/worksheets/',
        RegExp(r'^xl/worksheets/[^/]+\.xml$'),
      );
      for (final (i, part) in parts.indexed) {
        if (partial) break;
        final sheet = read(part.$2);
        if (sheet == null) continue;
        final name = part.$1.isEmpty ? '工作表 ${i + 1}' : part.$1;
        append(
          '<h2>${_escape.convert(name)}</h2>${_spreadsheet(sheet, strings)}',
        );
      }
    case '.pptx':
      final parts = orderedParts(
        'ppt',
        'presentation.xml',
        'sldId',
        'ppt/slides/',
        RegExp(r'^ppt/slides/[^/]+\.xml$'),
      );
      for (final (i, part) in parts.indexed) {
        if (partial) break;
        final slide = read(part.$2);
        if (slide == null) continue;
        final paragraphs = _elements(slide, 'p')
            .map(_plainText)
            .where((line) => line.trim().isNotEmpty);
        append(
          '<section><h2>幻灯片 ${i + 1}</h2>'
          '${paragraphs.isEmpty ? '<p>本页没有可预览的文字。</p>' : paragraphs.map((line) => '<p>${_escape.convert(line)}</p>').join()}'
          '</section>',
        );
      }
  }
  if (output.isEmpty && (!partial || input.$2 == '.epub')) {
    throw const FormatException('未提取到可预览的内容，请使用外部应用打开');
  }
  if (partial) output.write('<p>仅显示部分内容，完整内容请打开原文件。</p>');
  return output.toString();
}

Uint8List _readOfficePart(ZipFile entry, int limit) =>
    _inflateOfficePart(entry, limit, collect: true).bytes!.takeBytes();

_OfficePartSink _inflateOfficePart(
  ZipFile entry,
  int limit, {
  bool collect = false,
}) {
  if (entry.flags & 1 != 0) {
    throw const FormatException('此文件已加密，请用 Office 或 WPS 打开');
  }
  final data = entry.getRawContent();
  final sink = _OfficePartSink(limit, collect);
  switch (entry.compressionMethod) {
    case CompressionType.none:
      sink.add(data);
    case CompressionType.deflate:
      final decoder = ZLibCodec(raw: true).decoder.startChunkedConversion(sink);
      decoder.add(data);
      decoder.close();
    case CompressionType.bzip2:
      throw const FormatException('不支持此 Office 文件的压缩方式');
  }
  return sink;
}

class _OfficePartSink implements Sink<List<int>> {
  _OfficePartSink(this.limit, bool collect)
      : bytes = collect ? BytesBuilder() : null;
  final int limit;
  final BytesBuilder? bytes;
  int length = 0;

  @override
  void add(List<int> data) {
    length += data.length;
    if (length > limit) {
      throw const FormatException('文件较复杂，请使用外部应用打开');
    }
    bytes?.add(data);
  }

  @override
  void close() {}
}

String _officePartPath(String root, String target) => target.startsWith('/')
    ? p.posix.normalize(target.substring(1))
    : p.posix.normalize(p.posix.join(root, target));

Iterable<XmlElement> _elements(XmlNode node, String local) => node.descendants
    .whereType<XmlElement>()
    .where((e) => e.name.local == local);
String _plainText(XmlNode node) =>
    _elements(node, 't').map((e) => e.innerText).join();

String _wordParagraph(XmlElement paragraph) {
  final style = _elements(paragraph, 'pStyle').firstOrNull;
  final level = RegExp(r'^(?:Heading|标题)\s*([1-6])$', caseSensitive: false)
      .firstMatch(style?.getAttribute('val', namespace: '*') ?? '')
      ?.group(1);
  final name = level == null ? 'p' : 'h$level';
  final lines = _elements(paragraph, 'r').map((run) {
    final text = run.childElements
        .map(
          (item) => switch (item.name.local) {
            't' => _escape.convert(item.innerText),
            'br' || 'cr' => '<br>',
            'tab' => '&emsp;',
            _ => '',
          },
        )
        .join();
    if (text.isEmpty) return '';
    final bold = _elements(run, 'b').isNotEmpty;
    final italic = _elements(run, 'i').isNotEmpty;
    return '${bold ? '<strong>' : ''}${italic ? '<em>' : ''}$text'
        '${italic ? '</em>' : ''}${bold ? '</strong>' : ''}';
  }).join();
  return lines.isEmpty ? '' : '<$name>$lines</$name>';
}

String _wordTable(XmlElement table) {
  final output = StringBuffer('<table>');
  for (final row
      in table.childElements.where((node) => node.name.local == 'tr')) {
    output.write('<tr>');
    for (final cell
        in row.childElements.where((node) => node.name.local == 'tc')) {
      output
        ..write('<td>')
        ..writeAll(
          cell.childElements
              .where((node) => node.name.local == 'p')
              .map(_wordParagraph),
        )
        ..write('</td>');
    }
    output.write('</tr>');
  }
  return (output..write('</table>')).toString();
}

String _spreadsheet(XmlElement sheet, List<String> strings) {
  const maxRows = 60;
  const maxColumns = 24;
  const maxCellLength = 160;
  final rows = <(String, Map<int, String>)>[];
  var count = 0;
  var partial = false;
  for (final row in _elements(sheet, 'row')) {
    if (rows.length == maxRows) {
      partial = true;
      break;
    }
    final cells = <int, String>{};
    var column = 0;
    for (final cell in row.childElements.where((e) => e.name.local == 'c')) {
      final ref = cell.getAttribute('r') ?? '';
      final letters = RegExp(r'^[A-Z]{1,3}(?=[0-9]+$)').stringMatch(ref);
      if (letters != null) {
        column = letters.codeUnits.fold(0, (n, unit) => n * 26 + unit - 64) - 1;
      }
      final value = _cellText(cell, strings);
      if (value.isNotEmpty) {
        if (column < maxColumns) {
          count = count > column ? count : column + 1;
          cells[column] = value.length > maxCellLength
              ? '${value.substring(0, maxCellLength)}…'
              : value;
          partial |= value.length > maxCellLength;
        } else {
          partial = true;
        }
      }
      column++;
    }
    if (cells.isNotEmpty) {
      rows.add((row.getAttribute('r') ?? '${rows.length + 1}', cells));
    }
  }
  if (rows.isEmpty && !partial) return '<p>此工作表没有数据。</p>';
  return '<table><tr><th></th>'
      '${List.generate(count, (i) => '<th>${String.fromCharCode(65 + i)}</th>').join()}'
      '</tr>${rows.map(
            (row) => '<tr><th>${_escape.convert(row.$1)}</th>'
                '${List.generate(count, (i) => '<td>${_escape.convert(row.$2[i] ?? '')}</td>').join()}</tr>',
          ).join()}</table>'
      '${partial ? '<p>仅显示工作表的部分数据，完整内容请打开原文件。</p>' : ''}';
}

String _cellText(XmlElement cell, List<String> shared) {
  final value = _elements(cell, 'v').firstOrNull?.innerText ?? '';
  return switch (cell.getAttribute('t')) {
    's' => switch (int.tryParse(value)) {
        final int i when i >= 0 && i < shared.length => shared[i],
        _ => '',
      },
    'inlineStr' => _plainText(cell),
    'b' => value == '1' ? 'TRUE' : 'FALSE',
    _ => value,
  };
}

int _partNumber(String name) =>
    int.tryParse(RegExp(r'(\d+)\.xml$').firstMatch(name)?.group(1) ?? '') ?? 0;
