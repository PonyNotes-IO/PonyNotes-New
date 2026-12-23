part of 'mcp_tools.dart';

const _faqReads = ['list', 'get', 'search', 'tags', 'import_progress'];
const _faqWrites = [
  'create',
  'update',
  'enable',
  'disable',
  'tag',
  'delete',
  'import',
];
const _faqFields = {
  'standard_question': JsonString(minLength: 1, maxLength: 32000),
  'answers': JsonArray(items: JsonString(), minItems: 1),
  'similar_questions': JsonArray(items: JsonString()),
  'negative_questions': JsonArray(items: JsonString()),
  'answer_strategy': JsonString(enumValues: ['all', 'random']),
  'is_enabled': JsonBoolean(),
  'is_recommended': JsonBoolean(),
};

extension _McpKnowledgeExtra on McpTools {
  List<McpToolSpec> get _knowledgeExtraSpecs {
    const target = ['workspace_id', 'base_id', 'action'];
    const id = JsonString(minLength: 1, maxLength: 256);
    const tag = JsonInteger(minimum: 0, description: '标签 seq_id，0 表示清除');
    const entryId = JsonInteger(minimum: 1);
    return [
      _actionTool(
        'knowledge_faq_read',
        'FAQ 条目或标签按 page 翻页（每页 50），可按 keyword 筛选。列表和搜索返回摘要，用 get 查完整答案。'
            'get 传 id，search 传 query_text，import_progress 传 task_id（需知识库写权限）。',
        const {
          'base_id': id,
          'id': entryId,
          'page': JsonInteger(minimum: 1, maximum: 1000000),
          'keyword': JsonString(maxLength: 512),
          'query_text': JsonString(minLength: 1, maxLength: 2000),
          'vector_threshold': JsonNumber(minimum: 0, maximum: 1),
          'match_count': JsonInteger(minimum: 1, maximum: 50),
          'task_id': id,
        },
        _faqReads,
        _faqRead,
        required: target,
        readOnly: true,
      ),
      _actionTool(
        'knowledge_faq_manage',
        '创建或更新 FAQ 传完整 entry，更新另传 id。批量操作传 ids（至多 50），tag 另传 tag_id。'
            'import 追加导入：传 entries 或 system_action.pick_file 选择的 JSON/CSV source_handle，最多 1 MiB、1000 条。',
        const {
          'base_id': id,
          'id': entryId,
          'ids': JsonArray(items: entryId, minItems: 1, maxItems: 50),
          'tag_id': tag,
          'entry': JsonObject(
            properties: {..._faqFields, 'tag_id': tag},
            required: ['standard_question', 'answers'],
            additionalProperties: false,
          ),
          'entries': JsonArray(
            items: JsonObject(
              properties: {..._faqFields, 'tag_name': JsonString()},
              required: ['standard_question', 'answers'],
              additionalProperties: false,
            ),
            minItems: 1,
            maxItems: 1000,
          ),
          'source_handle': id,
        },
        _faqWrites,
        _faqWrite,
        required: target,
      ),
      _actionTool(
        'knowledge_download',
        '保存到 system_action.pick_directory 授权的目录（最多 50 MiB，不覆盖）。'
            'faq_export 传 format；download_document 传 document_id，可传原文件名 name；'
            'gallery_image 传 gallery 返回的 document_id 和图片 id（image_id）。',
        const {
          'base_id': id,
          'destination_handle': id,
          'document_id': id,
          'image_id': id,
          'format': JsonString(enumValues: ['json', 'csv']),
          'name': JsonString(minLength: 1, maxLength: 180),
        },
        ['faq_export', 'download_document', 'gallery_image'],
        _knowledgeDownload,
        required: const [...target, 'destination_handle'],
      ),
    ];
  }

  Future<CallToolResult> _faqRead(Map<String, dynamic> args) {
    final action = _requiredString(args, 'action');
    _requiredString(args, 'base_id');
    if (!_faqReads.contains(action)) throw const FormatException('未知 FAQ 查询');
    if (action == 'get' && args['id'] is! int) {
      throw const FormatException('需要条目 id');
    }
    if (action == 'search') _requiredString(args, 'query_text');
    // Cloud exposes this GET-equivalent operation only under faq_write.
    // Never forward a caller-supplied operation to that route.
    if (action == 'import_progress') {
      return _knowledge('faq_write', {
        'workspace_id': args['workspace_id'],
        'base_id': args['base_id'],
        'operation': 'import_progress',
        'task_id': _requiredString(args, 'task_id'),
      });
    }
    return _knowledge('faq_read', {...args, 'operation': action});
  }

  Future<CallToolResult> _faqWrite(Map<String, dynamic> args) async {
    final action = _requiredString(args, 'action');
    if (!_faqWrites.contains(action)) throw const FormatException('未知 FAQ 操作');
    final payload = <String, dynamic>{
      'workspace_id': _requiredString(args, 'workspace_id'),
      'base_id': _requiredString(args, 'base_id'),
      'action': action,
      'operation': action,
    };
    switch (action) {
      case 'create' || 'update':
        if (action == 'update') {
          if (args['id'] is! int) throw const FormatException('需要条目 id');
          payload['id'] = args['id'];
        }
        final entry = _object(args, 'entry');
        _checkFaqEntry(entry);
        payload['entry'] = entry;
      case 'import':
        if (args.containsKey('entries') == args.containsKey('source_handle')) {
          throw const FormatException('请提供 entries 或 source_handle 二者之一');
        }
        if (args.containsKey('source_handle')) {
          return _importFaqFile(
              payload, _requiredString(args, 'source_handle'));
        }
        final entries = args['entries'] as List;
        for (final entry in entries) {
          _checkFaqEntry(entry as Map);
        }
        payload['entries'] = entries;
      default:
        final ids = args['ids'];
        if (ids is! List ||
            ids.isEmpty ||
            ids.length > 50 ||
            ids.any((id) => id is! int || id <= 0) ||
            ids.toSet().length != ids.length) {
          throw const FormatException('需要 1 到 50 个不同的正整数 ids');
        }
        payload['ids'] = ids;
        if (action == 'tag') {
          if (args['tag_id'] is! int) throw const FormatException('需要 tag_id');
          payload['tag_id'] = args['tag_id'];
        }
    }
    return _approvedKnowledge('knowledge_faq_manage', 'faq_write', payload);
  }

  void _checkFaqEntry(Map entry) {
    final question = entry['standard_question'];
    final answers = entry['answers'];
    if (question is! String ||
        question.trim().isEmpty ||
        answers is! List ||
        !answers.any((v) => v is String && v.trim().isNotEmpty)) {
      throw const FormatException('FAQ 需要标准问及至少一个非空答案');
    }
  }

  Future<CallToolResult> _importFaqFile(
    Map<String, dynamic> payload,
    String handle,
  ) async {
    final check = await _validateWorkspace(payload['workspace_id'] as String);
    if (check != null) return check;
    final account = await cloudAccount();
    try {
      final path = await _resolveGrant(handle, 'file');
      final extension = paths.extension(path).toLowerCase();
      if (!const {'.csv', '.json'}.contains(extension)) {
        throw const FormatException('请选择 CSV 或 JSON 文件');
      }
      if (!await _confirm('knowledge_faq_manage', {
        ...payload,
        '导入文件': paths.basename(path),
      })) {
        return _error('permission_denied', '未批准导入 FAQ。');
      }
      await _resolveGrant(handle, 'file');
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const FormatException('请重新选择普通文件');
      }
      const limit = 1024 * 1024;
      final file = File(path);
      final size = await file.length();
      if (size == 0 || size > limit) {
        throw const FormatException('文件为空或超过 1 MiB');
      }
      final text = await utf8.decoder.bind(file.openRead(0, size)).join();
      if (extension == '.csv') {
        payload['csv'] = text;
      } else {
        final rows = jsonDecode(text);
        if (rows is! List ||
            rows.isEmpty ||
            rows.length > 1000 ||
            rows.any((row) => row is! Map)) {
          throw const FormatException('需要 1 至 1000 条 FAQ');
        }
        for (final row in rows.cast<Map>()) {
          _checkFaqEntry(row);
        }
        payload['entries'] = rows;
      }
      await _resolveGrant(handle, 'file');
    } on FileSystemException {
      return _error('file_unavailable', '无法读取所选文件。');
    } on FormatException {
      return _error(
          'invalid_params', '请选择有效的 UTF-8 CSV 或 JSON FAQ 文件（最多 1 MiB、1000 条）。');
    }
    return _knowledge('faq_write', payload, expectedAccount: account);
  }

  CallToolResult _faqResult(Map<String, dynamic> response, String operation) {
    final data = response['data'];
    if (data is Map &&
        (operation == 'import_progress' || operation == 'import')) {
      // Import errors may include upstream paths and signed download URLs.
      const progress = {
        'task_id',
        'status',
        'progress',
        'total',
        'processed',
        'success_count',
        'failed_count',
        'partial_failed_count',
        'skipped_count',
        'merged_count',
        'added_count',
      };
      data.removeWhere((key, _) => !progress.contains(key));
    }
    if (data is Map && const {'list', 'tags', 'search'}.contains(operation)) {
      final key = operation == 'search' ? 'results' : 'data';
      final rows = data[key];
      if (rows is List) {
        const summary = {
          'id',
          'seq_id',
          'name',
          'standard_question',
          'tag_id',
          'tag_name',
          'is_enabled',
          'is_recommended',
          'updated_at',
          'matched_question',
          'score',
          'match_type',
        };
        if (rows.length > 50) rows.length = 50;
        for (final row in rows.whereType<Map>()) {
          row.removeWhere((field, _) => !summary.contains(field));
          for (final field in ['standard_question', 'matched_question']) {
            final text = row[field];
            if (text is String && text.length > 512) {
              row[field] = '${text.substring(0, _textBoundary(text, 512))}…';
            }
          }
        }
      }
    }
    return _ok(response);
  }

  Future<KnowledgeBaseService> _knowledgeService({http.Client? client}) async {
    final identity = await _grantIdentity();
    final account = await cloudAccount();
    return KnowledgeBaseService(() async {
      final current = await cloudAccount();
      if (current.userId != account.userId ||
          current.baseUrl != account.baseUrl ||
          identity != await _grantIdentity() ||
          !_executionIsActive()) {
        throw const KnowledgeBaseException(401);
      }
      return (current.baseUrl, current.accessToken);
    }, client: client);
  }

  Future<CallToolResult> _knowledgeDownload(Map<String, dynamic> args) async {
    final workspace = _requiredString(args, 'workspace_id');
    final baseId = _requiredString(args, 'base_id');
    final check = await _validateWorkspace(workspace);
    if (check != null) return check;
    final action = _requiredString(args, 'action');
    final handle = _requiredString(args, 'destination_handle');
    final name = args['name'] as String?;
    if (name != null &&
        (action != 'download_document' ||
            RegExp(r'[\\/:*?"<>|\x00-\x1f]').hasMatch(name) ||
            !FileLibraryService.isExtensionAllowed(paths.extension(name)))) {
      throw const FormatException('仅下载原文档可指定名称，请使用普通文件名和支持的扩展名');
    }
    final format = args['format'];
    if (action == 'faq_export') {
      if (format != 'csv' && format != 'json') {
        throw const FormatException('需要 csv 或 json 格式');
      }
    } else if (action == 'download_document' || action == 'gallery_image') {
      _requiredString(args, 'document_id');
      if (action == 'gallery_image') _requiredString(args, 'image_id');
    } else {
      throw const FormatException('未知知识库下载操作');
    }
    final client = _KnowledgeDownloadClient();
    final service = await _knowledgeService(client: client);
    try {
      await _resolveGrant(handle, 'directory');
      if (!await _confirm('knowledge_download', args)) {
        return _error('permission_denied', '未批准下载。');
      }
      final bases = await service.bases(workspaceId: workspace);
      final base = bases.where((b) => b.id == baseId).firstOrNull;
      if (base == null ||
          !base.ready ||
          action == 'faq_export' && (!base.isFaq || !base.canWrite)) {
        return _error('permission_denied', '目标知识库不可用或无权导出。');
      }
      await _resolveGrant(handle, 'directory');
      final Uint8List bytes;
      final String filename;
      final id = const Uuid().v4();
      switch (action) {
        case 'faq_export':
          bytes = await service.exportFaq(base, format as String);
          filename = 'faq_$id.$format';
        case 'gallery_image':
          bytes = await service.galleryImage(
            base,
            args['document_id'] as String,
            args['image_id'] as String,
          );
          final extension = switch (client.contentType) {
            'image/jpeg' => 'jpg',
            'image/png' => 'png',
            'image/webp' => 'webp',
            'image/gif' => 'gif',
            'image/bmp' => 'bmp',
            _ => throw const KnowledgeBaseException(415),
          };
          filename = 'image_$id.$extension';
        default:
          bytes = await service.downloadDocument(
              base, args['document_id'] as String);
          filename = 'document_$id.bin';
      }
      final file = await _outputFile(args, filename);
      await service.credentials();
      await file.create(exclusive: true);
      try {
        await file.writeAsBytes(bytes, flush: true);
      } on FileSystemException {
        await file.delete();
        rethrow;
      }
      return _ok(
          {'exported': paths.basename(file.path), 'bytes': bytes.length});
    } on KnowledgeBaseException catch (error) {
      return _error('download_failed', '知识库下载失败（HTTP ${error.status}）。');
    } on FileSystemException {
      return _error('file_unavailable', '无法写入所选目录。');
    } finally {
      service.close();
    }
  }
}

// KnowledgeBaseService buffers the response. Bound chunked responses as well
// as responses with a declared length, before they reach that buffer.
class _KnowledgeDownloadClient extends http.BaseClient {
  late final _client = http.Client();
  String? contentType;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    request.followRedirects = false;
    final response = await _client.send(request);
    contentType = response.headers['content-type']?.split(';').first;
    const limit = 50 * 1024 * 1024;
    if ((response.contentLength ?? 0) > limit) {
      throw const KnowledgeBaseException(413);
    }
    var size = 0;
    return http.StreamedResponse(
      response.stream.map((chunk) {
        size += chunk.length;
        if (size > limit) throw const KnowledgeBaseException(413);
        return chunk;
      }),
      response.statusCode,
      headers: response.headers,
    );
  }

  @override
  void close() => _client.close();
}
