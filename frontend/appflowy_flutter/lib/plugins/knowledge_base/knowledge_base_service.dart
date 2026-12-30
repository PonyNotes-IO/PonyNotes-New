import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:appflowy/shared/af_user_profile_extension.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart' show ViewPB;
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
// MediaType is part of the public MultipartFile API.
// ignore: depend_on_referenced_packages
import 'package:http_parser/http_parser.dart';
import 'package:uuid/uuid.dart';

import 'knowledge_base_folder_task.dart';

String kbText(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

enum KnowledgeBaseCategory {
  private,
  shared,
  favorites;

  String label(BuildContext context) => switch (this) {
        private => kbText(context, '私有知识库', 'Private knowledge bases'),
        shared => kbText(context, '共享知识库', 'Shared knowledge bases'),
        favorites => kbText(context, '最爱知识库', 'Favorite knowledge bases'),
      };

  IconData get icon => switch (this) {
        private => Icons.lock_outline,
        shared => Icons.people_outline,
        favorites => Icons.star_border,
      };

  bool includes(KnowledgeBase base) => switch (this) {
        private => base.visibility == 'private',
        shared => base.visibility == 'shared',
        favorites => base.isFavorite,
      };
}

class KnowledgeBase {
  KnowledgeBase.fromJson(Map<String, dynamic> json)
      : id = (json['id'] ?? json['workspace_id']) as String,
        workspaceId = json['workspace_id'] as String,
        name = json['name'] as String,
        type = (json['type'] as String?) ?? 'document',
        icon = (json['icon'] as Map<String, dynamic>?)?['name'] as String?,
        iconColor =
            (json['icon'] as Map<String, dynamic>?)?['color'] as String?,
        visibility = json['visibility'] as String,
        isFavorite = json['is_favorite'] == true,
        canManage = json['can_manage'] == true,
        canChangeVisibility =
            (json['can_change_visibility'] ?? json['can_manage']) == true,
        canWrite = (json['can_write'] ?? json['can_manage']) == true,
        ready = json['ready'] == true;

  final String id;
  final String workspaceId;
  final String name;
  final String type;
  final String? icon;
  final String? iconColor;
  final String visibility;
  final bool isFavorite;
  final bool canManage;
  final bool canChangeVisibility;
  final bool canWrite;
  final bool ready;

  bool get isFaq => type == 'faq';
  bool get canDelete => canManage && id != workspaceId;

  Map<String, String> get target =>
      {'workspace_id': workspaceId, 'base_id': id};

  // Imported notes are snapshots. can_edit refers to the snapshot only.
  String? sourceNoteId(Map<String, dynamic> entry) {
    if (!canWrite || entry['is_note'] != true || entry['status'] == 'deleting') {
      return null;
    }
    final url = entry['url'];
    final uri = url is String ? Uri.tryParse(url) : null;
    if (uri == null ||
        uri.scheme != 'ponynotes' ||
        uri.authority != 'open' ||
        uri.path.isNotEmpty ||
        uri.queryParameters['workspaceId'] != workspaceId) {
      return null;
    }
    final id = uri.queryParameters['viewId'];
    return id != null && Uuid.isValidUUID(fromString: id) ? id : null;
  }
}

class KnowledgeBaseException implements Exception {
  const KnowledgeBaseException(this.status, {this.action});
  final int status;
  final String? action;
}

class _EmptyUploadFile implements Exception {
  const _EmptyUploadFile();
}

String kbError(BuildContext context, Object? error) {
  if (error is _EmptyUploadFile) {
    return kbText(
      context,
      '文件是空的（0 字节）。请重新保存原文件后再上传。',
      'This file is empty (0 bytes). Save a non-empty copy and try again.',
    );
  }
  final status = error is KnowledgeBaseException ? error.status : 503;
  if (error is KnowledgeBaseException &&
      const {
        'note_import_options',
        'import_notes',
        'upload_file',
        'file_import_options',
        'upload_folder',
        'folder_import_options',
        'folder_imports',
        'retry_folder_import',
        'manual_edit',
        'save_manual',
      }.contains(error.action)) {
    final message = switch ((error.action, status)) {
      ('upload_file', 409) => (
          '相同文件已在知识库中。',
          'This file is already in the knowledge base.'
        ),
      ('upload_file', 413) => (
          '文件超过上传上限，请检查文件大小或所选模型的限制。',
          'Check the upload or selected model’s file size limit.'
        ),
      ('upload_file', 406) => (
          '所选语音识别模型不支持此音频格式，请换一个模型。',
          'The speech recognition model does not accept this audio format. Choose another model.'
        ),
      ('upload_file', 415) => (
          '暂不支持此文件格式。',
          'This file format is unsupported.'
        ),
      ('upload_file', 424) => (
          '此格式的解析引擎已不可用。请重新打开确认页并选择可用引擎。',
          'The parser is no longer available. Reopen this dialog and choose an available parser.'
        ),
      ('upload_file', 422) => (
          '请为图片或音频选择对应的解析模型。',
          'Select the appropriate model for the image or audio file.'
        ),
      ('file_import_options' || 'upload_file', 426) ||
      ('file_import_options', 404) =>
        (
          '知识库服务版本不支持读取文件解析能力，请联系管理员更新。',
          'Ask your administrator to update the knowledge service to enable file parsing options.'
        ),
      ('upload_file', 400) => (
          '无法上传此文件，请检查文件内容和名称。',
          'Check the file contents and name.'
        ),
      ('upload_folder', 413) => (
          '压缩包、目录清单或文件大小超过导入上限。',
          'The archive, folder manifest, or a file exceeds the import limit.'
        ),
      ('upload_folder', 400 || 415) => (
          '目录无法导入，请检查文件名、路径和文件格式。',
          'Check the folder paths, filenames, and file formats.'
        ),
      ('import_notes', 400) => (
          '此笔记没有可导入的正文。',
          'This note has no text to import.'
        ),
      ('manual_edit', 415) => (
          '在线编辑仅支持 UTF-8 编码的 Markdown 文本。',
          'Online editing requires UTF-8 Markdown text.'
        ),
      ('import_notes' || 'manual_edit' || 'save_manual', 413) => (
          '正文超过 20 万字符。',
          'The content exceeds 200,000 characters.'
        ),
      ('save_manual', 409) => (
          '文档已被更新。请复制当前内容，再重新打开编辑。',
          'The document changed. Copy your edits and reopen it.'
        ),
      ('save_manual', 400) => ('请检查标题和正文。', 'Check the title and content.'),
      (_, 404) => (
          '知识库服务未提供此接口，或资料已被移除。',
          'The server does not offer this action, or the item was removed.'
        ),
      _ => null,
    };
    if (message != null) return kbText(context, message.$1, message.$2);
  }
  if (error is KnowledgeBaseException &&
      (error.action == 'workspace_sync' || error.action == 'base_sync')) {
    final library = error.action == 'base_sync';
    return switch (status) {
      400 => kbText(
          context,
          '请检查数据源凭据和同步范围。',
          'Check the data source credentials and sync scope.',
        ),
      409 when library => kbText(
          context,
          '数据源正在同步或配置已更改，请刷新后重试。',
          'The source is syncing or its settings changed. Refresh and try again.',
        ),
      426 when library => kbText(
          context,
          '知识库服务需要更新才能使用新版同步。',
          'Update the knowledge service to use the new sync flow.',
        ),
      401 || 403 when library => kbText(
          context,
          '你没有此知识库的访问或管理权限，请刷新列表。',
          'Access denied. Refresh your knowledge bases.',
        ),
      401 || 403 => kbText(
          context,
          '请登录有写入权限的云端工作空间。',
          'Sign in to a cloud workspace you can edit.',
        ),
      404 when library => kbText(
          context,
          '知识库同步接口不可用，请刷新后重试。',
          'Knowledge base sync is unavailable. Refresh and try again.',
        ),
      404 => kbText(
          context,
          '工作空间同步接口不可用，请刷新后重试。',
          'Workspace sync is unavailable. Refresh and try again.',
        ),
      _ when library => kbText(
          context,
          '知识库同步暂不可用，请稍后重试。',
          'Knowledge base sync is unavailable. Try again shortly.',
        ),
      _ => kbText(
          context,
          '工作空间同步暂不可用，请稍后重试。',
          'Workspace sync is unavailable. Try again shortly.',
        ),
    };
  }
  return switch (status) {
    400 when error is KnowledgeBaseException && error.action == 'data_source' =>
      kbText(
        context,
        '数据源操作失败，请检查凭据、资源范围及同步配置。',
        'Check the credentials, resource scope and sync settings.',
      ),
    404 when error is KnowledgeBaseException && error.action == 'data_source' =>
      kbText(
        context,
        '当前服务尚不支持此数据源操作，请联系管理员更新。',
        'This data source operation requires a server update.',
      ),
    409 when error is KnowledgeBaseException && error.action == 'data_source' =>
      kbText(
        context,
        '数据源正在同步或配置已更改，请刷新后重试。',
        'The source is syncing or its settings changed. Refresh and try again.',
      ),
    400 => kbText(
        context,
        '知识库参数无效，请检查后重试。',
        'Check the knowledge base details and try again.',
      ),
    401 => kbText(context, '请登录云端账号后使用知识库。', 'Sign in to use knowledge bases.'),
    403 => kbText(
        context,
        '你没有此知识库的访问或管理权限，请刷新列表。',
        'Access denied. Refresh your knowledge bases.',
      ),
    404
        when error is KnowledgeBaseException &&
            (error.action == 'create' || error.action == 'create_configured') =>
      kbText(
        context,
        '当前知识库服务尚不支持创建，请联系管理员更新。',
        'Creating knowledge bases requires a server update. Contact your administrator.',
      ),
    404
        when error is KnowledgeBaseException &&
            const {
              'wiki_update_page',
              'wiki_history',
              'wiki_revision',
              'wiki_revert',
              'wiki_delete_page',
            }.contains(error.action) =>
      kbText(
        context,
        '页面已移除，或知识库服务尚未更新。',
        'The page was removed or the knowledge service needs an update.',
      ),
    409
        when error is KnowledgeBaseException &&
            const {'wiki_history', 'wiki_revision', 'wiki_revert'}
                .contains(error.action) =>
      kbText(
        context,
        '页面版本已变化，请关闭并重新打开版本历史。',
        'The page changed. Reopen version history.',
      ),
    409
        when error is KnowledgeBaseException &&
            error.action == 'wiki_update_page' =>
      kbText(
        context,
        '页面版本已变化，请保留修改内容并重新打开页面。',
        'The page changed. Copy your edits and reopen the page.',
      ),
    404 when error is KnowledgeBaseException && error.action == 'gallery' =>
      kbText(
        context,
        '当前知识库服务需要更新后才能使用画廊。',
        'The gallery requires a server update.',
      ),
    404
        when error is KnowledgeBaseException &&
            (error.action == 'wiki' ||
                error.action == 'wiki_page' ||
                error.action == 'wiki_graph') =>
      kbText(
        context,
        '当前知识库服务需要更新后才能查看 Wiki 或图谱。',
        'Viewing Wiki or graph content requires a server update.',
      ),
    404
        when error is KnowledgeBaseException &&
            (error.action == 'web_import_options' ||
                error.action == 'import_url') =>
      kbText(
        context,
        '当前知识库服务尚不支持网页导入，请联系管理员更新。',
        'Importing web pages requires a server update. Contact your administrator.',
      ),
    409 when error is KnowledgeBaseException && error.action == 'import_url' =>
      kbText(
        context,
        '该网页已存在于知识库中。',
        'This web page already exists in the knowledge base.',
      ),
    422
        when error is KnowledgeBaseException &&
            error.action == 'regenerate_summary' =>
      kbText(
        context,
        '此知识库尚未配置摘要模型。请在知识库的模型配置中选择摘要模型后重试。',
        'This library has no summary model. Choose one in the library’s model settings, then retry.',
      ),
    404
        when error is KnowledgeBaseException &&
            const {'download_document', 'add_document_tag'}
                .contains(error.action) =>
      kbText(
        context,
        '当前服务未提供此操作，或文档已移除。',
        'The server does not offer this action or the document was removed.',
      ),
    409
        when error is KnowledgeBaseException &&
            error.action == 'edit_document_summary' =>
      kbText(
        context,
        '摘要已更新或正在生成。请复制草稿，刷新文档后再试。',
        'The summary changed or is being generated. Copy your draft and refresh the document before trying again.',
      ),
    409 => kbText(
        context,
        '操作冲突，请刷新后重试。',
        'The knowledge base changed. Refresh and try again.',
      ),
    _ => kbText(
        context,
        '知识库暂时无法连接，请稍后重试。',
        'Cannot connect to knowledge bases. Please try again.',
      ),
  };
}

enum DocumentDeletionResult { completed, failed, pending, unavailable, cancelled }

class KnowledgeBaseService {
  KnowledgeBaseService(this.credentials, {http.Client? client})
      : _client = client ?? http.Client();

  factory KnowledgeBaseService.forUser(String userId) => KnowledgeBaseService(
        () async {
          final config = (await UserEventGetCloudConfig().send()).fold(
            (value) => value,
            (error) => throw const KnowledgeBaseException(503),
          );
          final profile =
              (await UserBackendService.getCurrentUserProfile()).fold(
            (value) => value,
            (error) => throw const KnowledgeBaseException(401),
          );
          final token = profile.authorizationAccessToken;
          if (profile.id.toString() != userId || token == null) {
            throw const KnowledgeBaseException(401);
          }
          if (config.serverUrl.isEmpty) {
            throw const KnowledgeBaseException(503);
          }
          return (config.serverUrl, token);
        },
      );

  final Future<(String, String)> Function() credentials;
  final http.Client _client;
  bool _closed = false;

  Future<ViewPB?> loadSourceNote(String viewId) async =>
      (await ViewBackendService.getView(viewId)).toNullable();

  Future<Map<String, dynamic>> post(
    String action, [
    Map<String, dynamic> payload = const {},
  ]) async {
    final response = await _post(action, payload);
    return _result(response);
  }

  Map<String, dynamic> _result(http.Response response) {
    final result =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    if (result['success'] != true) throw const KnowledgeBaseException(503);
    return result['data'] as Map<String, dynamic>;
  }

  Future<void> deleteDocuments(KnowledgeBase base, List<String> ids) async {
    final result = await post('manage_documents', {
      ...base.target,
      'operation': 'delete',
      'document_ids': ids,
    });
    if (result['submitted'] != true) {
      throw const KnowledgeBaseException(503, action: 'manage_documents');
    }
  }

  // The normal list can hide a document while the worker is still deleting it.
  Future<DocumentDeletionResult> waitForDocumentDeletion(
    KnowledgeBase base,
    List<String> ids, {
    required bool Function() isActive,
  }) async {
    final deleting = <String>{};
    const attempts = 30;
    for (var attempt = 0; attempt < attempts; attempt++) {
      if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 1));
      var remaining = false;
      for (final batch in ids.slices(50)) {
        if (!isActive()) return DocumentDeletionResult.cancelled;
        final data = await post('documents', {
          ...base.target,
          'document_ids': batch,
        });
        if (!isActive()) return DocumentDeletionResult.cancelled;
        final rows = data['documents'];
        if (data['status'] != 'ready' || rows is! List) {
          return DocumentDeletionResult.unavailable;
        }
        for (final row in rows) {
          if (row is! Map || !batch.contains(row['id'])) {
            return DocumentDeletionResult.unavailable;
          }
          remaining = true;
          final id = row['id'] as String;
          if (row['status'] == 'deleting') deleting.add(id);
          // An earlier parse failure can still be visible before the job starts.
          if (row['status'] == 'failed' && deleting.contains(id)) {
            return DocumentDeletionResult.failed;
          }
        }
      }
      if (!remaining) return DocumentDeletionResult.completed;
    }
    return DocumentDeletionResult.pending;
  }

  Future<String> uploadFile(
    KnowledgeBase base, {
    required String name,
    required int size,
    required Stream<List<int>> contents,
    String? folder,
    Map<String, dynamic>? options,
  }) async {
    const action = 'upload_file';
    if (size == 0) throw const _EmptyUploadFile();
    if (size > 50 * 1024 * 1024) {
      throw const KnowledgeBaseException(413, action: action);
    }
    final (baseUrl, token) = await credentials();
    if (_closed) throw const KnowledgeBaseException(401);
    final request = http.MultipartRequest(
      'POST',
      _endpoint(baseUrl, '${base.workspaceId}/${base.id}/$action'),
    )
      ..headers['Authorization'] = 'Bearer $token'
      ..fields['name'] = name
      ..files
          .add(http.MultipartFile('file', contents, size, filename: 'upload'));
    if (folder != null) request.fields['relative_path'] = folder;
    if (options != null) request.fields['options'] = jsonEncode(options);
    final response = await _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 120));
    _checkResponse(response, action);
    return _result(response)['document_id'] as String;
  }

  Future<List<KnowledgeBaseFolderTag>> folderImportOptions(
    KnowledgeBase base,
  ) async {
    final data = await post('folder_import_options', base.target);
    return (data['tags'] as List)
        .cast<Map<String, dynamic>>()
        .map(KnowledgeBaseFolderTag.fromJson)
        .toList();
  }

  Future<List<KnowledgeBaseFolderTask>> folderImports(
      KnowledgeBase base) async {
    final data = await post('folder_imports', base.target);
    return (data['folders'] as List)
        .cast<Map<String, dynamic>>()
        .map(KnowledgeBaseFolderTask.fromJson)
        .where((task) => task.baseId == base.id)
        .toList();
  }

  Future<KnowledgeBaseFolderTask> retryFolderImport(
    KnowledgeBase base,
    String folderId,
  ) async {
    const action = 'retry_folder_import';
    final data = await post(action, {...base.target, 'folder_id': folderId});
    final task = KnowledgeBaseFolderTask.fromJson(data);
    if (task.baseId != base.id || task.id != folderId) {
      throw const KnowledgeBaseException(503, action: action);
    }
    return task;
  }

  Future<void> uploadFolder(
    KnowledgeBase base, {
    required Map<String, Object> manifest,
    required int size,
    required Stream<List<int>> contents,
    required void Function(double) onProgress,
  }) async {
    const action = 'upload_folder';
    if (size <= 0) throw const KnowledgeBaseException(400, action: action);
    final encodedManifest = jsonEncode(manifest);
    if (size > 200 * 1024 * 1024 ||
        utf8.encode(encodedManifest).length > 1024 * 1024) {
      throw const KnowledgeBaseException(413, action: action);
    }
    final (baseUrl, token) = await credentials();
    if (_closed) throw const KnowledgeBaseException(401);
    final abort = Completer<void>();
    var sent = 0;
    onProgress(0);
    final body = contents.map((chunk) {
      sent += chunk.length;
      onProgress(min(sent / size, 1.0));
      return chunk;
    });
    final request = http.AbortableMultipartRequest(
      'POST',
      _endpoint(baseUrl, '${base.workspaceId}/${base.id}/$action'),
      abortTrigger: abort.future,
    )
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $token'
      ..fields['manifest'] = encodedManifest
      ..files.add(http.MultipartFile(
        'archive',
        body,
        size,
        filename: 'folder.zip',
        contentType: MediaType('application', 'zip'),
      ));
    final response =
        await _client.send(request).then(http.Response.fromStream).timeout(
      const Duration(minutes: 15),
      onTimeout: () {
        abort.complete();
        throw TimeoutException('Folder upload timed out');
      },
    );
    if (_closed) throw const KnowledgeBaseException(401);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw KnowledgeBaseException(response.statusCode, action: action);
    }
    _result(response);
  }

  Future<Map<String, dynamic>> fileView(
    String action,
    KnowledgeBase base,
    String documentId, [
    Map<String, dynamic> options = const {},
  ]) async {
    final data = await post(action, {
      ...base.target,
      ...options,
      'document_id': documentId,
    });
    if (data['status'] != 'awaiting_sync' &&
        data['document_id'] != documentId) {
      throw KnowledgeBaseException(404, action: action);
    }
    return data;
  }

  Future<Uint8List> exportFaq(KnowledgeBase base, String format) async {
    final response = await _post('faq_export', {
      ...base.target,
      'format': format,
    });
    if (response.headers['content-type']?.split(';').first !=
        'application/octet-stream') {
      throw const KnowledgeBaseException(415, action: 'faq_export');
    }
    return response.bodyBytes;
  }

  Future<Uint8List> downloadDocument(
    KnowledgeBase base,
    String documentId,
  ) async {
    final response = await _post('download_document', {
      ...base.target,
      'document_id': documentId,
    });
    if (response.headers['content-type']?.split(';').first !=
        'application/octet-stream') {
      throw const KnowledgeBaseException(415, action: 'download_document');
    }
    return response.bodyBytes;
  }

  Future<Uint8List> galleryImage(
    KnowledgeBase base,
    String documentId,
    String imageId, {
    String? reference,
  }) async {
    final response = await _post('gallery_image', {
      ...base.target,
      'document_id': documentId,
      'image_id': imageId,
      if (reference != null) 'reference': reference,
    });
    if (response.headers['content-type']?.startsWith('image/') != true) {
      throw const KnowledgeBaseException(415, action: 'gallery_image');
    }
    return response.bodyBytes;
  }

  Future<http.Response> _post(
    String action,
    Map<String, dynamic> payload,
  ) async {
    final (baseUrl, token) = await credentials();
    if (_closed) throw const KnowledgeBaseException(401);
    final response = await _client
        .post(
          _endpoint(baseUrl, action),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 120));
    _checkResponse(response, action);
    return response;
  }

  Uri _endpoint(String baseUrl, String path) => Uri.parse(
        '${baseUrl.replaceFirst(RegExp(r'/+$'), '')}/api/knowledge/$path',
      );

  void _checkResponse(http.Response response, String action) {
    if (_closed) throw const KnowledgeBaseException(401);
    if (response.statusCode != 200) {
      throw KnowledgeBaseException(response.statusCode, action: action);
    }
  }

  Future<List<KnowledgeBase>> bases({String? workspaceId}) async {
    final data = await post('bases', {
      if (workspaceId != null) 'workspace_id': workspaceId,
    });
    return (data['bases'] as List)
        .map((item) => KnowledgeBase.fromJson(item as Map<String, dynamic>))
        .where((base) => workspaceId == null || base.workspaceId == workspaceId)
        .toList();
  }

  void close() {
    _closed = true;
    _client.close();
  }
}
