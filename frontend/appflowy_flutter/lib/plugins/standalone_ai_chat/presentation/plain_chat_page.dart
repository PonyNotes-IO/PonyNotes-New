import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/features/agent/application/agent_conversations.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/features/agent/application/agent_legacy_space.dart';
import 'package:appflowy/features/agent/presentation/agent_conversation_sidebar.dart';
import 'package:appflowy/features/agent/presentation/ai_conversation_layout.dart';
import 'package:appflowy/features/agent/presentation/ai_mode_button.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/workspace/application/workspace/workspace_service.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flowy_infra/platform_extension.dart';
import 'package:flutter/material.dart';

import 'chat_transcript.dart';
import 'widgets/ai_input_area.dart';

typedef _History = ({String identity, List<AgentConversation> entries});

/// Ordinary chat with text-only continuation of independent cloud conversations.
class PlainChatPage extends StatefulWidget {
  const PlainChatPage({
    super.key,
    required this.userId,
    required this.workspaceId,
    required this.onMessageSent,
    this.historyService,
    this.preferredModelId,
    this.initialThinking = false,
    this.initialSearch = false,
  });

  final Int64? userId;
  final String? workspaceId;
  final AIMessageHandler onMessageSent;
  final AgentService? historyService;
  final String? preferredModelId;
  final bool initialThinking;
  final bool initialSearch;

  @override
  State<PlainChatPage> createState() => _PlainChatPageState();
}

class _PlainChatPageState extends State<PlainChatPage> {
  final _scaffold = GlobalKey<ScaffoldState>();
  late Future<List<ViewPB>> _history = _load();
  late final _service = widget.historyService ?? AgentService();
  late Future<_History?> _cloud = _loadCloud();
  AgentConversation? _selected;
  int _draft = 0;

  Future<_History?> _loadCloud() async {
    final user = widget.userId;
    final workspace = widget.workspaceId;
    if (user == null || workspace == null || workspace.isEmpty) return null;
    if (widget.historyService == null &&
        (!getIt.isRegistered<AppFlowyCloudSharedEnv>() ||
            !isAppFlowyCloudEnabled)) {
      return null;
    }
    final identity = await _service.identity(workspace);
    final account = await _service.accountFor(workspace, identity);
    if (account.userId != user.toString()) throw StateError('账号已切换');
    final entries = await AgentConversations.fetchPages((offset) {
      if (!mounted) throw StateError('已退出工作区');
      return _service.readHistory(workspace, identity, offset: offset);
    });
    return (identity: identity, entries: entries);
  }

  void _retry() {
    setState(() {
      _selected = null;
      _history = _load();
      _cloud = _loadCloud();
    });
  }

  Future<List<ViewPB>> _load() async {
    final user = widget.userId;
    final workspace = widget.workspaceId;
    if (user == null || workspace == null || workspace.isEmpty) return [];
    final spaces = await WorkspaceService(workspaceId: workspace, userId: user)
        .getPrivateViews();
    if (spaces.isFailure) throw StateError('无法读取私有空间');
    final chats = <ViewPB>[];
    for (final space in spaces.toNullable()!.where(isLegacyAiSpace)) {
      if (!mounted) return [];
      final views = await ViewBackendService.getChildViews(viewId: space.id);
      if (views.isFailure) throw StateError('无法读取私有对话');
      chats.addAll(
        views.toNullable()!.where(
              (view) =>
                  view.layout == ViewLayoutPB.Chat &&
                  !isAgentDocument(view.extra),
            ),
      );
    }
    return chats..sort((a, b) => b.lastEdited.compareTo(a.lastEdited));
  }

  void _open(ViewPB view) {
    _scaffold.currentState?.closeDrawer();
    if (PlatformInfo.isDesktopOrTablet) {
      getIt<TabsBloc>()
          .add(TabsEvent.openPlugin(plugin: view.plugin(), view: view));
    } else {
      openCreatedAiDocument(context, view.id, view.name);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<ViewPB>>(
        future: _history,
        builder: (context, local) => FutureBuilder<_History?>(
          future: _cloud,
          builder: (context, cloud) {
            final views = local.data ?? const <ViewPB>[];
            final selected = _selected;
            final failed = cloud.hasError || local.hasError;
            final identity = cloud.data?.identity;
            return AIConversationLayout(
              scaffold: _scaffold,
              history: AgentConversationSidebar(
                entries: [
                  for (final view in views)
                    AgentConversation(
                      id: view.id,
                      title: view.name,
                      canDelete: false,
                    ),
                  ...?cloud.data?.entries,
                ],
                selectedId: selected?.id,
                loading: local.connectionState == ConnectionState.waiting ||
                    cloud.connectionState == ConnectionState.waiting,
                enabled: true,
                allowSharedCreation: false,
                error: cloud.hasError
                    ? '无法读取云端历史'
                    : local.hasError
                        ? '无法读取普通对话'
                        : null,
                onOpen: (entry) {
                  if (cloud.data?.entries.contains(entry) != true) {
                    _open(views.firstWhere((view) => view.id == entry.id));
                    return;
                  }
                  _scaffold.currentState?.closeDrawer();
                  FocusScope.of(context).unfocus();
                  setState(() => _selected = entry);
                },
                onCreate: (_) {
                  _scaffold.currentState?.closeDrawer();
                  setState(() {
                    _selected = null;
                    _draft++;
                    _history = _load();
                  });
                },
                footer: failed
                    ? TextButton(onPressed: _retry, child: const Text('重新加载历史'))
                    : const SizedBox.shrink(),
              ),
              content: IndexedStack(
                sizing: StackFit.expand,
                index: selected == null || identity == null ? 0 : 1,
                children: [
                  AIInputArea(
                    key: ValueKey(_draft),
                    showWelcome: true,
                    preferredModelId: widget.preferredModelId,
                    initialThinking: widget.initialThinking,
                    initialSearch: widget.initialSearch,
                    onMessageSent:
                        (text, model, images, thinking, search, library) async {
                      await widget.onMessageSent(
                        text,
                        model,
                        images,
                        thinking,
                        search,
                        library,
                      );
                      if (!mounted) return;
                      setState(() {
                        _history = _load();
                      });
                    },
                  ),
                  if (selected != null && identity != null)
                    ChatTranscript(
                      key: ValueKey((identity, selected.id)),
                      knowledgeAllowed:
                          WorkspaceAccess.maybeOf(context)?.knowledge.canUse ==
                              true,
                      send: (question) => _service.continueChat(
                        widget.workspaceId!,
                        identity,
                        selected.id,
                        question,
                      ),
                      title: selected.title,
                      load: () => _service.readHistory(
                        widget.workspaceId!,
                        identity,
                        document: selected.id,
                      ),
                      onBack: () => setState(() => _selected = null),
                    ),
                ],
              ),
            );
          },
        ),
      );
}
