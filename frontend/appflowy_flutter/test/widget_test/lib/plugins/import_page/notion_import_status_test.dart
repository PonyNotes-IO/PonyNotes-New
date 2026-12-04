import 'dart:async';

import 'package:appflowy/workspace/presentation/home/menu/sidebar/workspace/_sidebar_import_notion.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/import.pb.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Completer<FlowyResult<ImportZipTaskPB, FlowyError>> upload;
  late ImportZipStatePB cloudState;
  NotionImportProgressPB? cloudProgress;
  late int statusReads;
  bool? dialogResult;
  late int uploads;

  setUp(() {
    dialogResult = null;
    uploads = 0;
    statusReads = 0;
    cloudState = ImportZipStatePB.ZipImportProcessing;
    cloudProgress = null;
  });

  Future<void> open(
    WidgetTester tester,
    ThemeData theme, {
    bool Function()? statusError,
    ImportSummaryPB? summary,
    bool reduceMotion = false,
  }) async {
    upload = Completer();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: (context, child) => MediaQuery(
          data:
              MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                dialogResult = await showDialog<bool>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => NotionImporter(
                    filePath: 'private/team/export.zip',
                    upload: (path) {
                      expect(path, 'private/team/export.zip');
                      uploads++;
                      return upload.future;
                    },
                    readStatus: (task) async {
                      expect(task.taskId, 'import-1');
                      statusReads++;
                      if (statusError?.call() == true) {
                        return FlowyResult.failure(FlowyError(msg: 'offline'));
                      }
                      return FlowyResult.success(
                        ImportZipStatusPB(
                          status: cloudState,
                          progress: cloudProgress,
                          summary:
                              cloudState == ImportZipStatePB.ZipImportCompleted
                                  ? summary
                                  : null,
                        ),
                      );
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
    await tester.pump(const Duration(milliseconds: 200));
  }

  void uploaded() =>
      upload.complete(FlowyResult.success(ImportZipTaskPB(taskId: 'import-1')));

  for (final brightness in Brightness.values) {
    testWidgets('$brightness uses one numeric bar until the result', (
      tester,
    ) async {
      await open(
        tester,
        ThemeData(brightness: brightness),
        summary: ImportSummaryPB(
          imported: 12,
          skipped: 4,
          failed: 1,
          attachments: 3,
        ),
      );
      final progress =
          find.bySemanticsLabel('Estimated Notion import progress');
      final fill = find.descendant(
        of: progress,
        matching: find.byType(FractionallySizedBox),
      );
      double width() => tester.widget<FractionallySizedBox>(fill).widthFactor!;
      expect(progress, findsOneWidget);
      final uploading = width();
      expect(uploading, greaterThan(0));
      expect(find.textContaining('Uploading export.zip'), findsOneWidget);
      expect(find.textContaining('private/team'), findsNothing);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Close window'),
            )
            .onPressed,
        isNull,
      );
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byType(NotionImporter), findsOneWidget);

      expect(statusReads, 0);
      uploaded();
      await tester.pump();
      expect(statusReads, 1);
      expect(find.text('ZIP uploaded. Preparing the import…'), findsOneWidget);
      expect(find.text('Close window'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(width(), greaterThan(uploading));
      final decoration = tester
          .widget<DecoratedBox>(
            find.descendant(of: fill, matching: find.byType(DecoratedBox)),
          )
          .decoration as ShapeDecoration;
      expect(decoration.gradient?.colors, const [
        Color(0xFFFF3800),
        Color(0xFFFF009F),
      ]);

      cloudProgress = NotionImportProgressPB(
        prepared: 51,
        total: 99,
        currentPage: 'Weekly notes.md',
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Imported 51/99 · Weekly notes.md'), findsOneWidget);
      final beforeSaving = width();
      expect(beforeSaving, lessThan(0.51));
      expect(find.text('Done'), findsNothing);

      cloudProgress =
          NotionImportProgressPB(prepared: 99, total: 99, saving: true);
      await tester.pump(const Duration(seconds: 40));
      expect(
        find.text('Imported 99/99 · Saving pages and attachments…'),
        findsOneWidget,
      );
      expect(find.text('95%'), findsOneWidget);
      expect(find.text('100%'), findsNothing);

      cloudState = ImportZipStatePB.ZipImportCompleted;
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('100%'), findsNothing);
      await tester.pumpAndSettle();
      expect(uploads, 1);
      expect(progress, findsNothing);
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('Import complete'), findsOneWidget);
      expect(find.text('Import more'), findsOneWidget);
      expect(find.text('Imported'), findsOneWidget);
      expect(find.text('Skipped (duplicate)'), findsOneWidget);
      expect(find.text('Failed'), findsOneWidget);
      expect(find.text('Attachments'), findsOneWidget);
      expect(find.text('—'), findsNothing);
      // Four cards: imported, skipped, failed and attachments.
      for (final count in ['12', '4', '1', '3']) {
        expect(find.text(count), findsOneWidget);
      }
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(NotionImporter), findsNothing);
      expect(dialogResult, isNull);
    });
  }

  testWidgets('reduced motion keeps the estimate still until success', (
    tester,
  ) async {
    await open(tester, ThemeData.dark(), reduceMotion: true);
    uploaded();
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('3%'), findsOneWidget);
    expect(find.text('100%'), findsNothing);

    cloudState = ImportZipStatePB.ZipImportCompleted;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('completion without a summary explains the missing counts', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await open(tester, ThemeData.light());
    cloudState = ImportZipStatePB.ZipImportCompleted;
    uploaded();
    await tester.pumpAndSettle();
    expect(find.text('Import complete'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    expect(find.text('—'), findsNothing);
    expect(find.text('0'), findsNothing);
    expect(
      find.textContaining('The server did not return counts'),
      findsOneWidget,
    );
    expect(
      find.text('Find your imported content under Private in this workspace.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Import more returns to selection after a successful import', (
    tester,
  ) async {
    await open(
      tester,
      ThemeData.light(),
      summary: ImportSummaryPB(
        imported: 3,
        skipped: 2,
        failed: 1,
        attachments: 0,
      ),
    );
    cloudState = ImportZipStatePB.ZipImportCompleted;
    uploaded();
    await tester.pumpAndSettle();
    expect(statusReads, 1);
    expect(find.bySemanticsLabel('Imported: 3'), findsOneWidget);
    expect(find.bySemanticsLabel('Skipped (duplicate): 2'), findsOneWidget);
    expect(find.bySemanticsLabel('Failed: 1'), findsOneWidget);
    expect(find.bySemanticsLabel('Attachments: 0'), findsOneWidget);
    await tester.tap(find.text('Import more'));
    await tester.pumpAndSettle();
    expect(dialogResult, isTrue);
    expect(uploads, 1);
  });

  testWidgets('submission failure shows its reason and asks for a new file', (
    tester,
  ) async {
    await open(tester, ThemeData.dark());
    upload.complete(FlowyResult.failure(FlowyError(msg: 'Upload rejected')));
    await tester.pumpAndSettle();

    expect(find.text('Could not submit Notion import'), findsOneWidget);
    expect(find.text('Upload rejected'), findsOneWidget);
    await tester.tap(find.text('Choose another file'));
    await tester.pumpAndSettle();
    expect(dialogResult, isTrue);
    expect(uploads, 1);
  });

  testWidgets('can close progress without polling after the dialog closes', (
    tester,
  ) async {
    await open(tester, ThemeData.dark());
    uploaded();
    await tester.pump();
    await tester.tap(find.text('Close window'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    expect(find.byType(NotionImporter), findsNothing);
    expect(statusReads, 1);
    expect(dialogResult, isNull);
  });

  testWidgets('a status lookup failure retries without uploading again', (
    tester,
  ) async {
    var offline = true;
    await open(tester, ThemeData.light(), statusError: () => offline);
    uploaded();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Import status unavailable'), findsOneWidget);
    expect(find.text('Choose another file'), findsNothing);

    offline = false;
    cloudState = ImportZipStatePB.ZipImportFailed;
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('Import failed'), findsOneWidget);
    expect(find.text('Choose another file'), findsOneWidget);
    expect(find.text('Done'), findsNothing);
    expect(find.text('100%'), findsNothing);
    expect(uploads, 1);
  });
}
