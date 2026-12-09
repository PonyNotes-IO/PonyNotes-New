import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'knowledge_base_folder_attributes_stub.dart'
    if (dart.library.ffi) 'knowledge_base_folder_attributes.dart';

const _mib = 1024 * 1024;

// Links and hidden entries are excluded, including entire hidden subtrees.
enum FolderArchiveError implements Exception {
  invalidPath,
  tooManyEntries,
  fileTooLarge,
  contentsTooLarge,
  archiveTooLarge,
  contentsChanged,
}

class FolderArchiveEntry {
  const FolderArchiveEntry(this.path, {this.size, this.sha256});

  final String path;
  final int? size;
  final String? sha256;
  bool get isDirectory => size == null;

  Map<String, Object> toJson() => {
        'path': path,
        'kind': isDirectory ? 'directory' : 'file',
        if (size != null) 'size': size!,
        if (sha256 != null) 'sha256': sha256!,
      };
}

class KnowledgeBaseFolderArchive {
  const KnowledgeBaseFolderArchive._(
    this.file,
    this.name,
    this.entries,
    this.size,
  );

  final File file;
  final String name;
  final List<FolderArchiveEntry> entries;
  final int size;

  static Future<KnowledgeBaseFolderArchive> prepare(String source) =>
      Isolate.run(() => _prepare(source));

  Stream<List<int>> openRead() => file.openRead();

  Future<void> dispose() => _deleteTemporaryDirectory(file.parent);
}

KnowledgeBaseFolderArchive _prepare(String source) {
  final root = p.normalize(p.absolute(source));
  final name = p.basename(root);
  if (p.rootPrefix(root) == root ||
      !_safeSegment(name) ||
      name.trim() != name ||
      utf8.encode(name).length > 128 ||
      FileSystemEntity.typeSync(root, followLinks: false) !=
          FileSystemEntityType.directory ||
      skipFolderEntityByAttributes(root)) {
    throw FolderArchiveError.invalidPath;
  }

  final sources = <(String, String, int?)>[];
  var total = 0;
  void walk(String directory, String prefix) {
    for (final entity in Directory(directory).listSync(followLinks: false)) {
      final name = p.basename(entity.path);
      if (name.startsWith('.') || entity is Link) continue;
      if (!_safeSegment(name)) throw FolderArchiveError.invalidPath;
      if (skipFolderEntityByAttributes(entity.path)) continue;
      final path = '$prefix$name';
      if (utf8.encode(path).length > 1024) throw FolderArchiveError.invalidPath;
      if (sources.length >= 1000) throw FolderArchiveError.tooManyEntries;
      if (entity is Directory) {
        sources.add((path, entity.path, null));
        walk(entity.path, '$path/');
      } else if (entity is File) {
        final stat = entity.statSync();
        if (stat.type != FileSystemEntityType.file) {
          throw FolderArchiveError.invalidPath;
        }
        final size = stat.size;
        if (size > 50 * _mib) throw FolderArchiveError.fileTooLarge;
        total += size;
        if (total > 200 * _mib) throw FolderArchiveError.contentsTooLarge;
        sources.add((path, entity.path, size));
      } else {
        throw FolderArchiveError.invalidPath;
      }
    }
  }

  walk(root, '');
  sources.sort((a, b) => a.$1.compareTo(b.$1));
  final temp = Directory.systemTemp.createTempSync('ponynotes-kb-folder-');
  try {
    final file = File(p.join(temp.path, 'folder.zip'));
    final encoder = ZipFileEncoder()..create(file.path);
    final entries = <FolderArchiveEntry>[];
    try {
      for (final (path, localPath, size) in sources) {
        if (size == null) {
          encoder
              .addArchiveFile(ArchiveFile.directory('$path/')..mode = 0x41ed);
          entries.add(FolderArchiveEntry(path));
          continue;
        }
        // Recheck each component before reading, in case the tree changed
        // after enumeration. Use the same bounded byte snapshot for SHA and ZIP.
        var componentPath = root;
        _checkType(componentPath, FileSystemEntityType.directory);
        final components = path.split('/');
        for (final component in components.take(components.length - 1)) {
          componentPath = p.join(componentPath, component);
          _checkType(componentPath, FileSystemEntityType.directory);
        }
        _checkType(localPath, FileSystemEntityType.file);
        final sourceFile = File(localPath).openSync();
        try {
          final bytes = sourceFile.readSync(size + 1);
          if (bytes.length != size) throw FolderArchiveError.contentsChanged;
          encoder.addArchiveFile(ArchiveFile.bytes(path, bytes));
          entries.add(
            FolderArchiveEntry(path,
                size: size, sha256: sha256.convert(bytes).toString()),
          );
        } finally {
          sourceFile.closeSync();
        }
      }
    } finally {
      encoder.closeSync();
    }
    final size = file.lengthSync();
    if (size > 200 * _mib) throw FolderArchiveError.archiveTooLarge;
    return KnowledgeBaseFolderArchive._(
        file, name, List.unmodifiable(entries), size);
  } catch (_) {
    try {
      temp.deleteSync(recursive: true);
    } on FileSystemException {
      // Preserve the original packaging error.
    }
    rethrow;
  }
}

bool _safeSegment(String segment) =>
    segment.isNotEmpty &&
    !segment.startsWith('.') &&
    !_unsafePathCharacter.hasMatch(segment);

final _unsafePathCharacter = RegExp(r'[/\\:\x00-\x1f\x7f-\x9f]');

void _checkType(String path, FileSystemEntityType expected) {
  if (FileSystemEntity.typeSync(path, followLinks: false) != expected ||
      skipFolderEntityByAttributes(path)) {
    throw FolderArchiveError.contentsChanged;
  }
}

Future<void> _deleteTemporaryDirectory(Directory directory) async {
  try {
    await directory.delete(recursive: true);
  } on FileSystemException {
    // Cleanup must not mask upload results or dialog errors.
  }
}
