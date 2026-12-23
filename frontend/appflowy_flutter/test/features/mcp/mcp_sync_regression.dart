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
    expect(closed.isError, isTrue);
    final body = jsonDecode((closed.content.single as TextContent).text);
    expect(body['error']['code'], 'not_ready');
    expect(body['error']['details']['page_id'], page);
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
