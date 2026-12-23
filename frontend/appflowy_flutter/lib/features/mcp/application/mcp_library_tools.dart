part of 'mcp_tools.dart';

extension _McpLibraryTools on McpTools {
  List<McpToolSpec> get _librarySpecs => [
        _actionTool(
          'cloud_library',
          '仅查询本人拥有的当前云工作区。list 按文件名或来源搜索并按类型、字节数筛选；usage 返回可见文件统计和账号级订阅用量。metadata、local_copy、preview 需提供 list 的 file_id；预览最多读取前 64 KiB。',
          {
            'file_id': const JsonString(),
            'query': const JsonString(),
            'type': const JsonString(enumValues: [
              'all',
              'document',
              'pdf',
              'image',
              'media',
              'spreadsheet',
              'archive',
              'data',
              'other',
            ]),
            'min_bytes': const JsonInteger(minimum: 0),
            'max_bytes': const JsonInteger(minimum: 0),
            'offset': const JsonInteger(minimum: 0),
            'limit': const JsonInteger(minimum: 1, maximum: 100),
          },
          ['list', 'usage', 'metadata', 'local_copy', 'preview'],
          (args) => _cloudLibrary(args, download: false),
          readOnly: true,
        ),
        _actionTool(
          'download_cloud_library_file',
          '经用户确认，将本人拥有的当前云工作区文件下载到 system_action 选择的目录，不覆盖已有文件。',
          {
            'file_id': const JsonString(),
            'destination_handle': const JsonString(),
          },
          [],
          (args) => _cloudLibrary(args, download: true),
          required: const ['workspace_id', 'file_id', 'destination_handle'],
        ),
      ];

  String _libraryType(String name) {
    final ext = paths.extension(name).toLowerCase();
    if (ext == '.pdf') return 'pdf';
    if (const {
      '.zip',
      '.7z',
      '.rar',
      '.tar',
      '.gz',
      '.bz2',
      '.xz',
      '.tgz',
      '.zst',
    }.contains(ext)) return 'archive';
    return switch (libraryFileKind(name).name) {
      'slides' || 'web' => 'document',
      'audio' || 'video' => 'media',
      final kind => kind,
    };
  }

  String _libraryName(CloudFile file) {
    final name = file.name.replaceAll('\\', '/');
    final uri = name.contains('://') ? Uri.tryParse(name) : null;
    return paths.basename(uri?.path ?? name);
  }

  String _libraryLabel(String value) =>
      value.length <= 512 ? value : '${value.substring(0, 512)}…';

  Map<String, dynamic> _librarySummary(CloudFile file) {
    final name = _libraryName(file);
    return {
      'file_id': file.opaqueId,
      'name': _libraryLabel(name),
      'type': _libraryType(name),
      'size_bytes': file.size,
      'source': file.isArtifact ? 'agent_artifact' : 'attachment',
      if (file.pageId != null) 'page_id': file.pageId,
      if (file.conversationId != null) 'conversation_id': file.conversationId,
      if (file.messageId != null) 'message_id': file.messageId,
      if (file.artifactIndex != null) 'artifact_index': file.artifactIndex,
      'location': _libraryLabel(file.location),
      'modified_at': file.modified?.toUtc().toIso8601String(),
    };
  }

  Future<CallToolResult> _cloudLibrary(
    Map<String, dynamic> args, {
    required bool download,
  }) async {
    final workspace = _requiredString(args, 'workspace_id');
    final check = await _validateWorkspace(workspace);
    if (check != null) return check;
    final action = download ? 'download' : _requiredString(args, 'action');
    if (!download &&
        !const {
          'list',
          'usage',
          'metadata',
          'local_copy',
          'preview',
        }.contains(action)) {
      return _error('invalid_arguments', '无效的云资料库操作。');
    }
    final id = action == 'list' || action == 'usage'
        ? null
        : _requiredString(args, 'file_id');
    final profile = await _currentProfile();
    if (profile == null || profile.workspaceType == WorkspaceTypePB.LocalW) {
      return _error('permission_denied', '请先打开当前账号的云工作区。');
    }
    String? server;
    Future<AgentCloudAccount> account() async {
      final current = await cloudAccount();
      server ??= current.baseUrl;
      if (current.baseUrl != server ||
          current.userId != profile.id.toString() ||
          (await _currentWorkspace())?.id != workspace ||
          !_executionIsActive()) {
        throw StateError('账号、工作区或授权已变更');
      }
      return current;
    }

    final service = CloudLibraryService(account: account);
    try {
      final library = await service.load(workspaceId: workspace);
      if (!library.workspaces.containsKey(workspace)) {
        return _error('permission_denied', '只能访问本人拥有的当前云工作区。');
      }
      final scope = {
        'workspace_id': workspace,
        'incomplete': library.incomplete,
      };
      if (action == 'usage') {
        return _ok({
          ...scope,
          'visible_files': library.files.length,
          'visible_bytes': library.files.fold<int>(0, (n, f) => n + f.size),
          'account_used_bytes': library.usedBytes,
          'account_total_bytes': library.totalBytes,
        });
      }
      if (action == 'list') {
        final query = (_stringArg(args, 'query') ?? '').trim().toLowerCase();
        final type = _stringArg(args, 'type') ?? 'all';
        final minBytes = args['min_bytes'] as int? ?? 0;
        final maxBytes = args['max_bytes'] as int?;
        if (minBytes < 0 || maxBytes != null && maxBytes < minBytes) {
          return _error('invalid_arguments', '文件大小范围无效。');
        }
        final offset = _intArg(args, 'offset', 0, 0, 0x7fffffff);
        final limit = _intArg(args, 'limit', 50, 1, 100);
        final page = <Map<String, dynamic>>[];
        var total = 0;
        for (final file in library.files) {
          if (file.size < minBytes ||
              maxBytes != null && file.size > maxBytes) {
            continue;
          }
          final name = _libraryName(file);
          if (type != 'all' && type != _libraryType(name)) continue;
          if (query.isNotEmpty &&
              !name.toLowerCase().contains(query) &&
              !file.location.toLowerCase().contains(query)) continue;
          if (total >= offset && page.length < limit) {
            page.add(_librarySummary(file));
          }
          total++;
        }
        return _ok({...scope, 'total': total, 'files': page});
      }
      final file = library.files.firstWhereOrNull((f) => f.opaqueId == id);
      if (file == null) return _error('not_found', '当前云资料库中没有此文件。');
      if (download) return await _downloadLibraryFile(service, file, args);
      final mime = lookupMimeType(_libraryName(file));
      final result = <String, dynamic>{
        ...scope,
        ..._librarySummary(file),
        'mime_type': mime,
        'created_at': file.createdAt?.toUtc().toIso8601String(),
        'locked': file.locked,
        if (file.user != null) 'author': _libraryLabel(file.user!.name),
      };
      if (action == 'preview') {
        const limit = 64 * 1024;
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in service.openRead(file)) {
          final remaining = limit - bytes.length;
          bytes.add(
              chunk.length > remaining ? chunk.sublist(0, remaining) : chunk);
          if (bytes.length == limit && file.size > limit) break;
        }
        final data = bytes.takeBytes();
        final text = mime?.startsWith('text/') == true ||
            mime == 'application/json' ||
            mime == 'application/xml';
        result.addAll({
          'truncated': file.size > data.length,
          'encoding': text ? 'utf-8' : 'base64',
          'preview': text
              ? utf8.decode(data, allowMalformed: true)
              : base64Encode(data),
        });
      } else {
        result['has_local_copy'] = await service.hasLocalCopy(file);
      }
      await account();
      return _ok(result);
    } on StateError {
      return _error('permission_denied', '账号、工作区或授权已变更，请重新获取资料库。');
    } on Exception {
      return _error('cloud_library_error', '云资料库操作未完成，请检查网络和文件状态。');
    } finally {
      service.close();
    }
  }

  Future<CallToolResult> _downloadLibraryFile(
    CloudLibraryService service,
    CloudFile file,
    Map<String, dynamic> args,
  ) async {
    final name = _libraryName(file);
    if (name != file.name) {
      return _error('invalid_arguments', '云文件名不适合直接保存。');
    }
    final handle = _requiredString(args, 'destination_handle');
    File target;
    try {
      target = await _outputFile(args, name);
    } on FormatException {
      return _error('invalid_arguments', '云文件名不适合直接保存。');
    } on StateError {
      return _error('conflict', '输出目录授权已失效或文件已存在。');
    }
    if (!await _confirm('download_cloud_library_file', {
      'workspace_id': file.workspaceId,
      ..._librarySummary(file),
    })) {
      return _error('permission_denied', '未批准下载文件。');
    }
    await _resolveGrant(handle, 'directory');
    await target.create(exclusive: true);
    var complete = false;
    try {
      final sink = target.openWrite();
      try {
        await sink.addStream(service.openRead(file).map((chunk) {
          if (!_executionIsActive()) throw StateError('授权已撤销');
          return chunk;
        }));
      } finally {
        await sink.close();
      }
      await service.rememberLocalCopy(file, target.path);
      complete = true;
      return _ok(
          {'saved': name, 'file_id': file.opaqueId, 'size_bytes': file.size});
    } finally {
      if (!complete && await target.exists()) await target.delete();
    }
  }
}
