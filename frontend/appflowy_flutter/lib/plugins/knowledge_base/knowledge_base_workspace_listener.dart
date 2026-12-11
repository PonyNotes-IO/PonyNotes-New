import 'dart:async';

import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_cubit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class KnowledgeBaseWorkspaceListener extends StatefulWidget {
  const KnowledgeBaseWorkspaceListener({super.key, required this.child});

  final Widget child;

  @override
  State<KnowledgeBaseWorkspaceListener> createState() =>
      _KnowledgeBaseWorkspaceListenerState();
}

class _KnowledgeBaseWorkspaceListenerState
    extends State<KnowledgeBaseWorkspaceListener> {
  @override
  void initState() {
    super.initState();
    context.read<KnowledgeBaseCubit>().setWorkspace(
          context.read<UserWorkspaceBloc>().state.currentWorkspace?.workspaceId,
        );
  }

  // Ignore changes to other workspaces, and metadata not used by the list.
  static Object _scope(UserWorkspaceState state) {
    final workspace = state.currentWorkspace;
    final listed = state.workspaces
        .where((item) => item.workspaceId == workspace?.workspaceId)
        .firstOrNull;
    return (
      workspace?.workspaceId,
      listed?.name ?? workspace?.name,
      state.currentUserRole ??
          (listed?.hasRole() == true ? listed?.role : null),
    );
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<UserWorkspaceBloc, UserWorkspaceState>(
        listenWhen: (previous, current) => _scope(previous) != _scope(current),
        listener: (context, state) {
          final cubit = context.read<KnowledgeBaseCubit>();
          final workspaceId = state.currentWorkspace?.workspaceId;
          if (cubit.workspaceId != workspaceId) {
            cubit.setWorkspace(workspaceId);
          } else if (cubit.state.connectionState != ConnectionState.none) {
            unawaited(cubit.load());
          }
        },
        child: widget.child,
      );
}
