part of 'mcp_tools.dart';

extension McpProductResults on McpTools {
  CallToolResult localAIStatusResult(LocalAIPB state) => _ok({
        'data': {
          'enabled': state.enabled,
          'isReady': state.isReady,
          if (state.hasLackOfResource())
            'lackOfResource': state.lackOfResource.toProto3Json(),
        },
      });

  CallToolResult localAISettingsResult(LocalAISettingPB settings) => _ok({
        'data': {
          'configured': settings.serverUrl.trim().isNotEmpty &&
              (settings.globalChatModel.trim().isNotEmpty ||
                  settings.embeddingModelName.trim().isNotEmpty),
          'serverUrl': settings.serverUrl,
          'globalChatModel': settings.globalChatModel,
          'embeddingModelName': settings.embeddingModelName,
          'hasApiKey': settings.apiKey.isNotEmpty,
        },
      });

  CallToolResult chatHistoryResult(ChatMessageListPB page) => _ok({
        'data': {
          'messages': [for (final item in page.messages) item.toProto3Json()],
          'hasMore': page.hasMore,
          // The native cache uses zero for an unknown total.
          if (page.total > Int64.ZERO) 'total': page.total.toString(),
        },
      });

  CallToolResult chatSettingsResult(ChatSettingsPB settings) => _ok({
        'data': {'ragIds': settings.ragIds},
      });

  CallToolResult pageAccessResult(RepeatedSharedUserPB users) => _ok({
        'data': {
          'items': [
            for (final user in users.items)
              {
                'userId': user.userId,
                'name': user.name,
                'email': user.email,
                'role': user.role.name,
                'accessLevel': user.accessLevel.name,
                'avatarUrl': user.avatarUrl,
              },
          ],
        },
      });

  CallToolResult invitationsResult(RepeatedWorkspaceInvitationPB invitations) =>
      _ok({
        'data': {
          'items': [for (final item in invitations.items) item.toProto3Json()],
        },
      });
}

extension _McpNativeProductTools on McpTools {
  List<McpToolSpec> get _nativeProductSpecs => [
        _nativeTool('local_ai_control', '查询本地AI运行状态/配置并启停、重启或修改配置。', {
          'status': _NativeAction<UserWorkspaceIdPB>(
            UserWorkspaceIdPB.create,
            (p) async => localAIStatusResult(
              await AIEventGetLocalAIState().send().getOrThrow(),
            ),
            readOnly: true,
          ),
          'settings': _NativeAction<UserWorkspaceIdPB>(
            UserWorkspaceIdPB.create,
            (p) async => localAISettingsResult(
              await AIEventGetLocalAISetting().send().getOrThrow(),
            ),
            readOnly: true,
          ),
          'toggle': _NativeAction<UserWorkspaceIdPB>(
            UserWorkspaceIdPB.create,
            (p) async => localAIStatusResult(
              await AIEventToggleLocalAI().send().getOrThrow(),
            ),
            confirm: true,
          ),
          'restart': _NativeAction<UserWorkspaceIdPB>(
            UserWorkspaceIdPB.create,
            (p) async => AIEventRestartLocalAI().send().getOrThrow(),
            confirm: true,
          ),
          'configure': _NativeAction<LocalAISettingPB>(
            LocalAISettingPB.create,
            (p) async => AIEventUpdateLocalAISetting(p).send().getOrThrow(),
            confirm: true,
          ),
        }),
        _withActions(
          _nativeTool('ai_chat_action', '读取本地聊天历史（request.chatId，limit 默认 50，云端消息异步同步）、生成回答、停止生成、读取相关问题或修改聊天设置。get_settings 请用 request.value 或 chat_id 指定聊天页面。', {
            'previous_messages': _NativeAction<LoadPrevChatMessagePB>(
              LoadPrevChatMessagePB.create,
              (p) async {
                p.limit = _chatHistoryLimit(p.limit);
                return chatHistoryResult(
                  await AIEventLoadPrevMessage(p).send().getOrThrow(),
                );
              },
              readOnly: true,
            ),
            'next_messages': _NativeAction<LoadNextChatMessagePB>(
              LoadNextChatMessagePB.create,
              (p) async {
                p.limit = _chatHistoryLimit(p.limit);
                return chatHistoryResult(
                  await AIEventLoadNextMessage(p).send().getOrThrow(),
                );
              },
              readOnly: true,
            ),
            'stop': _NativeAction<StopStreamPB>(
              StopStreamPB.create,
              _stopChatAction,
            ),
            'related_questions': _NativeAction<ChatMessageIdPB>(
              ChatMessageIdPB.create,
              (p) async => AIEventGetRelatedQuestion(p).send().getOrThrow(),
              readOnly: true,
            ),
            'get_settings': _NativeAction<ChatId>(
              ChatId.create,
              (p) async => chatSettingsResult(
                await AIEventGetChatSettings(p).send().getOrThrow(),
              ),
              readOnly: true,
            ),
            'update_settings': _NativeAction<UpdateChatSettingsPB>(
              UpdateChatSettingsPB.create,
              (p) async => AIEventUpdateChatSettings(p).send().getOrThrow(),
            ),
          }),
          {
            'chat_id': const JsonString(),
            'text': const JsonString(),
            'answer_message_id': const JsonString(),
            'task_id': const JsonString(),
          },
          ['send', 'regenerate', 'read_stream'],
          _safeChatAction,
        ),
        _withActions(
          _nativeTool('page_sharing', '读取、修改页面成员与权限、管理分享链接及访问申请。', {
            'get_page_access': _NativeAction<GetSharedUsersPayloadPB>(
              GetSharedUsersPayloadPB.create,
              (p) async => pageAccessResult(
                await FolderEventGetSharedUsers(p).send().getOrThrow(),
              ),
              readOnly: true,
            ),
            'invite_page_member': _NativeAction<SharePageWithUserPayloadPB>(
              SharePageWithUserPayloadPB.create,
              (p) async => FolderEventSharePageWithUser(p).send().getOrThrow(),
              owner: true,
              confirm: true,
            ),
            'revoke_page_access':
                _NativeAction<RemoveUserFromSharedPagePayloadPB>(
              RemoveUserFromSharedPagePayloadPB.create,
              (p) async =>
                  FolderEventRemoveUserFromSharedPage(p).send().getOrThrow(),
              owner: true,
              confirm: true,
            ),
          }),
          {
            'page_id': const JsonString(),
            'user_id': const JsonString(),
            'access_level': const JsonInteger(minimum: 1, maximum: 4),
            'operation': const JsonString(),
            'request_id': const JsonString(),
            'decision': const JsonBoolean(),
          },
          [
            'update_page_member',
            'create_page_share_link',
            'request_resource_access',
            'manage_access_requests',
          ],
          _sharingCloud,
        ),
        _withActions(
          _nativeTool('site_publishing', '发布、取消发布、读取发布信息、设置公开路径和站点主页。', {
            'publish_page': _NativeAction<PublishViewParamsPB>.scoped(
              PublishViewParamsPB.create,
              _publishPage,
              owner: true,
              confirm: true,
            ),
            'unpublish_pages': _NativeAction<UnpublishViewsPayloadPB>(
              UnpublishViewsPayloadPB.create,
              (p) async => FolderEventUnpublishViews(p).send().getOrThrow(),
              owner: true,
              confirm: true,
            ),
            'list_published_pages': _NativeAction<UserWorkspaceIdPB>.scoped(
              UserWorkspaceIdPB.create,
              (workspace, _) async => publishedPagesResult(
                workspace,
                await FolderEventListPublishedViews().send().getOrThrow(),
              ),
              readOnly: true,
            ),
            'get_publish_info': _NativeAction<ViewIdPB>.scoped(
              ViewIdPB.create,
              _getPublishInfo,
              readOnly: true,
            ),
            'update_publish_settings': _NativeAction<SetPublishNamePB>(
              SetPublishNamePB.create,
              (p) async => FolderEventSetPublishName(p).send().getOrThrow(),
              owner: true,
              confirm: true,
            ),
            'update_site_settings.namespace':
                _NativeAction<SetPublishNamespacePayloadPB>(
              SetPublishNamespacePayloadPB.create,
              (p) async =>
                  FolderEventSetPublishNamespace(p).send().getOrThrow(),
              owner: true,
              confirm: true,
            ),
            'update_site_settings.homepage': _NativeAction<ViewIdPB>(
              ViewIdPB.create,
              (p) async =>
                  FolderEventSetDefaultPublishView(p).send().getOrThrow(),
              owner: true,
              confirm: true,
            ),
          }),
          {
            'publish_id': const JsonString(),
            'page_id': const JsonString(),
            'operation': const JsonString(),
            'comment_id': const JsonString(),
            'text': const JsonString(),
            'reaction': const JsonString(),
            'reply_comment_id': const JsonString(),
            'parent_id': const JsonString(),
            'publish_namespace': const JsonString(),
            'publish_name': const JsonString(),
          },
          [
            'published_page_interaction',
            'import_published_page',
          ],
          _publishingCloud,
        ),
      ];

  Future<CallToolResult?> _validateChatSettings(
    String workspace,
    ChatId payload,
    Map<String, dynamic> args,
  ) async {
    final chatId = (args['chat_id'] as String?)?.trim() ?? '';
    final value = payload.value.trim();
    if (chatId.isNotEmpty && value.isNotEmpty && chatId != value) {
      throw const FormatException('chat_id 与 request.value 不一致。');
    }
    payload.value = value.isEmpty ? chatId : value;
    if (payload.value.isEmpty) {
      return _error(
        'precondition_failed',
        '请先打开聊天页面，并通过 chat_id 或 request.value 指定聊天页面 ID。',
      );
    }
    ViewPB? view;
    try {
      view = await _view(workspace, payload.value);
    } on FlowyError catch (error) {
      if (error.code == backend.ErrorCode.InvalidParams) {
        throw const FormatException('聊天页面 ID 无效。');
      }
      if (error.code != backend.ErrorCode.RecordNotFound) rethrow;
    }
    if (view == null ||
        (view.workspaceId.isNotEmpty && view.workspaceId != workspace)) {
      return _error('not_found', '当前工作区中没有可访问的指定聊天页面。');
    }
    if (view.layout != ViewLayoutPB.Chat) {
      throw const FormatException('目标不是聊天页面');
    }
    return null;
  }

  Future<CallToolResult> _publishPage(
    String workspace,
    PublishViewParamsPB request,
  ) async {
    if (_publishUrl(workspace, request.viewId).isEmpty) {
      return _publishUrlUnavailable();
    }
    final result = await FolderEventPublishView(request).send();
    if (result.isFailure) return publishFailure(result.getFailure());
    return _getPublishInfo(
      workspace,
      ViewIdPB(value: request.viewId),
      published: true,
    );
  }

  Future<CallToolResult> _getPublishInfo(
    String workspace,
    ViewIdPB request, {
    bool published = false,
  }) async =>
      publishInfoResult(
        workspace,
        request.value,
        await FolderEventGetPublishInfo(request).send(),
        published: published,
      );
}

extension McpPublicationResults on McpTools {
  String _publishUrl(String workspace, String viewId) =>
      getIt.isRegistered<AppFlowyCloudSharedEnv>()
          ? ShareConstants.buildPublishUrl(workspaceId: workspace, viewId: viewId)
          : '';

  CallToolResult _publishUrlUnavailable() =>
      _error('not_ready', '无法生成发布链接，请检查客户端的 Web 域名和页面 ID。');

  CallToolResult publishFailure(FlowyError error) {
    if (error.msg.contains('图片') && error.msg.contains('文件无法读取')) {
      return _error(
        'precondition_failed',
        '${error.msg}。如使用了外链图片，请先将图片上传为附件并替换外链，再重新发布。',
      );
    }
    throw error;
  }

  CallToolResult publishInfoResult(
    String workspace,
    String viewId,
    FlowyResult<PublishInfoResponsePB, FlowyError> result, {
    bool published = false,
  }) {
    if (result.isFailure &&
        result.getFailure().code != backend.ErrorCode.RecordNotFound) {
      if (!published) throw result.getFailure();
      return _error(
        'not_ready',
        '已提交发布，但暂时无法确认结果，请先用 get_publish_info 查询，勿重复发布。',
      );
    }
    final info = result.toNullable();
    if (info == null || info.hasUnpublishedAtTimestampSec()) {
      return published
          ? _error('not_ready', '发布尚未生效，请稍后用 get_publish_info 查询。')
          : _error('not_found', '页面未发布或已取消发布。');
    }
    if (info.viewId != viewId) {
      return _error('not_ready', '返回的发布信息与请求页面不一致。');
    }
    final url = _publishUrl(workspace, viewId);
    if (url.isEmpty) return _publishUrlUnavailable();
    final data = info.toProto3Json() as Map;
    data['url'] = url;
    return _ok({
      if (published) 'completed': true,
      'url': url,
      'data': data,
    });
  }

  CallToolResult publishedPagesResult(
    String workspace,
    RepeatedPublishInfoViewPB pages,
  ) {
    final items = <Map>[];
    for (final page in pages.items) {
      if (page.info.hasUnpublishedAtTimestampSec()) continue;
      final url = _publishUrl(workspace, page.info.viewId);
      if (url.isEmpty) return _publishUrlUnavailable();
      final item = page.toProto3Json() as Map;
      (item['info'] as Map)['url'] = url;
      items.add(item);
    }
    return _ok({
      'data': {'items': items},
    });
  }
}
