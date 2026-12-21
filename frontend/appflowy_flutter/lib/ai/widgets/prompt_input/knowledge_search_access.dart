import 'dart:async';

import 'package:appflowy/ai/widgets/knowledge_search_button.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:flutter/material.dart';

/// Keep an existing selection removable, even after the role is revoked.
class ChatKnowledgeToggle extends StatelessWidget {
  const ChatKnowledgeToggle({
    super.key,
    required this.selection,
    this.onlyWhenSelected = false,
  });

  final ValueNotifier<bool> selection;
  final bool onlyWhenSelected;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: selection,
        builder: (context, enabled, _) {
          if (!enabled &&
              (onlyWhenSelected || WorkspaceAccess.maybeOf(context) == null)) {
            return const SizedBox.shrink();
          }
          return KnowledgeSearchButton(
            enabled: enabled,
            onChanged: (value) => selection.value = value,
          );
        },
      );
}

/// A normal question never depends on knowledge or agent permissions. For
/// retrieval, recheck the current workspace before consuming text or files.
Future<bool> canSendWithKnowledgeSearch(
  BuildContext context,
  bool selected,
) async {
  if (!context.mounted) return false;
  if (!selected) return true;

  final scope = context.findAncestorWidgetOfExactType<WorkspaceRoleListener>();
  final workspace = scope?.workspace;
  var allowed = WorkspaceAccess.maybeOf(context) != null;
  var unavailable = false;
  if (scope != null && workspace != null && workspace.isNotEmpty) {
    try {
      // The role controls shared libraries. Private retrieval is available
      // to all workspace members. Cloud filters the actual search scope.
      await scope.service.mine(scope.user, workspace);
    } catch (_) {
      allowed = false;
      unavailable = true;
    }
    if (!context.mounted) return false;
    final current =
        context.findAncestorWidgetOfExactType<WorkspaceRoleListener>();
    if (scope.user != current?.user || workspace != current?.workspace) {
      return false;
    }
  }
  if (allowed) return true;

  unawaited(
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(unavailable ? '暂时无法确认知识库权限' : '没有知识库访问权限'),
        content:
            Text(unavailable ? '请稍后重试，或关闭「知识库检索」后再发送。' : '请关闭「知识库检索」后再发送。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('知道了'),
          ),
        ],
      ),
    ),
  );
  return false;
}
