import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/features/agent/application/agent_conversations.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/agent/presentation/agent_composer.dart';
import 'package:appflowy/features/agent/presentation/agent_conversations_page.dart';
import 'package:appflowy/features/agent/presentation/agent_workspace.dart';
import 'package:appflowy/features/agent/presentation/ai_mode_button.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  setUpAll(() async {
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
    final font = File('C:/Windows/Fonts/msyh.ttc');
    if (await font.exists()) {
      await (FontLoader('ComposerTestFont')
            ..addFont(font.readAsBytes().then(ByteData.sublistView)))
          .load();
    }
  });

  testWidgets('composer border follows message focus and toolbar clicks',
      (tester) async {
    final theme = AppFlowyDefaultTheme().light();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      AppFlowyTheme(
        data: theme,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: AgentComposer(
                compact: true,
                input: TextField(focusNode: focus),
                inputFocus: focus,
                leading: [
                  AiModeButton(agentMode: true, onSelected: (_) {}),
                  IconButton(
                    onPressed: () {},
                    icon: const Icon(Icons.attach_file),
                  ),
                ],
                modelSelector: const SizedBox.shrink(),
                actions: const [],
              ),
            ),
          ),
        ),
      ),
    );

    Color borderColor() {
      final container = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(AgentComposer),
              matching: find.byType(Container),
            )
            .first,
      );
      return (container.decoration! as BoxDecoration).border!.top.color;
    }

    final idleBorderColor =
        theme.textColorScheme.primary.withValues(alpha: .07);
    const selectedBorderColor = Color(0xFFFE3800);
    Future<void> tapOutside() async {
      await tester.tapAt(
        const Offset(790, 10),
        kind: ui.PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
    }

    expect(borderColor(), idleBorderColor);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(borderColor(), selectedBorderColor);
    await tapOutside();
    expect(borderColor(), idleBorderColor);

    await tester.tap(find.byIcon(Icons.attach_file));
    await tester.pump();
    expect(borderColor(), selectedBorderColor);
    expect(focus.hasFocus, isFalse);
    await tapOutside();
    expect(borderColor(), idleBorderColor);

    await tester.tap(find.byType(AiModeButton));
    await tester.pumpAndSettle();
    final modePanel = find.byKey(const ValueKey('agent-mode-panel'));
    expect(modePanel, findsOneWidget);
    expect(borderColor(), selectedBorderColor);
    await tapOutside();
    expect(modePanel, findsNothing);
    expect(borderColor(), idleBorderColor);
  });

  for (final variant in [
    (name: 'desktop-light', size: const Size(1360, 900), dark: false),
    (name: 'desktop-dark', size: const Size(1360, 900), dark: true),
    (name: 'reference-dark', size: const Size(951, 480), dark: true),
    (name: 'medium-light', size: const Size(927, 754), dark: false),
    (name: 'phone-dark', size: const Size(390, 844), dark: true),
    (name: 'compact-light', size: const Size(320, 640), dark: false),
    (name: 'no-resources', size: const Size(390, 844), dark: false),
    (name: 'no-resources-desktop', size: const Size(1206, 762), dark: false),
  ]) {
    testWidgets('composer stays fixed through first send on ${variant.name}',
        (tester) async {
      final restricted = variant.name.startsWith('no-resources');
      final role = restricted ? FeatureRole.none : FeatureRole.member;
      tester.view.physicalSize = variant.size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const account = AgentCloudAccount(
        baseUrl: 'https://cloud.test',
        accessToken: 'token',
        userId: 'one',
      );
      final events = StreamController<List<int>>();
      final pending = Completer<http.StreamedResponse>();
      final shared = variant.name == 'desktop-dark';
      final cancelFirst = shared || variant.name == 'desktop-light';
      String? stoppedTurn;
      Map? sent;
      Map? steered;
      Map<String, dynamic>? conversation;
      var stopped = false;
      var completed = false;
      final client = MockClient.streaming((request, body) async {
        final requestBody = await body.bytesToString();
        if (request.url.path.endsWith('/messages')) {
          expect(request.url.path, isNot(endsWith('/history/messages')));
          sent = jsonDecode(requestBody) as Map;
          if (cancelFirst && stoppedTurn == null) return pending.future;
          events.add(
            utf8.encode(
              'data: {"response_type":"scope","assistant_message_id":"answer","data":{"sources":{}}}\n\n',
            ),
          );
          return http.StreamedResponse(
            events.stream,
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        if (request.url.path.endsWith('/steer')) {
          steered = jsonDecode(requestBody) as Map;
        }
        if (request.url.path.endsWith('/stop')) {
          if (cancelFirst && !pending.isCompleted) {
            stoppedTurn = request.url.queryParameters['turn_id'];
            if (shared) {
              return http.StreamedResponse(const Stream.empty(), 204);
            }
            return http.StreamedResponse(
              Stream.value(utf8.encode('此文档还没有小马 Agent会话')),
              404,
            );
          }
          stopped = true;
        }
        if (request.url.path.endsWith('/workspace') &&
            request.method == 'POST') {
          conversation = jsonDecode(requestBody) as Map<String, dynamic>;
        }
        if (request.url.path.endsWith('/suggested-questions')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode('{"items":[]}')),
            200,
          );
        }
        final data = request.url.path.endsWith('/workspace')
            ? request.method == 'POST'
                ? requestBody
                : jsonEncode({
                    'conversations': [if (conversation != null) conversation],
                  })
            : request.url.path.endsWith('/tools')
                ? '{"calls":[]}'
                : jsonEncode({
                    'messages': [
                      if (sent != null &&
                          (!cancelFirst || pending.isCompleted)) ...[
                        {'role': 'user', 'content': sent!['query']},
                        if (completed)
                          {
                            'id': 'answer',
                            'role': 'assistant',
                            'content': '会议记录已整理。',
                          },
                      ],
                    ],
                    'sources': {},
                  });
        return http.StreamedResponse(
          Stream.value(utf8.encode(data)),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final service =
          AgentService(client: client, account: () async => account);
      final sessions = AgentConversations(
        service: service,
        workspace: () async => 'workspace',
      );
      final internalClient = MockClient(
        (_) async => http.Response(
          '{"unit":"USD","remaining":1,"credits_per_usd":100}',
          200,
        ),
      );
      addTearDown(() {
        sessions.dispose();
        client.close();
        internalClient.close();
        unawaited(events.close());
      });
      final capture = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: capture,
          child: AppFlowyTheme(
            data: variant.dark
                ? AppFlowyDefaultTheme().dark()
                : AppFlowyDefaultTheme().light(),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                brightness: variant.dark ? Brightness.dark : Brightness.light,
                fontFamily: 'ComposerTestFont',
              ),
              builder: (context, child) => WorkspaceAccess(
                roles: (
                  knowledge: role,
                  agent: role,
                  owner: false,
                ),
                child: child!,
              ),
              home: AgentConversationsPage(
                conversations: sessions,
                controllerFactory: (row, workspace) => AgentController(
                  chatId: row.id,
                  independent: true,
                  collaborative: shared,
                  service: service,
                  workspaceId: () async => workspace,
                  internalService: AgentInternalService(
                    client: internalClient,
                    account: () async => account,
                  ),
                )..providerConfig = const AiProviderConfig(
                    modelName: 'DeepSeek',
                    isInternal: true,
                  ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final composer = find.byType(AgentComposer);
      final before = tester.getRect(composer);
      final mode = tester.getRect(find.byType(AiModeButton));
      final referenceButton = find.byTooltip('引用知识库、文件或笔记');
      final reference = tester.getRect(referenceButton);
      final attachmentButton = find.byType(AIComposerAttachmentIcon);
      final attach = tester.getRect(attachmentButton);
      final send = tester.getRect(find.byTooltip('发送消息'));

      Future<void> screenshot(String state) async {
        final output = Platform.environment['PONYNOTES_COMPOSER_SCREENSHOTS'];
        if (output == null) return;
        final rect = tester.getRect(composer);
        await tester.runAsync(() async {
          final image = await (capture.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(output).create(recursive: true);
          final path = '$output/${variant.name}-$state';
          await File('$path.png').writeAsBytes(bytes!.buffer.asUint8List());
          await File('$path.json').writeAsString(
            jsonEncode({
              'left': rect.left,
              'top': rect.top,
              'width': rect.width,
              'height': rect.height,
            }),
          );
          image.dispose();
        });
      }

      void expectStable(Finder primary) {
        expect(tester.getRect(composer), before);
        expect(tester.getRect(find.byType(AiModeButton)), mode);
        if (restricted) expect(find.byTooltip('对话设置'), findsOneWidget);
        expect(tester.getRect(referenceButton), reference);
        expect(tester.getRect(attachmentButton), attach);
        expect(tester.getRect(primary), send);
        expect(find.text('产物云同步'), findsNothing);
        expect(find.byKey(const Key('agent-approval-mode')), findsNothing);
        expect(tester.takeException(), isNull);
      }

      await screenshot('welcome');
      await tester.enterText(find.byType(TextField), '帮我整理会议记录');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      if (cancelFirst) {
        await tester.pump();
        await tester.pump();
        final agent = tester
            .widget<AgentWorkspace>(find.byType(AgentWorkspace))
            .controller;
        expect(find.text('正在准备资料'), findsOneWidget);
        await screenshot('preparing');
        await tester.tap(find.byTooltip('停止任务'));
        await tester.pump();
        await tester.pump();
        expect(agent.error, isNull);
        expect(agent.running, isFalse);
        expect(agent.submitting, isFalse);
        expect(agent.messages, isEmpty);
        expect(agent.canRetryUpload, isFalse);
        expect(stoppedTurn, isNotNull);
        expect(stoppedTurn, sent!['turn_id']);
        expectStable(find.byTooltip('发送'));
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '帮我整理会议记录',
        );
        await screenshot('stopped');
        await tester.tap(find.byTooltip('发送'));
        await tester.pump();
        expect(sent!['turn_id'], isNot(stoppedTurn));
        const lateAnswer =
            'data: {"response_type":"complete","data":{"final_content":"迟到的回答"}}\n\n';
        pending.complete(
          http.StreamedResponse(
            Stream.value(utf8.encode(lateAnswer)),
            200,
            headers: {'content-type': 'text/event-stream'},
          ),
        );
        await tester.pump();
        expect(agent.messages, hasLength(1));
        expect(agent.activeMessageId, 'answer');
      }
      // The running answer intentionally keeps its progress animation active.
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(sent?['query'], '帮我整理会议记录');
      expect(sent!.containsKey('agent'), isFalse);
      if (restricted) {
        expect(sent!['mode'], 'smart-reasoning');
        expect(sent!['model']['model_name'], 'DeepSeek');
        expect(sent!.containsKey('reasoning_effort'), isTrue);
        expect(sent!.containsKey('references'), isFalse);
      }
      final controller =
          tester.widget<AgentWorkspace>(find.byType(AgentWorkspace)).controller;
      expect(controller.error, isNull);
      expect(controller.running, isTrue);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expectStable(find.byTooltip('停止任务'));
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.icon is AIComposerAttachmentIcon,
              ),
            )
            .onPressed,
        isNull,
      );
      await screenshot('running');
      await tester.enterText(find.byType(TextField), '请再简短一些');
      await tester.pump();
      expectStable(find.byTooltip('发送指令'));
      await tester.tap(find.byTooltip('发送指令'));
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(steered?['query'], '请再简短一些');
      expect(steered?['delivery'], 'inject');
      expectStable(find.byTooltip('停止任务'));
      expect(find.text('待处理 1 条补充'), findsOneWidget);
      completed = true;
      events.add(
        utf8.encode(
          'data: {"response_type":"complete","data":{"final_content":"会议记录已整理。"}}\n\n',
        ),
      );
      await events.close();
      await tester.pumpAndSettle();
      expectStable(find.byTooltip('发送'));
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == '发送',
              ),
            )
            .onPressed,
        isNull,
      );
      await screenshot('complete');

      controller.running = true;
      controller.changed();
      await tester.pump();
      expectStable(find.byTooltip('停止任务'));
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == '停止任务',
              ),
            )
            .onPressed,
        controller.stop,
      );
      await tester.runAsync(controller.stop);
      await tester.pump();
      expect(controller.error, isNull);
      expect(stopped, true);
      expect(controller.running, false);
      expectStable(find.byTooltip('发送'));
      await tester.pumpWidget(const SizedBox.shrink());
      await AgentController.revokeAll();
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
