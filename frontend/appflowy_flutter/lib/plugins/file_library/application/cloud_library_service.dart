import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:appflowy/features/agent/application/agent_error.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/plugins/document/application/document_bloc.dart';
import 'package:appflowy/plugins/document/application/document_service.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/file/file_block_component.dart'
    show FileBlockKeys;
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy_backend/document_sessions.dart';
import 'package:appflowy_backend/protobuf/flowy-document/entities.pb.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'upload_names.dart';

class CloudFile {
  const CloudFile._(
    this.name,
    this.location,
    this.size,
    this.modified,
    this._path, {
    this.isArtifact = false,
    this.noteId,
    this.locked = false,
  });
  final String? noteId;
  final bool locked;
  bool get isAvatar => _path?.startsWith('/api/user/') == true;
  final bool isArtifact;
  final String name;
  final String location;
  final int size;
  final DateTime? modified;
  final String? _path;

  bool get canOpen => _path != null;
}

class CloudLibrary {
  const CloudLibrary(
    this.files,
    this.usedBytes,
    this.totalBytes,
    this.incomplete,
  );

  final List<CloudFile> files;
  final int? usedBytes;
  final int? totalBytes;
  final bool incomplete;
}

class CloudLibraryService {
  CloudLibraryService({
    http.Client? client,
    Future<AgentCloudAccount> Function()? account,
    Future<DocumentDataPB?> Function(String, String)? readDocument,
    DocumentService? documents,
  })  : _client = client ?? http.Client(),
        _documents = documents ?? DocumentService(),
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
  final DocumentService _documents;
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

  Future<CloudLibrary> load() async {
    final account = await _current();
    final info = await _data<Map>(account, '/api/user/workspace');
    final user = info['user_profile'] as Map;
    if (user['uid'].toString() != account.userId) throw StateError('账号已切换');

    // Subscription storage follows ownership, not the active workspace or uploader.
    final owned = (info['workspaces'] as List).whereType<Map>().where(
          (w) => w['owner_uid'] == user['uid'] && w['deleted_at'] == null,
        );
    final (plan, workspaces) = await (
      _available(_data<Map>(account, '/api/subscription/current')),
      Future.wait(owned.map((w) => _workspace(account, w))),
    ).wait;
    await _current();
    final usage = plan?['usage'];
    int? bytes(dynamic value) =>
        value is num ? (value * (1 << 30)).round() : null;
    final files = [for (final workspace in workspaces) ...workspace.files];
    final metadata = user['metadata'];
    if (metadata is Map) {
      final size = int.tryParse('${metadata['avatar_file_size']}') ?? 0;
      if (size > 0) {
        final prefix = '/api/user/asset/image/person/${user['uuid']}/file/';
        final id = _fileId(account, metadata['icon_url'], prefix);
        files.add(
          CloudFile._(
            '账号头像${id == null ? '' : p.extension(id)}',
            '个人设置',
            size,
            null,
            id == null ? null : '$prefix${Uri.encodeComponent(id)}',
          ),
        );
      }
    }
    _listed = files.toSet();
    return CloudLibrary(
      files,
      bytes(usage?['storage_used_gb']),
      bytes(usage?['storage_total_gb']),
      workspaces.any((w) => w.incomplete),
    );
  }

  Future<({Iterable<CloudFile> files, bool incomplete})> _workspace(
    AgentCloudAccount account,
    Map row,
  ) async {
    final workspace = row['workspace_id'] as String;
    final label = (row['workspace_name'] as String).trim();
    final location = label.isEmpty ? '我的工作区' : label;
    final root = '/api/file_storage/${Uri.encodeComponent(workspace)}';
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
    final names = await _attachmentNames(workspace, rows, views);
    final prefs = await _available(SharedPreferences.getInstance());
    for (final blob in rows) {
      final file = _attachment(
        blob,
        location,
        root,
        views,
        (path) =>
            names[blob['file_id']] ??
            prefs?.getString(
              UploadNames.key(
                account.userId,
                Uri.parse('${account.baseUrl}$path'),
              ),
            ),
      );
      if (file != null) files[file._path!] = file;
    }

    for (final item in artifacts?.whereType<Map>() ?? const <Map>[]) {
      if (item['mine'] != true && item['shared'] != true) continue;
      final id = _fileId(account, item['cloud_url'], '$root/blob/');
      if (id == null || !id.startsWith('pn-agent-v1-${item['document']}-')) {
        continue;
      }
      final path = '$root/blob/${Uri.encodeComponent(id)}';
      final file = _artifact(item, location, item['document_name'], path);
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
        final file = _artifact(
          {...item, ...meta},
          location,
          view['name'],
          path,
          noteId: view['view_id'] as String,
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

  static CloudFile? _attachment(
    Map row,
    String location,
    String root,
    Map<String, Map>? views,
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
        location,
        size,
        stamp,
        path,
      );
    }

    final parent = parts[1]!;
    final key = parts[2]!;
    final title = (views?[parent]?['name'] as String?)?.trim();
    // The blob index by itself includes other members' private views and trash.
    if (!_segment(parent) || title == null && _viewId.hasMatch(parent)) {
      return null;
    }
    final ext = p.extension(key);
    final mime = row['file_type'];
    final suffix = ext.length > 1
        ? ext.substring(1)
        : mime is String && mime != 'application/octet-stream'
            ? extensionFromMime(mime)
            : null;
    final avatar = parent == 'user_icon' || RegExp(r'^\d+$').hasMatch(parent);
    final image = lookupMimeType('file.$suffix')?.startsWith('image/') == true;
    final base = avatar
        ? '用户头像'
        : image
            ? '图片'
            : '附件';
    final source = title != null && title.isNotEmpty ? title : '笔记附件';
    final path =
        '$root/v1/blob/${Uri.encodeComponent(parent)}/${Uri.encodeComponent(key)}';
    final view = views?[parent];
    return CloudFile._(
      originalName(path) ??
          _fallbackName(base, stamp, suffix == null ? '' : '.$suffix'),
      avatar ? '个人设置' : '$location / $source',
      size,
      stamp,
      path,
      noteId: view != null &&
              const {null, 0, 'Document', 'document'}.contains(view['layout'])
          ? parent
          : null,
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
    String location,
    dynamic title,
    String path, {
    String? noteId,
  }) {
    final size = item['file_size'];
    final name = item['file_name'];
    if (size is! int || size <= 0 || name is! String || name.trim().isEmpty) {
      return null;
    }
    final source = title is String && title.isNotEmpty ? title : 'AI 产物';
    return CloudFile._(
      name,
      '$location / $source',
      size,
      DateTime.tryParse('${item['created_at'] ?? item['modified_at']}'),
      path,
      isArtifact: true,
      noteId: noteId,
    );
  }

  // BlobPathV1 stores <parent>_<base64url digest>.<ext>; both parts may contain '_'.
  static final _multipart = RegExp(r'^(.+)_([A-Za-z0-9_-]{43}=\.[^/\\]*)$');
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

  // The normal upload queue treats remote deletion as best effort. Here we
  // need the cloud acknowledgement before removing any note content.
  Future<bool> delete(CloudFile file) async {
    final account = await _current();
    final path = file._path;
    if (path == null || file.locked || !_listed.contains(file)) {
      throw StateError('文件不可删除');
    }
    final uri = Uri.parse('${account.baseUrl}$path');
    final id = file.noteId;
    final workspace = Uri.parse(path).pathSegments[2];
    final edit = id != null && !file.isArtifact;
    if (!file.isAvatar) {
      final meta =
          await _data<Map>(account, path.replaceFirst('/blob/', '/metadata/'));
      final parts = Uri.parse(path).pathSegments;
      final key = parts[3] == 'v1' ? '${parts[5]}_${parts[6]}' : parts.last;
      if (meta['workspace_id'] != workspace ||
          meta['file_id'] != key ||
          meta['file_size'] != file.size ||
          (!file.isArtifact &&
              file.modified != DateTime.tryParse('${meta['modified_at']}'))) {
        throw StateError('云端文件已变化');
      }
    }
    if (edit) {
      await DocumentBloc.flushPendingChanges();
      await _current();
      await DocumentSessions.retain(id);
    }
    try {
      if (edit) {
        final opened = await _documents.openDocument(
          documentId: id,
          workspaceId: workspace,
        );
        if (opened.isFailure) throw StateError('无法打开原笔记');
        _noteActions(opened.toNullable()!, uri);
      }
      final current = await _current();
      if (!_listed.contains(file)) throw StateError('资料库已刷新');
      final result = await _json(current, path, method: 'DELETE');
      if (result['code'] != 0) throw const HttpException('删除失败');
      _listed.remove(file);
      await _current();
      try {
        if (edit) {
          // Read again after the request: a collaborator may have edited the gallery.
          final doc = await _readDocument(workspace, id);
          if (doc == null) return false;
          final actions = _noteActions(doc, uri);
          if (actions.isNotEmpty) {
            await _current();
            final applied =
                await _documents.applyAction(documentId: id, actions: actions);
            if (applied.isFailure) return false;
          }
        } else if (id != null) {
          final view = (await ViewBackendService.getView(id)).toNullable();
          if (view == null) return false;
          final extra = jsonDecode(view.extra) as Map;
          final artifacts = extra['agent_artifacts'] as Map?;
          if (artifacts != null) {
            final count = artifacts.length;
            artifacts.removeWhere(
              (_, value) => value is Map && _matches(value['cloud_url'], uri),
            );
            if (artifacts.length != count) {
              await _current();
              final updated = await ViewBackendService.updateView(
                viewId: id,
                extra: jsonEncode(extra),
              );
              if (updated.isFailure) return false;
            }
          }
        }
      } catch (_) {
        return false;
      }
      return true;
    } finally {
      if (edit && await DocumentSessions.release(id)) {
        await _documents.closeDocument(viewId: id);
      }
    }
  }

  static bool _matches(dynamic url, Uri target) {
    if (url is! String) return false;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    if (url.startsWith('/api/')) {
      return target.pathSegments.length >= uri.pathSegments.length &&
          target.pathSegments
                  .skip(target.pathSegments.length - uri.pathSegments.length)
                  .join('/') ==
              uri.pathSegments.join('/');
    }
    return uri.hasAuthority &&
        uri.scheme == target.scheme &&
        uri.origin == target.origin &&
        uri.pathSegments.join('/') == target.pathSegments.join('/');
  }

  List<BlockActionPB> _noteActions(DocumentDataPB doc, Uri target) {
    final actions = <BlockActionPB>[];
    for (final block in doc.blocks.values) {
      if (!const {'file', 'image', 'multi_image', 'video', 'audio'}
          .contains(block.ty)) {
        continue;
      }
      final data = jsonDecode(block.data) as Map;
      bool matches(dynamic entry) =>
          entry is Map && _matches(entry['url'] ?? entry['src'], target);
      final images = data['images'];
      var remove = true;
      if (block.ty == 'multi_image' && images is List) {
        final count = images.length;
        images.removeWhere(matches);
        if (images.length == count) continue;
        remove = images.isEmpty;
      } else if (!matches(data)) {
        continue;
      }
      if (block.id.isEmpty ||
          block.parentId.isEmpty ||
          remove &&
              (doc.meta.childrenMap[block.childrenId]?.children.isNotEmpty ??
                  false)) {
        throw StateError('请在原笔记中处理此附件');
      }
      actions.add(
        BlockActionPB(
          action: remove ? BlockActionTypePB.Delete : BlockActionTypePB.Update,
          payload: BlockActionPayloadPB(
            parentId: block.parentId,
            block: remove
                ? block
                : (BlockPB.fromBuffer(block.writeToBuffer())
                  ..data = jsonEncode(data)),
          ),
        ),
      );
    }
    return actions;
  }

  Stream<List<int>> openRead(CloudFile file) async* {
    final account = await _current();
    final response = await _request(account, file._path!);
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
