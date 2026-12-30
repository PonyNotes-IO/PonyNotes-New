import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/features/agent/application/agent_error.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/agent/application/agent_permissions.dart';
import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Service extends AgentService {
  Map<String, dynamic>? call;
  final results = <Map<String, dynamic>>[];
  final pollErrors = <Object>[];
  @override
  Future<String> identity(String workspace) async => 'server|user|$workspace';
  @override
  Future<Map<String, dynamic>> request(
    String method,
    String workspace,
    String document,
    String suffix, [
    Map<String, dynamic>? body,
  ]) async {
    if (suffix == '/tool-result') {
      results.add(body!);
      call = null;
    }
    if (suffix.startsWith('/tools?') && method == 'GET') {
      if (pollErrors.isNotEmpty) throw pollErrors.removeAt(0);
      return {
        'calls': [if (call != null) call],
      };
    }
    return {'messages': [], 'sources': {}};
  }
}

class _Tools extends McpTools {
  _Tools() : super(endpoint: 'test', version: '1');
  int writes = 0;
  @override
  Future<CallToolResult> executeAgentAutomation(
    Map<String, dynamic> args, {
    required Future<bool> Function(Map<String, dynamic>) approve,
    required Future<bool> Function() isCurrent,
  }) async {
    final allowed =
        await approve({...args, 'next_run_at': '2030-12-02T01:00:00Z'}) &&
            await isCurrent();
    if (allowed) writes++;
    return CallToolResult(content: const [], isError: !allowed);
  }

  @override
  List<McpToolSpec> get toolSpecs => [
        super.toolSpecs
            .firstWhere((s) => s.name == McpTools.createAutomationTool),
        for (final name in ['read', 'delete'])
          McpToolSpec(
            name: name,
            description: name,
            readOnly: name == 'read',
            destructive: name == 'delete',
            inputSchema: JsonObject(properties: {}),
            handler: (_) async {
              if (name == 'delete') writes++;
              return const CallToolResult(content: [TextContent(text: '完成')]);
            },
          ),
        McpToolSpec(
          name: 'write',
          description: '写笔记',
          inputSchema: JsonObject(
            properties: {
              'workspace_id': JsonString(),
              'text': JsonString(),
            },
            required: [
              'workspace_id',
              'text',
            ],
          ),
          handler: (_) async {
            writes++;
            return const CallToolResult(content: [TextContent(text: '完成')]);
          },
        ),
      ];
}

class _Controller extends AgentController {
  _Controller(_Service service)
      : super(
          chatId: 'document',
          service: service,
          workspaceId: () async => 'workspace',
        );
  final tools = _Tools();
  @override
  McpTools get noteTools => tools;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  test(
      'editing defaults never override a saved denial or enable unrelated actions',
      () async {
    final settings = AgentPermissions();
    await settings.load('server|writer|one', 'chat');
    expect(settings.disabledTools, isNot(contains('document_text')));
    expect(settings.disabledTools, isNot(contains('document_blocks')));
    expect(settings.disabledTools, contains('document_versions'));
    expect(settings.disabledTools, contains('app_navigation'));
    settings.disabledTools.addAll(['document_text', 'get_page']);
    settings.mode = 'full';
    await settings.save();
    final restored = AgentPermissions();
    await restored.load('server|writer|one', 'chat');
    expect(restored.mode, 'full');
    expect(restored.disabledTools, containsAll(['document_text', 'get_page']));
    expect(restored.disabledTools, isNot(contains('document_blocks')));
  });

  for (final mode in AgentPermissions.modes) {
    for (final tool in ['read', 'write', 'delete']) {
      testWidgets('$mode handles $tool with the selected approval policy',
          (tester) async {
        final service = _Service();
        final controller = _Controller(service)
          ..providerConfig = const AiProviderConfig(modelName: 'custom');
        await controller.connect();
        await controller.configurePermissions(mode: mode);
        service.call = {
          'id': 'policy',
          'name': tool,
          'arguments': tool == 'write'
              ? {'workspace_id': 'workspace', 'text': '内容'}
              : <String, dynamic>{},
        };
        await tester.pump(const Duration(seconds: 1));
        final needsApproval = tool != 'read' &&
            (mode == 'ask' || (mode == 'auto' && tool == 'delete'));
        expect(controller.interactions.length, needsApproval ? 1 : 0);
        if (needsApproval) {
          expect(controller.tools.writes, 0);
          controller.respond(controller.interactions.single, true);
          await tester.pump();
        }
        expect(controller.tools.writes, tool == 'read' ? 0 : 1);
        expect(service.results.single['result']['isError'], isNot(true));
        final saved = AgentPermissions();
        await saved.load('server|user|workspace', 'document');
        expect(saved.mode, mode);
        await controller.disconnect();
        controller.dispose();
        await tester.pump();
      });
    }
  }
  testWidgets('even full mode waits for validated automation approval and expires it',
      (tester) async {
    final service = _Service();
    final controller = _Controller(service)
      ..providerConfig = const AiProviderConfig(modelName: 'custom');
    await controller.connect();
    await controller.configurePermissions(mode: 'full');
    for (final id in ['approved', 'expired']) {
      service.call = {
        'id': id,
        'name': McpTools.createAutomationTool,
        'arguments': {
          'workspace_id': 'workspace',
          'name': '摘要',
          'instruction': '汇总项目笔记',
          'trigger': {
            'type': 'cron',
            'expr': '0 9 * * *',
            'timezone': 'Asia/Shanghai',
          },
        },
      };
      await tester.pump(const Duration(seconds: 1));
      final request = controller.interactions.single;
      expect(request['preview'], contains('2030-12-02T01:00:00Z'));
      expect(request['preview'], contains('Asia/Shanghai'));
      expect(request['preview'], contains('汇总项目笔记'));
      await tester.pump(Duration(seconds: id == 'approved' ? 65 : 111));
      if (id == 'approved') {
        expect(controller.tools.writes, 0);
        expect(controller.interactions.single, request);
      } else {
        expect(controller.interactions, isEmpty);
      }
      controller.respond(request, true);
      await tester.pump();
      expect(controller.tools.writes, 1);
      expect(service.results.last['result']['isError'] == true, id == 'expired');
    }
    await controller.disconnect();
    controller.dispose();
    await tester.pump();
  });

  testWidgets('invalid and in-flight mode changes retain the current policy',
      (tester) async {
    final controller = _Controller(_Service())
      ..providerConfig = const AiProviderConfig(modelName: 'custom');
    await controller.connect();
    await expectLater(
      controller.configurePermissions(mode: 'unknown'),
      throwsArgumentError,
    );
    expect(controller.permissions.mode, 'ask');
    controller.running = true;
    await expectLater(
      controller.configurePermissions(mode: 'full'),
      throwsStateError,
    );
    expect(controller.permissions.mode, 'ask');
    await controller.disconnect();
    controller.dispose();
    await tester.pump();
  });
  testWidgets(
      'cloud note calls preserve approval, execute once and cancel pending writes',
      (tester) async {
    final service = _Service();
    final controller = _Controller(service)
      ..providerConfig = const AiProviderConfig(modelName: 'custom');
    await controller.connect();
    service.call = {
      'id': 'one',
      'name': 'write',
      'arguments': {'workspace_id': 'workspace', 'text': '内容'},
    };
    await tester.pump(const Duration(seconds: 1));
    expect(controller.interactions.length, 1);
    expect(controller.tools.writes, 0);
    controller.respond(controller.interactions.single, false);
    await tester.pump();
    expect(service.results.single['result']['isError'], true);
    expect(controller.tools.writes, 0);
    service.call = {
      'id': 'two',
      'name': 'write',
      'arguments': {'workspace_id': 'workspace', 'text': '内容'},
    };
    await tester.pump(const Duration(seconds: 1));
    controller.respond(controller.interactions.single, true);
    await tester.pump();
    expect(controller.tools.writes, 1);
    expect(service.results.last['result']['isError'], isNot(true));
    service.call = {
      'id': 'three',
      'name': 'write',
      'arguments': {'workspace_id': 'workspace', 'text': '内容'},
    };
    await tester.pump(const Duration(seconds: 1));
    expect(controller.interactions.length, 1);
    await controller.disconnect();
    await tester.pump();
    expect(controller.tools.writes, 1);
    expect(controller.interactions, isEmpty);
    controller.dispose();
  });
  testWidgets(
      'a temporary 502 preserves approval and resumes without duplicate writes',
      (tester) async {
    final service = _Service();
    final controller = _Controller(service)
      ..providerConfig = const AiProviderConfig(modelName: 'custom');
    await controller.connect();
    service.call = {
      'id': 'recoverable',
      'name': 'write',
      'arguments': {'workspace_id': 'workspace', 'text': '内容'},
    };
    await tester.pump(const Duration(seconds: 1));
    expect(controller.interactions.length, 1);
    service.pollErrors.add(AgentRequestError(502, 'Bad Gateway'));
    await tester.pump(const Duration(seconds: 1));
    expect(controller.connected, isTrue);
    expect(controller.interactions.length, 1);
    expect(controller.error, contains('正在重试'));
    await tester.pump(const Duration(seconds: 1));
    expect(controller.error, isNull);
    expect(controller.interactions.length, 1);
    controller.respond(controller.interactions.single, true);
    await tester.pump();
    expect(controller.tools.writes, 1);
    expect(service.results.single['result']['isError'], isNot(true));
    await tester.pump(const Duration(seconds: 1));
    expect(controller.tools.writes, 1);
    await controller.disconnect();
    controller.dispose();
    await tester.pump();
  });

  testWidgets(
      'persistent gateway failures stop the note channel after bounded retries',
      (tester) async {
    final service = _Service();
    final controller = _Controller(service)
      ..providerConfig = const AiProviderConfig(modelName: 'custom');
    await controller.connect();
    service.pollErrors.addAll(
      List.generate(3, (_) => AgentRequestError(502, 'Bad Gateway')),
    );
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(controller.connected, isFalse);
    expect(controller.error, contains('请重新连接'));
    expect(controller.tools.writes, 0);
    await controller.disconnect();
    controller.dispose();
    await tester.pump();
  });

  for (final status in [401, 403, 409]) {
    testWidgets('HTTP $status stops the note channel immediately',
        (tester) async {
      final service = _Service();
      final controller = _Controller(service)
        ..providerConfig = const AiProviderConfig(modelName: 'custom');
      await controller.connect();
      service.pollErrors.add(AgentRequestError(status, 'Access rejected'));
      await tester.pump(const Duration(seconds: 1));
      expect(controller.connected, isFalse);
      expect(controller.tools.writes, 0);
      await controller.disconnect();
      controller.dispose();
      await tester.pump();
    });
  }

  test('display text keeps the product identity in engine errors', () {
    expect(
      agentDisplayText('WeKnora upstream error / WEKNORA'),
      '小马 Agent upstream error / 小马 Agent',
    );
  });
}
