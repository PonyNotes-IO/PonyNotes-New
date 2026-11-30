import 'dart:async';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:file_picker/file_picker.dart';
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
import 'agent_reference_field.dart';
import 'agent_composer.dart';
import 'agent_conversation_sidebar.dart';
import 'agent_welcome.dart';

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
  AiProviderConfig? model;
  String thinking = AgentModelPreferences.defaultLevel;
  bool smart = true;
  String? uploadError;
  bool wasRunning = false;
  bool revoked = false;
  int suggestionSet = 0;

  @override
  void initState() {
    super.initState();
    AgentController.accountClearance.addListener(_revoke);
    AgentConversations.requestedConversation.addListener(_requested);
    AgentConversations.requestedPrompt.addListener(_prompt);
    unawaited(_load());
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
    if (id != null) _selectRequested(id);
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
    active?.dispose();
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
    bool? smartMode,
    bool useSelectedAgent = true,
  }) {
    if (active?.chatId == row.id) return;
    active?.removeListener(_activity);
    active?.dispose();
    active = widget.controllerFactory?.call(row, sessions.workspaceId!) ??
        AgentController(
          chatId: row.id,
          documentName: row.title,
          independent: true,
          collaborative: row.shared,
          initialThinking: thinking,
          service: sessions.service,
          workspaceId: () async => sessions.workspaceId,
        );
    if (model != null) active!.providerConfig = model;
    if (smartMode != null) active!.configureMode(smartMode);
    if (useSelectedAgent && smartMode != null && selectedAgent != null) {
      active!.configureAgent(selectedAgent!);
    }
    active!.addListener(_activity);
    wasRunning = false;
    setState(() {
      initialMessage = message;
      initialFiles = attachments;
      initialReferences = references;
    });
    scaffold.currentState?.closeDrawer();
  }

  Future<void> _create({
    bool send = false,
    bool forAutomation = false,
    AgentConversationVisibility visibility =
        AgentConversationVisibility.private,
  }) async {
    final message = send ? input.text.trim() : '';
    if (send && message.isEmpty) return;
    final row = await sessions.create(message, visibility: visibility);
    if (!mounted || revoked || row == null) return;
    _open(
      row,
      message: message,
      attachments: send ? files.toList() : [],
      references: send ? selectedReferences.toList() : [],
      smartMode: forAutomation || smart,
      useSelectedAgent: !forAutomation,
    );
    if (send) {
      input.clear();
      files.clear();
      selectedReferences.clear();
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
    active?.dispose();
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
      validateAgentAttachments([...files, ...picked.files]);
      setState(() {
        files.addAll(picked.files);
        uploadError = null;
      });
    } catch (e) {
      if (mounted) setState(() => uploadError = '$e');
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
    return items;
  }

  @override
  void dispose() {
    AgentController.accountClearance.removeListener(_revoke);
    AgentConversations.requestedConversation.removeListener(_requested);
    AgentConversations.requestedPrompt.removeListener(_prompt);
    active?.removeListener(_activity);
    active?.dispose();
    if (widget.conversations == null) sessions.dispose();
    input.dispose();
    inputFocus.dispose();
    super.dispose();
  }

  Widget _history() {
    final theme = AppFlowyTheme.of(context);
    final muted = theme.textColorScheme.primary.withValues(alpha: .6);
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
      onRefresh: _load,
      footer: Padding(
        padding: const EdgeInsets.all(8),
        child: TextButtonTheme(
          data: TextButtonThemeData(
            style: TextButton.styleFrom(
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
    final tertiary = theme.textColorScheme.primary.withValues(alpha: .42);
    final enabled = !sessions.creating &&
        !sessions.loading &&
        !revoked &&
        sessions.deletingId == null;
    return LayoutBuilder(
      builder: (context, constraints) {
        return Column(
          children: [
            Expanded(
              child: AgentWelcome(
                pageHeight: constraints.maxHeight,
                input: input,
                inputFocus: inputFocus,
                enabled: enabled,
                suggestionSet: suggestionSet,
                onSuggestionSetChanged: (value) =>
                    setState(() => suggestionSet = value),
              ),
            ),
            AgentComposerFrame(
              child: Focus(
                onKeyEvent: _submitKey,
                child: AgentReferenceField(
                  controller: input,
                  selected: selectedReferences,
                  enabled: enabled,
                  smartMode: smart,
                  onModeChanged: (value) => setState(() {
                    smart = value;
                    selectedAgent = value
                        ? AgentDefinition.smartReasoning
                        : AgentDefinition.quick;
                  }),
                  load: _loadReferences,
                  onChanged: (items) => setState(
                    () => selectedReferences
                      ..clear()
                      ..addAll(items),
                  ),
                  builder: (field, referenceButton) => AgentComposer(
                    compact: true,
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
                          selectedAgent: selectedAgent,
                          loadAgents: () async {
                            final workspace = sessions.workspaceId ??
                                await sessions.workspace();
                            if (workspace == null) throw StateError('请先打开工作区');
                            final agents =
                                await sessions.service.agents(workspace);
                            if (workspace != await sessions.workspace()) {
                              throw StateError('工作区已切换，请重新选择智能体');
                            }
                            return agents;
                          },
                          onAgentSelected: (agent) => setState(() {
                            selectedAgent = agent;
                            smart = agent.smart;
                          }),
                          enabled: enabled,
                        ),
                      ),
                      IconButton(
                        tooltip: '上传文件',
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          minimumSize: const Size(30, 30),
                        ),
                        onPressed: enabled ? _attach : null,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.attach_file, size: 18),
                      ),
                      referenceButton,
                    ],
                    modelSelector: selectedAgent?.sourceTenantId != null
                        ? const Text('共享方模型', style: TextStyle(fontSize: 12))
                        : AgentModelSettingsButton(
                            enabled: enabled,
                            currentConfig: model,
                            currentThinking: thinking,
                            onChanged: (config, level) async {
                              setState(() {
                                model = config;
                                thinking = level;
                              });
                            },
                          ),
                    actions: [
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: input,
                        builder: (context, value, _) => IconButton.filled(
                          tooltip: '发送消息',
                          onPressed: enabled && value.text.trim().isNotEmpty
                              ? () => _create(send: true)
                              : null,
                          style: IconButton.styleFrom(
                            backgroundColor: theme.textColorScheme.primary,
                            foregroundColor: theme.surfaceColorScheme.primary,
                            disabledBackgroundColor: theme
                                .textColorScheme.primary
                                .withValues(alpha: .12),
                            disabledForegroundColor:
                                theme.surfaceColorScheme.primary,
                            minimumSize: const Size(30, 30),
                            maximumSize: const Size(30, 30),
                            padding: EdgeInsets.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: sessions.creating
                              ? const SizedBox.square(
                                  dimension: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.arrow_upward,
                                  size: 18,
                                ),
                        ),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: input,
                        focusNode: inputFocus,
                        minLines: 1,
                        maxLines: 5,
                        enabled: enabled,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.5,
                          color: theme.textColorScheme.primary,
                        ),
                        decoration: InputDecoration(
                          hintText: '我可以帮你写代码、写作各种创意内容，请把你的任务交给我吧～',
                          hintMaxLines: 1,
                          hintStyle: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w400,
                            color: tertiary,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          contentPadding:
                              const EdgeInsets.only(top: 2, bottom: 8),
                          isDense: true,
                        ),
                      ),
                      if (files.isNotEmpty)
                        Wrap(
                          spacing: 8,
                          children: files
                              .map(
                                (f) => InputChip(
                                  label: Text(f.name),
                                  onDeleted: () =>
                                      setState(() => files.remove(f)),
                                ),
                              )
                              .toList(),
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
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 820;
            final content = revoked
                ? const Center(child: Text('账号或工作区已切换，请重新打开问 AI'))
                : active == null
                    ? _welcome()
                    : AgentWorkspace(
                        key: ValueKey(active),
                        controller: active!,
                        initialMessage: initialMessage,
                        initialAttachments: initialFiles,
                        initialReferences: initialReferences,
                        onInitialAccepted: () async {
                          initialMessage = '';
                          initialFiles = [];
                          await _load();
                        },
                      );
            return Scaffold(
              key: scaffold,
              backgroundColor:
                  AppFlowyTheme.of(context).surfaceColorScheme.primary,
              drawer: wide ? null : Drawer(child: SafeArea(child: _history())),
              appBar: wide
                  ? null
                  : AppBar(
                      title: const Text('问 AI'),
                      leading: IconButton(
                        tooltip: 'AI 历史会话',
                        icon: const Icon(Icons.menu),
                        onPressed: () => scaffold.currentState?.openDrawer(),
                      ),
                    ),
              body: Row(
                children: [
                  if (wide) ...[
                    SizedBox(width: 208, child: _history()),
                    VerticalDivider(
                      width: 1,
                      color: AppFlowyTheme.of(context)
                          .borderColorScheme
                          .primary
                          .withValues(alpha: .35),
                    ),
                  ],
                  Expanded(child: content),
                ],
              ),
            );
          },
        ),
      );
}
