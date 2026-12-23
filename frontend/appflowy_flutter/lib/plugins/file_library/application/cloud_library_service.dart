import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:appflowy/features/agent/application/agent_artifacts.dart';
import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/features/agent/application/agent_error.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/plugins/document/application/document_service.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/file/file_block_component.dart'
    show FileBlockKeys;
import 'package:appflowy_backend/protobuf/flowy-document/entities.pb.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'local_cloud_copies.dart';
import 'upload_names.dart';

typedef _Person = ({String name, String avatarUrl, bool cloudAvatar});

class CloudFile {
  const CloudFile._(
    this.name,
    this.location,
    this.size,
    this.modified,
    this._path, {
    required this.workspaceId,
    this.pageId,
    this.user,
    DateTime? createdAt,
    Map? task,
    this.locked = false,
  })  : _createdAt = createdAt,
        _task = task;
  final Map? _task;
  final bool locked;
  bool get isArtifact => _task != null;
  final String? pageId;
  String? get conversationId => pageId != null ? null : _task?['document'] as String?;
  String? get messageId => _task?['message_id'] as String?;
  int? get artifactIndex => _task?['index'] as int?;
  final String name;
  final String workspaceId;
  final String location;
  final ({String name, String avatarUrl, bool cloudAvatar})? user;
  final int size;
  final DateTime? modified;
  final DateTime? _createdAt;
  DateTime? get createdAt => _createdAt ?? modified;
  final String _path;

  // Distinguish same-named attachments without exposing storage URLs.
  String get opaqueId => sha256.convert(utf8.encode(_path)).toString();
}

class CloudLibrary {
  const CloudLibrary(
    this.files,
    this.usedBytes,
    this.totalBytes,
    this.incomplete, {
    required this.workspaces,
  });

  final List<CloudFile> files;
  final Map<String, String> workspaces;
  final int? usedBytes;
  final int? totalBytes;
  final bool incomplete;
}

class CloudLibraryService {
  CloudLibraryService({
    http.Client? client,
    Future<AgentCloudAccount> Function()? account,
    Future<DocumentDataPB?> Function(String, String)? readDocument,
    AgentArtifacts? artifacts,
  })  : _client = client ?? http.Client(),
        _artifacts = artifacts ?? AgentArtifacts(),
        _readDocument = readDocument ?? _readNote,
        _account = account ?? AgentCloudAccount.current;

  final Future<DocumentDataPB?> Function(String, String) _readDocument;
  static Future<DocumentDataPB?> _readNote(String workspace, String id) async {
    final result = await DocumentService().getDocument(
      documentId: id,
      workspaceId: workspace,
    );
    return result.fold((doc) => doc, (_) => null);
  }

  final http.Client _client;
  final AgentArtifacts _artifacts;
  Set<CloudFile> _listed = {};
  final Future<AgentCloudAccount> Function() _account;
  (String, String)? _identity;
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _client.close();
  }

  Future<AgentCloudAccount> _current() async {
    final account = await _account();
    final identity = (account.baseUrl, account.userId);
    _identity ??= identity;
    if (_closed || _identity != identity) throw StateError('账号已切换');
    return account;
  }

  Future<http.StreamedResponse> _request(
    AgentCloudAccount account,
    String path, {
    String method = 'GET',
  }) async {
    if (_closed) throw StateError('资料库已关闭');
    final request = http.Request(method, Uri.parse('${account.baseUrl}$path'))
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer ${account.accessToken}';
    final response =
        await _client.send(request).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      throw HttpException('读取云端文件失败（${response.statusCode}）');
    }
    return response;
  }

  Future<Map> _json(
    AgentCloudAccount account,
    String path, {
    String method = 'GET',
  }) async {
    final response = await _request(account, path, method: method);
    final body = await response.stream
        .bytesToString()
        .timeout(const Duration(seconds: 30));
    final json = jsonDecode(body);
    if (json is! Map) throw const FormatException('云端响应无效');
    return json;
  }

  Future<T> _data<T>(AgentCloudAccount account, String path) async {
    final json = await _json(account, path);
    if (json['code'] != 0 || json['data'] is! T) {
      throw const FormatException('无法加载云端数据');
    }
    return json['data'] as T;
  }

  // A failed source must not turn the other sources into an empty library.
  Future<T?> _available<T>(Future<T> request) async {
    try {
      return await request;
    } on AgentRequestError {
      return null;
    } on Exception {
      return null;
    }
  }

  Future<CloudLibrary> load({String? workspaceId}) async {
    final account = await _current();
    final info = await _data<Map>(account, '/api/user/workspace');
    final user = info['user_profile'] as Map;
    if (user['uid'].toString() != account.userId) throw StateError('账号已切换');

    // Subscription storage follows ownership, not the active workspace or uploader.
    final owned = {
      for (final row in (info['workspaces'] as List).whereType<Map>())
        if (row['owner_uid'] == user['uid'] &&
            row['deleted_at'] == null &&
            (workspaceId == null || row['workspace_id'] == workspaceId) &&
            row['workspace_id'] is String)
          row['workspace_id'] as String:
              _label(row['workspace_name']) ?? '我的工作区',
    };
    final (plan, workspaces) = await (
      _available(_data<Map>(account, '/api/subscription/current')),
      Future.wait(owned.entries.map((w) => _workspace(account, w, user))),
    ).wait;
    await _current();
    final usage = plan?['usage'];
    int? bytes(dynamic value) =>
        value is num ? (value * (1 << 30)).round() : null;
    final files = [for (final workspace in workspaces) ...workspace.files];
    _listed = files.toSet();
    return CloudLibrary(
      files,
      bytes(usage?['storage_used_gb']),
      bytes(usage?['storage_total_gb']),
      workspaces.any((w) => w.incomplete),
      workspaces: owned,
    );
  }

  Future<({Iterable<CloudFile> files, bool incomplete})> _workspace(
    AgentCloudAccount account,
    MapEntry<String, String> space,
    Map user,
  ) async {
    final workspace = space.key;
    final encoded = Uri.encodeComponent(workspace);
    final root = '/api/file_storage/$encoded';
    final agent = AgentService(client: _client, account: () async => account);
    final (blobs, views, artifacts) = await (
      _available(_data<List>(account, '$root/blobs')),
      _available(_visibleViews(account, workspace)),
      _available(
        agent.cloudArtifacts(workspace, await agent.identity(workspace)),
      ),
    ).wait;
    var incomplete = blobs == null || views == null || artifacts == null;
    final files = <String, CloudFile>{};
    final rows = blobs?.whereType<Map>().where(
              (b) => b['workspace_id'] == workspace && b['deleted_at'] == null,
            ) ??
        const <Map>[];
    final uid = user['uid'];
    final metadata = user['metadata'];
    final me = _person(
      account,
      user['name'],
      metadata is Map ? metadata['icon_url'] : null,
    );
    final hasOtherNoteAuthors = views?.values.any((view) {
          final creator = view['created_by'];
          return creator is int && creator != uid;
        }) ??
        false;
    final hasOtherArtifactAuthors = artifacts?.whereType<Map>().any(
              (item) =>
                  item['shared'] == true &&
                  item['mine'] != true &&
                  item['author_id'] is String,
            ) ??
        false;
    final (names, prefs, members, directory) = await (
      _attachmentNames(workspace, rows, views),
      _available(SharedPreferences.getInstance()),
      hasOtherNoteAuthors
          ? _available(_data<List>(account, '/api/workspace/$encoded/member'))
          : Future<List?>.value(),
      hasOtherArtifactAuthors
          ? _available(
              _data<Map>(account, '/api/workspace/$encoded/mentionable-person'),
            )
          : Future<Map?>.value(),
    ).wait;
    final people = directory?['persons'];
    final noteAuthors = {
      for (final member in members?.whereType<Map>() ?? const <Map>[])
        if (member['uid'] is int)
          member['uid']: _person(account, member['name'], member['avatar_url']),
    };
    final artifactAuthors = {
      if (people is List)
        for (final person in people.whereType<Map>())
          if (person['uuid'] is String)
            person['uuid']:
                _person(account, person['name'], person['avatar_url']),
    };
    _Person? noteAuthor(Map? view) {
      final creator = view?['created_by'];
      return creator == uid ? me : noteAuthors[creator];
    }

    for (final blob in rows) {
      final file = _attachment(
        blob,
        space,
        root,
        views,
        noteAuthor,
        (path) =>
            names[blob['file_id']] ??
            prefs?.getString(
              UploadNames.key(
                account.userId,
                Uri.parse('${account.baseUrl}$path'),
              ),
            ),
      );
      if (file != null) files[file._path] = file;
    }

    for (final item in artifacts?.whereType<Map>() ?? const <Map>[]) {
      if (item['mine'] != true && item['shared'] != true) continue;
      final id = _fileId(account, item['cloud_url'], '$root/blob/');
      if (id == null || !id.startsWith('pn-agent-v1-${item['document']}-')) {
        continue;
      }
      final path = '$root/blob/${Uri.encodeComponent(id)}';
      final author =
          item['mine'] == true ? me : artifactAuthors[item['author_id']];
      final title = _label(item['document_name']) ?? 'AI 产物';
      final file = _artifact(
        item,
        workspace,
        '${space.value} / $title',
        path,
        author ?? _person(account, item['member'], null),
      );
      if (file != null) files[path] = file;
    }

    // Note-backed AI chats store links in the view rather than the conversation
    // catalog. Only list links still backed by an accessible, non-deleted blob.
    for (final view in views?.values ?? const <Map>[]) {
      final extra = view['extra'];
      final embedded = extra is Map ? extra['agent_artifacts'] : null;
      if (embedded is! Map) continue;
      for (final item in embedded.values.whereType<Map>()) {
        final id = _fileId(account, item['cloud_url'], '$root/blob/');
        if (id == null || !id.startsWith('pn-agent-v1-${view['view_id']}-')) {
          continue;
        }
        final key = Uri.encodeComponent(id);
        final path = '$root/blob/$key';
        if (files.containsKey(path)) continue;
        final result = await _available(_json(account, '$root/metadata/$key'));
        // A deleted attachment can outlive its blob in an older folder snapshot.
        if (result?['code'] == -2) continue;
        final meta = result?['data'];
        if (result?['code'] != 0 || meta is! Map) {
          incomplete = true;
          continue;
        }
        if (meta['workspace_id'] != workspace || meta['file_id'] != id) {
          continue;
        }
        final title = _label(view['name']) ?? 'AI 产物';
        final file = _artifact(
          {...item, ...meta},
          workspace,
          _noteLocation(space, views, view, title),
          path,
          noteAuthor(view),
          noteId: view['view_id'] as String,
          noteTitle: title,
        );
        if (file != null) files[path] = file;
      }
    }
    return (files: files.values, incomplete: incomplete);
  }

  Future<Map<String, Map>> _visibleViews(
    AgentCloudAccount account,
    String workspace,
  ) async {
    const depth = 10; // Maximum per request on the existing folder endpoint.
    final path =
        '/api/workspace/${Uri.encodeComponent(workspace)}/folder?depth=$depth';
    final views = <String, Map>{};
    final pending = <String?>[null];

    void visit(Map view, int level) {
      final id = view['view_id'] as String;
      if (views.containsKey(id)) return;
      views[id] = view;
      if (level == depth) {
        pending.add(id);
      } else {
        for (final child in (view['children'] as List).whereType<Map>()) {
          visit(child, level + 1);
        }
      }
    }

    while (pending.isNotEmpty) {
      final root = pending.removeLast();
      final url = root == null
          ? path
          : '$path&root_view_id=${Uri.encodeQueryComponent(root)}';
      final tree = await _data<Map>(account, url);
      if (tree['view_id'] != (root ?? workspace)) {
        throw const FormatException('资料来源与工作区不匹配');
      }
      if (root == null) {
        visit(tree, 0);
      } else {
        for (final child in (tree['children'] as List).whereType<Map>()) {
          visit(child, 1);
        }
      }
    }
    return views;
  }

  // Multipart storage keeps a content key; the note's file block owns the name.
  Future<Map<String, String>> _attachmentNames(
    String workspace,
    Iterable<Map> rows,
    Map<String, Map>? views,
  ) async {
    final names = <String, String>{};
    if (views == null) return names;
    final parents = <String>{};
    for (final row in rows) {
      final id = row['file_id'];
      if (id is! String) continue;
      final parent = _multipart.firstMatch(id)?[1];
      if (parent != null && views.containsKey(parent) && parent != workspace) {
        parents.add(parent);
      }
    }
    Future<void> read(String parent) async {
      final doc = await _available(_readDocument(workspace, parent));
      if (doc == null) return;
      for (final block in doc.blocks.values) {
        if (!const {
          FileBlockKeys.type,
          'image',
          'multi_image',
          'video',
          'audio',
        }.contains(block.ty)) {
          continue;
        }
        try {
          final data = jsonDecode(block.data);
          if (data is! Map) continue;
          final images = data['images'];
          for (final entry
              in images is List ? images.whereType<Map>() : [data]) {
            final raw = entry[FileBlockKeys.name] ??
                entry['file_name'] ??
                entry['fileName'];
            final url = entry[FileBlockKeys.url] ?? entry['src'];
            if (raw is! String || url is! String) continue;
            final name = UploadNames.basename(raw);
            final parts = Uri.tryParse(url)?.pathSegments;
            if (name == null || parts == null || parts.length < 7) continue;
            if (parts.skip(parts.length - 7).take(6).join('/') ==
                'api/file_storage/$workspace/v1/blob/$parent') {
              names['${parent}_${parts.last}'] = name;
            }
          }
        } on FormatException {
          continue;
        }
      }
    }

    final ids = parents.toList();
    for (var i = 0; i < ids.length && !_closed; i += 4) {
      await Future.wait(ids.skip(i).take(4).map(read));
    }
    return names;
  }

  static String? _label(Object? value) {
    if (value is! String) return null;
    final label = value.trim();
    return label.isEmpty ? null : label;
  }

  static _Person? _person(
    AgentCloudAccount account,
    Object? name,
    Object? icon,
  ) {
    final label = _label(name);
    if (label == null) return null;
    final url = _label(icon);
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (!uri.isScheme('https') && !uri.isScheme('http'))) {
      return (name: label, avatarUrl: '', cloudAvatar: false);
    }
    final base = Uri.parse(account.baseUrl);
    final cloudAvatar = uri.origin == base.origin &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        (uri.path.startsWith('${base.path}/api/user/asset/image/person/') ||
            uri.path.startsWith('${base.path}/api/file_storage/'));
    return (name: label, avatarUrl: url!, cloudAvatar: cloudAvatar);
  }

  static String _noteLocation(
    MapEntry<String, String> space,
    Map<String, Map>? views,
    Map? view,
    String title,
  ) {
    if (view == null) return '${space.value} / $title';
    final parts = [title];
    final seen = {view['view_id']};
    var isPrivate = view['is_private'] == true;
    var id = view['parent_view_id'];
    while (id is String && id != space.key && seen.add(id)) {
      final parent = views?[id];
      if (parent == null) break;
      final name = _label(parent['name']);
      if (name != null) parts.add(name);
      isPrivate = isPrivate || parent['is_private'] == true;
      id = parent['parent_view_id'];
    }
    return [space.value, if (isPrivate) '私有', ...parts.reversed].join(' / ');
  }

  static CloudFile? _attachment(
    Map row,
    MapEntry<String, String> space,
    String root,
    Map<String, Map>? views,
    _Person? Function(Map?) noteAuthor,
    String? Function(String) originalName,
  ) {
    final id = row['file_id'];
    final size = row['file_size'];
    if (id is! String ||
        !_segment(id) ||
        id.startsWith('pn-agent-v1-') ||
        size is! int ||
        size <= 0) {
      return null;
    }
    final stamp = DateTime.tryParse('${row['modified_at']}');
    final created = row['created_at'];
    final createdAt = created is String ? DateTime.tryParse(created) : null;
    final parts = _multipart.firstMatch(id);
    if (parts == null) {
      final generated = _generatedAsset.firstMatch(id);
      final label = switch (
          generated == null ? null : id.substring(0, id.lastIndexOf('_'))) {
        'whiteboard_image' => '白板图片',
        'handwriting' || 'handwriting_pdf' => '手写笔记',
        'document' => '导入文档',
        _ => null,
      };
      final path = '$root/blob/${Uri.encodeComponent(id)}';
      return CloudFile._(
        originalName(path) ??
            (label == null ? id : _fallbackName(label, stamp, p.extension(id))),
        space.value,
        size,
        stamp,
        path,
        workspaceId: space.key,
        createdAt: createdAt,
      );
    }

    final parent = parts[1]!;
    if (_avatarParent.hasMatch(parent)) return null;
    final key = parts[2]!;
    final view = views?[parent];
    final title = _label(view?['name']);
    // The blob index by itself includes other members' private views and trash.
    if (!_segment(parent) ||
        view?['name'] is! String && _viewId.hasMatch(parent)) {
      return null;
    }
    final ext = p.extension(key);
    final mime = row['file_type'];
    final suffix = ext.length > 1
        ? ext.substring(1)
        : mime is String && mime != 'application/octet-stream'
            ? extensionFromMime(mime)
            : null;
    final image = lookupMimeType('file.$suffix')?.startsWith('image/') == true;
    final base = image ? '图片' : '附件';
    final path =
        '$root/v1/blob/${Uri.encodeComponent(parent)}/${Uri.encodeComponent(key)}';
    return CloudFile._(
      originalName(path) ??
          _fallbackName(base, stamp, suffix == null ? '' : '.$suffix'),
      _noteLocation(space, views, view, title ?? '笔记附件'),
      size,
      stamp,
      path,
      workspaceId: space.key,
      pageId: view == null ? null : parent,
      user: noteAuthor(view),
      createdAt: createdAt,
      locked: view?['is_locked'] == true,
    );
  }

  static final _generatedAsset = RegExp(
    r'^(?:(?:whiteboard_image|handwriting)_[a-f0-9]{40,64}|handwriting(?:_pdf)?_[a-f0-9]{8}|document_\d{13})\.[a-zA-Z0-9]+$',
  );
  static final _date = DateFormat(' yyyy-MM-dd HH-mm-ss');

  static String _fallbackName(String label, DateTime? stamp, String ext) =>
      '$label${stamp == null ? '' : _date.format(stamp.toLocal())}$ext';

  static CloudFile? _artifact(
    Map item,
    String workspaceId,
    String location,
    String path,
    _Person? user, {
    String? noteId,
    String? noteTitle,
  }) {
    final size = item['file_size'];
    final name = item['file_name'];
    if (size is! int || size <= 0 || name is! String || name.trim().isEmpty) {
      return null;
    }
    return CloudFile._(
      name,
      location,
      size,
      DateTime.tryParse('${item['created_at'] ?? item['modified_at']}'),
      path,
      workspaceId: workspaceId,
      pageId: noteId,
      user: user,
      task: noteId == null
          ? item
          : {...item, 'note_id': noteId, 'document_name': noteTitle},
    );
  }

  // BlobPathV1 stores <parent>_<base64url digest>.<ext>; both parts may contain '_'.
  static final _multipart = RegExp(r'^(.+)_([A-Za-z0-9_-]{43}=\.[^/\\]*)$');
  // Mobile uploads avatars under user_icon, desktop under the numeric user ID.
  static final _avatarParent = RegExp(r'^(?:user_icon|\d+)$');
  static final _viewId =
      RegExp(r'^[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12}$');
  static bool _segment(String id) =>
      id.isNotEmpty &&
      id != '.' &&
      id != '..' &&
      !id.contains(RegExp(r'[/\\\x00-\x1f]'));

  static String? _fileId(
    AgentCloudAccount account,
    dynamic link,
    String prefix,
  ) {
    if (link is! String) return null;
    final uri = Uri.tryParse(
      link.startsWith('/api/') ? '${account.baseUrl}$link' : link,
    );
    final base = Uri.parse(account.baseUrl);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.scheme != base.scheme ||
        uri.origin != base.origin ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !uri.path.startsWith('${base.path}$prefix')) {
      return null;
    }
    final id = uri.pathSegments.last;
    return _segment(id) &&
            uri.path == '${base.path}$prefix${Uri.encodeComponent(id)}'
        ? id
        : null;
  }

  Future<AgentArtifact?> _taskReference(
    AgentCloudAccount account,
    CloudFile file,
  ) async {
    final row = file._task;
    // Shared previews remain subject to workspace access, not private copies.
    if (row == null || row['shared'] == true) return null;
    final note = row['note_id'];
    final document = note ?? row['document'];
    final message = row['message_id'];
    final index = row['index'];
    if (document is! String ||
        message is! String ||
        index is! int ||
        index < 0) {
      return null;
    }
    final id = 'pn-agent-v1-$document-$message-$index';
    final parts = Uri.parse(file._path).pathSegments;
    final blob = parts.last;
    if (blob != id &&
        !(blob.startsWith(id) &&
            RegExp(r'^\.[a-zA-Z0-9]{1,12}$')
                .hasMatch(blob.substring(id.length)))) {
      return null;
    }
    final identity =
        await AgentService(account: () async => account).identity(parts[2]);
    return _artifacts.cloudReference(
      identity,
      {
        ...row,
        'document': document,
        'created_at': (file.modified ?? DateTime.fromMillisecondsSinceEpoch(0))
            .toIso8601String(),
        'document_name': row['document_name'] ?? '',
      },
      independent: note == null,
    );
  }

  Future<bool> hasLocalCopy(CloudFile file) async {
    final account = await _current();
    final uri = Uri.parse('${account.baseUrl}${file._path}');
    final copy = await LocalCloudCopies.find(
      uri,
      userId: account.userId,
      baseUrl: account.baseUrl,
      size: file.size,
    );
    return copy != null ||
        (await _taskReference(account, file))?.cached == true;
  }

  Future<void> rememberLocalCopy(CloudFile file, String path) async {
    final account = await _current();
    await LocalCloudCopies.remember(
      Uri.parse('${account.baseUrl}${file._path}'),
      path,
      userId: account.userId,
      baseUrl: account.baseUrl,
      size: file.size,
    );
  }

  // Saving a private task result also retains the copy its task can open offline.
  Stream<List<int>> openForSave(CloudFile file) async* {
    if (file._task == null || file._task['shared'] == true) {
      yield* openRead(file);
      return;
    }
    final task = await _taskReference(await _current(), file);
    if (task == null) {
      yield* openRead(file);
      return;
    }
    final local = await _artifacts.save(
      identity: task.identity!,
      document: task.document,
      message: task.message,
      artifact: task.metadata,
      documentName: task.documentName,
      independent: task.independent,
      download: (destination) async {
        final sink = destination.openWrite();
        try {
          await sink.addStream(openRead(file));
        } finally {
          await sink.close();
        }
      },
    );
    await _current();
    yield* local == null ? openRead(file) : local.openRead();
  }

  Future<bool> delete(CloudFile file) async {
    final account = await _current();
    final path = file._path;
    if (file.locked || !_listed.contains(file)) {
      throw StateError('文件不可删除');
    }
    final parts = Uri.parse(path).pathSegments;
    final workspace = parts[2];
    final meta =
        await _data<Map>(account, path.replaceFirst('/blob/', '/metadata/'));
    final key = parts[3] == 'v1' ? '${parts[5]}_${parts[6]}' : parts.last;
    if (meta['workspace_id'] != workspace ||
        meta['file_id'] != key ||
        meta['file_size'] != file.size ||
        (!file.isArtifact &&
            file.modified != DateTime.tryParse('${meta['modified_at']}'))) {
      throw StateError('云端文件已变化');
    }
    final task = await _taskReference(account, file);
    final current = await _current();
    if (!_listed.contains(file)) throw StateError('资料库已刷新');
    final result = await _json(current, path, method: 'DELETE');
    if (result['code'] != 0) throw const HttpException('删除失败');
    _listed.remove(file);

    // Keep the synchronized note references usable on devices with a local copy.
    if (task == null) return true;
    try {
      await _artifacts.clearCloudLink(task.identity!, task);
      await _current();
      AgentController.forWorkspaceConversation(workspace, task.document)
          ?.updateArtifactCloudLink(task, null);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  Stream<List<int>> openRead(CloudFile file) async* {
    final account = await _current();
    final response = await _request(account, file._path);
    var remaining = file.size;
    await for (final chunk
        in response.stream.timeout(const Duration(seconds: 60))) {
      remaining -= chunk.length;
      if (remaining < 0 || _closed) throw const FormatException('文件大小不符');
      yield chunk;
    }
    if (remaining != 0) throw const FormatException('文件下载不完整');
    await _current();
  }

  Future<Uint8List> preview(CloudFile file) =>
      http.ByteStream(openRead(file)).toBytes();
}
