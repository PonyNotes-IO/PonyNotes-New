part of 'mcp_tools.dart';

extension _McpAgentTools on McpTools {
  List<McpToolSpec> get _agentSpecs => [
        _actionTool(
          'agent_runs',
          '控制当前窗口已打开的Agent会话：发送消息、引导、停止、查询附件或运行事件。',
          {
            'conversation_id': const JsonString(),
            'text': const JsonString(),
            'request_id': const JsonString(),
            'references': const JsonArray(items: JsonObject()),
            'source_handles': const JsonArray(items: JsonString(), maxItems: 4),
            'operation': const JsonString(enumValues: ['status', 'retry']),
          },
          [
            'send_agent_message',
            'agent_attachments',
            'stop_agent_run',
            'steer_agent_run',
            'read_agent_run',
          ],
          _agentRuns,
          required: const ['workspace_id', 'action', 'conversation_id'],
        ),
        _actionTool(
          'respond_agent_prompt',
          '提交 Agent 提问的回答。',
          {
            'conversation_id': const JsonString(),
            'prompt_id': const JsonString(),
            'response': const JsonObject(),
          },
          [],
          _respondAgentPrompt,
          required: const [
            'workspace_id',
            'conversation_id',
            'prompt_id',
            'response',
          ],
        ),
        _actionTool(
          'resolve_agent_approval',
          '按 request_id 允许或拒绝指定会话中待审批的工具请求。',
          {
            'conversation_id': const JsonString(),
            'request_id': const JsonString(),
            'decision': const JsonString(enumValues: ['allow', 'deny']),
          },
          [],
          _resolveAgentApproval,
          required: const [
            'workspace_id',
            'conversation_id',
            'request_id',
            'decision',
          ],
        ),
        _actionTool(
          'set_agent_permissions',
          '调整指定 Agent 会话的工具权限和审批模式。',
          {
            'conversation_id': const JsonString(),
            'disabled_tools': const JsonArray(items: JsonString()),
            'approval_mode':
                const JsonString(enumValues: ['ask', 'auto', 'full']),
          },
          [],
          _setAgentPermissions,
          required: const ['workspace_id', 'conversation_id'],
        ),
        _actionTool(
          'agent_artifacts',
          '列出会话产物，下载到授权目录，按 record 的 message_id 和 index 同步本地产物，或用 retry_shared_sync 重试协作消息的产物同步。',
          {
            'conversation_id': const JsonString(),
            'message_id': const JsonString(),
            'artifact_index': const JsonInteger(minimum: 0),
            'destination_handle': const JsonString(),
            'name': const JsonString(),
            'record': const JsonObject(),
            'operation': const JsonString(enumValues: ['retry_shared_sync']),
            'offset': const JsonInteger(minimum: 0),
            'limit': const JsonInteger(minimum: 1, maximum: 100),
          },
          [
            'list_agent_artifacts',
            'save_agent_artifact',
            'download_agent_artifact',
            'manage_agent_resource',
          ],
          (args) => _artifactAction('agent_artifacts', args),
          required: const ['workspace_id', 'action', 'conversation_id'],
        ),
      ];

  Future<AgentController> _liveAgent(Map<String, dynamic> args) async {
    final workspace = _requiredString(args, 'workspace_id');
    final error = await _validateWorkspace(workspace);
    if (error != null) throw _McpRejection(error);
    final controller = AgentController.forWorkspaceConversation(
      workspace,
      _requiredString(args, 'conversation_id'),
    );
    if (controller == null) {
      throw _McpRejection(_error('precondition_failed', '请先在客户端打开指定的 Agent 会话，再控制运行。'));
    }
    return controller;
  }

  Future<CallToolResult> _agentRuns(Map<String, dynamic> args) async {
    final controller = await _liveAgent(args);
    switch (args['action']) {
      case 'read_agent_run':
        return _ok({
          'running': controller.running,
          'progress': controller.progressText,
          'active_message_id': controller.activeMessageId,
          'activities': controller.activities.values
              .map(
                (a) => {
                  'id': a.id,
                  'name': a.name,
                  'status': a.status,
                  'result': a.result,
                },
              )
              .toList(),
          'prompts': controller.prompts.values
              .map(
                (p) => {
                  'id': p.id,
                  'message_id': p.messageId,
                  'kind': p.kind,
                  'request': p.request,
                },
              )
              .toList(),
        });
      case 'stop_agent_run':
        await controller.stop();
        return _ok({'stopped': !controller.running});
      case 'agent_attachments':
        if (args['operation'] == 'retry') {
          if (!await _confirm('agent_runs', args)) {
            return _error('permission_denied', '未批准重试附件上传');
          }
          return _ok({'retried': await controller.retryUpload()});
        }
        return _ok(
          await controller.service.request(
            'GET',
            _requiredString(args, 'workspace_id'),
            controller.chatId,
            '/attachments',
          ),
        );
      case 'send_agent_message':
        if (!await _confirm('agent_runs', args)) {
          return _error('permission_denied', '用户未批准发送消息。');
        }
        final catalog = await controller.loadReferences();
        final references =
            (args['references'] as List? ?? []).cast<Map>().map((requested) {
          return catalog
                  .where(
                    (item) =>
                        item.id == requested['id'] &&
                        item.kind == requested['kind'],
                  )
                  .firstOrNull ??
              (throw const FormatException('引用不在当前会话可访问目录中'));
        }).toList();
        final files = <PlatformFile>[];
        for (final handle
            in (args['source_handles'] as List? ?? []).cast<String>()) {
          final file = File(await _resolveGrant(handle, 'file'));
          final length = await file.length();
          if (length > 5 * 1024 * 1024) {
            throw const FormatException('附件不得超过5 MB');
          }
          files.add(
            PlatformFile(
              name: paths.basename(file.path),
              size: length,
              bytes: await file.readAsBytes(),
            ),
          );
        }
        validateAgentAttachments(files);
        final sent = await controller.send(
          _requiredString(args, 'text'),
          contextReferences: references,
          attachments: files
              .map(
                (file) => {
                  'file_name': file.name,
                  'file_size': file.size,
                  'data': base64Encode(file.bytes!),
                },
              )
              .toList(),
        );
        return sent
            ? _ok({'started': true, 'conversation_id': controller.chatId})
            : _error('send_failed', controller.error ?? '消息发送失败');
      case 'steer_agent_run':
        final sent = await controller.send(
          _requiredString(args, 'text'),
          behavior: 'steer',
        );
        return sent
            ? _ok({'submitted': true})
            : _error('send_failed', controller.error ?? '引导提交失败');
      default:
        throw const FormatException('未知运行操作');
    }
  }

  Future<CallToolResult> _respondAgentPrompt(Map<String, dynamic> args) async {
    final controller = await _liveAgent(args);
    final prompt = controller.prompts[_requiredString(args, 'prompt_id')];
    if (prompt == null) return _error('not_found', '待回答提问不存在。');
    if (!await _confirm('respond_agent_prompt', args)) {
      return _error('permission_denied', '用户未批准提交回答。');
    }
    await controller.answerPrompt(prompt, _object(args, 'response'));
    return prompt.error == null
        ? _ok({'status': prompt.status})
        : _error('submit_failed', prompt.error!);
  }

  Future<CallToolResult> _resolveAgentApproval(
    Map<String, dynamic> args,
  ) async {
    final controller = await _liveAgent(args);
    final request = controller.interactions
        .where((item) => item['id'] == args['request_id'])
        .firstOrNull;
    if (request == null) return _error('not_found', '待审批请求不存在。');
    if (request['name'] == McpTools.createAutomationTool &&
        args['decision'] == 'allow') {
      return _error('permission_denied', '请在 Agent 对话中确认创建自动化。');
    }
    if (!await _confirm(
      'resolve_agent_approval',
      {...args, 'target_request': request['name']},
    )) {
      return _error('permission_denied', '用户未批准处理此请求。');
    }
    controller.respond(request, args['decision'] == 'allow');
    return _ok({'resolved': args['request_id'], 'decision': args['decision']});
  }

  Future<CallToolResult> _setAgentPermissions(Map<String, dynamic> args) async {
    final controller = await _liveAgent(args);
    final disabled = (args['disabled_tools'] as List?)?.cast<String>().toSet();
    if (disabled != null &&
        disabled.any((name) => !toolSpecs.any((spec) => spec.name == name))) {
      throw const FormatException('工具名不存在');
    }
    if (!await _confirm('set_agent_permissions', args)) {
      return _error('permission_denied', '用户未批准修改Agent权限。');
    }
    await controller.configurePermissions(
      mode: args['approval_mode'] as String?,
      disabled: disabled,
    );
    return _ok({
      'approval_mode': controller.permissions.mode,
      'disabled_tools': controller.permissions.disabledTools.toList(),
    });
  }

  Future<CallToolResult> _sessionArtifacts(
    Map<String, dynamic> args,
    AgentService service,
    String workspace,
    String identity,
    Future<void> Function() ensureActive,
  ) async {
    final conversation = _requiredString(args, 'conversation_id');
    final action = args['action'];
    if (conversation == '.' || conversation == '..') {
      return _error('invalid_params', '会话 ID 无效。');
    }
    if (action == 'list_agent_artifacts') {
      final history = await service.request('GET', workspace, conversation, '');
      await ensureActive();
      // Keep the session response shape without exposing message bodies or blob URLs.
      Iterable<Map<String, dynamic>> files() sync* {
        for (final message in (history['messages'] as List? ?? []).whereType<Map>()) {
          for (final file in (message['artifacts'] as List? ?? []).whereType<Map>()) {
            yield {
              'message_id': message['id'],
              'index': file['index'],
              'file_name': paths.windows.basename(file['file_name'] as String),
              'file_size': file['file_size'],
              'created_at': file['created_at'] ?? message['created_at'],
              'synced': file['cloud_url'] != null,
            };
          }
        }
      }
      final page = _artifactPage(args, files());
      final messages = groupBy(page['items'] as List<Map<String, dynamic>>, (f) => f['message_id']);
      return _ok({
        'history': {
          'messages': [
            for (final entry in messages.entries)
              {'id': entry.key, 'artifacts': entry.value},
          ],
        },
        if (page['next_offset'] != null) 'next_offset': page['next_offset'],
      });
    }
    final message = _requiredString(args, 'message_id');
    if (message == '.' || message == '..') return _error('invalid_params', '消息 ID 无效。');
    if (action == 'manage_agent_resource') {
      if (args['operation'] != 'retry_shared_sync') {
        return _error('invalid_params', '请指定 retry_shared_sync。');
      }
      final access = await _requireWriteAccess(workspace);
      if (access != null) return access;
      final history = await service.request('GET', workspace, conversation, '');
      await ensureActive();
      if (history['visibility'] != 'shared' ||
          !(history['messages'] as List? ?? []).whereType<Map>().any((m) =>
              m['id'] == message && (m['artifacts'] as List? ?? []).isNotEmpty)) {
        return _error('permission_denied', '仅可重试当前协作会话中的消息产物。');
      }
      if (!await _confirm('agent_artifacts', args)) {
        return _error('permission_denied', '用户未批准重试同步。');
      }
      await ensureActive();
      await service.retrySharedArtifacts(workspace, identity, conversation, message);
      await ensureActive();
      return _ok({'retried': true});
    }
    final index = args['artifact_index'];
    if (index is! int || index < 0) return _error('invalid_params', '请指定产物索引。');
    final name = _requiredString(args, 'name');
    if (!await _confirm('agent_artifacts', args)) {
      return _error('permission_denied', '用户未批准下载产物。');
    }
    return _saveArtifactAs(args, name, ensureActive, (target) => service.downloadArtifact(
      identity, workspace, conversation, message, index, target,
    ));
  }
}
