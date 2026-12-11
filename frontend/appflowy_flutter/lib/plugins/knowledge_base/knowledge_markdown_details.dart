import 'package:appflowy/shared/markdown_details.dart';
import 'package:flutter/material.dart';
import 'package:markdown_widget/markdown_widget.dart';

final knowledgeMarkdownGenerator = MarkdownGenerator(
  blockSyntaxList: const [MarkdownDetailsSyntax()],
  generators: [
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
