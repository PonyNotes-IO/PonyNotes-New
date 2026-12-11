import 'dart:io';

import 'package:appflowy/plugins/knowledge_base/knowledge_base_folder_archive.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory parent;
  late Directory source;
  setUp(() {
    parent = Directory.systemTemp.createTempSync('kb-archive-test-');
    source = Directory(p.join(parent.path, 'Picked directory'))..createSync();
  });
  tearDown(() => parent.deleteSync(recursive: true));

  test('empty root is represented only by the manifest name', () async {
    final archive = await KnowledgeBaseFolderArchive.prepare(source.path);
    addTearDown(archive.dispose);
    expect(archive.name, 'Picked directory');
    expect(archive.entries, isEmpty);
    expect(ZipDecoder().decodeBytes(archive.file.readAsBytesSync()), isEmpty);
    await archive.dispose();
    expect(archive.file.existsSync(), isFalse);
    expect(source.existsSync(), isTrue);
  });

  test('symlinks and hidden subtrees are excluded', () async {
    final outside = Directory(p.join(parent.path, 'outside'))..createSync();
    final target = File(p.join(outside.path, 'secret.md'))
      ..writeAsStringSync('outside');
    final hidden = Directory(p.join(source.path, '.hidden'))..createSync();
    File(p.join(hidden.path, 'secret.md')).writeAsStringSync('hidden');
    File(p.join(source.path, 'visible.md')).writeAsStringSync('visible');
    // File symlinks on Windows may require developer mode/admin rights.
    if (!Platform.isWindows) {
      Link(p.join(source.path, 'target.md')).createSync(target.path);
    }
    Link(p.join(source.path, 'outside')).createSync(outside.path);
    final archive = await KnowledgeBaseFolderArchive.prepare(source.path);
    addTearDown(archive.dispose);
    expect(archive.entries.map((entry) => entry.path), ['visible.md']);
  });

  const mib = 1024 * 1024;
  void createFile(String name, int size) {
    final file = File(p.join(source.path, name)).openSync(mode: FileMode.write);
    try {
      file.truncateSync(size);
    } finally {
      file.closeSync();
    }
  }

  test('the 50 MiB per-file limit is checked before compression', () async {
    createFile('too-large.md', 50 * mib + 1);
    await expectLater(KnowledgeBaseFolderArchive.prepare(source.path),
        throwsA(FolderArchiveError.fileTooLarge));
  });

  test('the 200 MiB unpacked limit is checked before compression', () async {
    for (var i = 0; i < 4; i++) {
      createFile('$i.md', 50 * mib);
    }
    createFile('extra.md', 1);
    await expectLater(KnowledgeBaseFolderArchive.prepare(source.path),
        throwsA(FolderArchiveError.contentsTooLarge));
  });

  test('the 1,000-entry limit includes directories', () async {
    for (var i = 0; i < 1001; i++) {
      Directory(p.join(source.path, '$i')).createSync();
    }
    await expectLater(KnowledgeBaseFolderArchive.prepare(source.path),
        throwsA(FolderArchiveError.tooManyEntries));
  });
}
