import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:appflowy/features/agent/application/agent_artifacts.dart';
import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/features/agent/application/agent_definition.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/agent/application/agent_reference.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  const account = AgentCloudAccount(
    baseUrl: 'https://cloud.test',
    accessToken: 'login',
    userId: 'one',
  );
  test(
      'reference catalog uses login credentials and discards an account change',
      () async {
    var current = account;
    final service = AgentService(
      account: () async => current,
      client: MockClient((request) async {
        expect(
          request.url.path,
          '/api/ai/agent/conversations/workspace/references',
        );
        expect(request.headers['Authorization'], 'Bearer login');
        current = const AgentCloudAccount(
          baseUrl: 'https://cloud.test',
          accessToken: 'other',
          userId: 'two',
        );
        return http.Response(
          '{"items":[{"kind":"file","id":"file","name":"private.pdf","knowledge_ids":["file"]}]}',
          200,
        );
      }),
    );
    await expectLater(service.references('workspace'), throwsStateError);
  });
  test(
      'legacy reference catalogs use real workspace spaces without widening scope',
      () async {
    var current = account;
    var switchDuringRead = false;
    ViewPB view(String id, String parent, {String extra = '', String? name}) =>
        ViewPB(id: id, parentViewId: parent, name: name ?? id, extra: extra);
    final service = AgentService(
      account: () async => current,
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'items': [
              for (final id in [
                'private',
                'shared',
                'unknown',
                'cycle',
                'other',
              ])
                {'kind': 'note', 'id': id, 'name': id},
              {
                'kind': 'note',
                'id': 'server',
                'name': 'server',
                'visibility': 'private',
                'space_name': '服务器空间',
              },
              {'kind': 'file', 'id': 'private', 'name': 'file'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
      referenceViews: () async {
        if (switchDuringRead) {
          current = const AgentCloudAccount(
            baseUrl: 'https://cloud.test',
            accessToken: 'other',
            userId: 'two',
          );
        }
        return [
          view('workspace', ''),
          view(
            'private-space',
            'workspace',
            name: '研发 / 个人',
            extra: '{"is_space":true,"space_permission":1}',
          ),
          view(
            'shared-space',
            'workspace',
            name: '团队空间',
            extra: '{"is_space":true,"space_permission":0}',
          ),
          view('unknown-space', 'workspace', extra: '{"is_space":true}'),
          view('private', 'nested'),
          view('nested', 'private-space'),
          view('shared', 'shared-space'),
          view('unknown', 'unknown-space'),
          view('cycle', 'cycle'),
          view('other', 'other-workspace'),
          view(
            'other-workspace',
            '',
            extra: '{"is_space":true,"space_permission":1}',
          ),
          view('server', 'shared-space'),
          view('local-only', 'private-space'),
        ];
      },
    );
    final items = await service.references('workspace');
    expect(items, hasLength(7));
    expect(items[0].noteSection, '私有笔记');
    expect(items[0].noteSpace, '研发 / 个人');
    expect(items[1].noteSection, '协作笔记');
    expect(items[1].noteSpace, '团队空间');
    expect(items.sublist(2, 5).map((i) => i.visibility), everyElement(isNull));
    expect(items[5].visibility, 'private');
    expect(items[5].spaceName, '服务器空间');
    expect(items[6].kind, 'file');
    expect(items[6].visibility, isNull);
    switchDuringRead = true;
    await expectLater(service.references('workspace'), throwsStateError);
  });
  test('SSE preserves split UTF8, multiline data and complete boundaries',
      () async {
    final encoded = utf8.encode(
      ': ping\r\ndata: {"response_type":"answer",\r\ndata: "content":"笔记😀"}\r\n\r\ndata: {"response_type":"complete"}\n\ndata: [DONE]\n\n',
    );
    final events = await AgentService.decodeEvents(
      Stream.fromIterable(encoded.map((byte) => [byte])),
    ).toList();
    expect(
      events.map((event) => event['response_type']),
      ['answer', 'complete'],
    );
    expect(events.first['content'], '笔记😀');
    await expectLater(
      AgentService.decodeEvents(
        Stream.value(utf8.encode('data: invalid\n\n')),
      ).toList(),
      throwsFormatException,
    );
  });

  test(
      'Cloud owns conversation identity and receives a model choice, not a pi token',
      () async {
    final stream = StreamController<List<int>>();
    String? registeredClient;
    final client = MockClient.streaming((request, body) async {
      expect(request.headers['Authorization'], 'Bearer login');
      expect(
        request.url.path
            .startsWith('/api/ai/agent/conversations/workspace/document'),
        true,
      );
      if (request.url.path.endsWith('/tools')) {
        if (request.method == 'POST') {
          final registration = jsonDecode(await body.bytesToString()) as Map;
          registeredClient = registration['client_id'] as String;
          expect(
            (registration['tools'] as List)
                .any((tool) => tool['name'] == 'create_page'),
            true,
          );
          expect(
            (registration['tools'] as List)
                .any((tool) => tool['name'] == 'update_database_cell'),
            true,
          );
        }
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(request.method == 'GET' ? '{"calls":[]}' : ''),
          ),
          request.method == 'GET' ? 200 : 204,
        );
      }
      if (request.method == 'GET') {
        return http.StreamedResponse(
          Stream.value(utf8.encode('{"messages":[],"sources":{}}')),
          200,
        );
      }
      expect(request.url.path.endsWith('/messages'), true);
      final data = jsonDecode(await body.bytesToString()) as Map;
      expect(registeredClient, isNotEmpty);
      expect(data['client_id'], registeredClient);
      expect(data['mode'], 'quick-answer');
      expect(data['model'], {
        'model_name': 'managed',
        'is_internal': true,
        'supports_reasoning': false,
      });
      expect(data['query'], '分析笔记');
      expect(data['reasoning_effort'], 'medium');
      expect(data['attachments'], [
        {'file_name': '扫描.pdf', 'file_size': 4, 'data': 'JVBERg=='},
      ]);
      expect(data['references'], [
        {'kind': 'note', 'id': 'selected-note'},
      ]);
      expect(data['images'], [
        {'data': 'data:image/png;base64,aW1hZ2U='},
      ]);
      return http.StreamedResponse(
        stream.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    });
    final controller = AgentController(
      chatId: 'document',
      workspaceId: () async => 'workspace',
      service: AgentService(client: client, account: () async => account),
      internalService: AgentInternalService(
        account: () async => account,
        client: MockClient(
          (_) async => http.Response(
            '{"unit":"USD","remaining":1,"credits_per_usd":100}',
            200,
          ),
        ),
      ),
    )..providerConfig =
        const AiProviderConfig(modelName: 'managed', isInternal: true);
    await controller.connect();
    controller.configureMode(false);
    controller.permissions.disabledTools.add('search_notes');
    final accepted = controller.send(
      '分析笔记',
      contextReferences: const [
        AgentReference(kind: 'note', id: 'selected-note', name: '项目笔记'),
      ],
      images: [
        {'mimeType': 'image/png', 'data': 'aW1hZ2U='},
      ],
      attachments: [
        {'file_name': '扫描.pdf', 'file_size': 4, 'data': 'JVBERg=='},
      ],
    );
    await Future<void>.delayed(Duration.zero);
    stream.add(
      utf8.encode(
        'data: {"response_type":"scope","data":{"sources":{"doc":{"title":"笔记","url":""}},"attachments":[{"id":"upload-id","file_name":"扫描.pdf","file_size":4,"status":"processing"}]}}\n\n',
      ),
    );
    expect(await accepted, true);
    final uploaded =
        (controller.messages.single['attachments'] as List).single as Map;
    expect(uploaded['id'], 'upload-id');
    expect(uploaded['status'], 'processing');
    expect(uploaded.containsKey('data'), false);
    expect(controller.running, true);
    await expectLater(
      controller.send(
        '补充',
        behavior: 'steer',
        contextReferences: const [
          AgentReference(kind: 'file', id: 'file', name: '报告'),
        ],
      ),
      throwsStateError,
    );
    stream.add(
      utf8.encode(
        'data: {"response_type":"answer","assistant_message_id":"answer","content":"结果"}\n\n',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.streamingText, '结果');
    await stream.close();
    await Future<void>.delayed(Duration.zero);
    expect(controller.connected, false);
    expect(controller.error, contains('重新连接'));
    await controller.disconnect();
    expect(controller.messages, isEmpty);
    controller.dispose();
    client.close();
  });

  test('Agent mode switches per turn and survives delayed history refresh',
      () async {
    final streams = <StreamController<List<int>>>[];
    final sentModes = <String>[];
    final sentAgents = <Map?>[];
    final refreshRequested = Completer<void>();
    final history = Completer<String>();
    var historyReads = 0;
    final client = MockClient.streaming((request, body) async {
      expect(
        request.url.path,
        startsWith('/api/ai/agent/conversations/workspace/document'),
      );
      if (request.url.path.endsWith('/tools')) {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(request.method == 'GET' ? '{"calls":[]}' : ''),
          ),
          request.method == 'GET' ? 200 : 204,
        );
      }
      if (request.method == 'GET') {
        historyReads++;
        if (historyReads == 2) refreshRequested.complete();
        final data = historyReads == 2
            ? await history.future
            : '{"mode":"quick-answer","messages":[],"sources":{}}';
        return http.StreamedResponse(Stream.value(utf8.encode(data)), 200);
      }
      expect(request.url.path.endsWith('/messages'), true);
      final data = jsonDecode(await body.bytesToString()) as Map;
      sentModes.add(data['mode'] as String);
      sentAgents.add(data['agent'] as Map?);
      final stream = StreamController<List<int>>();
      streams.add(stream);
      stream.add(utf8.encode('data: {"response_type":"scope"}\n\n'));
      return http.StreamedResponse(
        stream.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    });
    final controller = AgentController(
      chatId: 'document',
      workspaceId: () async => 'workspace',
      service: AgentService(client: client, account: () async => account),
      internalService: AgentInternalService(
        account: () async => account,
        client: MockClient(
          (_) async => http.Response(
            '{"unit":"USD","remaining":1,"credits_per_usd":100}',
            200,
          ),
        ),
      ),
    )..providerConfig =
        const AiProviderConfig(modelName: 'managed', isInternal: true);
    addTearDown(() async {
      for (final stream in streams) {
        await stream.close();
      }
      await controller.disconnect();
      controller.dispose();
      client.close();
    });
    await controller.connect();
    expect(controller.mode, 'quick-answer');
    controller.configureMode(true);
    controller.permissions.disabledTools.add('search_notes');
    expect(await controller.send('第一轮'), true);
    expect(controller.running, true);
    const custom = AgentDefinition(
      id: '30d7a11c-1bb2-47a1-9c0b-a005643982d1',
      name: '我的检索助手',
      mode: 'quick-answer',
      group: 'private',
    );
    controller.configureAgent(custom);
    expect(controller.mode, 'quick-answer');
    expect(controller.running, true);
    expect(controller.messages.single['content'], '第一轮');
    streams.first.add(utf8.encode('data: {"response_type":"complete"}\n\n'));
    await streams.first.close();
    await refreshRequested.future.timeout(const Duration(seconds: 5));
    final historyApplied = Completer<void>();
    void refreshed() {
      if (controller.messages.any((m) => m['id'] == 'answer') &&
          !historyApplied.isCompleted) {
        historyApplied.complete();
      }
    }

    controller.addListener(refreshed);
    history.complete(
      jsonEncode({
        'mode': 'smart-reasoning',
        'selected_agent': AgentDefinition.smartReasoning.toJson(),
        'messages': [
          {'id': 'question', 'role': 'user', 'content': '第一轮'},
          {'id': 'answer', 'role': 'assistant', 'content': '回答'},
        ],
        'sources': {},
      }),
    );
    await historyApplied.future.timeout(const Duration(seconds: 5));
    controller.removeListener(refreshed);
    expect(controller.mode, 'quick-answer');
    expect(controller.messages.length, 2);
    expect(await controller.send('第二轮'), true);
    expect(sentModes, ['smart-reasoning', 'quick-answer']);
    expect(sentAgents.last?['id'], custom.id);
    expect(controller.selectedAgent?.id, custom.id);
    expect(controller.chatId, 'document');
    expect(controller.messages.length, 3);
  });

  test('generated files stay local until the file is explicitly uploaded',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('agent-local-output-');
    addTearDown(() => directory.delete(recursive: true));
    var uploads = 0;
    var downloads = 0;
    var staleHistory = false;
    const identity = 'https://cloud.test|one|workspace';
    const removedUrl = '/api/file_storage/workspace/blob/removed.txt';
    final client = MockClient.streaming((request, body) async {
      if (request.method == 'PUT') {
        await body.drain<void>();
        uploads++;
        return http.StreamedResponse(
          Stream.value(
            utf8.encode('{"code":1028,"message":"quota exceeded"}'),
          ),
          200,
        );
      }
      if (request.url.path.endsWith('/tools')) {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(request.method == 'GET' ? '{"calls":[]}' : ''),
          ),
          request.method == 'GET' ? 200 : 204,
        );
      }
      if (request.url.path.contains('/artifacts/') ||
          request.url.path.startsWith('/api/file_storage/')) {
        downloads++;
        return http.StreamedResponse(Stream.value(utf8.encode('local')), 200);
      }
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            jsonEncode({
              'messages': [
                {
                  'id': 'answer',
                  'role': 'assistant',
                  'content': '文件已生成',
                  'artifacts': [
                    {
                      'index': 0,
                      'file_name': 'report.txt',
                      'file_size': 5,
                      if (staleHistory) 'cloud_url': removedUrl,
                    },
                    if (staleHistory)
                      {
                        'index': 1,
                        'file_name': 'unknown.txt',
                        'file_size': 5,
                      },
                  ],
                }
              ],
              'sources': {},
            }),
          ),
        ),
        200,
      );
    });
    final controller = AgentController(
      chatId: 'collaborative-document',
      workspaceId: () async => 'workspace',
      artifacts: AgentArtifacts(directory: () async => directory),
      service: AgentService(client: client, account: () async => account),
      internalService: AgentInternalService(
        account: () async => account,
        client: MockClient(
          (_) async => http.Response(
            '{"unit":"USD","remaining":1,"credits_per_usd":100}',
            200,
          ),
        ),
      ),
    )..providerConfig =
        const AiProviderConfig(modelName: 'managed', isInternal: true);
    addTearDown(() async {
      await controller.disconnect();
      controller.dispose();
      client.close();
    });
    await controller.connect();
    final timeout = DateTime.now().add(const Duration(seconds: 5));
    while (controller.savingArtifacts && DateTime.now().isBefore(timeout)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(uploads, 0);
    expect(controller.artifactError, isNull);
    expect(await controller.artifactFiles['answer/0']!.readAsString(), 'local');
    expect(
      (controller.messages.single['artifacts'] as List).single,
      isNot(contains('cloud_url')),
    );
    await expectLater(
      controller.syncArtifact(controller.savedArtifacts.single),
      throwsA(isA<StateError>().having(
          (error) => error.message, 'message', contains('quota exceeded'))),
    );
    expect(uploads, 1);
    expect(await controller.artifactFiles['answer/0']!.readAsString(), 'local');
    expect(controller.savedArtifacts.single.cloudUrl, isNull);
    // Once a user explicitly removes a cloud copy, keep this artifact local
    // even if automatic sync is enabled for the conversation.
    await controller.artifacts.clearCloudLink(
      identity,
      controller.savedArtifacts.single,
    );
    final unknown = await controller.artifacts.cloudReference(
      identity,
      {
        'document': controller.chatId,
        'message_id': 'answer',
        'index': 1,
        'file_name': 'unknown.txt',
        'file_size': 5,
        'created_at': '2026-01-01T00:00:00Z',
        'document_name': '',
        'cloud_url': removedUrl,
        'mine': true,
      },
      independent: false,
    );
    expect(unknown.cached, isFalse);
    await controller.artifacts.clearCloudLink(identity, unknown);
    await controller.configureCloudSync(true);
    expect(controller.cloudSync, isTrue);
    expect(uploads, 1);
    await controller.disconnect();
    staleHistory = true;
    final reloaded = Completer<void>();
    void waitForFiles() {
      if (!controller.savingArtifacts &&
          controller.savedArtifacts.isNotEmpty &&
          !reloaded.isCompleted) {
        reloaded.complete();
      }
    }

    controller.addListener(waitForFiles);
    await controller.connect();
    await reloaded.future.timeout(const Duration(seconds: 5));
    controller.removeListener(waitForFiles);
    final retained = controller.savedArtifacts.single;
    expect(retained.index, 0);
    expect(retained.cloudUrl, isNull);
    expect(await retained.file.readAsString(), 'local');
    expect(downloads, 1);
    expect(uploads, 1);
    await controller.artifacts.delete(identity, retained);
    controller.forgetLocalArtifact(retained);
    await controller.saveArtifacts();
    expect(controller.savedArtifacts, isEmpty);
    expect(uploads, 1);
  });

  test('shared history uses the owner cloud copy without a second upload',
      () async {
    final directory = await Directory.systemTemp.createTemp('shared-artifact-');
    addTearDown(() => directory.delete(recursive: true));
    final storage = AgentArtifacts(directory: () async => directory);
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/tools')) {
        return http.Response(
          request.method == 'GET' ? '{"calls":[]}' : '',
          request.method == 'GET' ? 200 : 204,
        );
      }
      expect(request.method, 'GET');
      if (request.url.path.startsWith('/api/file_storage/')) {
        return http.Response('cloud', 200);
      }
      return http.Response(
        jsonEncode({
          'visibility': 'shared',
          'messages': [
            {
              'id': 'answer',
              'role': 'assistant',
              'content': 'done',
              'artifacts': [
                {'file_name': 'report.txt', 'index': 0, 'file_size': 5},
              ],
            },
          ],
          'cloud_artifacts': {
            'answer/0': {
              'message_id': 'answer',
              'index': 0,
              'file_name': 'report.txt',
              'file_size': 5,
              'cloud_url': '/api/file_storage/workspace/blob/report.txt',
            },
          },
        }),
        200,
      );
    });
    final controller = AgentController(
      chatId: 'shared',
      independent: true,
      workspaceId: () async => 'workspace',
      artifacts: storage,
      service: AgentService(client: client, account: () async => account),
      internalService: AgentInternalService(
        account: () async => account,
        client: MockClient((_) async => http.Response('', 403)),
      ),
    )..providerConfig =
        const AiProviderConfig(modelName: 'managed', isInternal: true);
    addTearDown(() async {
      await controller.disconnect();
      controller.dispose();
      client.close();
    });
    await controller.connect();
    final timeout = DateTime.now().add(const Duration(seconds: 5));
    while (controller.savingArtifacts && DateTime.now().isBefore(timeout)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(controller.artifactError, isNull);
    expect(controller.savedArtifacts.single.shared, isTrue);
    expect(await controller.savedArtifacts.single.file.readAsString(), 'cloud');
    final entries = await storage.list('https://cloud.test|one|workspace');
    expect(entries.single.shared, isTrue);
    expect(entries.single.cloudUrl, isNotNull);
  });

  test(
      'a second device restores cloud files even when model credits are unavailable',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('agent-cloud-restore-');
    addTearDown(() => directory.delete(recursive: true));
    final downloaded = Completer<void>();
    final client = MockClient.streaming((request, body) async {
      if (request.url.path.startsWith('/api/file_storage/')) {
        expect(request.headers['Authorization'], 'Bearer login');
        downloaded.complete();
        return http.StreamedResponse(Stream.value(utf8.encode('saved')), 200);
      }
      if (request.url.path.endsWith('/tools')) {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(request.method == 'GET' ? '{"calls":[]}' : ''),
          ),
          request.method == 'GET' ? 200 : 204,
        );
      }
      return http.StreamedResponse(
        Stream.value(utf8.encode('{"messages":[],"sources":{}}')),
        200,
      );
    });
    final controller = AgentController(
      chatId: 'document',
      workspaceId: () async => 'workspace',
      artifacts: AgentArtifacts(directory: () async => directory),
      cloudArtifacts: {
        'answer/0': {
          'message_id': 'answer',
          'index': 0,
          'file_name': 'report.txt',
          'file_size': 5,
          'cloud_url':
              'https://cloud.test/api/file_storage/workspace/blob/report.txt',
        },
      },
      service: AgentService(client: client, account: () async => account),
      internalService: AgentInternalService(
        account: () async => account,
        client: MockClient((_) async => http.Response('积分不足', 403)),
      ),
    );
    addTearDown(() async {
      await controller.disconnect();
      controller.dispose();
      client.close();
    });
    await controller.connect();
    await downloaded.future.timeout(const Duration(seconds: 5));
    final timeout = DateTime.now().add(const Duration(seconds: 5));
    while (controller.savingArtifacts && DateTime.now().isBefore(timeout)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(controller.cloudSync, false);
    expect(controller.artifactError, isNull);
    expect(await controller.artifactFiles['answer/0']!.readAsString(), 'saved');
    expect(controller.messages.single['id'], 'answer');
  });

  test('only an executed library search adds results to the current turn', () {
    final controller = AgentController(chatId: 'doc');
    addTearDown(controller.dispose);
    controller.messages.add({'role': 'user', 'content': '怎么报销？'});
    controller.receive({
      'response_type': 'scope',
      'data': {'sources': {}}
    });
    expect(controller.messages.single.containsKey('library_search'), isFalse);
    controller.messages.add({'role': 'user', 'content': '怎么开票？'});
    controller.receive({
      'response_type': 'scope',
      'data': {
        'library_search': {'documents': 0, 'faq': 1}
      },
    });
    expect(controller.messages.first.containsKey('library_search'), isFalse);
    expect(controller.messages.last['library_search']['faq'], 1);
  });

  test('tool preamble, replacement and references follow WeKnora events',
      () async {
    final controller = AgentController(chatId: 'doc');
    controller
        .receive({'response_type': 'answer', 'id': 'a', 'content': '先查一下'});
    controller.receive({
      'response_type': 'tool_call',
      'data': {
        'tool_call_id': 't',
        'tool_name': 'search_knowledge',
        'arguments': {'query': '会议'},
      },
    });
    expect(controller.streamingText, isEmpty);
    controller.receive({
      'response_type': 'tool_result',
      'content': '3 篇',
      'data': {
        'tool_call_id': 't',
        'tool_name': 'search_knowledge',
        'success': true,
      },
    });
    expect(controller.activities['t']!.status, 'completed');
    controller
        .receive({'response_type': 'answer', 'id': 'b', 'content': '旧答案'});
    controller.receive({
      'response_type': 'answer',
      'id': 'b',
      'content': '新答案',
      'data': {'replace': true},
    });
    expect(controller.streamingText, '新答案');
    controller.receive({
      'response_type': 'references',
      'data': {
        'references': [
          {'knowledge_id': 'doc'},
        ],
      },
    });
    expect(controller.references.single['knowledge_id'], 'doc');
    controller.dispose();
  });
}
