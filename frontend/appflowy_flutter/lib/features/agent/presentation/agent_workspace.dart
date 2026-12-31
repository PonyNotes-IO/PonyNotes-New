import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:appflowy/ai/widgets/credit_reply_usage.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/core/helpers/url_launcher.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/settings/rounded_dropdown.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:markdown_widget/markdown_widget.dart';
import '../application/agent_controller.dart';
import '../application/agent_definition.dart';
import '../application/agent_starter_question.dart';
import '../application/agent_attachments.dart';
import '../application/agent_permissions.dart';
import 'agent_model_settings.dart';
import 'agent_workspace_controls.dart';
import 'agent_composer.dart';
import 'agent_composer_input.dart';
import 'ai_mode_button.dart';
import 'agent_artifact_panel.dart';
import '../application/agent_reference.dart';
import 'agent_reference_field.dart';
import 'agent_reference_preview.dart';
import 'agent_prompt_card.dart';
import 'agent_citation_syntax.dart';
import 'agent_reply_actions.dart';
import 'agent_starter_welcome.dart';
import 'agent_follow_up_questions.dart';

class AgentWorkspace extends StatefulWidget {
  const AgentWorkspace({
    super.key,
    required this.controller,
    this.initialMessage = '',
    this.initialImagePaths = const [],
    this.onInitialAccepted,
    this.initialAttachments = const [],
    this.initialReferences = const [],
    this.showModeSelector = true,
  });
  final AgentController controller;
  final String initialMessage;
  final List<String> initialImagePaths;
  final Future<void> Function()? onInitialAccepted;
  final List<PlatformFile> initialAttachments;
  final List<AgentReference> initialReferences;
  final bool showModeSelector;
  @override
  State<AgentWorkspace> createState() => _AgentWorkspaceState();
}

class _AgentWorkspaceState extends State<AgentWorkspace> {
  final input = TextEditingController();
  final inputFocus = FocusNode();
  final scroll = ScrollController();
  final attachments = <PlatformFile>[];
  final selectedReferences = <AgentReference>[];
  AgentController get agent => widget.controller;
  bool initialPending = false;
  bool artifactPanel = false;
  bool _artifactWide = false;
  String? selectedArtifact;
  bool get submitting => agent.submitting;
  String behavior = 'steer';
  late int clearanceVersion;
  bool _followOutput = true;
  bool _scrollScheduled = false;

  @override
  void initState() {
    super.initState();
    clearanceVersion = agent.clearanceVersion;
    agent.addListener(_clearRevokedContext);
    agent.addListener(_followConversation);
    initialPending = widget.initialMessage.isNotEmpty &&
        !agent.submitting &&
        agent.messages.isEmpty;
    if (initialPending) input.text = widget.initialMessage;
    attachments.addAll(widget.initialAttachments);
    selectedReferences.addAll(widget.initialReferences);
    WidgetsBinding.instance
        .addPostFrameCallback((_) => unawaited(_openDocument()));
    _scrollToLatest();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final access = WorkspaceAccess.maybeOf(context);
    agent.canUseSharedAgents = access?.agent.canUse ?? !agent.independent;
    agent.canUseSharedKnowledge =
        access?.knowledge.canUse ?? !agent.independent;
    if (agent.canUseSharedKnowledge &&
        agent.error == AgentController.knowledgeDenied) {
      agent.error = null;
    }
  }

  void _followConversation() {
    if (_followOutput) _scrollToLatest();
  }

  void _scrollToLatest() {
    if (_scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (mounted && _followOutput && scroll.hasClients) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
      }
    });
  }

  void _clearRevokedContext() {
    if (clearanceVersion == agent.clearanceVersion) return;
    clearanceVersion = agent.clearanceVersion;
    input.clear();
    attachments.clear();
    selectedReferences.clear();
    initialPending = false;
    artifactPanel = false;
    selectedArtifact = null;
  }

  @override
  void dispose() {
    agent.removeListener(_clearRevokedContext);
    agent.removeListener(_followConversation);
    input.dispose();
    inputFocus.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> _openDocument() async {
    if (!mounted) return;
    try {
      final paths =
          initialPending ? widget.initialImagePaths : const <String>[];
      for (final path in paths) {
        final file = File(path);
        if (await file.length() > 5 * 1024 * 1024) {
          throw StateError('图片不超过 5 MB');
        }
        final bytes = await file.readAsBytes();
        if (!mounted) return;
        setState(
          () => attachments.add(
            PlatformFile(
              name: file.uri.pathSegments.last,
              size: bytes.length,
              bytes: bytes,
            ),
          ),
        );
      }
      await agent.connect();
      if (!mounted || !agent.connected || !initialPending) return;
      if (agent.messages.isEmpty) {
        await _send();
      } else {
        initialPending = false;
        input.clear();
        attachments.clear();
        selectedReferences.clear();
        await widget.onInitialAccepted?.call();
      }
    } catch (e) {
      agent.error = '$e';
      agent.changed();
    }
  }

  Future<void> _send([AgentStarterQuestion? starter]) async {
    final draft = input.value;
    final draftText = draft.text.trim();
    final text = starter?.question ?? draftText;
    if (text.isEmpty || submitting || agent.connecting) return;
    final references =
        starter?.withReferences(selectedReferences) ?? selectedReferences;
    if (agent.blockUnavailableSelections(references)) return;
    setState(() {
      _followOutput = true;
    });
    _scrollToLatest();
    await agent.submit(
      () => _submit(
        draft,
        text,
        references,
        preserveInput: starter != null && draftText != text,
      ),
    );
  }

  Future<void> _submit(
    TextEditingValue draft,
    String text,
    List<AgentReference> references, {
    required bool preserveInput,
  }) async {
    final version = agent.clearanceVersion;
    final initial = initialPending;
    final onInitialAccepted = widget.onInitialAccepted;
    final files = <Map<String, dynamic>>[];
    var accepted = false;
    try {
      validateAgentAttachments(attachments);
      for (final file in attachments) {
        files.add({
          'file_name': file.name,
          'file_size': file.size,
          'data': base64Encode(file.bytes!),
        });
      }
      if (!preserveInput) input.clear();
      accepted = await agent.send(
        text,
        behavior: agent.running ? behavior : 'prompt',
        attachments: files,
        contextReferences: references.toList(),
        initialRequest: initial ? agent.chatId : null,
      );
      if (accepted && version == agent.clearanceVersion) {
        if (mounted) {
          attachments.clear();
          selectedReferences.clear();
          initialPending = false;
        }
        if (initial) await onInitialAccepted?.call();
      }
    } catch (e) {
      agent.error = '$e';
      agent.changed();
    } finally {
      if (!accepted &&
          mounted &&
          version == agent.clearanceVersion &&
          input.text.isEmpty) {
        input.value = draft;
      }
    }
  }

  Future<void> _attach() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withData: true,
      type: FileType.custom,
      allowedExtensions: agentAttachmentExtensions,
    );
    if (!mounted || result == null) return;
    _addAttachments(result.files);
  }

  void _addAttachments(List<PlatformFile> files) {
    if (submitting || agent.running) return;
    try {
      validateAgentAttachments([...attachments, ...files]);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(agentDisplayText('$e'))),
      );
      return;
    }
    setState(() => attachments.addAll(files));
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return ListenableBuilder(
      listenable: agent,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final artifactWide = constraints.maxWidth >= 960;
          _artifactWide = artifactWide;
          return ColoredBox(
            color: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFF191919)
                : Colors.white,
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 884),
                      child: Column(
                        children: [
                          Expanded(
                            child: agent.messages.isEmpty &&
                                    !agent.running &&
                                    !agent.connecting
                                ? _empty(constraints.maxHeight)
                                : _timeline(theme),
                          ),
                          if (agent.interactions.isNotEmpty)
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: constraints.maxHeight * .48,
                              ),
                              child: SingleChildScrollView(
                                child: _approval(agent.interactions.first),
                              ),
                            ),
                          if (agent.prompts.isNotEmpty && !agent.canControlRun)
                            const Padding(
                              padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
                              child: Text('等待当前发言成员回答或确认操作'),
                            ),
                          if (agent.prompts.isNotEmpty && agent.canControlRun)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: constraints.maxHeight * .5,
                                ),
                                child: SingleChildScrollView(
                                  child: AgentPromptCard(
                                    key:
                                        ValueKey(agent.prompts.values.first.id),
                                    prompt: agent.prompts.values.first,
                                    onStop: agent.stop,
                                    onAnswer: (response) => agent.answerPrompt(
                                      agent.prompts.values.first,
                                      response,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (agent.notice != null)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 4,
                              ),
                              child: Text(
                                agent.notice!,
                                style: TextStyle(
                                  color: theme.textColorScheme.secondary,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          if (agent.error != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                20,
                                8,
                                20,
                                0,
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.error_outline,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: SelectableText(
                                      agentDisplayText(agent.error!),
                                      style: TextStyle(
                                        color:
                                            Theme.of(context).colorScheme.error,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                  if (!agent.connected &&
                                      !agent.connecting &&
                                      agent.messages.isNotEmpty)
                                    TextButton(
                                      onPressed: agent.connect,
                                      child: const Text('重新连接'),
                                    ),
                                ],
                              ),
                            ),
                          if (agent.queuedInputs.isNotEmpty)
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              child: Text(
                                '待处理 ${agent.queuedInputs.length} 条补充',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          if (agent.prompts.isEmpty) _composer(),
                        ],
                      ),
                    ),
                  ),
                ),
                if (artifactWide && artifactPanel) ...[
                  const VerticalDivider(width: 1),
                  SizedBox(
                    width: constraints.maxWidth >= 1280 ? 460 : 400,
                    child: AgentArtifactPanel(
                      artifacts: agent.savedArtifacts,
                      onSync: agent.syncArtifact,
                      initialKey: selectedArtifact,
                      onClose: () => setState(() => artifactPanel = false),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  void _openArtifact(String key) {
    if (_artifactWide) {
      setState(() {
        selectedArtifact = key;
        artifactPanel = true;
      });
      return;
    }
    final clearance = agent.clearanceVersion;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .88,
        child: ListenableBuilder(
          listenable: agent,
          builder: (_, __) {
            if (clearance != agent.clearanceVersion) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (sheetContext.mounted) {
                  Navigator.of(sheetContext).pop();
                }
              });
              return const SizedBox.shrink();
            }
            return AgentArtifactPanel(
              artifacts: agent.savedArtifacts,
              onSync: agent.syncArtifact,
              initialKey: key,
              onClose: () => Navigator.of(sheetContext).pop(),
            );
          },
        ),
      ),
    );
  }

  Widget _empty(double pageHeight) {
    final retry = !agent.connected && agent.error != null
        ? Padding(
            padding: const EdgeInsets.only(top: 20),
            child: OutlinedButton(
              onPressed: agent.connect,
              child: const Text('重试'),
            ),
          )
        : null;
    if (agent.independent) {
      final definition = agent.selectedAgent ??
          (agent.mode == 'quick-answer'
              ? AgentDefinition.quick
              : AgentDefinition.smartReasoning);
      return AgentStarterWelcome(
        pageHeight: pageHeight,
        enabled: agent.connected && !submitting && agent.prompts.isEmpty,
        scope: (
          agent.workspaceId,
          agent.chatId,
          agent.clearanceVersion,
          definition.key,
          definition.builtinScope,
          agent.canUseSharedKnowledge,
        ),
        references: selectedReferences,
        load: agent.connected && !initialPending
            ? () => agent.loadStarterQuestions(definition, selectedReferences)
            : null,
        onPrompt: _send,
        footer: retry,
      );
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.auto_awesome_outlined, size: 28),
            const SizedBox(height: 16),
            const Text(
              '把任务交给小马 Agent',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            const Text(
              '查找资料、比较笔记，或创建和整理页面、编辑数据库。需要修改时会按你的权限设置确认。',
              textAlign: TextAlign.center,
            ),
            if (retry != null) retry,
          ],
        ),
      ),
    );
  }

  Widget _timeline(AppFlowyThemeData theme) => Stack(
        children: [
          NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) {
              if (_followOutput) _scrollToLatest();
              return false;
            },
            child: NotificationListener<UserScrollNotification>(
              onNotification: (notification) {
                if (notification.depth != 0) return false;
                final following =
                    notification.direction != ScrollDirection.forward &&
                        notification.metrics.extentAfter == 0;
                if (following != _followOutput) {
                  setState(() => _followOutput = following);
                }
                return false;
              },
              child: LayoutBuilder(
                builder: (context, constraints) => ListView(
                  key: const Key('agent-timeline'),
                  controller: scroll,
                  padding: EdgeInsets.symmetric(
                    horizontal: AgentComposerFrame.horizontalInset(
                      constraints.maxWidth,
                    ),
                    vertical: 16,
                  ),
                  children: [
                    ..._messages(),
                    if (agent.activities.isNotEmpty)
                      _toolFlow(agent.activities.values.toList()),
                    if (agent.streamingText.isNotEmpty)
                      _markdown(agent.streamingText),
                    if (agent.running)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 12,
                              height: 12,
                              child:
                                  CircularProgressIndicator(strokeWidth: 1.5),
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                agent.prompts.isNotEmpty
                                    ? agent.prompts.values.first.kind ==
                                            'ask_user'
                                        ? '等待你的回答'
                                        : '等待你的确认'
                                    : agent.interactions.isNotEmpty
                                        ? '等待你的确认'
                                        : submitting && attachments.isNotEmpty
                                            ? '正在上传并准备附件…'
                                            : agent.progressText.isNotEmpty
                                                ? agent.progressText
                                                : '正在处理…',
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (!_followOutput)
            Positioned(
              right: 16,
              bottom: 12,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: theme.fillColorScheme.quaternary,
                  foregroundColor: theme.surfaceColorScheme.primary,
                ),
                onPressed: () {
                  setState(() => _followOutput = true);
                  _scrollToLatest();
                },
                icon: const Icon(Icons.arrow_downward, size: 16),
                label: const Text('回到最新'),
              ),
            ),
        ],
      );

  List<Widget> _messages() {
    final theme = AppFlowyTheme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final today = DateTime.now();
    DateTime? previousDay;
    final latestAnswer = agent.followUpsEnabled &&
            agent.connected &&
            !agent.running &&
            agent.prompts.isEmpty &&
            !agent.hasUnavailableAgent &&
            !agent.hasUnavailableKnowledge
        ? agent.messages.reversed
            .where((m) => m['role'] == 'assistant')
            .firstOrNull
        : null;
    final rows = <Widget>[];
    for (final message in agent.messages) {
      final role = message['role'];
      if (role != 'user' && role != 'assistant') continue;
      final time = agentMessageTime(message);
      if (time != null && !DateUtils.isSameDay(time, previousDay)) {
        previousDay = time;
        final day = DateUtils.isSameDay(time, today)
            ? '今天'
            : localizations.formatShortDate(time);
        final clock = localizations.formatTimeOfDay(
          TimeOfDay.fromDateTime(time),
          alwaysUse24HourFormat: true,
        );
        rows.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              '$day $clock',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: theme.textColorScheme.secondary,
              ),
            ),
          ),
        );
      }
      final text = _messageText(message);
      rows.add(
        Padding(
          key: message['id'] is String
              ? ValueKey((role, message['id']))
              : ObjectKey(message),
          padding: EdgeInsets.only(bottom: role == 'user' ? 28 : 22),
          child: role == 'user'
              ? _userMessage(message, text)
              : _assistantMessage(
                  message,
                  text,
                  identical(message, latestAnswer),
                ),
        ),
      );
      if (message['library_search']
          case {'documents': int docs, 'faq': int faq}) {
        final matches = [
          if (docs > 0) '$docs 条文档片段',
          if (faq > 0) '$faq 条问答',
        ];
        rows.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              matches.isEmpty ? '已检索知识库，未找到相关资料' : '知识库命中：${matches.join('、')}',
              style: TextStyle(
                fontSize: 13,
                color: theme.textColorScheme.secondary,
              ),
            ),
          ),
        );
      }
    }
    return rows;
  }

  Widget _userMessage(Map<String, dynamic> message, String text) {
    final theme = AppFlowyTheme.of(context);
    final foreground = theme.textColorScheme.primary;
    final background = Color.alphaBlend(
      foreground.withValues(alpha: .06),
      theme.surfaceColorScheme.primary,
    );
    final mentions =
        (message['mentioned_items'] as List? ?? []).whereType<Map>().where(
              (item) =>
                  agent.canUseSharedKnowledge ||
                  item['kind'] == 'note' ||
                  item['visibility'] == 'private',
            );
    return FractionallySizedBox(
      widthFactor: .84,
      alignment: Alignment.centerRight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (mentions.isNotEmpty)
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final item in mentions)
                  Chip(
                    backgroundColor: background,
                    side: BorderSide(color: foreground.withValues(alpha: .08)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                    visualDensity: const VisualDensity(vertical: -3),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    labelPadding: const EdgeInsetsDirectional.only(start: 5),
                    avatarBoxConstraints:
                        const BoxConstraints.tightFor(width: 14, height: 14),
                    avatar: Icon(
                      switch (item['kind']) {
                        'base' => Icons.menu_book_outlined,
                        'file' => Icons.folder_outlined,
                        'workspace' => Icons.workspaces_outline,
                        _ => Icons.insert_drive_file_outlined,
                      },
                      color: foreground.withValues(alpha: .65),
                      size: 14,
                    ),
                    labelStyle: TextStyle(fontSize: 12, color: foreground),
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 200),
                      child: Text(
                        '${item['name'] ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
              ],
            ),
          if (text.isNotEmpty) ...[
            if (mentions.isNotEmpty) const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(8),
              ),
              child: _markdown(text, message: message),
            ),
          ],
          ..._messageAttachments(message),
        ],
      ),
    );
  }

  Widget _assistantMessage(
    Map<String, dynamic> message,
    String text,
    bool showFollowUps,
  ) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message['agent_steps'] is List)
            _historyTools(message['agent_steps'] as List),
          if (message['local_activities'] is List<AgentActivity>)
            _toolFlow(message['local_activities'] as List<AgentActivity>),
          if (text.isNotEmpty) _markdown(text, message: message),
          ..._referenceLinks(message['knowledge_references']),
          for (final prompt
              in (message['prompt_history'] as List? ?? []).whereType<Map>())
            if (prompt['kind'] == 'ask_user' &&
                prompt['status'] != 'pending' &&
                prompt['status'] != 'suspended')
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '${(prompt['request'] as Map?)?['question'] ?? '补充信息'}\n${_promptAnswer(prompt)}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
          ..._artifactLinks(message),
          if (message['is_completed'] != false)
            CreditReplyUsage(message: message),
          if (text.trim().isNotEmpty && message['is_completed'] != false)
            AgentReplyActions(
              agent: agent,
              message: message,
              text: text,
            ),
          if (message['id'] case final String id
              when showFollowUps &&
                  text.trim().isNotEmpty &&
                  message['is_completed'] != false)
            AgentFollowUpQuestions(
              key: ValueKey(
                (
                  agent,
                  agent.clearanceVersion,
                  id,
                  agent.canUseSharedAgents,
                  agent.canUseSharedKnowledge,
                ),
              ),
              load: (regenerate) => agent.loadFollowUpQuestions(id, regenerate),
              onQuestion: submitting ? null : _send,
            ),
        ],
      );

  List<Widget> _messageAttachments(Map<String, dynamic> message) {
    final files = [
      ...(message['attachments'] as List? ?? []).whereType<Map>(),
      ...(message['images'] as List? ?? []).whereType<Map>().map(
            (image) => {
              'file_name': image['file_name'] ?? '图片',
              'status': 'image',
            },
          ),
    ];
    if (files.isEmpty) return [];
    final theme = AppFlowyTheme.of(context);
    return [
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: files.map((file) {
          final status = switch (file['status']) {
            'pending' => '待上传',
            'uploading' => '正在上传',
            'uploaded' || 'processing' => '解析中',
            'ready' => '解析完成',
            'failed' => '解析失败',
            'expired' => '附件已过期',
            'unconfirmed' => '上传未确认',
            'image' => '图片',
            _ => '已上传',
          };
          final uploaded = file['uploaded'] is num
              ? (file['uploaded'] as num).toInt()
              : null;
          final progressLabel =
              file['status'] == 'uploading' && uploaded != null
                  ? ' · $uploaded%'
                  : '';
          final failed =
              ['failed', 'expired', 'unconfirmed'].contains(file['status']);
          final size =
              file['file_size'] is num ? (file['file_size'] as num).toInt() : 0;
          final sizeLabel = size == 0
              ? ''
              : size < 1024 * 1024
                  ? ' · ${(size / 1024).ceil()} KB'
                  : ' · ${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
          final name = '${file['file_name'] ?? '附件'}';
          return Tooltip(
            message:
                '$name\n$status${file['error_message'] is String ? '\n${file['error_message']}' : ''}',
            child: Container(
              constraints: const BoxConstraints(maxWidth: 280),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                border: Border.all(color: Theme.of(context).dividerColor),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    failed ? Icons.error_outline : Icons.description_outlined,
                    size: 18,
                    color: failed
                        ? theme.textColorScheme.error
                        : theme.textColorScheme.action,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                        Text(
                          '$status$progressLabel$sizeLabel',
                          style: TextStyle(
                            fontSize: 12,
                            color: failed
                                ? theme.textColorScheme.error
                                : theme.textColorScheme.secondary,
                          ),
                        ),
                        if (file['status'] == 'uploading' && uploaded != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: LinearProgressIndicator(
                              value: uploaded / 100,
                              minHeight: 3,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }).toList(),
      ),
      if (agent.canRetryUpload &&
          files.any((file) => file['status'] == 'unconfirmed'))
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed:
                submitting ? null : () => agent.submit(agent.retryUpload),
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('重新上传'),
          ),
        ),
    ];
  }

  Widget _toolFlow(List<AgentActivity> activities) {
    if (agent.hasUnavailableKnowledge) {
      activities = activities
          .where(
            (activity) =>
                !AgentController.knowledgeTools.contains(activity.name),
          )
          .toList();
    }
    if (activities.isEmpty) return const SizedBox.shrink();
    final failed = activities.where((a) => a.status == 'failed').length;
    final running = activities
        .where((a) => a.status == 'running' || a.status == 'waiting')
        .toList();
    final searchCompleted = running.isEmpty &&
        failed == 0 &&
        activities.every(
          (activity) => const {
            'search_library',
            'search_knowledge',
            'search_notes',
            'web_search',
          }.contains(activity.name),
        );
    return ExpansionTile(
      key: ValueKey('tool-flow-${activities.first.id}'),
      tilePadding: EdgeInsets.zero,
      minTileHeight: 32,
      shape: const Border(),
      collapsedShape: const Border(),
      title: searchCompleted
          ? Builder(
              builder: (context) {
                final controller = ExpansibleController.of(context);
                final muted =
                    AppFlowyTheme.of(context).textColorScheme.secondary;
                return ListenableBuilder(
                  listenable: controller,
                  builder: (_, __) => Row(
                    children: [
                      Text(
                        '检索完成',
                        style: TextStyle(fontSize: 13, color: muted),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        controller.isExpanded
                            ? Icons.expand_more
                            : Icons.chevron_right,
                        size: 16,
                        color: muted,
                      ),
                    ],
                  ),
                );
              },
            )
          : Text(
              running.isNotEmpty
                  ? '${_toolName(running.last.name)} · ${running.last.status == 'waiting' ? '等待确认' : '进行中'}'
                  : '已完成 ${activities.length} 项操作${failed == 0 ? '' : '，$failed 项失败'}',
              style: const TextStyle(fontSize: 13),
            ),
      trailing: searchCompleted ? const SizedBox.shrink() : null,
      leading: searchCompleted
          ? null
          : Icon(
              running.isNotEmpty
                  ? Icons.more_horiz
                  : failed > 0
                      ? Icons.error_outline
                      : Icons.check_circle_outline,
              size: 18,
            ),
      children: activities.map(_activity).toList(),
    );
  }

  String _promptAnswer(Map prompt) {
    final response =
        prompt['response'] is Map ? prompt['response'] as Map : const {};
    if (response['declined'] == true) return '已跳过';
    return [
      ...(response['selected'] as List? ?? []).map((v) => '$v'),
      if (response['text'] is String) response['text'] as String,
      if (response['values'] is Map)
        ...(response['values'] as Map)
            .entries
            .map((e) => '${e.key}：${e.value}'),
    ].join(' · ');
  }

  String _toolName(String name) =>
      const {
        'thinking': '分析问题',
        'todo_write': '更新任务计划',
        'search_knowledge': '检索知识库',
        'search_library': '检索知识库',
        'list_library_bases': '查看知识库列表',
        'list_library_documents': '查看知识库资料',
        'read_library_document': '阅读知识库原文',
        'read_document': '阅读资料',
        'list_documents': '查看资料列表',
        'query_knowledge_graph': '查询知识关系',
        'read_file': '读取文件',
        'attachment_parsing': '解析附件',
        'shell_exec': '执行任务',
        'shell_exec_async': '后台执行任务',
        'ask_user': '确认需求',
        'search_notes': '检索小马笔记',
        'write_sandbox_file': '生成文件',
        'edit_sandbox_file': '编辑文件',
        'web_search': '搜索网页',
        'get_page': '读取笔记',
        'create_page': '创建笔记',
        'append_content': '补充笔记',
        'update_page': '更新笔记',
      }[name] ??
      agentDisplayText(name);

  List<Widget> _artifactLinks(Map<String, dynamic> message) => [
        for (final file
            in (message['artifacts'] as List? ?? []).whereType<Map>())
          Builder(
            builder: (context) {
              final local = agent.artifactFiles[
                  agent.artifactKey('${message['id']}', file['index'] as int)];
              final status = switch ((file['cloud_url'], local)) {
                (String _, _) => '已同步云端',
                (_, null) => agent.artifactError == null ? '待保存' : '重试保存',
                _ => agent.collaborative ? '未同步，打开后重试' : '已保存本地',
              };
              return TextButton.icon(
                onPressed: local == null
                    ? (agent.savingArtifacts ? null : agent.retryArtifacts)
                    : () => _openArtifact(
                          '${agent.chatId}/${message['id']}/${file['index']}',
                        ),
                icon: const Icon(Icons.insert_drive_file_outlined, size: 18),
                label: Text(
                  '${file['file_name']} · $status',
                  overflow: TextOverflow.ellipsis,
                ),
              );
            },
          ),
      ];

  Widget _activity(AgentActivity activity) => ExpansionTile(
        tilePadding: EdgeInsets.zero,
        dense: true,
        leading: Icon(
          activity.status == 'completed'
              ? Icons.check
              : activity.status == 'failed'
                  ? Icons.error_outline
                  : Icons.search,
          size: 16,
        ),
        title: Text(
          _toolName(activity.name),
          style: const TextStyle(fontSize: 13),
        ),
        subtitle: Text(
          activity.status == 'completed'
              ? '已完成'
              : activity.status == 'failed'
                  ? '执行失败'
                  : activity.status == 'waiting'
                      ? '等待确认'
                      : '执行中',
          style: const TextStyle(fontSize: 12),
        ),
        children: [
          if (activity.before != null) _snapshot('修改前', activity.before!),
          if (activity.after != null) _snapshot('修改后', activity.after!),
          Align(
            alignment: Alignment.centerLeft,
            child: SelectableText(
              agentDisplayText(
                '${const JsonEncoder.withIndent('  ').convert(activity.arguments)}\n\n${activity.result}',
              ),
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      );

  Widget _historyTools(List steps) => _toolFlow([
        for (final step in steps.whereType<Map>())
          for (final call
              in (step['tool_calls'] as List? ?? []).whereType<Map>())
            _historyActivity(call),
      ]);

  AgentActivity _historyActivity(Map call) {
    final target = call['target'] is Map ? call['target'] as Map : call;
    final result = call['result'] is Map ? call['result'] as Map : const {};
    final activity = AgentActivity(
      id: '${call['id']}',
      name: '${target['tool_name'] ?? target['name'] ?? call['name']}',
      arguments: target['args'] is Map
          ? Map<String, dynamic>.from(target['args'] as Map)
          : {},
    )
      ..status = result['success'] == false ? 'failed' : 'completed'
      ..result = '${result['output'] ?? result['error'] ?? ''}';
    return activity;
  }

  Widget _snapshot(String title, String value) => ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(title, style: const TextStyle(fontSize: 13)),
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: SingleChildScrollView(
              child: SelectableText(
                agentDisplayText(value),
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
        ],
      );

  Widget _approval(Map<String, dynamic> request) => Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          border: Border.all(color: Theme.of(context).dividerColor),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '需要你确认 · ${request['title']}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (request['before'] is String)
              _snapshot('修改前', request['before'] as String),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: request['preview'] == null ? 150 : 220,
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  request['preview'] as String? ??
                      agentDisplayText(
                        const JsonEncoder.withIndent('  ')
                            .convert(request['arguments']),
                      ),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => agent.respond(request, false),
                  child: const Text('拒绝'),
                ),
                FilledButton(
                  onPressed: () => agent.respond(request, true),
                  child: const Text('允许这次'),
                ),
              ],
            ),
          ],
        ),
      );

  Future<void> _settings() => showDialog<void>(
        context: context,
        builder: (dialogContext) => ListenableBuilder(
          listenable: agent,
          builder: (_, __) => StatefulBuilder(
            builder: (_, setDialogState) => AlertDialog(
              title: const Text('对话设置'),
              content: SizedBox(
                width: 400,
                child: SingleChildScrollView(
                  child: AgentWorkspaceControls(
                    agent: agent,
                    leading: [
                      if (agent.running)
                        roundedDropdownButton<String>(
                          context: context,
                          value: behavior,
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(
                              value: 'steer',
                              child: Text('补充指令'),
                            ),
                            DropdownMenuItem(
                              value: 'follow_up',
                              child: Text('排队发送'),
                            ),
                          ],
                          onChanged: (value) =>
                              setDialogState(() => behavior = value!),
                        ),
                      FilterChip(
                        label: const Text('联网'),
                        selected: agent.webSearch,
                        onSelected: agent.running
                            ? null
                            : (value) {
                                agent.webSearch = value;
                                agent.changed();
                              },
                      ),
                      AFIconButton(
                        tooltip: '笔记工具设置',
                        icon: const Icon(Icons.tune, size: 20),
                        onPressed: agent.running || !agent.connected
                            ? null
                            : _toolSettings,
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('完成'),
                ),
              ],
            ),
          ),
        ),
      );

  Future<void> _toolSettings() async {
    final disabled = agent.permissions.disabledTools.toSet();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('小马 Agent 笔记工具'),
          content: SizedBox(
            width: 540,
            height: MediaQuery.sizeOf(context).height * .55,
            child: ListView(
              children: [
                CheckboxListTile(
                  title: const Text('文档编辑'),
                  subtitle: const Text('局部改写、保留格式、转换标题和批量编辑。其他权限不变。'),
                  tristate: true,
                  value: AgentPermissions.documentEditing
                          .every(disabled.contains)
                      ? false
                      : AgentPermissions.documentEditing.any(disabled.contains)
                          ? null
                          : true,
                  onChanged: (value) => setDialogState(() {
                    if (value == null) {
                      disabled.addAll(AgentPermissions.documentEditing);
                    } else {
                      disabled.removeAll(AgentPermissions.documentEditing);
                    }
                  }),
                ),
                const Divider(),
                for (final spec in agent.noteTools.toolSpecs)
                  CheckboxListTile(
                    value: !disabled.contains(spec.name),
                    title: Text(
                      spec.name,
                      style: const TextStyle(fontSize: 13),
                    ),
                    subtitle: Text(
                      spec.description,
                      style: const TextStyle(fontSize: 12),
                    ),
                    onChanged: (value) => setDialogState(
                      () => value == true
                          ? disabled.remove(spec.name)
                          : disabled.add(spec.name),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      try {
        await agent.configurePermissions(disabled: disabled);
      } catch (e) {
        agent.error = agentDisplayText('$e');
        agent.changed();
      }
    }
  }

  List<Widget> _referenceLinks(dynamic value) {
    final ids = <String>{};
    final links = <Widget>[];
    for (final reference
        in (value is List ? value : const []).whereType<Map>()) {
      final id = '${reference['knowledge_id'] ?? ''}';
      if (!ids.add(id)) continue;
      final source = agent.sources[id];
      if (source == null) continue;
      final url = '${source['url'] ?? ''}';
      links.add(
        TextButton.icon(
          onPressed: url.isEmpty ? null : () => _openLink(url),
          icon: const Icon(Icons.description_outlined, size: 16),
          label: Text(
            agentDisplayText('${source['title']}'),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }
    return links;
  }

  Future<void> _openLink(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      if (uri.scheme == 'ponynotes' && uri.host == 'knowledge-file') {
        final id = uri.queryParameters['id'];
        if (id == null) return;
        await showDialog<void>(
          context: context,
          builder: (_) => AgentReferencePreview(
            load: (page) => agent.loadReferenceFile(id, page),
          ),
        );
      } else if (uri.scheme == 'ponynotes' && uri.host == 'open') {
        final page = uri.queryParameters['viewId'];
        if (page == null) return;
        final result = await ViewBackendService.getView(page);
        result.fold(
          (view) => getIt<TabsBloc>().openTab(view),
          (error) => throw StateError(error.msg),
        );
      } else if (uri.scheme == 'https' || uri.scheme == 'http') {
        await afLaunchUri(uri);
      }
    } catch (e) {
      agent.error = '$e';
      agent.changed();
    }
  }

  Widget _composer() {
    final theme = AppFlowyTheme.of(context);
    return AgentComposerFrame(
      child: Focus(
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape &&
              agent.running) {
            unawaited(agent.stop());
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent &&
              inputFocus.hasFocus &&
              event.logicalKey == LogicalKeyboardKey.enter &&
              !HardwareKeyboard.instance.isShiftPressed &&
              input.value.composing.isCollapsed) {
            unawaited(_send());
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: AgentReferenceField(
          useAskAIIcon: agent.independent,
          controller: input,
          selected: selectedReferences,
          hasUnavailableAgent: agent.hasUnavailableAgent,
          onDismissAgent: agent.dismissUnavailableAgent,
          canUseSharedKnowledge: agent.canUseSharedKnowledge,
          hasUnavailableKnowledge: agent.hasUnavailableKnowledge,
          onDismissKnowledge: agent.dismissUnavailableKnowledge,
          attachments: attachments,
          onAttachmentRemoved: submitting
              ? null
              : (file) => setState(() => attachments.remove(file)),
          enabled: !submitting && !agent.running && !agent.connecting,
          smartMode: agent.mode == 'smart-reasoning',
          onModeChanged: widget.showModeSelector ? agent.configureMode : null,
          load: agent.loadReferences,
          onChanged: (items) => setState(
            () => selectedReferences
              ..clear()
              ..addAll(items),
          ),
          // Keep the reference button in the toolbar across the first send.
          builder: (field, referenceButton) => AgentComposer(
            compact: true,
            toolbarSpacing: AgentComposerFrame.toolbarSpacing,
            bottomPadding: AgentComposerFrame.composerBottomPadding,
            input: field,
            inputFocus: inputFocus,
            leading: [
              if (widget.showModeSelector)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.textColorScheme.primary.withValues(alpha: .04),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: AiModeButton(
                    agentMode: agent.mode == 'smart-reasoning',
                    selectedAgent: agent.selectedAgent,
                    loadAgents: agent.loadAgents,
                    onAgentSelected: agent.configureAgent,
                    enabled: !submitting,
                    onSelected: agent.configureMode,
                    onSettings: _settings,
                  ),
                ),
              AFIconButton(
                tooltip: '添加图片或文件',
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  minimumSize: const Size(30, 30),
                ),
                visualDensity: VisualDensity.compact,
                onPressed: submitting || agent.running ? null : _attach,
                icon: agent.independent
                    ? const AIComposerAttachmentIcon()
                    : const Icon(Icons.attach_file, size: 18),
              ),
              referenceButton,
            ],
            modelSelector: agent.selectedAgent?.sourceTenantId != null
                ? const Text('共享方模型', style: TextStyle(fontSize: 12))
                : AgentModelSettingsButton(
                    currentConfig: agent.providerConfig,
                    currentThinking:
                        agent.connected ? agent.thinkingLevel : null,
                    internalService: agent.internalService,
                    workspaceId: agent.workspaceId,
                    collaborative: agent.collaborative,
                    enabled: !agent.running && !agent.connecting && !submitting,
                    onChanged: (config, thinking) async {
                      await agent.configureModel(config, thinking);
                      if (!agent.connected) await agent.connect();
                    },
                  ),
            actions: [
              if (!widget.showModeSelector || !agent.canUseSharedAgents)
                AFIconButton(
                  tooltip: '对话设置',
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(30, 30),
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: _settings,
                  icon: const Icon(Icons.tune, size: 18),
                ),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: input,
                builder: (context, value, _) {
                  final hasText = value.text.trim().isNotEmpty;
                  final stop = agent.running && !hasText;
                  return AFIconButton.filled(
                    tooltip: stop
                        ? '停止任务'
                        : agent.running
                            ? '发送指令'
                            : '发送',
                    onPressed: stop
                        ? agent.stop
                        : agent.connecting || submitting || !hasText
                            ? null
                            : _send,
                    style: IconButton.styleFrom(
                      backgroundColor: theme.textColorScheme.primary,
                      foregroundColor: theme.surfaceColorScheme.primary,
                      disabledBackgroundColor:
                          theme.textColorScheme.primary.withValues(alpha: .12),
                      disabledForegroundColor: theme.surfaceColorScheme.primary,
                      minimumSize: const Size(30, 30),
                      maximumSize: const Size(30, 30),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: Icon(
                      stop ? Icons.stop_rounded : Icons.arrow_upward,
                      size: 18,
                    ),
                  );
                },
              ),
            ],
          ),
          child: AgentComposerInput(
            key: ValueKey(clearanceVersion),
            controller: input,
            focusNode: inputFocus,
            onImagePasted: submitting || agent.running
                ? null
                : (file) => _addAttachments([file]),
          ),
        ),
      ),
    );
  }

  String _messageText(Map<String, dynamic> message) {
    final content = message['content'];
    if (content is String) return content;
    return (content as List? ?? [])
        .whereType<Map>()
        .where((part) => part['type'] == 'text')
        .map((part) => part['text'] ?? '')
        .join('\n');
  }

  Widget _markdown(String text, {Map<String, dynamic>? message}) {
    final theme = AppFlowyTheme.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final isUser = message?['role'] == 'user';
    final codeBackground = Color.alphaBlend(
      theme.textColorScheme.action.withValues(alpha: dark ? .16 : .08),
      theme.surfaceColorScheme.primary,
    );
    final data = agentDisplayText(text);
    final config =
        (dark ? MarkdownConfig.darkConfig : MarkdownConfig.defaultConfig).copy(
      configs: [
        CodeConfig(
          style: TextStyle(
            color: theme.textColorScheme.primary,
            backgroundColor: codeBackground,
          ),
        ),
        PConfig(
          textStyle: TextStyle(
            fontSize: isUser ? 16 : 15,
            height: 1.6,
            color: theme.textColorScheme.primary,
          ),
        ),
        (dark ? PreConfig.darkConfig : const PreConfig()).copy(
          decoration: BoxDecoration(
            color: codeBackground,
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle: TextStyle(
            fontSize: 13,
            color: theme.textColorScheme.primary,
          ),
        ),
        LinkConfig(
          onTap: _openLink,
          style: TextStyle(color: theme.textColorScheme.action),
        ),
      ],
    );
    if (isUser) {
      return MarkdownBlock(
        data: data,
        config: config,
        generator: MarkdownGenerator(
          linesMargin: const EdgeInsets.symmetric(vertical: 4),
        ),
      );
    }
    return MarkdownWidget(
      data: data,
      config: config,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      markdownGenerator: MarkdownGenerator(
        blockSyntaxList: [AgentCitationBlockSyntax()],
        inlineSyntaxList: [
          AgentCitationSyntax(agent.sources, [
            ...(message?['knowledge_references'] as List? ?? agent.references)
                .whereType<Map>(),
            for (final step
                in (message?['agent_steps'] as List? ?? []).whereType<Map>())
              for (final call
                  in (step['tool_calls'] as List? ?? []).whereType<Map>())
                if (call['result'] is Map && call['result']['data'] is Map)
                  call['result']['data'] as Map,
            for (final activity in message == null
                ? agent.activities.values
                : (message['local_activities'] as List? ?? [])
                    .whereType<AgentActivity>())
              activity.resultData,
          ]),
        ],
      ),
    );
  }
}
