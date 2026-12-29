part of 'mcp_tools.dart';

extension McpAutomationResults on McpTools {
  CallToolResult automationResult(Map<String, dynamic> response) {
    // Only traverse API envelopes, never user-supplied trigger or config data.
    void normalize(Object? value) {
      if (value is List) {
        for (final item in value) {
          normalize(item);
        }
      } else if (value is Map<String, dynamic>) {
        for (final key in value.keys) {
          final field = value[key];
          if (field is String && key.endsWith('_at')) {
            value[key] = _automationTimestamp(field);
          } else if (key == 'next_runs' && field is List) {
            for (var i = 0; i < field.length; i++) {
              final date = field[i];
              if (date is String) field[i] = _automationTimestamp(date);
            }
          } else if (const {'automation', 'automations', 'data', 'run', 'runs'}
              .contains(key)) {
            normalize(field);
          }
        }
      }
    }

    normalize(response);
    return _ok(response);
  }
}

extension _McpCloudProductTools on McpTools {
  List<McpToolSpec> get _cloudProductSpecs => [
        _actionTool(
          'data_sources',
          '数据源类型/列表/日志、连接测试、创建配置、同步控制与删除。凭据通过system_action返回的credential_ref传入。',
          {
            'base_id': const JsonString(),
            'source_id': const JsonString(),
            'operation': const JsonString(
              enumValues: [
                'types',
                'list',
                'logs',
                'resources',
                'sync',
                'pause',
                'resume',
              ],
            ),
            'type': const JsonString(),
            'name': const JsonString(),
            'config': const JsonObject(),
            'credential_ref': const JsonString(),
            'settings': const JsonObject(),
          },
          [
            'read_data_sources',
            'test_data_source',
            'create_data_source',
            'update_data_source',
            'data_source_resources',
            'control_data_source',
            'delete_data_source',
          ],
          _dataSources,
          required: const ['workspace_id', 'action', 'base_id'],
        ),
        _actionTool(
          'set_data_source_credentials',
          '由用户输入数据源凭据并更新。credential_ref内容是该数据源所需字段的JSON对象。',
          {
            'base_id': const JsonString(),
            'source_id': const JsonString(),
            'type': const JsonString(),
            'credential_ref': const JsonString(),
          },
          [],
          (args) => _dataSources(
            {...args, 'action': 'set_data_source_credentials'},
          ),
          required: const [
            'workspace_id',
            'base_id',
            'source_id',
            'type',
            'credential_ref',
          ],
        ),
        _actionTool(
          'ai_models',
          '查询内置/自定义模型，配置自定义模型，选择模型及知识库绑定。$_planCodeNote',
          {
            'base_id': const JsonString(),
            'model_id': const JsonString(),
            'source': const JsonString(
              enumValues: ['builtin', 'custom', 'knowledge'],
            ),
            'config': const JsonObject(),
            'credential_ref': const JsonString(),
          },
          [
            'list_ai_models',
            'save_ai_model',
            'delete_ai_model',
            'select_ai_model',
            'get_knowledge_model_settings',
            'bind_knowledge_models',
            'set_ai_prompt_database',
          ],
          _aiModels,
        ),
        _actionTool(
          'get_ai_usage',
          '默认读取当前账号的旧网关积分（美元余额折算），与 billing_records 的 kind=usage '
          '订阅次数和存储额度独立。传 model_id 查询工作区资源所有者的内置模型剩余调用次数。',
          {
            'model_id': const JsonString(description: '内置模型 ID', minLength: 1),
          },
          [],
          (args) async {
            final workspace = _requiredString(args, 'workspace_id');
            final check = await _validateWorkspace(workspace);
            if (check != null) return check;
            final builtin = args.containsKey('model_id');
            final path = Uri(
              path: '/api/ai/agent/usage',
              queryParameters: {
                'workspace_id': workspace,
                if (builtin) 'model': _requiredString(args, 'model_id'),
              },
            );
            final response = await _cloudRequest('GET', path.toString());
            if (response['unit'] != (builtin ? 'AI_CALLS' : 'USD')) {
              return _error('read_failed', '服务端未返回所请求的 AI 额度单位。');
            }
            response['quota_source'] =
                builtin ? 'workspace_owner_ai_calls' : 'legacy_gateway';
            response['quota_description'] = builtin
                ? '工作区资源所有者的内置模型剩余调用次数，不是旧网关积分。'
                : '当前账号的旧网关余额：remaining 以美元计，credits 按 credits_per_usd '
                    '折算取整。与 billing_records 的 kind=usage 订阅次数和存储额度独立。';
            return _ok(response);
          },
          required: const ['workspace_id'],
          readOnly: true,
        ),
        _actionTool(
          McpTools.createAutomationTool,
          '按用户明确要求为当前工作区创建定时任务。'
          '先向用户确认缺失的任务内容、时间和时区；不要猜测。'
          '任务必须能无人值守运行。创建成功后回报名称和下次运行时间，不要重复调用。',
          {
            'name': const JsonString(minLength: 1, maxLength: 100),
            'instruction': const JsonString(minLength: 1, maxLength: 20000),
            'trigger': const JsonObject(
              properties: {
                'type': JsonString(enumValues: ['cron', 'once']),
                'timezone': JsonString(description: 'IANA 时区，如 Asia/Shanghai'),
                'expr':
                    JsonString(description: 'cron 必填，如每周五 17:00 为 0 17 * * 5'),
                'at': JsonString(description: 'once 必填，带时区偏移的未来 RFC3339 时间'),
              },
              required: ['type', 'timezone'],
              additionalProperties: false,
            ),
          },
          [],
          _createScheduledAutomation,
          required: const ['workspace_id', 'name', 'instruction', 'trigger'],
        ),
        _actionTool(
          'agent_automations',
          '读取、创建、编辑、暂停/恢复/立即运行自动化，查看或取消运行。时间戳统一返回 UTC 毫秒，触发器时区不变。',
          {
            'automation_id': const JsonString(),
            'run_id': const JsonString(),
            'operation':
                const JsonString(enumValues: ['pause', 'resume', 'run']),
            'config': const JsonObject(),
            'trigger': const JsonObject(),
            'page': const JsonInteger(minimum: 1),
            'page_size': const JsonInteger(minimum: 1, maximum: 100),
          },
          [
            'list_agent_automations',
            'get_agent_automation',
            'validate_agent_trigger',
            'create_agent_automation',
            'update_agent_automation',
            'control_agent_automation',
            'delete_agent_automation',
            'list_agent_automation_runs',
            'cancel_agent_automation_run',
          ],
          _agentAutomations,
        ),
        _actionTool(
          'agent_conversations',
          '列出、创建、读取Agent会话或查询资源。update_agent_conversation 切换已打开会话的 web_search；fork_agent_conversation 从已打开私有会话的 message_id 创建分支。',
          {
            'conversation_id': const JsonString(),
            'title': const JsonString(),
            'visibility': const JsonString(enumValues: ['private', 'shared']),
            'kind': const JsonString(enumValues: ['agents', 'references']),
            'offset': const JsonInteger(minimum: 0),
            'model_id': const JsonString(),
            'mode': const JsonString(
              enumValues: ['quick-answer', 'smart-reasoning'],
            ),
            'thinking': const JsonString(),
            'agent_id': const JsonString(),
            'cloud_sync': const JsonBoolean(),
            'web_search': const JsonBoolean(),
            'message_id': const JsonString(),
          },
          [
            'list_agent_conversations',
            'create_agent_conversation',
            'get_agent_conversation',
            'list_agent_resources',
            'configure_agent_conversation',
            'update_agent_conversation',
            'fork_agent_conversation',
          ],
          _agentConversations,
        ),
      ];

  Future<CallToolResult> _dataSources(Map<String, dynamic> args) async {
    final action = _requiredString(args, 'action');
    _requiredString(args, 'base_id');
    final payload = Map<String, dynamic>.from(args)..remove('action');
    final operation = switch (action) {
      'read_data_sources' => args['operation'] ?? 'list',
      'test_data_source' => 'test',
      'create_data_source' => 'create',
      'update_data_source' => 'save',
      'data_source_resources' => 'resources',
      'control_data_source' => _requiredString(args, 'operation'),
      'delete_data_source' => 'delete',
      'set_data_source_credentials' => 'credentials',
      _ => throw const FormatException('未知数据源操作'),
    };
    if (!const [
      'types',
      'list',
      'logs',
      'resources',
      'test',
      'create',
      'save',
      'credentials',
      'sync',
      'pause',
      'resume',
      'delete',
    ].contains(operation)) {
      throw const FormatException('未知数据源子操作');
    }
    if (!const ['types', 'list', 'test', 'create'].contains(operation)) {
      _requiredString(args, 'source_id');
    }
    if (args['config'] != null) payload.addAll(_object(args, 'config'));
    if (args['credential_ref'] != null) {
      final credentials = jsonDecode(
        await _resolveGrant(args['credential_ref'] as String, 'secret'),
      );
      if (credentials is! Map) throw const FormatException('凭据须为字段名到值的JSON对象');
      payload['credentials'] = credentials;
    }
    payload.remove('config');
    payload.remove('credential_ref');
    payload['workspace_id'] = args['workspace_id'];
    payload['base_id'] = args['base_id'];
    payload['source_id'] = args['source_id'];
    payload['operation'] = operation;
    if (!const ['types', 'list', 'logs', 'resources'].contains(operation) &&
        !await _confirm('data_sources', args)) {
      return _error('permission_denied', '用户未批准数据源操作。');
    }
    return _knowledge('data_source', payload);
  }

  Future<CallToolResult> _aiModels(Map<String, dynamic> args) async {
    final workspace = _requiredString(args, 'workspace_id'),
        action = _requiredString(args, 'action');
    final check = await _validateWorkspace(workspace);
    if (check != null) return check;
    final service = AgentInternalService(account: cloudAccount);
    if (action == 'list_ai_models') {
      if (args['source'] == 'knowledge') return _knowledge('models', args);
      final builtin = await service.models();
      final custom = args['source'] == 'builtin'
          ? <Map<String, dynamic>>[]
          : await service.customModels(workspace, personal: true);
      custom.forEach(_labelPlan);
      return _ok({
        'builtin': builtin
            .map(
              (m) => {
                'id': m.modelName,
                'name': m.label,
                'supports_reasoning': m.supportsReasoning,
                'supports_vision': m.supportsVision,
              },
            )
            .toList(),
        'custom': custom,
      });
    }
    if (action == 'get_knowledge_model_settings') {
      return _knowledge('model_settings', args);
    }
    if (action == 'bind_knowledge_models') {
      if (!await _confirm('ai_models', args)) {
        return _error('permission_denied', '未批准模型绑定。');
      }
      return _knowledge('model_bind', {
        ..._object(args, 'config'),
        'workspace_id': workspace,
        'base_id': _requiredString(args, 'base_id'),
      });
    }
    if (action == 'set_ai_prompt_database') {
      final payload = CustomPromptDatabaseConfigurationPB()
        ..mergeFromProto3Json(_object(args, 'config'));
      await AIEventSetCustomPromptDatabaseConfiguration(payload)
          .send()
          .getOrThrow();
      return _ok({'completed': true});
    }
    if (action == 'select_ai_model') {
      final id = _requiredString(args, 'model_id');
      AiProviderConfig? model;
      if (id.startsWith('custom:')) {
        final catalog = await service.customModels(workspace, personal: true);
        final value = catalog.where((m) => m['id'] == id).firstOrNull;
        if (value != null) model = AgentInternalService.customConfig(value);
      } else {
        model = (await service.models())
            .where((m) => m.modelName == id)
            .firstOrNull;
      }
      if (model == null) return _error('not_found', '模型不存在或无权使用。');
      await service.select(model);
      return _ok({'selected': id});
    }
    if (!await _confirm('ai_models', args)) {
      return _error('permission_denied', '未批准修改模型。');
    }
    if (action == 'delete_ai_model') {
      if (args['source'] == 'knowledge') {
        return _knowledge('model_delete', {
          'workspace_id': workspace,
          'id': _requiredString(args, 'model_id'),
        });
      }
      await service.deleteCustomModel(
        workspace,
        _requiredString(args, 'model_id'),
      );
      return _ok({'deleted': true});
    }
    final config = _object(args, 'config');
    if (args['credential_ref'] != null) {
      final parameters =
          Map<String, dynamic>.from(config['parameters'] as Map? ?? {});
      parameters['api_key'] =
          await _resolveGrant(args['credential_ref'] as String, 'secret');
      config['parameters'] = parameters;
    }
    if (args['source'] == 'knowledge') {
      return _knowledge('model_save', {
        'workspace_id': workspace,
        if (args['model_id'] != null) 'id': args['model_id'],
        'model': config,
      });
    }
    return _ok({
      'model_id': await service.saveCustomModel(
        workspace,
        config,
        id: args['model_id'] as String?,
      ),
    });
  }

  Future<CallToolResult> _createScheduledAutomation(
    Map<String, dynamic> args, {
    Future<bool> Function(Map<String, dynamic>)? approve,
    Future<bool> Function()? isCurrent,
  }) async {
    final workspace = _requiredString(args, 'workspace_id');
    final check = await _validateWorkspace(workspace);
    if (check != null) return check;
    final name = _requiredString(args, 'name').trim();
    final instruction = _requiredString(args, 'instruction').trim();
    final trigger = _object(args, 'trigger');
    _requiredString(trigger, 'timezone');
    if (trigger['type'] == 'cron') {
      _requiredString(trigger, 'expr');
    } else {
      final at = _requiredString(trigger, 'at');
      final parsed = DateTime.tryParse(at);
      if (parsed == null || !parsed.isUtc || !parsed.isAfter(DateTime.now())) {
        throw const FormatException('请选择带时区偏移的未来运行时间');
      }
    }
    final account = await cloudAccount();
    final service = AgentAutomationService(account: () async => account);
    final nextRuns = await service.validateTrigger(workspace, trigger);
    if (nextRuns.isEmpty) throw StateError('没有可用的运行时间');
    final validated = {...args, 'next_run_at': nextRuns.first};
    final approved = approve != null
        ? _executionIsActive() && await approve(validated)
        : await _confirm(McpTools.createAutomationTool, validated);
    if (!approved || !_executionIsActive()) {
      return _error('permission_denied', '未批准创建自动化。');
    }
    final model = await AgentInternalService(account: () async => account)
        .preferred(workspaceId: workspace);
    if (isCurrent != null && !await isCurrent()) {
      return _error('permission_denied', '任务授权已失效。');
    }
    final current = await cloudAccount();
    final currentWorkspace = await _validateWorkspace(workspace);
    if (currentWorkspace != null) return currentWorkspace;
    if (!_executionIsActive() ||
        current.userId != account.userId ||
        current.baseUrl != account.baseUrl) {
      return _error('permission_denied', '账号或任务授权已失效。');
    }
    final created = await service.create(workspace, {
      'name': name,
      'instruction': instruction,
      'trigger': trigger,
      'session_mode': 'per_run',
      'misfire_policy': 'skip',
      'overlap_policy': 'skip',
      'notify_on_success': true,
      'enabled': true,
      'model': AgentAutomationService.modelBody(model),
    });
    return _ok({
      'automation_id': created.id,
      'name': created.name,
      'enabled': created.enabled,
      'next_run_at': _automationTimestamp(created.nextRunAt),
      'timezone': created.timezone,
    });
  }

  String? _automationTimestamp(String? value) {
    if (value == null) return null;
    final date = DateTime.tryParse(value);
    if (date == null || !date.isUtc) return value;
    return DateTime.fromMillisecondsSinceEpoch(
      date.millisecondsSinceEpoch,
      isUtc: true,
    ).toIso8601String();
  }

  Future<CallToolResult> _agentAutomations(Map<String, dynamic> args) async {
    final workspace = _requiredString(args, 'workspace_id'),
        action = _requiredString(args, 'action');
    final check = await _validateWorkspace(workspace);
    if (check != null) return check;
    final base = '/api/ai/agent/automations/${Uri.encodeComponent(workspace)}';
    if (action == 'list_agent_automations') {
      return automationResult(await _cloudRequest('GET', base));
    }
    if (action == 'validate_agent_trigger') {
      return automationResult(
        await _cloudRequest(
          'POST',
          '$base/validate-trigger',
          body: {'trigger': _object(args, 'trigger')},
        ),
      );
    }
    if (action == 'cancel_agent_automation_run') {
      return automationResult(
        await _cloudRequest(
          'POST',
          '$base/runs/${Uri.encodeComponent(_requiredString(args, 'run_id'))}/cancel',
        ),
      );
    }
    if (action == 'create_agent_automation') {
      if (!await _confirm('agent_automations', args)) {
        return _error('permission_denied', '未批准创建自动化。');
      }
      final created =
          await _cloudRequest('POST', base, body: _object(args, 'config'));
      AgentAutomationService.notifyCreated(workspace);
      return automationResult(created);
    }
    final automationId = _requiredString(args, 'automation_id');
    final id = Uri.encodeComponent(automationId);
    if (action == 'get_agent_automation') {
      return automationResult(await _cloudRequest('GET', '$base/$id'));
    }
    if (action == 'list_agent_automation_runs') {
      return automationResult(
        await _cloudRequest(
          'GET',
          '$base/$id/runs?page=${args['page'] ?? 1}&page_size=${args['page_size'] ?? 20}',
        ),
      );
    }
    final account = await cloudAccount();
    if (!await _confirm('agent_automations', args)) {
      return _error('permission_denied', '自动化操作未获批准，请在客户端确认本次操作。');
    }
    final current = await _validateWorkspace(workspace);
    if (current != null) return current;
    if (action == 'update_agent_automation') {
      return automationResult(
        await _cloudRequest(
          'PUT',
          '$base/$id',
          body: _object(args, 'config'),
          expectedAccount: account,
        ),
      );
    }
    if (action == 'delete_agent_automation') {
      await _cloudRequest('DELETE', '$base/$id', expectedAccount: account);
      return _ok({'automation_id': automationId, 'deleted': true});
    }
    final operation = _requiredString(args, 'operation');
    if (!const ['pause', 'resume', 'run'].contains(operation)) {
      throw const FormatException('未知自动化控制操作');
    }
    return automationResult(
      await _cloudRequest('POST', '$base/$id/$operation', expectedAccount: account),
    );
  }

  Future<CallToolResult> _agentConversations(Map<String, dynamic> args) async {
    final workspace = _requiredString(args, 'workspace_id');
    final check = await _validateWorkspace(workspace);
    if (check != null) return check;
    final service = AgentService(account: cloudAccount);
    final identity = await service.identity(workspace);
    final account = await service.accountFor(workspace, identity);
    final profile = await _currentProfile();
    if (profile == null || account.userId != profile.id.toString()) {
      return _error('permission_denied', '登录账号不匹配。');
    }
    if (const {
      'create_agent_conversation',
      'configure_agent_conversation',
      'update_agent_conversation',
      'fork_agent_conversation',
    }.contains(args['action'])) {
      if (!await _confirm('agent_conversations', args)) {
        return _error('permission_denied', '会话操作未获批准，请在客户端确认本次操作。');
      }
      if (await _validateWorkspace(workspace) != null ||
          await service.identity(workspace) != identity) {
        return _error('context_changed', '账号或工作区已切换，请先调用 get_context 核对当前工作区。');
      }
    }
    if (args['action'] == 'fork_agent_conversation') {
      final controller = await _liveAgent(args);
      final message = _requiredString(args, 'message_id');
      if (!controller.messages.any((m) => m['id'] == message && m['role'] == 'assistant')) {
        return _error('not_found', '未找到指定的回答。');
      }
      final branch = await controller.forkReply(message, const Uuid().v4());
      return _ok({'conversation_id': branch.id, 'degraded': branch.degraded});
    }
    if (args['action'] == 'update_agent_conversation') {
      final enabled = args['web_search'];
      if (enabled is! bool) throw const FormatException('需要 web_search');
      final controller = await _liveAgent(args);
      if (controller.running || controller.connecting) {
        return _error('busy', '请等待当前回答结束后调整联网设置。');
      }
      controller.webSearch = enabled;
      controller.changed();
      return _ok({'web_search': controller.webSearch});
    }
    if (args['action'] == 'configure_agent_conversation') {
      final controller = await _liveAgent(args);
      if (args['mode'] != null) {
        controller.configureMode(args['mode'] == 'smart-reasoning');
      }
      if (args['cloud_sync'] is bool) {
        await controller.configureCloudSync(args['cloud_sync'] as bool);
      }
      if (args['agent_id'] != null) {
        final agents = await controller.loadAgents();
        final agent =
            agents.where((agent) => agent.id == args['agent_id']).firstOrNull;
        if (agent == null) return _error('not_found', '智能体不存在或不可访问。');
        controller.configureAgent(agent);
      }
      if (args['model_id'] != null) {
        final internal = controller.internalService,
            id = args['model_id'] as String;
        AiProviderConfig? model;
        if (id.startsWith('custom:')) {
          final custom = (await internal.customModels(workspace,
                  personal: !controller.collaborative))
              .where((m) => m['id'] == id)
              .firstOrNull;
          if (custom != null) model = AgentInternalService.customConfig(custom);
        } else {
          model = (await internal.models())
              .where((m) => m.modelName == id)
              .firstOrNull;
        }
        if (model == null) return _error('not_found', '模型不存在。');
        await controller.configureModel(
          model,
          args['thinking'] as String? ?? 'default',
        );
      }
      return _ok({
        'configured': true,
        'mode': controller.mode,
        'cloud_sync': controller.cloudSync,
      });
    }
    switch (args['action']) {
      case 'list_agent_conversations':
        final page = await service.readHistory(
          workspace, identity, offset: args['offset'] as int? ?? 0,
        );
        return _ok({'conversations': (page['conversations'] as List).take(100).toList()});
      case 'create_agent_conversation':
        return _ok(
          await service.request('POST', workspace, '', '', {
            'id': const Uuid().v4(),
            'title': args['title'] ?? '新对话',
            'visibility': args['visibility'] ?? 'private',
          }),
        );
      case 'get_agent_conversation':
        final history = await service.readHistory(
          workspace, identity, document: _requiredString(args, 'conversation_id'),
        );
        final messages = history['messages'] as List;
        final live = AgentController.forWorkspaceConversation(
          workspace, _requiredString(args, 'conversation_id'),
        );
        return _ok({
          if (live != null && live.independent && !live.collaborative)
            'assistant_message_ids': [
              for (final m in live.messages.where((m) => m['role'] == 'assistant')
                  .skip(args['offset'] as int? ?? 0).take(50))
                if (m['id'] is String) m['id'],
            ],
          'scope_changed': history['scope_changed'],
          if (live != null) 'busy': live.running || live.connecting,
          'messages': [
            for (final m in messages.skip(args['offset'] as int? ?? 0).take(50))
              {'role': m['role'], 'content': String.fromCharCodes((m['content'] as String).runes.take(4000))},
          ],
        });
      case 'list_agent_resources':
        final offset = args['offset'] as int? ?? 0;
        if (args['kind'] == 'agents') {
          final agents = await service.agents(workspace, expectedIdentity: identity);
          return _ok({'items': agents.skip(offset).take(100).map(_agentSummary).toList()});
        }
        final references = await service.references(workspace);
        await service.accountFor(workspace, identity);
        return _ok({
          'items': [
            for (final r in references.skip(offset).take(100))
              {'id': r.id, 'kind': r.kind, 'name': r.name, 'available': r.available},
          ],
        });
      default:
        throw const FormatException('未知会话操作');
    }
  }
}
