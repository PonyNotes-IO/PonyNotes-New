import 'dart:async';

import 'package:appflowy/features/agent/presentation/agent_automation_plugin.dart';
import 'package:appflowy/features/agent/presentation/agent_automations_page.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/user/application/reminder/reminder_bloc.dart';
import 'package:appflowy/workspace/application/home/home_setting_bloc.dart';
import 'package:appflowy/workspace/application/settings/appearance/appearance_cubit.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_automation_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/workspace/workspace_notifier.dart';
import 'package:appflowy/workspace/presentation/notifications/widgets/notification_item_v2.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:mocktail/mocktail.dart';

class _MockReminderBloc extends MockBloc<ReminderEvent, ReminderState>
    implements ReminderBloc {}

class _MockHomeSettingBloc extends MockBloc<HomeSettingEvent, HomeSettingState>
    implements HomeSettingBloc {}

class _MockAppearanceCubit extends MockCubit<AppearanceSettingsState>
    implements AppearanceSettingsCubit {}

class _MockAppearanceState extends Mock implements AppearanceSettingsState {}

class _TestTabsBloc extends Mock implements TabsBloc {
  TabsState _state = TabsState();
  final changes = StreamController<TabsState>.broadcast();

  @override
  TabsState get state => _state;

  @override
  Stream<TabsState> get stream => changes.stream;

  @override
  void add(TabsEvent event) {
    event.maybeWhen(
      openPlugin: (plugin, _, __) {
        _state = state.openPlugin(plugin: plugin, setLatest: false);
        changes.add(_state);
      },
      orElse: () => fail('Unexpected tab event: $event'),
    );
  }
}

void main() {
  late _MockReminderBloc reminderBloc;
  late _MockHomeSettingBloc homeSettingBloc;
  late _MockAppearanceCubit appearanceCubit;

  setUpAll(() {
    registerFallbackValue(const ReminderEvent.refresh());
    registerFallbackValue(const HomeSettingEvent.initial());
  });

  setUp(() {
    openWorkspaceNotifier.value = null;
    reminderBloc = _MockReminderBloc();
    homeSettingBloc = _MockHomeSettingBloc();
    appearanceCubit = _MockAppearanceCubit();
    final appearance = _MockAppearanceState();
    when(() => appearanceCubit.state).thenReturn(appearance);
    when(() => appearance.dateFormat).thenReturn(UserDateFormatPB.ISO);
    when(() => appearance.timeFormat)
        .thenReturn(UserTimeFormatPB.TwentyFourHour);
  });

  tearDown(() {
    openWorkspaceNotifier.value = null;
  });

  Future<void> tapNotification(
    WidgetTester tester, {
    bool isRead = false,
    String workspaceId = 'target-workspace',
    bool isArchived = false,
    String type = 'workspace_joined_via_code',
    String payload = '{}',
    _TestTabsBloc? tabs,
  }) async {
    final title = type == 'automation.succeeded' ? '自动化运行成功' : '成功加入工作区';
    final reminder = ReminderPB(
      id: 'joined-notification',
      objectId: workspaceId,
      title: title,
      message: '你已通过邀请链接成功加入工作区',
      scheduledAt: Int64(DateTime.now().millisecondsSinceEpoch ~/ 1000),
      isRead: isRead,
      meta: {
        'cloud_notification_type': type,
        'payload': payload,
        if (isArchived) 'is_archived': 'true',
      },
    );
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ReminderBloc>.value(value: reminderBloc),
          BlocProvider<HomeSettingBloc>.value(value: homeSettingBloc),
          BlocProvider<AppearanceSettingsCubit>.value(value: appearanceCubit),
          if (tabs != null) BlocProvider<TabsBloc>.value(value: tabs),
        ],
        child: MaterialApp(
          builder: (_, child) => AppFlowyTheme(
            data: AppFlowyDefaultTheme().light(),
            child: child!,
          ),
          home: Material(
            child: Row(
              children: [
                SizedBox(
                  width: 320,
                  child: Column(
                    children: [
                      if (tabs != null) const SidebarAutomationButton(),
                      NotificationItemV2(tabType: null, reminder: reminder),
                    ],
                  ),
                ),
                if (tabs != null)
                  Expanded(
                    child: BlocBuilder<TabsBloc, TabsState>(
                      builder: (_, state) =>
                          state.currentPageManager.stackWidget(
                        userProfile: UserProfilePB(),
                        onDeleted: (_, __) {},
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
  }

  testWidgets('点击未读加入通知跳转来源工作区并标记已读', (tester) async {
    await tapNotification(tester);

    expect(openWorkspaceNotifier.value?.workspaceId, 'target-workspace');
    final event = verify(() => reminderBloc.add(captureAny())).captured.single
        as ReminderEvent;
    final update = event.mapOrNull(update: (event) => event.update);
    expect(update?.id, 'joined-notification');
    expect(update?.isRead, isTrue);
    verify(
      () => homeSettingBloc.add(
        const HomeSettingEvent.collapseNotificationPanel(),
      ),
    ).called(1);
  });

  testWidgets('已读和已归档通知仍可跳转且不重复更新已读', (tester) async {
    await tapNotification(tester, isRead: true, isArchived: true);

    expect(openWorkspaceNotifier.value?.workspaceId, 'target-workspace');
    verifyNever(() => reminderBloc.add(any()));
  });

  testWidgets('没有来源工作区的系统通知只标记已读', (tester) async {
    await tapNotification(tester, workspaceId: '');

    expect(openWorkspaceNotifier.value, isNull);
    verify(() => reminderBloc.add(any())).called(1);
    verifyNever(() => homeSettingBloc.add(any()));
  });

  testWidgets('桌面完成通知选中侧边栏自动化，并复用同一页面定位下一条任务', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    getIt.registerSingleton<PluginSandbox>(PluginSandbox());
    getIt.registerSingleton<FToast>(FToast());
    addTearDown(() => getIt.unregister<PluginSandbox>());
    addTearDown(() => getIt.unregister<FToast>());
    registerPlugin(builder: AgentAutomationPluginBuilder());
    final tabs = _TestTabsBloc();
    addTearDown(() async {
      await tabs.changes.close();
      tabs.state.dispose();
    });

    await tapNotification(
      tester,
      type: 'automation.succeeded',
      payload: '{"automation_id":"automation-2"}',
      tabs: tabs,
    );

    final page = tester.widget<AgentAutomationsPage>(
      find.byType(AgentAutomationsPage),
    );
    expect(page.embedded, isTrue);
    expect(page.initialAutomationId, 'automation-2');
    expect(await page.workspace!(), 'target-workspace');
    final plugin = tabs.state.currentPageManager.plugin;
    expect(plugin.pluginType, PluginType.agentAutomations);
    expect(tabs.state.pages, 1);
    expect(
      find.descendant(
        of: find.byType(SidebarAutomationButton),
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
      ),
      findsOneWidget,
    );
    expect(
      Navigator.of(tester.element(find.byType(AgentAutomationsPage))).canPop(),
      isFalse,
    );
    expect(openWorkspaceNotifier.value, isNull);
    final event = verify(() => reminderBloc.add(captureAny())).captured.single
        as ReminderEvent;
    expect(event.mapOrNull(update: (event) => event.update.isRead), isTrue);
    verify(
      () => homeSettingBloc.add(
        const HomeSettingEvent.collapseNotificationPanel(),
      ),
    ).called(1);

    await tapNotification(
      tester,
      type: 'automation.succeeded',
      payload: '{"automation_id":"automation-3"}',
      tabs: tabs,
    );
    expect(tabs.state.currentPageManager.plugin, same(plugin));
    expect(
      tester
          .widget<AgentAutomationsPage>(find.byType(AgentAutomationsPage))
          .initialAutomationId,
      'automation-3',
    );

    await tester.tap(
      find.descendant(
        of: find.byType(SidebarAutomationButton),
        matching: find.text('自动化'),
      ),
    );
    await tester.pump();
    final sidebarPage = tester.widget<AgentAutomationsPage>(
      find.byType(AgentAutomationsPage),
    );
    expect(sidebarPage.initialAutomationId, isNull);
    expect(sidebarPage.workspace, isNull);
    expect(tabs.state.currentPageManager.plugin, same(plugin));
  });

  testWidgets('自动化通知的无效载荷仍走工作区入口', (tester) async {
    await tapNotification(tester, type: 'automation.succeeded', payload: '{');

    expect(find.byType(AgentAutomationsPage), findsNothing);
    expect(openWorkspaceNotifier.value?.workspaceId, 'target-workspace');
  });
}
