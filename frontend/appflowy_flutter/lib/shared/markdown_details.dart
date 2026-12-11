import 'package:markdown/markdown.dart' as md;

/// Parses the HTML wrapper only; titles and bodies still use the Markdown parser.
class MarkdownDetailsSyntax extends md.BlockSyntax {
  const MarkdownDetailsSyntax();

  static final _opening = RegExp(
    r'^ {0,3}<details(?:[ \t]+(open))?[ \t]*>[ \t]*',
    caseSensitive: false,
  );
  static final _summary = RegExp(
    r'^\s*<summary>(.*?)</summary>',
    caseSensitive: false,
    dotAll: true,
  );
  static final _closing = RegExp(r'</details>[ \t]*$', caseSensitive: false);
  static final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');

  @override
  RegExp get pattern => _opening;

  @override
  md.Node? parse(md.BlockParser parser) {
    final start = _opening.firstMatch(parser.current.content)!;
    final lines = <String>[];
    var depth = 1;
    String? fence;
    for (var i = 0;; i++) {
      final line = parser.peek(i)?.content;
      if (line == null) return null;
      final tail = i == 0 ? line.substring(start.end) : line;
      final delimiter = _fence.firstMatch(tail);
      if (fence != null) {
        if (delimiter != null &&
            delimiter[1]!.startsWith(fence) &&
            delimiter[2]!.trim().isEmpty) {
          fence = null;
        }
      } else if (delimiter != null) {
        fence = delimiter[1];
      } else {
        if (i > 0 && _opening.hasMatch(line) && ++depth > 32) return null;
        final end = _closing.firstMatch(tail);
        if (end != null && --depth == 0) {
          lines.add(tail.substring(0, end.start));
          final text = lines.join('\n');
          final title = _summary.firstMatch(text);
          if (title == null) return null;
          for (var j = 0; j <= i; j++) {
            parser.advance();
          }
          return md.Element('details', [
            md.Element('summary', [md.UnparsedContent(title[1]!.trim())]),
            ...md.BlockParser(
              text.substring(title.end).split('\n').map(md.Line.new).toList(),
              parser.document,
            ).parseLines(parentSyntax: this),
          ])
            ..attributes['open'] = (start[1] != null).toString();
        }
      }
      lines.add(tail);
    }
  }
}
