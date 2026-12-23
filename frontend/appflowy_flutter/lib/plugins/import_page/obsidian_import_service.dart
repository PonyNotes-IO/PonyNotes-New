import 'dart:convert';
import 'dart:io';

import 'package:appflowy/plugins/document/application/document_data_pb_extension.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/file/file_block.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/file/file_util.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/common.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/custom_image_block_component/custom_image_block_component.dart';
import 'package:appflowy/shared/markdown_to_document.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/util/default_extensions.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart'
    show UserWorkspacePB, WorkspaceTypePB;
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

part 'obsidian_media.dart';

typedef ObsidianPageCreator = Future<void> Function(
  String parentId,
  String pageId,
  String name,
  DocumentDataPB? content,
  String sourceId,
);

typedef ObsidianAttachmentWriter = Future<({String url, bool local})> Function(
  String pageId,
  File file,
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
  int attachments,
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
  ObsidianAttachmentWriter? storeAttachment,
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
          (parent, pageId, name, content, sourceId) => _createPage(
                parentViewId,
                parent,
                pageId,
                name,
                content,
                sourceId,
              ),
      readPage ?? _readView,
      storeAttachment ?? _attachmentWriter(parentViewId),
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
  ObsidianAttachmentWriter storeAttachment,
) async {
  final files = <String, File>{};
  final assets = _VaultAssets();
  final directories = <String>{};
  Future<void> scan(Directory directory) async {
    await for (final entry in directory.list(followLinks: false)) {
      if (p.basename(entry.path).startsWith('.')) continue;
      if (entry is Directory) {
        await scan(entry);
      } else if (entry is File) {
        final relativePath = p.relative(entry.path, from: vault.path);
        if (!const {'.md', '.markdown'}
            .contains(p.extension(relativePath).toLowerCase())) {
          assets.add(relativePath);
          continue;
        }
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
  var attachments = 0;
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
    final existingRoot = (await importedChildren(parentViewId))[rootKey];
    final rootId = existingRoot ?? const Uuid().v4();
    if (existingRoot == null) {
      await create(parentViewId, rootId, vaultName, null, rootKey);
    }
    ids['.'] = rootId;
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
        final pageId = const Uuid().v4();
        final note = file == null
            ? null
            : await _prepareNote(
                vault,
                path,
                await file.readAsString(),
                assets,
                (file) => storeAttachment(pageId, file),
              );
        await create(
          parent,
          pageId,
          file == null ? p.basename(path) : p.basenameWithoutExtension(path),
          note?.content,
          key,
        );
        ids[path] = pageId;
        if (file != null) {
          attachments += note!.attachments;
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
      attachments: attachments,
      error: '导入在「$currentPath」中断。失败数包含剩余未处理的笔记。'
          '已导入的内容仍保留在「外部导入」。原因：$error',
    );
  }
  return (
    imported: imported,
    skipped: skipped,
    failed: 0,
    attachments: attachments,
    error: null,
  );
}

Future<ViewPB> _readView(String id) async {
  final result = await ViewBackendService.getView(id);
  return result.fold((view) => view, (error) => throw StateError(error.msg));
}

Future<void> _createPage(
  String importSpaceId,
  String parentId,
  String pageId,
  String name,
  DocumentDataPB? content,
  String sourceId,
) async {
  // A background import must stop if its private destination leaves the active workspace.
  await _readView(importSpaceId);
  if (parentId != importSpaceId) await _readView(parentId);
  final result = await ViewBackendService.createView(
    layoutType: ViewLayoutPB.Document,
    parentViewId: parentId,
    name: name,
    viewId: pageId,
    openAfterCreate: false,
    initialDataBytes: content?.writeToBuffer(),
    extra: jsonEncode({_sourceKey: sourceId}),
  );
  result.fold<void>((_) {}, (error) => throw StateError(error.msg));
}

ObsidianAttachmentWriter _attachmentWriter(String importSpaceId) {
  Future<UserWorkspacePB>? workspace;
  return (pageId, file) async {
    final space = await _readView(importSpaceId);
    final current = await (workspace ??=
        UserBackendService.getWorkspaceById(space.parentViewId).then(
      (result) => result.fold(
        (value) => value,
        (error) => throw StateError(error.msg),
      ),
    ));
    if (current.workspaceType == WorkspaceTypePB.LocalW) {
      final path = await saveFileToLocalStorage(file.path);
      if (path == null) throw StateError('无法复制附件 ${p.basename(file.path)}');
      return (url: path, local: true);
    }

    final result = await DocumentEventUploadFile(
      UploadFileParamsPB(
        workspaceId: current.workspaceId,
        documentId: pageId,
        localFilePath: file.path,
      ),
    ).send();
    return result.fold(
      (upload) => (url: upload.url, local: false),
      (error) => throw StateError('${p.basename(file.path)}：${error.msg}'),
    );
  };
}
