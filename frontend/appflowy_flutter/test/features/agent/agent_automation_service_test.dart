import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;
import 'dart:ui' as ui;

import 'package:appflowy/features/agent/presentation/agent_automation_editor.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:appflowy_ui/appflowy_ui.dart';

import 'package:appflowy/features/agent/application/agent_automation_service.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/presentation/agent_automations_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _account = AgentCloudAccount(
  baseUrl: 'https://cloud.example',
  accessToken: 'token',
  userId: '1',
);

http.Response _json(Object value, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(value)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  test('scopes every call to the workspace and parses the payload', () async {
    final seen = <http.Request>[];
    final client = MockClient((request) async {
      seen.add(request);
      if (request.method == 'GET' &&
          request.url.path == '/api/ai/agent/automations/ws') {
        return _json({
          'automations': [
            {
              'id': 'a1',
              'name': '每日汇总',
              'enabled': true,
              'trigger': {'type': 'cron', 'expr': '0 9 * * *'},
            },
          ],
        });
      }
      if (request.url.path.endsWith('/a1/runs')) {
        return _json({
          'runs': [
            {'id': 'r1', 'status': 'succeeded', 'answer': '完成'},
          ],
          'total': 1,
        });
      }
      if (request.url.path.endsWith('/a1/run')) {
        return _json({
          'data': {'id': 'r2', 'status': 'queued'},
        });
      }
      return _json({'error': 'not found'}, 404);
    });
    final service = AgentAutomationService(
      client: client,
      account: () async => _account,
    );

    final items = await service.list('ws');
    expect(items.single.name, '每日汇总');
    expect(seen.first.url.path, '/api/ai/agent/automations/ws');
    expect(seen.first.headers['Authorization'], 'Bearer token');

    final runs = await service.runs('ws', 'a1');
    expect(runs.single.statusLabel, '成功');

    await service.control('ws', 'a1', 'run');
    expect(seen.last.url.path, '/api/ai/agent/automations/ws/a1/run');
  });

  test('surfaces the server message instead of a bare status code', () async {
    final service = AgentAutomationService(
      client: MockClient(
        (_) async => _json({'message': '思考程度无效'}, 400),
      ),
      account: () async => _account,
    );

    expect(
      () => service.list('ws'),
      throwsA(predicate((error) => '$error'.contains('思考程度无效'))),
    );
  });

  testWidgets('opens saved task instructions and run history from the grid',
      (tester) async {
    const instruction = '任务：每天向用户问早安。\n\n'
        '1. 根据 {{now}} 写下日期和星期。\n'
        '2. 写一句简短友好的问候。\n'
        '3. 附上一句提醒，例如喝水或整理今天的计划。\n\n'
        '输出中文，不需要附上执行过程。';
    final updates = <String>[];
    final controls = <String>[];
    var enabled = true;
    var showRuns = false;
    var failRuns = false;
    Map<String, dynamic> record() => {
          'id': 'a1',
          'name': '每天八点打招呼',
          'enabled': enabled,
          'trigger': {
            'type': 'cron',
            'expr': '0 8 * * *',
            'timezone': 'Asia/Hong_Kong',
          },
          'session_mode': 'per_run',
          'next_run_at': '2026-12-01T00:00:00Z',
          'last_run_status': 'succeeded',
        };
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'PUT') {
        updates.add(request.body);
        enabled = (jsonDecode(request.body) as Map)['enabled'] as bool;
        return _json({'automation': record()});
      }
      if (request.method == 'GET' && path.endsWith('/automations/ws')) {
        return _json({
          'automations': [record()]
        });
      }
      if (path.endsWith('/a1')) {
        return _json({
          'automation': {...record(), 'instruction': instruction}
        });
      }
      if (path.endsWith('/a1/runs')) {
        if (failRuns) return _json({'message': '运行记录暂不可用'}, 503);
        return _json({
          'runs': [
            if (showRuns)
              {'id': 'r1', 'status': 'succeeded', 'answer': '早上好！今天记得喝水。'},
          ],
        });
      }
      if (path.endsWith('/validate-trigger')) {
        return _json({
          'next_runs': ['2026-12-01T00:00:00Z']
        });
      }
      controls.add(path.split('/').last);
      if (path.endsWith('/resume')) enabled = true;
      if (path.endsWith('/pause')) enabled = false;
      if (path.endsWith('/run')) showRuns = true;
      return _json({});
    });
    final service = AgentAutomationService(
      client: client,
      account: () async => _account,
    );

    final dark = ValueNotifier(true);
    addTearDown(dark.dispose);
    tester.view.physicalSize = const Size(1104, 694);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final output = Platform.environment['PONY_AUTOMATION_GRID_SCREENSHOTS'];
    if (output != null) {
      await tester.runAsync(() async {
        await (FontLoader('MaterialIcons')
              ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
            .load();
        final font = File('C:/Windows/Fonts/msyh.ttc');
        if (font.existsSync()) {
          await (FontLoader('AutomationGridFont')
                ..addFont(font.readAsBytes().then(ByteData.sublistView)))
              .load();
        }
      });
    }
    final capture = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: capture,
        child: ValueListenableBuilder<bool>(
          valueListenable: dark,
          builder: (_, isDark, __) {
            final font = output == null ? null : 'AutomationGridFont';
            final theme = AppFlowyDefaultTheme();
            final brightness = isDark ? Brightness.dark : Brightness.light;
            return AppFlowyTheme(
              data: isDark
                  ? theme.dark(fontFamily: font)
                  : theme.light(fontFamily: font),
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: ThemeData(
                  brightness: brightness,
                  fontFamily: font,
                  colorScheme: ColorScheme.fromSeed(
                    seedColor: Colors.deepOrange,
                    brightness: brightness,
                  ).copyWith(primary: Colors.deepOrange),
                  hoverColor: Colors.deepOrange,
                ),
                home: AgentAutomationsPage(
                    service: service, workspace: () async => 'ws'),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final task = find.widgetWithText(InkWell, '每天八点打招呼');
    final add = find.widgetWithText(InkWell, '也可以直接在对话里请小马助手创建');
    final taskRect = tester.getRect(task);
    final addRect = tester.getRect(add);
    expect(taskRect.top, addRect.top);
    expect(taskRect.size, addRect.size);
    expect(addRect.left, greaterThan(taskRect.right));
    expect(taskRect.width, lessThanOrEqualTo(340));
    expect(find.text('每天 08:00'), findsOneWidget);
    expect(find.byTooltip('0 8 * * *'), findsOneWidget);
    expect(find.text('成功'), findsOneWidget);

    Color? overlay(WidgetState state) =>
        tester.widget<InkWell>(task).overlayColor?.resolve({state});
    final hover = overlay(WidgetState.hovered);
    expect(hover, isNotNull);
    expect(hover!.a, inInclusiveRange(.01, .08));
    expect((hover.r - hover.b).abs(), lessThan(.12));
    expect(overlay(WidgetState.focused)!.a, greaterThan(hover.a));

    Future<void> screenshot(String name) async {
      if (output == null) return;
      await tester.runAsync(() async {
        final boundary = capture.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await boundary.toImage();
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$output/$name.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }

    await screenshot('dark-rest');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: taskRect.center);
    await tester.pumpAndSettle();
    await screenshot('dark-hover');
    await mouse.removePointer();

    dark.value = false;
    await tester.pumpAndSettle();
    await screenshot('light');
    tester.view.physicalSize = const Size(390, 740);
    await tester.pumpAndSettle();
    expect(
        tester.getTopLeft(add).dy, greaterThan(tester.getBottomLeft(task).dy));
    expect(tester.getSize(add), tester.getSize(task));
    await screenshot('light-narrow');

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    expect(find.text('立即运行'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(updates, hasLength(1));
    final body = jsonDecode(updates.single) as Map;
    expect(body['enabled'], false);
    expect(body['name'], '每天八点打招呼');
    expect(body.containsKey('model'), false);
    tester.view.physicalSize = const Size(1104, 694);
    await tester.pumpAndSettle();
    await tester.tap(task);
    await tester.pumpAndSettle();
    expect(find.text('任务内容'), findsOneWidget);
    expect(find.text('每天 08:00 · Asia/Hong_Kong'), findsOneWidget);
    expect(find.widgetWithText(SelectableText, instruction), findsOneWidget);
    expect(find.text('运行记录'), findsOneWidget);
    expect(find.text('还没有运行记录'), findsOneWidget);

    await tester.tap(find.byTooltip('编辑任务'));
    await tester.pumpAndSettle();
    expect(find.text('编辑自动化'), findsOneWidget);
    expect(find.byType(TextField), findsWidgets);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('恢复'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('暂停'), findsOneWidget);
    await screenshot('detail-light');
    await tester.tap(find.byTooltip('收起任务内容'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SelectableText, instruction), findsNothing);
    await tester.tap(find.byTooltip('展开任务内容'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SelectableText, instruction), findsOneWidget);

    await tester.tap(find.byTooltip('立即运行'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('早上好！今天记得喝水。'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SelectableText, '早上好！今天记得喝水。'), findsOneWidget);
    expect(controls, ['resume', 'run']);
    dark.value = true;
    await tester.pumpAndSettle();
    await screenshot('detail-dark');
    tester.view.physicalSize = const Size(390, 740);
    await tester.pumpAndSettle();
    await screenshot('detail-narrow');

    failRuns = true;
    await tester.tap(find.byTooltip('刷新').last);
    await tester.pumpAndSettle();
    expect(find.text('运行记录加载失败：运行记录暂不可用'), findsOneWidget);
    expect(find.widgetWithText(SelectableText, instruction), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'renders the creation flow, keeps the draft and saves all settings',
      (tester) async {
    if (Platform.environment['PONY_AUTOMATION_SCREENSHOTS'] != null) {
      await tester.runAsync(() async {
        await (FontLoader('MaterialIcons')
              ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
            .load();
        final font = File('C:/Windows/Fonts/msyh.ttc');
        if (font.existsSync()) {
          await (FontLoader('AutomationTestFont')
                ..addFont(
                    Future.value(ByteData.sublistView(font.readAsBytesSync()))))
              .load();
        }
      });
    }
    final visual = Platform.environment['PONY_AUTOMATION_SCREENSHOTS'] != null;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1444, 834);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final saves = <Map<String, dynamic>>[];
    final service = AgentAutomationService(
      client: MockClient((request) async {
        if (request.url.path.endsWith('validate-trigger')) {
          return _json({
            'next_runs': ['2030-12-02T01:00:00Z']
          });
        }
        if (request.method == 'POST') {
          saves.add(Map<String, dynamic>.from(jsonDecode(request.body) as Map));
          return _json({
            'automation': {'id': 'new', ...saves.single}
          });
        }
        return _json({'automations': []});
      }),
      account: () async => _account,
    );
    final boundary = GlobalKey();
    Future<void> capture(String file) async {
      final directory = Platform.environment['PONY_AUTOMATION_SCREENSHOTS'];
      if (directory == null) return;
      await tester.runAsync(() async {
        final render = boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final screen = await render.toImage();
        try {
          final bytes = await screen.toByteData(format: ui.ImageByteFormat.png);
          await File('$directory/$file.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
        } finally {
          screen.dispose();
        }
      });
    }

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: AppFlowyTheme(
          data: AppFlowyDefaultTheme()
              .light(fontFamily: visual ? 'AutomationTestFont' : null),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: visual ? 'AutomationTestFont' : null),
            home: AgentAutomationsPage(
                service: service, workspace: () async => 'ws'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('新建自动化'), findsNWidgets(2));
    await capture('main');
    await tester.tap(find.text('新建自动化').last);
    await tester.pumpAndSettle();
    expect(find.text('用助手创建任务'), findsOneWidget);
    expect(
        tester
            .widget<AFFilledTextButton>(find.byType(AFFilledTextButton))
            .disabled,
        isTrue);
    await capture('assistant');
    await tester.enterText(find.byType(TextField), '汇总项目笔记');
    await tester.tap(find.text('手动配置'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<EditableText>(find.byType(EditableText).at(1))
            .controller
            .text,
        '汇总项目笔记');
    expect(find.text('审批与通知'), findsOneWidget);
    await capture('manual-draft');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    final page = tester.element(find.byType(AgentAutomationsPage));
    final route = showDialog<bool>(
      context: page,
      builder: (_) => AgentAutomationEditor(
        service: service,
        workspace: () async => 'ws',
        models: () async =>
            const [AiProviderConfig(modelName: 'test-model', isInternal: true)],
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.textContaining('下次运行 · 2030-12-0'), findsOneWidget);
    await capture('manual');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(find.text('请填写任务名称'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '项目摘要');
    await tester.enterText(find.byType(TextField).at(1), '汇总项目笔记');
    await tester.tap(find.byType(DropdownButton<AiProviderConfig>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('test-model').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('运行时间').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('工作日 09:00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('执行方式').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('携带上次运行结果'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('审批与通知').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '60');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(await route, true);
    expect(
        saves.single,
        containsPair('trigger', {
          'type': 'cron',
          'expr': '0 9 * * 1-5',
          'timezone': 'Asia/Shanghai',
        }));
    expect(saves.single, containsPair('approval_timeout_minutes', 60));
    expect(saves.single, containsPair('carry_last_result', true));
    expect(saves.single['model'], containsPair('model_name', 'test-model'));
    tester.view.physicalSize = const Size(390, 740);
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建自动化').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动配置'));
    await tester.pumpAndSettle();
    await capture('manual-narrow');
    expect(find.byType(ChoiceChip), findsNWidgets(4));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
