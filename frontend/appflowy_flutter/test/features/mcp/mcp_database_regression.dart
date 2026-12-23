part of 'mcp_expansion_backend_test.dart';

void _databaseRegressionTests(
  McpTools tools,
  String Function() workspace,
  Future<Map<String, dynamic>> Function(String, Map<String, dynamic>) call,
  Future<String> Function(String) document,
) {
  Future<String> grid() async {
    final created = await call('insert_block', {
      'page_id': await document('MCP database regression'),
      'block_type': 'grid',
    });
    return created['database_view_id'] as String;
  }

  Future<void> expectError(
    String tool,
    Map<String, dynamic> args,
    String code,
  ) async {
    final result = await tools.executeTool(tool, {
      'workspace_id': workspace(),
      ...args,
    });
    final body = jsonDecode((result.content.single as TextContent).text);
    expect(result.isError, isTrue, reason: '$tool: $body');
    expect(body['error']['code'], code, reason: '$tool: $body');
  }

  test('native publishing schema requires view identifiers', () {
    final schema = tools.toolSpecs
        .firstWhere((spec) => spec.name == 'site_publishing')
        .inputSchema;
    for (final action in ['get_publish_info', 'publish_page']) {
      expect(
        () => schema.validate({
          'workspace_id': workspace(),
          'action': action,
          'request': <String, dynamic>{},
        }),
        throwsA(isA<JsonSchemaValidationException>()),
      );
    }
  });

  test('layout-only updates switch the database; mismatched options fail', () async {
    final view = await grid();
    final args = {'view_id': view, 'action': 'update_database_view'};
    for (final layout in ['Board', 'Grid']) {
      await call('database_views', {
        ...args,
        'request': {'viewId': view, 'layoutType': layout},
      });
      final read = await call('query_database', {'view_id': view});
      expect(read['layout'], layout);
    }
    await expectError('database_views', {
      ...args,
      'request': {'layoutType': 'Grid', 'board': <String, dynamic>{}},
    }, 'invalid_params');
  });

  test('missing relation returns rows, unknown explicit target remains an error', () async {
    final view = await grid();
    final args = {'view_id': view, 'action': 'list_relation_targets'};
    final result = await call('database_cells', {
      ...args,
      'request': <String, dynamic>{},
    });
    expect(result['data']['rows'], <Object>[]);
    await expectError('database_cells', {
      ...args,
      'request': {'value': 'missing-database'},
    }, 'not_found');
  });

  test('typed writes cannot overwrite the edited source row after duplication', () async {
    final view = await grid();
    final initial = await call('query_database', {'view_id': view});
    final name = (initial['fields'] as List).firstWhere(
      (field) => field['type'] == 'RichText',
    )['id'];
    final row = (await call('create_database_row', {
      'view_id': view,
      'cells': [
        {'field': name, 'value': 'original'},
      ],
    }))['row_id'];
    await call('update_database_cell', {
      'view_id': view,
      'row_id': row,
      'field': name,
      'value': 'edited',
    });
    await call('database_rows', {
      'view_id': view,
      'action': 'duplicate_database_row',
      'request': {'rowId': row},
    });
    final cell = {'viewId': view, 'rowId': row, 'fieldId': name};
    await expectError('database_cells', {
      'view_id': view,
      'action': 'update_checklist_cell',
      'request': {'cellId': cell},
    }, 'invalid_params');
    for (final action in ['summarize', 'translate']) {
      await expectError('database_ai_action', {
        'view_id': view,
        'action': action,
        'request': cell,
      }, 'invalid_params');
    }
    final read = await call('query_database', {'view_id': view});
    final edited = (read['rows'] as List)
        .where((r) => r['cells_by_id'][name]['text'] == 'edited')
        .map((r) => r['row_id'])
        .toSet();
    expect(edited, hasLength(2));
    expect(edited, contains(row));
  });
}
