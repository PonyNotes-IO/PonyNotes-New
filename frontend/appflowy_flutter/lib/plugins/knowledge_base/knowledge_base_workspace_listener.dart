import 'dart:async';

import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_cubit.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class KnowledgeBaseWorkspaceListener extends StatelessWidget {
  const KnowledgeBaseWorkspaceListener({super.key, required this.child});

  final Widget child;

  // The list covers all workspaces. Only metadata used by the list matters.
  Set<(String, String, AFRolePB?)> _libraries(UserWorkspaceState state) => {
        for (final workspace in state.workspaces)
          (
            workspace.workspaceId,
            workspace.name,
            workspace.workspaceId == state.currentWorkspace?.workspaceId
                ? state.currentUserRole ??
                    (workspace.hasRole() ? workspace.role : null)
                : (workspace.hasRole() ? workspace.role : null),
          ),
      };

  @override
  Widget build(BuildContext context) =>
      BlocListener<UserWorkspaceBloc, UserWorkspaceState>(
        listenWhen: (previous, current) =>
            (!identical(previous.workspaces, current.workspaces) ||
                previous.currentWorkspace?.workspaceId !=
                    current.currentWorkspace?.workspaceId ||
                previous.currentUserRole != current.currentUserRole) &&
            !const SetEquality()
                .equals(_libraries(previous), _libraries(current)),
        listener: (context, _) {
          final cubit = context.read<KnowledgeBaseCubit>();
          if (cubit.state.connectionState != ConnectionState.none) {
            unawaited(cubit.load());
          }
        },
        child: child,
      );
}
