import 'package:appflowy/features/agent/application/agent_note_bridge.dart';
import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';

class _Tools extends McpTools {
  _Tools({bool Function(String)? allowed})
      : super(endpoint: 'test', version: '1', isToolAllowed: allowed);
  int writes = 0;
  @override
  List<McpToolSpec> get toolSpecs => [
        McpToolSpec(
          name: 'write',
          description: 'write',
          inputSchema: JsonObject(
            properties: {
              'workspace_id': JsonString(),
              'text': JsonString(),
            },
            required: [
              'workspace_id',
              'text',
            ],
            additionalProperties: false,
          ),
          handler: (_) async {
            writes++;
            return const CallToolResult(content: []);
          },
        ),
      ];
}

void main() {
  test('compact tool checks the original target before asking for approval', () async {
    final tools = McpTools(endpoint: 'test', version: '1',
        isAgentChannel: true, isToolAllowed: (_) => true);
    final approvals = <String>[];
    final bridge = AgentNoteBridge(
      tools: tools,
      workspaceId: 'w',
      conversationId: 'chat',
      isCurrent: () async => true,
      approve: (spec, args, _) async {
        approvals.add('${spec.name}:${args['page_id']}');
        return false;
      },
    );
    for (final page in ['chat', 'note']) {
      final result = await bridge.execute('page_organization', {
        'workspace_id': 'w',
        'page_properties': {'action': 'set_page_locked', 'page_id': page, 'locked': true},
      });
      expect(result.isError, isTrue);
    }
    expect(approvals, ['page_properties:note']);
  });

  test('document permissions follow the action and the most risky batch edit',
      () {
    final tools = McpTools(endpoint: 'test', version: '1');
    AgentNoteAccess access(
      String name,
      String action, [
      Map<String, dynamic>? extra,
    ]) =>
        noteAccess(
          tools.toolSpecs.firstWhere((s) => s.name == name),
          {'action': action, ...?extra},
        );
    expect(access('document_text', 'get_block'), AgentNoteAccess.read);
    expect(
      access('document_versions', 'diff_document_versions'),
      AgentNoteAccess.read,
    );
    expect(
      access('document_versions', 'restore_document_version'),
      AgentNoteAccess.destructive,
    );
    expect(access('document_text', 'format_text'), AgentNoteAccess.edit);
    expect(access('document_blocks', 'convert_block'), AgentNoteAccess.edit);
    expect(access('document_blocks', 'unknown'), AgentNoteAccess.destructive);
    final edits = <Map<String, dynamic>>[
      {'action': 'format_text'},
      {
        'action': 'edit_text',
        'replacement_delta': [
          {'insert': 'new'},
        ],
      },
    ];
    expect(
      access('document_blocks', 'batch_edit', {'edits': edits}),
      AgentNoteAccess.edit,
    );
    edits.add({'action': 'edit_text', 'replacement_delta': []});
    expect(
      access('document_blocks', 'batch_edit', {'edits': edits}),
      AgentNoteAccess.destructive,
    );
  });

  test('conversation IDs and disabled nested edits fail before approval',
      () async {
    final tools = McpTools(
      endpoint: 'test',
      version: '1',
      isAgentChannel: true,
      isToolAllowed: (name) => name != 'document_text',
    );
    var approvals = 0;
    final bridge = AgentNoteBridge(
      tools: tools,
      workspaceId: 'one',
      conversationId: 'session',
      isCurrent: () async => true,
      approve: (_, __, ___) async {
        approvals++;
        return false;
      },
    );
    final chat = await bridge.execute('append_content', {
      'workspace_id': 'one',
      'page_id': 'session',
      'markdown': 'text',
    });
    expect(chat.isError, isTrue);
    expect((chat.content.single as TextContent).text, contains('对话 ID'));
    final batch = await bridge.execute('document_blocks', {
      'workspace_id': 'one',
      'page_id': 'page',
      'action': 'batch_edit',
      'edits': [
        {
          'action': 'edit_text',
          'block_id': 'b',
          'expected_text': 'old',
          'range': {'start': 0, 'length': 3},
          'replacement_delta': [
            {'insert': 'new'},
          ],
        },
      ],
    });
    expect(batch.isError, isTrue);
    expect((batch.content.single as TextContent).text, contains('禁用'));
    expect(approvals, 0);
  });

  test('write rejection and invalid arguments never reach the business handler',
      () async {
    final tools = _Tools();
    int approvals = 0;
    final bridge = AgentNoteBridge(
      tools: tools,
      workspaceId: 'one',
      isCurrent: () async => true,
      approve: (_, __, ___) async {
        approvals++;
        return false;
      },
    );
    expect(
      (await bridge.execute('write', {'workspace_id': 'one', 'text': 'new'}))
          .isError,
      true,
    );
    expect(
      (await bridge.execute('write', {'workspace_id': 'one'})).isError,
      true,
    );
    expect(
      (await bridge.execute('write', {'workspace_id': 'two', 'text': 'new'}))
          .isError,
      true,
    );
    expect(tools.writes, 0);
    expect(approvals, 1);
  });
  test(
      'switching accounts or cancelling while approval is open invalidates the pending write',
      () async {
    bool current = true;
    final tools = _Tools();
    final bridge = AgentNoteBridge(
      tools: tools,
      workspaceId: 'one',
      isCurrent: () async => current,
      approve: (_, __, ___) async {
        current = false;
        return true;
      },
    );
    expect(
      (await bridge.execute('write', {'workspace_id': 'one', 'text': 'new'}))
          .isError,
      true,
    );
    expect(tools.writes, 0);
  });
  test('approved writes execute once and disabled tools remain unavailable',
      () async {
    bool allowed = true;
    final tools = _Tools(allowed: (_) => allowed);
    final bridge = AgentNoteBridge(
      tools: tools,
      workspaceId: 'one',
      isCurrent: () async => true,
      approve: (_, __, ___) async => true,
    );
    expect(
      (await bridge.execute('write', {'workspace_id': 'one', 'text': 'new'}))
          .isError,
      false,
    );
    expect(tools.writes, 1);
    allowed = false;
    expect(
      (await bridge.execute('write', {'workspace_id': 'one', 'text': 'new'}))
          .isError,
      true,
    );
    expect(tools.writes, 1);
  });
}
