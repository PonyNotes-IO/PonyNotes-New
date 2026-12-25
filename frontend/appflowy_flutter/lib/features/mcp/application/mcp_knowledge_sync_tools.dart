part of 'mcp_tools.dart';

const _syncTargets = ['workspace_sync', 'base_sync'];
const _syncQueries = ['types', 'list', 'resources'];
const _syncChanges = ['save', 'note_sync'];
const _syncModes = ['incremental', 'full'];
const _syncConflicts = ['overwrite', 'skip'];
const _syncIntervals = [30, 60, 360, 720, 1440];

extension _McpKnowledgeSyncTools on McpTools {
  List<McpToolSpec> get _knowledgeSyncSpecs {
    const id = JsonString(minLength: 1, maxLength: 2048);
    const target = {'base_id': id, 'source_id': id};
    return [
      _actionTool(
        'knowledge_sync_read',
        'workspace_sync 查工作区笔记同步，base_sync 查知识库同步（需 base_id）。'
            'types 列出支持的类型；list 查来源、同步范围、策略、状态和最近日志，可用 source_id 筛选。'
            'resources 需 source_id，可用 parent_id 展开下级。结果按 offset、limit 分页。'
            '知识库历史日志请用 data_sources 的 read_data_sources，operation=logs。',
        const {
          ...target,
          'operation': JsonString(enumValues: _syncQueries),
          'parent_id': id,
          'offset': JsonInteger(minimum: 0),
          'limit': JsonInteger(minimum: 1, maximum: 50),
        },
        _syncTargets,
        (args) => _knowledgeSync(args, readOnly: true),
        required: const ['workspace_id', 'action', 'operation'],
        readOnly: true,
      ),
      _actionTool(
        'knowledge_sync_manage',
        '操作已有同步来源。workspace_sync 同步到工作区笔记，base_sync 同步到知识库（需 base_id）。'
            'note_sync 立即触发，之后用 knowledge_sync_read 的 list 查状态。'
            'save 替换范围和策略，需 resource_ids、sync_interval_minutes（30/60/360/720/1440）、'
            'sync_mode、conflict_strategy、sync_deletions。仅工作区允许同步删除。'
            '保存知识库策略会恢复定时同步；暂停或恢复请用 data_sources 的 control_data_source，operation=pause/resume。',
        const {
          ...target,
          'operation': JsonString(enumValues: _syncChanges),
          'resource_ids': JsonArray(items: id, minItems: 1, maxItems: 50),
          'sync_interval_minutes': JsonInteger(minimum: 30, maximum: 1440),
          'sync_mode': JsonString(enumValues: _syncModes),
          'conflict_strategy': JsonString(enumValues: _syncConflicts),
          'sync_deletions': JsonBoolean(),
        },
        _syncTargets,
        (args) => _knowledgeSync(args, readOnly: false),
        required: const ['workspace_id', 'action', 'operation', 'source_id'],
      ),
    ];
  }

  Future<CallToolResult> _knowledgeSync(
    Map<String, dynamic> args, {
    required bool readOnly,
  }) async {
    final action = _requiredString(args, 'action');
    final operation = _requiredString(args, 'operation');
    if (!_syncTargets.contains(action) ||
        !(readOnly ? _syncQueries : _syncChanges).contains(operation)) {
      throw const FormatException('不支持该同步操作');
    }
    final workspace = _requiredString(args, 'workspace_id');
    final base = action == 'base_sync';
    final source = !readOnly ||
            operation == 'resources' ||
            (operation == 'list' && args.containsKey('source_id'))
        ? _requiredString(args, 'source_id')
        : null;
    final body = <String, dynamic>{
      'workspace_id': workspace,
      if (base) 'base_id': _requiredString(args, 'base_id'),
      'operation': operation,
      if (source != null && operation != 'list') 'source_id': source,
    };
    if (operation == 'resources' && args.containsKey('parent_id')) {
      body['parent_id'] = _syncResourceId(args['parent_id']);
    }
    if (operation == 'save') {
      final ids = args['resource_ids'];
      if (ids is! List || ids.isEmpty || ids.length > 50) {
        throw const FormatException('请选择 1 到 50 个同步资源');
      }
      final resources = ids.map(_syncResourceId).toList();
      final minutes = args['sync_interval_minutes'];
      final deletions = args['sync_deletions'];
      if (resources.toSet().length != resources.length ||
          minutes is! int ||
          !_syncIntervals.contains(minutes) ||
          !_syncModes.contains(args['sync_mode']) ||
          !_syncConflicts.contains(args['conflict_strategy']) ||
          deletions is! bool ||
          (base && deletions)) {
        throw const FormatException('同步范围重复、策略无效或知识库开启了同步删除');
      }
      body.addAll({
        'resource_ids': resources,
        'sync_interval_minutes': minutes,
        'sync_mode': args['sync_mode'],
        'conflict_strategy': args['conflict_strategy'],
        'sync_deletions': deletions,
      });
    }
    final offset = args['offset'] ?? 0;
    final limit = args['limit'] ?? 20;
    if (offset is! int ||
        offset < 0 ||
        limit is! int ||
        limit < 1 ||
        limit > 50 ||
        args.keys.any((key) =>
            !body.containsKey(key) &&
            key != 'action' &&
            !(readOnly && (key == 'offset' || key == 'limit')) &&
            !(operation == 'list' && key == 'source_id'))) {
      throw const FormatException('同步参数与操作不匹配');
    }
    final check = await _validateWorkspace(workspace);
    if (check != null) return check;
    final service = await _knowledgeService();
    try {
      if (!readOnly &&
          !await _confirm('knowledge_sync_manage', {
            'action': action,
            ...body,
          })) {
        return _error('permission_denied', '未批准同步操作。');
      }
      final result = await service.post(action, body);
      await service.credentials();
      if (operation == 'save') {
        final saved = _object(result, 'source');
        if (saved['sync_interval_minutes'] != body['sync_interval_minutes']) {
          return _error('sync_policy_unconfirmed', '未确认同步周期，请重新读取配置。');
        }
        return _ok({'source': _syncSource(saved)});
      }
      if (operation == 'note_sync') return _ok(_syncStatusFields(result));
      final key = operation == 'list' ? 'sources' : operation;
      final items = result[key];
      if (items is! List) throw const FormatException('无法读取同步列表');
      final rows = items.cast<Map<String, dynamic>>();
      final filtered = operation == 'list' && source != null
          ? rows.where((item) => item['id'] == source)
          : rows;
      final page = filtered.skip(offset).take(limit + 1).toList();
      return _ok({
        key: [
          for (final item in page.take(limit))
            switch (operation) {
              'list' => _syncSource(item),
              'resources' => _syncFields(item, const [
                  'external_id',
                  'name',
                  'type',
                  'parent_id',
                  'has_children',
                ]),
              _ => _syncFields(item, const ['type', 'name']),
            },
        ],
        if (page.length > limit) 'next_offset': offset + limit,
      });
    } on KnowledgeBaseException catch (error) {
      return _error('sync_failed', '同步请求失败（HTTP ${error.status}）。');
    } on http.ClientException {
      return _error('sync_failed', '无法连接同步服务。');
    } finally {
      service.close();
    }
  }
}

final _unsafeSyncValue =
    RegExp(r'^[~/\\]|[\x00-\x1f\x7f-\x9f]|://|[A-Za-z]:[\\/]');

bool _validSyncId(Object? id) =>
    id is String &&
    id.length <= 2048 &&
    id.trim().isNotEmpty &&
    !_unsafeSyncValue.hasMatch(id);

String _syncResourceId(Object? id) {
  if (!_validSyncId(id)) {
    throw const FormatException('请使用同步资源 ID，不支持路径或网址');
  }
  return id as String;
}

// Connector settings, error messages and cursors may contain secrets.
Map<String, dynamic> _syncFields(
        Map<String, dynamic> data, List<String> keys) =>
    {
      for (final key in keys)
        if (data[key] case final value?)
          if (value is bool ||
              value is num ||
              (value is String &&
                  value.length <= 2048 &&
                  !_unsafeSyncValue.hasMatch(value)))
            key: value,
    };

Map<String, dynamic> _syncStatusFields(Map<String, dynamic> data) =>
    _syncFields(data, const [
      'status',
      'started_at',
      'finished_at',
      'saved',
      'unchanged',
      'failed',
      'deleted',
      'view_id',
      'items_total',
      'items_created',
      'items_updated',
      'items_deleted',
      'items_skipped',
      'items_failed',
      'has_error',
    ]);

Map<String, dynamic> _syncSource(Map<String, dynamic> data) {
  final config = data['config'];
  final ids = config is Map<String, dynamic> ? config['resource_ids'] : null;
  return {
    ..._syncFields(data, const [
      'id',
      'name',
      'type',
      'status',
      'sync_interval_minutes',
      'sync_mode',
      'conflict_strategy',
      'sync_deletions',
      'last_sync_at',
      'total_items_synced',
    ]),
    if (ids is List)
      if (ids.length <= 50 && ids.every(_validSyncId))
        'resource_ids': ids
      else
        'scope_hidden': true,
    for (final key in const ['note_sync', 'latest_sync_log'])
      if (data[key] case final Map<String, dynamic> log)
        key: _syncStatusFields(log),
  };
}
