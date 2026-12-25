part of 'mcp_tools.dart';

extension _McpWorkspaceAgentTools on McpTools {
  List<McpToolSpec> get _workspaceAgentSpecs => [
        _actionTool(
          'workspace_agents',
          '查询工作区智能体目录、详情、收藏或最近使用。仅返回公开配置摘要。',
          {
            'agent_id': const JsonString(),
            'group':
                const JsonString(enumValues: ['private', 'shared', 'builtin']),
            'folder_id': const JsonString(),
            'query': const JsonString(),
            'filter': const JsonString(
                enumValues: ['all', 'mine', 'favorites', 'recent']),
            'offset': const JsonInteger(minimum: 0),
            'limit': const JsonInteger(minimum: 1, maximum: 100),
          },
          ['list_workspace_agents', 'get_workspace_agent'],
          (args) => _workspaceAgents(args, write: false),
          readOnly: true,
        ),
        _actionTool(
          'manage_workspace_agents',
          '收藏、创建、同范围复制、编辑、移动智能体或开始会话。移动时空 folder_id 表示根目录。复制保留原配置，不允许传入高级设置。',
          {
            'agent_id': const JsonString(),
            'favorite': const JsonBoolean(),
            'visibility': const JsonString(enumValues: ['private', 'shared']),
            'folder_id': const JsonString(),
            'name': const JsonString(),
            'description': const JsonString(),
            'instructions': const JsonString(),
            'mode': const JsonString(
                enumValues: ['quick-answer', 'smart-reasoning']),
            'multi_turn': const JsonBoolean(),
            'web_search': const JsonBoolean(),
            'memory_enabled': const JsonBoolean(),
            'knowledge_scope': const JsonString(
              enumValues: ['all', 'selected', 'none'],
              description: '新建或编辑时，selected 需同时提供知识库 ID 列表；协作智能体仅能绑定协作知识库。',
            ),
            'knowledge_base_ids': const JsonArray(
              items: JsonString(minLength: 1),
              minItems: 1,
              maxItems: 50,
            ),
            'retrieve_kb_only_when_mentioned': const JsonBoolean(),
          },
          [
            'set_workspace_agent_favorite',
            'create_workspace_agent',
            'copy_workspace_agent',
            'edit_workspace_agent',
            'move_workspace_agent',
            'start_agent_conversation',
          ],
          (args) => _workspaceAgents(args, write: true),
        ),
      ];

  Map<String, dynamic> _agentSummary(AgentDefinition agent) => {
        'id': agent.id,
        'name': agent.name,
        'group': agent.group,
        'folder_id': agent.agentWorkspaceId,
        'description': String.fromCharCodes(agent.description.runes.take(1000)),
        'mode': agent.mode,
        'agent_type': agent.agentType,
        'can_edit': agent.canEdit,
        'is_creator': agent.isCreator,
        'multi_turn': agent.multiTurn,
        'web_search': agent.webSearch,
        'memory_enabled': agent.memoryEnabled,
        'knowledge_scope': agent.knowledgeScope,
        'model_configured': agent.modelConfigured,
        'history_turns': agent.historyTurns,
        'supported_file_types': agent.supportedFileTypes.take(50).toList(),
      };

  Future<CallToolResult> _workspaceAgents(
    Map<String, dynamic> args, {
    required bool write,
  }) async {
    final workspace = _requiredString(args, 'workspace_id');
    final check = await _validateWorkspace(workspace);
    if (check != null) return check;
    final profile = await _currentProfile();
    if (profile == null) return _error('not_logged_in', '请先登录。');
    final action = _requiredString(args, 'action');
    final catalog = WorkspaceAgentCatalog(
      (workspace: workspace, user: profile.id.toString()),
      AgentService(account: cloudAccount),
    );
    final identity = await catalog.service.identity(workspace);
    Future<void> checkContext() async {
      final error = await _validateWorkspace(workspace);
      if (error != null) throw _McpRejection(error);
      if (await catalog.service.identity(workspace) != identity) {
        throw _McpRejection(_error('context_changed', '账号已切换，请先调用 get_context 核对当前账号。'));
      }
      if (!_executionIsActive()) {
        throw _McpRejection(_error('permission_denied', '智能体工具授权已失效，请检查权限并重新连接。'));
      }
    }
    try {
      final directory = await catalog.directory;
      final folderId = args['folder_id'] as String?;
      final folder =
          directory.workspaces.where((f) => f.id == folderId).firstOrNull;
      if (folderId != null && folderId.isNotEmpty && folder == null) {
        return _error('not_found', '智能体目录不存在。');
      }
      final shared = (args['visibility'] ?? folder?.group) == 'shared';
      if (shared) {
        // The catalog selects the built-in configuration by directory group.
        catalog.openDirectory(
          agentWorkspace: folder ??
              (
                id: workspace,
                name: WorkspaceAgentCatalog.groups['shared']!,
                group: 'shared',
              ),
        );
      }
      final agents = {
        for (final agent in await catalog.pageItems)
          if (agent.isSystemBuiltin ||
              (agent.sourceTenantId == null &&
                  agent.id.startsWith('workspace-')))
            agent.id: agent,
      };
      await checkContext();
      final favorites = catalog.favoriteIds.toSet();
      Map<String, dynamic> summary(AgentDefinition agent) => {
            ..._agentSummary(agent),
            'favorite': favorites.contains(agent.id),
          };
      if (!write && action == 'list_workspace_agents') {
        final ids = switch (args['filter']) {
          'favorites' => favorites,
          'mine' => agents.values
              .where((a) => !a.isBuiltin && a.isCreator)
              .map((a) => a.id),
          'recent' => catalog.recentIds,
          'all' || null => agents.keys,
          _ => throw const FormatException('未知筛选条件'),
        };
        final query = (args['query'] as String? ?? '').trim().toLowerCase();
        final offset = args['offset'] as int? ?? 0;
        final limit = (args['limit'] as int? ?? 50).clamp(1, 100);
        final matches = ids.map((id) => agents[id]).nonNulls.where((a) =>
            (args['group'] == null || args['group'] == a.group) &&
            (folder == null || folder.id == a.agentWorkspaceId) &&
            (query.isEmpty ||
                a.name.toLowerCase().contains(query) ||
                a.description.toLowerCase().contains(query)));
        return _ok({
          'items': matches.skip(offset).take(limit).map(summary).toList(),
          'folders': [
            for (final f in directory.workspaces.skip(offset).take(limit))
              {'id': f.id, 'name': f.name, 'group': f.group},
          ],
        });
      }
      final create = action == 'create_workspace_agent';
      final agent = create ? null : agents[_requiredString(args, 'agent_id')];
      if (!create && agent == null) return _error('not_found', '智能体不可访问。');
      if (!write) {
        if (action != 'get_workspace_agent')
          throw const FormatException('未知查询');
        return _ok(summary(agent!));
      }
      final visibility = agent != null && !agent.isBuiltin
          ? agent.group
          : args['visibility'] as String? ?? folder?.group ?? 'private';
      if ((folder != null && folder.group != visibility) ||
          (args['visibility'] != null && args['visibility'] != visibility)) {
        throw const FormatException('不能跨范围操作智能体');
      }
      final scope = args['knowledge_scope'];
      final bases = args['knowledge_base_ids'] as List?;
      if ((scope == 'selected') != (bases != null) ||
          (bases != null && bases.toSet().length != bases.length) ||
          ((scope != null ||
                  args.containsKey('retrieve_kb_only_when_mentioned')) &&
              !create &&
              action != 'edit_workspace_agent')) {
        throw const FormatException('仅创建或编辑时可配置知识范围，selected 需提供不重复的知识库 ID');
      }
      if (action == 'edit_workspace_agent' &&
          !const {
            'name',
            'description',
            'instructions',
            'mode',
            'multi_turn',
            'web_search',
            'memory_enabled',
            'knowledge_scope',
            'retrieve_kb_only_when_mentioned',
          }.any(args.containsKey)) {
        throw const FormatException('请指定要修改的智能体设置');
      }
      if (!await _confirm('manage_workspace_agents', args)) {
        return _error('permission_denied', '智能体操作未获批准，请在客户端确认本次操作。');
      }
      await checkContext();
      if (action == 'set_workspace_agent_favorite') {
        final favorite = args['favorite'];
        if (favorite is! bool) throw const FormatException('需要 favorite');
        if (favorites.contains(agent!.id) != favorite) {
          await catalog.toggleFavorite(agent.id);
        }
        if (catalog.favoriteIds.contains(agent.id) != favorite) {
          return _error('internal', '收藏状态未保存。');
        }
        return _ok({'agent_id': agent.id, 'favorite': favorite});
      }
      if (action == 'start_agent_conversation') {
        final id = await catalog.startConversation(agent!, _executionIsActive);
        if (id == null) return _error('busy', '会话正在创建。');
        return _ok({'conversation_id': id, 'agent_id': agent.id});
      }
      if (agent != null && !agent.isBuiltin && !agent.canEdit) {
        return _error('permission_denied', '无权管理此智能体。');
      }
      if (action == 'move_workspace_agent') {
        if (agent!.isBuiltin || folderId == null) {
          throw const FormatException('移动自定义智能体需要 folder_id');
        }
        await catalog.moveAgent(agent, folder?.id, _executionIsActive);
        return _ok({'agent_id': agent.id, 'folder_id': folder?.id});
      }
      final copy = action == 'copy_workspace_agent';
      if (!create && !copy && action != 'edit_workspace_agent') {
        throw const FormatException('未知智能体操作');
      }
      final builtin = agent?.isBuiltin == true;
      if (copy && builtin) throw const FormatException('不能复制内置智能体');
      final source = agent == null
          ? null
          : builtin
              ? '/builtins/${agent.id}'
              : '/${agent.id.substring('workspace-'.length)}';
      final original = source == null
          ? <String, dynamic>{}
          : await catalog.request(
              path: builtin ? '$source?visibility=$visibility' : source,
              isActive: _executionIsActive,
            );
      if (agent != null &&
          !builtin &&
          (original['can_edit'] != true || original['group'] != visibility)) {
        return _error('permission_denied', '智能体权限或范围已变更。');
      }
      final path = create || copy ? '/${const Uuid().v4()}' : source!;
      final mode = args['mode'] ?? original['mode'] ?? 'smart-reasoning';
      final body = {
        'visibility': visibility,
        'name': create || args.containsKey('name')
            ? _requiredString(args, 'name').trim()
            : copy
                ? '${agent!.name} 副本'
                : original['name'],
        'description': args['description'] ?? original['description'] ?? '',
        'instructions': args['instructions'] ?? original['instructions'] ?? '',
        'mode': mode,
        'multi_turn': mode == 'smart-reasoning' ||
            (args['multi_turn'] ?? original['multi_turn'] ?? true) == true,
        'web_search': args['web_search'] ?? original['web_search'] ?? false,
        if (create || copy) 'folder_id': folder?.id,
        if (scope != null) 'knowledge_scope': scope,
        if (bases != null) 'knowledge_base_ids': bases,
        if (args.containsKey('retrieve_kb_only_when_mentioned'))
          'retrieve_kb_only_when_mentioned':
              args['retrieve_kb_only_when_mentioned'],
        if (copy)
          for (final key in const [
            'agent_type',
            'knowledge_scope',
            'supported_file_types',
            'retrieve_kb_only_when_mentioned',
            'advanced_settings',
          ])
            if (original[key] != null) key: original[key],
        if (copy && original['knowledge_scope'] == 'selected')
          'knowledge_base_ids': original['knowledge_base_ids'],
        if (args['memory_enabled'] != null || copy)
          'memory_enabled':
              args['memory_enabled'] ?? original['memory_enabled'] ?? false,
      };
      await checkContext();
      await catalog.request(
          method: 'PUT', path: path, body: body, isActive: _executionIsActive);
      return _ok({
        'agent_id': builtin ? agent!.id : 'workspace-${path.substring(1)}',
        'visibility': visibility,
      });
    } finally {
      catalog.dispose();
    }
  }
}
