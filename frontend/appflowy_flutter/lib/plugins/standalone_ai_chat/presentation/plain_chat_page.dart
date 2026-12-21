import 'package:appflowy/features/agent/application/agent_conversations.dart';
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

import 'widgets/ai_input_area.dart';

/// Ordinary chat lives in private chat views. Never load agent sessions here.
class PlainChatPage extends StatefulWidget {
  const PlainChatPage({
    super.key,
    required this.userId,
    required this.workspaceId,
    required this.onMessageSent,
    this.preferredModelId,
    this.initialThinking = false,
    this.initialSearch = false,
  });

  final Int64? userId;
  final String? workspaceId;
  final AIMessageHandler onMessageSent;
  final String? preferredModelId;
  final bool initialThinking;
  final bool initialSearch;

  @override
  State<PlainChatPage> createState() => _PlainChatPageState();
}

class _PlainChatPageState extends State<PlainChatPage> {
  final _scaffold = GlobalKey<ScaffoldState>();
  late Future<List<ViewPB>> _history = _load();
  int _draft = 0;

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
  Widget build(BuildContext context) => AIConversationLayout(
        scaffold: _scaffold,
        history: FutureBuilder<List<ViewPB>>(
          future: _history,
          builder: (context, snapshot) {
            final views = snapshot.data ?? const <ViewPB>[];
            return AgentConversationSidebar(
              entries: [
                for (final view in views)
                  AgentConversation(
                    id: view.id,
                    title: view.name,
                    canDelete: false,
                  ),
              ],
              selectedId: null,
              loading: snapshot.connectionState == ConnectionState.waiting,
              enabled: true,
              showShared: false,
              error: snapshot.hasError ? '请稍后重试' : null,
              onOpen: (entry) =>
                  _open(views.firstWhere((v) => v.id == entry.id)),
              onCreate: (_) {
                _scaffold.currentState?.closeDrawer();
                setState(() {
                  _draft++;
                  _history = _load();
                });
              },
              footer: const SizedBox.shrink(),
            );
          },
        ),
        content: AIInputArea(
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
      );
}
