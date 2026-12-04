import 'dart:async';

import 'package:appflowy/workspace/presentation/home/menu/sidebar/workspace/_sidebar_import_notion.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/import.pb.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Completer<FlowyResult<ImportSummaryPB, FlowyError>> job;
  late ValueChanged<NotionImportProgressPB> report;
  bool? dialogResult;

  Future<void> open(WidgetTester tester, ThemeData theme) async {
    dialogResult = null;
    job = Completer();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                dialogResult = await showDialog<bool>(
                  context: context,
                  builder: (_) => NotionImporter(
                    filePath: 'private/team/export.zip',
                    runImport: (path, onProgress) {
                      expect(path, 'private/team/export.zip');
                      report = onProgress;
                      return job.future;
                    },
                  ),
                );
              },
              child: const Text('Open import'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open import'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  for (final brightness in Brightness.values) {
    testWidgets('$brightness shows local page progress and the result', (
      tester,
    ) async {
      await open(tester, ThemeData(brightness: brightness));
      expect(find.text('Reading the ZIP on this device…'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('0%'), findsNothing);

      report(
        NotionImportProgressPB(
          prepared: 1,
          total: 4,
          currentPage: 'Second page',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('25%'), findsOneWidget);
      expect(find.text('Processed 1/4 · Second page'), findsOneWidget);
      final fill = tester.widget<FractionallySizedBox>(
        find.byType(FractionallySizedBox),
      );
      expect(fill.widthFactor, 0.25);

      report(NotionImportProgressPB(prepared: 4, total: 4, saving: true));
      await tester.pumpAndSettle();
      expect(find.text('99%'), findsOneWidget);
      expect(find.text('100%'), findsNothing);
      expect(
        find.text('Processed 4/4 · Saving pages and attachments…'),
        findsOneWidget,
      );

      job.complete(
        FlowyResult.success(
          ImportSummaryPB(imported: 2, skipped: 1, failed: 1, attachments: 3),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Notion import progress'), findsNothing);
      expect(find.bySemanticsLabel('Imported: 2'), findsOneWidget);
      expect(find.bySemanticsLabel('Skipped (duplicate): 1'), findsOneWidget);
      expect(find.bySemanticsLabel('Failed: 1'), findsOneWidget);
      expect(find.bySemanticsLabel('Attachments: 3'), findsOneWidget);
      await tester.tap(find.text('Import more'));
      await tester.pumpAndSettle();
      expect(dialogResult, isTrue);
    });
  }

  testWidgets('all skipped explains why without adding a copy action', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await open(tester, ThemeData.dark());
    job.complete(FlowyResult.success(ImportSummaryPB(skipped: 15)));
    await tester.pumpAndSettle();
    expect(find.text('No new pages'), findsOneWidget);
    expect(find.bySemanticsLabel('Notion import progress'), findsNothing);
    expect(
      find.text('These pages already exist in this workspace.'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Skipped (duplicate): 15'), findsOneWidget);
    expect(find.text('Import as copy'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an import error offers another file without showing 100%', (
    tester,
  ) async {
    await open(tester, ThemeData.light());
    job.complete(FlowyResult.failure(FlowyError(msg: 'Disk full')));
    await tester.pumpAndSettle();
    expect(find.text('Import unsuccessful'), findsOneWidget);
    expect(find.text('Disk full'), findsOneWidget);
    expect(find.text('Choose another file'), findsOneWidget);
    expect(find.text('100%'), findsNothing);
  });

  testWidgets('close window leaves the local job running', (tester) async {
    await open(tester, ThemeData.dark());
    await tester.tap(find.text('Close window'));
    await tester.pumpAndSettle();
    expect(find.byType(NotionImporter), findsNothing);
    report(NotionImportProgressPB(prepared: 1, total: 1));
    job.complete(FlowyResult.success(ImportSummaryPB(imported: 1)));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
