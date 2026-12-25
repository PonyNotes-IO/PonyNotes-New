part of 'mcp_expansion_backend_test.dart';

void _blockRegression(
  McpTools tools,
  String Function() workspace,
  Future<Map<String, dynamic>> Function(String, Map<String, dynamic>) call,
  Future<String> Function(String) document,
) {
  Future<Node> readBlock(String page, String id) async =>
      (await DocumentService().getDocument(documentId: page).getOrThrow())
          .buildNode(id)!;

  test('column count alone distributes widths; media alignment persists', () async {
    final page = await document('MCP columns and media');
    final columns = (await call('insert_block', {
      'page_id': page,
      'block_type': 'columns',
      'column_count': 3,
    }))['block_id'] as String;
    await call('document_blocks', {
      'action': 'update_columns',
      'page_id': page,
      'block_id': columns,
      'column_count': 2,
    });
    final saved = await readBlock(page, columns);
    expect(saved.children.map((n) => n.attributes['ratio']), [0.5, 0.5]);

    final image = (await call('insert_block', {
      'page_id': page,
      'block_type': 'image',
      'url': 'https://example.invalid/image.png',
    }))['block_id'] as String;
    await call('document_blocks', {
      'action': 'update_media_block',
      'page_id': page,
      'block_id': image,
      'align': 'left',
    });
    expect((await readBlock(page, image)).attributes['align'], 'left');
  });

  test('table set and clear preserve unaddressed cells and reject overflow', () async {
    final page = await document('MCP table');
    final id = (await call('insert_block', {
      'page_id': page,
      'block_type': 'table',
      'rows': [
        ['a', 'b'],
        ['c', 'd'],
      ],
    }))['block_id'] as String;
    final table = {
      'page_id': page,
      'block_id': id,
      'action': 'edit_simple_table',
      'operation': 'set',
    };
    Future<List<String>> cells() async => [
          for (final row in (await readBlock(page, id)).children)
            for (final cell in row.children)
              cell.children.single.delta!.toPlainText(),
        ];
    await call('document_blocks', {
      ...table,
      'row': 1,
      'column': 1,
      'values': ['changed'],
    });
    expect(await cells(), ['a', 'b', 'c', 'changed']);
    for (final invalid in [
      {'row': 1, 'column': 2, 'values': ['outside']},
      {'row': 1, 'column': 1, 'values': ['first', 'outside']},
      {'row': 1, 'values': <String>[]},
      {'row': 1, 'column': 0, 'operation': 'delete'},
    ]) {
      final result = await tools.executeTool('document_blocks', {
        'workspace_id': workspace(),
        ...table,
        ...invalid,
      });
      final payload = jsonDecode((result.content.single as TextContent).text);
      expect(payload['error']['code'], 'invalid_params', reason: '$payload');
    }
    expect(await cells(), ['a', 'b', 'c', 'changed']);
    await call('document_blocks', {
      ...table,
      'column': 1,
      'values': ['top'],
    });
    await call('document_blocks', {
      ...table,
      'row': 1,
      'values': ['bottom'],
    });
    await call('document_blocks', {
      ...table,
      'operation': 'clear',
      'row': 0,
      'column': 0,
    });
    expect(await cells(), ['', 'top', 'bottom', 'changed']);
  });

  test('block discovery requires transform inputs and enumerates operations', () {
    final schema = tools.toolSpecs
        .firstWhere((spec) => spec.name == 'document_blocks')
        .inputSchema;
    final split = <String, dynamic>{
      'workspace_id': workspace(),
      'page_id': 'page',
      'block_id': 'block',
      'action': 'transform_blocks',
      'operation': 'split',
      'expected_text': 'ab',
      'offset': 1,
    };
    schema.validate(split);
    for (final key in ['block_id', 'operation', 'expected_text', 'offset']) {
      expect(
        () => schema.validate({...split}..remove(key)),
        throwsA(isA<JsonSchemaValidationException>()),
        reason: key,
      );
    }
    schema.validate({...split, 'operation': 'merge', 'block_ids': ['block', 'next']});
    for (final operation in ['merge', 'delete', 'unknown']) {
      expect(
        () => schema.validate({...split, 'operation': operation}),
        throwsA(isA<JsonSchemaValidationException>()),
      );
    }
    for (final operation in ['split', 'set', 'unknown']) {
      expect(
        () => schema.validate({
          ...split,
          'action': 'edit_simple_table',
          'operation': operation,
          'row': 0,
        }),
        throwsA(isA<JsonSchemaValidationException>()),
      );
    }
  });
}
