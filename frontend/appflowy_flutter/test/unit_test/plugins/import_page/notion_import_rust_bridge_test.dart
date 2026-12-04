import 'dart:io';

import 'package:appflowy_backend/protobuf/flowy-folder/import.pb.dart';
import 'package:flutter_test/flutter_test.dart';

/// Decodes `fixtures/import_status_progress.pb`, which the Rust bridge produced
/// from its own `ImportZipStatusPB` (see the `encoded_status_round_trips_...`
/// test in `flowy-folder/src/entities/import.rs`, run with `FLOWY_DUMP_PB_DIR`).
///
/// A mismatch between the Rust struct and this generated Dart class is exactly
/// what makes the import dialog fall back to a rolling bar: the bytes arrive but
/// `hasProgress()` stays false.
void main() {
  test('Dart decodes progress encoded by the Rust bridge', () {
    final file = File(
      'test/unit_test/plugins/import_page/fixtures/import_status_progress.pb',
    );
    expect(file.existsSync(), isTrue, reason: 'run from the Flutter app root');

    final status = ImportZipStatusPB.fromBuffer(file.readAsBytesSync());

    expect(status.status, ImportZipStatePB.ZipImportProcessing);
    expect(status.hasProgress(), isTrue, reason: 'Rust bytes carried no progress');
    expect(status.progress.prepared, 37);
    expect(status.progress.total, 128);
    expect(status.progress.currentPage, 'Weekly notes.md');
    expect(status.progress.lastPage, 'Previous.md');
    expect(status.progress.saving, isFalse);
  });
}