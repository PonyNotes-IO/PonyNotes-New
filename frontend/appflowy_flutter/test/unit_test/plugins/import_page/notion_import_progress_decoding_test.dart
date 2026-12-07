import 'dart:io';

import 'package:appflowy_backend/protobuf/flowy-folder/import.pb.dart';
import 'package:flutter_test/flutter_test.dart';

/// Checks the protobuf payload used by the Rust-to-Dart import bridge.
void main() {
  test('import status decodes progress and summary from the server payload',
      () {
    final status = ImportZipStatusPB(
      status: ImportZipStatePB.ZipImportProcessing,
      progress: NotionImportProgressPB(
        prepared: 37,
        total: 128,
        lastPage: '会议记录 · 2026-09-30 周会.md',
        currentPage: '会议记录 · 2026-10-01 周会.md',
        saving: false,
      ),
    );

    final bytes = status.writeToBuffer();
    final decoded = ImportZipStatusPB.fromBuffer(bytes);

    expect(decoded.hasProgress(), isTrue);
    expect(decoded.progress.prepared, 37);
    expect(decoded.progress.total, 128);
    expect(decoded.progress.currentPage, '会议记录 · 2026-10-01 周会.md');
    expect(decoded.progress.lastPage, '会议记录 · 2026-09-30 周会.md');
    expect(decoded.progress.saving, isFalse);
    expect(decoded.hasSummary(), isFalse);
  });

  test('completed import decodes the four counts including skipped', () {
    final status = ImportZipStatusPB(
      status: ImportZipStatePB.ZipImportCompleted,
      summary: ImportSummaryPB(
        imported: 345,
        skipped: 12,
        failed: 1,
        attachments: 8,
      ),
    );

    final decoded = ImportZipStatusPB.fromBuffer(status.writeToBuffer());

    expect(decoded.summary.imported, 345);
    expect(decoded.summary.skipped, 12);
    expect(decoded.summary.failed, 1);
    expect(decoded.summary.attachments, 8);
  });

  final dll = File('windows/flutter/dart_ffi/dart_ffi.dll');
  test(
    'the Windows bridge build carries the progress fields',
    () {
      final binary = String.fromCharCodes(dll.readAsBytesSync());
      for (final field in ['current_page', 'last_page', 'prepared']) {
        expect(binary, contains(field),
            reason: 'Rebuild the Windows Rust core');
      }
    },
    skip: !Platform.isWindows || !dll.existsSync(),
  );
}
