import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy/util/performance_trace.dart';
import 'package:appflowy/workspace/application/view/ai_chat_view_service.dart';
import 'package:flutter/foundation.dart';
import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:uuid/uuid.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'agent_artifacts.dart';
import 'agent_credits.dart';
import 'agent_internal_service.dart';
import 'agent_model_preferences.dart';
import 'agent_service.dart';
import 'agent_reference.dart';
import 'agent_starter_question.dart';
import 'agent_definition.dart';
import 'agent_error.dart';
import 'agent_note_bridge.dart';
import 'agent_permissions.dart';
import 'agent_prompt.dart';

class AgentActivity {
  AgentActivity({
    required this.id,
    required this.name,
    required this.arguments,
  });
  final String id;
  final String name;
  final Map<String, dynamic> arguments;
  String status = 'running';
  String result = '';
  Map<String, dynamic> resultData = {};
  String? before;
  String? after;
}

class AgentController extends ChangeNotifier {
  AgentController({
    required this.chatId,
    AgentService? service,
    AgentInternalService? internalService,
    Future<String?> Function()? workspaceId,
    this.mode = 'smart-reasoning',
    this.documentName = '',
    this.independent = false,
    this.collaborative = false,
    this.initialThinking,
    AgentArtifacts? artifacts,
    Map<String, dynamic> cloudArtifacts = const {},
  })  : service = service ?? AgentService(),
        internalService = internalService ?? AgentInternalService(),
        artifacts = artifacts ?? AgentArtifacts(),
        cloudArtifacts = Map<String, dynamic>.from(cloudArtifacts),
        _workspace = workspaceId ?? AIChatViewService.getCurrentWorkspaceId;
  static final _instances = <AgentController>{};
  static final _viewSessions = <String, AgentController>{};

  static AgentController attachView(
    String chatId,
    AgentController Function() create,
  ) {
    final controller = _viewSessions.putIfAbsent(chatId, create);
    controller._viewCount++;
    return controller;
  }

  static bool isRunningInBackground(String chatId) {
    final controller = _viewSessions[chatId];
    return controller != null &&
        controller._viewCount == 0 &&
        controller._hasWork;
  }

  static void forgetViewSession(String chatId) {
    _viewSessions.remove(chatId)?._closeIfIdle();
  }

  int _viewCount = 0;
  bool _cleanupScheduled = false;
  bool _submitting = false;
  bool get submitting => _submitting;

  bool get _hasWork =>
      connecting ||
      submitting ||
      running ||
      _streamOpen ||
      _stopping ||
      _historyRefresh != null ||
      savingArtifacts ||
      (connected && (interactions.isNotEmpty || prompts.isNotEmpty));

  void detachView() {
    _viewCount--;
    _closeIfIdle();
  }

  void _closeIfIdle() {
    if (_disposed || _viewCount != 0 || _cleanupScheduled) return;
    _cleanupScheduled = true;
    // ChangeNotifier cannot be disposed while delivering a stream update.
    scheduleMicrotask(() {
      _cleanupScheduled = false;
      if (_disposed || _viewCount != 0) return;
      if (identical(_viewSessions[chatId], this)) {
        if (_hasWork) return;
        _viewSessions.remove(chatId);
      }
      dispose();
    });
  }

  Future<void> submit<T>(Future<T> Function() action) async {
    if (submitting) return;
    _submitting = true;
    changed();
    try {
      await action();
    } finally {
      _submitting = false;
      changed();
    }
  }

  /// MCP controls the same live session as the UI; never creates a second run.
  static AgentController? forWorkspaceConversation(
    String workspace,
    String conversation,
  ) {
    for (final controller in _instances) {
      if (!controller._disposed &&
          controller._workspaceId == workspace &&
          controller.chatId == conversation) {
        return controller;
      }
    }
    return null;
  }

  static final accountClearance = ValueNotifier(0);
  static Future<void> revokeAll() async {
    await McpTools.revokeSessionState();
    final sessions = _viewSessions.values.toList();
    _viewSessions.clear();
    accountClearance.value++;
    await Future.wait(
      _instances.toList().map((controller) => controller.disconnect()),
    );
    for (final controller in sessions) {
      controller._closeIfIdle();
    }
  }

  final String chatId;
  final String documentName;
  final bool independent;
  bool collaborative;
  bool canControlRun = true;
  Future<void>? _historyRefresh;
  final String? initialThinking;
  final AgentService service;
  final AgentInternalService internalService;
  final Future<String?> Function() _workspace;
  final AgentArtifacts artifacts;
  final Map<String, dynamic> cloudArtifacts;
  String mode;
  AgentDefinition? selectedAgent;
  bool _modeSelected = false;
  bool cloudSync = false;
  bool savingArtifacts = false;
  bool _saveArtifactsAgain = false;
  String? artifactError;
  final artifactFiles = <String, File>{};
  final _cachedCloudUrls = <String, String>{};
  String get _storageKey => 'ponynotes.agent.artifacts.$_identity|$chatId';
  final messages = <Map<String, dynamic>>[];
  final activities = <String, AgentActivity>{};
  final sources = <String, Map<String, dynamic>>{};
  final references = <Map<String, dynamic>>[];
  final queuedInputs = <String>[];
  final _answerSegments = <String, String>{};
  final permissions = AgentPermissions();
  final interactions = <Map<String, dynamic>>[];
  final prompts = <String, AgentPrompt>{};
  String progressText = '';
  bool preparingNotes = false;
  final _handledCalls = <String>{};
  String _clientId = const Uuid().v4();
  Timer? _toolTimer;
  bool _pollingTools = false;
  int _notePollFailures = 0;
  String? _notePollError;
  int _toolEpoch = 0;
  bool _acceptNoteCalls = false;
  McpTools get noteTools {
    final epoch = _epoch, toolEpoch = _toolEpoch;
    return McpTools(
      endpoint: 'internal-agent',
      version: '1.0.0',
      isAgentChannel: true,
      forAskAi: true,
      agentName: () => '小马 Agent',
      isToolAllowed: (name) => !permissions.disabledTools.contains(name),
      isAuthorizationCurrent: () =>
          !_disposed && epoch == _epoch && toolEpoch == _toolEpoch && connected,
    );
  }

  StreamSubscription<Map<String, dynamic>>? _subscription;
  Completer<bool>? _acceptance;
  String? _pendingTurnId;
  bool _stopping = false;
  String? _workspaceId;
  String? get workspaceId => _workspaceId;
  String? _identity;
  String? activeMessageId;
  int _epoch = 0;
  int _run = 0;
  bool _disposed = false;
  bool _streamOpen = false;
  bool connected = false;
  bool connecting = false;
  bool running = false;
  bool followUpsEnabled = false;
  int clearanceVersion = 0;
  String? error;
  String? notice;
  String streamingText = '';
  String model = '';
  String thinkingLevel = AgentModelPreferences.defaultLevel;
  bool webSearch = false;
  AiProviderConfig? providerConfig;
  AgentCredits? credits;
  String? creditsError;
  bool _creditsInFlight = false;
  bool _creditsRefreshAgain = false;
  Map<String, dynamic>? sessionTokens;
  Timer? _attachmentPoll;
  int _attachmentPollTicks = 0;
  Map<String, dynamic>? _pendingRetry;

  static const agentDenied = '当前没有协作智能体权限，请先取消选择协作智能体再发送。';
  static const knowledgeDenied = '当前没有协作知识库权限，请先取消选择协作知识库再发送。';
  static const knowledgeTools = {
    'search_knowledge',
    'query_knowledge_graph',
    'list_documents',
    'read_document',
    'search_library',
    'list_library_bases',
    'list_library_documents',
    'read_library_document',
  };

  bool _canUseSharedAgents = true;
  bool _sharedAgentSelected = false;
  bool _blockedAgentDraft = false;
  bool _dismissAgent = false;
  bool get canUseSharedAgents => _canUseSharedAgents;
  set canUseSharedAgents(bool allowed) {
    if (allowed == _canUseSharedAgents) return;
    _canUseSharedAgents = allowed;
    if (!allowed) {
      final current = selectedAgent;
      if (current != null && !current.isPersonalOrBuiltin) {
        _blockedAgentDraft = _modeSelected;
        if (current.hasWorkspaceSettings || current.sourceTenantId != null) {
          webSearch = false;
        }
        selectedAgent = null;
        mode = 'smart-reasoning';
        _modeSelected = false;
      }
    } else {
      _blockedAgentDraft = false;
      if (error == agentDenied) error = null;
      if (_sharedAgentSelected && !_dismissAgent && connected && !running) {
        unawaited(_reloadHistory());
      }
    }
  }

  bool get hasUnavailableAgent =>
      !canUseSharedAgents &&
      !_dismissAgent &&
      (_sharedAgentSelected || _blockedAgentDraft);

  void dismissUnavailableAgent() {
    if (!hasUnavailableAgent) return;
    _dismissAgent = true;
    _blockedAgentDraft = false;
    _modeSelected = true;
    if (selectedAgent?.isPersonalOrBuiltin != true) selectedAgent = null;
    if (error == agentDenied) error = null;
    changed();
  }

  bool _canUseSharedKnowledge = true;
  bool get canUseSharedKnowledge => _canUseSharedKnowledge;
  set canUseSharedKnowledge(bool allowed) {
    if (_canUseSharedKnowledge == allowed) return;
    _canUseSharedKnowledge = allowed;
    _filterSources();
    if (connected && !running) unawaited(_reloadHistory());
  }

  bool _sharedKnowledgeSelected = false;
  bool _dismissKnowledge = false;

  bool get hasUnavailableKnowledge =>
      !canUseSharedKnowledge &&
      ((_sharedKnowledgeSelected && !_dismissKnowledge) ||
          (_pendingRetry?['references'] as List<AgentReference>? ?? const [])
              .any((item) => item.requiresSharedKnowledge));

  bool blockUnavailableSelections(List<AgentReference> selected) {
    if (hasUnavailableAgent) {
      error = agentDenied;
      changed();
      return true;
    }
    if (!hasUnavailableKnowledge &&
        (canUseSharedKnowledge ||
            !selected.any((item) => item.requiresSharedKnowledge))) {
      return false;
    }
    error = knowledgeDenied;
    changed();
    return true;
  }

  void dismissUnavailableKnowledge() {
    if (canUseSharedKnowledge) return;
    _dismissKnowledge = _sharedKnowledgeSelected;
    final retry = _pendingRetry;
    if (retry != null) {
      retry['references'] = (retry['references'] as List<AgentReference>)
          .where((item) => !item.requiresSharedKnowledge)
          .toList();
    }
    if (error == knowledgeDenied) error = null;
    changed();
  }

  /// Tests shorten this to observe polling without waiting for real parses.
  @visibleForTesting
  Duration attachmentPollInterval = const Duration(seconds: 3);

  /// True when the last submission was rejected before WeKnora accepted it, so
  /// the original bytes are still in memory and the message can be re-sent.
  bool get canRetryUpload => _pendingRetry != null && !running;

  void changed() {
    if (_disposed) return;
    notifyListeners();
    if (_viewCount == 0 && identical(_viewSessions[chatId], this)) {
      _closeIfIdle();
    }
  }

  Future<bool> _isCurrent() async {
    final workspace = _workspaceId;
    return workspace != null &&
        await _workspace() == workspace &&
        await service.identity(workspace) == _identity;
  }

  Future<AgentCloudAccount> replyAccount() async {
    final workspace = _workspaceId;
    final identity = _identity;
    final epoch = _epoch;
    if (_disposed ||
        !connected ||
        workspace == null ||
        identity == null ||
        await _workspace() != workspace) {
      throw StateError('请重新打开当前对话');
    }
    final account = await service.accountFor(workspace, identity);
    if (_disposed || epoch != _epoch) throw StateError('账号或工作区已切换');
    return account;
  }

  Future<({String id, bool degraded})> forkReply(
    String messageId,
    String branchId,
  ) async {
    if (!independent || collaborative || running) {
      throw StateError('当前对话暂时无法创建分支');
    }
    await replyAccount();
    final workspace = _workspaceId!;
    final epoch = _epoch;
    final title = documentName.replaceAll(RegExp(r'\s+'), ' ').trim();
    final fork = await service.forkConversation(workspace, chatId, _identity!, {
      'id': branchId,
      'message_id': messageId,
      'title': '${String.fromCharCodes(title.runes.take(90))}（分支）',
    });
    if (!await _isCurrent() || _disposed || epoch != _epoch) {
      throw StateError('账号或工作区已切换');
    }
    return (id: fork['id'] as String, degraded: fork['degraded'] == true);
  }

  Future<void> connect() async {
    if (_disposed || connecting || connected) return;
    final timing = PerformanceTrace.enabled ? (Stopwatch()..start()) : null;
    connecting = true;
    error = null;
    changed();
    final epoch = ++_epoch;
    _instances.add(this);
    try {
      final workspace = await _workspace();
      if (epoch != _epoch) return;
      if (workspace == null) throw StateError('请先打开工作区');
      _workspaceId = workspace;
      final identity = await service.identity(workspace);
      if (epoch != _epoch) return;
      _identity = identity;
      cloudSync =
          (await SharedPreferences.getInstance()).getBool(_storageKey) ?? false;
      if (epoch != _epoch) return;
      await permissions.load(identity, chatId);
      if (epoch != _epoch) return;
      _clientId = const Uuid().v4();
      thinkingLevel =
          initialThinking ?? await AgentModelPreferences.loadThinking();
      if (epoch != _epoch) return;
      _acceptNoteCalls = false;
      _startHeartbeat();
      await Future.wait([
        _loadInitialHistory(workspace, epoch, timing),
        if (modeIsSmartWithLocalTools) _registerNoteTools(),
      ]);
      if (epoch != _epoch) return;
      final current = await _isCurrent();
      if (epoch != _epoch) return;
      if (!current) {
        await disconnect();
        return;
      }
      connected = true;
      unawaited(saveArtifacts());
      _resumeActiveAnswer(epoch);
      if (selectedAgent?.sourceTenantId != null) return;
      final selected = providerConfig ??
          await internalService.preferred(
            workspaceId: _workspaceId,
            collaborative: collaborative,
          );
      if (epoch != _epoch || !await _isCurrent()) return;
      providerConfig = selected;
      model = selected.modelName;
      unawaited(refreshCredits());
    } catch (e) {
      if (epoch == _epoch) error = agentDisplayText('$e');
    } finally {
      if (epoch == _epoch) {
        if (!connected) _toolTimer?.cancel();
        connecting = false;
        changed();
      }
    }
  }

  Future<void> _loadInitialHistory(
    String workspace,
    int epoch,
    Stopwatch? timing,
  ) async {
    final readyMs = timing?.elapsedMilliseconds;
    final data = await service.request('GET', workspace, chatId, '');
    final responseMs = timing?.elapsedMilliseconds;
    if (epoch != _epoch) return;
    final current = await _isCurrent();
    if (epoch != _epoch) return;
    if (!current) throw StateError('账号或工作区已切换');
    _history(data);
    _answerSegments.clear();
    streamingText = '';
    changed();
    if (readyMs != null && responseMs != null && timing != null) {
      PerformanceTrace.mark(
        'agent_history_ready',
        fields: {
          'prepareMs': readyMs,
          'requestMs': responseMs - readyMs,
          'messageCount': messages.length,
        },
        durationMs: timing.elapsedMilliseconds,
      );
    }
  }

  void _history(Map<String, dynamic> data) {
    if (data['visibility'] == 'shared') collaborative = true;
    // A refresh or reconnect before the next accepted turn must preserve a
    // local dismissal. Historical citations can remain after a dismissal.
    final savedAgent = data['selected_agent'];
    final agentSelected = data['agent_selected'] as bool? ??
        (savedAgent is Map &&
            (savedAgent['id'] != AgentDefinition.smartReasoning.id ||
                savedAgent['builtin_configured'] == true ||
                savedAgent['source_tenant_id'] != null));
    final restored = agentSelected && savedAgent is Map
        ? AgentDefinition.fromJson(savedAgent)
        : null;
    _sharedAgentSelected = data['agent_blocked'] == true ||
        (agentSelected && restored?.isPersonalOrBuiltin != true);
    if (!_sharedAgentSelected) _dismissAgent = false;
    _sharedKnowledgeSelected = data['knowledge_shared_selected'] as bool? ??
        data['knowledge_blocked'] as bool? ??
        (data['knowledge_selected'] == true);
    if (!_sharedKnowledgeSelected) _dismissKnowledge = false;
    canControlRun = data['can_control_run'] != false;
    followUpsEnabled = data['follow_ups_enabled'] == true;
    if (data['cloud_artifacts'] is Map) {
      if (independent) cloudArtifacts.clear();
      cloudArtifacts
          .addAll(Map<String, dynamic>.from(data['cloud_artifacts'] as Map));
    }
    // History reports the last submitted mode, not the user's next-turn choice.
    if (!_modeSelected && !canUseSharedAgents && _sharedAgentSelected) {
      selectedAgent = null;
      mode = 'smart-reasoning';
    } else if (!_modeSelected &&
        ['quick-answer', 'smart-reasoning'].contains(data['mode'])) {
      mode = data['mode'] as String;
    }
    if (!_modeSelected && !agentSelected) selectedAgent = null;
    if (!_modeSelected &&
        restored != null &&
        (canUseSharedAgents || !_sharedAgentSelected)) {
      if (restored.hasWorkspaceSettings && restored.id != selectedAgent?.id) {
        webSearch = restored.webSearch;
      }
      selectedAgent = independent && restored.sourceTenantId != null
          ? (restored.smart
              ? AgentDefinition.smartReasoning
              : AgentDefinition.quick)
          : restored;
      mode = selectedAgent!.mode;
    }
    messages
      ..clear()
      ..addAll(
        (data['messages'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map)),
      );
    activities.clear();
    prompts.clear();
    for (final message in messages) {
      for (final value in [
        ...message['prompt_history'] as List? ?? [],
        if (message['pending_prompt'] is Map) message['pending_prompt'],
      ].whereType<Map>()) {
        final prompt = AgentPrompt.fromJson(
          value,
          '${message['id']}',
        );
        if (prompt.open && !prompt.expired) prompts[prompt.id] = prompt;
      }
    }
    for (final file in cloudArtifacts.values) {
      _putArtifact(Map<String, dynamic>.from(file as Map));
    }
    _sources(data['sources']);
    activeMessageId = data['active_message_id'] as String?;
    // A suspended message is incomplete, but replaying its terminal segment
    // would trigger another history refresh and replay forever.
    if (activeMessageId != null &&
        (messages.any(
              (m) =>
                  m['id'] == activeMessageId &&
                  m['run_state'] == 'awaiting_input',
            ) ||
            prompts.values.any(
              (p) => p.messageId == activeMessageId && p.status == 'suspended',
            ))) {
      activeMessageId = null;
    }
    // ContinueStream replays this message from its beginning.
    if (activeMessageId != null) {
      messages.removeWhere((message) => message['id'] == activeMessageId);
    }
    running = activeMessageId != null;
    queuedInputs.removeWhere(
      (text) => messages.any(
        (message) => message['role'] == 'user' && message['content'] == text,
      ),
    );
    if (data['scope_changed'] == true) {
      notice = '可访问的笔记范围已变化，下一次提问将使用新会话；原会话仍保留在服务端。';
    }
    references.clear();
    for (final message in messages) {
      if (message['role'] == 'assistant') {
        references.addAll(
          (message['knowledge_references'] as List? ?? [])
              .whereType<Map>()
              .map((r) => Map<String, dynamic>.from(r)),
        );
      }
    }
  }

  void _sources(dynamic value) {
    if (value is! Map) return;
    sources
      ..clear()
      ..addAll(
        value.map(
          (key, value) =>
              MapEntry('$key', Map<String, dynamic>.from(value as Map)),
        ),
      );
    _filterSources();
  }

  void _filterSources() {
    if (canUseSharedKnowledge) return;
    sources.removeWhere(
      (id, source) =>
          !id.startsWith('note:') && source['library_visibility'] != 'private',
    );
  }

  Future<AgentStarterSet?> loadStarterQuestions(
    AgentDefinition agent,
    List<AgentReference> references,
  ) async {
    final epoch = _epoch;
    if (_disposed || !connected || !await _isCurrent()) return null;
    final result = await service.starterQuestions(
      workspace: _workspaceId!,
      identity: _identity!,
      agent: agent,
      references: references,
      conversation: chatId,
    );
    if (_disposed || epoch != _epoch || !await _isCurrent()) return null;
    return result;
  }

  Future<AgentFollowUpSet?> loadFollowUpQuestions(
    String message,
    bool regenerate,
  ) async {
    final epoch = _epoch;
    final run = _run;
    if (_disposed || !connected || !await _isCurrent()) return null;
    final result = await service.followUpQuestions(
      workspace: _workspaceId!,
      identity: _identity!,
      conversation: chatId,
      message: message,
      regenerate: regenerate,
    );
    if (!await _isCurrent() || _disposed || epoch != _epoch || run != _run) {
      return null;
    }
    return result;
  }

  Future<List<AgentReference>> loadReferences() async {
    final version = clearanceVersion;
    final workspace = await _workspace();
    if (workspace == null) throw StateError('请先打开工作区');
    if (_identity != null && !await _isCurrent()) throw StateError('账号或工作区已切换');
    final references = await service.references(
      workspace,
      conversation: collaborative ? chatId : '',
    );
    if (_disposed ||
        version != clearanceVersion ||
        await _workspace() != workspace ||
        (_identity != null && !await _isCurrent())) {
      throw StateError('账号或工作区已切换，请重新选择引用');
    }
    final items = canUseSharedKnowledge
        ? references
        : references.where((item) => !item.requiresSharedKnowledge).toList();
    final agent = selectedAgent;
    if (agent == null ||
        !agent.hasWorkspaceSettings ||
        agent.supportedFileTypes.isEmpty) {
      return items;
    }
    return items.where((item) {
      final type = item.fileType;
      return type == null ||
          type.isEmpty ||
          agent.supportedFileTypes.contains(type);
    }).toList();
  }

  Future<Map<String, dynamic>> loadReferenceFile(String id, int page) async {
    final sharedAllowed = canUseSharedKnowledge;
    if (!await _isCurrent()) throw StateError('账号或工作区已切换');
    final version = clearanceVersion;
    final data = await service.request(
      'GET',
      _workspaceId!,
      collaborative ? chatId : '',
      '/references/${Uri.encodeComponent(id)}?page=$page',
    );
    if (_disposed || version != clearanceVersion || !await _isCurrent()) {
      throw StateError('账号或工作区已切换');
    }
    if (sharedAllowed && !canUseSharedKnowledge) {
      throw StateError(knowledgeDenied);
    }
    return data;
  }

  Future<bool> send(
    String text, {
    String behavior = 'prompt',
    List<Map<String, dynamic>> images = const [],
    List<Map<String, dynamic>> attachments = const [],
    List<AgentReference> contextReferences = const [],
    String? initialRequest,
  }) async {
    if (!connected) await connect();
    if (!connected) return false;
    if (!await _isCurrent()) {
      await disconnect();
      throw StateError('账号或工作区已切换，请重新打开文档');
    }
    if (collaborative && !running && !_streamOpen) await _reloadHistory();
    if (_disposed || !connected || !await _isCurrent()) return false;
    if (blockUnavailableSelections(contextReferences)) return false;
    if (running) {
      if (!canControlRun) {
        throw StateError('其他成员正在对话，请等待当前回答结束后发送');
      }
      if (behavior == 'prompt' || activeMessageId == null) {
        throw StateError('当前回答尚未结束');
      }
      if (images.isNotEmpty ||
          attachments.isNotEmpty ||
          contextReferences.isNotEmpty) {
        throw StateError('请等待当前回答结束后发送附件或引用');
      }
      await service.request('POST', _workspaceId!, chatId, '/steer', {
        'query': text,
        'client_id': _clientId,
        'delivery': behavior == 'follow_up' ? 'after' : 'inject',
        'expected_assistant_message_id': activeMessageId,
      });
      queuedInputs.add(text);
      changed();
      return true;
    }
    final config = selectedAgent?.sourceTenantId != null
        ? const AiProviderConfig(modelName: 'shared-agent', isInternal: true)
        : providerConfig;
    if (config == null || !config.isComplete) {
      error = '请先选择可用模型；已有文件仍可打开';
      changed();
      return false;
    }
    if (collaborative && !config.isInternal && config.customModelId.isEmpty) {
      error = '协作对话仅可使用平台模型或工作区主人共享的模型';
      changed();
      return false;
    }
    final epoch = _epoch;
    if (modeIsSmartWithLocalTools) {
      await _registerNoteTools();
    }
    if (epoch != _epoch || !connected) return false;
    final run = ++_run;
    await _closeStream();
    if (epoch != _epoch || run != _run || !connected) return false;
    final accepted = Completer<bool>();
    running = true;
    canControlRun = true;
    error = null;
    activities.clear();
    references.clear();
    progressText = mode == 'quick-answer' ? '正在检索小马笔记' : '正在准备资料';
    notice = null;
    _answerSegments.clear();
    streamingText = '';
    final question = <String, dynamic>{
      'role': 'user',
      'content': text,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      if (attachments.isNotEmpty)
        'attachments': attachments
            .map(
              (file) => {
                'file_name': file['file_name'],
                'file_size': file['file_size'],
                'status': 'uploading',
                'uploaded': 0,
              },
            )
            .toList(),
      if (images.isNotEmpty)
        'images': images
            .map((image) => {'file_name': image['file_name'] ?? '图片'})
            .toList(),
      if (contextReferences.isNotEmpty)
        'mentioned_items': contextReferences
            .map((r) => {...r.toJson(), 'name': r.name})
            .toList(),
    };
    messages.add(question);
    changed();
    var noteContext = <Map<String, dynamic>>[];
    var noteSearchStatus = '';
    if (mode == 'quick-answer' && selectedAgent?.sourceTenantId == null) {
      preparingNotes = true;
      final retrieved = await _quickNotes(text, epoch, run);
      final current = await _isCurrent();
      if (epoch != _epoch || run != _run || _disposed) {
        if (epoch == _epoch && !_disposed) {
          messages.remove(question);
          changed();
        }
        return false;
      }
      if (!current) {
        await disconnect();
        return false;
      }
      preparingNotes = false;
      noteContext = retrieved.$1;
      noteSearchStatus = retrieved.$2;
      progressText = '正在检索知识库';
      changed();
    }
    // Permissions may have changed during local note retrieval or tool setup.
    if (blockUnavailableSelections(contextReferences)) {
      messages.remove(question);
      running = false;
      progressText = '';
      changed();
      return false;
    }
    final dismissAgent = _dismissAgent && !canUseSharedAgents;
    final dismiss = _dismissKnowledge && !canUseSharedKnowledge;
    final turnAgent = selectedAgent;
    _pendingTurnId = const Uuid().v4();
    final body = <String, dynamic>{
      'turn_id': _pendingTurnId,
      'query': text,
      if (dismissAgent) 'dismiss_agent': true,
      if (dismiss) 'dismiss_knowledge': true,
      'client_id': _clientId,
      'mode': mode,
      if (turnAgent != null &&
          (canUseSharedAgents || turnAgent.isPersonalOrBuiltin)) ...{
        'agent': turnAgent.toJson(),
        if (turnAgent.builtinScope == 'shared') 'builtin_scope': 'shared',
      },
      'model': {
        'model_name': config.modelName,
        'is_internal': config.isInternal,
        if (config.customModelId.isNotEmpty)
          'custom_model_id': config.customModelId,
        if (!config.isInternal && config.customModelId.isEmpty)
          'base_url': config.baseUrl,
        if (!config.isInternal && config.customModelId.isEmpty)
          'api_key': config.apiKey,
        'supports_reasoning': config.supportsReasoning,
      },
      'reasoning_effort': thinkingLevel,
      'web_search': webSearch,
      if (mode == 'quick-answer') ...{
        'note_context': noteContext,
        'note_search_status': noteSearchStatus,
      },
      'initial_request': initialRequest != null,
      'images': images
          .map(
            (image) =>
                {'data': 'data:${image['mimeType']};base64,${image['data']}'},
          )
          .toList(),
      'attachments': attachments,
      if (contextReferences.isNotEmpty)
        'references': contextReferences.map((r) => r.toJson()).toList(),
    };
    _listen(
      attachments.isEmpty
          ? service.stream('POST', _workspaceId!, chatId, '/messages', body)
          : service.streamWithProgress(
              'POST',
              _workspaceId!,
              chatId,
              '/messages',
              body,
              onProgress: (sent, total) =>
                  _trackUploadProgress(epoch, body, question, sent, total),
            ),
      epoch,
      accepted: accepted,
      question: question,
    );
    final sent = await accepted.future;
    if (!sent && epoch == _epoch && run != _run) {
      messages.remove(question);
      changed();
      return false;
    }
    if (!sent && epoch == _epoch && run == _run) {
      for (final file
          in (question['attachments'] as List? ?? []).whereType<Map>()) {
        file['status'] = 'unconfirmed';
      }
      // Keep the original bytes so the user can re-send without re-picking.
      _pendingRetry = {
        'text': text,
        'question': question,
        'attachments': attachments,
        'references': contextReferences,
        'images': images,
      };
      changed();
    } else if (sent && epoch == _epoch) {
      _pendingRetry = null;
      _dismissAgent = false;
      _sharedAgentSelected = turnAgent?.isPersonalOrBuiltin == false;
      _dismissKnowledge = false;
      if (dismiss) {
        _sharedKnowledgeSelected = false;
      } else if (contextReferences
          .any((item) => item.requiresSharedKnowledge)) {
        _sharedKnowledgeSelected = true;
      }
      changed();
      if (attachments.isNotEmpty) _startAttachmentPoll(epoch);
    }
    return sent;
  }

  /// Re-sends a submission WeKnora never accepted, dropping the failed bubble
  /// first so the conversation does not keep a duplicate question.
  Future<bool> retryUpload() async {
    final pending = _pendingRetry;
    if (pending == null || running || blockUnavailableSelections(const [])) {
      return false;
    }
    _pendingRetry = null;
    final question = pending['question'] as Map<String, dynamic>;
    final index =
        messages.indexWhere((message) => identical(message, question));
    if (index >= 0) messages.removeAt(index);
    changed();
    return send(
      pending['text'] as String,
      attachments: (pending['attachments'] as List)
          .whereType<Map<String, dynamic>>()
          .toList(),
      contextReferences: pending['references'] as List<AgentReference>,
      images: pending['images'] as List<Map<String, dynamic>>,
    );
  }

  static bool _settled(String? status) =>
      const {'ready', 'failed', 'expired'}.contains(status);

  /// Maps transported body bytes back onto the individual attachments so each
  /// file shows its own progress instead of one shared percentage.
  void _trackUploadProgress(
    int epoch,
    Map<String, dynamic> body,
    Map<String, dynamic> question,
    int sent,
    int total,
  ) {
    if (_disposed || epoch != _epoch) return;
    final spans = attachmentSpans(body);
    final files =
        (question['attachments'] as List? ?? []).whereType<Map>().toList();
    for (var index = 0; index < files.length && index < spans.length; index++) {
      final (start, end) = spans[index];
      if (end <= start) continue;
      final fraction = ((sent - start) / (end - start)).clamp(0.0, 1.0);
      files[index]['uploaded'] = (fraction * 100).round();
    }
    changed();
  }

  /// UTF-8 byte ranges of each attachment payload inside the serialized body.
  /// Base64 is ASCII, but the surrounding body is not, so UTF-16 indices from
  /// [String.indexOf] must be converted before they line up with byte counts.
  static List<(int, int)> attachmentSpans(Map<String, dynamic> body) {
    final payloads = (body['attachments'] as List? ?? [])
        .whereType<Map>()
        .map((file) => file['data'] as String? ?? '')
        .toList();
    if (payloads.isEmpty) return const [];
    final encoded = jsonEncode(body);
    final spans = <(int, int)>[];
    var cursor = 0;
    var bytesBefore = 0;
    var unitsBefore = 0;
    for (final payload in payloads) {
      if (payload.isEmpty) {
        spans.add((0, 0));
        continue;
      }
      final index = encoded.indexOf(payload, cursor);
      if (index < 0) {
        spans.add((0, 0));
        continue;
      }
      // Scan the gap once; attachments are ordered, so this stays linear.
      bytesBefore += _utf8Bytes(encoded, unitsBefore, index);
      unitsBefore = index;
      spans.add((bytesBefore, bytesBefore + payload.length));
      bytesBefore += payload.length;
      unitsBefore += payload.length;
      cursor = index + payload.length;
    }
    return spans;
  }

  static int _utf8Bytes(String text, int start, int end) {
    var bytes = 0;
    for (var index = start; index < end; index++) {
      final unit = text.codeUnitAt(index);
      if (unit < 0x80) {
        bytes += 1;
      } else if (unit < 0x800) {
        bytes += 2;
      } else if (unit >= 0xD800 && unit <= 0xDBFF && index + 1 < end) {
        bytes += 4;
        index++;
      } else {
        bytes += 3;
      }
    }
    return bytes;
  }

  /// Upload only proves WeKnora stored the file; parsing finishes later, so poll
  /// until every attachment reaches a terminal state instead of showing
  /// "processing" forever.
  void _startAttachmentPoll(int epoch) {
    _attachmentPoll?.cancel();
    _attachmentPollTicks = 0;
    _attachmentPoll = Timer.periodic(attachmentPollInterval, (timer) async {
      _attachmentPollTicks++;
      if (_disposed || epoch != _epoch) {
        timer.cancel();
        _attachmentPoll = null;
        return;
      }
      if (_attachmentPollTicks > 20) {
        timer.cancel();
        _attachmentPoll = null;
        return;
      }
      if (await _refreshAttachmentStatus(epoch) && timer.isActive) {
        timer.cancel();
        _attachmentPoll = null;
      }
    });
  }

  /// Returns true once no attachment is still pending.
  Future<bool> _refreshAttachmentStatus(int epoch) async {
    try {
      final statuses = await service.attachmentStatus(_workspaceId!, chatId);
      if (_disposed || epoch != _epoch) return true;
      final byId = {
        for (final status in statuses)
          if (status['id'] is String) status['id'] as String: status,
      };
      var pending = false;
      for (final message in messages) {
        for (final file
            in (message['attachments'] as List? ?? []).whereType<Map>()) {
          final status = byId[file['id']];
          if (status == null) continue;
          file['status'] = status['status'];
          if (status['error_message'] is String) {
            file['error_message'] = status['error_message'];
          }
          if (!_settled(status['status'] as String?)) pending = true;
        }
      }
      changed();
      return !pending;
    } catch (_) {
      // A transient failure is retried on the next tick.
      return false;
    }
  }

  Future<(List<Map<String, dynamic>>, String)> _quickNotes(
    String query,
    int epoch,
    int run,
  ) async {
    final notes = <Map<String, dynamic>>[];
    if (permissions.disabledTools.contains('search_notes') ||
        permissions.disabledTools.contains('get_page')) {
      notice = '笔记检索已关闭，本轮将检索知识库';
      return (notes, 'disabled');
    }
    final bridge = AgentNoteBridge(
      tools: noteTools,
      workspaceId: _workspaceId!,
      isCurrent: () async =>
          epoch == _epoch && run == _run && await _isCurrent(),
      approve: (_, __, ___) async => false,
    );
    try {
      final found = await bridge.execute(
        'search_notes',
        {'workspace_id': _workspaceId, 'query': query, 'limit': 5},
      );
      if (found.isError) throw StateError('笔记检索未完成');
      final data = jsonDecode(_resultText(found)) as Map;
      var partial = data['complete'] == false;
      for (final item
          in (data['results'] as List? ?? []).whereType<Map>().take(5)) {
        if (epoch != _epoch || run != _run || !await _isCurrent()) {
          return (<Map<String, dynamic>>[], 'canceled');
        }
        final id = '${item['page_id'] ?? ''}';
        if (!Uuid.isValidUUID(fromString: id)) continue;
        final page = await bridge
            .execute('get_page', {'workspace_id': _workspaceId, 'page_id': id});
        if (epoch != _epoch || run != _run || !await _isCurrent()) {
          return (<Map<String, dynamic>>[], 'canceled');
        }
        if (page.isError) {
          partial = true;
          continue;
        }
        final body = jsonDecode(_resultText(page)) as Map;
        if (body['content_supported'] != true ||
            '${body['text'] ?? ''}'.trim().isEmpty) {
          continue;
        }
        final title =
            String.fromCharCodes('${item['title'] ?? '笔记'}'.runes.take(300));
        notes.add({
          'page_id': id,
          'title': title,
          'content': String.fromCharCodes('${body['text']}'.runes.take(4000)),
        });
        sources['note:$id'] = {
          'title': title,
          'url': 'ponynotes://open?viewId=$id&workspaceId=$_workspaceId',
        };
      }
      if (partial) notice = '部分笔记暂未读取完成，已使用可读取的笔记继续检索';
      return (
        notes,
        partial
            ? 'partial'
            : notes.isEmpty
                ? 'empty'
                : 'complete'
      );
    } catch (_) {
      if (epoch == _epoch && run == _run) {
        notice = '笔记检索暂不可用，请重新连接后再试';
      }
      return (notes, 'unavailable');
    }
  }

  Future<void> _closeStream() async {
    // Detach before closing HTTP, but don't wait on a pending response header.
    final canceled = _subscription?.cancel();
    _subscription = null;
    _streamOpen = false;
    if (_acceptance?.isCompleted == false) _acceptance!.complete(false);
    _acceptance = null;
    _pendingTurnId = null;
    service.closeStream();
    await canceled;
  }

  // ContinueStream replays from the beginning, including the first chunk.
  void _resumeActiveAnswer(int epoch) {
    final id = activeMessageId;
    if (id == null || _streamOpen || !connected) return;
    _answerSegments.clear();
    streamingText = '';
    _listen(
      service.stream(
        'GET',
        _workspaceId!,
        chatId,
        '/stream?message_id=${Uri.encodeComponent(id)}',
      ),
      epoch,
    );
  }

  void _listen(
    Stream<Map<String, dynamic>> stream,
    int epoch, {
    Completer<bool>? accepted,
    Map<String, dynamic>? question,
  }) {
    final run = _run;
    var completed = false;
    _acceptance = accepted;
    Future<void> finish([Object? failure]) async {
      if (epoch != _epoch || run != _run || _disposed) return;
      // onDone and cancelOnError have already closed this subscription.
      _subscription = null;
      _streamOpen = false;
      final waiting = prompts.isNotEmpty && canControlRun;
      final transient = failure == null || isTransientAgentError(failure);
      final interrupted = !completed && !(waiting && transient);
      if (interrupted && PerformanceTrace.enabled) {
        PerformanceTrace.mark(
          'agent_stream_interrupted',
          fields: {
            'phase': accepted == null
                ? 'resume'
                : accepted.isCompleted
                    ? 'answer'
                    : 'submit',
            'cause': failure?.runtimeType.toString() ?? 'eof',
            if (failure is AgentRequestError) 'httpStatus': failure.statusCode,
          },
        );
      }
      // Only a fresh POST gets one history check. A broken replay must
      // terminate, even if the server still reports the answer as active.
      if (interrupted &&
          transient &&
          question != null &&
          error == null &&
          !_stopping &&
          connected) {
        final recovered = await _recoverTurn(question, epoch, run);
        if (epoch != _epoch || run != _run || _disposed) return;
        if (recovered) {
          if (accepted?.isCompleted == false) accepted!.complete(true);
          changed();
          return;
        }
      }
      final unconfirmed = accepted?.isCompleted == false;
      if (unconfirmed) accepted!.complete(false);
      running = false;
      if (interrupted) {
        _cancelApprovals();
        error ??= _streamError(failure, unconfirmed);
        connected = false;
      }
      changed();
      if (completed && !_stopping) unawaited(_reloadHistory());
    }

    _streamOpen = true;
    _subscription = stream.listen(
      (event) {
        if (epoch != _epoch || run != _run || _disposed) return;
        if (event['response_type'] == 'scope' &&
            accepted?.isCompleted == false) {
          accepted!.complete(true);
        }
        if (event['response_type'] == 'complete' ||
            event['response_type'] == 'stop') {
          completed = true;
        }
        receive(event);
      },
      onError: finish,
      onDone: finish,
      cancelOnError: true,
    );
  }

  String _streamError(Object? failure, bool unconfirmed) {
    if (failure is AgentRequestError) {
      final reason = agentDisplayText(failure.message);
      if (failure.statusCode < 500 ||
          reason.contains('${failure.statusCode}')) {
        return reason;
      }
      return '$reason（HTTP ${failure.statusCode}）';
    }
    if (failure != null && !isTransientAgentError(failure)) {
      return agentDisplayText('$failure');
    }
    if (unconfirmed) {
      final reason = failure is TimeoutException ? '请求超时' : '连接中断';
      return '$reason，尚未确认问题是否送达。请先重新连接查看原对话，避免重复提交';
    }
    return '回答连接已断开，请重新连接查看进度，避免重复提交';
  }

  // Before the answer ID arrives, only reconcile a private text turn appended
  // to the same history. A matching question alone may belong to an older turn.
  bool _matchesNewTurn(
    Map<String, dynamic> question,
    List<Map> history,
  ) {
    if (collaborative ||
        question.containsKey('attachments') ||
        question.containsKey('images') ||
        question.containsKey('mentioned_items') ||
        !identical(messages.lastOrNull, question) ||
        history.length != messages.length + 1) {
      return false;
    }
    final sent = history[history.length - 2];
    if (sent['role'] != 'user' ||
        sent['content'] != question['content'] ||
        sent['id'] is! String ||
        sent['id'] == history.last['id']) {
      return false;
    }
    for (var i = 0; i < messages.length - 1; i++) {
      final id = messages[i]['id'];
      if (id == null ||
          history[i]['id'] != id ||
          id == sent['id'] ||
          id == history.last['id']) {
        return false;
      }
    }
    return true;
  }

  // Cloud sends scope only after the model request starts. Losing the
  // response headers or the first SSE frame does not make a POST safe to retry.
  Future<bool> _recoverTurn(
    Map<String, dynamic> question,
    int epoch,
    int run,
  ) async {
    bool current() =>
        !_disposed && connected && !_stopping && epoch == _epoch && run == _run;
    final workspace = _workspaceId!;
    try {
      if (!await _isCurrent() || !current()) return false;
      final data = await service
          .request('GET', workspace, chatId, '')
          .timeout(const Duration(seconds: 8));
      if (!await _isCurrent() || !current() || data['scope_changed'] == true) {
        return false;
      }
      final history = (data['messages'] as List? ?? []).cast<Map>();
      final reply = history.lastOrNull;
      if (reply == null ||
          reply['role'] != 'assistant' ||
          reply['id'] is! String ||
          (reply['id'] as String).isEmpty) {
        return false;
      }
      if (activeMessageId != null) {
        if (reply['id'] != activeMessageId) return false;
      } else if (data['visibility'] == 'shared' ||
          !_matchesNewTurn(question, history)) {
        return false;
      }
      final active = data['active_message_id'];
      if (active != null
          ? active != reply['id']
          : reply['is_completed'] != true) {
        return false;
      }
      _history(data);
      progressText = '';
      if (activeMessageId != null) {
        _resumeActiveAnswer(epoch);
      } else {
        _answerSegments.clear();
        streamingText = '';
        unawaited(saveArtifacts());
        unawaited(refreshCredits());
      }
      return true;
    } catch (_) {
      // The original failure is more useful than a failed status check.
      return false;
    }
  }

  @visibleForTesting
  void receive(Map<String, dynamic> event) {
    final data = event['data'] is Map
        ? Map<String, dynamic>.from(event['data'] as Map)
        : <String, dynamic>{};
    activeMessageId =
        event['assistant_message_id'] as String? ?? activeMessageId;
    switch (event['response_type']) {
      case 'scope':
        followUpsEnabled = data['follow_ups_enabled'] == true;
        _sources(data['sources']);
        final question = messages.where((m) => m['role'] == 'user').lastOrNull;
        if (question != null && data['library_search'] is Map) {
          question['library_search'] = data['library_search'];
        }
        if (question != null &&
            data['attachments'] is List &&
            (data['attachments'] as List).isNotEmpty) {
          question['attachments'] = data['attachments'];
        }
      case 'progress':
        _answerSegments.remove('${data['event_id'] ?? event['id']}');
        streamingText = _answerSegments.values.join();
        progressText = '${event['content'] ?? ''}';
      case 'agent_prompt_required':
      case 'tool_approval_required':
        if (activeMessageId != null) {
          final prompt = AgentPrompt.fromJson(data, activeMessageId!);
          prompts.putIfAbsent(prompt.id, () => prompt);
          progressText = prompt.kind == 'ask_user' ? '等待你的回答' : '等待你的确认';
        }
      case 'agent_prompt_resolved':
      case 'tool_approval_resolved':
        prompts.remove('${data['pending_id']}');
        progressText = '继续处理';
      case 'answer':
        final id = '${data['event_id'] ?? event['id'] ?? 'answer'}';
        final text = '${event['content'] ?? ''}';
        _answerSegments[id] = data['replace'] == true
            ? text
            : '${_answerSegments[id] ?? ''}$text';
        streamingText = _answerSegments.values.join();
      case 'tool_call':
        _answerSegments.clear();
        streamingText = '';
        final id = '${data['tool_call_id']}';
        activities[id] = AgentActivity(
          id: id,
          name: '${data['tool_name']}',
          arguments: data['arguments'] is Map
              ? Map<String, dynamic>.from(data['arguments'] as Map)
              : {},
        );
      case 'tool_result':
        final id = '${data['tool_call_id']}';
        final activity = activities.putIfAbsent(
          id,
          () => AgentActivity(
            id: id,
            name: '${data['tool_name']}',
            arguments: {},
          ),
        );
        activity.status = data['success'] == true ? 'completed' : 'failed';
        activity.result = '${event['content'] ?? data['error'] ?? ''}';
        activity.resultData = data;
        // A knowledge tool can access private files only. History supplies
        // the actual visibility of the resources used after the turn.
      case 'references':
        references
          ..clear()
          ..addAll(
            (data['references'] as List? ??
                    event['knowledge_references'] as List? ??
                    [])
                .whereType<Map>()
                .map((r) => Map<String, dynamic>.from(r)),
          );
      case 'user_message_injected':
        final text = '${data['query'] ?? event['content'] ?? ''}';
        queuedInputs.remove(text);
        if (text.isNotEmpty) {
          messages.add({
            'role': 'user',
            'content': text,
            'created_at': DateTime.now().toUtc().toIso8601String(),
          });
        }
      case 'artifact_error':
        artifactError = '共享产物未同步，请检查工作区云空间后重试';
      case 'context_compacted':
        notice = '较早的对话已自动压缩';
      case 'error':
        error = friendlyModelError(
          agentDisplayText('${event['content'] ?? '小马 Agent 执行失败'}'),
        );
      case 'complete':
        if (data['final_content'] is String) {
          streamingText = data['final_content'] as String;
        }
        sessionTokens = event['usage'] is Map
            ? Map<String, dynamic>.from(event['usage'] as Map)
            : data['usage'] is Map
                ? Map<String, dynamic>.from(data['usage'] as Map)
                : null;
        if (streamingText.isNotEmpty) {
          messages.add({
            'role': 'assistant',
            if (activeMessageId != null) 'id': activeMessageId,
            if (event['request_id'] is String)
              'request_id': event['request_id'],
            'created_at': DateTime.now().toUtc().toIso8601String(),
            'content': streamingText,
            if (sessionTokens != null) 'usage': sessionTokens,
            if (event['billing'] ?? data['billing'] case final Map billing)
              'billing': billing,
            'knowledge_references': references.toList(),
            'local_activities': activities.values.toList(),
          });
          activities.clear();
        }
        streamingText = '';
        _answerSegments.clear();
        activeMessageId = null;
        running = false;
        progressText = '';
        unawaited(refreshCredits());
    }
    changed();
  }

  Future<void> _reloadHistory() =>
      _historyRefresh ??= _readHistory().whenComplete(
        () {
          _historyRefresh = null;
          if (identical(_viewSessions[chatId], this)) _closeIfIdle();
        },
      );

  Future<void> _readHistory({String? stoppingMessage}) async {
    if (_workspaceId == null || _disposed || !connected) return;
    final epoch = _epoch;
    final run = _run;
    try {
      var data = await service.request('GET', _workspaceId!, chatId, '');
      // Live stops are acknowledged before the stop watcher persists completion.
      for (var i = 0;
          stoppingMessage != null &&
              data['active_message_id'] == stoppingMessage &&
              i < 5;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (epoch != _epoch || run != _run || !await _isCurrent()) return;
        data = await service.request('GET', _workspaceId!, chatId, '');
      }
      if (await _isCurrent() && epoch == _epoch && run == _run) {
        _history(data);
        unawaited(saveArtifacts());
        if (stoppingMessage != null &&
            data['active_message_id'] == stoppingMessage) {
          error = '任务尚未停止，请稍后重试';
        } else {
          _resumeActiveAnswer(epoch);
        }
        changed();
      }
    } catch (e) {
      if (epoch == _epoch && run == _run) {
        error = '会话历史刷新失败：${agentDisplayText('$e')}';
        changed();
      }
    }
  }

  // The resumed segment may not be ready yet. Only retry the GET before
  // receiving its first event; never replay a partial answer or resubmit.
  Stream<Map<String, dynamic>> _resumedEvents(
    AgentPrompt prompt,
    int run,
  ) async* {
    final path = '/stream?message_id=${Uri.encodeComponent(prompt.messageId)}'
        '&resume_pending_id=${Uri.encodeComponent(prompt.id)}';
    final epoch = _epoch;
    var started = false;
    for (var attempt = 0;; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      if (_disposed || epoch != _epoch || run != _run) return;
      try {
        await for (final event
            in service.stream('GET', _workspaceId!, chatId, path)) {
          started = true;
          yield event;
        }
        return;
      } catch (e) {
        if (started || attempt >= 5 || !isTransientAgentError(e)) rethrow;
      }
    }
  }

  Future<void> answerPrompt(
    AgentPrompt prompt,
    Map<String, dynamic> response,
  ) async {
    if (_stopping ||
        prompt.submitting ||
        !prompt.open ||
        !connected ||
        !canControlRun ||
        !await _isCurrent()) {
      return;
    }
    final epoch = _epoch;
    prompt.submitting = true;
    prompt.error = null;
    changed();
    try {
      final result = await service
          .request('POST', _workspaceId!, chatId, '/prompt-response', {
        'pending_id': prompt.id,
        'message_id': prompt.messageId,
        'kind': prompt.kind,
        'response': response,
      });
      if (!await _isCurrent() || epoch != _epoch) return;
      prompt.status = 'answered';
      prompt.response = response;
      prompts.remove(prompt.id);
      progressText = '继续处理';
      if (result['resumed'] == true) {
        final run = ++_run;
        await _closeStream();
        if (epoch != _epoch || run != _run) return;
        _answerSegments.clear();
        streamingText = '';
        messages.removeWhere((m) => m['id'] == prompt.messageId);
        activeMessageId = prompt.messageId;
        running = true;
        _listen(_resumedEvents(prompt, run), epoch);
      } else if (!_streamOpen) {
        // A live answer may already have finished while the stream was down.
        ++_run;
        await _readHistory();
      }
    } catch (e) {
      if (epoch == _epoch) {
        prompt.error = '回答未提交成功，请重试：${agentDisplayText('$e')}';
      }
    } finally {
      prompt.submitting = false;
      if (epoch == _epoch) changed();
    }
  }

  Future<void> stop() async {
    if (_stopping || !connected || (!running && prompts.isEmpty)) return;
    if (preparingNotes) {
      ++_run;
      preparingNotes = false;
      running = false;
      progressText = '';
      notice = '检索已停止，问题尚未发送';
      changed();
      return;
    }
    final epoch = _epoch;
    // Before the first scope event there may be no server session to stop.
    // Release the composer without waiting for HTTP headers or a history read.
    if (_acceptance?.isCompleted == false) {
      final turn = _pendingTurnId!;
      final canceled = ++_run;
      _acceptNoteCalls = false;
      _cancelApprovals();
      unawaited(_closeStream());
      running = false;
      progressText = '';
      error = null;
      changed();
      try {
        if (!await _isCurrent() || epoch != _epoch) return;
        await service
            .request('POST', _workspaceId!, chatId, '/stop?turn_id=$turn', {});
      } catch (e) {
        if (epoch != _epoch || canceled != _run) return;
        // Older Cloud versions return 404 while creating the first session.
        if (e is AgentRequestError &&
            e.statusCode == 404 &&
            e.message == '此文档还没有小马 Agent会话') {
          return;
        }
        error = '未能确认服务端已停止：${agentDisplayText('$e')}';
        changed();
      }
      return;
    }
    final run = _run;
    final message = activeMessageId ?? prompts.values.firstOrNull?.messageId;
    _stopping = true;
    try {
      _acceptNoteCalls = false;
      _cancelApprovals();
      if (!await _isCurrent()) throw StateError('账号或工作区已切换');
      if (epoch != _epoch || run != _run) return;
      await service.request('POST', _workspaceId!, chatId, '/stop', {});
      if (epoch != _epoch || run != _run) return;
      ++_run;
      await _closeStream();
      if (epoch != _epoch || run + 1 != _run) return;
      running = false;
      activeMessageId = null;
      progressText = '';
      streamingText = '';
      _answerSegments.clear();
      prompts.removeWhere((_, p) => p.messageId == message);
      error = null;
      await _readHistory(stoppingMessage: message);
    } catch (e) {
      if (epoch != _epoch) return;
      error = agentDisplayText('$e');
    } finally {
      _stopping = false;
      if (epoch == _epoch) changed();
    }
  }

  Future<void> configureModel(AiProviderConfig config, String thinking) async {
    if (running || connecting) throw StateError('请等待当前回答结束后切换模型');
    providerConfig = config;
    model = config.modelName;
    thinkingLevel = thinking;
    error = null;
    credits = null;
    changed();
    if (connected) unawaited(refreshCredits());
  }

  void configureMode(bool smart) {
    configureAgent(
      smart ? AgentDefinition.smartReasoning : AgentDefinition.quick,
    );
  }

  void configureAgent(AgentDefinition agent) {
    if (!canUseSharedAgents && !agent.isPersonalOrBuiltin) {
      throw StateError(agentDenied);
    }
    if (independent && agent.sourceTenantId != null) {
      throw StateError('私有和协作对话不能使用自带模型的共享智能体');
    }
    _modeSelected = true;
    selectedAgent = agent;
    mode = agent.mode;
    if (agent.sourceTenantId != null || agent.hasWorkspaceSettings) {
      webSearch = agent.webSearch;
    }
    changed();
  }

  Future<List<AgentDefinition>> loadAgents() async {
    final workspace = await _workspace();
    if (workspace == null) throw StateError('请先打开工作区');
    final agents = await service.agents(
      workspace,
      sharedBuiltins: !independent || collaborative,
    );
    if (workspace != await _workspace()) {
      throw StateError('工作区已切换，请重新选择智能体');
    }
    return agents
        .where(
          (agent) =>
              (canUseSharedAgents || agent.isPersonalOrBuiltin) &&
              (!independent || agent.sourceTenantId == null) &&
              (!agent.privateWorkspaceAgent || (independent && !collaborative)),
        )
        .toList();
  }

  Future<void> configureCloudSync(bool enabled) async {
    if (_identity == null) return;
    cloudSync = enabled;
    await (await SharedPreferences.getInstance()).setBool(_storageKey, enabled);
    changed();
    await saveArtifacts();
  }

  String artifactKey(String message, int index) => '$message/$index';

  void _putArtifact(Map<String, dynamic> file, {bool replace = true}) {
    final id = file['message_id'] as String;
    final message = messages.where((m) => m['id'] == id).firstOrNull;
    final target = message ?? {'id': id, 'role': 'assistant', 'content': ''};
    final files = target['artifacts'] as List? ?? const [];
    final existing =
        files.indexWhere((f) => f is Map && f['index'] == file['index']);
    if (!replace && existing >= 0) return;
    target['artifacts'] = [
      for (var i = 0; i < files.length; i++)
        if (i != existing) files[i],
      file,
    ];
    if (message == null) messages.add(target);
  }

  List<AgentArtifact> get savedArtifacts => [
        for (final message in messages)
          for (final artifact
              in (message['artifacts'] as List? ?? []).whereType<Map>())
            if (artifactFiles[
                    artifactKey('${message['id']}', artifact['index'] as int)]
                case final file?)
              AgentArtifact(
                document: chatId,
                message: '${message['id']}',
                index: artifact['index'] as int,
                name: '${artifact['file_name']}',
                size: artifact['file_size'] as int,
                file: file,
                shared: collaborative,
                identity: _identity,
                createdAt: DateTime.tryParse(
                      '${artifact['created_at'] ?? message['created_at']}',
                    ) ??
                    DateTime.fromMillisecondsSinceEpoch(0),
                documentName: documentName,
                independent: independent,
                cloudUrl: artifact['cloud_url'] as String?,
              ),
      ];

  void updateArtifactCloudLink(AgentArtifact item, String? url) {
    if (item.identity != null && item.identity != _identity) return;
    final key = artifactKey(item.message, item.index);
    if (url == null) {
      _cachedCloudUrls.remove(key);
      cloudArtifacts.remove(key);
      if (item.shared || !item.cached) {
        artifactFiles.remove(key);
      } else if (item.identity == _identity) {
        artifactFiles[key] = item.file;
        _putArtifact(item.withoutCloudLink().metadata, replace: false);
      }
    } else {
      _cachedCloudUrls[key] = url;
      cloudArtifacts[key] = {...item.metadata, 'cloud_url': url};
    }
    for (final message in messages.where((m) => m['id'] == item.message)) {
      if (url == null && item.shared) {
        message['artifacts'] = (message['artifacts'] as List? ?? [])
            .where((file) => file is! Map || file['index'] != item.index)
            .toList();
        continue;
      }
      for (final file
          in (message['artifacts'] as List? ?? []).whereType<Map>()) {
        if (file['index'] != item.index) continue;
        if (url == null) {
          file.remove('cloud_url');
        } else {
          file['cloud_url'] = url;
        }
      }
    }
    changed();
  }

  void forgetLocalArtifact(AgentArtifact item) {
    final key = artifactKey(item.message, item.index);
    artifactFiles.remove(key);
    _cachedCloudUrls.remove(key);
    changed();
  }

  Future<void> syncArtifact(
    AgentArtifact item, {
    bool automatic = false,
  }) async {
    final epoch = _epoch;
    if (!await _isCurrent() ||
        item.identity != _identity ||
        item.document != chatId) {
      throw StateError('账号或工作区已切换');
    }
    if (collaborative) {
      await service.retrySharedArtifacts(
        _workspaceId!,
        _identity!,
        chatId,
        item.message,
      );
      if (epoch == _epoch) await _reloadHistory();
      return;
    }
    final url = await service.syncArtifact(
      _workspaceId!,
      _identity!,
      item,
      artifacts,
      automatic: automatic,
    );
    if (epoch == _epoch &&
        await _isCurrent() &&
        (!automatic || !await artifacts.wasCloudDeleted(item.file))) {
      updateArtifactCloudLink(item, url);
    }
  }

  Future<void> retryArtifacts() async {
    if (collaborative) {
      final epoch = _epoch;
      final identity = _identity;
      final workspace = _workspaceId;
      if (identity == null || workspace == null) return;
      try {
        for (final message in savedArtifacts
            .where((item) => item.cloudUrl == null)
            .map((item) => item.message)
            .toSet()) {
          if (epoch != _epoch || !await _isCurrent()) return;
          await service.retrySharedArtifacts(
            workspace,
            identity,
            chatId,
            message,
          );
        }
        if (epoch == _epoch) await _reloadHistory();
      } catch (e) {
        if (epoch != _epoch) return;
        artifactError = '同步失败：${agentDisplayText('$e')}';
        changed();
      }
    } else {
      await saveArtifacts();
    }
  }

  Future<void> saveArtifacts() async {
    if (savingArtifacts) {
      _saveArtifactsAgain = true;
      return;
    }
    if (!connected || _identity == null) return;
    final epoch = _epoch;
    final identity = _identity!;
    final workspace = _workspaceId!;
    savingArtifacts = true;
    artifactError = null;
    changed();
    try {
      if (!collaborative) {
        // Deleted cloud-only history entries may no longer be sent by the server.
        final local = await artifacts.list(identity, documentId: chatId);
        for (final item in local) {
          if (item.shared ||
              item.cloudUrl != null ||
              !await artifacts.wasCloudDeleted(item.file)) {
            continue;
          }
          if (epoch != _epoch || !await _isCurrent()) return;
          _putArtifact(item.metadata, replace: false);
        }
      }
      if (epoch != _epoch || !await _isCurrent()) return;
      final history =
          messages.map((m) => Map<String, dynamic>.from(m)).toList();
      if (history.isEmpty) return;
      for (final message in history) {
        for (final artifact
            in (message['artifacts'] as List? ?? []).whereType<Map>()) {
          if (epoch != _epoch || !await _isCurrent()) return;
          final value = Map<String, dynamic>.from(artifact)
            ..['shared'] = collaborative
            ..['created_at'] = artifact['created_at'] ?? message['created_at'];
          final id = message['id'] as String;
          final index = value['index'] as int;
          final key = artifactKey(id, index);
          if (!collaborative) {
            final deleted = await artifacts.cloudDeletedFile(
              identity,
              chatId,
              id,
              index,
              value['file_name'] as String,
              value['file_size'] as int,
            );
            if (epoch != _epoch || !await _isCurrent()) return;
            if (deleted != null) {
              artifact.remove('cloud_url');
              cloudArtifacts.remove(key);
              _cachedCloudUrls.remove(key);
              if (deleted.cached) {
                artifactFiles[key] = deleted.file;
              } else {
                artifactFiles.remove(key);
              }
              continue;
            }
          }
          final url = value['cloud_url'] as String?;
          if (url != null &&
              _cachedCloudUrls[key] == url &&
              await artifactFiles[key]?.exists() == true) {
            continue;
          }
          final file = await artifacts.save(
            identity: identity,
            document: chatId,
            message: id,
            artifact: value,
            independent: independent,
            documentName: documentName,
            download: (destination) => url != null
                ? service.downloadCloudArtifact(
                    identity,
                    workspace,
                    url,
                    destination,
                  )
                : service.downloadArtifact(
                    identity,
                    workspace,
                    chatId,
                    id,
                    index,
                    destination,
                  ),
          );
          if (epoch != _epoch || !await _isCurrent()) return;
          if (file == null) continue;
          artifactFiles[key] = file;
          if (url != null) _cachedCloudUrls[key] = url;
          if (collaborative && url == null) {
            artifactError = '共享产物未同步，请检查工作区云空间后重试';
          } else if (cloudSync &&
              url == null &&
              !await artifacts.wasCloudDeleted(file)) {
            await syncArtifact(
              savedArtifacts.firstWhere(
                (item) => item.message == id && item.index == index,
              ),
              automatic: true,
            );
          }
        }
      }
    } catch (e) {
      if (epoch == _epoch) {
        artifactError = '文件保存失败，可重试：${agentDisplayText('$e')}';
      }
    } finally {
      if (epoch == _epoch) {
        savingArtifacts = false;
        changed();
        if (_saveArtifactsAgain) {
          _saveArtifactsAgain = false;
          unawaited(saveArtifacts());
        }
      }
    }
  }

  Future<void> refreshCredits() async {
    final config = providerConfig;
    if (config == null) return;
    if (_creditsInFlight) {
      _creditsRefreshAgain = true;
      return;
    }
    _creditsInFlight = true;
    final epoch = _epoch;
    try {
      if (_identity != null && !await _isCurrent()) {
        throw StateError('账号或工作区已切换');
      }
      final value = config.customModelId.isNotEmpty
          ? null
          : config.isInternal
              ? await internalService.credits(
                  model: config,
                  workspace: _workspaceId,
                )
              : await fetchAgentCredits(config);
      if (_identity != null && !await _isCurrent()) {
        throw StateError('账号或工作区已切换');
      }
      if (epoch == _epoch && identical(config, providerConfig)) {
        credits = value;
        creditsError = null;
        changed();
      }
    } catch (_) {
      if (epoch == _epoch && identical(config, providerConfig)) {
        credits = null;
        creditsError = '积分查询失败，请稍后重试';
        changed();
      }
    } finally {
      _creditsInFlight = false;
      if (_creditsRefreshAgain && connected && !_disposed) {
        _creditsRefreshAgain = false;
        unawaited(refreshCredits());
      } else {
        _creditsRefreshAgain = false;
      }
    }
  }

  Future<void> disconnect() async {
    _acceptNoteCalls = false;
    _cancelApprovals();
    _attachmentPoll?.cancel();
    _attachmentPoll = null;
    _toolTimer?.cancel();
    _toolTimer = null;
    if (_workspaceId != null) {
      unawaited(
        service
            .request(
              'DELETE',
              _workspaceId!,
              chatId,
              '/tools?client_id=$_clientId',
            )
            .catchError((Object _) => <String, dynamic>{}),
      );
    }
    ++_epoch;
    await _closeStream();
    connected = false;
    connecting = false;
    running = false;
    followUpsEnabled = false;
    ++clearanceVersion;
    _pendingRetry = null;
    _sharedAgentSelected = false;
    _blockedAgentDraft = false;
    _dismissAgent = false;
    selectedAgent = null;
    _modeSelected = false;
    _sharedKnowledgeSelected = false;
    _dismissKnowledge = false;
    messages.clear();
    artifactFiles.clear();
    _cachedCloudUrls.clear();
    cloudArtifacts.clear();
    savingArtifacts = false;
    _saveArtifactsAgain = false;
    artifactError = null;
    activities.clear();
    prompts.clear();
    preparingNotes = false;
    progressText = '';
    references.clear();
    sources.clear();
    queuedInputs.clear();
    _answerSegments.clear();
    streamingText = '';
    activeMessageId = null;
    _identity = null;
    _workspaceId = null;
    credits = null;
    creditsError = null;
    error = null;
    notice = null;
    changed();
  }

  bool get modeIsSmartWithLocalTools =>
      mode == 'smart-reasoning' && selectedAgent?.sourceTenantId == null;

  Future<void> _registerNoteTools() async {
    _cancelApprovals();
    final toolEpoch = _toolEpoch;
    await service.request('POST', _workspaceId!, chatId, '/tools', {
      'client_id': _clientId,
      'tools': noteTools.exposedTools
          .where((spec) => !permissions.disabledTools.contains(spec.name))
          .map(
            (spec) => {
              'name': spec.name, 'description': spec.description,
              'inputSchema': spec.inputSchema.toJson(),
              // This relay submits a request; Flutter approves the actual mutation.
              'annotations': {
                'readOnlyHint': spec.readOnly,
                'destructiveHint': spec.destructive,
              },
            },
          )
          .toList(),
    });
    if (toolEpoch != _toolEpoch) return;
    _notePollFailures = 0;
    _notePollError = null;
    _acceptNoteCalls = true;
  }

  void _startHeartbeat() {
    _toolTimer?.cancel();
    _toolTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_acceptNoteCalls) unawaited(_pollNoteTools());
      if (connected && timer.tick % 5 == 0) unawaited(refreshCredits());
      if (collaborative &&
          connected &&
          timer.tick % 5 == 0 &&
          !running &&
          !_streamOpen &&
          _pendingRetry == null) {
        unawaited(_reloadHistory());
      }
    });
  }

  Future<void> configurePermissions({
    String? mode,
    Set<String>? disabled,
  }) async {
    if (mode != null && !AgentPermissions.modes.contains(mode)) {
      throw ArgumentError.value(mode, 'mode');
    }
    if (running ||
        connecting ||
        interactions.isNotEmpty ||
        prompts.isNotEmpty) {
      throw StateError('请等待当前任务结束后修改审批模式或笔记工具');
    }
    final previousMode = permissions.mode;
    final previousDisabled = permissions.disabledTools.toSet();
    if (mode != null) permissions.mode = mode;
    if (disabled != null) {
      permissions.disabledTools
        ..clear()
        ..addAll(disabled);
    }
    try {
      await permissions.save();
    } catch (_) {
      permissions.mode = previousMode;
      permissions.disabledTools
        ..clear()
        ..addAll(previousDisabled);
      rethrow;
    }
    if (connected && disabled != null && modeIsSmartWithLocalTools) {
      await _registerNoteTools();
    }
    changed();
  }

  Future<void> _pollNoteTools() async {
    if (_pollingTools ||
        !_acceptNoteCalls ||
        (!connected && !connecting) ||
        _disposed) {
      return;
    }
    _pollingTools = true;
    final epoch = _epoch;
    try {
      if (!await _isCurrent()) {
        await disconnect();
        return;
      }
      final data = await service
          .request('GET', _workspaceId!, chatId, '/tools?client_id=$_clientId')
          .timeout(const Duration(seconds: 10));
      if (epoch != _epoch) return;
      _notePollFailures = 0;
      if (_notePollError != null) {
        if (error == _notePollError) error = null;
        _notePollError = null;
        changed();
      }
      if (!running && queuedInputs.isNotEmpty) await _reloadHistory();
      for (final value in data['calls'] as List? ?? []) {
        final call = Map<String, dynamic>.from(value as Map);
        if (_acceptNoteCalls && _handledCalls.add('${call['id']}')) {
          unawaited(_noteCall(call));
        }
      }
    } catch (e) {
      if (epoch == _epoch) {
        // A gateway failure says nothing about authorization. Keep the same
        // channel and call IDs while polling recovers; never replay a write.
        if (isTransientAgentError(e) && ++_notePollFailures < 3) {
          _notePollError = '笔记工具连接暂时不可用，正在重试：${agentDisplayText('$e')}';
          error = _notePollError;
          changed();
          return;
        }
        _acceptNoteCalls = false;
        _cancelApprovals();
        _toolTimer?.cancel();
        error = '笔记工具连接已断开，请重新连接：${agentDisplayText('$e')}';
        connected = false;
        changed();
      }
    } finally {
      _pollingTools = false;
    }
  }

  static String _resultText(CallToolResult result) => result.content
      .whereType<TextContent>()
      .map((part) => part.text)
      .join('\n');
  Future<void> _noteCall(Map<String, dynamic> call) async {
    final epoch = _epoch;
    final toolEpoch = _toolEpoch;
    final workspace = _workspaceId!;
    final clientId = _clientId;
    final tools = noteTools;
    final automationClock = call['name'] == McpTools.createAutomationTool
        ? (Stopwatch()..start())
        : null;
    String? snapshotPage;
    String? before;
    String? after;
    final activity = AgentActivity(
      id: 'note-${call['id']}',
      name: '${call['name']}',
      arguments: Map<String, dynamic>.from(call['arguments'] as Map),
    );
    activities[activity.id] = activity;
    changed();
    DocumentEditPreview? preview;
    final bridge = AgentNoteBridge(
      tools: tools,
      workspaceId: workspace,
      conversationId: independent ? chatId : null,
      isCurrent: () async {
        if (!modeIsSmartWithLocalTools ||
            epoch != _epoch ||
            toolEpoch != _toolEpoch ||
            !connected ||
            !await _isCurrent()) {
          return false;
        }
        final pending = await service
            .request('GET', workspace, chatId, '/tools?client_id=$clientId')
            .timeout(const Duration(seconds: 10));
        return epoch == _epoch &&
            toolEpoch == _toolEpoch &&
            connected &&
            modeIsSmartWithLocalTools &&
            (pending['calls'] as List? ?? [])
                .any((value) => value['id'] == call['id']);
      },
      approve: (spec, args, proposed) async {
        final automation = spec.name == McpTools.createAutomationTool;
        preview = proposed;
        final needsApproval = automation ||
            (permissions.mode != 'full' &&
                !(permissions.mode == 'auto' &&
                    noteAccess(spec, args) == AgentNoteAccess.edit));
        if (proposed != null) {
          before = jsonEncode(proposed.before);
        } else if (args['page_id'] is String &&
            !permissions.disabledTools.contains('get_page')) {
          snapshotPage = args['page_id'] as String;
          final snapshot = await tools.executeTool(
            'get_page',
            {'workspace_id': workspace, 'page_id': args['page_id']},
          );
          if (!snapshot.isError) before = _resultText(snapshot);
        }
        if (!needsApproval) return true;
        if (epoch != _epoch || toolEpoch != _toolEpoch || !connected) {
          return false;
        }
        const approvalWindow = Duration(seconds: 110);
        final remaining = approvalWindow - (automationClock?.elapsed ?? Duration.zero);
        if (remaining <= Duration.zero) return false;
        final trigger = args['trigger'];
        final confirmation = Completer<bool>();
        final approval = <String, dynamic>{
          ...call,
          'name': spec.name,
          'arguments': args,
          'title': automation
              ? '创建并启用自动化'
              : proposed != null
                  ? '批量编辑 · ${(args['edits'] as List).length} 项'
                  : spec.name,
          'confirmation': confirmation,
          if (automation)
            'preview': '下次运行：${args['next_run_at']}\n'
                '时区：${trigger['timezone']}\n'
                '${trigger['type'] == 'once' ? '仅一次' : '重复执行（cron）：${trigger['expr']}'}\n'
                '工作区：$workspace\n名称：${args['name']}\n\n${args['instruction']}'
          else if (proposed != null)
            'preview': proposed.summary
          else
            'before': before,
        };
        interactions.add(approval);
        activity.status = 'waiting';
        changed();
        final allowed = await confirmation.future
            .timeout(remaining, onTimeout: () => false);
        interactions.remove(approval);
        activity.status = 'running';
        changed();
        if (allowed && proposed == null && before != null) {
          final snapshot = await tools.executeTool(
            'get_page',
            {'workspace_id': workspace, 'page_id': args['page_id']},
          );
          if (snapshot.isError || _resultText(snapshot) != before) {
            throw StateError('确认期间页面已改变，请重新读取后再修改');
          }
        }
        return allowed;
      },
    );
    final result = await bridge.execute(
      '${call['name']}',
      Map<String, dynamic>.from(call['arguments'] as Map),
    );
    if (before != null &&
        !result.isError &&
        epoch == _epoch &&
        toolEpoch == _toolEpoch &&
        await _isCurrent()) {
      if (preview != null) {
        after = jsonEncode(preview!.after);
      } else {
        final snapshot = await tools.executeTool(
          'get_page',
          {'workspace_id': workspace, 'page_id': snapshotPage},
        );
        if (!snapshot.isError) after = _resultText(snapshot);
      }
    }
    activity
      ..status = result.isError ? 'failed' : 'completed'
      ..result = _resultText(result)
      ..before = before
      ..after = after;
    if (epoch != _epoch) return;
    activities[activity.id] = activity;
    changed();
    try {
      await service.request(
        'POST',
        workspace,
        chatId,
        '/tool-result',
        {'client_id': clientId, 'id': call['id'], 'result': result.toJson()},
      );
    } catch (e) {
      if (epoch == _epoch) {
        error = '笔记操作结果回传失败，请查询实际结果，不要重复写入：${agentDisplayText('$e')}';
        changed();
      }
    }
  }

  void respond(Map<String, dynamic> request, bool allowed) {
    interactions.remove(request);
    final confirmation = request['confirmation'] as Completer<bool>;
    if (!confirmation.isCompleted) confirmation.complete(allowed);
    changed();
  }

  void _cancelApprovals() {
    ++_toolEpoch;
    for (final request in interactions.toList()) {
      respond(request, false);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _attachmentPoll?.cancel();
    _attachmentPoll = null;
    _instances.remove(this);
    unawaited(disconnect());
    super.dispose();
  }
}
