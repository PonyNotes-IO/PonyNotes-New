import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/plugins/ai_chat/presentation/chat_page/ai_chat_usage_indicator.dart';
import 'package:appflowy/workspace/application/workspace/workspace_service.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/workspace.pb.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:flowy_infra/platform_extension.dart';
import 'package:flowy_infra_ui/style_widget/icon_button.dart';
import 'package:flowy_infra_ui/widget/flowy_tooltip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:appflowy/features/agent/presentation/agent_artifact_library.dart';
import 'package:appflowy/features/agent/presentation/agent_conversations_page.dart';
import 'package:appflowy/features/agent/application/agent_conversations.dart';
import 'package:universal_platform/universal_platform.dart';

import '../../../generated/flowy_svgs.g.dart';
import '../../../generated/locale_keys.g.dart';
import '../../../workspace/application/home/home_setting_bloc.dart';
import 'ai_welcome_theme.dart';
import 'plain_chat_page.dart';
import 'widgets/ai_input_area.dart';
import 'widgets/ai_welcome_header.dart';

/// AI 欢迎页，对应空聊天态的完整布局。
/// AI welcome page for the empty-chat state.
class AIWelcomePage extends StatefulWidget {
  const AIWelcomePage({
    super.key,
    required this.onMessageSent,
    this.onChatHistoryTap,
  });

  final AIMessageHandler onMessageSent;

  /// 点击聊天记录按钮的回调。
  /// Callback for the chat history button.
  final VoidCallback? onChatHistoryTap;

  @override
  State<AIWelcomePage> createState() => _AIWelcomePageState();
}

class _AIWelcomePageState extends State<AIWelcomePage> {
  bool agentMode = true;

  @override
  void initState() {
    super.initState();
    AgentConversations.openRequests.addListener(_openAgent);
  }

  void _openAgent() {
    if (!agentMode) setState(() => agentMode = true);
  }

  @override
  void dispose() {
    AgentConversations.openRequests.removeListener(_openAgent);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canUseAgents =
        WorkspaceAccess.maybeOf(context)?.agent != FeatureRole.none;
    if (agentMode || !canUseAgents) {
      final scope = context.select(
        (UserWorkspaceBloc? bloc) => (
          bloc?.state.userProfile.id,
          bloc?.state.currentWorkspace?.workspaceId
        ),
      );
      if (!canUseAgents) {
        return PlainChatPage(
          key: ValueKey(scope),
          userId: scope.$1,
          workspaceId: scope.$2,
          onMessageSent: widget.onMessageSent,
        );
      }
      return AgentConversationsPage(
        key: ValueKey(scope),
        onLegacy: () => setState(() => agentMode = false),
      );
    }
    return Scaffold(
      backgroundColor: AIWelcomeTheme.backgroundColor(context),
      resizeToAvoidBottomInset:
          UniversalPlatform.isMobile && !PlatformInfo.isTablet,
      body: ColoredBox(
        color: AIWelcomeTheme.backgroundColor(context),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final viewInsetsBottom = MediaQuery.of(context).viewInsets.bottom;
            return Stack(
              children: [
                CustomScrollView(
                  slivers: [
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Column(
                        children: [
                          // 顶部头像和欢迎文字区域 / Header section.
                          AIWelcomeHeader(
                            onChatHistoryTap: widget.onChatHistoryTap,
                          ),
                          const AllAgentArtifactsButton(),
                          TextButton(
                            onPressed: () => setState(() => agentMode = true),
                            child: const Text('切换到 Agent 原型'),
                          ),
                          AIInputArea(
                            onMessageSent: widget.onMessageSent,
                            onChatHistoryTap: widget.onChatHistoryTap,
                          ),
                          const Spacer(),
                          // 底部提示文字 / Footer disclaimer.
                          Container(
                            margin: EdgeInsets.only(
                              bottom: 32 + viewInsetsBottom,
                            ),
                            child: Text(
                              '内容由 AI 生成，请仔细甄别',
                              style: AIWelcomeTheme.tooltipStyle(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                Positioned(
                  top: 10,
                  left: UniversalPlatform.isMacOS ? 88 : 16,
                  child:
                      // 打开侧边栏按钮（仅在侧边栏隐藏时显示）
                      BlocBuilder<HomeSettingBloc, HomeSettingState>(
                    buildWhen: (p, c) => p.menuStatus != c.menuStatus,
                    builder: (context, state) {
                      if (state.menuStatus != MenuStatus.hidden) {
                        return const SizedBox.shrink();
                      }
                      final theme = AppFlowyTheme.of(context);
                      return _AISidebarToggleButton(
                        context: context,
                        color: theme.iconColorScheme.primary,
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// AI页面侧边栏切换按钮，参考 SpaceHub 的实现
  Widget _AISidebarToggleButton({
    required BuildContext context,
    required Color color,
  }) {
    return FlowyTooltip(
      message: LocaleKeys.sideBar_openSidebar.tr(),
      child: FlowyIconButton(
        width: 24,
        icon: FlowySvg(
          FlowySvgs.sidebar_collapse_custom_m,
          size: const Size.square(24),
          color: color,
        ),
        onPressed: () => context.read<HomeSettingBloc>().add(
              const HomeSettingEvent.changeMenuStatus(MenuStatus.expanded),
            ),
      ),
    );
  }
}

/// 「问 AI」主页底部的使用情况 / 未订阅提示。
/// Usage and subscription hint shown at the bottom of the AI home page.
class _AIWelcomeUsageIndicator extends StatelessWidget {
  const _AIWelcomeUsageIndicator();

  Future<FlowyResult<WorkspaceUsagePB?, FlowyError>> _loadUsage(
    BuildContext context,
  ) async {
    final workspaceBloc = context.read<UserWorkspaceBloc>();
    final workspaceId = workspaceBloc.state.currentWorkspace?.workspaceId;
    if (workspaceId == null || workspaceId.isEmpty) {
      Log.warn('[AIWelcomeUsage] 当前 workspaceId 为空，跳过使用情况查询');
      return FlowyResult.success(null);
    }

    final service = WorkspaceService(
      workspaceId: workspaceId,
      // getWorkspaceUsage 目前只使用 workspaceId，这里传 0 即可。
      // getWorkspaceUsage currently only uses workspaceId, so zero is enough.
      userId: fixnum.Int64.ZERO,
    );

    Log.info('[AIWelcomeUsage] 调用 getWorkspaceUsage, workspaceId=$workspaceId');
    return service.getWorkspaceUsage();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<FlowyResult<WorkspaceUsagePB?, FlowyError>>(
      future: _loadUsage(context),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const SizedBox.shrink();
        }

        final result = snapshot.data!;
        return result.fold(
          (usage) => AIChatUsageIndicator(usage: usage),
          (error) {
            Log.error('[AIWelcomeUsage] 获取使用情况失败: $error');
            return const SizedBox.shrink();
          },
        );
      },
    );
  }
}
