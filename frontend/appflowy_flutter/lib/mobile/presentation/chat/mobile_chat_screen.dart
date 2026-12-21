import 'dart:convert';
import 'dart:io';
import 'package:appflowy/features/agent/presentation/agent_artifact_library.dart';
import 'package:appflowy/features/agent/presentation/agent_conversations_page.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';

import 'package:appflowy/ai/ai.dart';
import 'package:appflowy/core/network/ai_model_service.dart';
import 'package:appflowy/features/agent/presentation/agent_model_settings.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/mobile/presentation/base/app_bar/mobile_app_bar.dart';
import 'package:appflowy/mobile/presentation/base/mobile_view_page.dart';
import 'package:appflowy/mobile/presentation/chat/mobile_chat_history_screen.dart';
import 'package:appflowy/mobile/presentation/mobile_bottom_navigation_bar.dart';
import 'package:appflowy/mobile/presentation/search/mobile_search_ai_policy.dart';
import 'package:appflowy/plugins/standalone_ai_chat/models/chat_image.dart';
import 'package:appflowy/plugins/standalone_ai_chat/presentation/plain_chat_page.dart';
import 'package:flutter/material.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/workspace/application/workspace/workspace_service.dart';
import 'package:appflowy/workspace/application/view/ai_chat_view_service.dart';
import 'package:appflowy/workspace/presentation/widgets/dialog_v2.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-user/workspace.pb.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flowy_svg/flowy_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:universal_platform/universal_platform.dart';

class MobileChatScreen extends StatefulWidget {
  const MobileChatScreen({
    super.key,
    this.id,
    this.title,
    this.extra,
  });

  /// view id, null when entering from bottom nav (will create chat on first message)
  final String? id;
  final String? title;

  /// view.extra, for passing initial message, model, etc.
  final String? extra;

  static const routeName = '/chat';
  static const viewId = 'id';
  static const viewTitle = 'title';

  @override
  State<MobileChatScreen> createState() => _MobileChatScreenState();
}

class _MobileChatScreenState extends State<MobileChatScreen> {
  // Parsed from extra — only used in the welcome (no-id) path
  String? _initialMessage;
  bool _autoSendRequested = false;
  bool _autoSendHandled = false;
  String? _preferredModelId;
  bool _enableDeepThinking = false;
  bool _enableWebSearch = false;

  UserProfilePB? _userProfile;
  String? _workspaceId;
  bool _isLoading = true;
  bool _isSending = false;
  bool _agentMode = true;

  @override
  void initState() {
    super.initState();
    _parseExtra();
    _loadProfile();
  }

  void _parseExtra() {
    if (widget.extra == null || widget.extra!.isEmpty) return;
    try {
      final data = json.decode(widget.extra!) as Map<String, dynamic>;
      _initialMessage = data['initial_message'] as String?;
      _autoSendRequested = data['auto_send'] == true;
      _preferredModelId = data['preferred_model'] as String?;
      _enableDeepThinking = data['enable_deep_thinking'] == 'true';
      _enableWebSearch = data['enable_web_search'] == 'true';
    } catch (_) {}
  }

  Future<void> _loadProfile() async {
    final profileResult = await UserBackendService.getCurrentUserProfile();
    _userProfile = profileResult.fold((p) => p, (_) => null);
    _workspaceId = await AIChatViewService.getCurrentWorkspaceId();
    if (!mounted) {
      return;
    }
    final initialMessage = _initialMessage ?? '';
    if (!_hasChat &&
        _userProfile != null &&
        shouldAutoSendMobileSearchMessage(
          isAndroid: Platform.isAndroid,
          requested: _autoSendRequested,
          alreadyHandled: _autoSendHandled,
          message: initialMessage,
        )) {
      _autoSendHandled = true;
      await _sendMessage(initialMessage.trim(), preferAgent: _agentMode);
    }
    if (mounted) setState(() => _isLoading = false);
  }

  bool get _hasChat => widget.id != null;

  /// 是否为匿名（本地体验）用户。
  ///
  /// 匿名登录（"快速体验"）走 `signUpAsGuest`，最终 `userAuthType`
  /// 为 [AuthTypePB.Local]，且 `workspaceType` 为 [WorkspaceTypePB.LocalW]。
  /// 这种账号没有 AI 服务配额，直接调 AI 会失败，需要引导用户登录。
  bool get _isAnonymousUser {
    final profile = _userProfile;
    if (profile == null) return false;
    return profile.userAuthType == AuthTypePB.Local;
  }

  /// 弹出匿名用户提示，提供"去登录"入口。
  ///
  /// 使用项目统一的 `showSimpleAFDialog`（AppFlowy 主题弹窗），
  /// 与桌面端 `MembershipCheckerService.showFeatureRestrictedDialog` 风格一致。
  Future<void> _showAnonymousUserDialog() async {
    if (!mounted) return;
    await showSimpleAFDialog(
      context: context,
      title: 'AI 功能暂不可用',
      content: '当前为匿名体验账号，无法使用 AI 服务。登录账号即可使用 AI 对话功能。',
      primaryAction: (
        '去登录',
        (ctx) {
          if (!ctx.mounted) return;
          // 跳转登录页（与全局 SignInScreen.routeName 一致）
          GoRouter.of(ctx).go('/SignInScreen');
        },
      ),
      secondaryAction: ('取消', null),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading || _userProfile == null) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              _buildHeader(context),
              const Expanded(
                child: Center(child: CircularProgressIndicator.adaptive()),
              ),
            ],
          ),
        ),
      );
    }

    return WorkspaceRoleListener(
      user: _userProfile!.id.toString(),
      workspace: _workspaceId,
      child: Builder(builder: _chatBody),
    );
  }

  Widget _chatBody(BuildContext context) {
    if (_hasChat) {
      // Use MobileViewPage to render the chat view — it provides every
      // dependency (ChatBloc, ViewBloc, UserWorkspaceBloc, …) via the
      // shared AIChatPagePlugin → AIChatPage → ChatContentPage chain,
      // and parses initial_message from view.extra automatically.
      // The AI chat plugin does not render its own mobile top bar, so
      // wrap with a Scaffold + MobileAppBar to get the standard mobile
      // back button + title chrome (matching Document/Database screens).
      return Scaffold(
        appBar: MobileAppBar(
          title:
              widget.title ?? LocaleKeys.menuAppHeader_defaultNewChatName.tr(),
          showBackButton: true,
          onBackPressed: () {
            // Prefer GoRouter pop (handles stack correctly when this
            // route was pushed via context.push). Fall back to root
            // when the route was reached via context.go (replace).
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/');
            }
          },
        ),
        body: Column(
          children: [
            Expanded(
              child: MobileViewPage(
                key: ValueKey('mobile_chat_${widget.id}'),
                id: widget.id!,
                title: widget.title,
                viewLayout: ViewLayoutPB.Chat,
              ),
            ),
            Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).padding.bottom + 10,
              ),
              child: _buildRemainingUsageHint(context),
            ),
          ],
        ),
      );
    }

    if (WorkspaceAccess.maybeOf(context)?.agent.canUse != true) {
      return PlainChatPage(
        key: ValueKey((_userProfile!.id, _workspaceId)),
        userId: _userProfile!.id,
        workspaceId: _workspaceId,
        preferredModelId: _preferredModelId,
        initialThinking: _enableDeepThinking,
        initialSearch: _enableWebSearch,
        onMessageSent: (text, model, images, thinking, search, knowledge) =>
            _sendMessage(
          text,
          preferAgent: false,
          modelId: model?.id,
          enableDeepThinking: thinking,
          enableWebSearch: search,
          enableKnowledgeSearch: knowledge,
          images: images,
        ),
      );
    }
    if (_agentMode) {
      return AgentConversationsPage(
        onLegacy: () => setState(() => _agentMode = false),
      );
    }
    return _buildWelcomeLayout(context);
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          IconButton(
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go(BottomNavigationBarItemType.home.routeName!);
              }
            },
            icon: const FlowySvg(FlowySvgs.mobile_return_s),
          ),
          Expanded(
            child: Text(
              widget.title ?? '小马笔记AI',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
              textAlign: TextAlign.center,
            ),
          ),
          IconButton(
            onPressed: () => context.push(MobileChatHistoryScreen.routeName),
            icon: const FlowySvg(
              FlowySvgs.m_settings_more_s,
            ),
          ),
          const HSpace(8.0),
        ],
      ),
    );
  }

  Widget _buildWelcomeLayout(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: isDark ? const Color(0xFF2C2C2C) : Colors.white,
      body: SafeArea(
        child: Container(
          color: isDark ? const Color(0xFF2C2C2C) : Colors.white,
          child: Column(
            children: [
              _buildHeader(context),
              if (WorkspaceAccess.maybeOf(context)?.agent.canUse == true) ...[
                const AllAgentArtifactsButton(),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => setState(() => _agentMode = true),
                  child: const Text('切换到智能体'),
                ),
              ],
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          // Logo — PNG 图片
                          Image.asset(
                            'assets/images/ai_avatar.png',
                            width: 62,
                            height: 62,
                            fit: BoxFit.cover,
                          ),
                          const SizedBox(height: 16),
                          // Greeting
                          Text(
                            '我是小马笔记AI，很高兴见到你！',
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(
                                  fontSize: 17,
                                ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          // Subtitle
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              // 安卓移动端使用免责声明文案，其他端保持原有引导文案
                              UniversalPlatform.isAndroid
                                  ? '内容由AI生成，请仔细甄别'
                                  : '我可以帮你写代码、写作各种创意内容，请把你的任务交给我吧～',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .hintColor
                                        .withValues(alpha: 0.7),
                                    fontSize: 12,
                                  ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // Bottom input bar
              _MobileWelcomeInputBar(
                agentMode: false,
                isSending: _isSending,
                onSend: _handleWelcomeInputSubmit,
                preferredModelId: _preferredModelId,
                enableDeepThinking: _enableDeepThinking,
                enableWebSearch: _enableWebSearch,
              ),
              // AI 剩余次数提示（输入框卡片下方，水平居中，底部额外安全距离）
              Padding(
                padding: EdgeInsets.only(
                  top: 4,
                  bottom: MediaQuery.of(context).padding.bottom + 10,
                ),
                child: _buildRemainingUsageHint(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _handleWelcomeInputSubmit(
    String text,
    String? modelId,
    bool deepThinking,
    bool webSearch,
    List<ChatImage> images,
  ) {
    if (_isSending) return;
    if (text.trim().isEmpty && images.isEmpty) return;
    _sendMessage(
      text,
      preferAgent: false,
      modelId: modelId,
      enableDeepThinking: deepThinking,
      enableWebSearch: webSearch,
      images: images,
    );
  }

  Future<void> _sendMessage(
    String message, {
    required bool preferAgent,
    String? modelId,
    bool? enableDeepThinking,
    bool? enableWebSearch,
    bool enableKnowledgeSearch = false,
    List<ChatImage>? images,
  }) async {
    if (_isSending) return;
    if (message.trim().isEmpty) return;

    // 匿名（本地体验）用户没有 AI 服务，直接拦截并引导登录，
    // 避免调用后端失败导致 FlutterError 与首页路由错乱。
    if (_isAnonymousUser) {
      await _showAnonymousUserDialog();
      return;
    }

    setState(() => _isSending = true);

    try {
      // Android search can auto-submit before the role listener is mounted.
      // Manual submissions from the ordinary chat composer stay in that mode.
      final workspaceId = _workspaceId;
      final useAgent = preferAgent &&
          workspaceId != null &&
          (await const FeatureRoleService()
                  .mine(_userProfile!.id.toString(), workspaceId))
              .agent
              .canUse;
      final currentWorkspace = await AIChatViewService.getCurrentWorkspaceId();
      if (!mounted) return;
      if (workspaceId == null || workspaceId != currentWorkspace) {
        _showError('工作区不可用或已切换，请重新打开对话');
        setState(() => _isSending = false);
        return;
      }

      final effectiveModelId = modelId ?? _preferredModelId;
      final effectiveDeepThinking = enableDeepThinking ?? _enableDeepThinking;
      final effectiveWebSearch = enableWebSearch ?? _enableWebSearch;

      final view = await AIChatViewService.createAndOpenAIChat(
        parentViewId: workspaceId,
        initialMessage: message,
        selectedModelId: useAgent ? null : effectiveModelId,
        enableDeepThinking: !useAgent && effectiveDeepThinking,
        enableWebSearch: !useAgent && effectiveWebSearch,
        enableKnowledgeSearch: !useAgent && enableKnowledgeSearch,
        initialImages: images,
        agentMode: useAgent,
      );

      if (!mounted) return;
      if (view == null) {
        _showError('创建AI对话失败');
        setState(() => _isSending = false);
        return;
      }

      // Mark as not sending before navigation — the new route will own
      // its own sending state, and we must not touch `this` after navigation.
      setState(() => _isSending = false);
      if (mounted) {
        context.pushReplacement(
          '${MobileChatScreen.routeName}'
          '?${MobileChatScreen.viewId}=${view.id}'
          '&${MobileChatScreen.viewTitle}=${Uri.encodeComponent(view.name)}',
        );
      }
    } catch (e) {
      if (!mounted) return;
      Log.error('[MobileAI] 发送消息失败: $e');
      _showError('发送消息失败');
      setState(() => _isSending = false);
    }
  }

  void _showError(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );
    }
  }

  /// AI 剩余次数提示（输入框卡片下方，水平垂直居中，浅色小字）
  Widget _buildRemainingUsageHint(BuildContext context) {
    return FutureBuilder<FlowyResult<WorkspaceUsagePB?, FlowyError>>(
      future: _loadWorkspaceUsage(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) return const SizedBox.shrink();

        return snapshot.data!.fold(
          (usage) {
            if (usage == null) return const SizedBox.shrink();
            if (usage.aiResponsesUnlimited) return const SizedBox.shrink();

            final used = usage.aiResponsesCount.toInt();
            final total = usage.aiResponsesCountLimit.toInt();
            if (total == -1) {
              return Center(
                child: Text(
                  '未订阅',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.red.withValues(alpha: 0.7),
                  ),
                ),
              );
            }
            final remaining = total - used;
            final color = remaining <= 0
                ? Colors.red.withValues(alpha: 0.7)
                : Theme.of(context).hintColor;
            return Center(
              child: Text(
                '$remaining次可用',
                style: TextStyle(fontSize: 11, color: color),
              ),
            );
          },
          (_) => const SizedBox.shrink(),
        );
      },
    );
  }

  Future<FlowyResult<WorkspaceUsagePB?, FlowyError>>
      _loadWorkspaceUsage() async {
    try {
      final workspaceId = await AIChatViewService.getCurrentWorkspaceId();
      if (workspaceId == null) return FlowyResult.success(null);

      final service = WorkspaceService(
        workspaceId: workspaceId,
        userId: fixnum.Int64.ZERO,
      );
      return service.getWorkspaceUsage();
    } catch (_) {
      return FlowyResult.failure(FlowyError(msg: ''));
    }
  }
}

/// 欢迎页底部的固定输入栏，包含模型选择、深度思考、联网搜索和发送按钮
class _MobileWelcomeInputBar extends StatefulWidget {
  const _MobileWelcomeInputBar({
    required this.isSending,
    required this.onSend,
    required this.agentMode,
    this.preferredModelId,
    this.enableDeepThinking = false,
    this.enableWebSearch = false,
  });

  final bool isSending;
  final bool agentMode;
  final void Function(String, String?, bool, bool, List<ChatImage>) onSend;
  final String? preferredModelId;
  final bool enableDeepThinking;
  final bool enableWebSearch;

  @override
  State<_MobileWelcomeInputBar> createState() => _MobileWelcomeInputBarState();
}

class _MobileWelcomeInputBarState extends State<_MobileWelcomeInputBar> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();

  static const int _maxLength = 120;
  int _charCount = 0;

  // Model selection
  AIModel? _selectedModel;
  List<AIModel> _availableModels = [];
  bool _isModelLoading = true;
  final _selectorKey = GlobalKey();

  // Feature toggles
  bool _isDeepThinkingEnabled = false;
  bool _isWebSearchEnabled = false;

  // Attachment state
  bool _isAttachmentLoading = false;
  final List<_MobileAttachmentItem> _attachments = [];
  final ScrollController _attachmentScrollController = ScrollController();

  // Image picker
  final ImagePicker _imagePicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    _isDeepThinkingEnabled = widget.enableDeepThinking;
    _isWebSearchEnabled = widget.enableWebSearch;
    if (!widget.agentMode) _loadModels();
  }

  @override
  void didUpdateWidget(covariant _MobileWelcomeInputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.agentMode && !widget.agentMode && _selectedModel == null) {
      _loadModels();
    }
  }

  void _onTextChanged() {
    final text = _controller.text;
    if (text.length > _maxLength) {
      _controller.value = TextEditingValue(
        text: text.substring(0, _maxLength),
        selection: TextSelection.collapsed(offset: _maxLength),
      );
    }
    setState(() => _charCount = _controller.text.length);
  }

  Future<void> _loadModels() async {
    try {
      final models = await AIModelService.instance.fetchAvailableModels();
      if (mounted) {
        setState(() {
          _availableModels = models;
          _selectedModel = models.firstWhere(
            (m) => m.id == widget.preferredModelId,
            orElse: () => models.firstWhere(
              (m) => m.isDefault,
              orElse: () => models.isNotEmpty ? models.first : _fallbackModel(),
            ),
          );
          _isModelLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _availableModels = [_fallbackModel()];
          _selectedModel = _availableModels.first;
          _isModelLoading = false;
        });
      }
    }
  }

  AIModel _fallbackModel() => AIModel(
        id: 'deepseek-chat',
        name: 'DeepSeek',
        description: '',
        isDefault: true,
        supportsImages: false,
      );

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _focusNode.dispose();
    _attachmentScrollController.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty && _attachments.isEmpty) return;

    // 如果有附件但文本为空，给出提示
    if (text.isEmpty && _attachments.isNotEmpty) {
      _showToast('请输入消息内容');
      return;
    }

    // 提取附件中的图片
    final List<ChatImage> images = [];
    for (final attachment in _attachments) {
      if (attachment.type == _MobileAttachmentType.image &&
          attachment.image != null) {
        images.add(attachment.image!);
      }
    }

    // 保存模型ID用于恢复
    final modelId = _selectedModel?.id;

    _controller.clear();
    setState(() {
      _charCount = 0;
      _attachments.clear();
    });

    widget.onSend(
      text,
      widget.agentMode ? null : modelId,
      !widget.agentMode && _isDeepThinkingEnabled,
      !widget.agentMode && _isWebSearchEnabled,
      images,
    );
  }

  void _openModelPicker() {
    if (_availableModels.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Text(
                  '选择模型',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(ctx).colorScheme.onSurface,
                  ),
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: _availableModels.map((model) {
                    final isSelected = _selectedModel?.id == model.id;
                    return InkWell(
                      onTap: () {
                        setState(() => _selectedModel = model);
                        Navigator.of(ctx).pop();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        color: isSelected
                            ? Theme.of(ctx)
                                .colorScheme
                                .primaryContainer
                                .withValues(alpha: 0.3)
                            : null,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                model.name,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: isSelected
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                  color: isSelected
                                      ? Theme.of(ctx).colorScheme.primary
                                      : Theme.of(ctx).colorScheme.onSurface,
                                ),
                              ),
                            ),
                            if (model.supportsImages)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.green.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text(
                                  '多模态',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: Colors.green,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --- Feature buttons ---

  Widget _modelButton(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor =
        isDark ? const Color(0xFFFF8A66) : const Color(0xFFE94618);
    final borderColor =
        isDark ? const Color(0xFFFF8A66) : const Color(0xFFF2A18A);
    final bgColor = isDark ? const Color(0xFF2C2C2C) : Colors.white;

    return GestureDetector(
      key: _selectorKey,
      onTap: _openModelPicker,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_isModelLoading)
              SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator.adaptive(strokeWidth: 1.5),
              )
            else
              Text(
                _selectedModel?.name ?? '选择模型',
                style: TextStyle(fontSize: 11, color: textColor),
              ),
            const SizedBox(width: 3),
            Icon(
              Icons.expand_more,
              size: 14,
              color: textColor,
            ),
          ],
        ),
      ),
    );
  }

  Widget _featureButton({
    required BuildContext context,
    required String label,
    required IconData icon,
    required bool isEnabled,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeColor = const Color(0xFFE94618);
    final textColor = isEnabled
        ? activeColor
        : (isDark ? const Color(0xFFB0B0B0) : const Color(0xFF636363));
    final borderColor = isEnabled
        ? activeColor
        : (isDark ? const Color(0xFF4A4A4A) : const Color(0xFFCDCDCD));
    final bgColor = isDark ? const Color(0xFF2C2C2C) : Colors.white;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: TextStyle(fontSize: 11, color: textColor)),
          ],
        ),
      ),
    );
  }

  /// 附件上传按钮（对标桌面端 _buildAttachmentButton）
  Widget _buildAttachmentButton(BuildContext context) {
    final isDisabled = _isDeepThinkingEnabled || _isWebSearchEnabled;
    final colorScheme = Theme.of(context).colorScheme;
    final iconColor = isDisabled
        ? colorScheme.onSurface.withValues(alpha: 0.3)
        : colorScheme.onSurfaceVariant;
    final hasAttachments = _attachments.isNotEmpty;

    return GestureDetector(
      onTap:
          isDisabled || _isAttachmentLoading ? null : _showAttachmentSourceMenu,
      child: SizedBox(
        width: 28,
        height: 28,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Center(
              child: _isAttachmentLoading
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child:
                          CircularProgressIndicator.adaptive(strokeWidth: 1.5),
                    )
                  : FlowySvg(
                      FlowySvgs.m_ai_attachment_m,
                      size: const Size.square(24),
                      color: iconColor,
                    ),
            ),
            if (hasAttachments)
              Positioned(
                top: -2,
                right: -2,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE94618),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Theme.of(context).scaffoldBackgroundColor,
                      width: 1.5,
                    ),
                  ),
                  child: Center(
                    child: Text(
                      '${_attachments.length}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 8,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 检查是否有附件（图片或文件）
  bool get _hasAttachments => _attachments.isNotEmpty;

  /// 获取过滤后的模型列表
  /// 当有附件时，只返回支持多模态的模型
  List<AIModel> _getFilteredModels() {
    if (!_hasAttachments) {
      return _availableModels;
    }
    return _availableModels.where((model) => model.supportsImages).toList();
  }

  /// 确保当前选择的模型支持图片/附件
  void _ensureModelSupportsImages() {
    if (widget.agentMode || !_hasAttachments) return;

    if (_selectedModel == null || !_selectedModel!.supportsImages) {
      final filteredModels = _getFilteredModels();
      if (filteredModels.isNotEmpty) {
        setState(() {
          _selectedModel = filteredModels.first;
        });
        debugPrint('[MobileAI] 有附件但当前模型不支持，自动切换到 ${filteredModels.first.name}');
      }
    }
  }

  /// 显示附件来源选择菜单（图片或文件）
  void _showAttachmentSourceMenu() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: isDark ? const Color(0xFF2C2C2C) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.blue.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.photo_library, color: Colors.blue),
                ),
                title: const Text('从相册选择'),
                subtitle: const Text('选择图片'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickImages();
                },
              ),
              if (!widget.agentMode)
                ListTile(
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Colors.green.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.folder_open, color: Colors.green),
                  ),
                  title: const Text('从文件选择'),
                  subtitle: const Text('PDF、Word、文本等'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _pickFiles();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickImages() async {
    setState(() => _isAttachmentLoading = true);
    try {
      final xFiles = await _imagePicker.pickMultiImage();
      if (xFiles.isEmpty) return;

      for (final xFile in xFiles) {
        final file = File(xFile.path);
        if (!file.existsSync()) continue;

        final fileSize = file.lengthSync();
        ChatImage? chatImage;
        try {
          chatImage = await ChatImage.fromFile(file);
        } catch (_) {}

        setState(() {
          _attachments.add(_MobileAttachmentItem(
            type: _MobileAttachmentType.image,
            name: xFile.name,
            size: fileSize,
            image: chatImage,
            file: file,
            uploadStatus: _MobileUploadStatus.success,
          ));
        });
      }

      // 确保模型支持图片
      _ensureModelSupportsImages();
      debugPrint('[MobileAI] 选择了 ${xFiles.length} 张图片');
    } catch (e) {
      debugPrint('[MobileAI] 选择图片失败: $e');
      _showToast('选择图片失败');
    } finally {
      if (mounted) setState(() => _isAttachmentLoading = false);
    }
  }

  Future<void> _pickFiles() async {
    setState(() => _isAttachmentLoading = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.custom,
        allowedExtensions: [
          'pdf',
          'doc',
          'docx',
          'txt',
          'md',
          'xls',
          'xlsx',
          'ppt',
          'pptx',
        ],
        withData: false,
      );
      if (result == null || result.files.isEmpty) return;

      for (final pickedFile in result.files) {
        final filePath = pickedFile.path;
        if (filePath == null || filePath.isEmpty) continue;

        final file = File(filePath);
        if (!file.existsSync()) continue;

        final fileSize = file.lengthSync();

        setState(() {
          _attachments.add(_MobileAttachmentItem(
            type: _MobileAttachmentType.file,
            name: pickedFile.name,
            size: fileSize,
            image: null,
            file: file,
            uploadStatus: _MobileUploadStatus.success,
          ));
        });
      }

      // 确保模型支持附件
      _ensureModelSupportsImages();
      debugPrint('[MobileAI] 选择了 ${result.files.length} 个文件');
    } catch (e) {
      debugPrint('[MobileAI] 选择文件失败: $e');
      _showToast('选择文件失败');
    } finally {
      if (mounted) setState(() => _isAttachmentLoading = false);
    }
  }

  void _showToast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor =
        isDark ? const Color(0xFF2C2C2C) : const Color(0xFFF9F9F9);
    final cardBorderColor =
        isDark ? const Color(0xFF444444) : const Color(0xFFF0F0F0);

    return GestureDetector(
      onTap: () {
        // 关闭输入法等行为（如有需要）
      },
      child: Padding(
        padding: EdgeInsets.only(
          left: 12,
          right: 12,
          top: 8,
          bottom: bottomPadding + 8,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: cardBorderColor,
            ),
          ),
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Input row — 自填浅色、自圆角，不带外边框
              TextField(
                controller: _controller,
                focusNode: _focusNode,
                maxLines: 8,
                minLines: 3,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _submit(),
                // 小图：亮色模式输入区与卡片同底，不填充；暗色模式保留深灰输入壳
                decoration: InputDecoration(
                  hintText: '在小马笔记可以问或找到每一件事...',
                  hintStyle: TextStyle(
                    color: Theme.of(context).hintColor,
                    fontSize: 13,
                  ),
                  filled: false,
                  fillColor: null,
                  hoverColor: Colors.transparent,
                  focusColor: Colors.transparent,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 10),
              // 附件预览区域
              if (_attachments.isNotEmpty) _buildAttachmentPreviewArea(),
              // Toolbar row: 模型 / 深度思考 / 联网搜索 / 附件 / 发送
              SizedBox(
                height: 36,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          if (widget.agentMode)
                            const Expanded(child: AgentModelSettingsButton())
                          else ...[
                            _modelButton(context),
                            const SizedBox(width: 3),
                            _featureButton(
                              context: context,
                              label: '深度思考',
                              icon: Icons.psychology,
                              isEnabled: _isDeepThinkingEnabled,
                              onTap: () => setState(
                                () => _isDeepThinkingEnabled =
                                    !_isDeepThinkingEnabled,
                              ),
                            ),
                            const SizedBox(width: 3),
                            _featureButton(
                              context: context,
                              label: '联网搜索',
                              icon: Icons.language,
                              isEnabled: _isWebSearchEnabled,
                              onTap: () => setState(
                                () =>
                                    _isWebSearchEnabled = !_isWebSearchEnabled,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    _buildAttachmentButton(context),
                    _buildSendButton(context),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 发送按钮
  Widget _buildSendButton(BuildContext context) {
    final isSending = widget.isSending;
    return GestureDetector(
      onTap: isSending ? null : _submit,
      child: SizedBox(
        width: 28,
        height: 28,
        child: Center(
          child: isSending
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator.adaptive(
                    strokeWidth: 2,
                  ),
                )
              : const FlowySvg(
                  FlowySvgs.m_ai_send_m,
                  size: Size.square(24),
                  blendMode: null,
                ),
        ),
      ),
    );
  }

  /// 构建附件预览区域
  Widget _buildAttachmentPreviewArea() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.black.withValues(alpha: 0.2)
            : Colors.grey.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.attach_file,
                size: 14,
                color: Theme.of(context).hintColor,
              ),
              const SizedBox(width: 4),
              Text(
                '${_attachments.length} 个附件',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).hintColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _attachments
                .map((attachment) => _buildAttachmentItem(attachment))
                .toList(),
          ),
        ],
      ),
    );
  }

  /// 构建单个附件项
  Widget _buildAttachmentItem(_MobileAttachmentItem attachment) {
    final extension = attachment.name.split('.').last.toLowerCase();
    final isImage = attachment.type == _MobileAttachmentType.image;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      constraints: const BoxConstraints(maxWidth: 140),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.1)
            : Colors.white.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.1)
              : Colors.grey.withValues(alpha: 0.2),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 文件类型图标
          Icon(
            isImage ? Icons.image : _getFileIcon(extension),
            size: 18,
            color: isImage ? Colors.red : Colors.blue,
          ),
          const SizedBox(width: 6),
          // 文件名
          Flexible(
            child: Text(
              attachment.name,
              style: const TextStyle(fontSize: 11),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 4),
          // 删除按钮
          GestureDetector(
            onTap: () => _removeAttachment(attachment),
            child: Icon(
              Icons.close,
              size: 14,
              color: Theme.of(context).hintColor,
            ),
          ),
        ],
      ),
    );
  }

  /// 获取文件类型图标
  IconData _getFileIcon(String extension) {
    switch (extension) {
      case 'pdf':
        return Icons.picture_as_pdf;
      case 'doc':
      case 'docx':
        return Icons.description;
      case 'xls':
      case 'xlsx':
        return Icons.table_chart;
      case 'ppt':
      case 'pptx':
        return Icons.slideshow;
      case 'txt':
      case 'md':
        return Icons.text_snippet;
      default:
        return Icons.insert_drive_file;
    }
  }

  /// 移除附件
  void _removeAttachment(_MobileAttachmentItem attachment) {
    setState(() {
      _attachments.remove(attachment);
    });
    debugPrint('[MobileAI] 移除了附件: ${attachment.name}');
  }
}

/// 附件类型枚举
enum _MobileAttachmentType {
  image,
  file,
}

/// 上传状态枚举
enum _MobileUploadStatus {
  success,
  failed,
}

/// 附件项数据模型
class _MobileAttachmentItem {
  final _MobileAttachmentType type;
  final String name;
  final int? size;
  final ChatImage? image;
  final File? file;
  final _MobileUploadStatus uploadStatus;

  _MobileAttachmentItem({
    required this.type,
    required this.name,
    this.size,
    this.image,
    this.file,
    required this.uploadStatus,
  });
}
