import 'package:flutter/material.dart';

import 'knowledge_base_service.dart';
import 'knowledge_base_settings.dart';

class KnowledgeBaseCreateDialog extends StatelessWidget {
  const KnowledgeBaseCreateDialog({
    super.key,
    required this.service,
    required this.workspaceId,
    required this.category,
  });

  final KnowledgeBaseService service;
  final String workspaceId;
  final KnowledgeBaseCategory category;

  @override
  Widget build(BuildContext context) => KnowledgeBaseSettings.create(
        base: KnowledgeBase.fromJson({
          'workspace_id': workspaceId,
          'name': '',
          'visibility': category.name,
        }),
        service: service,
        category: category,
      );
}
