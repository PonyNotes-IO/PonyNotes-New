import 'dart:convert';
import 'dart:io';
import 'package:appflowy/features/agent/application/agent_artifact_preview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'artifact_test_helpers.dart';

const _rels =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

void main() {
  test('EPUB follows the spine and renders static chapters only', () {
    final result = extractOfficeArtifact(
      (
        office({
          'META-INF/container.xml':
              '<container><rootfile full-path="book/content.opf"/></container>',
          'book/content.opf': '<package><manifest>'
              '<item id="a" href="a.xhtml" media-type="application/xhtml+xml"/>'
              '<item id="b" href="b.xhtml" media-type="application/xhtml+xml"/>'
              '</manifest><spine><itemref idref="b"/><itemref idref="a"/></spine></package>',
          'book/a.xhtml': '<p>末章</p>',
          'book/b.xhtml': '<h1>开篇</h1><script>hidden</script>',
        }),
        '.epub',
      ),
    );
    expect(result, contains('开篇'));
    expect(result.indexOf('开篇'), lessThan(result.indexOf('末章')));
    expect(result, isNot(contains('hidden')));
  });

  test('Delimited tables stay bounded and cannot bypass Office ZIP checks', () {
    final bytes = utf8.encode('编号,姓名\n001,小马');
    expect(prepareFormattedOffice((bytes, '.csv')), base64Encode(bytes));
    expect(prepareFormattedOffice((bytes, '.tsv')), base64Encode(bytes));
    expect(
      prepareFormattedOffice(
        (utf8.encode('a' * (delimitedPreviewLimit + 1)), '.csv'),
      ),
      isNull,
    );
    expect(prepareFormattedOffice((bytes, '.xlsx')), isNull);
  });

  test(
      'Office previews preserve Chinese text, spreadsheet references and slide order',
      () {
    expect(
      extractOfficeArtifact(
        (
          office({
            'word/document.xml': '<w:document xmlns:w="word"><w:body>'
                '<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>会议纪要</w:t></w:r></w:p>'
                '<w:tbl><w:tr><w:tc><w:p><w:r><w:t>周五交付</w:t></w:r></w:p></w:tc></w:tr></w:tbl>'
                '</w:body></w:document>',
          }),
          '.docx'
        ),
      ),
      '<h1>会议纪要</h1><table><tr><td><p>周五交付</p></td></tr></table>',
    );
    final sheet = html.parseFragment(
      extractOfficeArtifact(
        (
          office({
            'xl/workbook.xml':
                '<workbook xmlns:r="$_rels"><sheets><sheet name="项目统计" r:id="rId1"/></sheets></workbook>',
            'xl/_rels/workbook.xml.rels':
                '<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>',
            'xl/sharedStrings.xml': '<sst><si><t>项目</t></si></sst>',
            'xl/worksheets/sheet1.xml':
                '<worksheet><row><c r="A1" t="s"><v>0</v></c><c r="C1"><v>42</v></c><c r="D1" t="inlineStr"><is><t>完成</t></is></c></row></worksheet>',
          }),
          '.xlsx'
        ),
      ),
    );
    expect(sheet.querySelector('h2')!.text, '项目统计');
    expect(
      sheet.querySelectorAll('td').map((cell) => cell.text),
      ['项目', '', '42', '完成'],
    );
    final slides = extractOfficeArtifact(
      (
        office({
          'ppt/presentation.xml': '<presentation xmlns:r="$_rels"><sldIdLst>'
              '<sldId id="257" r:id="rId3"/><sldId id="258" r:id="rId2"/>'
              '</sldIdLst></presentation>',
          'ppt/_rels/presentation.xml.rels':
              '<Relationships><Relationship Id="rId3" Target="slides/slide10.xml"/>'
                  '<Relationship Id="rId2" Target="slides/slide2.xml"/></Relationships>',
          'ppt/slides/slide10.xml': '<slide><p><t>第十页</t></p></slide>',
          'ppt/slides/slide2.xml': '<slide><p><t>第二页</t></p></slide>',
        }),
        '.pptx'
      ),
    );
    expect(slides, contains('<h2>幻灯片 1</h2><p>第十页</p>'));
    expect(slides, contains('<h2>幻灯片 2</h2><p>第二页</p>'));
  });
  test('HTML preview keeps content and drops interactive document features',
      () {
    final result = html.parseFragment(
      sanitizeArtifactHtml(
        '<base href="https://outside.invalid/"><script>ignored</script>'
        '<style>p:last-of-type { font-size: 12px; }'
        '.summary { font-weight: bold; }</style>'
        '<h1 style="font-size: 20px" onclick="ignored()">报告</h1>'
        '<p class="summary">交付内容</p>'
        '<a href="https://outside.invalid/">原文</a><iframe>ignored</iframe>'
        '<form><button>提交</button></form><img src="file:///secret.png" alt="附图">',
      ),
    );
    expect(
      result.querySelector('h1')!.attributes,
      {'style': 'font-size: 20px'},
    );
    expect(
      result.querySelector('p')!.attributes['style'],
      contains('font-weight: bold'),
    );
    expect(result.querySelector('a')!.attributes, isEmpty);
    expect(result.querySelector('img')!.attributes['alt'], '附图');
    expect(result.querySelector('img')!.attributes['src'], isNull);
    expect(result.querySelectorAll('script, iframe, base, form'), isEmpty);
    expect(isEmbeddedArtifactImage('data:image/png;base64,iVBORw'), isTrue);
    expect(isEmbeddedArtifactImage('data:image/svg+xml;base64,PHN2'), isFalse);
  });
  test('large document parts and invalid office files report preview failure',
      () {
    expect(
      () => extractOfficeArtifact(
        (office({'word/document.xml': 'x' * (8 * 1024 * 1024 + 1)}), '.docx'),
      ),
      throwsFormatException,
    );
    expect(
      () => extractOfficeArtifact(
        (office({'irrelevant.xml': '<empty/>'}), '.docx'),
      ),
      throwsFormatException,
    );
  });
  test('formatted preview only accepts bounded Office packages', () {
    const mainPart = 'word/document.xml';
    final oldSample = office({mainPart: '<document/>'});
    expect(prepareFormattedOffice((oldSample, '.docx')), isNull);
    final valid = {'[Content_Types].xml': '<Types/>', mainPart: '<document/>'};
    final bytes = office(valid);
    expect(prepareFormattedOffice((bytes, '.docx')), base64Encode(bytes));
    expect(
      () => prepareFormattedOffice(
        (office({...valid, 'word/../extra.xml': '<extra/>'}), '.docx'),
      ),
      throwsFormatException,
    );
    expect(
      () => prepareFormattedOffice(
        (
          office({...valid, 'word/huge.xml': 'x' * (16 * 1024 * 1024 + 1)}),
          '.docx'
        ),
      ),
      throwsFormatException,
    );
  });

  test('offline pages preserve CSS and inline diagrams without active markup',
      () async {
    final directory = await Directory.systemTemp.createTemp('artifact-page-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/report.HTML');
    const svg = '<svg viewBox="0 0 40 30"><title>流程图</title>'
        '<rect width="40" height="30" fill="blue"/></svg>';
    await file.writeAsString(
      '<html lang="zh"><head>'
      '<meta http-equiv="refresh" content="0;url=https://outside.invalid">'
      '<link rel="stylesheet" href="https://outside.invalid/report.css">'
      '<style>.report { display:grid } @media (max-width: 500px) {'
      '.report { display:block } }</style></head>'
      '<body><main class="report" onclick="ignored()"><h1>报告</h1>'
      '<a href="https://outside.invalid">原文</a>'
      '<img src="file:///private.png"><img srcset="https://outside.invalid/2x">'
      '<script>ignored</script><iframe srcdoc="ignored"></iframe>$svg'
      '</main></body></html>',
    );
    final page = html.parse((await readArtifactPage(file, '.html'))!);
    final policy = page.head!.children.first.attributes['content'];
    expect(policy, contains("default-src 'none'"));
    expect(policy, contains("form-action 'none'"));
    expect(page.querySelectorAll('style').last.text, contains('@media'));
    expect(page.querySelector('main.report h1')?.text, '报告');
    expect(page.querySelector('html')?.attributes['lang'], 'zh');
    expect(
      page.querySelectorAll('script, iframe, link, [http-equiv=refresh], '
          '[href], [srcset], [onclick], [src^="file:"]'),
      isEmpty,
    );
    final chart = page.querySelector('img[alt="流程图"]')!;
    expect(chart.attributes['src'], startsWith('data:image/svg+xml;base64,'));
    await file.writeAsString(svg);
    final standalone = html.parse((await readArtifactPage(file, '.svg'))!);
    expect(standalone.querySelector('img')!.attributes, chart.attributes);
    await file.writeAsString('<h1>不是 SVG</h1>');
    expect(await readArtifactPage(file, '.svg'), isNull);
    await file.writeAsString('a' * (512 * 1024 + 1));
    expect(await readArtifactPage(file, '.html'), isNull);
  });

  test('JSON preview indents without rewriting values or duplicate keys',
      () async {
    final directory = await Directory.systemTemp.createTemp('artifact-json-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/sample.json');
    const source = r'{"x":1.0e+50,"x":"escaped \"text\", [a]","rows":[]}';
    await file.writeAsString(source);
    expect(
      await readArtifactText(file, formatJson: true),
      '{\n  "x": 1.0e+50,\n'
      r'  "x": "escaped \"text\", [a]",'
      '\n  "rows": []\n}',
    );
    expect(await readArtifactText(file), source);
    for (final raw in ['{"x":broken}', '${'[' * 25}0${']' * 25}']) {
      await file.writeAsString(raw);
      expect(await readArtifactText(file, formatJson: true), raw);
    }
  });

  test(
      'text preview reads a bounded prefix while leaving original bytes intact',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('artifact-preview-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/report.txt');
    await file.writeAsString('本地文件');
    expect(await readArtifactText(file), '本地文件');
    await file.writeAsBytes([0xff, 0xfe, 0x2d, 0x4e, 0x87, 0x65]);
    expect(await readArtifactText(file), '中文');
    await file.writeAsString('a' * (300 * 1024));
    expect(await readArtifactText(file), contains('仅预览前 256 KB'));
    expect(await file.length(), 300 * 1024);
  });
}
