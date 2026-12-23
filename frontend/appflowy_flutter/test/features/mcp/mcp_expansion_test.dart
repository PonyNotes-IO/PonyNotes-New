import 'dart:convert';
import 'dart:io';

import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:appflowy/features/mcp/application/mcp_permissions.dart';
import 'package:appflowy_backend/protobuf/flowy-database2/protobuf.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mcp_dart/mcp_dart.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('new tools require opt-in and preserve legacy choices', () async {
    SharedPreferences.setMockInitialValues({
      'mcp_disabled_tools': ['delete_page'],
    });
    final permissions = McpPermissions.instance;
    await permissions.load();
    expect(permissions.isAllowed('get_page'), isTrue);
    expect(permissions.isAllowed('delete_page'), isFalse);
    expect(permissions.isAllowed('workspace_members'), isFalse);
    await permissions.setAllowed('workspace_members', true);
    await permissions.load();
    expect(permissions.isAllowed('workspace_members'), isTrue);
    expect(permissions.isAllowed('delete_page'), isFalse);
    await permissions.setAllowed('workspace_members', false);
  });

  test(
      'database query filters numeric values, retains same-name field IDs and stable order',
      () {
    Map<String, dynamic> row(String id, String a, String b) => {
          'row_id': id,
          'cells_by_id': {
            'a': {'text': a},
            'b': {'text': b},
          },
        };
    final data = [
      row('one', '2', 'x'),
      row('two', '10', 'y'),
      row('three', '10', 'z'),
    ];
    final selected = filterDatabaseRows(data, [
      {'field_id': 'a', 'operator': 'gte', 'value': '10'},
    ], [
      {'field_id': 'a', 'direction': 'desc'},
    ]);
    expect(selected.map((r) => r['row_id']), ['two', 'three']);
    expect(selected.first['cells_by_id'], containsPair('b', {'text': 'y'}));
    expect(data.first['row_id'], 'one');
  });

  test('transfers tolerate new block IDs and reject changed content or order',
      () {
    Document doc(List<String> lines) => Document(
            root: pageNode(
          children: lines.map((line) => paragraphNode(text: line)).toList(),
        ));
    expect(mcpTransferContentMatches(doc(['one', 'two']), doc(['one', 'two'])),
        isTrue);
    expect(mcpTransferContentMatches(doc(['one', 'two']), doc(['two', 'one'])),
        isFalse);
    expect(
        mcpTransferContentMatches(doc(['one', 'two']), doc(['one'])), isFalse);
  });

  test('whiteboard update advertises and requires the element version', () {
    final spec = McpTools(endpoint: 'test', version: 'test')
        .toolSpecs
        .firstWhere((tool) => tool.name == 'whiteboards');
    final operation = <String, dynamic>{
      'action': 'update',
      'element_id': 'element',
      'properties': {'x': 30},
    };
    final args = <String, dynamic>{
      'workspace_id': 'w',
      'view_id': 'v',
      'action': 'edit_whiteboard',
      'operations': [operation],
    };
    expect(() => spec.inputSchema.validate(args), throwsA(anything));
    operation['expected_version'] = 3;
    spec.inputSchema.validate(args);
  });

  test('native schema preserves enums and rejects unknown parameters', () {
    final schema = mcpMessageSchema(UpdateFieldTypePayloadPB());
    schema.validate({'viewId': 'v', 'fieldId': 'f', 'fieldType': 'Relation'});
    expect(
      () => schema.validate({'viewId': 'v', 'fieldType': 'invented'}),
      throwsA(anything),
    );
    expect(
      () => schema.validate({'viewId': 'v', 'unrecognized': 'x'}),
      throwsA(anything),
    );
  });

  test('discovery enforces action-specific inputs even inside groups', () {
    final tools = McpTools(endpoint: 'test', version: '1').exposedTools;
    void check(String name, Map<String, dynamic> args, String key, [String? member]) {
      final schema = tools.firstWhere((tool) => tool.name == name).inputSchema;
      Map<String, dynamic> request(Map<String, dynamic> fields) => {
        'workspace_id': 'w', if (member == null) ...fields else member: fields,
      };
      schema.validate(request(args));
      expect(() => schema.validate(request({...args}..remove(key))),
          throwsA(isA<JsonSchemaValidationException>()), reason: '$name.$key');
    }
    for (final key in ['from', 'to']) {
      check('read_calendar', {'action': 'list_todos', 'from': '2026-12-25', 'to': '2026-12-25'}, key);
    }
    check('knowledge_content', {'action': 'create_knowledge_base', 'name': 'notes',
      'visibility': 'private', 'request_id': 'new'}, 'visibility', 'knowledge_bases');
    check('knowledge_content', {'action': 'save_manual', 'base_id': 'kb', 'title': 'title',
      'content': 'body', 'status': 'draft', 'request_id': 'new'}, 'status', 'knowledge_manage');
    check('document_text', {'action': 'format_text', 'page_id': 'p', 'block_id': 'b',
      'range': {'start': 0, 'length': 2}, 'expected_text': 'hi', 'attributes': {'bold': true}}, 'expected_text');
    check('knowledge_sources', {'action': 'read_data_sources', 'operation': 'types',
      'base_id': 'kb'}, 'base_id', 'data_sources');
    final publish = tools.firstWhere((tool) => tool.name == 'site_publishing').inputSchema;
    expect(() => publish.validate({'workspace_id': 'w', 'action': 'get_publish_info', 'request': {}}),
        throwsA(isA<JsonSchemaValidationException>()));
  });

  test('registered contracts are unique and fit cloud relay limits', () {
    final tools = McpTools(endpoint: 'test', version: 'test');
    final specs = tools.toolSpecs;
    final approved = jsonDecode(
      File('test/fixtures/mcp-approved-tools.json').readAsStringSync(),
    ) as Map;
    final selected = (approved['tools'] as List).cast<Map>();
    expect(selected.length, approved['approved_count']);
    expect(specs.map((s) => s.name).toSet(), {
      ...McpPermissions.legacyTools,
      ...selected.map((t) => t['name'] as String),
      // 远端 feat/mcp 分支新增：在侧栏创建私有/协作空间，不在原建议清单内。
      'create_space',
      McpTools.createAutomationTool,
      'knowledge_read',
      'knowledge_manage',
      'knowledge_upload',
      'knowledge_wiki',
      'knowledge_faq_read',
      'knowledge_faq_manage',
      'knowledge_download',
      'knowledge_sync_read',
      'knowledge_sync_manage',
      'cloud_library',
      'download_cloud_library_file',
      'read_agent_artifacts',
      'manage_agent_artifacts',
      'read_calendar',
      'edit_calendar',
      'workspace_agents',
      'manage_workspace_agents',
      'agent_conversations_read',
      'agent_automations_read',
      'library_files_read',
      'reminders_read',
      'notifications_read',
      'templates_read',
    });
    for (final entry in selected) {
      final spec = specs.firstWhere((s) => s.name == entry['name']);
      final actions =
          (spec.inputSchema.toJson()['properties'] as Map)['action'] as Map?;
      for (final action in (entry['actions'] as List).cast<String>()) {
        expect(
          actions?['enum'],
          contains(action),
          reason: '${entry['name']}.$action',
        );
      }
    }
    expect(specs.map((s) => s.name).toSet().length, specs.length);
    final exposed = tools.exposedTools;
    expect(exposed.length, lessThanOrEqualTo(100));
    expect(exposed.map((s) => s.name).toSet().length, exposed.length);
    for (final spec in {...specs, ...exposed}) {
      expect(
        utf8
            .encode(jsonEncode({
              'name': spec.name,
              'description': spec.description,
              'inputSchema': spec.inputSchema.toJson(),
              'annotations': {
                'readOnlyHint': spec.readOnly,
                'destructiveHint': spec.destructive,
              },
            }))
            .length,
        lessThanOrEqualTo(32000),
        reason: spec.name,
      );
    }
    final output = Platform.environment['PONY_MCP_CONTRACTS'];
    if (output != null) {
      File(output).writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(
          exposed
              .map(
                (s) => {
                  'name': s.name,
                  'description': s.description,
                  'read_only': s.readOnly,
                  'destructive': s.destructive,
                  'inputSchema': s.inputSchema.toJson(),
                },
              )
              .toList(),
        ),
      );
    }
  });

  test('group dispatch validates one workspace and rechecks the leaf grant',
      () async {
    final denied = <String>{'knowledge_upload'};
    final tools = McpTools(
      endpoint: 'test',
      version: 'test',
      isAgentChannel: true,
      isToolAllowed: (name) => !denied.contains(name),
    );
    final exposed = tools.exposedTools;
    expect(exposed.map((s) => s.name), contains('knowledge_download'));
    expect(jsonEncode(exposed.map((s) => s.inputSchema.toJson()).toList()),
        isNot(contains('"knowledge_upload"')));
    final group = exposed.firstWhere((s) => s.name == 'knowledge_queries');
    expect(group.readOnly, isTrue);
    const args = {
      'workspace_id': 'w',
      'knowledge_read': {'action': 'bases'}
    };
    group.inputSchema.validate(args);
    final (leaf, input) = tools.resolveCall(group.name, args);
    expect(leaf, 'knowledge_read');
    expect(input, {'workspace_id': 'w', 'action': 'bases'});
    for (final invalid in [
      {
        ...args,
        'knowledge_faq_read': {'action': 'list'}
      },
      {
        ...args,
        'knowledge_read': {'workspace_id': 'another', 'action': 'bases'}
      },
      {
        'workspace_id': 'w',
        'knowledge_manage': {'action': 'save_manual'}
      },
    ]) {
      expect(
          () => tools.resolveCall(group.name, invalid), throwsFormatException);
    }
    denied.add(leaf);
    final response = await group.handler(args);
    expect(response.isError, isTrue);
    expect((response.content.single as TextContent).text,
        contains('permission_denied'));
  });

  test('read grants never include writes or file access handles', () {
    final tools = McpTools(
        endpoint: 'test',
        version: 'test',
        isAgentChannel: true,
        isToolAllowed: (name) => name.endsWith('_read'));
    final exposed = {for (final spec in tools.exposedTools) spec.name: spec};
    expect(exposed.values.every((s) => s.readOnly), isTrue);
    for (final entry in const {
      'agent_automations_read': 'delete_agent_automation',
      'agent_conversations_read': 'create_agent_conversation',
      'library_files_read': 'get_library_file',
      'reminders_read': 'delete_reminder',
      'templates_read': 'apply_template',
      'notifications_read': 'update_notification',
    }.entries) {
      final schema = exposed[entry.key]!.inputSchema;
      expect(
          () => schema.validate({'workspace_id': 'w', 'action': entry.value}),
          throwsA(anything));
    }
  });

  test('action-specific native schema rejects a request for another operation',
      () {
    final spec = McpTools(endpoint: 'test', version: 'test')
        .toolSpecs
        .firstWhere((s) => s.name == 'database_fields');
    spec.inputSchema.validate({
      'workspace_id': 'w',
      'view_id': 'v',
      'action': 'duplicate_database_field',
      'request': {'viewId': 'v', 'fieldId': 'f'},
    });
    expect(
      () => spec.inputSchema.validate({
        'workspace_id': 'w',
        'view_id': 'v',
        'action': 'duplicate_database_field',
        'request': {'unexpected': 'x'},
      }),
      throwsA(anything),
    );
    expect(
      () => spec.inputSchema.validate({
        'workspace_id': 'w',
        'view_id': 'v',
        'action': 'execute_arbitrary_event',
        'request': {},
      }),
      throwsA(anything),
    );
  });
}
