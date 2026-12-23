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
      final updated = await call('database_views', {
        ...args,
        'request': {'viewId': view, 'layoutType': layout},
      });
      expect(updated['view_id'], view);
      expect(updated['layout'], layout);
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

  test('empty database filters and cells keep list and column types', () async {
    final view = await grid();
    final filters = await call('database_views', {
      'view_id': view,
      'action': 'manage_database_filters',
      'operation': 'list',
      'request': <String, dynamic>{},
    });
    expect(filters['data']['items'], isEmpty);
    final row = (await call('create_database_row', {'view_id': view}))['row_id'];
    final fields = <String, String>{};
    for (final type in ['date', 'single_select', 'number', 'checkbox']) {
      final field = await call('create_database_field', {
        'view_id': view,
        'name': type,
        'type': type,
      });
      fields[field['field_id'] as String] = field['type'] as String;
    }
    Future<Map> cells() async {
      final result = await call('query_database', {
        'view_id': view,
        'row_ids': [row],
      });
      return (result['rows'] as List).single['cells_by_id'] as Map;
    }

    final empty = await cells();
    for (final field in fields.entries) {
      expect(empty[field.key]['type'], field.value);
      expect(empty[field.key]['text'], '');
    }
    final date = fields.keys.first;
    final dateArgs = {'view_id': view, 'action': 'update_date_cell'};
    final cellId = {'rowId': row, 'fieldId': date};
    await call('database_cells', {
      ...dateArgs,
      'request': {'cellId': cellId, 'timestamp': '1798675200'},
    });
    final saved = (await cells())[date]['text'];
    expect(saved, startsWith('2026-12-'));
    for (final key in ['timestamp', 'endTimestamp']) {
      await expectError('database_cells', {
        ...dateArgs,
        'request': {'cellId': cellId, key: '1798675200000'},
      }, 'invalid_params');
    }
    expect((await cells())[date]['text'], saved);
    final select = fields.keys.elementAt(1);
    final options = {'view_id': view, 'action': 'manage_select_options'};
    final created = await call('database_fields', {
      ...options,
      'operation': 'create',
      'request': {'fieldId': select, 'optionName': 'red'},
    });
    final id = created['data']['id'];
    await call('database_fields', {
      ...options,
      'operation': 'update',
      'request': {
        'fieldId': select,
        'items': [
          {'id': id, 'name': 'blue'},
        ],
      },
    });
    expect((await cells())[select]['text'], '');
    await call('update_database_cell', {
      'view_id': view,
      'row_id': row,
      'field': select,
      'operation': 'set',
      'option_ids': [id],
    });
    expect((await cells())[select]['text'], 'blue');
  });

  test('row details resolve a stable document for a new row', () async {
    final view = await grid();
    final row = (await call('create_database_row', {'view_id': view}))['row_id'];
    final args = {
      'view_id': view,
      'action': 'database_row_document',
      'request': {'rowId': row},
    };
    final result = await call('database_rows', args);
    expect(result['row_id'], row);
    expect(result['document_id'], isNotEmpty);
    expect(result['document']['page_id'], result['document_id']);
    expect(result['document']['is_document'], isTrue);
    final second = await call('database_rows', args);
    expect(second['document_id'], result['document_id']);
  });

  test('local AI reports missing service without erasing summary', () async {
    final view = await grid();
    final initial = await call('query_database', {'view_id': view});
    final name = (initial['fields'] as List).firstWhere(
      (field) => field['type'] == 'RichText',
    )['id'];
    final summary = (await call('create_database_field', {
      'view_id': view,
      'name': 'summary',
      'type': 'summary',
    }))['field_id'];
    final row = (await call('create_database_row', {
      'view_id': view,
      'cells': [
        {'field': name, 'value': 'source'},
        {'field': summary, 'value': 'kept'},
      ],
    }))['row_id'];
    await expectError('database_ai_action', {
      'view_id': view,
      'action': 'summarize',
      'request': {'rowId': row, 'fieldId': summary},
    }, 'ai_not_configured');
    final read = await call('query_database', {
      'view_id': view,
      'row_ids': [row],
    });
    expect((read['rows'] as List).single['cells_by_id'][summary]['text'], 'kept');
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
    final copy = await call('database_rows', {
      'view_id': view,
      'action': 'duplicate_database_row',
      'request': {'rowId': row},
    });
    expect(copy['row_id'], isNot(row));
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
    expect(edited, contains(copy['row_id']));
  });
}
