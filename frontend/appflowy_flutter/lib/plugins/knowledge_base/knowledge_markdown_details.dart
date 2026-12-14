import 'package:appflowy/shared/markdown_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:markdown_widget/markdown_widget.dart';

final knowledgeMarkdownGenerator = MarkdownGenerator(
  blockSyntaxList: const [MarkdownDetailsSyntax()],
  inlineSyntaxList: [_EquationSyntax()],
  generators: [
    SpanNodeGeneratorWithTag(
      tag: 'kb-equation',
      generator: (element, _, __) => _EquationNode(element.textContent),
    ),
    SpanNodeGeneratorWithTag(
      tag: 'details',
      generator: (element, _, __) =>
          _DetailsNode(initiallyExpanded: element.attributes['open'] == 'true'),
    ),
    SpanNodeGeneratorWithTag(
      tag: 'summary',
      generator: (_, __, ___) => ConcreteElementNode(),
    ),
  ],
);

class _DetailsNode extends ElementNode {
  _DetailsNode({required this.initiallyExpanded});

  final bool initiallyExpanded;

  @override
  InlineSpan build() => WidgetSpan(
        child: SizedBox(
          width: double.infinity,
          child: ExpansionTile(
            initiallyExpanded: initiallyExpanded,
            controlAffinity: ListTileControlAffinity.leading,
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsetsDirectional.only(start: 24),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            shape: const Border(),
            collapsedShape: const Border(),
            title: Text.rich(children.first.build()),
            children: [
              for (final block in children.skip(1))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text.rich(block.build()),
                ),
            ],
          ),
        ),
      );
}

class _EquationSyntax extends md.InlineSyntax {
  _EquationSyntax()
      : super(
          r'\$\$[\s\S]+?\$\$|\$(?![\s$])[^$\n]*?[^\s$]\$(?!\d)',
          startCharacter: r'$'.codeUnitAt(0),
        );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.text('kb-equation', match[0]!));
    return true;
  }
}

class _EquationNode extends SpanNode {
  _EquationNode(this.source);
  final String source;

  @override
  InlineSpan build() {
    final display = source.startsWith(r'$$');
    final width = display ? 2 : 1;
    final math = Math.tex(
      source.substring(width, source.length - width).trim(),
      mathStyle: display ? MathStyle.display : MathStyle.text,
      textStyle: parentStyle,
      onErrorFallback: (_) => Text(source),
    );
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: display
          ? Center(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: math,
              ),
            )
          : math,
    );
  }
}
