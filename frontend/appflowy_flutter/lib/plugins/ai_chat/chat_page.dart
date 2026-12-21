import 'dart:convert';

import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/features/agent/presentation/ai_mode_button.dart';
import 'package:appflowy/features/agent/presentation/ai_conversation.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/ai/ai.dart';
import 'package:appflowy/ai/widgets/prompt_input/knowledge_search_access.dart';
import 'package:appflowy/plugins/ai_chat/presentation/chat_page/chat_content_page.dart';
import 'package:appflowy/workspace/application/view/ai_chat_view_service.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_backend/log.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'application/chat_bloc.dart';
import 'application/chat_member_bloc.dart';

// Intent for stopping AI stream
class _StopStreamIntent extends Intent {
  const _StopStreamIntent();
}

class AIChatPage extends StatelessWidget {
  const AIChatPage({
    super.key,
    required this.view,
    required this.onDeleted,
    required this.userProfile,
    this.isInSpaceHub = false,
  });

  final ViewPB view;
  final VoidCallback onDeleted;
  final UserProfilePB userProfile;
  final bool isInSpaceHub;

  @override
  Widget build(BuildContext context) {
    if (isAgentDocument(view.extra)) {
      if (WorkspaceAccess.maybeOf(context)?.agent == FeatureRole.none) {
        return const Center(child: Text('当前没有智能体访问权限'));
      }
      final extra = Map<String, dynamic>.from(jsonDecode(view.extra) as Map);
      return AiConversation(
        key: ValueKey(view.id),
        documentId: view.id,
        documentName: view.name,
        mode: extra['agent_mode'] as String? ?? 'smart-reasoning',
        cloudArtifacts:
            Map<String, dynamic>.from(extra['agent_artifacts'] as Map? ?? {}),
        initialMessage: extra['initial_message'] as String? ?? '',
        initialImagePaths:
            (extra['initial_images'] as List? ?? []).cast<String>(),
        onInitialAccepted: () async {
          final current = (await ViewBackendService.getView(view.id))
              .fold((value) => value, (error) => throw StateError(error.msg));
          final metadata =
              Map<String, dynamic>.from(jsonDecode(current.extra) as Map)
                ..remove('initial_message')
                ..remove('initial_images');
          (await ViewBackendService.updateView(
            viewId: view.id,
            extra: jsonEncode(metadata),
          ))
              .fold((_) {}, (error) => throw StateError(error.msg));
        },
      );
    }
    // 从view.extra中读取初始消息、首选模型、深度思考和全网搜索开关、初始图片
    final viewExtra = view.extra;
    String? initialMessage;
    String? preferredModelId;
    bool enableDeepThinking = false;
    bool enableWebSearch = false;
    bool enableKnowledgeSearch = false;
    List<String>? initialImagePaths;

    if (viewExtra.isNotEmpty) {
      try {
        // view.extra可能是JSON字符串，尝试解析
        final extraData = json.decode(viewExtra) as Map<String, dynamic>;
        enableKnowledgeSearch = extraData['enable_knowledge_search'] == true;
        initialMessage = extraData['initial_message'] as String?;
        preferredModelId = extraData['preferred_model'] as String?;

        // 读取深度思考开关
        final enableDeepThinkingStr =
            extraData['enable_deep_thinking'] as String?;
        if (enableDeepThinkingStr == 'true') {
          enableDeepThinking = true;
        }

        // 读取全网搜索开关
        final enableWebSearchStr = extraData['enable_web_search'] as String?;
        if (enableWebSearchStr == 'true') {
          enableWebSearch = true;
        }

        // 读取初始图片路径列表
        if (extraData.containsKey('initial_images')) {
          final imagesList = extraData['initial_images'];
          if (imagesList is List) {
            initialImagePaths = imagesList.cast<String>();
          }
        }
      } catch (e) {
        // 解析失败，静默忽略
      }
    }

    return MultiBlocProvider(
      providers: [
        /// [ChatBloc] is used to handle chat messages including send/receive message
        BlocProvider(
          create: (context) {
            final bloc = ChatBloc(
              chatId: view.id,
              userId: userProfile.id.toString(),
              initialMessage: initialMessage,
              preferredModelId: preferredModelId,
              enableDeepThinking: enableDeepThinking,
              enableWebSearch: enableWebSearch,
              enableKnowledgeSearch: enableKnowledgeSearch,
              checkInitialKnowledge: () =>
                  canSendWithKnowledgeSearch(context, true),
              initialImagePaths: initialImagePaths, // 传递图片路径
            );
            // 异步获取 workspace ID 并刷新使用情况
            AIChatViewService.getCurrentWorkspaceId().then((workspaceId) {
              if (workspaceId != null) {
                bloc.add(ChatEvent.setWorkspaceId(workspaceId));
              }
            });
            return bloc;
          },
        ),

        /// [AIPromptInputBloc] is used to handle the user prompt
        BlocProvider(
          create: (_) => AIPromptInputBloc(
            enableKnowledgeSearch: enableKnowledgeSearch,
            objectId: view.id,
            predefinedFormat: PredefinedFormat(
              imageFormat: ImageFormat.text,
              textFormat: TextFormat.bulletList,
            ),
          ),
        ),
        BlocProvider(create: (_) => ChatMemberBloc()),
      ],
      child: Builder(
        builder: (context) {
          return DropTarget(
            onDragDone: (DropDoneDetails detail) async {
              if (context.read<AIPromptInputBloc>().state.supportChatWithFile) {
                for (final file in detail.files) {
                  context
                      .read<AIPromptInputBloc>()
                      .add(AIPromptInputEvent.attachFile(file.path, file.name));
                }
              }
            },
            child: Shortcuts(
              shortcuts: {
                // 定义快捷键，不影响普通输入
                const SingleActivator(LogicalKeyboardKey.escape):
                    _StopStreamIntent(),
                const SingleActivator(
                  LogicalKeyboardKey.keyC,
                  control: true,
                ): _StopStreamIntent(),
              },
              child: Actions(
                actions: {
                  _StopStreamIntent: CallbackAction<_StopStreamIntent>(
                    onInvoke: (intent) {
                      final chatBloc = context.read<ChatBloc>();
                      if (!chatBloc.state.promptResponseState.isReady) {
                        chatBloc.add(ChatEvent.stopStream());
                      }
                      return null;
                    },
                  ),
                },
                child: Stack(
                  children: [
                    ChatContentPage(
                      view: view,
                      userProfile: userProfile,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
