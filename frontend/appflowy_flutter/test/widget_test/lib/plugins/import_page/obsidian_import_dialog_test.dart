import 'dart:async';

import 'package:appflowy/plugins/import_page/obsidian_import_dialog.dart';
import 'package:appflowy/plugins/import_page/obsidian_import_service.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:flowy_infra/file_picker/file_picker_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FolderPicker extends FilePickerService {
  final result = Completer<String?>();

  @override
  Future<String?> getDirectoryPath({String? title}) => result.future;
}

void main() {
  testWidgets('folder picker keeps the dialog open until selection ends', (
    tester,
  ) async {
    final picker = await _openVault(tester);

    final choose = find.widgetWithText(TextButton, 'Choose a vault folder');
    final cancel = find.widgetWithText(OutlinedButton, 'Cancel');
    await tester.tap(choose);
    await tester.pump();

    expect(tester.widget<TextButton>(choose).onPressed, isNull);
    expect(tester.widget<OutlinedButton>(cancel).onPressed, isNull);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(ObsidianImportDialog), findsOneWidget);

    picker.result.complete(null);
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(choose).onPressed, isNotNull);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.byType(ObsidianImportDialog), findsNothing);
  });

  for (final brightness in Brightness.values) {
    testWidgets('$brightness displays real progress and the result',
        (tester) async {
      final job = Completer<ObsidianImportSummary>();
      late ValueChanged<ObsidianImportProgress> report;
      final picker = await _openVault(
        tester,
        brightness: brightness,
        runImport: (path, onProgress) {
          expect(path, 'private/My vault');
          report = onProgress;
          return job.future;
        },
      );
      picker.result.complete('private/My vault');
      await tester.pump();
      expect(find.text('Reading Markdown notes…'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('0%'), findsOneWidget);
      report(
        (processedNotes: 0, totalNotes: 2, lastNote: null),
      );
      await tester.pump();
      expect(find.text('0%'), findsOneWidget);
      report(
        (processedNotes: 1, totalNotes: 2, lastNote: 'Plan.md'),
      );
      await tester.pumpAndSettle();
      expect(find.text('50%'), findsOneWidget);
      expect(
        find.text('Processed 1/2 notes. Last imported: Plan.md'),
        findsOneWidget,
      );
      expect(find.text('Done'), findsNothing);
      expect(find.textContaining('private/'), findsNothing);
      job.complete((imported: 2, skipped: 1, failed: 0, error: null));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Obsidian import progress'), findsNothing);
      expect(
        find.textContaining('Location: External Import → My vault'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Imported: 2'), findsOneWidget);
      expect(find.bySemanticsLabel('Skipped (duplicate): 1'), findsOneWidget);
      expect(find.bySemanticsLabel('Failed: 0'), findsOneWidget);
      expect(find.bySemanticsLabel('Attached files: 0'), findsOneWidget);
      expect(
        find.textContaining('Attachments were not copied.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Import more'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a vault folder'), findsOneWidget);
      expect(find.bySemanticsLabel('Imported: 2'), findsNothing);
    });
  }

  testWidgets('only duplicates shows no new notes', (tester) async {
    final picker = await _openVault(
      tester,
      runImport: (_, __) async =>
          (imported: 0, skipped: 5, failed: 0, error: null),
    );
    picker.result.complete('My vault');
    await tester.pumpAndSettle();
    expect(find.text('No new notes'), findsOneWidget);
    expect(find.bySemanticsLabel('Skipped (duplicate): 5'), findsOneWidget);
    expect(find.bySemanticsLabel('Obsidian import progress'), findsNothing);
  });

  testWidgets('job completes after the progress window is closed',
      (tester) async {
    final job = Completer<ObsidianImportSummary>();
    final results = <ObsidianImportSummary?>[];
    final picker = await _openVault(
      tester,
      runImport: (_, __) => job.future,
      onBackgroundResult: results.add,
    );
    picker.result.complete('My vault');
    await tester.pump();
    await tester.tap(find.text('Close window'));
    job.complete(
      (imported: 2, skipped: 1, failed: 0, error: null),
    ); // Even if it completes while the route is still animating out.
    await tester.pumpAndSettle();
    expect(find.byType(ObsidianImportDialog), findsNothing);
    expect(results.single?.imported, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'interrupted import displays the error and can choose another vault',
      (tester) async {
    final job = Completer<ObsidianImportSummary>();
    final picker = await _openVault(
      tester,
      runImport: (_, __) => job.future,
    );
    picker.result.complete('My vault');
    await tester.pump();
    job.complete((imported: 2, skipped: 1, failed: 3, error: 'Disk full'));
    await tester.pumpAndSettle();
    expect(find.text('Import interrupted'), findsOneWidget);
    expect(find.textContaining('Disk full'), findsOneWidget);
    expect(find.bySemanticsLabel('Imported: 2'), findsOneWidget);
    expect(find.bySemanticsLabel('Skipped (duplicate): 1'), findsOneWidget);
    expect(find.bySemanticsLabel('Failed: 3'), findsOneWidget);
    expect(find.text('100%'), findsNothing);
    await tester.tap(find.text('Choose another folder'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a vault folder'), findsOneWidget);
    expect(find.textContaining('Disk full'), findsNothing);
  });
}

Future<_FolderPicker> _openVault(
  WidgetTester tester, {
  Brightness brightness = Brightness.dark,
  Future<ObsidianImportSummary> Function(
    String,
    ValueChanged<ObsidianImportProgress>,
  )? runImport,
  ValueChanged<ObsidianImportSummary?>? onBackgroundResult,
}) async {
  final picker = _FolderPicker();
  getIt.pushNewScope();
  addTearDown(getIt.popScope);
  getIt.registerSingleton<FilePickerService>(picker);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (_) => runImport == null
                  ? const ObsidianImportDialog()
                  : ObsidianImportDialog(
                      runImport: runImport,
                      onBackgroundResult: onBackgroundResult,
                    ),
            ),
            child: const Text('Open import'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open import'));
  await tester.pumpAndSettle();
  if (runImport != null) {
    await tester.tap(find.text('Choose a vault folder'));
    await tester.pump();
  }
  return picker;
}
