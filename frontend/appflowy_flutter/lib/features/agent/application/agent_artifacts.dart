import 'dart:io';
import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

class AgentArtifact {
  const AgentArtifact({
    required this.document,
    required this.message,
    required this.index,
    required this.name,
    required this.size,
    required this.file,
    required this.createdAt,
    this.documentName = '',
    this.cloudUrl,
    this.independent = false,
    this.shared = false,
    this.mine = true,
    this.member = '',
    this.cached = true,
    this.identity,
  });
  final String document;
  final String message;
  final int index;
  final String name;
  final int size;
  final File file;
  final DateTime createdAt;
  final String documentName;
  final String? cloudUrl;
  final bool independent;
  final bool shared;
  final bool mine;
  final String member;
  final bool cached;
  final String? identity;

  Map<String, dynamic> get metadata => {
        'message_id': message,
        'index': index,
        'file_name': name,
        'file_size': size,
        'created_at': createdAt.toUtc().toIso8601String(),
        'cloud_url': cloudUrl,
        'shared': shared,
      };
  String get key => '$document/$message/$index';

  AgentArtifact withoutCloudLink() => AgentArtifact(
        document: document,
        message: message,
        index: index,
        name: name,
        size: size,
        file: file,
        createdAt: createdAt,
        documentName: documentName,
        independent: independent,
        shared: shared,
        mine: mine,
        member: member,
        cached: cached,
        identity: identity,
      );
}

/// Account-scoped durable copies; generated names never become filesystem paths.
class AgentArtifacts {
  AgentArtifacts({Future<Directory> Function()? directory})
      : _directory = directory ?? getApplicationSupportDirectory;
  final Future<Directory> Function() _directory;

  Future<Directory> _scope(String identity) async => Directory(
        p.join(
          (await _directory()).path,
          'agent_artifacts',
          const Uuid().v5(Namespace.url.value, identity),
        ),
      );

  Future<Directory> _documentFolder(String identity, String document) async =>
      Directory(
        p.join(
          (await _scope(identity)).path,
          const Uuid().v5(Namespace.url.value, document),
        ),
      );

  Future<Directory> folder(String identity, String document) async {
    final folder = await _documentFolder(identity, document);
    await folder.create(recursive: true);
    return folder;
  }

  Future<void> delete(String identity, AgentArtifact artifact) async {
    final folder = await _documentFolder(identity, artifact.document);
    final id = const Uuid().v5(
      Namespace.url.value,
      '${artifact.message}/${artifact.index}',
    );
    final file = artifact.file;
    if (!p.equals(p.dirname(file.absolute.path), folder.absolute.path) ||
        p.basenameWithoutExtension(file.path) != id ||
        await FileSystemEntity.type(folder.path, followLinks: false) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file) {
      throw StateError('当前工作区找不到该产物');
    }

    final metadata = File(p.join(folder.path, '$id.artifact.json'));
    if (!artifact.shared && artifact.cloudUrl == null) {
      // History still has the source file; remember the local deletion.
      final deleted = File(p.join(folder.path, '$id.deleted'));
      deleted.createSync();
      try {
        file.deleteSync();
      } catch (_) {
        deleted.deleteSync();
        rethrow;
      }
    } else {
      await file.delete();
    }
    if (await metadata.exists()) await metadata.delete();
  }

  File _file(Directory root, String message, int index, String name) {
    final id = const Uuid().v5(Namespace.url.value, '$message/$index');
    final extension = p.extension(name).toLowerCase();
    final safe =
        RegExp(r'^\.[a-z0-9]{1,12}$').hasMatch(extension) ? extension : '';
    return File(p.join(root.path, '$id$safe'));
  }

  Future<AgentArtifact> cloudReference(
    String identity,
    Map row, {
    required bool independent,
  }) async {
    final folder = await _documentFolder(identity, row['document'] as String);
    final file = _file(
      folder,
      row['message_id'] as String,
      row['index'] as int,
      row['file_name'] as String,
    );
    return _cloudReference(
      identity,
      row,
      file,
      independent: independent,
      cached: await FileSystemEntity.type(folder.path, followLinks: false) ==
              FileSystemEntityType.directory &&
          await _matchesFile(file, row['file_size'] as int),
    );
  }

  AgentArtifact _cloudReference(
    String identity,
    Map row,
    File file, {
    required bool independent,
    required bool cached,
  }) {
    final index = row['index'] as int;
    final size = row['file_size'] as int;
    if (index < 0 || size < 0) throw const FormatException('云端产物记录无效');
    return AgentArtifact(
      identity: identity,
      document: row['document'] as String,
      message: row['message_id'] as String,
      index: index,
      name: row['file_name'] as String,
      size: size,
      file: file,
      createdAt: DateTime.parse(row['created_at'] as String),
      documentName: row['document_name'] as String,
      cloudUrl: row['cloud_url'] as String,
      independent: independent,
      shared: row['shared'] == true,
      mine: row['mine'] == true,
      member: row['member'] as String? ?? '',
      cached: cached,
    );
  }

  Future<bool> _matchesFile(File file, int size) async =>
      await FileSystemEntity.type(file.path, followLinks: false) ==
          FileSystemEntityType.file &&
      await file.length() == size;

  File _cloudDeletionMarker(File file) => File('${file.path}.cloud-deleted');

  Future<void> clearCloudLink(String identity, AgentArtifact item) async {
    if (item.shared) return;
    final root = await folder(identity, item.document);
    final file = _file(root, item.message, item.index, item.name);
    // Keep an explicit cloud deletion from triggering automatic upload.
    await _cloudDeletionMarker(file).create();
    final id = p.basenameWithoutExtension(file.path);
    final metadata = File(p.join(root.path, '$id.artifact.json'));
    if (await metadata.exists()) {
      final data =
          jsonDecode(await metadata.readAsString()) as Map<String, dynamic>;
      if (data['cloud_url'] != item.cloudUrl) return;
      data.remove('cloud_url');
      await _writeMetadata(metadata, data);
    } else if (await _matchesFile(file, item.size)) {
      await _writeMetadata(metadata, {
        'document': item.document,
        'message': item.message,
        'index': item.index,
        'name': item.name,
        'size': item.size,
        'file': p.basename(file.path),
        'created_at': item.createdAt.toUtc().toIso8601String(),
        'document_name': item.documentName,
        'independent': item.independent,
      });
    }
  }

  Future<bool> wasCloudDeleted(File file) =>
      _cloudDeletionMarker(file).exists();

  Future<({File file, bool cached})?> cloudDeletedFile(
    String identity,
    String document,
    String message,
    int index,
    String name,
    int size,
  ) async {
    final folder = await _documentFolder(identity, document);
    final file = _file(folder, message, index, name);
    if (!await wasCloudDeleted(file)) return null;
    return (file: file, cached: await _matchesFile(file, size));
  }

  Future<List<AgentArtifact>> merge(
    String identity,
    List<AgentArtifact> local,
    List<dynamic>? remote,
  ) async {
    final localByKey = {for (final item in local) item.key: item};
    final result = {
      for (final item in local)
        if (!item.shared)
          item.key: remote != null && item.independent && item.cloudUrl != null
              ? item.withoutCloudLink()
              : item,
    };
    final scope = await _scope(identity);
    for (final row in remote?.cast<Map>() ?? const <Map>[]) {
      final document = row['document'] as String;
      final message = row['message_id'] as String;
      final index = row['index'] as int;
      final name = row['file_name'] as String;
      final size = row['file_size'] as int;
      final folder = Directory(
        p.join(scope.path, const Uuid().v5(Namespace.url.value, document)),
      );
      final file = _file(folder, message, index, name);
      final cached = localByKey['$document/$message/$index'];
      final item = _cloudReference(
        identity,
        row,
        file,
        independent: true,
        cached: cached?.file.path == file.path && cached?.size == size,
      );
      result[item.key] = item;
    }
    return result.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<File?> save({
    required String identity,
    required String document,
    required String message,
    required Map<String, dynamic> artifact,
    required Future<void> Function(File destination) download,
    String documentName = '',
    bool independent = false,
    bool restoreCloudLink = false,
  }) async {
    if (artifact['index'] is! int ||
        (artifact['index'] as int) < 0 ||
        artifact['file_size'] is! int ||
        (artifact['file_size'] as int) < 0 ||
        artifact['file_name'] is! String) {
      throw const FormatException('文件产物记录无效');
    }
    final root = await folder(identity, document);
    final file = _file(
      root,
      message,
      artifact['index'] as int,
      artifact['file_name'] as String,
    );
    final id = p.basenameWithoutExtension(file.path);
    final deleted = File(p.join(root.path, '$id.deleted'));
    final private = artifact['shared'] != true;
    final local = artifact['cloud_url'] == null && private;
    final cloudDeleted = _cloudDeletionMarker(file);
    if ((local && await deleted.exists()) ||
        (private && !restoreCloudLink && await cloudDeleted.exists())) {
      return null;
    }
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw StateError('产物路径无效');
    }
    if (type == FileSystemEntityType.notFound ||
        await file.length() != artifact['file_size']) {
      final pending = File('${file.path}.${const Uuid().v4()}.part');
      try {
        await download(pending);
        if (await pending.length() != artifact['file_size']) {
          throw StateError('文件下载不完整，请重试');
        }
        if ((local && deleted.existsSync()) ||
            (private && !restoreCloudLink && cloudDeleted.existsSync())) {
          return null;
        }
        pending.renameSync(file.path);
      } finally {
        if (await pending.exists()) await pending.delete();
      }
    }
    if (private && !restoreCloudLink && await cloudDeleted.exists())
      return null;
    final metadata = File(p.join(root.path, '$id.artifact.json'));
    await _writeMetadata(metadata, {
      'document': document,
      'message': message,
      'index': artifact['index'],
      'name': artifact['file_name'],
      'size': artifact['file_size'],
      'file': p.basename(file.path),
      'created_at': (DateTime.tryParse('${artifact['created_at']}') ??
              await file.lastModified())
          .toUtc()
          .toIso8601String(),
      'shared': artifact['shared'] == true,
      'document_name': documentName,
      'cloud_url': artifact['cloud_url'],
      'independent': independent,
    });
    if (restoreCloudLink && await cloudDeleted.exists()) {
      await cloudDeleted.delete();
    }
    return file;
  }

  Future<void> _writeMetadata(File metadata, Map<String, dynamic> data) async {
    final pendingMetadata = File('${metadata.path}.${const Uuid().v4()}.part');
    try {
      await pendingMetadata.writeAsString(jsonEncode(data), flush: true);
      await pendingMetadata.rename(metadata.path);
    } finally {
      if (await pendingMetadata.exists()) await pendingMetadata.delete();
    }
  }

  /// Enumerate only this server/account/workspace, never other account folders.
  Future<List<AgentArtifact>> list(String identity,
      {String? documentId}) async {
    final root = documentId == null
        ? await _scope(identity)
        : await _documentFolder(identity, documentId);
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) return [];
    final result = <AgentArtifact>[];
    final directories = documentId == null
        ? root.list(followLinks: false)
        : Stream<FileSystemEntity>.value(root);
    await for (final document in directories) {
      if (document is! Directory) continue;
      await for (final metadata in document.list(followLinks: false)) {
        if (metadata is! File || !metadata.path.endsWith('.artifact.json')) {
          continue;
        }
        try {
          final data =
              jsonDecode(await metadata.readAsString()) as Map<String, dynamic>;
          final filename = data['file'] as String;
          if (p.basename(filename) != filename ||
              filename.contains('\\') ||
              filename.contains('/')) {
            continue;
          }
          final file = File(p.join(document.path, filename));
          if (!await _matchesFile(file, data['size'] as int)) continue;
          final cloudUrl = data['cloud_url'] as String?;
          final shared = data['shared'] == true;
          result.add(
            AgentArtifact(
              identity: identity,
              shared: shared,
              document: data['document'] as String,
              message: data['message'] as String,
              index: data['index'] as int,
              name: data['name'] as String,
              size: data['size'] as int,
              file: file,
              createdAt: DateTime.parse(data['created_at'] as String),
              documentName: data['document_name'] as String? ?? '',
              cloudUrl:
                  cloudUrl != null && !shared && await wasCloudDeleted(file)
                      ? null
                      : cloudUrl,
              independent: data['independent'] == true,
            ),
          );
        } on FormatException {
          continue;
        } on TypeError {
          continue;
        }
      }
    }
    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }
}
