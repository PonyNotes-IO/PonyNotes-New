part of 'mcp_tools.dart';

// Only the transport is compacted. Grants, validation, approval and audit use
// the original tool, never a synthetic permission for the entire group.
const _domains = <String, Set<String>>{
  'workspace_admin': {
    'manage_workspace',
    'workspace_members',
    'workspace_invitations',
    'manage_spaces'
  },
  'page_organization': {
    'view_navigation',
    'page_properties',
    'view_history',
    'trash_actions'
  },
  'knowledge_queries': {
    'knowledge_read',
    'knowledge_faq_read',
    'knowledge_sync_read'
  },
  'knowledge_content': {
    'knowledge_bases',
    'knowledge_documents',
    'knowledge_manage',
    'knowledge_wiki',
    'knowledge_faq_manage'
  },
  'knowledge_files': {'knowledge_upload', 'knowledge_download'},
  'knowledge_sources': {'data_sources', 'knowledge_sync_manage'},
  'conversation_actions': {
    'agent_conversations',
    'agent_runs',
    'agent_artifacts',
    'manage_agent_artifacts'
  },
  'agent_approvals': {
    'respond_agent_prompt',
    'resolve_agent_approval',
    'set_agent_permissions'
  },
  'personal_organizer': {'reminders', 'notifications', 'edit_calendar'},
  'file_operations': {
    'library_files',
    'assets',
    'download_cloud_library_file',
    'document_transfer'
  },
  'device_actions': {
    'app_update',
    'local_data',
    'device_capability_request',
    'manage_cloud_connection'
  },
};

// Only expose audited query actions and their input fields. A new action in a
// mixed tool must never silently become available under a read-only grant.
const _queries = {
  'agent_conversations': (
    '查询会话、会话历史和智能体引用目录。',
    [
      'list_agent_conversations',
      'get_agent_conversation',
      'list_agent_resources'
    ],
    ['conversation_id', 'offset', 'kind'],
  ),
  'agent_automations': (
    '查看自动化任务、详情及分页运行记录。',
    [
      'list_agent_automations',
      'get_agent_automation',
      'list_agent_automation_runs'
    ],
    ['automation_id', 'page', 'page_size'],
  ),
  'library_files': (
    '按名称分页查询本机文件库，不授予文件内容访问权。云端资料用 cloud_library。',
    ['list_library_files'],
    ['query', 'offset', 'limit'],
  ),
  'reminders': (
    '查看当前工作区提醒列表和单条提醒。',
    ['list_reminders', 'get_reminder'],
    ['reminder_id', 'offset', 'limit'],
  ),
  'notifications': (
    '按类型、已读和归档状态筛选当前工作区最近通知。',
    ['list_notifications'],
    ['unread_only', 'archived', 'notification_type', 'notification_id'],
  ),
  'templates': (
    '搜索和查看模板、个人收藏与团队模板。',
    ['list_templates', 'get_template'],
    ['template_id', 'query', 'category', 'scope'],
  ),
};

extension McpQueryAccess on McpToolSpec {
  bool isQuery(Map<String, dynamic> args) =>
      readOnly || (_queries[name]?.$2.contains(args['action']) ?? false);
}

List<McpToolSpec> _withQueries(List<McpToolSpec> tools) {
  for (final entry in _queries.entries) {
    final (description, actions, fields) = entry.value;
    final source = tools.firstWhere((s) => s.name == entry.key);
    final properties = source.inputSchema.properties!;
    tools.add(McpToolSpec(
      name: '${entry.key}_read',
      description: description,
      readOnly: true,
      inputSchema: JsonObject(
        properties: {
          for (final field in ['workspace_id', ...fields])
            field: properties[field]!,
          'action': JsonString(enumValues: actions),
        },
        required: const ['workspace_id', 'action'],
        additionalProperties: false,
      ),
      handler: (args) {
        if (!actions.contains(args['action']))
          throw const FormatException('只允许查询');
        return source.handler(args);
      },
    ));
  }
  return tools;
}

extension McpExposure on McpTools {
  List<McpToolSpec> get exposedTools {
    final enabled = {
      for (final spec in toolSpecs)
        if ((!isAgentChannel && isToolAllowed == null) || _allowed(spec.name))
          spec.name: spec,
    };
    for (final name in _queries.keys) {
      if (enabled.containsKey(name)) enabled.remove('${name}_read');
    }
    // Keep existing small client configurations and their tool names intact.
    if (enabled.length > 100) {
      for (final domain in _domains.entries) {
        final members = domain.value
            .map((key) => enabled[key])
            .whereType<McpToolSpec>()
            .toList();
        if (members.length < 2) continue;
        for (final member in members) {
          enabled.remove(member.name);
        }
        enabled[domain.key] = McpToolSpec(
          name: domain.key,
          description:
              '传 workspace_id 和以下一个操作对象，参数放在该对象内。\n${members.map((m) => '${m.name}: ${m.description}').join('\n')}',
          readOnly: members.every((m) => m.readOnly),
          destructive: members.any((m) => m.destructive),
          inputSchema: JsonObject(
            properties: {
              'workspace_id': const JsonString(minLength: 1),
              for (final member in members)
                member.name: JsonObject(
                  properties: {...?member.inputSchema.properties}
                    ..remove('workspace_id'),
                  required: member.inputSchema.required
                      ?.where((key) => key != 'workspace_id')
                      .toList(),
                  additionalProperties: false,
                  extra: member.inputSchema.extra,
                ),
            },
            required: const ['workspace_id'],
            additionalProperties: false,
            extra: const {'minProperties': 2, 'maxProperties': 2},
          ),
          handler: (args) => executeTool(domain.key, args),
        );
      }
    }
    return enabled.values.toList(growable: false);
  }

  (String, Map<String, dynamic>) resolveCall(
      String name, Map<String, dynamic> args) {
    final members = _domains[name];
    if (members == null) return (name, args);
    final workspace = _requiredString(args, 'workspace_id');
    if (args.length != 2) throw const FormatException('每次只能提交一个操作');
    final key = args.keys.firstWhere((k) => k != 'workspace_id');
    if (!members.contains(key)) throw const FormatException('不支持的操作');
    final input = _object(args, key);
    if (input.containsKey('workspace_id'))
      throw const FormatException('工作区只能在顶层指定');
    return (key, {...input, 'workspace_id': workspace});
  }
}
