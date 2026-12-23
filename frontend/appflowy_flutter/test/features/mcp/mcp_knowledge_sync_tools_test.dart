import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tools = McpTools(endpoint: 'test', version: 'test');
  final read =
      tools.toolSpecs.firstWhere((s) => s.name == 'knowledge_sync_read');
  final manage =
      tools.toolSpecs.firstWhere((s) => s.name == 'knowledge_sync_manage');
  const source = {
    'workspace_id': 'workspace',
    'action': 'workspace_sync',
    'source_id': 'source',
  };
  const save = {
    ...source,
    'operation': 'save',
    'resource_ids': ['page'],
    'sync_interval_minutes': 60,
    'sync_mode': 'incremental',
    'conflict_strategy': 'skip',
    'sync_deletions': false,
  };

  test('direct sync reads cannot start jobs or smuggle connector settings',
      () async {
    for (final args in [
      {...source, 'operation': 'note_sync'},
      {
        ...source,
        'operation': 'list',
        'settings': {'base_url': 'external'}
      },
      {...source, 'operation': 'resources', 'parent_id': 'file:///private'},
      {...source, 'operation': 'list', 'base_id': 'other'},
    ]) {
      await expectLater(read.handler(args), throwsFormatException);
    }
  });

  test('sync save rejects unsafe or unsupported policies before approval',
      () async {
    for (final args in [
      {
        ...save,
        'action': 'base_sync',
        'base_id': 'base',
        'sync_deletions': true
      },
      {
        ...save,
        'resource_ids': ['page', 'page']
      },
      {...save, 'sync_interval_minutes': 45},
      {
        ...save,
        'credentials': {'token': 'input'}
      },
      {...save, 'operation': 'note_sync'},
    ]) {
      await expectLater(manage.handler(args), throwsFormatException);
    }
  });
}
