import 'dart:convert';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_gallery.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('gallery navigation keeps image, OCR and source together',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    String? opened;
    final requests = <String>[];
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGN4HWoDAAOrAX10h8h4AAAAAElFTkSuQmCC',
    );
    await tester.pumpWidget(
      AppFlowyTheme(
        data: AppFlowyDefaultTheme().light(),
        child: MaterialApp(
          home: Scaffold(
            body: KnowledgeBaseGallery(
              base: KnowledgeBase.fromJson({
                'workspace_id': 'w',
                'name': 'Gallery',
                'visibility': 'private',
              }),
              firstPage: Future.value({
                'images': [
                  for (var i = 1; i <= 3; i++)
                    <String, dynamic>{
                      'id': 'image$i',
                      'document_id': 'doc$i',
                      'title': 'Report $i.pdf',
                      'caption': 'Diagram $i',
                      'ocr_text': 'Page $i',
                      'created_at': '2026-10-30T15:38:35',
                      'is_enabled': true,
                    },
                ],
              }),
              service: KnowledgeBaseService(
                () async => ('https://notes.example/', 'session-token'),
                client: MockClient((request) async {
                  requests.add(jsonDecode(request.body)['image_id'] as String);
                  return http.Response.bytes(
                    bytes,
                    200,
                    headers: {'content-type': 'image/png'},
                  );
                }),
              ),
              onOpenDocument: (id) => opened = id,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Diagram 2'));
    await tester.pumpAndSettle();
    expect(find.text('Page 2'), findsOneWidget);
    expect(find.text('2026/10/30 15:38:35'), findsOneWidget);
    expect(find.text('Enabled'), findsOneWidget);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.tap(find.byTooltip('Copy Text in image'));
    await tester.pump(const Duration(seconds: 2));
    expect(copied, 'Page 2');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pumpAndSettle();
    expect(find.text('125%'), findsOneWidget);
    await tester.tap(find.byTooltip('Zoom out'));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next image'));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('Page 3'), findsOneWidget);
    expect(find.byTooltip('Next image'), findsNothing);
    await tester.tap(find.text('Text in image'));
    await tester.pumpAndSettle();
    expect(find.text('Page 3'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('Page 2'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('1 / 3 · Report 1.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('Page 1'), findsOneWidget);
    await tester.tap(find.byTooltip('Image information'));
    await tester.pumpAndSettle();
    expect(find.text('Details'), findsNothing);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Image information'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open source document'));
    await tester.pumpAndSettle();
    expect(opened, 'doc1');
    expect(requests, hasLength(3));
  });
}
