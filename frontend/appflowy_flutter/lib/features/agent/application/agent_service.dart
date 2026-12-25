import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:appflowy/features/ai_internal/application/knowledge_model_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/workspace/application/sidebar/space/space_bloc.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:http/http.dart' as http;
import 'agent_internal_service.dart';
import 'agent_reference.dart';
import 'agent_starter_question.dart';
import 'agent_definition.dart';
import 'agent_error.dart';
import 'agent_artifacts.dart';
import 'package:path/path.dart' as p;

typedef AgentFollowUpSet = ({
  String status,
  List<AgentStarterQuestion> items,
  bool allowRegenerate,
});

/// Cloud scopes requests; WeKnora runs the tool loop.
class AgentService {
  AgentService({
    http.Client? client,
    Future<AgentCloudAccount> Function()? account,
    Future<List<ViewPB>> Function()? referenceViews,
  })  : _client = client,
        _account = account ?? AgentCloudAccount.current,
        _referenceViews = referenceViews;
  final http.Client? _client;
  final Future<AgentCloudAccount> Function() _account;
  final Future<List<ViewPB>> Function()? _referenceViews;
  http.Client? _streamClient;

  // Each running conversation owns its own cancellable HTTP stream.
  AgentService forConversation() => AgentService(
        client: _client,
        account: _account,
        referenceViews: _referenceViews,
      );

  Future<List<AgentDefinition>> agents(
    String workspace, {
    String? expectedIdentity,
    bool sharedBuiltins = false,
  }) async {
    final before = expectedIdentity ?? await identity(workspace);
    final data = await _sendJson(
      await _request(
        'GET',
        workspace,
        '',
        sharedBuiltins ? '/agents?visibility=shared' : '/agents',
        null,
        before,
      ),
      agentCatalog: true,
    );
    if (before != await identity(workspace)) {
      throw StateError('账号或工作区已切换，请重新选择智能体');
    }
    return (data['items'] as List)
        .map((item) => AgentDefinition.fromJson(item as Map))
        .toList();
  }

  Future<AgentStarterSet> starterQuestions({
    required String workspace,
    required String identity,
    required AgentDefinition agent,
    required List<AgentReference> references,
    String? conversation,
  }) async {
    final request = await _request(
      'POST',
      workspace,
      '',
      '/suggested-questions',
      {
        'agent': {
          'id': agent.id,
          if (agent.sourceTenantId != null)
            'source_tenant_id': agent.sourceTenantId,
        },
        if (agent.builtinScope != null) 'builtin_scope': agent.builtinScope,
        if (conversation != null) 'conversation_id': conversation,
        'references': references.map((item) => item.toJson()).toList(),
      },
      identity,
    );
    final data = await _sendJson(request);
    await accountFor(workspace, identity);
    return (
      enabled: data['enabled'] != false,
      items: (data['items'] as List)
          .map((item) => AgentStarterQuestion.fromJson(item as Map))
          .toList(growable: false),
    );
  }

  Future<AgentFollowUpSet> followUpQuestions({
    required String workspace,
    required String identity,
    required String conversation,
    required String message,
    required bool regenerate,
  }) async {
    final data = await _sendJson(
      await _request(
        regenerate ? 'POST' : 'GET',
        workspace,
        conversation,
        '/messages/${Uri.encodeComponent(message)}/suggestions',
        null,
        identity,
      ),
    );
    await accountFor(workspace, identity);
    return (
      status: data['status'] as String,
      items: (data['items'] as List)
          .map((item) => AgentStarterQuestion.fromJson(item as Map))
          .toList(growable: false),
      allowRegenerate: data['allow_regenerate'] == true,
    );
  }

  Future<Map<String, dynamic>> workspaceAgents(
    String workspace,
    String identity, {
    String method = 'GET',
    String path = '',
    Map<String, dynamic>? body,
  }) async {
    final request = await _request(
      method,
      workspace,
      '',
      '/workspace-agents$path',
      body,
      identity,
    );
    final response = await _sendJson(request);
    await accountFor(workspace, identity);
    return response;
  }

  Future<List<Map<String, dynamic>>> libraryModelOptions(
    String workspace,
    String identity,
  ) async {
    final knowledge = KnowledgeBaseService(
      () async {
        final account = await accountFor(workspace, identity);
        return (account.baseUrl, account.accessToken);
      },
      client: _client,
    );
    try {
      final models =
          await KnowledgeModelService(knowledge, workspace).bindingModels();
      await accountFor(workspace, identity);
      return [
        for (final model in models)
          if (model.canEdit &&
              !model.builtin &&
              (model.data['status'] ?? 'active') == 'active')
            {'id': model.id, 'name': model.label, 'type': model.data['type']},
      ];
    } finally {
      if (_client == null) knowledge.close();
    }
  }

  Future<List<AgentReference>> references(
    String workspace, {
    String conversation = '',
  }) async {
    final before = await identity(workspace);
    final data = await request('GET', workspace, conversation, '/references');
    if (before != await identity(workspace)) {
      throw StateError('账号已切换，请重新选择引用');
    }
    final items = (data['items'] as List)
        .map((item) => AgentReference.fromJson(item as Map))
        .toList();
    // Older Cloud catalogs omit location metadata; reuse the sidebar's folder.
    if (items.any(
      (i) => i.kind == 'note' && (i.visibility == null || i.spaceName.isEmpty),
    )) {
      try {
        final snapshot = await (_referenceViews?.call() ??
            ViewBackendService.getAllViews().then(
              (result) => result.fold(
                (value) => value.items,
                (error) => throw StateError(error.msg),
              ),
            ));
        final views = {for (final view in snapshot) view.id: view};
        for (var i = 0; i < items.length; i++) {
          final item = items[i];
          if (item.kind != 'note' ||
              (item.visibility != null && item.spaceName.isNotEmpty)) {
            continue;
          }
          final ancestors = <ViewPB>[];
          final visited = <String>{};
          var view = views[item.id];
          while (view != null && view.id != workspace && visited.add(view.id)) {
            ancestors.add(view);
            view = views[view.parentViewId];
          }
          // The native folder follows the active workspace, so reject another
          // workspace's snapshot and incomplete or cyclic ancestry.
          if (view?.id != workspace) continue;
          final spaces = ancestors.where((v) {
            if (!v.isSpace) return false;
            final permission = (jsonDecode(v.extra) as Map)['space_permission'];
            return permission is int &&
                permission >= 0 &&
                permission < SpacePermission.values.length;
          }).toList();
          if (spaces.isEmpty) continue;
          items[i] = AgentReference(
            kind: item.kind,
            id: item.id,
            name: item.name,
            subtitle: item.subtitle,
            description: item.description,
            creatorName: item.creatorName,
            available: item.available,
            visibility: item.visibility ??
                (spaces.any((v) => v.spacePermission == SpacePermission.private)
                    ? 'private'
                    : 'shared'),
            spaceName:
                item.spaceName.isEmpty ? spaces.first.name : item.spaceName,
          );
        }
      } catch (error) {
        Log.warn('Failed to read reference space metadata: $error');
      }
    }
    if (before != await identity(workspace)) {
      throw StateError('账号已切换，请重新选择引用');
    }
    return items;
  }

  Future<void> retrySharedArtifacts(
    String workspace,
    String identity,
    String document,
    String message,
  ) async {
    await _sendJson(
      await _request(
        'POST',
        workspace,
        document,
        '/messages/${Uri.encodeComponent(message)}/artifacts/sync',
        null,
        identity,
      ),
    );
  }

  Future<List<dynamic>> cloudArtifacts(
    String workspace,
    String identity,
  ) async {
    final data = await _sendJson(
      await _request('GET', workspace, '', '/artifacts', null, identity),
    );
    await accountFor(workspace, identity);
    final items = data['items'];
    if (items is! List) throw const FormatException('云端产物列表无效');
    return items;
  }

  Future<String> syncArtifact(
    String workspace,
    String identity,
    AgentArtifact item,
    AgentArtifacts storage, {
    bool automatic = false,
  }) async {
    if (item.identity != identity) throw StateError('账号或工作区已切换');
    if (item.shared) throw StateError('共享会话产物由云端同步');
    if (item.cloudUrl != null) return item.cloudUrl!;
    if (await item.file.length() != item.size) throw StateError('本地文件大小已变化');
    if (automatic && await storage.wasCloudDeleted(item.file)) {
      throw StateError('产物已从云端删除');
    }
    final url = await uploadArtifact(
      identity,
      workspace,
      item.file,
      'pn-agent-v1-${item.document}-${item.message}-${item.index}${p.extension(item.file.path)}',
    );
    await accountFor(workspace, identity);
    if (automatic && await storage.wasCloudDeleted(item.file)) {
      throw StateError('产物已从云端删除');
    }
    final metadata = {...item.metadata, 'cloud_url': url};
    if (item.independent) {
      await _sendJson(
        await _request(
          'POST',
          workspace,
          item.document,
          '/artifacts',
          metadata,
          identity,
        ),
      );
    } else {
      await _updateNoteArtifact(workspace, identity, item, metadata);
    }
    await accountFor(workspace, identity);
    await storage.save(
      identity: identity,
      document: item.document,
      message: item.message,
      artifact: metadata,
      documentName: item.documentName,
      independent: item.independent,
      restoreCloudLink: !automatic,
      download: (_) => throw StateError('本地文件已变化，请刷新'),
    );
    return url;
  }

  Future<void> deleteCloudArtifact(String workspace, AgentArtifact item) async {
    final identity = item.identity;
    final url = item.cloudUrl;
    if (identity == null || url == null || (!item.mine && !item.shared)) {
      throw StateError('无法删除此云端产物');
    }
    final request = await _cloudBlobRequest('DELETE', identity, workspace, url);
    final prefix = 'pn-agent-v1-${item.document}-${item.message}-${item.index}';
    final id = request.url.pathSegments.last;
    if (id != prefix &&
        !(id.startsWith(prefix) &&
            RegExp(r'^\.[a-zA-Z0-9]{1,12}$')
                .hasMatch(id.substring(prefix.length)))) {
      throw StateError('云端文件与当前产物不匹配');
    }
    final result = await _sendJson(request);
    if (result['code'] != 0) {
      throw StateError('${result['message'] ?? result['msg'] ?? '云端删除失败'}');
    }
    if (!item.independent) {
      await _updateNoteArtifact(workspace, identity, item, null);
    }
  }

  Future<void> _updateNoteArtifact(
    String workspace,
    String identity,
    AgentArtifact item,
    Map<String, dynamic>? metadata,
  ) async {
    await accountFor(workspace, identity);
    final view = (await ViewBackendService.getView(item.document))
        .fold((v) => v, (e) => throw StateError(e.msg));
    final extra = view.extra.isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(view.extra) as Map);
    final files =
        Map<String, dynamic>.from(extra['agent_artifacts'] as Map? ?? {});
    final key = '${item.message}/${item.index}';
    if (metadata != null) {
      files[key] = metadata;
    } else {
      final current = files[key];
      if (current is! Map || current['cloud_url'] != item.cloudUrl) return;
      files.remove(key);
    }
    extra['agent_artifacts'] = files;
    await accountFor(workspace, identity);
    (await ViewBackendService.updateView(
      viewId: item.document,
      extra: jsonEncode(extra),
    ))
        .fold((_) {}, (e) => throw StateError(e.msg));
  }

  Future<String> uploadArtifact(
    String identity,
    String workspace,
    File file,
    String name,
  ) async {
    final account = await _account();
    if ('${account.baseUrl}|${account.userId}|$workspace' != identity) {
      throw StateError('账号或工作区已切换');
    }
    final uri = Uri.parse(
      '${account.baseUrl}/api/file_storage/${Uri.encodeComponent(workspace)}/blob/${Uri.encodeComponent(name)}',
    );
    final request = http.StreamedRequest('PUT', uri)
      ..followRedirects = false
      ..contentLength = await file.length()
      ..headers.addAll({
        'Authorization': 'Bearer ${account.accessToken}',
        'Content-Type': 'application/octet-stream',
      });
    final client = _client ?? http.Client();
    try {
      final pending = client.send(request);
      await request.sink
          .addStream(file.openRead())
          .timeout(const Duration(seconds: 600));
      await request.sink.close();
      final response = await http.Response.fromStream(await pending)
          .timeout(const Duration(seconds: 600));
      checkAgentResponse(response.statusCode, utf8.decode(response.bodyBytes));
      final result = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      if (result['code'] != null && result['code'] != 0) {
        throw StateError('${result['message'] ?? result['msg'] ?? '云同步失败'}');
      }
      return uri.toString();
    } finally {
      if (_client == null) client.close();
    }
  }

  Future<void> downloadArtifact(
    String identity,
    String workspace,
    String document,
    String message,
    int index,
    File destination,
  ) async {
    final request = await _request(
      'GET',
      workspace,
      document,
      '/messages/${Uri.encodeComponent(message)}/artifacts/$index',
      null,
      identity,
    );
    await _download(request, destination);
  }

  Future<void> downloadCloudArtifact(
    String identity,
    String workspace,
    String url,
    File destination,
  ) async {
    await _download(
      await _cloudBlobRequest('GET', identity, workspace, url),
      destination,
    );
  }

  Future<http.Request> _cloudBlobRequest(
    String method,
    String identity,
    String workspace,
    String url,
  ) async {
    final account = await accountFor(workspace, identity);
    final base = Uri.parse(account.baseUrl);
    final uri = url.startsWith('/api/file_storage/')
        ? Uri.parse('${account.baseUrl}$url')
        : Uri.parse(url);
    if (uri.origin != base.origin ||
        !uri.path.startsWith(
          '${base.path}/api/file_storage/${Uri.encodeComponent(workspace)}/blob/',
        ) ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw StateError('云端产物不属于当前工作区');
    }
    return http.Request(method, uri)
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer ${account.accessToken}';
  }

  Future<void> _download(http.Request request, File destination) async {
    final client = _client ?? http.Client();
    final sink = destination.openWrite();
    try {
      final response =
          await client.send(request).timeout(const Duration(seconds: 90));
      if (response.statusCode != 200) {
        checkAgentResponse(
          response.statusCode,
          await response.stream.bytesToString(),
        );
      }
      await sink
          .addStream(response.stream.timeout(const Duration(seconds: 90)));
      await sink.flush();
    } finally {
      await sink.close();
      if (_client == null) client.close();
    }
  }

  Future<String> identity(String workspace) async {
    final account = await _account();
    return '${account.baseUrl}|${account.userId}|$workspace';
  }

  Future<AgentCloudAccount> accountFor(
    String workspace,
    String? identity,
  ) async {
    final account = await _account();
    if (identity != null &&
        identity != '${account.baseUrl}|${account.userId}|$workspace') {
      throw StateError('账号或工作区已切换');
    }
    return account;
  }

  Future<http.Request> _request(
    String method,
    String workspace,
    String document,
    String suffix, [
    Map<String, dynamic>? body,
    String? expectedIdentity,
  ]) async {
    final account = await accountFor(workspace, expectedIdentity);
    final request =
        http.Request(method, _uri(account, workspace, document, suffix));
    request.followRedirects = false;
    request.headers['Authorization'] = 'Bearer ${account.accessToken}';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    return request;
  }

  static Uri _uri(
    AgentCloudAccount account,
    String workspace,
    String document,
    String suffix,
  ) =>
      Uri.parse(
        '${account.baseUrl}/api/ai/agent/conversations/${Uri.encodeComponent(workspace)}${document.isEmpty ? '' : '/${Uri.encodeComponent(document)}'}$suffix',
      );

  /// Streams the body in chunks so large attachments report real progress
  /// instead of a single indeterminate spinner. [onProgress] receives the
  /// number of body bytes the transport has actually pulled.
  Future<http.StreamedRequest> _streamedRequest(
    String method,
    String workspace,
    String document,
    String suffix,
    Map<String, dynamic> body,
    void Function(int sent, int total) onProgress,
  ) async {
    final account = await _account();
    final encoded = utf8.encode(jsonEncode(body));
    final request = http.StreamedRequest(
      method,
      _uri(account, workspace, document, suffix),
    )
      ..followRedirects = false
      ..contentLength = encoded.length
      ..headers['Authorization'] = 'Bearer ${account.accessToken}'
      ..headers['Content-Type'] = 'application/json';
    var sent = 0;
    // The map only runs when the transport pulls, so this tracks real progress.
    unawaited(
      request.sink
          .addStream(
            Stream<List<int>>.fromIterable(_chunks(encoded)).map((chunk) {
              sent += chunk.length;
              onProgress(sent, encoded.length);
              return chunk;
            }),
          )
          .whenComplete(request.sink.close)
          .catchError((Object _) {}),
    );
    return request;
  }

  static Iterable<List<int>> _chunks(
    List<int> bytes, [
    int size = 64 * 1024,
  ]) sync* {
    for (var start = 0; start < bytes.length; start += size) {
      yield bytes.sublist(
        start,
        start + size > bytes.length ? bytes.length : start + size,
      );
    }
  }

  Future<Map<String, dynamic>> request(
    String method,
    String workspace,
    String document,
    String suffix, [
    Map<String, dynamic>? body,
  ]) async {
    final request = await _request(method, workspace, document, suffix, body);
    return _sendJson(
      request,
      agentCatalog: method == 'GET' && document.isEmpty && suffix == '/agents',
    );
  }

  Future<Map<String, dynamic>> readHistory(
    String workspace,
    String identity, {
    String document = '',
    int offset = 0,
  }) async {
    final request = await _request(
      'GET',
      workspace,
      document,
      document.isEmpty ? '/history?offset=$offset' : '/history',
      null,
      identity,
    );
    final result = await _sendJson(request);
    await accountFor(workspace, identity);
    return result;
  }

  Future<void> continueChat(
    String workspace,
    String identity,
    String document,
    Map<String, dynamic> question,
  ) async {
    final request = await _request(
      'POST',
      workspace,
      document,
      '/history/messages',
      question,
      identity,
    );
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      request.headers['X-Pony-AI-Pilot'] = '1';
    }
    await _sendJson(request);
    await accountFor(workspace, identity);
  }

  Future<void> deleteConversation(
    String workspace,
    String id,
    String identity,
  ) async {
    final request = await _request('DELETE', workspace, id, '', null, identity);
    await _sendJson(request);
  }

  Future<Map<String, dynamic>> forkConversation(
    String workspace,
    String conversation,
    String identity,
    Map<String, dynamic> body,
  ) async =>
      _sendJson(
        await _request(
          'POST',
          workspace,
          conversation,
          '/fork',
          body,
          identity,
        ),
      );

  Future<Map<String, dynamic>> _sendJson(
    http.Request request, {
    bool agentCatalog = false,
  }) async {
    final client = _client ?? http.Client();
    try {
      final response =
          await http.Response.fromStream(await client.send(request))
              .timeout(const Duration(seconds: 90));
      if (agentCatalog) {
        if (response.statusCode >= 400) {
          Log.warn('Agent catalog request failed: HTTP ${response.statusCode}');
        }
        if (response.statusCode == 404) {
          throw StateError('当前服务器尚未提供智能体列表，请更新服务器后重试');
        }
      }
      checkAgentResponse(response.statusCode, utf8.decode(response.bodyBytes));
      if (response.statusCode == 204) return {};
      return Map<String, dynamic>.from(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map,
      );
    } finally {
      if (_client == null) client.close();
    }
  }

  /// WeKnora parses uploaded files asynchronously, so the client polls this
  /// while an attachment has not reached a terminal state.
  Future<List<Map<String, dynamic>>> attachmentStatus(
    String workspace,
    String document,
  ) async {
    final data = await request('GET', workspace, document, '/attachments');
    final items = data['attachments'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
  }

  Stream<Map<String, dynamic>> stream(
    String method,
    String workspace,
    String document,
    String suffix, [
    Map<String, dynamic>? body,
  ]) async* {
    final request = await _request(method, workspace, document, suffix, body);
    yield* _events(request);
  }

  /// Same as [stream] but reports how much of the request body the transport
  /// has consumed, which is what makes attachment uploads observable.
  Stream<Map<String, dynamic>> streamWithProgress(
    String method,
    String workspace,
    String document,
    String suffix,
    Map<String, dynamic> body, {
    void Function(int sent, int total)? onProgress,
  }) async* {
    final request = onProgress == null
        ? await _request(method, workspace, document, suffix, body)
        : await _streamedRequest(
            method,
            workspace,
            document,
            suffix,
            body,
            onProgress,
          );
    yield* _events(request);
  }

  Stream<Map<String, dynamic>> _events(http.BaseRequest request) async* {
    request.headers['Accept'] = 'text/event-stream';
    final client = _client ?? http.Client();
    _streamClient = client;
    try {
      final response =
          await client.send(request).timeout(const Duration(seconds: 90));
      if (response.statusCode != 200) {
        checkAgentResponse(
          response.statusCode,
          await response.stream.bytesToString(),
        );
      }
      if (!(response.headers['content-type'] ?? '')
          .startsWith('text/event-stream')) {
        throw StateError('知识助手返回了无效的事件流');
      }
      yield* decodeEvents(response.stream);
    } finally {
      if (identical(_streamClient, client)) _streamClient = null;
      if (_client == null) client.close();
    }
  }

  static Stream<Map<String, dynamic>> decodeEvents(
    Stream<List<int>> bytes,
  ) async* {
    final data = <String>[];
    var size = 0;
    await for (final line
        in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.isEmpty) {
        if (data.isNotEmpty) {
          final payload = data.join('\n');
          if (payload != '[DONE]') {
            yield Map<String, dynamic>.from(jsonDecode(payload) as Map);
          }
          data.clear();
          size = 0;
        }
      } else if (line.startsWith('data:')) {
        final value = line.substring(5).replaceFirst(RegExp('^ '), '');
        size += value.length;
        if (size > 4 * 1024 * 1024) throw const FormatException('知识助手事件过大');
        data.add(value);
      }
    }
    if (data.isNotEmpty && data.join('\n') != '[DONE]') {
      yield Map<String, dynamic>.from(jsonDecode(data.join('\n')) as Map);
    }
  }

  void closeStream() {
    if (_client == null) _streamClient?.close();
    _streamClient = null;
  }
}
