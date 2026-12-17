import 'dart:convert';
import 'dart:typed_data';

import 'package:appflowy/features/agent/presentation/agent_office_preview.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_document_detail.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../features/agent/artifact_test_helpers.dart';

void main() {
  var calls = 0;
  setUp(() => calls = 0);
  Widget detail(
    String file, {
    bool allowed = true,
    int? size,
    Uint8List? bytes,
    List<String> blocks = const ['Extracted'],
  }) =>
      AppFlowyTheme(
        data: AppFlowyDefaultTheme().light(),
        child: MaterialApp(
          home: Scaffold(
            body: KnowledgeBaseDocumentDetail(
              key: ValueKey(file),
              entry: const {'type': 'file', 'title': 'Renamed'},
              preview: Future.value({
                'file_name': file,
                'file_size': size,
                'can_download': allowed,
                'status': 'completed',
                'has_chunks': true,
              }),
              showProperties: false,
              onAddTag: null,
              onDownload: null,
              downloading: false,
              onRefresh: () {},
              generatingSummary: false,
              onGenerateSummary: null,
              loadImage: (_, __) async => Uint8List(0),
              loadChunks: (_) async => {
                'chunks': [
                  for (final block in blocks) {'content': block},
                ],
                'total': blocks.length,
              },
              loadOriginal: () async {
                calls++;
                return bytes ?? utf8.encode(r'''# Original

| Name | Amount |
| --- | --- |
| Rent | 100 |

Inline $x^2$ and `code`.

$$
\frac{1}{2}
$$

```dart
print(42);
```''');
              },
            ),
          ),
        ),
      );

  testWidgets(
      'Markdown keeps tables and equations across chunks and reuses the original',
      (tester) async {
    await tester.pumpWidget(detail('Report.MD'));
    await tester.pumpAndSettle();
    expect(find.byType(Table), findsOneWidget);
    expect(find.byType(Math), findsNWidgets(2));
    expect(find.text('Extracted', findRichText: true), findsNothing);
    await tester.tap(find.text('View chunks'));
    await tester.pumpAndSettle();
    expect(find.text('Extracted', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(find.byType(Table), findsOneWidget);
    expect(calls, 1);
  });

  testWidgets(
      'Wheel stays in the document at both edges and outside scrolls only the page',
      (tester) async {
    final lines = 'Document line\n' * 100;
    for (final ext in ['html', 'txt', 'doc']) {
      await tester.pumpWidget(
        detail(
          'long.$ext',
          bytes: utf8.encode(ext == 'html' ? '<p>Line</p>' * 100 : lines),
          blocks: [lines],
        ),
      );
      await settleArtifactFiles(tester);
      final scrollables = find.byType(Scrollable);
      final page = tester.state<ScrollableState>(scrollables.first).position;
      final document = tester.state<ScrollableState>(scrollables.last).position;
      expect(page.maxScrollExtent, greaterThan(0));
      expect(document, isNot(same(page)));
      final inside = tester.getCenter(scrollables.last);
      Future<void> wheel(Offset position, double delta) async {
        await tester.sendEventToBinding(
          PointerScrollEvent(position: position, scrollDelta: Offset(0, delta)),
        );
        await tester.pump();
      }

      await wheel(inside, 50);
      expect(document.pixels, 50);
      expect(page.pixels, 0);
      await wheel(inside, 100000);
      await wheel(inside, 100);
      expect(document.pixels, document.maxScrollExtent);
      expect(page.pixels, 0);
      await wheel(const Offset(10, 300), 20);
      expect(page.pixels, 20);
      expect(document.pixels, document.maxScrollExtent);
      await wheel(inside, -100000);
      await wheel(inside, -100);
      expect(document.pixels, 0);
      expect(page.pixels, 20);
    }
  });

  testWidgets(
      'Horizontal scrolling and chunk scrolling stay inside the preview',
      (tester) async {
    await tester.pumpWidget(
      detail(
        'wide.json',
        bytes: utf8.encode(jsonEncode(List.filled(80, 'data' * 100))),
        blocks: List.filled(8, 'Chunk text\n' * 10),
      ),
    );
    await tester.pumpAndSettle();
    final scrollables = find.byType(Scrollable);
    final page = tester.state<ScrollableState>(scrollables.first).position;
    final viewport = find
        .byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        )
        .last;
    final vertical = tester.state<ScrollableState>(viewport).position;
    final horizontal = tester.state<ScrollableState>(scrollables.last).position;
    final inside = tester.getCenter(viewport);
    await tester.sendEventToBinding(
      PointerScrollEvent(position: inside, scrollDelta: const Offset(60, 0)),
    );
    await tester.pump();
    expect(horizontal.pixels, 60);
    expect(vertical.pixels, 0);
    await tester.sendEventToBinding(
      PointerScrollEvent(position: inside, scrollDelta: const Offset(0, 80)),
    );
    await tester.pump();
    expect(vertical.pixels, 80);
    expect(page.pixels, 0);
    await tester.tap(find.text('View chunks'));
    await tester.pumpAndSettle();
    final chunks = tester.state<ScrollableState>(viewport).position;
    await tester.sendEventToBinding(
      PointerScrollEvent(position: inside, scrollDelta: const Offset(0, 100)),
    );
    await tester.pump();
    expect(chunks.pixels, 100);
    expect(page.pixels, 0);
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(vertical.pixels, 80);
    expect(horizontal.pixels, 60);
  });

  testWidgets('no original requests without access or over the Office limit',
      (tester) async {
    for (final view in [
      detail('hidden.docx', allowed: false),
      detail('large.xlsx', size: 17000000),
    ]) {
      await tester.pumpWidget(view);
      await tester.pumpAndSettle();
      expect(find.text('Extracted', findRichText: true), findsOneWidget);
    }
    expect(calls, 0);
  });

  testWidgets('broken original falls back and allows retry', (tester) async {
    await tester
        .pumpWidget(detail('broken.md', bytes: Uint8List.fromList([255])));
    await tester.pumpAndSettle();
    expect(find.text('Extracted', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets('Plain text stays literal and JSON preserves number spelling',
      (tester) async {
    const text = '# 文本\n    **原文**';
    await tester.pumpWidget(detail('readme.txt', bytes: utf8.encode(text)));
    await tester.pumpAndSettle();
    expect(find.text(text), findsOneWidget);
    await tester.pumpWidget(
      detail('values.json', bytes: utf8.encode('{"value":1.20}')),
    );
    await tester.pumpAndSettle();
    expect(find.text('{\n  "value": 1.20\n}'), findsOneWidget);
  });

  testWidgets('HTML is static and TIFF decodes the first frame',
      (tester) async {
    await tester.pumpWidget(
      detail(
        'page.html',
        bytes: utf8.encode('<p>Report</p><script>Hidden</script>'),
      ),
    );
    await settleArtifactFiles(tester);
    expect(find.text('Report', findRichText: true), findsOneWidget);
    expect(find.text('Hidden', findRichText: true), findsNothing);
    await tester.pumpWidget(
      detail(
        'scan.tiff',
        bytes: img.encodeTiff(img.Image(width: 10, height: 8)),
      ),
    );
    await settleArtifactFiles(tester);
    expect(find.text('TIFF · First page'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('Embedded HTML images keep their proportions in square frames',
      (tester) async {
    final png = img.encodePng(img.Image(width: 100, height: 50));
    for (final ext in ['html', 'htm']) {
      await tester.pumpWidget(
        detail(
          'test.$ext',
          bytes: utf8.encode(
            '<img width="300" height="300" src="data:image/png;base64,${base64Encode(png)}">',
          ),
        ),
      );
      await settleArtifactFiles(tester);
      expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.contain);
    }
  });

  testWidgets('Legacy Office uses extracted content without a wasted download',
      (tester) async {
    for (final ext in ['ppt', 'doc', 'xls']) {
      await tester.pumpWidget(detail('legacy.$ext'));
      await tester.pumpAndSettle();
      expect(find.text('Extracted', findRichText: true), findsOneWidget);
    }
    expect(calls, 0);
  });

  testWidgets(
      'Office and delimited tables receive original bytes and extension',
      (tester) async {
    for (final ext in ['docx', 'xlsx', 'pptx', 'csv', 'tsv']) {
      final bytes = Uint8List.fromList([1, 2, 3]);
      await tester.pumpWidget(detail('sample.$ext', bytes: bytes));
      await tester.pump();
      await tester.pump();
      final viewer =
          tester.widget<AgentOfficePreview>(find.byType(AgentOfficePreview));
      expect(viewer.extension, '.$ext');
      expect(viewer.bytes, same(bytes));
      final state = tester.state(find.byType(AgentOfficePreview));
      await tester.tap(find.text('View chunks'));
      await tester.pump();
      expect(find.byType(AgentOfficePreview), findsNothing);
      await tester.tap(find.text('Preview'));
      await tester.pump();
      expect(tester.state(find.byType(AgentOfficePreview)), same(state));
    }
    expect(calls, 5);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'audio uses the original only on demand and retains its transcript',
      (tester) async {
    for (final ext in ['mp3', 'flac', 'wav', 'm4a', 'ogg', 'aac', 'opus']) {
      await tester.pumpWidget(detail('audio.$ext'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(find.text('Extracted', findRichText: true), findsOneWidget);
    }
    expect(calls, 0);
    await tester.pumpWidget(detail('audio.opus', allowed: false));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Play'), findsNothing);
  });

  testWidgets('Macro-enabled Office uses the static renderer', (tester) async {
    for (final ext in ['doc', 'xls', 'ppt']) {
      await tester.pumpWidget(detail('report.${ext}m'));
      await tester.pump();
      await tester.pump();
      final viewer =
          tester.widget<AgentOfficePreview>(find.byType(AgentOfficePreview));
      expect(viewer.extension, '.${ext}x');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Parsed sheet keeps missing cells, literal values and raw chunks',
      (tester) async {
    for (final ext in ['xls', 'ods']) {
      await tester.pumpWidget(
        detail(
          'report.$ext',
          blocks: const [
            'A: 001,C: 1,200',
            'B: 完成,C: 20%',
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Table), findsOneWidget);
      expect(find.text('001'), findsOneWidget);
      expect(find.text('1,200'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('1,200')).dx,
        tester.getTopLeft(find.text('20%')).dx,
      );
      await tester.tap(find.text('View chunks'));
      await tester.pumpAndSettle();
      expect(find.byType(Table), findsNothing);
      expect(find.text('A: 001,C: 1,200', findRichText: true), findsOneWidget);
    }
    expect(calls, 0);
  });

  testWidgets('Parsed tables stay together in narrow previews', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final ext in ['doc', 'odt', 'rtf', 'ppt', 'odp', 'mhtml']) {
      await tester.pumpWidget(
        detail(
          'report.$ext',
          blocks: [
            '| Name | Memo |\n| --- | --- |',
            '| Rent | ${'Long note ' * 20} |',
          ],
        ),
      );
      await tester.pumpAndSettle();
      final table = tester.widget<Table>(find.byType(Table));
      expect(table.children.length, 2);
      expect(tester.getSize(find.byType(Table)).width, lessThanOrEqualTo(560));
      expect(tester.takeException(), isNull);
    }
    expect(calls, 0);
  });

  testWidgets('Transcripts keep punctuation and numbers as spoken',
      (tester) async {
    const text = '# 1. **sample**';
    await tester.pumpWidget(detail('voice.ogg', blocks: const [text]));
    await tester.pumpAndSettle();
    expect(find.text(text), findsOneWidget);
  });

  testWidgets('image opens in a zoomable viewer', (tester) async {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    await tester.pumpWidget(detail('photo.PNG', bytes: bytes));
    await tester.pump();
    await tester.pump();
    final image = find.byType(Image);
    await tester.runAsync(
      () => precacheImage(
        tester.widget<Image>(image).image,
        tester.element(image),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(image);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byTooltip('Image information'), findsNothing);
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pumpAndSettle();
    expect(find.text('125%'), findsOneWidget);
    await tester.tap(find.text('125%'));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
  });
}
