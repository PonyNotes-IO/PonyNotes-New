import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:appflowy/env/backend_env.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/application/agent_note_bridge.dart';
import 'package:appflowy/features/mcp/application/mcp_permissions.dart';
import 'package:appflowy/features/mcp/application/mcp_server_service.dart';
import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:appflowy/plugins/import_page/enhanced_pdf_import_dialog.dart';
import 'package:appflowy/plugins/import_page/enhanced_word_import_dialog.dart';
import 'package:appflowy/plugins/document/application/document_data_pb_extension.dart';
import 'package:appflowy/plugins/document/application/document_service.dart';
import 'package:appflowy/plugins/document/application/doc_sync_state_listener.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart' as syncPb;
import 'package:appflowy_backend/protobuf/flowy-notification/subject.pb.dart';
import 'package:appflowy_backend/rust_stream.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/startup/tasks/app_widget.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/settings/application_data_storage.dart';
import 'package:appflowy/plugins/handwriting_saber/application/handwriting_saber_data_service.dart';
import 'package:appflowy/plugins/handwriting_saber/third_party/saber_core/data/editor/editor_core_info.dart';
import 'package:file_picker/file_picker.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy_backend/appflowy_backend.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-database2/number_entities.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'mcp_sync_regression.dart';
part 'mcp_database_regression.dart';
part 'mcp_chat_settings_regression.dart';
part 'mcp_block_regression.dart';
part 'mcp_billing_backend_regression.dart';

class _Storage extends ApplicationDataStorage {
  _Storage(this.path);
  final String path;
  @override
  Future<String> getPath() async => path;
}

class _Picker extends FilePicker {
  _Picker(this.file);
  final File file;
  @override
  Future<String?> getDirectoryPath(
          {String? dialogTitle,
          bool lockParentWindow = false,
          String? initialDirectory}) async =>
      file.parent.path;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      FilePickerResult([
        PlatformFile(
          name: file.uri.pathSegments.last,
          size: await file.length(),
          path: file.path,
        ),
      ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sdk = FlowySDK();
  late Directory data;
  late String workspace;
  final tools = McpTools(
    endpoint: 'test',
    version: 'test',
    confirmOperation: (_, __) async => true,
  );
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    Log.shared.disableLog = true;
    data = Directory.systemTemp.createTempSync('ponynotes-mcp-expanded-');
    getIt.registerSingleton<ApplicationDataStorage>(_Storage(data.path));
    await sdk.init(
      jsonEncode(
        AppFlowyConfiguration(
          root: data.path,
          app_version: '1',
          custom_app_path: data.path,
          origin_app_path: data.path,
          device_id: 'mcp-expanded-test',
          platform: Platform.operatingSystem,
          authenticator_type: AuthTypePB.Local.value,
          appflowy_cloud_config: AppFlowyCloudConfiguration.defaultConfig(),
          envs: {},
        ).toJson(),
      ),
    );
    await UserEventSignUp(
      SignUpPayloadPB(
        name: 'MCP test',
        email: 'expanded@localhost',
        password: 'test-password',
        authType: AuthTypePB.Local,
        deviceId: 'mcp-expanded-test',
      ),
    ).send().getOrThrow();
    UserBackendService.clearCurrentUserProfileCache();
    workspace =
        (await FolderEventReadCurrentWorkspace().send().getOrThrow()).id;
  });
  tearDownAll(() async {
    await McpTools.revokeSessionState();
    UserBackendService.clearCurrentUserProfileCache();
    await sdk.dispose();
    await getIt.unregister<ApplicationDataStorage>();
    // A final Tantivy merge can rename segments during recursive deletion.
    for (var attempt = 0; ; attempt++) {
      try {
        await data.delete(recursive: true);
        break;
      } on FileSystemException catch (error) {
        if (!Platform.isWindows) rethrow;
        final code = error.osError?.errorCode;
        if (code == 2 && !await data.exists()) break;
        if (attempt < 3 && (code == 2 || code == 145)) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          continue;
        }
        if (code != 32) rethrow;
        // The native SDK can retain process-lifetime handles on Windows.
        debugPrint('Windows retained the synthetic MCP test directory: ${data.path}');
        break;
      }
    }
  });

  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> args,
  ) async {
    final result =
        await tools.executeTool(name, {'workspace_id': workspace, ...args});
    final payload = Map<String, dynamic>.from(
      jsonDecode((result.content.single as TextContent).text) as Map,
    );
    expect(result.isError, isFalse, reason: '$name: $payload');
    return payload;
  }

  Future<String> document(String title) async =>
      (await ViewBackendService.createView(
        parentViewId: workspace,
        name: title,
        layoutType: ViewLayoutPB.Document,
        openAfterCreate: false,
      ).getOrThrow())
          .id;

  _syncRegression(tools, () => workspace, call, document);
  _databaseRegressionTests(tools, () => workspace, call, document);
  registerChatSettingsRegression(tools, () => workspace, document);
  _blockRegression(tools, () => workspace, call, document);
  _billingBackendRegression(() => workspace);

  test('move_page supports empty, nonempty and omitted anchors without losing siblings', () async {
    final parent = await document('排序目标');
    final first = await document('第一篇');
    final second = await document('第二篇');
    Future<void> move(String id, String? after, List<String> expected) async {
      await call('move_page', {
        'page_id': id, 'new_parent_id': parent,
        if (after != null) 'after_page_id': after,
      });
      final children = await ViewBackendService.getChildViews(viewId: parent).getOrThrow();
      expect(children.map((view) => view.id), expected);
    }
    await move(first, null, [first]);
    await move(second, '', [second, first]);
    await move(second, first, [first, second]);
    await move(second, '', [second, first]);
    await move(second, '', [second, first]);
    await move(first, null, [first, second]);
  });

  test('date and reminder use a new paragraph, preserving callout text and icon', () async {
    final page = await document('独立日期段落');
    final callout = await call('insert_block', {
      'page_id': page, 'block_type': 'callout', 'text': '提示框内容', 'icon': '📌',
    });
    final id = callout['block_id'];
    Future<Map<String, dynamic>> readBlock(String block) => call('document_text', {
      'action': 'get_block', 'page_id': page, 'block_id': block,
    });
    expect((await readBlock(id))['attributes']['icon'], '📌');
    final inserted = await call('insert_block', {
      'page_id': page, 'block_type': 'date', 'after_block_id': id,
      'date': '2099-12-30', 'reminder': 'one_day_before',
    });
    final dateId = inserted['block_id'];
    expect(dateId, isNot(id));
    expect((await readBlock(id))['text'], '提示框内容');
    final reminder = await call('personal_organizer', {
      'reminders': {'action': 'get_reminder', 'reminder_id': inserted['reminder_id']},
    });
    expect(reminder['data']['meta']['block_id'], dateId);
    await call('update_block', {'page_id': page, 'block_id': id, 'icon': '⭐'});
    await call('update_block', {'page_id': page, 'block_id': id, 'text': '已修改'});
    final saved = await readBlock(id);
    expect(saved['text'], '已修改');
    expect(saved['attributes']['icon'], '⭐');
    expect(jsonEncode((await readBlock(dateId))['delta']), contains(inserted['reminder_id']));
    final last = await call('insert_block', {'page_id': page, 'block_type': 'date'});
    final blocks = (await call('list_blocks', {'page_id': page}))['blocks'] as List;
    expect(blocks.map((b) => b['block_id']), containsAllInOrder([id, dateId, last['block_id']]));
    expect(last['block_id'], isNot(dateId));
  });

  test('keyword search verifies fuzzy candidates and returns title and body snippets', () async {
    final page = await document('欢迎来到小马笔记 MCP 测试');
    await document('无关页面');
    await call('append_content', {'page_id': page, 'markdown': '水果有苹果还有 pearsample'});
    for (final query in ['欢迎', '测试', 'mcp', '苹果', 'pearsample', 'unmatchedxqz']) {
      final result = await call('search_notes', {'query': query});
      final rows = result['results'] as List;
      expect(result['complete'], isTrue, reason: '$result');
      for (final row in rows) {
        expect((row['snippet'] as String).toLowerCase(), contains(query));
      }
      if (query == 'unmatchedxqz') {
        expect(rows, isEmpty);
      } else {
        expect(rows.map((r) => r['page_id']), contains(page), reason: '$result');
      }
    }
  });

  test('closed whiteboard and conversation explain how to open them', () async {
    final page = (await call('create_view', {
      'parent_id': await document('Whiteboard parent'),
      'title': 'Board',
      'layout': 'whiteboard',
    }))['page']['page_id'];
    for (final action in ['get_whiteboard', 'edit_whiteboard', 'save_whiteboard']) {
      final result = await tools.executeTool('whiteboards', {
        'workspace_id': workspace, 'view_id': page, 'action': action,
      });
      final error = jsonDecode((result.content.single as TextContent).text)['error'];
      expect(error['code'], 'precondition_failed');
      expect(error['message'], contains('open_view'));
    }
    final result = await tools.executeTool('conversation_actions', {
      'workspace_id': workspace,
      'agent_runs': {'action': 'send_agent_message', 'conversation_id': 'closed', 'text': 'hello'},
    });
    final error = jsonDecode((result.content.single as TextContent).text)['error'];
    expect(error['code'], 'precondition_failed');
    expect(error['message'], contains('打开'));
  });

  test('external agent favorites and deletes without approval; context changes block writes', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final deletes = <String>[];
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.method == 'DELETE') {
        deletes.add(request.uri.path);
        request.response.statusCode = 204;
      } else {
        request.response.write(jsonEncode({'items': [
          {'id': 'workspace-one', 'name': 'Test', 'mode': 'quick-answer'},
        ]}));
      }
      await request.response.close();
    });
    final profile = await UserBackendService.getCurrentUserProfile().getOrThrow();
    var user = profile.id.toString();
    McpTools client({Future<bool> Function(String, Map<String, dynamic>)? confirm}) => McpTools(
      endpoint: 'test', version: '1', isAgentChannel: true,
      isToolAllowed: (_) => true, confirmOperation: confirm,
      cloudAccount: () async => AgentCloudAccount(
        baseUrl: 'http://127.0.0.1:${server.port}', accessToken: 'test', userId: user,
      ),
    );
    final favorite = {'workspace_id': workspace, 'action': 'set_workspace_agent_favorite',
      'agent_id': 'workspace-one', 'favorite': true};
    final remove = {'workspace_id': workspace, 'action': 'delete_agent_automation', 'automation_id': 'one'};
    final denied = client(confirm: (_, __) async => false);
    for (final (name, input) in [('manage_workspace_agents', favorite), ('agent_automations', remove)]) {
      final result = await denied.executeTool(name, input);
      expect((result.content.single as TextContent).text, contains('未获批准'));
    }
    expect(deletes, isEmpty);
    final external = client();
    final saved = await external.executeTool('manage_workspace_agents', favorite);
    expect(jsonDecode((saved.content.single as TextContent).text)['favorite'], isTrue);
    final deleted = await external.executeTool('agent_automations', remove);
    expect(deleted.isError, isFalse);
    expect(deletes, ['/api/ai/agent/automations/$workspace/one']);
    final switched = client(confirm: (_, __) async { user = 'another'; return true; });
    final blocked = await switched.executeTool('manage_workspace_agents', {...favorite, 'favorite': false});
    expect((blocked.content.single as TextContent).text, contains('context_changed'));
    user = profile.id.toString();
    final prevented = await switched.executeTool('agent_automations', remove);
    expect((prevented.content.single as TextContent).text, contains('context_changed'));
    expect(deletes, hasLength(1));
  });

  final relay = McpTools(
    endpoint: 'internal-agent', version: '1', forAskAi: true,
    isAgentChannel: true, isToolAllowed: (_) => true,
  );
  Future<Map<String, dynamic>> relayCall(String tool, Map<String, dynamic> args) async {
    final result = await relay.executeTool(tool, {'workspace_id': workspace, ...args});
    final text = (result.content.single as TextContent).text;
    expect(result.isError, isFalse, reason: text);
    expect(text.length, lessThanOrEqualTo(16000));
    return jsonDecode(text) as Map<String, dynamic>;
  }

  test('Ask AI batches preserve IDs, nested children, headings and styled ranges', () async {
    final page = await document('批量编辑');
    Future<String> insert(String type, String text, [String? parent]) async =>
        (await call('insert_block', {
          'page_id': page, 'block_type': type, 'text': text,
          if (parent != null) 'parent_block_id': parent,
        }))['block_id'] as String;
    final parent = await insert('paragraph', '会议');
    final child = await insert('paragraph', '记录', parent);
    const original = '今天完成了小马笔记';
    final title = await insert('heading3', original);
    final args = {'page_id': page, 'block_id': title, 'expected_text': original};
    await call('document_text', {
      ...args, 'action': 'format_text', 'range': {'start': 0, 'length': 2},
      'attributes': {'bold': true, 'href': 'https://example.org'},
    });
    final batch = {
      'workspace_id': workspace, 'page_id': page, 'action': 'batch_edit',
      'edits': [
        {'block_id': title, 'expected_text': original, 'action': 'format_text','range': {'start': 5, 'length': 4},'attributes': {'italic': true}},
        {'block_id': parent, 'expected_text': '会议', 'action': 'convert_block', 'target_type': 'heading1'},
        {'block_id': child, 'expected_text': '记录', 'action': 'edit_text', 'range': {'start': 0, 'length': 0},'replacement_delta': [{'insert': '会议'}]},
        {'block_id': title, 'expected_text': original, 'action': 'convert_block', 'target_type': 'heading2'},
        {'block_id': title, 'expected_text': original, 'action': 'edit_text', 'range': {'start': 0, 'length': 2},'replacement_delta': [{'insert': '上周五'}]},
      ],
    };
    final preview = await relay.previewDocumentBatch(batch);
    expect(preview.summary, contains('标题 3 → 标题 2'));
    expect(preview.summary, contains('修改后：上周五完成了小马笔记'));
    expect(preview.summary, contains('italic'));
    var approvals = 0;
    final bridge = AgentNoteBridge(
      tools: relay,
      workspaceId: workspace,
      isCurrent: () async => true,
      approve: (_, __, proposed) async {
        approvals++;
        expect(proposed!.summary, preview.summary);
        return true;
      },
    );
    final read = await bridge.execute('document_text', {
      'workspace_id': workspace, 'page_id': page, 'block_id': title, 'action': 'get_block',
    });
    expect(read.isError, isFalse);
    expect(approvals, 0);
    final written = await bridge.execute('document_blocks', batch);
    expect(approvals, 1);
    final body = (written.content.single as TextContent).text;
    expect(written.isError, isFalse, reason: body);
    final result = jsonDecode(body) as Map;
    expect(result['verified'], isTrue);
    expect(result['block_ids'], unorderedEquals([parent, child, title]));
    final doc = await DocumentService().getDocument(documentId: page).getOrThrow();
    expect(doc.buildNode(parent)!.type, HeadingBlockKeys.type);
    expect(doc.buildNode(parent)!.children.single.id, child);
    expect(doc.buildNode(child)!.delta!.toPlainText(), '会议记录');
    final heading = doc.buildNode(title)!;
    expect(heading.attributes[HeadingBlockKeys.level], 2);
    expect(heading.delta!.toPlainText(), '上周五完成了小马笔记');
    expect(heading.delta!.first.attributes, {'bold': true, 'href': 'https://example.org'});
    expect(heading.delta!.last.attributes, {'italic': true});
    final overwrite = await relay.executeTool('update_block', {
      'workspace_id': workspace, 'page_id': page, 'block_id': title, 'text': '覆盖',
    });
    expect(overwrite.isError, isTrue);
    expect((overwrite.content.single as TextContent).text, contains('rich_text'));
  });

  test('Ask AI checks the entire batch before writing and detects format drift', () async {
    final page = await document('preflight');
    const value = 'a\u{20000}b';
    final ids = <String>[];
    for (var i = 0; i < 2; i++) {
      ids.add((await call('insert_block', {'page_id': page, 'block_type': 'paragraph', 'text': value}))['block_id'] as String);
    }
    final first = {'block_id': ids.first, 'expected_text': value, 'action': 'edit_text',
      'range': {'start': 0, 'length': 1}, 'replacement_delta': [{'insert': 'new'}],};
    final batch = {'workspace_id': workspace, 'page_id': page, 'action': 'batch_edit','edits': [first]};
    final preview = await relay.previewDocumentBatch(batch);
    await call('document_text', {'action':'format_text','page_id':page,'block_id':ids.first,'expected_text':value,
        'range':{'start':0,'length':1},'attributes':{'underline':true},});
    final drift = await relay.executeTool('document_blocks', batch, approvedBatch: preview);
    expect(drift.isError, isTrue);
    expect((drift.content.single as TextContent).text, contains('content_changed'));
    for (final invalid in [
      {...first, 'block_id':ids.last, 'expected_text':'old'},
      {...first, 'block_id':ids.last, 'range': {'start':2, 'length':1}},
      {...first, 'block_id':ids.last, 'replacement_delta':[{'delete':1}]},
      {...first, 'range': {'start':0, 'length':3}},
      {...first, 'block_id':'missing'},
    ]) {
      final result = await relay.executeTool('document_blocks', {...batch, 'edits':[first,invalid]});
      expect(result.isError, isTrue);
    }
    final saved = await DocumentService().getDocument(documentId:page).getOrThrow();
    for (final id in ids) {
      expect(saved.buildNode(id)!.delta!.toPlainText(), value);
    }
  });

  test('Ask AI pages long notes and UTF-16 block text without losing the middle', () async {
    final page = await document('分页');
    final parts = List.generate(112, (i) => '段落$i ${'测' * 180}');
    await call('append_content', {'page_id': page, 'markdown': parts.join('\n\n')});
    final long = '${'字' * 1999}\u{20000}${'中文' * 4300}';
    final id = (await call('insert_block', {'page_id': page,'block_type':'paragraph','text':long}))['block_id'];
    final summary = await relayCall('get_page', {'page_id':page});
    expect(summary['text_truncated'], isTrue);
    expect(summary['blocks_truncated'], isTrue);
    final seen = <String>{};
    int? offset = 0;
    do {
      final result = await relayCall('list_blocks', {'page_id':page, 'limit':500, 'offset':offset});
      for (final block in result['blocks'] as List) {
        expect(seen.add(block['block_id'] as String), isTrue);
        if (block['block_id'] == id) {
          expect(block['text_truncated'], isTrue);
          expect(block['text'], '字' * 1999);
        }
      }
      if (result['has_more'] == true) expect(result['next_offset'], seen.length);
      offset = result['next_offset'] as int?;
    } while (offset != null);
    expect(seen.length, summary['block_count']);
    expect(seen, contains(id));
    final text = StringBuffer();
    do {
      final result = await relayCall('document_text', {
        'action':'get_block','page_id':page,'block_id':id,'offset':text.length,'limit':2000,
      });
      text.write(result['text']);
      expect(Delta.fromJson(result['delta'] as List).toPlainText(), result['text']);
      offset = result['next_offset'] as int?;
      if (offset != null) expect(offset, text.length);
    } while (offset != null);
    expect(text.toString(), long);
  });

  test('partial rich-text replacement persists and rejects stale source',
      () async {
    final page = await document('Rich text');
    final appended = await call(
      'insert_block',
      {'page_id': page, 'block_type': 'paragraph', 'text': 'hello world'},
    );
    final block = appended['block_id'];
    await call('document_text', {
      'action': 'format_text',
      'page_id': page,
      'block_id': block,
      'expected_text': 'hello world',
      'range': {'start': 0, 'length': 5},
      'attributes': {'bold': true},
    });
    await call('document_text', {
      'action': 'edit_text',
      'page_id': page,
      'block_id': block,
      'expected_text': 'hello world',
      'range': {'start': 6, 'length': 5},
      'replacement_delta': [
        {'insert': 'notes'},
      ],
    });
    final read = await call(
      'document_text',
      {'action': 'get_block', 'page_id': page, 'block_id': block},
    );
    expect(read['text'], 'hello notes');
    expect((read['delta'] as List).first, {
      'insert': 'hello',
      'attributes': {'bold': true},
    });
    final rejected = await tools.executeTool('document_text', {
      'workspace_id': workspace,
      'action': 'edit_text',
      'page_id': page,
      'block_id': block,
      'expected_text': 'old',
      'range': {'start': 0, 'length': 1},
      'replacement_delta': [
        {'insert': 'x'},
      ],
    });
    expect(rejected.isError, isTrue);
    expect(
      (await call('document_text', {
        'action': 'get_block',
        'page_id': page,
        'block_id': block,
      }))['text'],
      'hello notes',
    );
  });

  test(
      'converting and duplicating a nested text block preserves its children and formatting',
      () async {
    final page = await document('Nested blocks');
    final parent = await call(
      'insert_block',
      {'page_id': page, 'block_type': 'paragraph', 'text': 'parent'},
    );
    await call('insert_block', {
      'page_id': page,
      'parent_block_id': parent['block_id'],
      'block_type': 'paragraph',
      'text': 'child',
    });
    await call('document_blocks', {
      'action': 'convert_block',
      'page_id': page,
      'block_id': parent['block_id'],
      'target_type': 'heading1',
    });
    final content =
        await DocumentService().getDocument(documentId: page).getOrThrow();
    final nodes = content.toDocument()!.root.children;
    final converted = nodes.firstWhere((n) => n.type == HeadingBlockKeys.type);
    expect(converted.delta!.toPlainText(), 'parent');
    expect(converted.children.single.delta!.toPlainText(), 'child');
    await call('document_blocks', {
      'action': 'duplicate_block',
      'page_id': page,
      'block_id': converted.id,
    });
    final copy =
        (await DocumentService().getDocument(documentId: page).getOrThrow())
            .toDocument()!;
    final headings = copy.root.children
        .where((n) => n.type == HeadingBlockKeys.type)
        .toList();
    expect(headings.length, 2);
    expect(
      headings[0].children.single.id,
      isNot(headings[1].children.single.id),
    );
  });

  test(
      'database paging can reach the 101st row and returns independent field IDs',
      () async {
    final parent = await document('Database parent');
    final created = await call(
      'insert_block',
      {'page_id': parent, 'block_type': 'grid', 'text': 'Rows'},
    );
    final view = created['database_view_id'] as String;
    final initial = await call('query_database', {'view_id': view});
    final field = (initial['fields'] as List).first as Map;
    for (var i = 0; i < 102; i++) {
      await call('create_database_row', {
        'view_id': view,
        'cells': [
          {'field': field['id'], 'value': 'row-$i'},
        ],
      });
    }
    final first = await call('query_database', {'view_id': view, 'limit': 100});
    final next = await call(
      'query_database',
      {'view_id': view, 'limit': 100, 'offset': first['next_offset']},
    );
    expect(next['returned'], greaterThan(0));
    expect(
      ((next['rows'] as List).first as Map)['cells_by_id'],
      contains(field['id']),
    );
    final firstIds = (first['rows'] as List).map((r) => r['row_id']).toSet();
    expect(
      (next['rows'] as List).any((r) => firstIds.contains(r['row_id'])),
      isFalse,
    );
  });

  test(
      'advanced field conversion, multi-select replacement and clearing use real backend data',
      () async {
    final parent = await document('Options');
    final view = (await call(
      'insert_block',
      {'page_id': parent, 'block_type': 'grid'},
    ))['database_view_id'];
    final field = (await call(
      'create_database_field',
      {'view_id': view, 'name': 'Tags', 'type': 'multi_select'},
    ))['field_id'];
    final currency = await call('create_database_field', {
      'view_id': view,
      'name': 'Price',
      'type': 'number',
      'type_options': {'format': 'Yuan'},
    });
    final row =
        (await call('create_database_row', {'view_id': view}))['row_id'];
    await call('update_database_cell', {
      'view_id': view,
      'row_id': row,
      'field': currency['field_id'],
      'value': '10',
    });
    await call('update_database_cell', {
      'view_id': view,
      'row_id': row,
      'field': field,
      'value': 'alpha,beta',
    });
    await call(
      'update_database_cell',
      {'view_id': view, 'row_id': row, 'field': field, 'operation': 'clear'},
    );
    final read = await call('query_database', {
      'view_id': view,
      'row_ids': [row],
    });
    final fields = read['fields'] as List;
    final price = fields.firstWhere((f) => f['id'] == currency['field_id']);
    expect(
      NumberTypeOptionPB.fromBuffer(
              base64Decode(price['type_options_base64'] as String))
          .format,
      NumberFormatPB.Yuan,
    );
    expect(
      (((read['rows'] as List).single as Map)['cells_by_id'] as Map)[field]
          ['text'],
      '',
    );
    await call(
      'update_database_field',
      {'view_id': view, 'field': field, 'type': 'text'},
    );
    final fresh = await call('query_database', {'view_id': view});
    expect(
      (fresh['fields'] as List).firstWhere((f) => f['id'] == field)['type'],
      'RichText',
    );
  });

  test('database view creation persists and locked views reject row writes',
      () async {
    final parent = await document('Database views');
    final created = await call('database_views', {
      'action': 'create_database_view',
      'parent_id': parent,
      'name': 'Actual grid',
      'layout': 'grid',
    });
    final view = (created['view'] as Map)['page_id'] as String;
    final rows = await call('query_database', {'view_id': view});
    expect(rows['fields'], isNotEmpty);
    final catalog =
        await call('database_views', {'action': 'list_database_views'});
    final database = (catalog['databases'] as List)
        .firstWhere((entry) => entry['view']['page_id'] == view)['database_id'];
    final linked = (await call('database_views', {
      'action': 'create_database_view',
      'parent_id': parent,
      'database_id': database,
      'name': 'Linked grid',
      'layout': 'grid',
    }))['view']['page_id'];
    final shared =
        (await call('create_database_row', {'view_id': view}))['row_id'];
    expect(
        (await call('query_database', {
          'view_id': linked,
          'row_ids': [shared]
        }))['returned'],
        1);
    expect(
      (catalog['databases'] as List)
          .any((entry) => entry['view']['page_id'] == view),
      isTrue,
    );
    await call(
      'page_properties',
      {'action': 'set_page_locked', 'page_id': view, 'locked': true},
    );
    final rejected = await tools.executeTool(
      'create_database_row',
      {'workspace_id': workspace, 'view_id': view},
    );
    expect(rejected.isError, isTrue);
    expect(
      (rejected.content.single as TextContent).text,
      contains('page_locked'),
    );
    await call(
      'page_properties',
      {'action': 'set_page_locked', 'page_id': view, 'locked': false},
    );
    await call('create_database_row', {'view_id': view});
  });

  test('native requests cannot substitute another database view', () async {
    final parent = await document('Scope');
    final view = (await call(
      'insert_block',
      {'page_id': parent, 'block_type': 'grid'},
    ))['database_view_id'];
    final rejected = await tools.executeTool('database_views', {
      'workspace_id': workspace,
      'view_id': view,
      'action': 'manage_database_filters',
      'operation': 'list',
      'request': {'value': 'unrelated-view'},
    });
    expect(rejected.isError, isTrue);
    expect(
      (rejected.content.single as TextContent).text,
      contains('invalid_params'),
    );
    await call('database_views', {
      'view_id': view,
      'action': 'manage_database_filters',
      'operation': 'list',
      'request': {},
    });
  });

  test('native chat settings require a chat in the current workspace',
      () async {
    final page = await document('Not a chat');
    final result = await tools.executeTool('ai_chat_action', {
      'workspace_id': workspace,
      'action': 'get_settings',
      'request': {'value': page},
    });
    final payload =
        jsonDecode((result.content.single as TextContent).text) as Map;
    expect(result.isError, isTrue);
    expect(payload['error']['code'], 'invalid_params', reason: '$payload');
  });

  test('external MCP creates a todo without UI and respects live revocation', () async {
    final permissions = McpPermissions.instance;
    final previous = permissions.isAllowed('edit_calendar');
    await permissions.setAllowed('edit_calendar', true);
    final server = McpServerService.instance.buildServer();
    final client = McpClient(const Implementation(name: 'calendar-test', version: '1'));
    final requests = StreamController<List<int>>();
    final responses = StreamController<List<int>>();
    addTearDown(() async {
      await client.close();
      await server.close();
      await requests.close();
      await responses.close();
      await permissions.setAllowed('edit_calendar', previous);
    });
    await server.connect(IOStreamTransport(stream: requests.stream, sink: responses.sink));
    await client.connect(IOStreamTransport(stream: responses.stream, sink: requests.sink));
    final args = {
      'workspace_id': workspace,
      'action': 'create_todo',
      'title': 'MCP测试待办',
      'start': '2026-12-25',
    };
    final internal = McpTools(
      endpoint: 'internal-agent',
      version: '1',
      isAgentChannel: true,
      forAskAi: true,
      isToolAllowed: (_) => true,
    );
    // No navigator: the built-in channel cannot obtain user confirmation.
    expect((await internal.executeTool('edit_calendar', args)).isError, isTrue);
    final request = CallToolRequest(name: 'edit_calendar', arguments: args);
    final created = await client.callTool(request);
    expect(created.isError, isFalse, reason: (created.content.single as TextContent).text);
    await permissions.setAllowed('edit_calendar', false);
    final denied = await client.callTool(request);
    expect(denied.isError, isTrue);
    expect((denied.content.single as TextContent).text, contains('permission_denied'));
    final saved = await call('read_calendar', {'action': 'list_todos', 'from': args['start'], 'to': args['start']});
    expect((saved['items'] as List).where((row) => row['title'] == args['title']), hasLength(1));
  });

  test('standalone calendar persists a recurring appointment and reschedules it', () async {
    final created = await call('edit_calendar', {
      'action': 'create_schedule', 'title': 'Project review',
      'start': '2030-06-03', 'repeat': 'weekly', 'until': '2030-06-17',
    });
    final id = created['schedule_id'];
    final listed = await call('read_calendar', {
      'action': 'list_schedules', 'from': '2030-06-10', 'to': '2030-06-24',
    });
    final row = (listed['items'] as List).singleWhere((e) => e['schedule_id'] == id);
    expect(row['matching_dates'], ['2030-06-10', '2030-06-17']);
    final update = await call('personal_organizer', {
      'edit_calendar': {'action': 'update_schedule', 'schedule_id': id,
        'start': '2030-06-04', 'repeat': 'none'},
    });
    expect(update['updated'], isTrue);
    final saved = await call('read_calendar', {'action': 'get_schedule', 'schedule_id': id});
    expect(saved['title'], 'Project review');
    expect(saved['start'], '2030-06-04');
    expect(saved['repeat'], 'none');
  });

  test('knowledge MCP enforces read scope, approval and upload handles', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final account = AgentCloudAccount(
      baseUrl: 'http://127.0.0.1:${server.port}',
      accessToken: 'test-token',
      userId: '1',
    );
    var approved = false;
    final client = McpTools(
      endpoint: 'test',
      version: 'test',
      isAgentChannel: true,
      isToolAllowed: (_) => true,
      cloudAccount: () async => account,
      confirmOperation: (_, __) async => approved,
    );
    final sent = <String>[];
    final bodies = <String>[];
    server.listen((request) async {
      expect(request.headers.value('Authorization'), 'Bearer test-token');
      sent.add(request.uri.path);
      bodies.add(await latin1.decoder.bind(request).join());
      final action = request.uri.pathSegments.last;
      final data = switch (action) {
        'bases' => {
            'bases': [
              {
                'id': 'docs',
                'workspace_id': workspace,
                'name': 'Documents',
                'type': 'document',
                'visibility': 'private',
                'ready': true,
                'can_write': true,
              },
              {
                'id': 'base',
                'workspace_id': workspace,
                'name': 'Test',
                'type': 'faq',
                'visibility': 'private',
                'ready': true,
                'can_write': true,
              }
            ],
          },
        'search' => {'sources': ['first', 'second']},
        'upload_file' => {'document_id': 'uploaded'},
        _ => <String, dynamic>{},
      };
      if (action == 'wiki_revert') request.response.statusCode = 409;
      request.response.write(jsonEncode({'success': true, 'data': data}));
      await request.response.close();
    });
    Future<String> invoke(
      String tool,
      String action,
      Map<String, dynamic> args, {
      bool fail = false,
    }) async {
      final response = await client.executeTool(tool, {
        'workspace_id': workspace,
        if (action != 'bases') 'base_id': 'base',
        if (action.isNotEmpty) 'action': action,
        ...args,
      });
      final text = (response.content.single as TextContent).text;
      expect(response.isError, fail, reason: text);
      return text;
    }

    const read = 'knowledge_read';
    const manage = 'knowledge_manage';
    await invoke(read, 'delete', {}, fail: true,);
    await invoke(read, 'bases', {'workspace_id': 'other'}, fail: true,);
    await invoke(manage, 'import_notes', {'note_ids': ['n', 'n']}, fail: true,);
    await invoke(manage, 'save_base_settings', {
      'changes': {'chunking_config.chunk_size': 400},
      'original': {},
    }, fail: true,);
    await invoke('knowledge_upload', 'upload_file', {
      'source_handle': 'C:/not-an-authorized-file',
    }, fail: true,);
    await invoke(manage, 'manage_documents', {
      'operation': 'delete',
      'document_ids': ['a'],
    }, fail: true,);
    expect(sent, isEmpty);

    expect(await invoke(read, 'bases', {},), contains('Test'));
    expect(jsonDecode(bodies.single), {'workspace_id': workspace});
    final wrongType = await client.executeTool('knowledge_queries', {
      'workspace_id': workspace,
      'knowledge_faq_read': {'action': 'list', 'base_id': 'docs'},
    });
    final failure = jsonDecode((wrongType.content.single as TextContent).text);
    expect(failure['error']['code'], 'invalid_params');
    expect(failure['error']['message'], contains('不是 FAQ'));
    expect(sent, isNot(contains('/api/knowledge/faq_read')));
    final grouped = await client.executeTool('knowledge_queries', {
      'workspace_id': workspace,
      'knowledge_faq_read': {'action': 'list', 'base_id': 'base', 'keyword': 'faq'},
    });
    expect(grouped.isError, isFalse);
    expect(sent.last, '/api/knowledge/faq_read');
    expect(jsonDecode(bodies.last), {
      'workspace_id': workspace, 'base_id': 'base', 'keyword': 'faq', 'operation': 'list',
    });
    final beforeDenied = sent.length;
    await invoke('knowledge_faq_manage', 'disable', {'ids': [1]}, fail: true);
    expect(sent.length, beforeDenied);
    final search = await invoke('search_knowledge', '', {'query': 'a', 'limit': 1});
    expect(search, contains('first'));
    expect(search, isNot(contains('second')));
    await invoke(read, 'graph_search', {'query': 'test'});
    expect(sent.last, '/api/knowledge/graph_search');
    await invoke(read, 'wiki_graph', {'center': 'manual/a'});
    expect(jsonDecode(bodies.last)['center'], 'manual/a');
    approved = true;
    await invoke('knowledge_faq_manage', 'enable', {'ids': [1]});
    expect(sent.last, '/api/knowledge/faq_write');
    expect(jsonDecode(bodies.last)['operation'], 'enable');
    await invoke(manage, 'save_base_settings', {
      'changes': {'chunking_config.chunk_size': 400},
      'original': {'chunking_config.chunk_size': 200},
    });
    expect(jsonDecode(bodies.last)['changes']['chunking_config.chunk_size'], 400);
    await invoke(manage, 'import_notes', {'note_ids': ['n1', 'n2']});
    expect(sent.last, '/api/knowledge/import_notes');
    expect(jsonDecode(bodies.last)['note_ids'], ['n1', 'n2']);
    await invoke(manage, 'save_manual', {
      'status': 'draft',
      'title': 'draft',
      'content': 'body',
      'document_id': 'doc',
      'revision': 'previous',
    });
    expect(jsonDecode(bodies.last)['revision'], 'previous');
    await invoke(manage, 'rename_document', {
      'document_id': 'doc',
      'title': 'next',
      'expected_title': 'draft',
    });
    expect(jsonDecode(bodies.last)['expected_title'], 'draft');
    final revert = {'slug': 'manual/a', 'version': 1, 'page_id': 'id'};
    await invoke('knowledge_wiki', 'wiki_revert', revert, fail: true);
    expect(sent.last, '/api/knowledge/rename_document');
    expect(await invoke('knowledge_wiki', 'wiki_revert', {
      ...revert,
      'expected_version': 3,
    }, fail: true,), contains('409'));
    expect(jsonDecode(bodies.last)['expected_version'], 3);

    final directory = await data.createTemp('kb-upload-');
    final file = await File('${directory.path}/sample.md').writeAsString('kb-test');
    FilePicker.platform = _Picker(file);
    final picked = await call('system_action', {'operation': 'pick_file'});
    expect(await invoke('knowledge_upload', 'upload_file', {
      'source_handle': picked['source_handle'],
    },), contains('uploaded'));
    expect(sent.last, '/api/knowledge/$workspace/base/upload_file');
    expect(bodies.last, contains('kb-test'));
    expect(bodies.last, isNot(contains(directory.path)));
    final folder = await call('system_action', {'operation': 'pick_directory'});
    await invoke('knowledge_upload', 'upload_folder', {
      'destination_handle': folder['destination_handle'],
      'request_id': '3093ad4d-d130-4ff3-8389-69ac4348a073',
    });
    expect(sent.last, '/api/knowledge/$workspace/base/upload_folder');
    expect(bodies.last, contains('sample.md'));
    expect(bodies.last, contains('folder.zip'));
  });

  test('automation MCP validates the schedule and writes only after approval', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final account = AgentCloudAccount(
      baseUrl: 'http://127.0.0.1:${server.port}',
      accessToken: 'token',
      userId: '1',
    );
    SharedPreferences.setMockInitialValues({account.selectionKey: 'test-model'});
    final requests = <String>[];
    final base = '/api/ai/agent/automations/$workspace';
    Map? saved;
    server.listen((request) async {
      requests.add(request.uri.path);
      request.response.headers.contentType = ContentType.json;
      switch (request.uri.path) {
        case '/api/ai/agent/models':
          request.response.write(jsonEncode({'data': [{'id': 'test-model'}]}));
        case final route when route == '$base/validate-trigger':
          await request.drain<void>();
          request.response.write(jsonEncode({'next_runs': ['2030-12-02T01:00:00Z']}));
        case final route when route == base:
          saved = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          request.response.write(jsonEncode({'automation': {
            'id': 'created',
            'next_run_at': '2030-12-02T01:00:00Z',
            ...saved!,
          }}));
        default:
          request.response.statusCode = 404;
      }
      await request.response.close();
    });
    var approve = false;
    final cloudTools = McpTools(
      endpoint: account.baseUrl,
      version: 'test',
      cloudAccount: () async => account,
      confirmOperation: (tool, args) async {
        expect(tool, McpTools.createAutomationTool);
        expect(args['next_run_at'], '2030-12-02T01:00:00Z');
        return approve;
      },
    );
    final args = {
      'workspace_id': workspace,
      'name': '每周摘要',
      'instruction': '汇总项目笔记',
      'trigger': {'type': 'cron', 'expr': '0 17 * * 5', 'timezone': 'Asia/Shanghai'},
    };
    final tool = McpTools.createAutomationTool;
    expect((await cloudTools.executeTool(tool, {...args, 'workspace_id': 'other'})).isError, true);
    expect(requests, isEmpty);
    expect((await cloudTools.executeTool(tool, args)).isError, true);
    expect(requests, ['$base/validate-trigger']);
    approve = true;
    final result = await cloudTools.executeTool(tool, args);
    expect(result.isError, false, reason: (result.content.single as TextContent).text);
    expect(saved?['model'], containsPair('model_name', 'test-model'));
    expect(saved?['instruction'], '汇总项目笔记');
    expect(requests, [
      '$base/validate-trigger',
      '$base/validate-trigger',
      '/api/ai/agent/models',
      base,
    ]);

    final agentTools = McpTools(
      endpoint: account.baseUrl,
      version: 'test',
      cloudAccount: () async => account,
      forAskAi: true,
      isAgentChannel: true,
      isToolAllowed: (_) => true,
    );
    for (final decision in ['deny', 'revoked', 'allow']) {
      requests.clear();
      saved = null;
      var pending = true;
      final previews = <Object?>[];
      final bridge = AgentNoteBridge(
        tools: agentTools,
        workspaceId: workspace,
        isCurrent: () async => pending,
        approve: (_, validated, __) async {
          previews.add(validated['next_run_at']);
          pending = decision != 'revoked';
          return decision != 'deny';
        },
      );
      final response = await bridge.execute(tool, args);
      expect(previews, ['2030-12-02T01:00:00Z']);
      expect(response.isError, decision != 'allow', reason: '$response');
      expect(
        requests.where((path) => path == base),
        decision == 'allow' ? [base] : isEmpty,
      );
      if (decision == 'allow') {
        expect(saved?['instruction'], args['instruction']);
        expect(saved?['enabled'], isTrue);
      }
    }
  });

  test('ZIP import rejects a target parent before contacting the cloud',
      () async {
    final page = await document('Not an import destination');
    final result = await tools.executeTool('document_transfer', {
      'workspace_id': workspace,
      'action': 'import_workspace_data',
      'operation': 'start',
      'parent_id': page,
    });
    final payload =
        jsonDecode((result.content.single as TextContent).text) as Map;
    expect(result.isError, isTrue);
    expect(payload['error']['code'], 'invalid_params', reason: '$payload');
  });

  test('ZIP import streams the selected file and queries its server task',
      () async {
    final overrides = HttpOverrides.current;

    HttpOverrides.global = null;
    addTearDown(() {
      HttpOverrides.global = overrides;
    });
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final endpoint = 'http://127.0.0.1:${server.port}';
    final content = [0x50, 0x4b, 3, 4, 21, 0];
    final archive = await File('${data.path}/Sample.zip').writeAsBytes(content);
    FilePicker.platform = _Picker(archive);
    final requests = <String>[];
    Map? create;
    String? host, cloudAuthorization, uploadAuthorization;
    List<int>? uploaded;
    server.listen((request) async {
      final route = '${request.method} ${request.uri.path}';
      requests.add(route);
      request.response.headers.contentType = ContentType.json;
      switch (route) {
        case 'POST /api/import/create':
          create = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          host = request.headers.value('X-Host');
          cloudAuthorization = request.headers.value('Authorization');
          request.response.write(jsonEncode({
            'code': 0,
            'data': {'task_id': 'task-1', 'presigned_url': '$endpoint/upload'},
          }));
        case 'PUT /upload':
          uploadAuthorization = request.headers.value('Authorization');
          uploaded = await request.expand((bytes) => bytes).toList();
        case 'GET /api/import':
          request.response.write(jsonEncode({
            'code': 0,
            'data': {
              'tasks': [
                {'task_id': 'some-other-task', 'status': 2},
                {'task_id': 'task-1', 'status': 1},
              ],
            },
          }));
        default:
          request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
    final cloudTools = McpTools(
      endpoint: endpoint,
      version: 'test',
      cloudAccount: () async => AgentCloudAccount(
        baseUrl: endpoint,
        accessToken: 'test-token',
        userId: 'test-user',
      ),
    );
    final picked = await call('system_action', {'operation': 'pick_file'});
    Future<Map> transfer(Map<String, dynamic> args) async {
      final result = await cloudTools.executeTool('document_transfer', {
        'workspace_id': workspace,
        'action': 'import_workspace_data',
        ...args,
      });
      final payload =
          jsonDecode((result.content.single as TextContent).text) as Map;
      expect(result.isError, isFalse, reason: '$payload');
      return payload;
    }

    final task = await transfer({
      'operation': 'start',
      'format': 'zip',
      'source_handle': picked['source_handle'],
    });
    expect(task, {'task_id': 'task-1', 'status': 'submitted'});
    final status =
        await transfer({'operation': 'status', 'task_id': task['task_id']});
    expect(status['status'], 'completed');
    expect(
        create, {'workspace_name': 'Sample', 'content_length': content.length});
    expect(host, endpoint);
    expect(cloudAuthorization, 'Bearer test-token');
    expect(uploadAuthorization, isNull);
    expect(uploaded, content);
    expect(requests,
        ['POST /api/import/create', 'PUT /upload', 'GET /api/import']);
  });

  testWidgets('PDF and Word hand off the selected file to the import dialog',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: AppGlobals.rootNavKey,
      home: const Scaffold(body: SizedBox.shrink()),
    ));
    final parent = (await tester.runAsync(() => document('Import target')))!;
    for (final (format, extension, type) in [
      ('pdf', 'pdf', EnhancedPdfImportDialog),
      ('word', 'docx', EnhancedWordImportDialog),
    ]) {
      await tester.runAsync(() async {
        final file = await File('${data.path}/Selected.$extension')
            .writeAsString('sample');
        FilePicker.platform = _Picker(file);
        final picked = await call('system_action', {'operation': 'pick_file'});
        final result = await call('document_transfer', {
          'action': 'import_document',
          'format': format,
          'parent_id': parent,
          'source_handle': picked['source_handle'],
        });
        expect(result['status'], 'requires_human');
      });
      await tester.pumpAndSettle();
      expect(find.byType(type), findsOneWidget);
      expect(find.text('Selected.$extension'), findsOneWidget);
      AppGlobals.rootNavKey.currentState!.pop();
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('plain-text import preserves Markdown markers as literal text',
      () async {
    final parent = await document('Plain text target');
    final file =
        await File('${data.path}/input.txt').writeAsString('# not a heading');
    FilePicker.platform = _Picker(file);
    final picked = await call('system_action', {'operation': 'pick_file'});
    final result = await call('document_transfer', {
      'action': 'import_document',
      'format': 'text',
      'parent_id': parent,
      'source_handle': picked['source_handle'],
    });
    final page = (result['page'] as Map)['page_id'];
    final blocks = await call('list_blocks', {'page_id': page});
    expect(jsonEncode(blocks), contains('# not a heading'));
  });

  test('PDF export renders a note into the granted directory', () async {
    final page = await document('导出验证');
    await call('append_content', {
      'page_id': page,
      'markdown': '正文回读\n\n- Exported through MCP',
    });
    FilePicker.platform = _Picker(File('${data.path}/parent'));
    final destination =
        await call('system_action', {'operation': 'pick_directory'});
    final args = <String, dynamic>{
      'action': 'export_document',
      'page_id': page,
      'format': 'pdf',
      'destination_handle': destination['destination_handle'],
      'name': 'mcp-pdf-export.pdf',
    };
    final invalid = await tools.executeTool('file_operations', {
      'workspace_id': workspace,
      'document_transfer': {...args, 'destination_handle': 'missing'},
    });
    final error = jsonDecode((invalid.content.single as TextContent).text)['error'];
    expect(error['code'], 'permission_denied');
    expect(error['message'], contains('授权句柄'));
    final rejected = await McpTools(
      endpoint: 'test',
      version: 'test',
      confirmOperation: (_, __) async => false,
    ).executeTool('document_transfer', {'workspace_id': workspace, ...args});
    expect(rejected.isError, isTrue);
    final file = File('${data.path}/mcp-pdf-export.pdf');
    expect(await file.exists(), isFalse);
    expect((await call('document_transfer', args))['exported'],
        'mcp-pdf-export.pdf');
    final bytes = await file.readAsBytes();
    expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
    expect(bytes.length, greaterThan(1000));
    final sample = Platform.environment['PONY_MCP_PDF_SAMPLE'];
    if (sample != null) await file.copy(sample);
  });

  test('editor AI uses a workspace session and revokes it after completion', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final account = AgentCloudAccount(
      baseUrl: 'http://127.0.0.1:${server.port}', accessToken: 'login', userId: 'writer',
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(account.selectionKey, 'test-model');
    addTearDown(() => prefs.remove(account.selectionKey));
    final revoked = Completer<void>();
    server.listen((request) async {
      final path = request.uri.path;
      final auth = request.headers.value('authorization');
      request.response.headers.contentType = ContentType.json;
      if (path == '/api/ai/agent/models') {
        request.response.write('{"data":[{"id":"test-model"}]}');
      } else if (path == '/api/ai/agent/session' && request.method == 'POST') {
        expect(auth, 'Bearer login');
        request.response.write('{"token":"pn-agent-writing","expires_in":3600}');
      } else if (path == '/api/ai/agent/session' && request.method == 'DELETE') {
        expect(auth, 'Bearer pn-agent-writing');
        request.response.statusCode = 204;
        revoked.complete();
      } else {
        expect(path, '/api/ai/agent/workspaces/$workspace/chat/completions');
        expect(auth, 'Bearer pn-agent-writing');
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        expect(body['messages'].last['content'], 'abcd');
        request.response.write('{"choices":[{"message":{"content":"expanded text"}}]}');
      }
      await request.response.close();
    });
    final page = await document('Writing with a built-in model');
    final block = (await call('insert_block', {
      'page_id': page, 'block_type': 'paragraph', 'text': 'abcdef',
    }))['block_id'];
    final client = McpTools(endpoint: 'test', version: '1', isAgentChannel: true,
        isToolAllowed: (_) => true, cloudAccount: () async => account);
    Future<Map> write(Map<String, dynamic> args) async {
      final result = await client.executeTool('editor_ai_action', {'workspace_id': workspace, ...args});
      final text = (result.content.single as TextContent).text;
      expect(result.isError, isFalse, reason: text);
      return jsonDecode(text) as Map;
    }
    final started = await write({'operation': 'start', 'page_id': page, 'block_id': block,
      'instruction': '扩写', 'range': {'start': 0, 'length': 4}});
    await revoked.future.timeout(const Duration(seconds: 5));
    final status = await write({'operation': 'status', 'task_id': started['task_id']});
    expect(status['status'], 'ready', reason: '$status');
    expect(status['text'], 'expanded text');
  });

  test('AI writing rejects a range outside the block before provider use',
      () async {
    final page = await document('AI writing');
    final block = (await call('insert_block', {
      'page_id': page,
      'block_type': 'paragraph',
      'text': 'abc',
    }))['block_id'];
    final result = await tools.executeTool('editor_ai_action', {
      'workspace_id': workspace,
      'page_id': page,
      'block_id': block,
      'operation': 'start',
      'instruction': 'rewrite',
      'range': {'start': 2, 'length': 2},
    });
    final payload =
        jsonDecode((result.content.single as TextContent).text) as Map;
    expect(result.isError, isTrue);
    expect(payload['error']['code'], 'invalid_params', reason: '$payload');
  });

  test('simple table edits persist and preserve its last row', () async {
    final page = await document('Table');
    final block = (await call('insert_block', {
      'page_id': page,
      'block_type': 'table',
      'rows': [
        ['a', 'b'],
      ],
    }))['block_id'];
    await call('document_blocks', {
      'action': 'edit_simple_table',
      'page_id': page,
      'block_id': block,
      'operation': 'insert',
      'row': 1,
      'values': ['c', 'd'],
    });
    var table =
        (await DocumentService().getDocument(documentId: page).getOrThrow())
            .toDocument()!
            .root
            .children
            .firstWhere((node) => node.id == block);
    expect(table.children.length, 2);
    expect(
      table.children.last.children.first.children.single.delta!.toPlainText(),
      'c',
    );
    await call('document_blocks', {
      'action': 'edit_simple_table',
      'page_id': page,
      'block_id': block,
      'operation': 'delete',
      'row': 1,
    });
    final rejected = await tools.executeTool('document_blocks', {
      'workspace_id': workspace,
      'action': 'edit_simple_table',
      'page_id': page,
      'block_id': block,
      'operation': 'delete',
      'row': 0,
    });
    expect(rejected.isError, isTrue);
    table = (await DocumentService().getDocument(documentId: page).getOrThrow())
        .toDocument()!
        .root
        .children
        .firstWhere((node) => node.id == block);
    expect(table.children.length, 1);
  });

  test(
      'column widths use the editor ratio and adding columns preserves content',
      () async {
    final page = await document('Columns');
    final block = (await call('insert_block', {
      'page_id': page,
      'block_type': 'columns',
      'column_count': 2
    }))['block_id'];
    await call('document_blocks', {
      'action': 'update_columns',
      'page_id': page,
      'block_id': block,
      'column_count': 3,
      'widths': [2, 1, 1]
    });
    final node =
        (await DocumentService().getDocument(documentId: page).getOrThrow())
            .buildNode(block)!;
    expect(node.children.length, 3);
    expect(node.children.first.attributes['ratio'], 0.5);
    expect(node.children.last.attributes['ratio'], 0.25);
  });

  testWidgets(
      'human confirmation rejects a purge after authorization is revoked',
      (tester) async {
    final font = FontLoader('McpTestChinese')
      ..addFont(rootBundle.load('assets/fonts/chinese.ttf'));
    await font.load();
    final latin = FontLoader('McpTestLatin')
      ..addFont(
        rootBundle.load('assets/google_fonts/Poppins/Poppins-Regular.ttf'),
      );
    await latin.load();
    late String page;
    await tester.runAsync(() async {
      page = await document('Confirmation target');
      await call('delete_page', {'page_id': page});
    });
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            fontFamily: 'McpTestLatin',
            fontFamilyFallback: ['McpTestChinese'],
          ),
          navigatorKey: AppGlobals.rootNavKey,
          home: const Scaffold(body: Text('MCP 授权测试')),
        ),
      ),
    );
    var authorized = true;
    final confirmed = McpTools(
      endpoint: 'internal-agent',
      version: 'test',
      isAgentChannel: true,
      forAskAi: true,
      isToolAllowed: (_) => true,
      isAuthorizationCurrent: () => authorized,
    );
    late Future<CallToolResult> pending;
    await tester.runAsync(() async {
      pending = confirmed.executeTool('trash_actions', {
        'workspace_id': workspace,
        'action': 'purge_trash',
        'page_ids': [page],
      });
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.text('允许执行 purge_trash？'), findsOneWidget);
    expect(find.textContaining(page), findsOneWidget);
    await tester.runAsync(() async {
      final image = await (boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary)
          .toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(
        '../../../outputs/mcp-implementation-20261118/confirmation-dialog.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
    authorized = false;
    await tester.tap(find.text('允许'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      expect((await pending).isError, isTrue);
      final trash = await call('list_trash', {});
      expect(jsonEncode(trash), contains(page));
    });
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
      'clipboard cut and paste preserve surrounding text and reject stale selections',
      () async {
    String clipboard = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String;
      }
      return call.method == 'Clipboard.getData' ? {'text': clipboard} : null;
    });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final page = await document('Clipboard');
    final block = (await call('insert_block', {
      'page_id': page,
      'block_type': 'paragraph',
      'text': 'hello world',
    }))['block_id'];
    await call('clipboard_action', {
      'operation': 'cut',
      'page_id': page,
      'block_id': block,
      'expected_text': 'hello world',
      'range': {'start': 6, 'length': 5},
    });
    expect(clipboard, 'world');
    await call('clipboard_action', {
      'operation': 'paste',
      'page_id': page,
      'block_id': block,
      'expected_text': 'hello ',
      'range': {'start': 6, 'length': 0},
    });
    expect(
      (await call('document_text', {
        'action': 'get_block',
        'page_id': page,
        'block_id': block,
      }))['text'],
      'hello world',
    );
    final rejected = await tools.executeTool('clipboard_action', {
      'workspace_id': workspace,
      'operation': 'cut',
      'page_id': page,
      'block_id': block,
      'expected_text': 'stale',
      'range': {'start': 0, 'length': 5},
    });
    expect(rejected.isError, isTrue);
  });

  test('file grants import library files and stop resolving after revocation',
      () async {
    final input = File('${data.path}/example.txt');
    await input.writeAsString('library content');
    FilePicker.platform = _Picker(input);
    final grant = (await call(
      'system_action',
      {'operation': 'pick_file'},
    ))['source_handle'];
    final imported = await call(
      'library_files',
      {'action': 'import_library_file', 'source_handle': grant},
    );
    final list = await call('library_files', {'action': 'list_library_files'});
    expect(
      (list['files'] as List)
          .any((item) => item['file_id'] == imported['file_id']),
      isTrue,
    );
    final destination = (await call('system_action',
        {'operation': 'pick_directory'}))['destination_handle'];
    final exported = await call('document_transfer', {
      'action': 'export_workspace',
      'destination_handle': destination,
      'name': 'workspace-export'
    });
    expect(exported['exported'], greaterThan(0));
    final manifest = jsonDecode(
        await File('${data.path}/workspace-export/manifest.json')
            .readAsString()) as Map;
    expect(manifest['snapshot_backup'], isFalse);
    expect(manifest['views'], isNotEmpty);
    FilePicker.platform =
        _Picker(File('${data.path}/workspace-export/manifest.json'));
    final backup = await call('system_action', {'operation': 'pick_directory'});
    final inspected = await call('document_transfer', {
      'action': 'restore_workspace_data',
      'operation': 'inspect',
      'backup_handle': backup['destination_handle'],
    });
    expect(inspected['format'], 'page_export_directory');
    final unsupported = await tools.executeTool('document_transfer', {
      'workspace_id': workspace,
      'action': 'restore_workspace_data',
      'operation': 'restore',
      'backup_handle': backup['destination_handle'],
    });
    final restoreResult =
        jsonDecode((unsupported.content.single as TextContent).text) as Map;
    expect(restoreResult['error']['code'], 'unsupported_backup');
    final conflict = await tools.executeTool('document_transfer', {
      'workspace_id': workspace,
      'action': 'export_workspace',
      'destination_handle': destination,
      'name': 'workspace-export'
    });
    expect(conflict.isError, isTrue);
    await McpTools.revokeSessionState();
    final denied = await tools.executeTool('library_files', {
      'workspace_id': workspace,
      'action': 'import_library_file',
      'source_handle': grant,
    });
    expect(denied.isError, isTrue);
    expect(jsonDecode((denied.content.single as TextContent).text)['error']['code'],
        'permission_denied');
  });

  test(
      'handwriting object writes persist and stale snapshots cannot overwrite them',
      () async {
    final parent = await document('Canvas parent');
    final view = (await call('create_view', {
      'parent_id': parent,
      'title': 'Canvas',
      'layout': 'handwriting',
    }))['page'];
    expect(view['layout'], 'Handwriting');
    expect(view['is_document'], isFalse);
    final page = view['page_id'] as String;
    final current = (await call(
      'handwriting_documents',
      {'view_id': page, 'action': 'get_handwriting'},
    ))['document'];
    await call('handwriting_documents', {
      'view_id': page,
      'action': 'edit_handwriting',
      'expected_document': current,
      'page_index': 0,
      'operations': [
        {
          'action': 'add',
          'kind': 'strokes',
          'id': 'stroke-1',
          'value': {'color': 4278190080, 'width': 2, 'points': []},
        }
      ],
    });
    final fresh = (await call(
      'handwriting_documents',
      {'view_id': page, 'action': 'get_handwriting'},
    ))['document'];
    expect(jsonEncode(fresh), contains('stroke-1'));
    final denied = await tools.executeTool('handwriting_documents', {
      'workspace_id': workspace,
      'view_id': page,
      'action': 'save_handwriting',
      'expected_document': current,
    });
    expect(denied.isError, isTrue);
  });
}
