import 'dart:async';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flowy_infra/platform_extension.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../application/agent_conversations.dart';
import '../application/agent_attachments.dart';
import '../application/agent_controller.dart';
import '../application/agent_definition.dart';
import '../application/agent_model_preferences.dart';
import 'agent_workspace.dart';
import 'agent_model_settings.dart';
import 'agent_artifact_library.dart';
import 'ai_mode_button.dart';
import '../application/agent_reference.dart';
import '../application/agent_starter_question.dart';
import 'agent_reference_field.dart';
import 'agent_composer.dart';
import 'agent_composer_input.dart';
import 'agent_conversation_sidebar.dart';
import 'agent_starter_welcome.dart';
import 'ai_conversation_layout.dart';

class AgentConversationsPage extends StatefulWidget {
  const AgentConversationsPage({
    super.key,
    this.conversations,
    this.onLegacy,
    this.controllerFactory,
    this.initialMessage = '',
    this.initialAttachments = const [],
  });
  final AgentConversations? conversations;
  final VoidCallback? onLegacy;
  final AgentController Function(AgentConversation, String)? controllerFactory;
  final String initialMessage;
  final List<PlatformFile> initialAttachments;
  @override
  State<AgentConversationsPage> createState() => _AgentConversationsPageState();
}

class _AgentConversationsPageState extends State<AgentConversationsPage> {
  late final sessions = widget.conversations ?? AgentConversations();
  late final input = TextEditingController(text: widget.initialMessage);
  final inputFocus = FocusNode();
  late final files = widget.initialAttachments.toList();
  final scaffold = GlobalKey<ScaffoldState>();
  AgentController? active;
  AgentDefinition? selectedAgent;
  String initialMessage = '';
  List<PlatformFile> initialFiles = [];
  final selectedReferences = <AgentReference>[];
  List<AgentReference> initialReferences = [];
  String thinking = AgentModelPreferences.defaultLevel;
  bool smart = true;
  String? uploadError;
  bool _canUseSharedKnowledge = false;
  bool _canUseSharedAgents = false;
  bool _blockedAgentDraft = false;
  bool wasRunning = false;
  bool revoked = false;

  @override
  void initState() {
    super.initState();
    AgentController.accountClearance.addListener(_revoke);
    AgentConversations.requestedConversation.addListener(_requested);
    AgentConversations.requestedPrompt.addListener(_prompt);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final access = WorkspaceAccess.maybeOf(context);
    _canUseSharedAgents = access?.agent.canUse ?? false;
    _canUseSharedKnowledge = access?.knowledge.canUse ?? false;
    if (!_canUseSharedAgents && selectedAgent?.isPersonalOrBuiltin == false) {
      _blockedAgentDraft = true;
      selectedAgent = null;
      smart = true;
    }
    if (_canUseSharedAgents) _blockedAgentDraft = false;
    if ((_canUseSharedAgents && uploadError == AgentController.agentDenied) ||
        (_canUseSharedKnowledge &&
            uploadError == AgentController.knowledgeDenied)) {
      uploadError = null;
    }
  }

  Future<void> _load() async {
    await sessions.load();
    if (!mounted) return;
    if (active != null &&
        !sessions.loading &&
        sessions.error == null &&
        !sessions.entries.any((row) => row.id == active!.chatId)) {
      _closeActive();
    }
    final thinking = await AgentModelPreferences.loadThinking();
    if (!mounted) return;
    setState(() => this.thinking = thinking);
    final id = AgentConversations.requestedConversation.value;
    if (id != null) {
      _selectRequested(id);
    } else if (active == null &&
        AgentConversations.requestedPrompt.value == null) {
      final background = sessions.entries
          .where((row) => AgentController.isRunningInBackground(row.id))
          .firstOrNull;
      if (background != null && !revoked) _open(background);
    }
    _prompt();
  }

  void _prompt() {
    final request = AgentConversations.requestedPrompt.value;
    if (request == null || revoked || sessions.loading) return;
    input.text = request.text;
    selectedReferences.clear();
    files
      ..clear()
      ..addAll(request.files);
    AgentConversations.requestedPrompt.value = null;
    unawaited(_create(send: true, forAutomation: request.automation));
  }

  void _requested() {
    final id = AgentConversations.requestedConversation.value;
    if (id == null || revoked) return;
    final row = sessions.entries.where((entry) => entry.id == id).firstOrNull;
    if (row == null) {
      if (!sessions.loading) {
        unawaited(_load());
      }
      return;
    }
    AgentConversations.requestedConversation.value = null;
    _open(row);
  }

  void _selectRequested(String id) {
    final row = sessions.entries.where((entry) => entry.id == id).firstOrNull;
    if (row != null && !revoked) {
      AgentConversations.requestedConversation.value = null;
      _open(row);
    }
  }

  void _revoke() {
    active?.removeListener(_activity);
    active?.detachView();
    active = null;
    selectedAgent = null;
    sessions.clear();
    input.clear();
    files.clear();
    selectedReferences.clear();
    initialReferences = [];
    if (mounted) setState(() => revoked = true);
  }

  void _activity() {
    if (wasRunning && active?.running == false) unawaited(_load());
    wasRunning = active?.running ?? false;
  }

  void _open(
    AgentConversation row, {
    String message = '',
    List<PlatformFile> attachments = const [],
    List<AgentReference> references = const [],
    bool useSelectedAgent = false,
  }) {
    if (active?.chatId == row.id) return;
    active?.removeListener(_activity);
    active?.detachView();
    active = AgentController.attachView(
      row.id,
      () =>
          widget.controllerFactory?.call(row, sessions.workspaceId!) ??
          AgentController(
            chatId: row.id,
            documentName: row.title,
            independent: true,
            collaborative: row.shared,
            initialThinking: thinking,
            service: sessions.service.forConversation(),
            workspaceId: sessions.workspace,
          ),
    );
    active!.canUseSharedAgents = _canUseSharedAgents;
    // Only explicit choices should become saved agent selections.
    if (useSelectedAgent &&
        selectedAgent != null &&
        (_canUseSharedAgents || selectedAgent!.isPersonalOrBuiltin)) {
      active!.configureAgent(selectedAgent!);
    }
    active!.addListener(_activity);
    wasRunning = active!.running;
    setState(() {
      initialMessage = message;
      initialFiles = attachments;
      initialReferences = references;
    });
    scaffold.currentState?.closeDrawer();
  }

  void _selectBuiltin(bool value) => setState(() {
        smart = value;
        selectedAgent =
            value ? AgentDefinition.smartReasoning : AgentDefinition.quick;
      });

  Future<void> _create({
    bool send = false,
    bool forAutomation = false,
    AgentStarterQuestion? starter,
    AgentConversationVisibility visibility =
        AgentConversationVisibility.private,
  }) async {
    final message = send ? starter?.question ?? input.text.trim() : '';
    final references = starter?.withReferences(selectedReferences) ??
        selectedReferences;
    if (send && message.isEmpty) return;
    if (send && _blockedAgentDraft) {
      setState(() => uploadError = AgentController.agentDenied);
      return;
    }
    if (send &&
        !_canUseSharedKnowledge &&
        references.any((item) => item.requiresSharedKnowledge)) {
      setState(() => uploadError = AgentController.knowledgeDenied);
      return;
    }
    final row = await sessions.create(message, visibility: visibility);
    if (!mounted || revoked || row == null) return;
    if (send && _blockedAgentDraft) {
      setState(() => uploadError = AgentController.agentDenied);
      return;
    }
    _open(
      row,
      message: message,
      attachments: send ? files.toList() : [],
      references: send ? references.toList() : [],
      useSelectedAgent: !forAutomation &&
          !(row.shared && selectedAgent?.privateWorkspaceAgent == true),
    );
    if (send) {
      input.clear();
      files.clear();
      selectedReferences.clear();
      selectedAgent = null;
      smart = true;
    }
  }

  Future<void> _delete(AgentConversation row) async {
    final identity = sessions.identity;
    final colors = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(row.shared ? '删除协作对话？' : '删除对话？'),
        content: Text(
          row.shared
              ? '删除后，所有成员都将无法再查看「${row.title}」的对话记录。此操作无法撤销。'
              : '「${row.title}」的对话记录将被永久删除。',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: colors.error,
              foregroundColor: colors.onError,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        revoked ||
        identity != sessions.identity) {
      return;
    }
    try {
      final removed = await sessions.remove(row);
      if (!mounted || revoked || identity != sessions.identity || !removed) {
        return;
      }
      AgentController.forgetViewSession(row.id);
      if (active?.chatId == row.id) _closeActive();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('对话已删除')));
    } catch (error) {
      if (!mounted || revoked || identity != sessions.identity) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('删除失败：${error is StateError ? error.message : error}'),
        ),
      );
    }
  }

  void _closeActive() {
    active?.removeListener(_activity);
    active?.detachView();
    setState(() {
      active = null;
      wasRunning = false;
      initialMessage = '';
      initialFiles = [];
      initialReferences = [];
    });
  }

  Future<void> _attach() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withData: true,
        type: FileType.custom,
        allowedExtensions: agentAttachmentExtensions,
      );
      if (!mounted || picked == null) return;
      _addAttachments(picked.files);
    } catch (e) {
      if (mounted) setState(() => uploadError = '$e');
    }
  }

  void _addAttachments(List<PlatformFile> picked) {
    if (revoked || active != null || sessions.creating) return;
    try {
      validateAgentAttachments([...files, ...picked]);
      setState(() {
        files.addAll(picked);
        uploadError = null;
      });
    } on StateError catch (e) {
      setState(() => uploadError = e.message);
    }
  }

  Future<List<AgentReference>> _loadReferences() async {
    final workspace = sessions.workspaceId;
    final identity = sessions.identity;
    if (workspace == null || revoked) throw StateError('请先加载工作区');
    final items = await sessions.service.references(workspace);
    if (revoked ||
        workspace != sessions.workspaceId ||
        identity != sessions.identity ||
        identity != await sessions.service.identity(workspace)) {
      throw StateError('账号或工作区已切换');
    }
    if (!_canUseSharedKnowledge) {
      return items.where((item) => !item.requiresSharedKnowledge).toList();
    }
    return items;
  }

  @override
  void dispose() {
    AgentController.accountClearance.removeListener(_revoke);
    AgentConversations.requestedConversation.removeListener(_requested);
    AgentConversations.requestedPrompt.removeListener(_prompt);
    active?.removeListener(_activity);
    active?.detachView();
    if (widget.conversations == null) sessions.dispose();
    input.dispose();
    inputFocus.dispose();
    super.dispose();
  }

  Widget _history() {
    return AgentConversationSidebar(
      entries: sessions.entries,
      selectedId: active?.chatId,
      loading: sessions.loading,
      enabled: !sessions.creating &&
          !revoked &&
          !sessions.loading &&
          sessions.deletingId == null,
      error: sessions.error,
      onOpen: _open,
      onDelete: _delete,
      deletingId: sessions.deletingId,
      onCreate: (visibility) => _create(visibility: visibility),
      footer:
          PlatformInfo.isDesktop ? const SizedBox.shrink() : _historyFooter(),
    );
  }

  Widget _historyFooter() {
    final theme = AppFlowyTheme.of(context);
    final muted = theme.textColorScheme.primary.withValues(alpha: .6);
    return Padding(
      padding: const EdgeInsets.all(8),
      child: TextButtonTheme(
        data: TextButtonThemeData(
          style: TextButton.styleFrom(
            splashFactory: NoSplash.splashFactory,
            foregroundColor: muted,
            textStyle:
                Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 12),
            alignment: Alignment.centerLeft,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AllAgentArtifactsButton(),
            if (widget.onLegacy != null)
              TextButton.icon(
                onPressed: widget.onLegacy,
                icon: const Icon(Icons.history, size: 17),
                label: const Text('旧对话（保留）'),
              ),
          ],
        ),
      ),
    );
  }

  KeyEventResult _submitKey(FocusNode _, KeyEvent event) {
    if (event is KeyDownEvent &&
        inputFocus.hasFocus &&
        event.logicalKey == LogicalKeyboardKey.enter &&
        !HardwareKeyboard.instance.isShiftPressed &&
        input.value.composing.isCollapsed) {
      if (!sessions.creating &&
          !sessions.loading &&
          !revoked &&
          sessions.deletingId == null) {
        unawaited(_create(send: true));
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _welcome() {
    final theme = AppFlowyTheme.of(context);
    final workspace = sessions.workspaceId;
    final identity = sessions.identity;
    final agent = selectedAgent ??
        (smart ? AgentDefinition.smartReasoning : AgentDefinition.quick);
    final enabled = !sessions.creating &&
        !sessions.loading &&
        !revoked &&
        sessions.deletingId == null;
    return LayoutBuilder(
      builder: (context, constraints) {
        return Column(
          children: [
            Expanded(
              child: AgentStarterWelcome(
                pageHeight: constraints.maxHeight,
                enabled: enabled,
                scope: (
                  identity,
                  agent.key,
                  agent.builtinScope,
                  _canUseSharedKnowledge,
                ),
                references: selectedReferences,
                load: workspace == null || identity == null || revoked
                    ? null
                    : () => sessions.service.starterQuestions(
                          workspace: workspace,
                          identity: identity,
                          agent: agent,
                          references: selectedReferences,
                        ),
                onPrompt: (starter) => _create(send: true, starter: starter),
              ),
            ),
            AgentComposerFrame(
              child: Focus(
                onKeyEvent: _submitKey,
                child: AgentReferenceField(
                  useAskAIIcon: true,
                  controller: input,
                  selected: selectedReferences,
                  hasUnavailableAgent: _blockedAgentDraft,
                  onDismissAgent: () => setState(() {
                    _blockedAgentDraft = false;
                    if (uploadError == AgentController.agentDenied) {
                      uploadError = null;
                    }
                  }),
                  canUseSharedKnowledge: _canUseSharedKnowledge,
                  onDismissKnowledge: () {
                    if (uploadError == AgentController.knowledgeDenied) {
                      setState(() => uploadError = null);
                    }
                  },
                  attachments: files,
                  onAttachmentRemoved: (file) =>
                      setState(() => files.remove(file)),
                  enabled: enabled,
                  smartMode: smart,
                  onModeChanged: _selectBuiltin,
                  load: _loadReferences,
                  onChanged: (items) => setState(
                    () => selectedReferences
                      ..clear()
                      ..addAll(items),
                  ),
                  builder: (field, referenceButton) => AgentComposer(
                    compact: true,
                    toolbarSpacing: AgentComposerFrame.toolbarSpacing,
                    bottomPadding: AgentComposerFrame.composerBottomPadding,
                    input: field,
                    inputFocus: inputFocus,
                    leading: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: theme.textColorScheme.primary
                              .withValues(alpha: .04),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: AiModeButton(
                          agentMode: smart,
                          onSelected: _selectBuiltin,
                          selectedAgent: selectedAgent,
                          loadAgents: () async {
                            final workspace = sessions.workspaceId ??
                                await sessions.workspace();
                            if (workspace == null) {
                              throw StateError('请先打开工作区');
                            }
                            final agents =
                                await sessions.service.agents(workspace);
                            if (workspace != await sessions.workspace()) {
                              throw StateError('工作区已切换，请重新选择智能体');
                            }
                            return agents
                                .where(
                                  (agent) =>
                                      agent.sourceTenantId == null &&
                                      (_canUseSharedAgents ||
                                          agent.isPersonalOrBuiltin),
                                )
                                .toList();
                          },
                          onAgentSelected: (agent) => setState(() {
                            if (!_canUseSharedAgents &&
                                !agent.isPersonalOrBuiltin) {
                              uploadError = AgentController.agentDenied;
                              return;
                            }
                            selectedAgent = agent;
                            smart = agent.smart;
                          }),
                          enabled: enabled,
                        ),
                      ),
                      AFIconButton(
                        tooltip: '上传文件',
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          minimumSize: const Size(30, 30),
                        ),
                        onPressed: enabled ? _attach : null,
                        visualDensity: VisualDensity.compact,
                        icon: const AIComposerAttachmentIcon(),
                      ),
                      referenceButton,
                    ],
                    modelSelector: selectedAgent?.sourceTenantId != null
                        ? const Text('共享方模型', style: TextStyle(fontSize: 12))
                        : AgentModelSettingsButton(
                            enabled: enabled,
                            workspaceId: sessions.workspaceId,
                            currentThinking: thinking,
                            onChanged: (_, level) async {
                              setState(() => thinking = level);
                            },
                          ),
                    actions: [
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: input,
                        builder: (context, value, _) => AIComposerSendButton(
                          sending: sessions.creating,
                          onPressed: enabled && value.text.trim().isNotEmpty
                              ? () => _create(send: true)
                              : null,
                        ),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AgentComposerInput(
                        controller: input,
                        focusNode: inputFocus,
                        enabled: enabled,
                        onImagePasted: (file) => _addAttachments([file]),
                      ),
                      if (uploadError != null)
                        Text(
                          uploadError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: sessions,
        builder: (context, _) {
          final shown = active;
          final content = revoked
              ? const Center(child: Text('账号或工作区已切换，请重新打开问 AI'))
              : shown == null
                  ? _welcome()
                  : AgentWorkspace(
                      key: ValueKey(shown),
                      controller: shown,
                      initialMessage: initialMessage,
                      initialAttachments: initialFiles,
                      initialReferences: initialReferences,
                      onInitialAccepted: () async {
                        if (!mounted || active != shown) return;
                        initialMessage = '';
                        initialFiles = [];
                        initialReferences = [];
                        await _load();
                      },
                    );
          return AIConversationLayout(
            scaffold: scaffold,
            history: _history(),
            content: content,
          );
        },
      );
}
