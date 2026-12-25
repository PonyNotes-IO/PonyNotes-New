import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tools = McpTools(endpoint: 'test', version: 'test');
  const target = {'workspace_id': 'workspace', 'base_id': 'base'};

  test('FAQ read handler rejects writes even without schema validation', () {
    final read =
        tools.toolSpecs.firstWhere((s) => s.name == 'knowledge_faq_read');
    expect(
      () => read.handler({
        ...target,
        'action': 'delete',
        'ids': [1],
      }),
      throwsFormatException,
    );
  });

  test('FAQ mutations reject ambiguous or destructive input before approval',
      () async {
    final manage =
        tools.toolSpecs.firstWhere((s) => s.name == 'knowledge_faq_manage');
    for (final operation in [
      {
        'action': 'delete',
        'ids': [1, 1],
      },
      {
        'action': 'update',
        'id': 1,
        'entry': {
          'standard_question': 'Q',
          'answers': ['  '],
        },
      },
      {
        'action': 'import',
        'source_handle': 'file',
        'entries': [
          {
            'standard_question': 'Q',
            'answers': ['A'],
          },
        ],
      },
    ]) {
      await expectLater(
        manage.handler({...target, ...operation}),
        throwsFormatException,
      );
    }
  });
}
