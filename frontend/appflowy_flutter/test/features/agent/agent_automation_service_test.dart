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
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:table_calendar/table_calendar.dart';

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
    expect(runs.items.single.statusLabel, '成功');
    expect(runs.total, 1);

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

  testWidgets('opens the notified task history directly on a phone',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const first = {'id': 'other', 'name': '其他任务'};
    const target = {'id': 'target', 'name': '收到通知的任务'};
    final paths = <String>[];
    final service = AgentAutomationService(
      account: () async => _account,
      client: MockClient((request) async {
        final path = request.url.path;
        paths.add(path);
        return switch (path) {
          '/api/ai/agent/automations/source' => _json({
              'automations': [first, target]
            }),
          '/api/ai/agent/automations/source/target' =>
            _json({'automation': target}),
          '/api/ai/agent/automations/source/target/runs' => _json({
              'runs': [
                {'id': 'r1', 'status': 'succeeded', 'answer': '今日汇总已生成'},
              ],
              'total': 1,
            }),
          _ => _json({}, 404),
        };
      }),
    );

    Widget pageFor(String id) => AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: MaterialApp(
            home: AgentAutomationsPage(
              key: ValueKey(id),
              service: service,
              workspace: () async => 'source',
              initialAutomationId: id,
            ),
          ),
        );

    await tester.pumpWidget(pageFor('target'));
    await tester.pumpAndSettle();
    expect(find.text('收到通知的任务'), findsOneWidget);
    expect(find.textContaining('运行记录', findRichText: true), findsOneWidget);
    expect(find.text('今日汇总已生成'), findsOneWidget);
    expect(find.text('其他任务'), findsNothing);
    expect(paths, contains('/api/ai/agent/automations/source/target/runs'));
    await tester.tap(find.text('今日汇总已生成'));
    await tester.pumpAndSettle();
    expect(find.text('运行结果'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();

    paths.clear();
    await tester.pumpWidget(pageFor('deleted'));
    await tester.pumpAndSettle();
    expect(find.text('此自动化已不存在或你无权查看。'), findsOneWidget);
    expect(paths, ['/api/ai/agent/automations/source']);
  });

  testWidgets('shows automation list and details with long data at both widths',
      (tester) async {
    const paragraph = '每周生成一份知识库周报，汇总本周知识库新增文档、修改内容、问题反馈、'
        '知识缺口、待优化事项、梳理入库质量情况、标注风险点与后续优化建议，输出清晰可读的周报文本';
    final instruction = paragraph * 2;
    final fullError =
        'LLM call failed: create chat completion stream: API request failed with status 402: ' *
            5;
    const result = '''早上好！今天是 **2026 年 12 月 5 日**，这是本周的知识库摘要。

## 本周重点

| 日期 | 内容 |
| --- | --- |
| 12 月 3 日 | **产品设计**：整理桌面端与移动端的交互反馈，补充笔记详情页的设计方案。 |
| 12 月 4 日 | **研发进展**：完成自动化的端到端验证。 |

### 下周计划

1. 确认新版发布计划。
2. 汇总测试反馈。''';
    final longTitle = '需要在狭窄列表中截断的超长标题' * 8;
    final controls = <String>[];
    final updates = <Map<String, dynamic>>[];
    var enabled = true;
    var firstEnabled = true;
    var failRuns = false;
    Map<String, dynamic> record(String id, String name,
            {bool active = false, int failures = 0, bool next = true}) =>
        {
          'id': id,
          'name': name,
          'enabled': active,
          'trigger': {
            'type': 'cron',
            'expr': id == 'a2' ? '0 9 * * *' : '0 8 * * *',
            'timezone': 'Asia/Shanghai',
          },
          'session_mode': 'per_run',
          if (next) 'next_run_at': '2026-12-09T08:00:00',
          'last_run_status': 'failed',
          'consecutive_failures': failures,
        };
    Map<String, dynamic> second() => record('a2', '每日知识库周报', active: !enabled);
    const hourly = {
      'id': 'a4',
      'name': '每日历史今天问候',
      'enabled': false,
      'trigger': {'type': 'cron', 'expr': '30 * * * *', 'timezone': 'Asia/Shanghai'},
    };
    final previewTriggers = <dynamic>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'PUT' && path.endsWith('/a1')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        updates.add(body);
        firstEnabled = body['enabled'] as bool;
        return _json({
          'automation': record('a1', '小马知识库', active: firstEnabled, failures: 3)
        });
      }
      if (request.method == 'GET' && path.endsWith('/automations/ws')) {
        return _json({
          'automations': [
            record('a1', '小马知识库', active: firstEnabled, failures: 3),
            second(),
            {
              ...record('a3', longTitle, next: false),
              'trigger': {'type': 'once', 'at': '2026-12-31T14:53:00'},
              'last_run_status': 'succeeded',
            },
            hourly,
            for (final (id, name, expr) in [
              ('a5', '每月汇总', '0 9 10 * *'),
              ('a6', '读书提醒', '30 8 * * 0,1,3'),
            ])
              {
                ...record(id, name),
                'next_run_at': id == 'a5'
                    ? '2027-01-10T09:00:00'
                    : '2026-12-30T08:30:00',
                'trigger': {'type': 'cron', 'expr': expr},
                'last_run_status': 'succeeded',
              },
          ]
        });
      }
      if (path.endsWith('/a4')) return _json({'automation': hourly});
      if (path.endsWith('/a1') ||
          path.endsWith('/a2') ||
          path.endsWith('/a3')) {
        final entry = path.endsWith('/a2')
            ? second()
            : path.endsWith('/a1')
                ? record('a1', '小马知识库', active: firstEnabled, failures: 3)
                : record('a3', longTitle);
        return _json({
          'automation': {...entry, 'instruction': instruction}
        });
      }
      if (path.endsWith('/runs')) {
        if (failRuns) return _json({'message': '运行记录暂不可用'}, 503);
        final includeHistory = path.endsWith('/a2/runs');
        return _json({
          'total': includeHistory ? 15 : 0,
          'runs': [
            if (includeHistory) ...[
              for (var i = 0; i < 2; i++)
                {
                  'id': 'failed-$i',
                  'status': 'failed',
                  'error': fullError,
                  'started_at': '2026-12-08T18:36:00',
                  'finished_at': '2026-12-08T18:36:01',
                  'trigger_kind': i == 0 ? 'manual' : 'schedule',
                },
              {
                'id': 'r1',
                'status': 'succeeded',
                'answer': result,
                'started_at': '2026-12-05T08:00:00',
                'finished_at': '2026-12-05T08:00:14',
                'trigger_kind': 'schedule',
              },
            ],
          ],
        });
      }
      if (path.endsWith('/validate-trigger')) {
        previewTriggers.add(jsonDecode(request.body)['trigger']);
        return _json({
          'next_runs': ['2026-12-29T14:30:00', '2026-12-29T15:30:00']
        });
      }
      controls.add(path.split('/').last);
      if (path.endsWith('/resume')) enabled = false;
      if (path.endsWith('/pause')) enabled = true;
      return _json({});
    });
    final service = AgentAutomationService(
      client: client,
      account: () async => _account,
    );

    final dark = ValueNotifier(true);
    addTearDown(dark.dispose);
    tester.view.physicalSize = const Size(1079, 1008);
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

    final firstCard = find.widgetWithText(InkWell, '小马知识库');
    expect(find.text('连续 3 次运行失败'), findsOneWidget);
    expect(find.descendant(of: firstCard, matching: find.text('失败')), findsNothing);
    expect(find.widgetWithText(InkWell, '每日知识库周报'), findsOneWidget);
    expect(find.descendant(
      of: find.widgetWithText(InkWell, '每日知识库周报'),
      matching: find.text('失败'),
    ), findsOneWidget);
    expect(find.text('下次 2026/12/9 08:00'), findsNWidgets(2));
    expect(find.text('仅一次'), findsOneWidget);
    expect(find.text('下次 2026/12/31 14:53'), findsOneWidget);
    expect(find.text('每天 08:00'), findsWidgets);
    expect(find.text('执行内容'), findsOneWidget);

    Color? overlay(WidgetState state) =>
        tester.widget<InkWell>(firstCard).overlayColor?.resolve({state});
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

    final hourlyCard = find.widgetWithText(InkWell, '每日历史今天问候');
    for (final label in ['每小时半点', '下次 2026/12/29 14:30', '已暂停']) {
      expect(find.descendant(of: hourlyCard, matching: find.text(label)),
          findsOneWidget);
    }
    expect(find.text('每月 10 日 09:00'), findsOneWidget);
    expect(find.text('每周一、三、日 08:30'), findsOneWidget);
    await screenshot('dark-rest');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(firstCard));
    await tester.pumpAndSettle();
    await screenshot('dark-hover');
    await mouse.removePointer();
    dark.value = false;
    await tester.pumpAndSettle();

    await tester.tap(hourlyCard);
    await tester.pumpAndSettle();
    expect(find.text('每小时半点 · 亚洲/上海'), findsOneWidget);
    expect(find.text('下次运行 2026-12-29 14:30'), findsOneWidget);
    expect(previewTriggers, [hourly['trigger']]);

    final search = find.byType(TextField);
    await tester.enterText(search, '周报');
    await tester.pumpAndSettle();
    expect(firstCard, findsNothing);
    final report = find.widgetWithText(InkWell, '每日知识库周报');
    await tester.tap(report);
    await tester.pumpAndSettle();
    expect(find.text('每天 09:00 · 亚洲/上海'), findsOneWidget);
    expect(find.text('运行记录  15', findRichText: true), findsOneWidget);
    expect(find.text('手动 · 1 秒'), findsOneWidget);
    expect(find.text('按计划 · 14 秒'), findsOneWidget);
    expect(tester.getTopLeft(find.text('执行内容')).dx,
        greaterThan(tester.getBottomRight(report).dx));
    expect(find.textContaining('任务'), findsNothing);
    await tester.enterText(search, '');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await screenshot('detail-light');
    final menu = find.byKey(const ValueKey('automation-card-menu'));
    await tester.tap(find.byTooltip('更多').at(1));
    await tester.pumpAndSettle();
    final runItem = find.descendant(of: menu, matching: find.text('立即运行'));
    final editItem = find.descendant(of: menu, matching: find.text('编辑'));
    final deleteItem = find.descendant(of: menu, matching: find.text('删除'));
    expect(runItem, findsOneWidget);
    expect(editItem, findsOneWidget);
    expect(deleteItem, findsOneWidget);
    expect(find.descendant(of: menu, matching: find.byType(AFMenuItem)),
        findsNWidgets(3));
    expect(tester.getTopLeft(runItem).dy,
        lessThan(tester.getTopLeft(editItem).dy));
    expect(tester.getTopLeft(editItem).dy,
        lessThan(tester.getTopLeft(deleteItem).dy));
    await screenshot('automation-menu-light');
    await tester.tap(deleteItem);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(find.text('删除自动化'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('更多').at(1));
    await tester.pumpAndSettle();
    await tester.tap(editItem);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(find.text('编辑自动化'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('更多').at(1));
    await tester.pumpAndSettle();
    await tester.tap(runItem);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(controls, ['run']);
    controls.clear();

    await tester.tap(find.byTooltip('编辑自动化'));
    await tester.pumpAndSettle();
    expect(find.text('编辑自动化'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('恢复'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('暂停'), findsOneWidget);
    await tester.tap(find.byTooltip('立即运行'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(fullError).first);
    await tester.pumpAndSettle();
    expect(find.text('运行结果'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(SelectionArea), matching: find.text(fullError)),
        findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(controls, ['resume', 'run']);
    final preview = find.textContaining('早上好！今天是 2026 年');
    await tester.ensureVisible(preview);
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(find.byType(Table), findsOneWidget);
    expect(find.text('本周重点', findRichText: true), findsOneWidget);
    await screenshot('result-light');
    String? clipboard;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    await tester.tap(find.byTooltip('复制结果'));
    await tester.pump();
    expect(clipboard, result);
    expect(find.byTooltip('已复制'), findsOneWidget);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    await tester.pump(const Duration(seconds: 2));
    dark.value = true;
    tester.view.physicalSize = const Size(390, 600);
    await tester.pumpAndSettle();
    await screenshot('result-dark-narrow');
    await tester.drag(find.byType(Table), const Offset(0, -350));
    await tester.pumpAndSettle();
    expect(find.text('运行结果').hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(1079, 1008);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();

    dark.value = true;
    await tester.pumpAndSettle();
    await screenshot('detail-dark');
    tester.view.physicalSize = const Size(390, 740);
    await tester.pumpAndSettle();
    expect(search, findsNothing);
    await screenshot('detail-narrow');
    expect(find.widgetWithText(SelectableText, instruction), findsNothing);
    await tester.tap(find.byTooltip('展开执行内容'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SelectableText, instruction), findsOneWidget);
    await tester.tap(find.byTooltip('收起执行内容'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SelectableText, instruction), findsNothing);

    failRuns = true;
    await tester.tap(find.byTooltip('刷新运行记录'));
    await tester.pumpAndSettle();
    expect(find.text('运行记录加载失败：运行记录暂不可用'), findsOneWidget);
    await tester.tap(find.byType(AFBackButton));
    await tester.pumpAndSettle();
    expect(search, findsOneWidget);
    await tester.tap(find.byTooltip('停用自动化').first);
    await tester.pumpAndSettle();
    expect(updates.single, containsPair('enabled', false));
    expect(updates.single, containsPair('name', '小马知识库'));
    expect(updates.single.containsKey('model'), false);
    await tester.tap(find.byTooltip('更多').first);
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);
    expect(tester.getRect(menu).right, lessThanOrEqualTo(390));
    await screenshot('automation-menu-narrow');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    await tester.tap(find.byTooltip('更多').first);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(4, 700));
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    await tester.enterText(search, '超长标题');
    await tester.pumpAndSettle();
    final longText = tester.widget<Text>(find.text(longTitle));
    expect(longText.maxLines, 1);
    expect(longText.overflow, TextOverflow.ellipsis);
    await screenshot('list-narrow');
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
    tester.view.physicalSize = const Size(1440, 983);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final saves = <Map<String, dynamic>>[];
    final previews = <Map<String, dynamic>>[];
    final service = AgentAutomationService(
      client: MockClient((request) async {
        if (request.url.path.endsWith('validate-trigger')) {
          previews.add(Map<String, dynamic>.from(
              jsonDecode(request.body)['trigger'] as Map));
          return _json({
            'next_runs': [
              '2030-12-02T01:00:00Z',
              '2030-12-03T01:00:00Z',
              '2030-12-04T01:00:00Z'
            ]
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
    expect(find.text('用助手创建'), findsOneWidget);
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
    expect(find.text('请填写名称'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '项目摘要');
    await tester.enterText(find.byType(TextField).at(1), '汇总项目笔记');
    final modelSelect = find.byKey(const ValueKey('automation-model-select'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(modelSelect));
    await tester.pumpAndSettle();
    await capture('model-hover');
    await tester.tap(modelSelect);
    await tester.pumpAndSettle();
    await capture('model-menu');
    await mouse.moveTo(tester.getCenter(find.text('test-model')));
    await tester.pumpAndSettle();
    await capture('model-menu-hover');
    await mouse.removePointer();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('test-model'), findsNothing);
    await tester.tap(modelSelect);
    await tester.pumpAndSettle();
    await tester.tap(find.text('test-model').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('运行时间').first);
    await tester.pumpAndSettle();
    Future<void> settledSchedule() async {
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
    }

    await capture('daily');
    final timePanel = find.byKey(const ValueKey('automation-time-panel'));
    final hourInput = find.byKey(const ValueKey('automation-time-小时'));
    final minuteInput = find.byKey(const ValueKey('automation-time-分钟'));
    await tester.tap(find.text('09:00'));
    await tester.pumpAndSettle();
    expect(timePanel, findsOneWidget);
    expect(tester.widget<TextField>(hourInput).controller!.text, '09');
    expect(tester.widget<TextField>(minuteInput).controller!.text, '00');
    await capture('time-desktop');
    await tester.tap(find.byKey(const ValueKey('automation-time-小时-10')));
    await tester.tap(find.byKey(const ValueKey('automation-time-分钟-3')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(hourInput).controller!.text, '10');
    expect(tester.widget<TextField>(minuteInput).controller!.text, '03');
    expect(find.text('10:03'), findsOneWidget);
    await tester.tap(find.descendant(of: timePanel, matching: find.text('确定')));
    await settledSchedule();
    expect(timePanel, findsNothing);
    expect(previews.last['expr'], '3 10 * * *');
    await tester.tap(find.text('10:03'));
    await tester.pumpAndSettle();
    await tester.enterText(hourInput, '24');
    await tester.pumpAndSettle();
    expect(find.text('请输入有效时间'), findsOneWidget);
    expect(
        tester
            .widget<AFFilledTextButton>(find.descendant(
                of: timePanel, matching: find.byType(AFFilledTextButton)))
            .disabled,
        isTrue);
    await tester.enterText(hourInput, '09');
    await tester.enterText(minuteInput, '00');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settledSchedule();
    expect(previews.last['expr'], '0 9 * * *');
    await tester.tap(find.text('09:00'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('automation-time-小时-10')));
    await tester.tap(find.descendant(of: timePanel, matching: find.text('取消')));
    await tester.pumpAndSettle();
    expect(timePanel, findsNothing);
    expect(find.text('09:00'), findsOneWidget);
    await tester.tap(find.text('09:00'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(timePanel, findsNothing);
    expect(find.text('运行时间'), findsWidgets);

    await tester.tap(find.text('每周'));
    await tester.pumpAndSettle();
    await settledSchedule();
    await capture('weekly');
    await tester.tap(find.text('周三'));
    await settledSchedule();
    expect(previews.last['expr'], '0 9 * * 1,3');
    await tester.tap(find.text('周日'));
    await settledSchedule();
    expect(previews.last['expr'], '0 9 * * 0,1,3');

    await tester.tap(find.text('每月'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '10');
    await settledSchedule();
    expect(previews.last['expr'], '0 9 10 * *');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await capture('monthly');

    await tester.tap(find.text('每小时'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '15');
    await settledSchedule();
    expect(previews.last['expr'], '15 * * * *');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await capture('hourly');

    await tester.tap(find.text('仅一次'));
    await tester.pumpAndSettle();
    expect(find.text('选择日期和时间'), findsOneWidget);
    await capture('once');
    final onceField = find.text('选择日期和时间');
    await tester.tap(onceField);
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsNothing);
    expect(tester.getRect(timePanel).top,
        greaterThan(tester.getRect(onceField).bottom));
    await capture('once-calendar');
    await tester.tap(find.byTooltip('下个月'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(timePanel, findsNothing);
    expect(onceField, findsOneWidget);
    await tester.tap(onceField);
    await tester.pumpAndSettle();
    final next = DateUtils.addMonthsToMonthDate(
        DateTime.now().add(const Duration(hours: 1)), 1);
    await tester.tap(find.byTooltip('下个月'));
    await tester.pumpAndSettle();
    final calendar = find.byType(TableCalendar<void>);
    for (final day in ['19', '20', '21', '22', '23', '24', '25', '15']) {
      await tester.tap(find.descendant(of: calendar, matching: find.text(day)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byType(ErrorWidget), findsNothing);
    }
    expect(find.textContaining('-15 '), findsWidgets);
    await capture('date-transition');
    await tester.pumpAndSettle();
    await tester.enterText(hourInput, '10');
    await tester.enterText(minuteInput, '30');
    await tester.pumpAndSettle();
    final selected = find.textContaining('-15 10:30');
    expect(selected, findsOneWidget);
    await capture('date-preview');
    await tester.tap(find.descendant(of: timePanel, matching: find.text('确定')));
    await settledSchedule();
    expect(timePanel, findsNothing);
    expect(previews.last['at'],
        DateTime(next.year, next.month, 15, 10, 30).toUtc().toIso8601String());

    await tester.tap(selected.first);
    await tester.pumpAndSettle();
    await tester
        .tap(find.descendant(of: calendar, matching: find.text('28')).last);
    await tester.pumpAndSettle();
    expect(find.textContaining('-28 10:30'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.textContaining('-28 10:30'), findsNothing);
    expect(selected, findsWidgets);
    await tester.tap(find.text('自定义 cron'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0 12 * * 1-5');
    await settledSchedule();
    expect(previews.last['expr'], '0 12 * * 1-5');
    await tester.enterText(find.byType(TextField), '');
    await settledSchedule();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await capture('custom');

    await tester.tap(find.text('工作日'));
    await settledSchedule();
    await tester.tap(find.text('执行方式').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CupertinoSwitch));
    await tester.ensureVisible(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '30');
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.fling(
        find.ancestor(
          of: find.text('执行权限'),
          matching: find.byType(ListView),
        ),
        const Offset(0, 400),
        1200);
    await capture('execution');
    await tester.tap(find.text('审批与通知').first);
    await tester.pumpAndSettle();
    final successSwitch = find.byType(CupertinoSwitch);
    expect(tester.widget<CupertinoSwitch>(successSwitch).value, isTrue);
    await tester.tap(successSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<CupertinoSwitch>(successSwitch).value, isFalse);
    await tester.enterText(find.byType(TextField), '59');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('增加审批等待时间'));
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await capture('approval');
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
    expect(saves.single, containsPair('notify_on_success', false));
    expect(saves.single, containsPair('carry_last_result', true));
    expect(saves.single['limits'], {'max_duration_minutes': 30});
    expect(saves.single['model'], containsPair('model_name', 'test-model'));
    tester.view.physicalSize = const Size(390, 740);
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建自动化').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('手动配置'));
    await tester.pumpAndSettle();
    await capture('manual-narrow');
    await tester.tap(find.text('运行时间'));
    await tester.pumpAndSettle();
    await settledSchedule();
    await tester.ensureVisible(find.text('09:00'));
    await tester.tap(find.text('09:00'));
    await tester.pumpAndSettle();
    expect(timePanel, findsOneWidget);
    expect(tester.getRect(timePanel).left, greaterThanOrEqualTo(0));
    expect(tester.getRect(timePanel).right, lessThanOrEqualTo(390));
    await capture('time-narrow');
    await tester.tap(find.descendant(of: timePanel, matching: find.text('取消')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('基本信息'));
    await tester.pumpAndSettle();
    expect(find.text('基本信息'), findsWidgets);
    expect(find.text('运行时间'), findsOneWidget);
    expect(find.text('执行方式'), findsOneWidget);
    expect(find.text('审批与通知'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
