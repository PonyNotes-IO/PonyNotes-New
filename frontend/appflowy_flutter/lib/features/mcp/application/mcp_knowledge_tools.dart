part of 'mcp_tools.dart';

// Keep reads independent of write permissions. Only these actions can be
// forwarded to Cloud, even when an internal caller bypasses schema validation.
const _knowledgeReads = [
  'bases',
  'documents',
  'document',
  'gallery',
  'sources',
  'manual_edit',
  'note_import_options',
  'web_import_options',
  'file_import_options',
  'folder_import_options',
  'folder_imports',
  'document_move_targets',
  'base_settings',
  'settings_catalog',
  'preview_chunking',
  'base_activity',
  'wiki',
  'wiki_page',
  'wiki_history',
  'wiki_revision',
  'wiki_graph',
  'graph_search',
];

const _knowledgeWrites = [
  'import_notes',
  'save_manual',
  'save_answer',
  'rename_document',
  'manage_documents',
  'regenerate_summary',
  'edit_document_summary',
  'add_document_tag',
  'edit_document_tags',
  'save_base_settings',
  'retry_folder_import',
];

const _wikiWrites = [
  'wiki_enable',
  'wiki_create_folder',
  'wiki_create_page',
  'wiki_update_page',
  'wiki_delete_page',
  'wiki_revert',
];

extension _McpKnowledgeTools on McpTools {
  List<McpToolSpec> get _knowledgeSpecs {
    const target = ['workspace_id', 'action', 'base_id'];
    const id = JsonString(minLength: 1);
    const requestId = JsonString(description: '新建请求使用 UUID，重试沿用同一值');
    const ids = JsonArray(items: id);
    const version = JsonInteger(minimum: 1);
    const tag = JsonString(minLength: 1, maxLength: 64);
    const tags = JsonArray(items: tag, maxItems: 50);
    return [
      _actionTool(
        'knowledge_read',
        '用 bases 统计当前工作区知识库（含空库），按 ID 区分同名库。visibility 可筛选 private 私有或 shared 共享（协作）。'
            '其他操作传 base_id。document 和 manual_edit 需 document_id。'
            'gallery 可按 document_id 筛选，按 next 的 batch、page 翻页；用 knowledge_download 下载图片。'
            'wiki_page/history/revision 需 slug，revision 还需 page_id 和 version。'
            'wiki_graph 可指定中心页 center，graph_search 按实体名 query 查询。'
            'preview_chunking 需 text、chunking_config。用 note_import_options 查可导入笔记。',
        const {
          'base_id': id,
          'visibility': JsonString(enumValues: ['private', 'shared']),
          'document_id': id,
          'chunks_page': version,
          'batch': JsonInteger(minimum: 0, maximum: 100000),
          'page': JsonInteger(minimum: 1, maximum: 100000),
          'slug': id,
          'page_id': id,
          'version': version,
          'include_folders': JsonBoolean(),
          'center': id,
          'query': JsonString(minLength: 1, maxLength: 512),
          'kind': JsonString(
            enumValues: ['models', 'storage', 'parsers', 'graph', 'image'],
          ),
          'text': JsonString(minLength: 1, maxLength: 65536),
          'chunking_config': JsonObject(),
          'after_id': JsonInteger(minimum: 0),
        },
        _knowledgeReads,
        (args) => _knowledgeAction('knowledge_read', _knowledgeReads, args),
        readOnly: true,
      ),
      _actionTool(
        'knowledge_manage',
        'import_notes 用 note_ids（最多20）。save_answer 和 save_manual 需 title、content。'
            '手写资料需 status，新建传 request_id，编辑传 document_id 和 manual_edit 返回的 revision。'
            '编辑摘要或标签需 document_id，分别传 expected_summary 和 summary，或按原顺序传 expected_tags 和新 tags（名称数组）。add_document_tag 用 name。'
            'rename_document 需 document_id、expected_title、title。manage_documents 需 document_ids、operation，'
            '移动另传 target_base_id。save_base_settings 用 changes 和 original 传相同字段路径的新旧值，先读取 base_settings.values。',
        const {
          'base_id': id,
          'request_id': requestId,
          'note_ids': ids,
          'title': JsonString(minLength: 1, maxLength: 100),
          'content': id,
          'status': JsonString(enumValues: ['draft', 'publish']),
          'document_id': id,
          'revision': id,
          'expected_title': JsonString(),
          'expected_summary': JsonString(maxLength: 16384),
          'summary': JsonString(maxLength: 16384),
          'name': tag,
          'expected_tags': tags,
          'tags': tags,
          'document_ids': ids,
          'target_base_id': id,
          'operation': JsonString(
            enumValues: ['move', 'delete', 'rebuild'],
            description: '移动、删除或重新解析',
          ),
          'changes': JsonObject(),
          'original': JsonObject(),
          'folder_id': id,
        },
        _knowledgeWrites,
        (args) => _knowledgeAction('knowledge_manage', _knowledgeWrites, args),
        requiredByAction: const {
          'save_manual': ['title', 'content', 'status'],
          'save_answer': ['title', 'content'],
        },
        required: target,
      ),
      _actionTool(
        'knowledge_wiki',
        '启用 Wiki、新建文件夹或页面、编辑、删除和回滚。新页面传 request_id、title、content。'
            '编辑和删除需 slug 和当前 version。回滚需 slug、历史中的 page_id、目标 version 和当前 expected_version。',
        const {
          'base_id': id,
          'request_id': requestId,
          'title': id,
          'content': JsonString(),
          'summary': JsonString(),
          'page_type': JsonString(enumValues: ['concept', 'summary']),
          'slug': id,
          'page_id': id,
          'version': version,
          'expected_version': version,
        },
        _wikiWrites,
        (args) => _knowledgeAction('knowledge_wiki', _wikiWrites, args),
        required: target,
      ),
      _actionTool(
        'knowledge_upload',
        '上传用户选择的文件或整个文件夹。先用 system_action 的 pick_file 获取 source_handle，'
            '或用 pick_directory 获取 destination_handle。文件夹上传另传 request_id，提交后用 folder_imports 查进度。',
        const {
          'base_id': id,
          'source_handle': id,
          'destination_handle': id,
          'request_id': requestId,
          'tag_ids': ids,
          'options': JsonObject(),
        },
        ['upload_file', 'upload_folder'],
        _knowledgeUpload,
        required: target,
      ),
    ];
  }

  Future<CallToolResult> _approvedKnowledge(
    String tool,
    String action,
    Map<String, dynamic> args,
  ) async {
    final check =
        await _validateWorkspace(_requiredString(args, 'workspace_id'));
    if (check != null) return check;
    final account = await cloudAccount();
    if (!await _confirm(tool, args)) {
      return _error('permission_denied', '未批准知识库操作。');
    }
    return _knowledge(action, args, expectedAccount: account);
  }

  Future<CallToolResult> _knowledgeAction(
    String tool,
    List<String> actions,
    Map<String, dynamic> args,
  ) async {
    final action = _requiredString(args, 'action');
    if (!actions.contains(action)) throw const FormatException('不支持该知识库操作');
    if (action != 'bases') {
      _requiredString(args, 'base_id');
      if (args.containsKey('visibility')) {
        throw const FormatException('visibility 仅用于筛选知识库列表');
      }
    }
    void need(String key) => _requiredString(args, key);
    void checkIds(String key, int maximum) {
      final list = args[key];
      if (list is! List ||
          list.isEmpty ||
          list.length > maximum ||
          list.toSet().length != list.length ||
          list.any((v) => v is! String || v.trim().isEmpty)) {
        throw FormatException('$key 需要 1 到 $maximum 个不同的 ID');
      }
    }

    switch (action) {
      case 'document' || 'manual_edit' || 'regenerate_summary':
        need('document_id');
      case 'gallery':
        if (args.containsKey('document_id')) {
          need('document_id');
          if ((args['batch'] ?? 0) != 0) {
            throw const FormatException('单文档画廊只能使用 batch=0');
          }
        }
      case 'edit_document_summary':
        need('document_id');
        if (args['expected_summary'] is! String || args['summary'] is! String) {
          throw const FormatException('需要 expected_summary 和 summary，可用空字符串清空摘要');
        }
      case 'add_document_tag':
        need('document_id');
        need('name');
      case 'edit_document_tags':
        need('document_id');
        for (final key in ['expected_tags', 'tags']) {
          final names = args[key];
          if (names is! List ||
              names.length > 50 ||
              names.any((v) => v is! String || v.trim().isEmpty)) {
            throw FormatException('$key 需要至多 50 个标签名，可用空数组清空标签');
          }
        }
      case 'graph_search':
        need('query');
      case 'settings_catalog':
        need('kind');
      case 'preview_chunking':
        need('text');
        _object(args, 'chunking_config');
      case 'save_base_settings':
        final changes = _object(args, 'changes');
        final original = _object(args, 'original');
        if (changes.isEmpty ||
            changes.length != original.length ||
            !changes.keys.every(original.containsKey)) {
          throw const FormatException('请提交更改字段及其对应的原值');
        }
      case 'import_notes':
        checkIds('note_ids', 20);
      case 'retry_folder_import':
        need('folder_id');
      case 'save_manual' || 'save_answer':
        need('title');
        need('content');
        if (action == 'save_manual') {
          need('status');
          need(args.containsKey('document_id') ? 'revision' : 'request_id');
        }
      case 'rename_document':
        need('document_id');
        need('title');
        if (args['expected_title'] is! String) {
          throw const FormatException('需要 expected_title');
        }
      case 'manage_documents':
        checkIds('document_ids', 200);
        if (_requiredString(args, 'operation') == 'move') {
          need('target_base_id');
        }
      case 'wiki_create_folder':
        need('title');
      case 'wiki_create_page':
        need('request_id');
        need('title');
        if (args['content'] is! String) {
          throw const FormatException('需要 content');
        }
      case 'wiki_page' || 'wiki_history':
        need('slug');
      case 'wiki_revision' ||
            'wiki_revert' ||
            'wiki_update_page' ||
            'wiki_delete_page':
        need('slug');
        if (args['version'] is! int) throw const FormatException('需要 version');
        if (action == 'wiki_revision' || action == 'wiki_revert') {
          need('page_id');
        }
        if (action == 'wiki_revert' && args['expected_version'] is! int) {
          throw const FormatException('需要 expected_version');
        }
        if (action == 'wiki_update_page') {
          need('title');
          if (args['content'] is! String) {
            throw const FormatException('需要 content');
          }
        }
    }
    if (tool == 'knowledge_read') return _knowledge(action, args);
    return _approvedKnowledge(tool, action, args);
  }

  Future<CallToolResult> _knowledgeUpload(Map<String, dynamic> args) async {
    final workspace = _requiredString(args, 'workspace_id');
    final baseId = _requiredString(args, 'base_id');
    final check = await _validateWorkspace(workspace);
    if (check != null) return check;
    final folder = args['action'] == 'upload_folder';
    final handle =
        _requiredString(args, folder ? 'destination_handle' : 'source_handle');
    final request = folder ? _requiredString(args, 'request_id') : null;
    final kind = folder ? 'directory' : 'file';
    final service = await _knowledgeService();
    KnowledgeBaseFolderArchive? archive;
    try {
      final source = await _resolveGrant(handle, kind);
      final bases = await service.bases(workspaceId: workspace);
      final base = bases.where((b) => b.id == baseId).firstOrNull;
      if (base == null || !base.canWrite || !base.ready) {
        return _error('permission_denied', '目标知识库不可写或尚未就绪。');
      }
      if (!await _confirm('knowledge_upload', {
        ...args,
        '知识库': base.name,
        folder ? '上传整个文件夹' : '上传文件': source,
      })) {
        return _error('permission_denied', '未批准上传。');
      }
      await _resolveGrant(handle, kind);
      final result = <String, dynamic>{'base_id': base.id};
      if (folder) {
        archive = await KnowledgeBaseFolderArchive.prepare(source);
        final tags = (args['tag_ids'] as List? ?? [])
            .cast<String>()
            .toSet()
            .toList()
          ..sort();
        // Preparing a large archive can outlive the file picker grant.
        await _resolveGrant(handle, kind);
        await service.uploadFolder(
          base,
          manifest: {
            'name': archive.name,
            'request_id': request!,
            'tag_ids': tags,
            'entries': [for (final entry in archive.entries) entry.toJson()],
          },
          size: archive.size,
          contents: archive.openRead(),
          onProgress: (_) {},
        );
        result['request_id'] = request;
        result['submitted'] = true;
      } else {
        if (await FileSystemEntity.type(source, followLinks: false) !=
            FileSystemEntityType.file) {
          return _error('invalid_params', '请重新选择普通文件。');
        }
        final file = File(source);
        final size = await file.length();
        if (size == 0) return _error('invalid_params', '文件为空。');
        result['document_id'] = await service.uploadFile(
          base,
          name: paths.basename(source),
          size: size,
          contents: file.openRead(),
          options: args['options'] as Map<String, dynamic>?,
        );
      }
      final after = await _validateWorkspace(workspace);
      if (after != null) return after;
      await service.credentials();
      return _ok(result);
    } on KnowledgeBaseException catch (error) {
      return _error('upload_failed', '知识库上传失败（HTTP ${error.status}）。');
    } on FolderArchiveError catch (error) {
      return _error('invalid_folder', '无法打包所选文件夹（${error.name}）。');
    } on FileSystemException {
      return _error('file_unavailable', '所选文件或目录无法读取。');
    } on StateError {
      return _error('permission_denied', '选择授权已失效，请重新选择文件或目录。');
    } finally {
      service.close();
      await archive?.dispose();
    }
  }
}
