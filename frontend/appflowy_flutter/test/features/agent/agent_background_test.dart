import 'dart:async';

import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/agent/presentation/agent_workspace.dart';
import 'package:appflowy/features/agent/presentation/ai_conversation.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../widget_test/widget_test_wrapper.dart';

class _AgentService extends AgentService {
  final events = StreamController<Map<String, dynamic>>();
  final toolRegistration = Completer<void>();
  int registrations = 0;
  int toolPolls = 0;
  int toolDisconnects = 0;
  int submissions = 0;
  bool completed = false;

  @override
  Future<String> identity(String workspace) async => 'account';

  @override
  Future<Map<String, dynamic>> request(
    String method,
    String workspace,
    String document,
    String suffix, [
    Map<String, dynamic>? body,
  ]) async {
    if (method == 'POST' && suffix == '/tools' && ++registrations == 2) {
      await toolRegistration.future;
    }
    if (suffix.startsWith('/tools?')) {
      if (method == 'GET') toolPolls++;
      if (method == 'DELETE') toolDisconnects++;
    }
    return {
      'messages': [
        if (completed)
          {
            'role': 'assistant',
            'id': 'reply',
            'content': 'Finished in the background',
          },
      ],
    };
  }

  @override
  Stream<Map<String, dynamic>> stream(
    String method,
    String workspace,
    String document,
    String suffix, [
    Map<String, dynamic>? body,
  ]) {
    expect(method, 'POST');
    expect(document, 'agent-document');
    expect(body?['query'], 'Summarize my notes');
    submissions++;
    return events.stream;
  }
}

void main() {
  testWidgets('Agent keeps its tool channel and run when leaving the document',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    const id = 'agent-document';
    final service = _AgentService();
    var accepted = 0;
    final controller = AgentController.attachView(
      id,
      () => AgentController(
        chatId: id,
        service: service,
        workspaceId: () async => 'workspace',
      )..providerConfig = const AiProviderConfig(
          modelName: 'test',
          customModelId: 'test-model',
        ),
    );

    Future<void> show(Widget page) => tester.pumpWidget(
          WidgetTestWrapper(child: Scaffold(body: page)),
        );
    final document = AiConversation(
      documentId: id,
      initialMessage: 'Summarize my notes',
      onInitialAccepted: () async => accepted++,
    );
    await show(document);
    controller.detachView();
    await tester.pump();
    expect(service.registrations, 2, reason: controller.error);
    expect(controller.submitting, isTrue);
    expect(controller.running, isFalse);

    await show(const Text('Another document'));
    service.toolRegistration.complete();
    await tester.pump();
    expect(service.submissions, 1);
    expect(controller.running, isTrue);
    service.events.add({
      'response_type': 'scope',
      'assistant_message_id': 'reply',
    });
    await tester.pump(const Duration(seconds: 2));
    expect(accepted, 1);
    expect(service.toolPolls, greaterThan(0));
    expect(service.toolDisconnects, 0);

    await show(document);
    expect(
        tester.widget<AgentWorkspace>(find.byType(AgentWorkspace)).controller,
        same(controller));
    expect(controller.running, isTrue);
    expect(service.submissions, 1);

    await show(const Text('Another document'));
    service.completed = true;
    service.events.add({
      'response_type': 'complete',
      'data': {'final_content': 'Finished in the background'},
    });
    await service.events.close();
    await tester.pump();
    expect(service.toolDisconnects, 1);
    expect(AgentController.forWorkspaceConversation('workspace', id), isNull);

    final reopened = AgentController.attachView(
      id,
      () => AgentController(
        chatId: id,
        service: service,
        workspaceId: () async => 'workspace',
      )..providerConfig = controller.providerConfig,
    );
    await show(document);
    reopened.detachView();
    await tester.pump();
    expect(reopened, isNot(same(controller)));
    expect(reopened.messages.single['content'], 'Finished in the background');
    expect(service.submissions, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });
}
