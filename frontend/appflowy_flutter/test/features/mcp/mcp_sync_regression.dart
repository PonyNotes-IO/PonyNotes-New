part of 'mcp_expansion_backend_test.dart';

void _syncRegression(
  McpTools tools,
  String Function() workspace,
  Future<Map<String, dynamic>> Function(String, Map<String, dynamic>) call,
  Future<String> Function(String) document,
) {
  test('document status reports a live observation, not a stale closed page', () async {
    final page = await document('文档同步状态');
    final args = {'page_id': page, 'operation': 'status'};
    final received = Completer<void>();
    final listener = DocumentSyncStateListener(id: page)
      ..start(didReceiveSyncState: (state) {
        if (state.value == syncPb.DocumentSyncState.SyncFinished &&
            !received.isCompleted) {
          received.complete();
        }
      });
    try {
      RustStreamReceiver.shared.observable.add(SubscribeObject(
        id: page,
        source: 'Document',
        ty: syncPb.DocumentNotification.DidUpdateDocumentSyncState.value,
        payload: syncPb.DocumentSyncStatePB(
          value: syncPb.DocumentSyncState.SyncFinished,
        ).writeToBuffer(),
      ));
      await received.future.timeout(const Duration(seconds: 1));
      final result = await call('document_sync', args);
      expect(result['state'], {'value': 'SyncFinished'});
      expect(result['observed'], isTrue);
      expect(result['retry_requested'], isFalse);
    } finally {
      await listener.stop();
    }
    final closed = await tools.executeTool('document_sync', {
      'workspace_id': workspace(),
      ...args,
    });
    expect(closed.isError, isFalse);
    final body = jsonDecode((closed.content.single as TextContent).text);
    expect(body['page_id'], page);
    expect(body['state']['value'], isNot('SyncFinished'));
    expect(body['observed'], body['state']['value'] != 'Unknown');

    final retry = await call('document_sync', {...args, 'operation': 'retry'});
    expect(retry['retry_requested'], isTrue);
    RustStreamReceiver.shared.observable.add(SubscribeObject(
      id: page,
      source: 'Document',
      ty: syncPb.DocumentNotification.DidUpdateDocumentSyncState.value,
      payload: syncPb.DocumentSyncStatePB(
        value: syncPb.DocumentSyncState.SyncDelayed,
      ).writeToBuffer(),
    ));
    await Future<void>.delayed(Duration.zero);
    final polled = await call('document_sync', args);
    expect(polled['state'], {'value': 'SyncDelayed'});
    expect(polled['observed'], isTrue);
    expect(polled['retry_requested'], isFalse);
  });

  test('undo and redo report the live history flags without a raw snapshot', () async {
    final page = await document('撤销重做');
    await call('insert_block', {
      'page_id': page,
      'block_type': 'paragraph',
      'text': '可撤销段落',
    });
    Future<Map<String, dynamic>> history(String operation) =>
        call('document_versions', {
          'action': 'document_history_action',
          'page_id': page,
          'operation': operation,
        });
    final undo = await history('undo');
    expect(undo['completed'], isTrue);
    expect(undo['can_redo'], isTrue);
    expect(undo, isNot(contains('document')));
    final redo = await history('redo');
    expect(redo['completed'], isTrue);
    expect(redo['can_undo'], isTrue);
    expect((await history('redo'))['completed'], isFalse);
    final blocks = await call('list_blocks', {'page_id': page});
    expect((blocks['blocks'] as List).map((b) => b['text']), contains('可撤销段落'));
  });

  test('unsupported device status is data, not an authorization failure', () async {
    final status = await call('device_actions', {
      'device_capability_request': {
        'capability': 'notifications',
        'operation': 'status',
      },
    });
    expect(status['capability'], 'notifications');
    expect(status['supported'], isFalse);
    expect(status['status'], 'unsupported');
  }, skip: !Platform.isWindows && !Platform.isLinux);

  test('reminder creation persists one accessible reminder', () async {
    final page = await document('提醒就绪');
    final created = await call('personal_organizer', {
      'reminders': {
        'action': 'create_reminder',
        'page_id': page,
        'scheduled_at': '2099-01-01T00:00:00Z',
        'title': '提醒就绪',
      },
    });
    final id = created['data']['id'] as String;
    addTearDown(() async {
      await call('personal_organizer', {
        'reminders': {'action': 'delete_reminder', 'reminder_id': id},
      });
    });
    final saved = await call('personal_organizer', {
      'reminders': {'action': 'get_reminder', 'reminder_id': id},
    });
    expect(saved['data']['objectId'], page);
    expect(saved['data']['title'], '提醒就绪');
  });
}
