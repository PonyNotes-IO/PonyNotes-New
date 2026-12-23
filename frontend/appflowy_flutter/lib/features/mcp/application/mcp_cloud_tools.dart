part of 'mcp_tools.dart';

extension _McpCloudTools on McpTools {
  List<McpToolSpec> get _cloudSpecs => [
        _actionTool(
          'knowledge_bases',
          '列出、创建、收藏、修改可见性、重命名和删除知识库。创建 FAQ 传 type=faq，可指定 faq_config。',
          {
            'base_id': const JsonString(),
            'request_id':
                const JsonString(description: '创建知识库的幂等请求UUID，重试使用同一值'),
            'name': const JsonString(),
            'description': const JsonString(maxLength: 200),
            'type': const JsonString(enumValues: ['document', 'faq']),
            'faq_config': const JsonObject(
              properties: {
                'index_mode': JsonString(
                  enumValues: ['question_only', 'question_answer'],
                ),
                'question_index_mode': JsonString(
                  enumValues: ['separate', 'combined'],
                ),
              },
              required: ['index_mode', 'question_index_mode'],
              additionalProperties: false,
            ),
            'indexing_strategy': const JsonObject(
              properties: {
                'vector_enabled': JsonBoolean(),
                'keyword_enabled': JsonBoolean(),
                'wiki_enabled': JsonBoolean(),
              },
              required: ['vector_enabled', 'keyword_enabled', 'wiki_enabled'],
              additionalProperties: false,
            ),
            'visibility': const JsonString(enumValues: ['private', 'shared']),
            'favorite': const JsonBoolean(),
            'operation': const JsonString(enumValues: ['rename', 'delete']),
          },
          [
            'list_knowledge_bases',
            'create_knowledge_base',
            'set_knowledge_base_visibility',
            'set_knowledge_base_favorite',
            'manage_knowledge_resource',
            'rename_knowledge_base',
            'delete_knowledge_base',
          ],
          _knowledgeBases,
          requiredByAction: const {
            'create_knowledge_base': ['name', 'visibility', 'request_id'],
            'set_knowledge_base_visibility': ['base_id', 'visibility'],
          },
        ),
        _actionTool(
          'knowledge_documents',
          '读取知识文档、来源、Wiki、网页导入选项或导入网页。',
          {
            'base_id': const JsonString(),
            'document_id': const JsonString(),
            'wiki_page_id': const JsonString(),
            'page': const JsonInteger(minimum: 1),
            'page_size': const JsonInteger(minimum: 1, maximum: 100),
            'url': const JsonString(),
            'options': const JsonObject(),
          },
          [
            'list_knowledge_documents',
            'get_knowledge_document',
            'list_knowledge_sources',
            'read_knowledge_wiki',
            'get_web_import_options',
            'import_knowledge_url',
          ],
          _knowledgeDocuments,
        ),
        _actionTool(
          'search_knowledge',
          '按工作区和知识库执行语义检索。先用 knowledge_read 的 bases 获取 base_id。',
          {
            'base_id': const JsonString(),
            'query': const JsonString(minLength: 1, maxLength: 2000),
            'limit': const JsonInteger(minimum: 1, maximum: 100),
          },
          [],
          (args) => _knowledge('search', args),
          required: const ['workspace_id', 'base_id', 'query'],
          readOnly: true,
        ),
      ];

  Future<Map<String, dynamic>> _cloudRequest(
    String method,
    String path, {
    Map<String, dynamic>? body,
    AgentCloudAccount? expectedAccount,
  }) async {
    if (!path.startsWith('/api/') || path.contains('://')) {
      throw const FormatException('无效的业务路径');
    }
    final account = await cloudAccount();
    if (expectedAccount != null &&
        (account.userId != expectedAccount.userId ||
            account.baseUrl != expectedAccount.baseUrl)) {
      throw _McpRejection(_error('context_changed', '账号或后端已切换，请先调用 get_context 核对当前账号。'));
    }
    final request = http.Request(method, Uri.parse('${account.baseUrl}$path'))
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer ${account.accessToken}';
    if (path == '/api/import/create') {
      request.headers['X-Host'] = account.baseUrl;
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final client = http.Client();
    try {
      final response =
          await http.Response.fromStream(await client.send(request))
              .timeout(const Duration(seconds: 55));
      final current = await cloudAccount();
      if (current.userId != account.userId ||
          current.baseUrl != account.baseUrl) {
        throw _McpRejection(_error('context_changed', '账号或后端已切换，请先调用 get_context 核对当前账号。'));
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final code = switch (response.statusCode) {
          400 || 422 => 'invalid_params',
          401 || 403 => 'permission_denied',
          404 => 'not_found',
          409 => 'conflict',
          429 => 'rate_limited',
          _ => 'service_unavailable',
        };
        throw _McpRejection(_error(code, '业务请求失败（HTTP ${response.statusCode}）'));
      }
      if (response.bodyBytes.isEmpty) return {};
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map) throw const FormatException('业务服务返回无效数据');
      if (data['success'] == false ||
          (data['code'] != null && data['code'] != 0)) {
        throw _McpRejection(_error('request_rejected', '业务服务拒绝操作。'));
      }
      return Map<String, dynamic>.from(data);
    } finally {
      client.close();
    }
  }

  Future<CallToolResult> _knowledge(
    String action,
    Map<String, dynamic> args, {
    AgentCloudAccount? expectedAccount,
  }) async {
    final workspace = _requiredString(args, 'workspace_id');
    final check = await _validateWorkspace(workspace);
    if (check != null) return check;
    final faq = action == 'faq_read' || action == 'faq_write';
    if (faq) {
      final baseId = _requiredString(args, 'base_id');
      expectedAccount ??= await cloudAccount();
      final response = await _cloudRequest(
        'POST',
        '/api/knowledge/bases',
        body: {'workspace_id': workspace},
        expectedAccount: expectedAccount,
      );
      final bases = response['data']?['bases'] as List;
      final base = bases
          .cast<Map<String, dynamic>>()
          .map(KnowledgeBase.fromJson)
          .where((item) => item.workspaceId == workspace && item.id == baseId)
          .firstOrNull;
      if (base == null || action == 'faq_write' && !base.canWrite) {
        return _error('permission_denied', '目标知识库不可用或无权操作。');
      }
      if (!base.isFaq) {
        return _error('invalid_params', '该知识库不是 FAQ 类型，请选择 FAQ 知识库。');
      }
      if (!base.ready) {
        return _error('precondition_failed', '该 FAQ 知识库尚未就绪。');
      }
      final current = await _validateWorkspace(workspace);
      if (current != null) return current;
    }
    final payload = Map<String, dynamic>.from(args)..remove('action');
    final response = await _cloudRequest(
      'POST',
      '/api/knowledge/$action',
      body: payload,
      expectedAccount: expectedAccount,
    );
    final after = await _validateWorkspace(workspace);
    if (after != null) return after;
    if (faq) return _faqResult(response, args['operation'] as String);
    if (action == 'search' && args['limit'] is int) {
      final data = response['data'];
      if (data is Map && data['sources'] is List) {
        data['sources'] =
            (data['sources'] as List).take(args['limit'] as int).toList();
      }
    }
    return _ok(response);
  }

  Future<CallToolResult> _knowledgeBases(Map<String, dynamic> args) async {
    final action = _requiredString(args, 'action');
    final payload = Map<String, dynamic>.from(args);
    switch (action) {
      case 'manage_knowledge_resource':
        _requiredString(args, 'base_id');
        final operation = _requiredString(args, 'operation');
        if (operation == 'rename') _requiredString(args, 'name');
        if (operation != 'rename' && operation != 'delete') {
          throw const FormatException('需要 rename 或 delete');
        }
        return _approvedKnowledge('knowledge_bases', operation, args);
      case 'rename_knowledge_base':
      case 'delete_knowledge_base':
        _requiredString(args, 'base_id');
        final rename = action == 'rename_knowledge_base';
        if (rename) _requiredString(args, 'name');
        return _approvedKnowledge(
          'knowledge_bases',
          rename ? 'rename' : 'delete',
          args,
        );
      case 'list_knowledge_bases':
        return _knowledge('bases', payload);
      case 'create_knowledge_base':
        _requiredString(args, 'name');
        _requiredString(args, 'visibility');
        _requiredString(args, 'request_id');
        if (args['type'] == 'faq') {
          if (args.containsKey('indexing_strategy')) {
            throw const FormatException('FAQ 请使用 faq_config 设置索引');
          }
          payload['faq_config'] ??= const {
            'index_mode': 'question_only',
            'question_index_mode': 'separate',
          };
        } else if (args.containsKey('faq_config')) {
          throw const FormatException('faq_config 仅用于 FAQ 知识库');
        } else if (args.containsKey('indexing_strategy')) {
          final strategy = _object(args, 'indexing_strategy');
          if (strategy['vector_enabled'] != strategy['keyword_enabled'] ||
              strategy['vector_enabled'] != true &&
                  strategy['wiki_enabled'] != true) {
            throw const FormatException('向量与关键词索引需同时启停，且至少启用一种索引或 Wiki');
          }
        }
        final configured = payload.containsKey('type') ||
            payload.containsKey('description') ||
            payload.containsKey('indexing_strategy');
        return _approvedKnowledge(
          'knowledge_bases',
          configured ? 'create_configured' : 'create',
          payload,
        );
      case 'set_knowledge_base_favorite':
        _requiredString(args, 'base_id');
        if (args['favorite'] is! bool) {
          throw const FormatException('需要favorite');
        }
        payload['is_favorite'] = payload.remove('favorite');
        return _approvedKnowledge('knowledge_bases', 'favorite', payload);
      case 'set_knowledge_base_visibility':
        _requiredString(args, 'base_id');
        _requiredString(args, 'visibility');
        return _approvedKnowledge('knowledge_bases', 'visibility', payload);
      default:
        throw const FormatException('未知知识库操作');
    }
  }

  Future<CallToolResult> _knowledgeDocuments(Map<String, dynamic> args) async {
    _requiredString(args, 'base_id');
    final payload = Map<String, dynamic>.from(args);
    final action = switch (args['action']) {
      'list_knowledge_documents' => 'documents',
      'get_knowledge_document' => 'document',
      'list_knowledge_sources' => 'sources',
      'read_knowledge_wiki' =>
        args['wiki_page_id'] == null ? 'wiki' : 'wiki_page',
      'get_web_import_options' => 'web_import_options',
      'import_knowledge_url' => 'import_url',
      _ => throw const FormatException('未知知识文档操作'),
    };
    if (args['wiki_page_id'] != null) {
      payload['slug'] = payload.remove('wiki_page_id');
    }
    if (action == 'import_url') {
      _requiredString(args, 'url');
      if (args['options'] != null) payload.addAll(_object(args, 'options'));
      payload['workspace_id'] = args['workspace_id'];
      payload['base_id'] = args['base_id'];
      payload['action'] = args['action'];
      payload['url'] = args['url'];
    }
    payload.remove('options');
    return action == 'import_url'
        ? _approvedKnowledge('knowledge_documents', action, payload)
        : _knowledge(action, payload);
  }

  Future<CallToolResult> _joinWorkspaceByCode(
    Map<String, dynamic> args,
  ) async =>
      _ok(
        await _cloudRequest(
          'POST',
          '/api/workspace/join-by-invite-code',
          body: {'code': _requiredString(args, 'invite_code')},
        ),
      );
}
