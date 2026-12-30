/// A WeKnora agent identity. Shared IDs are qualified by their source tenant.
class AgentDefinition {
  const AgentDefinition({
    required this.id,
    required this.name,
    required this.mode,
    this.description = '',
    this.avatar,
    this.instructions,
    this.group = 'builtin',
    this.updatedAt,
    this.agentWorkspaceId,
    this.builtinScope,
    this.builtinConfigured = false,
    this.creatorName,
    this.creatorAvatarUrl,
    this.agentType,
    this.modelName,
    this.modelConfigured = false,
    this.historyTurns,
    this.rewriteQuestions = false,
    this.memoryEnabled,
    this.starterSuggestions,
    this.followUpSuggestions,
    this.sourceTenantId,
    this.knowledgeScope = 'all',
    this.supportedFileTypes = const [],
    this.multiTurn = true,
    this.webSearch = false,
    this.canEdit = false,
    bool? isCreator,
    bool? canDelete,
    this.imageUpload = false,
  })  : isCreator = isCreator ?? canEdit,
        canDelete = canDelete ?? canEdit;

  factory AgentDefinition.fromJson(Map value) => AgentDefinition(
        id: value['id'] as String,
        name: value['name'] as String,
        mode: value['mode'] as String,
        description: value['description'] as String? ?? '',
        avatar: value.containsKey('avatar')
            ? value['avatar'] as String?
            : builtins.where((a) => a.id == value['id']).firstOrNull?.avatar,
        instructions: value['instructions'] as String?,
        group: value['group'] as String? ?? 'private',
        updatedAt: DateTime.tryParse('${value['updated_at'] ?? ''}'),
        agentWorkspaceId: value['folder_id'] as String?,
        builtinScope: value['builtin_scope'] as String?,
        builtinConfigured: value['builtin_configured'] == true,
        creatorName: value['creator_name'] as String?,
        creatorAvatarUrl: value['creator_avatar_url'] as String?,
        agentType: value['agent_type'] as String?,
        modelName: value['model_name'] as String?,
        modelConfigured: value['model_configured'] == true,
        historyTurns: (value['history_turns'] as num?)?.toInt(),
        rewriteQuestions: value['rewrite_questions'] == true,
        memoryEnabled: value['memory_enabled'] as bool?,
        starterSuggestions: (value['starter_suggestions'] as num?)?.toInt(),
        followUpSuggestions: (value['follow_up_suggestions'] as num?)?.toInt(),
        sourceTenantId: (value['source_tenant_id'] as num?)?.toInt(),
        knowledgeScope: value['knowledge_scope'] as String? ?? 'none',
        supportedFileTypes: (value['supported_file_types'] as List? ?? [])
            .whereType<String>()
            .map(
              (type) =>
                  type.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), ''),
            )
            .toList(),
        multiTurn: value['multi_turn'] == true,
        webSearch: value['web_search'] == true,
        canEdit: value['can_edit'] == true,
        isCreator: value['is_creator'] as bool?,
        canDelete: value['can_delete'] as bool?,
        imageUpload: value['image_upload'] == true,
      );

  final String id;
  final String name;
  final String mode;
  final String description;
  final String? avatar;
  final String? instructions;
  final String group;
  final DateTime? updatedAt;
  final String? agentWorkspaceId;
  final String? builtinScope;
  final bool builtinConfigured;
  bool get hasWorkspaceSettings =>
      id.startsWith('workspace-') || builtinConfigured;
  bool get isBuiltin => group == 'builtin';

  // Keep the IDs aligned with WeKnora's agent_catalog. Shared tenant
  // identities can reuse a builtin ID and still require collaboration access.
  bool get isSystemBuiltin =>
      sourceTenantId == null &&
      const {
        'builtin-quick-answer',
        'builtin-smart-reasoning',
        'builtin-wiki-researcher',
        'builtin-data-analyst',
        'builtin-deep-researcher',
        'builtin-knowledge-graph-expert',
        'builtin-document-assistant',
      }.contains(id);

  bool get isPersonalOrBuiltin =>
      sourceTenantId == null &&
      group != 'shared' &&
      (isSystemBuiltin || group == 'private');
  final String? creatorName;
  final String? creatorAvatarUrl;
  final String? agentType;
  final String? modelName;
  final bool modelConfigured;
  final int? historyTurns;
  final bool rewriteQuestions;
  final bool? memoryEnabled;
  final int? starterSuggestions;
  final int? followUpSuggestions;
  final int? sourceTenantId;
  final String knowledgeScope;
  final List<String> supportedFileTypes;
  final bool multiTurn;
  final bool webSearch;
  final bool canEdit;
  final bool isCreator;
  final bool canDelete;
  bool get privateWorkspaceAgent =>
      id.startsWith('workspace-') && group == 'private';
  final bool imageUpload;
  bool get smart => mode == 'smart-reasoning';
  String get key => '${sourceTenantId ?? 0}:$id';

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'mode': mode,
        'description': description,
        if (avatar != null) 'avatar': avatar,
        'group': group,
        if (updatedAt != null)
          'updated_at': updatedAt!.toUtc().toIso8601String(),
        if (agentWorkspaceId != null) 'folder_id': agentWorkspaceId,
        if (sourceTenantId != null) 'source_tenant_id': sourceTenantId,
        'knowledge_scope': knowledgeScope,
        'multi_turn': multiTurn,
        'web_search': webSearch,
        'image_upload': imageUpload,
      };

  static const quick = AgentDefinition(
    id: 'builtin-quick-answer',
    name: '快速问答',
    mode: 'quick-answer',
    description: '基于知识库检索，快速回答问题',
  );
  static const smartReasoning = AgentDefinition(
    id: 'builtin-smart-reasoning',
    name: '智能推理',
    mode: 'smart-reasoning',
    description: '多步思考，深入分析与执行任务',
  );
  static const builtins = [
    quick,
    smartReasoning,
    AgentDefinition(
      id: 'builtin-wiki-researcher',
      avatar: '📚',
      name: '维基问答',
      mode: 'smart-reasoning',
      description: '专注于在 Wiki 知识库中回答问题的智能体',
    ),
    AgentDefinition(
      id: 'builtin-data-analyst',
      avatar: '📊',
      name: '数据分析师',
      mode: 'smart-reasoning',
      description: '专业的数据分析智能体，支持对 CSV/Excel 文件进行 SQL 查询和统计分析',
    ),
  ];
}
