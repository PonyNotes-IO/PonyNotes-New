import 'dart:convert';
import 'dart:io';

import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:appflowy/plugins/template/services/template_service.dart';
import 'package:appflowy_backend/protobuf/flowy-ai/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart'
    show RepeatedWorkspaceInvitationPB, WorkspaceInvitationPB;
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';

void main() {
  final tools = McpTools(endpoint: 'test', version: '1');
  Map body(CallToolResult result) =>
      jsonDecode((result.content.single as TextContent).text) as Map;
  Map data(CallToolResult result) => body(result)['data'] as Map;

  test('local AI distinguishes disabled from configured and hides keys', () {
    expect(data(tools.localAIStatusResult(LocalAIPB())), {
      'enabled': false,
      'isReady': false,
    });
    expect(data(tools.localAISettingsResult(LocalAISettingPB()))['configured'],
        isFalse);
    final result = data(tools.localAISettingsResult(LocalAISettingPB(
      serverUrl: 'https://example.test',
      globalChatModel: 'chat',
      apiKey: 'private-key',
    )));
    expect(result['configured'], isTrue);
    expect(result['hasApiKey'], isTrue);
    expect(jsonEncode(result), isNot(contains('private-key')));
  });

  test('empty native pages keep their collection and cursor state', () {
    for (final more in [false, true]) {
      expect(data(tools.chatHistoryResult(ChatMessageListPB(hasMore: more))), {
        'messages': [],
        'hasMore': more,
      });
    }
    expect(data(tools.chatSettingsResult(ChatSettingsPB()))['ragIds'], isEmpty);
    expect(data(tools.pageAccessResult(RepeatedSharedUserPB()))['items'],
        isEmpty);
    expect(data(tools.invitationsResult(RepeatedWorkspaceInvitationPB()))['items'],
        isEmpty);
  });

  test('nonempty pages retain native message and permission details', () {
    final history = data(tools.chatHistoryResult(ChatMessageListPB(
      messages: [ChatMessagePB(content: 'hello')],
    )));
    expect(history['messages'][0]['content'], 'hello');
    final users = data(tools.pageAccessResult(RepeatedSharedUserPB(
      items: [SharedUserPB(userId: '42')],
    )));
    expect(users['items'][0]['accessLevel'], 'ReadOnly');
    final invites = data(tools.invitationsResult(RepeatedWorkspaceInvitationPB(
      items: [WorkspaceInvitationPB(inviteId: 'invite')],
    )));
    expect(invites['items'][0]['inviteId'], 'invite');
  });

  test('automation instants use UTC milliseconds, not trigger-local time', () {
    const local = '2026-12-23T09:02:03.456+08:00';
    const utc = '2026-12-23T01:02:03.456Z';
    final response = body(tools.automationResult({
      'automations': [
        {
          'created_at': local,
          'updated_at': '2026-12-23T01:02:03.456789123Z',
          'trigger': {'run_at': local, 'timezone': 'Asia/Shanghai'},
        },
      ],
      'data': {'updated_at': local},
      'next_runs': [local],
      'runs': [
        {'started_at': local, 'finished_at': null},
      ],
    }));
    final automation = response['automations'][0];
    expect(automation['created_at'], utc);
    expect(automation['updated_at'], utc);
    expect(automation['trigger']['run_at'], local);
    expect(response['data']['updated_at'], utc);
    expect(response['next_runs'], [utc]);
    expect(response['runs'][0], {'started_at': utc, 'finished_at': null});
  });

  test('discovery requires team and favorite arguments only when needed', () {
    final specs = tools.exposedTools;
    final workspace = specs.firstWhere((s) => s.name == 'workspace_admin');
    final templates = specs.firstWhere((s) => s.name == 'templates');
    void members(Map<String, dynamic> action) => workspace.inputSchema.validate({
          'workspace_id': 'w',
          'workspace_members': action,
        });
    members({'action': 'list_workspace_members'});
    members({'action': 'get_team_permissions', 'team_id': 't'});
    expect(() => members({'action': 'get_team_permissions'}),
        throwsA(isA<JsonSchemaValidationException>()));
    final favorite = <String, dynamic>{
      'workspace_id': 'w',
      'action': 'set_template_favorite',
      'template_id': '1',
    };
    expect(() => templates.inputSchema.validate(favorite),
        throwsA(isA<JsonSchemaValidationException>()));
    templates.inputSchema.validate({...favorite, 'saved': false});
    templates.inputSchema.validate({
      'workspace_id': 'w',
      'action': 'list_templates',
    });
  });

  test('bundled templates use real assets without external download links', () {
    final catalog = jsonDecode(
      File('lib/plugins/template/templates_data.json').readAsStringSync(),
    );
    for (final raw in catalog['templates'] as List) {
      final item = TemplateItem.fromJson(raw as Map<String, dynamic>);
      expect(File(item.previewUrl).existsSync(), isTrue, reason: item.title);
      expect(item.downloadUrl, isEmpty, reason: item.title);
    }
  });
}
