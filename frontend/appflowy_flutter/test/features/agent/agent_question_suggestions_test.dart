import 'dart:async';
import 'dart:convert';

import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/agent/presentation/agent_workspace.dart';
import 'package:appflowy/features/agent/presentation/workspace_agent_settings_dialog.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'artifact_test_helpers.dart';

void main() {
  setUpAll(loadLibraryFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  for (final variant in [
    (name: 'desktop', size: const Size(1360, 900)),
    (name: 'phone', size: const Size(390, 844)),
  ]) {
    testWidgets(
        'only completed replies show clickable follow-ups on ${variant.name}',
        (tester) async {
      _size(tester, variant.size);
      const account = AgentCloudAccount(
        baseUrl: 'https://cloud.test',
        accessToken: 'token',
        userId: 'user',
      );
      const question = '如何确认本周交付范围？';
      const refreshed = '交付前需要复核哪些验收标准？';
      const answer = '已整理会议纪要。这周先确定交付内容，再同步团队。';
      final rows = <Map<String, Object>>[
        {'id': 'old-user', 'role': 'user', 'content': '上周讨论了什么？'},
        {
          'id': 'old',
          'role': 'assistant',
          'content': '上周确定了项目目标。',
          'is_completed': true,
        },
      ];
      final submissions = <Map>[];
      final suggestionCalls = <(String, String)>[];
      final events = StreamController<List<int>>();
      var completed = false;
      final client = MockClient.streaming((request, body) async {
        final path = request.url.path;
        if (path.endsWith('/suggestions')) {
          final message = request.url.pathSegments.reversed.elementAt(1);
          suggestionCalls.add((message, request.method));
          if (message == 'next') {
            return _json({'status': 'suppressed', 'items': []});
          }
          expect(message, 'reply');
          if (suggestionCalls.length == 1) {
            return _json({'status': 'generating', 'items': []});
          }
          return _json({
            'status': 'ready',
            'allow_regenerate': true,
            'items': [
              {
                'question': request.method == 'POST' ? refreshed : question,
                'reference': {
                  'kind': 'file',
                  'id': 'minutes',
                  'name': '验收会议纪要',
                  'visibility': 'private',
                },
              },
            ],
          });
        }
        if (path.endsWith('/messages')) {
          final sent = jsonDecode(await body.bytesToString()) as Map;
          submissions.add(sent);
          rows.add({'role': 'user', 'content': sent['query'] as String});
          if (submissions.length == 1) {
            events.add(
              _event({
                'response_type': 'scope',
                'data': {'follow_ups_enabled': true},
              }),
            );
            events.add(
              _event({
                'response_type': 'answer',
                'assistant_message_id': 'reply',
                'content': '已整理会议纪要。',
              }),
            );
            return http.StreamedResponse(
              events.stream,
              200,
              headers: {'content-type': 'text/event-stream'},
            );
          }
          rows.add({
            'id': 'next',
            'role': 'assistant',
            'content': '请先确认目标和完成条件。',
            'is_completed': true,
          });
          return http.StreamedResponse(
            Stream.fromIterable([
              _event({
                'response_type': 'scope',
                'data': {'follow_ups_enabled': true},
              }),
              _event({
                'response_type': 'complete',
                'assistant_message_id': 'next',
                'data': {'final_content': '请先确认目标和完成条件。'},
              }),
            ]),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        if (path.endsWith('/tools')) return _json({'calls': []});
        return _json(
          {'messages': rows, 'follow_ups_enabled': completed, 'sources': {}},
        );
      });
      final internalClient = MockClient(
        (_) async => http.Response(
          '{"unit":"USD","remaining":1,"credits_per_usd":100}',
          200,
        ),
      );
      final controller = AgentController(
        chatId: 'chat',
        service: AgentService(client: client, account: () async => account),
        internalService: AgentInternalService(
          client: internalClient,
          account: () async => account,
        ),
        workspaceId: () async => 'workspace',
      )..providerConfig =
          const AiProviderConfig(modelName: 'DeepSeek', isInternal: true);
      addTearDown(() {
        unawaited(events.close());
        client.close();
        internalClient.close();
      });
      final boundary = GlobalKey();
      await tester.pumpWidget(
        _surface(boundary, AgentWorkspace(controller: controller)),
      );
      await tester.pumpAndSettle();
      expect(suggestionCalls, isEmpty);
      await tester.enterText(find.byType(TextField), '整理这周的会议纪要');
      await tester.pump();
      await tester.tap(find.byTooltip('发送'));
      await tester.pump();
      expect(controller.running, isTrue);
      expect(suggestionCalls, isEmpty);

      completed = true;
      rows.add({
        'id': 'reply',
        'role': 'assistant',
        'content': answer,
        'is_completed': true,
      });
      events.add(
        _event({
          'response_type': 'complete',
          'assistant_message_id': 'reply',
          'data': {'final_content': answer},
        }),
      );
      unawaited(events.close());
      await tester.pumpAndSettle();
      expect(find.text(answer, findRichText: true), findsOneWidget);
      expect(find.text('正在生成追问…'), findsOneWidget);
      expect(suggestionCalls, [('reply', 'GET')]);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text(question), findsOneWidget);
      expect(
        tester.getRect(find.text(question)).bottom,
        lessThan(variant.size.height),
      );
      await captureLibrary(tester, boundary, 'follow-ups-${variant.name}');

      await tester.tap(find.text('换一批'));
      await tester.pumpAndSettle();
      expect(suggestionCalls.last, ('reply', 'POST'));
      expect(find.text(question), findsNothing);
      await tester.enterText(find.byType(TextField), '待发送草稿');
      await tester.pump();
      await tester.tap(find.text(refreshed));
      await tester.pumpAndSettle();
      expect(submissions.last['query'], refreshed);
      expect(submissions.last['references'], [
        {'kind': 'file', 'id': 'minutes'},
      ]);
      expect(find.text('继续问'), findsNothing);
      expect(find.text('待发送草稿'), findsOneWidget);
      expect(suggestionCalls.last, ('next', 'GET'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets(
        'starter setup preserves both tabs when copying on ${variant.name}',
        (tester) async {
      _size(tester, variant.size);
      Map<String, dynamic>? saved;
      final boundary = GlobalKey();
      await tester.pumpWidget(
        _surface(
          boundary,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                builder: (_) => WorkspaceAgentSettingsDialog(
                  agent: const {
                    'id': 'workspace-agent',
                    'name': '会议助手',
                    'mode': 'smart-reasoning',
                    'knowledge_scope': 'all',
                    'advanced_settings': {
                      'question_suggestions': {
                        'starters': {
                          'enabled': true,
                          'mode': 'curated',
                          'count': 4,
                          'items': ['项目何时启动？', '谁负责验收？'],
                        },
                        'follow_ups': {
                          'enabled': true,
                          'count': 2,
                          'allow_regenerate': true,
                        },
                      },
                    },
                  },
                  copy: true,
                  presets: const [],
                  loadKnowledgeBases: () async => [],
                  loadOptions: (_, {sandboxId}) async => [],
                  save: (data) async {
                    saved = data;
                  },
                ),
              ),
              child: const Text('配置智能体'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('配置智能体'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('问题推荐'));
      await tester.pumpAndSettle();
      final form = find.byType(CustomScrollView).last;
      Future<void> showStarter() async {
        final starter = find.text('项目何时启动？');
        await tester.dragUntilVisible(starter, form, const Offset(0, -160));
        await tester.pumpAndSettle();
        expect(starter, findsOneWidget);
      }

      await showStarter();
      await captureLibrary(
        tester,
        boundary,
        'starter-settings-${variant.name}',
      );

      final starterToggle = find.byKey(const ValueKey('workspace-agent-展示开场问题'));
      await tester.dragUntilVisible(starterToggle, form, const Offset(0, 160));
      await tester.pumpAndSettle();
      await tester.tap(starterToggle);
      await tester.pumpAndSettle();
      expect(find.text('项目何时启动？'), findsNothing);
      expect(find.text('展示数量'), findsNothing);
      await tester.tap(starterToggle);
      await tester.pumpAndSettle();
      await showStarter();

      final count = find.byKey(const ValueKey('workspace-agent-展示开场问题展示数量'));
      await tester.ensureVisible(count);
      await tester.enterText(count, '8');
      final source = find.byKey(const ValueKey('workspace-agent-内容来源'));
      await tester.ensureVisible(source);
      await tester.tap(source);
      await tester.pumpAndSettle();
      final option = find.widgetWithText(MenuItemButton, '知识库');
      final panel =
          find.ancestor(of: option, matching: find.byType(Material)).first;
      final field = tester.getRect(source);
      expect(tester.getRect(panel).overlaps(field), isFalse);
      expect(tester.getSize(panel).width, closeTo(field.width, 1));
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(find.text('项目何时启动？'), findsNothing);
      await tester.dragUntilVisible(
        find.text('回答后推荐'),
        form,
        const Offset(0, 160),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('回答后推荐'));
      await tester.pumpAndSettle();
      final followUpCount = find.byKey(
        const ValueKey('workspace-agent-生成回答后推荐展示数量'),
      );
      await tester.ensureVisible(followUpCount);
      await tester.enterText(followUpCount, '5');
      await tester.pump();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(saved?['advanced_settings']['question_suggestions'], {
        'starters': {
          'enabled': true,
          'mode': 'knowledge',
          'count': 8,
          'items': ['项目何时启动？', '谁负责验收？'],
        },
        'follow_ups': {'enabled': true, 'count': 5, 'allow_regenerate': true},
      });
      expect(tester.takeException(), isNull);
    });
  }
}

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _surface(GlobalKey boundary, Widget child) => RepaintBoundary(
      key: boundary,
      child: AppFlowyTheme(
        data: AppFlowyDefaultTheme().light(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'AgentTestFont'),
          home: Material(child: child),
        ),
      ),
    );

http.StreamedResponse _json(Map<String, Object> value) => http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(value))),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

List<int> _event(Map<String, Object> value) =>
    utf8.encode('data: ${jsonEncode(value)}\n\n');
