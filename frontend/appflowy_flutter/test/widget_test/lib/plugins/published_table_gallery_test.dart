import 'package:appflowy/plugins/database/widgets/published_table_gallery.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
        MaterialApp(
          home: Material(
            child:
                Center(child: SizedBox(width: 280, height: 260, child: child)),
          ),
        ),
      );

  testWidgets('table preserves CSS alpha, runs, order and scrollable widths',
      (tester) async {
    await show(
      tester,
      const PublishedSimpleTable(
        snapshot: {
          'widths': [220, null],
          'rows': [
            [
              {
                'header': true,
                'background': '#12345680',
                'align': 'right',
                'runs': [
                  {'text': 'First\nline', 'italic': true},
                  {'text': ' blocked', 'href': 'javascript:alert(1)'},
                ],
              },
              {
                'runs': [
                  {'text': 'Second', 'href': 'https://example.com'},
                ],
              },
            ],
          ],
        },
      ),
    );

    final first = find.text('First\nline blocked');
    final text = tester.widget<Text>(first);
    final runs = (text.textSpan! as TextSpan).children!.cast<TextSpan>();
    expect(text.textAlign, TextAlign.right);
    expect(runs.first.style!.fontStyle, FontStyle.italic);
    expect(runs.last.recognizer, isNull);
    expect(
      find.ancestor(
        of: first,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container && widget.color == const Color(0x80123456),
        ),
      ),
      findsOneWidget,
    );
    final second = find.text('Second');
    final secondX = tester.getTopLeft(second).dx;
    expect(secondX - tester.getTopLeft(first).dx, 220);
    final secondText = tester.widget<Text>(second);
    final linkedRun = (secondText.textSpan! as TextSpan).children!.single;
    expect((linkedRun as TextSpan).recognizer, isNotNull);
    await tester.drag(first, const Offset(-110, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(second).dx, lessThan(secondX));
    expect(tester.takeException(), isNull);
  });

  testWidgets('centered thumbnails select without opening the full photo',
      (tester) async {
    String? opened;
    await show(
      tester,
      PublishedPhotoGallery(
        snapshot: const {
          'gallery_layout': 0,
          'photos': [
            {'kind': 'image', 'name': 'Lake'},
            {'kind': 'image', 'name': 'Forest'},
          ],
        },
        asset: (raw) {
          final name = (raw! as Map)['name'] as String;
          return TextButton(onPressed: () => opened = name, child: Text(name));
        },
        thumbnail: (raw) => Text('Preview ${(raw! as Map)['name']}'),
      ),
    );

    final first = find.text('Preview Lake');
    final second = find.text('Preview Forest');
    final center = tester.getCenter(find.byType(PublishedPhotoGallery));
    expect(tester.getCenter(first).dy, greaterThan(center.dy));
    expect(tester.getCenter(first).dy, tester.getCenter(second).dy);
    expect(
      (tester.getCenter(first).dx + tester.getCenter(second).dx) / 2,
      center.dx,
    );
    await tester.tapAt(tester.getCenter(second));
    await tester.pumpAndSettle();
    expect(opened, isNull);
    expect(find.text('Lake'), findsNothing);
    expect(
      find.ancestor(
        of: second,
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Forest'));
    expect(opened, 'Forest');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('Lake'), findsOneWidget);
    await tester.drag(find.text('Lake'), const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(find.text('Forest'), findsOneWidget);
    expect(opened, 'Forest');
  });

  testWidgets(
      'long galleries scroll to the selection and tolerate missing photos',
      (tester) async {
    await show(
      tester,
      PublishedPhotoGallery(
        snapshot: {
          'photos': [
            for (var i = 0; i < 8; i++) i,
            {'name': 'Unavailable image with a very long name'},
            null,
          ],
        },
        asset: (raw) => raw is int ? Text('Photo $raw') : null,
        thumbnail: (raw) => raw is int ? Text('Thumb $raw') : null,
      ),
    );
    for (var i = 0; i < 9; i++) {
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();
    }
    expect(find.text('图片不可用'), findsNWidgets(2));
    expect(find.text('Thumb 0'), findsNothing);
    await tester.tapAt(
      tester.getCenter(find.text('Unavailable image with a very long name')),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Unavailable image with a very long name'),
      findsNWidgets(2),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('grid remains directly openable without browser thumbnails',
      (tester) async {
    String? opened;
    await show(
      tester,
      PublishedPhotoGallery(
        snapshot: const {
          'gallery_layout': 1,
          'photos': ['One', 'Two'],
        },
        asset: (raw) => TextButton(
          onPressed: () => opened = raw as String?,
          child: Text('$raw'),
        ),
        thumbnail: (_) => const Text('Preview'),
      ),
    );
    expect(find.text('Preview'), findsNothing);
    await tester.tap(find.text('Two'));
    expect(opened, 'Two');
  });
}
