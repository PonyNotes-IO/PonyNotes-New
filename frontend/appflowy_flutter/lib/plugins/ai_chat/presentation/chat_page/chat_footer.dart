import 'package:appflowy/ai/ai.dart';
import 'package:path/path.dart' as path;
import 'package:flowy_infra/platform_extension.dart';
// PonyNotes: 添加AIPromptInputBloc导入以获取深度思考和联网搜索状态
import 'package:appflowy/plugins/ai_chat/application/ai_chat_prelude.dart';
import 'package:appflowy/plugins/ai_chat/presentation/chat_input/mobile_chat_input.dart';
import 'package:appflowy/plugins/ai_chat/presentation/chat_page/ai_chat_usage_indicator.dart';
import 'package:appflowy/plugins/ai_chat/presentation/layout_define.dart';
import 'package:appflowy/util/keyboard_inset.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/workspace.pb.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:appflowy/features/agent/presentation/ai_mode_button.dart';
import 'package:universal_platform/universal_platform.dart';

class ChatFooter extends StatefulWidget {
  const ChatFooter({
    super.key,
    required this.view,
  });

  final ViewPB view;

  @override
  State<ChatFooter> createState() => _ChatFooterState();
}

class _ChatFooterState extends State<ChatFooter> {
  final textController = AiPromptInputTextEditingController();
  late final ChatBloc _chat;

  @override
  void initState() {
    super.initState();
    _chat = context.read<ChatBloc>();
    _chat.initialDraft.addListener(_restoreInitialDraft);
    _restoreInitialDraft();
  }

  void _restoreInitialDraft() {
    final draft = _chat.initialDraft.value;
    if (draft == null) return;
    _chat.initialDraft.value = null;
    final existing = textController.text;
    textController.usePrompt(existing.isEmpty ? draft : '$draft\n$existing');
    final input = context.read<AIPromptInputBloc>();
    for (final file in _chat.initialImagePaths ?? const <String>[]) {
      input.add(AIPromptInputEvent.attachFile(file, path.basename(file)));
    }
  }

  @override
  void dispose() {
    _chat.initialDraft.removeListener(_restoreInitialDraft);
    textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocSelector<ChatSelectMessageBloc, ChatSelectMessageState, bool>(
      selector: (state) => state.isSelectingMessages,
      builder: (context, isSelectingMessages) {
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 150),
          transitionBuilder: (child, animation) {
            return NonClippingSizeTransition(
              sizeFactor: animation,
              axisAlignment: -1,
              child: child,
            );
          },
          child: isSelectingMessages
              ? const SizedBox.shrink()
              : KeyboardInsetBuilder(
                  // 平板端 AppWidget 把 MediaQuery.viewInsets 冻结为 0，Scaffold 也
                  // 关闭了 resizeToAvoidBottomInset，键盘弹起时页面不会收缩。这里按
                  // 引擎给出的真实键盘高度把输入区抬起来，手机上 inset 恒为 0，
                  // 仍走原有的 safeAreaInsets 逻辑。
                  builder: (context, bottomInset) {
                    return AnimatedPadding(
                      duration: const Duration(milliseconds: 120),
                      curve: Curves.easeOut,
                      padding: AIChatUILayout.safeAreaInsets(context).add(
                        EdgeInsets.only(bottom: bottomInset),
                      ),
                      child: BlocSelector<ChatBloc, ChatState, bool>(
                        selector: (state) {
                          return state.promptResponseState.isReady;
                        },
                        builder: (context, canSendMessage) {
                          final chatBloc = context.read<ChatBloc>();

                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Align(
                                alignment: Alignment.centerLeft,
                                child: AiModeButton(
                                  agentMode: false,
                                  enabled: canSendMessage,
                                ),
                              ),
                              PlatformInfo.isDesktopOrTablet
                                  ? _buildDesktopInput(
                                      context,
                                      chatBloc,
                                      canSendMessage,
                                    )
                                  : _buildMobileInput(
                                      context,
                                      chatBloc,
                                      canSendMessage,
                                    ),
                            ],
                          );
                        },
                      ),
                    );
                  },
                ),
        );
      },
    );
  }

  Widget _buildDesktopInput(
    BuildContext context,
    ChatBloc chatBloc,
    bool canSendMessage,
  ) {
    return DesktopPromptInput(
      showKnowledgeSearch: true,
      isStreaming: !canSendMessage,
      textController: textController,
      onStopStreaming: () {
        chatBloc.add(const ChatEvent.stopStream());
      },
      onSubmitted: (text, format, metadata, promptId) {
        // PonyNotes: 获取深度思考和联网搜索状态
        final promptInputBloc = context.read<AIPromptInputBloc?>();
        final enableDeepThinking = promptInputBloc?.state.enableDeepThinking;
        final enableWebSearch = promptInputBloc?.state.enableWebSearch;

        chatBloc.add(
          ChatEvent.sendMessage(
            message: text,
            format: format,
            metadata: metadata,
            promptId: promptId,
            // PonyNotes: 传递深度思考和联网搜索状态
            enableDeepThinking: enableDeepThinking,
            enableWebSearch: enableWebSearch,
          ),
        );
      },
      selectedSourcesNotifier: chatBloc.selectedSourcesNotifier,
      onUpdateSelectedSources: (ids) {
        chatBloc.add(
          ChatEvent.updateSelectedSources(
            selectedSourcesIds: ids,
          ),
        );
      },
    );
  }

  Widget _buildMobileInput(
    BuildContext context,
    ChatBloc chatBloc,
    bool canSendMessage,
  ) {
    return MobileChatInput(
      textController: textController,
      isStreaming: !canSendMessage,
      onStopStreaming: () {
        chatBloc.add(const ChatEvent.stopStream());
      },
      onSubmitted: (text, format, metadata) {
        final promptInputBloc = context.read<AIPromptInputBloc?>();
        final enableDeepThinking = promptInputBloc?.state.enableDeepThinking;
        final enableWebSearch = promptInputBloc?.state.enableWebSearch;

        chatBloc.add(
          ChatEvent.sendMessage(
            message: text,
            format: format,
            metadata: metadata,
            enableDeepThinking: enableDeepThinking,
            enableWebSearch: enableWebSearch,
          ),
        );
      },
      selectedSourcesNotifier: chatBloc.selectedSourcesNotifier,
      onUpdateSelectedSources: (ids) {
        chatBloc.add(
          ChatEvent.updateSelectedSources(
            selectedSourcesIds: ids,
          ),
        );
      },
    );
  }
}
