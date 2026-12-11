import 'package:appflowy/plugins/knowledge_base/knowledge_markdown_details.dart';
import 'package:appflowy/shared/markdown_to_document.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown_widget/markdown_widget.dart';

const markdown = '''
Before

<details><summary>Useful **links**</summary>

- [Notion help](https://notion.com/help)

  Help and guides.

<details open>
<summary>More links</summary>

1. Another link

</details>

</details>

After
''';

void main() {
  test('note import preserves rich toggle titles and nested lists', () {
    final nodes = customMarkdownToDocument(markdown).root.children;
    final toggle = nodes[1];
    expect(nodes.map((node) => node.type),
        ['paragraph', 'toggle_list', 'paragraph']);
    expect(toggle.delta!.toPlainText(), 'Useful links');
    expect(
        toggle.delta!.toJson(),
        contains(equals({
          'insert': 'links',
          'attributes': {'bold': true},
        })));
    expect(toggle.attributes['collapsed'], true);
    expect(toggle.children.map((node) => node.type),
        ['bulleted_list', 'toggle_list']);
    final list = toggle.children.first;
    expect(
        list.delta!.toJson(),
        contains(equals({
          'insert': 'Notion help',
          'attributes': {'href': 'https://notion.com/help'},
        })));
    final nested = toggle.children.last;
    expect(nested.attributes['collapsed'], false);
    expect(nested.children.single.delta!.toPlainText(), 'Another link');
  });

  test('a code example or unmatched marker does not become a toggle', () {
    final document = customMarkdownToDocument(
      '```html\n<details><summary>Example</summary></details>\n```\n\n'
      '<details><summary>Incomplete</summary>\n\nParagraph after it',
    );
    expect(document.root.children.first.type, 'code');
    expect(document.root.children.any((node) => node.type == 'toggle_list'),
        false);
    expect(
        document.root.children.last.delta!.toPlainText(), 'Paragraph after it');
  });

  testWidgets('knowledge preview expands and collapses Markdown content',
      (tester) async {
    String? opened;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: MarkdownBlock(
            data: markdown,
            generator: knowledgeMarkdownGenerator,
            config: MarkdownConfig.defaultConfig.copy(configs: [
              LinkConfig(onTap: (value) => opened = value),
            ]),
          ),
        ),
      ),
    ));

    final heading = find.text('Useful links', findRichText: true);
    final link = find.textContaining('Notion help', findRichText: true);
    expect(heading, findsOneWidget);
    expect(link, findsNothing);
    expect(find.text('After', findRichText: true), findsOneWidget);
    await tester.tap(heading);
    await tester.pumpAndSettle();
    expect(link, findsOneWidget);
    expect(find.textContaining('Another link', findRichText: true),
        findsOneWidget);
    final linkText = find.byWidgetPredicate(
      (widget) => widget is RichText &&
          widget.text.toPlainText().startsWith('Notion help'),
    );
    final render = tester.renderObject<RenderParagraph>(linkText.first);
    final linkBox = render
        .getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 8))
        .first;
    await tester.tapAt(render.localToGlobal(linkBox.toRect().center));
    expect(opened, 'https://notion.com/help');
    await tester.tap(heading);
    await tester.pumpAndSettle();
    expect(link, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
