import 'dart:convert';
import 'dart:io';

import 'package:appflowy/plugins/document/application/document_data_pb_extension.dart';
import 'package:appflowy/shared/markdown_to_document.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

typedef ObsidianPageCreator = Future<String> Function(
  String parentId,
  String name,
  String? markdown,
  String sourceId,
);

typedef ObsidianImportProgress = ({
  int processedNotes,
  int totalNotes,
  String? lastNote,
});

typedef ObsidianImportSummary = ({
  int imported,
  int skipped,
  int failed,
  String? error,
});

const _sourceKey = 'obsidian_id';
final _runningVaults = <(String, String)>{};

/// Each directory becomes a parent page; files retain their original parent.
Future<ObsidianImportSummary> importObsidianVault(
  Directory vault, {
  required String parentViewId,
  ValueChanged<ObsidianImportProgress>? onProgress,
  ObsidianPageCreator? createPage,
  Future<ViewPB> Function(String)? readPage,
}) async {
  if (vault.path.trim().isEmpty) throw ArgumentError('请选择 Vault 文件夹');
  final rootPath = await vault.resolveSymbolicLinks();
  final job = (parentViewId, rootPath);
  if (!_runningVaults.add(job)) throw StateError('此仓库正在导入');
  try {
    return await _importVault(
      Directory(rootPath),
      p.basename(p.normalize(vault.absolute.path)),
      parentViewId,
      onProgress,
      createPage ??
          (parent, name, markdown, sourceId) =>
              _createPage(parentViewId, parent, name, markdown, sourceId),
      readPage ?? _readView,
    );
  } finally {
    _runningVaults.remove(job);
  }
}

Future<ObsidianImportSummary> _importVault(
  Directory vault,
  String vaultName,
  String parentViewId,
  ValueChanged<ObsidianImportProgress>? onProgress,
  ObsidianPageCreator create,
  Future<ViewPB> Function(String) readPage,
) async {
  final files = <String, File>{};
  final directories = <String>{};
  Future<void> scan(Directory directory) async {
    await for (final entry in directory.list(followLinks: false)) {
      if (p.basename(entry.path).startsWith('.')) continue;
      if (entry is Directory) {
        await scan(entry);
      } else if (entry is File &&
          {'.md', '.markdown'}
              .contains(p.extension(entry.path).toLowerCase())) {
        final relativePath = p.relative(entry.path, from: vault.path);
        files[relativePath] = entry;
        var parent = p.dirname(relativePath);
        while (parent != '.') {
          directories.add(parent);
          parent = p.dirname(parent);
        }
      }
    }
  }

  await scan(vault);
  if (files.isEmpty) throw StateError('所选文件夹中没有 Markdown 笔记');
  final paths = [...directories, ...files.keys]..sort((a, b) {
      final depth = p.split(a).length.compareTo(p.split(b).length);
      return depth == 0 ? a.compareTo(b) : depth;
    });
  final children = <String, Map<String, String>>{};
  Future<Map<String, String>> importedChildren(String parent) async {
    final cached = children[parent];
    if (cached != null) return cached;
    final view = await readPage(parent);
    final bySource = <String, String>{};
    for (final child in view.childViews) {
      if (!child.hasExtra() || child.extra.isEmpty) continue;
      try {
        final extra = jsonDecode(child.extra);
        if (extra case {_sourceKey: final String sourceId}) {
          bySource[sourceId] = child.id;
        }
      } on FormatException {
        // Older or unrelated pages may not carry import metadata.
      }
    }
    return children[parent] = bySource;
  }

  String sourceId(String path) =>
      sha256.convert(utf8.encode(jsonEncode([vault.path, path]))).toString();
  final ids = <String, String>{};
  var currentPath = vaultName;
  var imported = 0;
  var skipped = 0;
  String? lastNote;
  void reportProgress() => onProgress?.call(
        (
          processedNotes: imported + skipped,
          totalNotes: files.length,
          lastNote: lastNote,
        ),
      );
  reportProgress();
  try {
    final rootKey = sourceId('.');
    ids['.'] = (await importedChildren(parentViewId))[rootKey] ??
        await create(parentViewId, vaultName, null, rootKey);
    for (final path in paths) {
      currentPath = path;
      final file = files[path];
      final parent = ids[p.dirname(path)]!;
      final key = sourceId(path);
      final existing = (await importedChildren(parent))[key];
      if (existing != null) {
        ids[path] = existing;
        if (file != null) skipped++;
      } else {
        final markdown = file == null ? null : await file.readAsString();
        ids[path] = await create(
          parent,
          file == null ? p.basename(path) : p.basenameWithoutExtension(path),
          markdown,
          key,
        );
        if (file != null) {
          imported++;
          lastNote = path;
        }
      }
      if (file != null) reportProgress();
    }
  } catch (error) {
    return (
      imported: imported,
      skipped: skipped,
      failed: files.length - imported - skipped,
      error: '导入在「$currentPath」中断。失败数包含剩余未处理的笔记。'
          '已导入的内容仍保留在「外部导入」。原因：$error',
    );
  }
  return (imported: imported, skipped: skipped, failed: 0, error: null);
}

Future<ViewPB> _readView(String id) async {
  final result = await ViewBackendService.getView(id);
  return result.fold((view) => view, (error) => throw StateError(error.msg));
}

Future<String> _createPage(
  String importSpaceId,
  String parentId,
  String name,
  String? markdown,
  String sourceId,
) async {
  final data = markdown == null || markdown.trim().isEmpty
      ? null
      : await compute(_markdownBytes, markdown);
  // A background import must stop if its private destination leaves the active workspace.
  await _readView(importSpaceId);
  if (parentId != importSpaceId) await _readView(parentId);
  final result = await ViewBackendService.createView(
    layoutType: ViewLayoutPB.Document,
    parentViewId: parentId,
    name: name,
    openAfterCreate: false,
    initialDataBytes: data,
    extra: jsonEncode({_sourceKey: sourceId}),
  );
  return result.fold((view) => view.id, (error) => throw StateError(error.msg));
}

List<int> _markdownBytes(String markdown) {
  final document = customMarkdownToDocument(markdown);
  final data = DocumentDataPBFromTo.fromDocument(document);
  if (data == null) throw StateError('无法转换 Markdown 内容');
  return data.writeToBuffer();
}
