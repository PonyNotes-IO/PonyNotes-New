import 'dart:convert';
import 'dart:typed_data';

import 'package:appflowy/features/agent/presentation/agent_office_preview.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_document_detail.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  var calls = 0;
  setUp(() => calls = 0);
  Widget detail(
    String file, {
    bool allowed = true,
    int? size,
    Uint8List? bytes,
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
                  {'content': 'Extracted'},
                ],
                'total': 1,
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

  testWidgets('Office receives original bytes and matching extension',
      (tester) async {
    for (final ext in ['docx', 'xlsx', 'pptx']) {
      final bytes = Uint8List.fromList([1, 2, 3]);
      await tester.pumpWidget(detail('sample.$ext', bytes: bytes));
      await tester.pump();
      await tester.pump();
      final viewer =
          tester.widget<AgentOfficePreview>(find.byType(AgentOfficePreview));
      expect(viewer.extension, '.$ext');
      expect(viewer.bytes, same(bytes));
    }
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
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
  });
}
