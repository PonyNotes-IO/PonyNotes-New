part of 'mcp_tools.dart';

extension _McpArtifactTools on McpTools {
  List<McpToolSpec> get _artifactSpecs {
    const selector = {
      'conversation_id': JsonString(),
      'message_id': JsonString(),
      'artifact_index': JsonInteger(minimum: 0),
    };
    return [
      _actionTool(
        'read_agent_artifacts',
        '全部产物：合并本地与云端。mine 为私有会话，members 为协作会话。用 conversation_id、message_id、artifact_index 读取详情、来源或文本预览；二进制文件可在客户端打开预览。',
        {
          ...selector,
          'scope': const JsonString(enumValues: ['all', 'mine', 'members']),
          'member': const JsonString(),
          'query': const JsonString(),
          'kind': JsonString(
              enumValues: LibraryFileKind.values.map((k) => k.name).toList()),
          'offset': const JsonInteger(minimum: 0),
          'limit': const JsonInteger(minimum: 1, maximum: 100),
        },
        [
          'list_artifacts',
          'get_artifact',
          'get_artifact_source',
          'preview_artifact'
        ],
        (args) => _artifactAction('read_agent_artifacts', args),
        readOnly: true,
      ),
      _actionTool(
        'manage_agent_artifacts',
        '经用户确认打开产物来源、在客户端预览、另存到 destination_handle 授权目录，或将自己的本地产物同步到云端。',
        {
          ...selector,
          'destination_handle': const JsonString(),
          'name': const JsonString(),
        },
        [
          'save_artifact_as',
          'sync_artifact',
          'open_artifact_source',
          'open_artifact_preview'
        ],
        (args) => _artifactAction('manage_agent_artifacts', args),
        required: ['workspace_id', 'action', ...selector.keys],
      ),
    ];
  }

  Future<CallToolResult> _artifactAction(
      String tool, Map<String, dynamic> args) async {
    final workspace = _requiredString(args, 'workspace_id');
    final clearance = AgentController.accountClearance.value;
    final check = await _validateWorkspace(workspace);
    if (check != null) return check;
    final service = AgentService(account: cloudAccount);
    try {
      final identity = await service.identity(workspace);
      Future<void> ensureActive() async {
        await service.accountFor(workspace, identity);
        if (await _validateWorkspace(workspace) != null ||
            clearance != AgentController.accountClearance.value ||
            !_executionIsActive()) {
          throw StateError('账号或工作区已切换');
        }
      }

      final action = args['action'];
      final record = args['record'];
      if (tool == 'agent_artifacts' && record == null) {
        return await _sessionArtifacts(
            args, service, workspace, identity, ensureActive);
      }
      if (record != null && args['action'] != 'save_agent_artifact') {
        return _error('invalid_params', '只有保存会话产物时可提供 record。');
      }
      final storage = AgentArtifacts();
      final local = await storage.list(identity,
          documentId: args['conversation_id'] as String?);
      List<dynamic>? remote;
      try {
        remote = await service.cloudArtifacts(workspace, identity);
      } catch (error) {
        if (!isTransientAgentError(error)) rethrow;
      }
      final items = await storage.merge(identity, local, remote);
      await ensureActive();
      if (action == 'list_artifacts') {
        final query = (args['query'] as String? ?? '').trim().toLowerCase();
        final scope = args['scope'];
        final kind = args['kind'];
        final matches = items.where((item) =>
            (args['conversation_id'] == null ||
                item.document == args['conversation_id']) &&
            (scope != 'mine' || !item.shared) &&
            (scope != 'members' || item.shared) &&
            (args['member'] == null || item.member == args['member']) &&
            (kind == null ||
                kind == 'all' ||
                libraryFileKind(item.name).name == kind) &&
            (query.isEmpty ||
                '${item.name} ${item.documentName} ${item.member}'
                    .toLowerCase()
                    .contains(query)));
        return _ok({
          'cloud_available': remote != null,
          ..._artifactPage(args, matches.map(_artifactDetails)),
        });
      }
      final document = _requiredString(args, 'conversation_id');
      final message = record == null
          ? _requiredString(args, 'message_id')
          : record['message_id'];
      final index = record == null ? args['artifact_index'] : record['index'];
      if (message is! String || message.isEmpty || index is! int || index < 0) {
        return _error('invalid_params', '请指定产物消息 ID 和索引。');
      }
      final item = items.firstWhereOrNull((f) =>
          f.document == document && f.message == message && f.index == index);
      if (item == null || item.identity != identity) {
        return _error('not_found', '当前工作区没有可访问的产物。');
      }
      final details = _artifactDetails(item);
      if (action == 'get_artifact') return _ok(details);
      if (action == 'get_artifact_source') return _ok(_artifactSource(item));
      if (tool == 'read_agent_artifacts' && action != 'preview_artifact') {
        return _error('permission_denied', '只读工具不允许操作产物。');
      }
      final sync = action == 'sync_artifact' || action == 'save_agent_artifact';
      if (sync) {
        if (remote == null || item.shared || !item.mine || !item.cached) {
          return _error('permission_denied', '仅可在云端可用时同步自己的私有本地产物。');
        }
      }
      if (tool != 'read_agent_artifacts') {
        if (!await _confirm(tool, {
          for (final entry in args.entries)
            if (entry.key != 'record') entry.key: entry.value,
          'artifact': details,
        })) {
          return _error('permission_denied', '用户未批准产物操作。');
        }
        await ensureActive();
      }
      if (sync) {
        if (item.independent) {
          final access = await _requireWriteAccess(workspace);
          if (access != null) return access;
        } else {
          await _scopedView(workspace, document, write: true);
        }
        await ensureActive();
        final url =
            await service.syncArtifact(workspace, identity, item, storage);
        await ensureActive();
        AgentController.forWorkspaceConversation(workspace, document)
            ?.updateArtifactCloudLink(item, url);
        return _ok({'synced': true, ..._artifactSource(item)});
      }
      if (action == 'open_artifact_source') {
        final view =
            item.independent ? null : await _scopedView(workspace, document);
        await ensureActive();
        final context = AppGlobals.rootNavKey.currentContext;
        if (context == null || !context.mounted)
          return _error('unavailable', '客户端窗口不可用。');
        if (view == null) {
          openIndependentAiConversation(context, document);
        } else if (PlatformInfo.isDesktopOrTablet) {
          getIt<TabsBloc>().openTab(view);
        } else {
          openCreatedAiDocument(context, view.id, view.name);
        }
        return _ok({'opened': true, ..._artifactSource(item)});
      }
      final ext = paths.extension(item.name).toLowerCase();
      final rich = artifactOfficeExtensions.contains(ext) ||
          artifactHtmlExtensions.contains(ext);
      if (action == 'preview_artifact' &&
          !rich &&
          !artifactTextExtensions.contains(ext) &&
          ext != '.svg') {
        return _error(
            'binary_artifact', '请使用 open_artifact_preview 在客户端预览此文件。');
      }
      if (action == 'preview_artifact') {
        if (!item.cached && item.size > officePreviewLimit) {
          return _error('too_large', '云端文件过大，请在客户端预览。');
        }
        // A read-only preview must not persist a new local artifact or restore a deleted one.
        final temp = item.cached
            ? null
            : await Directory.systemTemp.createTemp('artifact-');
        try {
          final file =
              temp == null ? item.file : File(paths.join(temp.path, 'preview'));
          if (temp != null) {
            await service.downloadCloudArtifact(
                identity, workspace, item.cloudUrl!, file);
            if (await file.length() != item.size)
              return _error('file_error', '文件下载不完整。');
          }
          final text = rich
              ? await readArtifactRich(file, ext)
              : await readArtifactText(file);
          await ensureActive();
          return _ok({
            'format': rich ? 'html' : 'text',
            'preview': text.substring(0, min(16000, text.length)),
            'truncated': text.length > 16000,
          });
        } finally {
          await temp?.delete(recursive: true);
        }
      }
      if (!item.cached) {
        final saved = await storage.save(
          identity: identity,
          document: document,
          message: message,
          artifact: item.metadata,
          documentName: item.documentName,
          independent: item.independent,
          download: (file) => service.downloadCloudArtifact(
              identity, workspace, item.cloudUrl!, file),
        );
        if (saved == null) return _error('not_found', '产物已删除，请刷新。');
        await ensureActive();
      }
      if (action == 'save_artifact_as') {
        return await _saveArtifactAs(args, item.name, ensureActive,
            (target) async {
          await item.file.openRead().pipe(target.openWrite());
        });
      }
      if (action == 'open_artifact_preview') {
        final context = AppGlobals.rootNavKey.currentContext;
        if (context == null || !context.mounted)
          return _error('unavailable', '客户端窗口不可用。');
        unawaited(showDialog<void>(
          context: context,
          builder: (context) => Dialog(
            child: ValueListenableBuilder<int>(
              valueListenable: AgentController.accountClearance,
              builder: (context, value, _) => value == clearance
                  ? AgentArtifactPreview(
                      artifact: item, onClose: () => Navigator.pop(context))
                  : const Text('账号已切换，请关闭预览。'),
            ),
          ),
        ));
        return _ok({'opened': true});
      }
      return _error('invalid_params', '未知产物操作。');
    } on AgentRequestError catch (error) {
      return _error(
          error.statusCode == 403 ? 'permission_denied' : 'cloud_error',
          '云端产物请求失败。');
    } on FileSystemException {
      return _error('file_error', '无法读取或保存产物，请检查文件与授权目录。');
    } on StateError {
      return _error('permission_denied', '请检查当前账号、工作区及产物访问授权。');
    } on FormatException {
      return _error('invalid_params', '产物参数或文件格式无效。');
    } on Exception {
      return _error('artifact_error', '产物操作失败，请检查文件和网络连接。');
    }
  }

  Map<String, dynamic> _artifactSource(AgentArtifact item) => {
        'conversation_id': item.document,
        'conversation_name': item.documentName,
        'source_type': item.independent ? 'conversation' : 'document',
        'message_id': item.message,
        'artifact_index': item.index,
      };

  Map<String, dynamic> _artifactDetails(AgentArtifact item) => {
        ..._artifactSource(item),
        'file_name': paths.windows.basename(item.name),
        'file_size': item.size,
        'created_at': item.createdAt.toUtc().toIso8601String(),
        'kind': libraryFileKind(item.name).name,
        'cached': item.cached,
        'synced': item.cloudUrl != null,
        'shared': item.shared,
        'mine': item.mine,
        'member': item.member,
      };

  Map<String, dynamic> _artifactPage(
      Map<String, dynamic> args, Iterable<Map<String, dynamic>> items) {
    final offset = _intArg(args, 'offset', 0, 0, 0x7fffffff);
    final limit = _intArg(args, 'limit', 30, 1, 100);
    final page = items.skip(offset).take(limit + 1).toList();
    final more = page.length > limit;
    if (more) page.removeLast();
    return {'items': page, if (more) 'next_offset': offset + limit};
  }

  Future<CallToolResult> _saveArtifactAs(
    Map<String, dynamic> args,
    String defaultName,
    Future<void> Function() ensureActive,
    Future<void> Function(File) write,
  ) async {
    final target = await _outputFile(args, defaultName);
    final name = paths.basename(target.path);
    await ensureActive();
    await target.create(exclusive: true);
    try {
      await write(target);
      await ensureActive();
      return _ok({'saved': name});
    } catch (_) {
      if (await target.exists()) await target.delete();
      rethrow;
    }
  }
}
