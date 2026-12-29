import 'dart:async';
import 'dart:convert';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/database/calendar/presentation/widgets/calendar_content_widget.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/permission/permission_checker.dart';
import 'package:appflowy/plugins/database/tab_bar/tab_bar_view.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/user_profile.pb.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:appflowy/workspace/presentation/home/full_window_controller.dart';
import 'package:appflowy/workspace/presentation/widgets/date_picker/widgets/date_picker.dart';
import 'package:flowy_infra_ui/style_widget/text.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:appflowy_popover/appflowy_popover.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/workspace/application/workspace/workspace_service.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy/plugins/document/document_page.dart';
import 'package:appflowy/workspace/application/view_info/view_info_bloc.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/provider.dart';
import 'package:appflowy_backend/log.dart';
import 'package:flowy_infra/uuid.dart';
import 'package:universal_platform/universal_platform.dart';
import '../../../features/page_access_level/logic/page_access_level_bloc.dart';
import '../../../features/workspace/logic/workspace_bloc.dart';
import '../../../generated/locale_keys.g.dart';
import '../../../workspace/application/sidebar/folder/folder_bloc.dart';
import '../../../workspace/application/home/home_setting_bloc.dart';
import '../../../workspace/application/sidebar/space/space_bloc.dart';
import '../../../workspace/application/view/view_ext.dart';
import '../../../workspace/application/view/view_listener.dart';
import '../../../workspace/presentation/home/home_sizes.dart';
import '../../../workspace/presentation/home/menu/menu_shared_state.dart';
import '../../../workspace/presentation/widgets/favorite_button.dart';
import '../../../workspace/presentation/widgets/more_view_actions/more_view_actions.dart';
import '../../../workspace/presentation/widgets/dialogs.dart';
import '../../../workspace/presentation/widgets/tab_bar_item.dart';
import '../../../plugins/shared/share/share_button.dart';
import 'presentation/new_event_page.dart';
import 'presentation/edit_event_page.dart';
import 'presentation/calendar_grid_view.dart';
import 'presentation/event_detail_panel.dart';

import 'models/schedule_model.dart';
import 'application/calendar_content_cubit.dart';
import 'application/calendar_unsaved_guard.dart';

const double _calendarSidebarExpandedWidth = 300;
const double _calendarSidebarCollapsedWidth = 60;
// Calendar day bubbles should match the dark search-field surface.
// 日历日期圆点底色在暗色模式下对齐搜索框底色。
const Color _calendarDarkDayBackgroundColor = Color(0xFF2C2C2C);

// 添加日历事件类
class CalendarEvent {
  final String id;
  final DateTime date;
  final String title;
  final String description;
  final TimeOfDay startTime;
  final TimeOfDay endTime;
  final bool isAllDay;
  final bool isImportant;
  final String calendar;

  CalendarEvent({
    required this.id,
    required this.date,
    required this.title,
    required this.description,
    required this.startTime,
    required this.endTime,
    required this.isAllDay,
    required this.isImportant,
    required this.calendar,
  });
}

class CalendarPluginBuilder extends PluginBuilder {
  @override
  Plugin build(dynamic data) {
    if (data is ViewPB) {
      return DatabaseTabBarViewPlugin(pluginType: pluginType, view: data);
    } else if (data is CalendarPluginData) {
      // 支持传递 CalendarPluginData 来打开指定日期的新建日程页面
      return CalendarMainPlugin(pluginData: data);
    } else {
      // 支持无data时返回主日历页面
      return CalendarMainPlugin();
    }
  }

  @override
  String get menuName => "日历";

  @override
  FlowySvgData get icon => FlowySvgs.icon_calendar_m;

  @override
  PluginType get pluginType => PluginType.calendar;

  @override
  ViewLayoutPB get layoutType => ViewLayoutPB.Calendar;
}

/// 日历插件数据，可包含初始日期
class CalendarPluginData {
  final DateTime? initialDate;
  final bool openNewEvent;

  CalendarPluginData({
    this.initialDate,
    this.openNewEvent = false,
  });
}

// 新增主日历插件
class CalendarMainPlugin extends Plugin {
  CalendarMainPlugin({this.pluginData});

  final CalendarPluginData? pluginData;

  late ViewPB _defaultView;
  late ViewInfoBloc _viewInfoBloc;
  late PageAccessLevelBloc _pageAccessLevelBloc;
  final ValueNotifier<ViewPB?> _selectedViewNotifier =
      ValueNotifier<ViewPB?>(null);
  late CalendarMainWidgetBuilder _widgetBuilder;

  @override
  PluginType get pluginType => PluginType.calendar;

  @override
  void init() {
    super.init();
    // 创建一个默认的日历视图
    _defaultView = ViewPB(
      id: fixedUuid(12345, UuidType.privateSpace),
      name: '日历',
      layout: ViewLayoutPB.Calendar,
    );

    // 初始化blocs
    _viewInfoBloc = ViewInfoBloc(view: _defaultView)
      ..add(const ViewInfoEvent.started());
    _pageAccessLevelBloc = PageAccessLevelBloc(view: _defaultView)
      ..add(const PageAccessLevelEvent.initial());

    // 初始化widgetBuilder实例
    _widgetBuilder = CalendarMainWidgetBuilder(
      viewInfoBloc: _viewInfoBloc,
      pageAccessLevelBloc: _pageAccessLevelBloc,
      selectedViewNotifier: _selectedViewNotifier,
      pluginData: pluginData,
    );
  }

  @override
  PluginWidgetBuilder get widgetBuilder => _widgetBuilder;

  @override
  PluginId get id =>
      fixedUuid(12345, UuidType.privateSpace); // 使用与ScheduleModel相同的固定ID

  @override
  void dispose() {
    _viewInfoBloc.close();
    _pageAccessLevelBloc.close();
    _selectedViewNotifier.dispose();
    super.dispose();
  }
}

class CalendarMainWidgetBuilder extends PluginWidgetBuilder {
  CalendarMainWidgetBuilder({
    required this.viewInfoBloc,
    required this.pageAccessLevelBloc,
    required this.selectedViewNotifier,
    this.pluginData,
  });

  final ViewInfoBloc viewInfoBloc;
  final PageAccessLevelBloc pageAccessLevelBloc;
  final ValueNotifier<ViewPB?> selectedViewNotifier;
  final CalendarPluginData? pluginData;
  final GlobalKey<_CalendarMainPanelState> _panelKey =
      GlobalKey<_CalendarMainPanelState>();
  final ValueNotifier<bool> sidebarExpandedNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<int> topTabsLeadingRevision = ValueNotifier<int>(0);

  // 状态变量：跟踪是否正在查看日程视图
  final ValueNotifier<bool> _isViewingSchedule = ValueNotifier<bool>(false);

  // 设置是否正在查看日程视图
  void setIsViewingSchedule(bool value) {
    // 使用 Future.microtask 延迟更新，避免在构建过程中触发重建
    Future.microtask(() {
      _isViewingSchedule.value = value;
    });
  }

  @override
  String? get viewName => '日历'; // 显示标题

  @override
  Widget get leftBarItem => const FlowyText.medium('日历'); // 显示左侧标题

  @override
  Widget? get rightBarItem => null;

  @override
  double get topTabsLeadingWidth => 0;

  @override
  Widget? topTabsLeadingPane(BuildContext context) => null;

  @override
  Widget tabBarItem(String pluginId, [bool shortForm = false]) {
    return ValueListenableBuilder<ViewPB?>(
      valueListenable: selectedViewNotifier,
      builder: (context, selectedView, _) {
        if (selectedView != null) {
          return ViewTabBarItem(view: selectedView, shortForm: shortForm);
        }

        return leftBarItem;
      },
    );
  }

  @override
  List<NavigationItem> get navigationItems => [this];

  @override
  EdgeInsets get contentPadding => EdgeInsets.zero; // 去除所有留白

  @override
  Widget buildWidget({
    required PluginContext context,
    required bool shrinkWrap,
    Map<String, dynamic>? data,
  }) {
    // 使用 Builder 获取外层 context
    return Builder(
      builder: (outerContext) {
        return MultiBlocProvider(
          providers: [
            BlocProvider<ViewInfoBloc>.value(value: viewInfoBloc),
            BlocProvider<PageAccessLevelBloc>.value(value: pageAccessLevelBloc),
            BlocProvider<CalendarContentCubit>(
              create: (_) => CalendarContentCubit(),
            ),
          ],
          child: CalendarMainPanel(
            key: _panelKey,
            selectedViewNotifier: selectedViewNotifier,
            onDeleted: context.onDeleted,
            calendarWidgetBuilder: this, // 传递自己的引用
            pluginData: pluginData,
          ),
        );
      },
    );
  }
}

// 主日历面板骨架
class CalendarMainPanel extends StatefulWidget {
  const CalendarMainPanel({
    super.key,
    required this.selectedViewNotifier,
    this.onDeleted,
    required this.calendarWidgetBuilder,
    this.pluginData,
  });

  final ValueNotifier<ViewPB?> selectedViewNotifier;
  final Function(ViewPB, int?)? onDeleted;
  final CalendarMainWidgetBuilder calendarWidgetBuilder;
  final CalendarPluginData? pluginData;

  @override
  State<CalendarMainPanel> createState() => _CalendarMainPanelState();
}

class _CalendarMainPanelState extends State<CalendarMainPanel> {
  late DateTime _focusedDay;
  late DateTime? _selectedDay;
  late DateTime _firstDay;
  late DateTime _lastDay;
  late bool _showNewEventPage;
  late bool _showEditEventPage; // 显示编辑日程页面
  late ScheduleModel _scheduleModel; // 主日历列表用，与当前视图绑定
  /// 新建日程专用模型，避免与主日历 setViewId 异步初始化互相 dispose 控制器导致初始化失败
  ScheduleModel? _newEventScheduleModel;
  /// 网格日历的 GlobalKey，用于从父级调用 showCreateMenuForDate
  final GlobalKey<CalendarGridViewState> _gridViewKey = GlobalKey<CalendarGridViewState>();
  late ScheduleItem? _editingSchedule; // 正在编辑的日程
  late Function()? _saveEventCallback;
  late String? _currentViewId; // 添加当前视图ID
  late bool _isSidebarExpanded;
  late PopoverController _settingsPopoverController;
  late PopoverController _addPopoverController;
  late ViewPB? _selectedNote; // 添加选中的笔记
  // 通过Bloc触发子组件刷新
  bool _isSubscribeSystemCalendar = false;
  late CalendarContentCubit
      _calendarContentCubit; // 保存CalendarContentCubit实例的引用

  // 加载状态
  bool _isLoadingNote = false;

  // 添加状态管理变量
  late bool _isLoadingContent;
  late Map<String, dynamic>? _cachedContent;
  late DateTime? _lastLoadedDate;
  late ViewListener? _viewListener;
  DateTime? _pendingLoadDate;

  /// 新建日程页是否有未保存的配置变更（说明/重复/提醒等）
  bool _newEventHasUnsavedConfig = false;

  /// 编辑日程页是否有未保存的配置变更
  bool _editEventHasUnsavedConfig = false;

  /// 新建/编辑日程保存成功后，忽略接下来若干次右侧面板「按当天首条笔记/日程」同步。
  /// 避免异步加载分批完成时，在 `_showEditEventPage` 已短暂不一致的情况下仍被切走。
  int _skipDetailPanelSyncCount = 0;

  /// 用户主动点击小日历日期时为 true，用于跳过自动选中第一条笔记/日程。
  bool _isUserDaySelection = true; // 首次加载时跳过自动打开笔记/日程，直接显示大日历视图

  // Right-side event detail panel
  ScheduleItem? _detailPanelSchedule;

  @override
  void initState() {
    super.initState();
    _focusedDay = DateTime.now();
    _selectedDay = DateTime.now();
    _firstDay = DateTime.now().subtract(Duration(days: 365));
    _lastDay = DateTime.now().add(Duration(days: 365));
    _showNewEventPage = false;
    _showEditEventPage = false;
    _editingSchedule = null;
    _saveEventCallback = null;
    _currentViewId = null;
    _isSidebarExpanded =
        widget.calendarWidgetBuilder.sidebarExpandedNotifier.value;
    _settingsPopoverController = PopoverController();
    _addPopoverController = PopoverController();
    _selectedNote = null;
    // 初始化日程模型
    _scheduleModel = ScheduleModel();

    // 初始化新的状态变量
    _isLoadingContent = false;
    _cachedContent = null;
    _lastLoadedDate = null;

    // 初始化视图监听器，监听视图删除事件
    _setupViewListener();

    // 初始化 CalendarContentCubit 实例
    // 注意：这里需要在 Widget 树构建完成后才能访问 context
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.calendarWidgetBuilder.topTabsLeadingRevision.value++;
        _calendarContentCubit = context.read<CalendarContentCubit>();
        
        // 确保日历视图初始化完成后再加载内容
        // 修复：等待 _initializeCalendarView() 完成后再执行内容加载
        _initializeCalendarView().then((_) {
          if (mounted) {
            final initialDate = widget.pluginData?.initialDate;
            if (initialDate != null) {
              // 切换到指定日期
              setState(() {
                _focusedDay = initialDate;
                _selectedDay = initialDate;
              });
              _loadContentForDate(initialDate);
              // 如果需要打开新建日程页面
              if (widget.pluginData?.openNewEvent == true) {
                // 弹出浮窗式新建日程菜单（与手动点击日历格子效果一致）
                Future.delayed(const Duration(milliseconds: 500), () {
                  if (mounted) {
                    final date = initialDate;
                    final gridView = _gridViewKey.currentState;
                    if (gridView != null) {
                      gridView.showCreateMenuForDate(date);
                    } else {
                      // GridView 尚未构建，再延迟重试一次
                      Future.delayed(const Duration(milliseconds: 300), () {
                        if (mounted) {
                          _gridViewKey.currentState?.showCreateMenuForDate(date);
                        }
                      });
                    }
                  }
                });
              }
            } else {
              _loadContentForDate(_selectedDay ?? _focusedDay);
            }
          }
        });
      }
    });

    // 调试输出已移除以减少运行时噪声
  }

  // 设置视图监听器，监听视图删除事件
  void _setupViewListener() {
    // 监听工作空间级别的视图变化
    _viewListener = ViewListener(viewId: 'workspace');
    _viewListener?.start(
      onViewDeleted: (result) {
        // 当视图删除时，刷新日历数据
        if (mounted) {
          final selectedDate = _selectedDay ?? _focusedDay;
          _loadContentForDate(selectedDate);
        }
      },
    );
  }

  @override
  void dispose() {
    _viewListener?.stop();
    _newEventScheduleModel?.dispose();
    // 确保释放资源
    _scheduleModel.dispose();
    super.dispose();
  }

  void _disposeNewEventScheduleModel() {
    _newEventScheduleModel?.dispose();
    _newEventScheduleModel = null;
  }

  void _setSidebarExpanded(bool value) {
    widget.calendarWidgetBuilder.sidebarExpandedNotifier.value = value;
    widget.calendarWidgetBuilder.topTabsLeadingRevision.value++;
    setState(() {
      _isSidebarExpanded = value;
    });
  }

  // 月份切换：delta为-1上一月，1下一月
  void _changeMonth(int delta) {
    // 切换到目标月份的1号，防止跨月天数差异导致越界
    DateTime candidate =
        DateTime(_focusedDay.year, _focusedDay.month + delta, 1);
    // 边界限制在允许范围内
    final first = DateTime(_firstDay.year, _firstDay.month, 1);
    final last = DateTime(_lastDay.year, _lastDay.month, 1);
    if (candidate.isBefore(first)) {
      candidate = first;
    } else if (candidate.isAfter(last)) {
      candidate = last;
    }

    setState(() {
      _focusedDay = candidate;
      // 不改变已选日期，仅改变聚焦月份
    });
  }

  // 初始化日历视图
  Future<void> _initializeCalendarView() async {
    try {
      // 使用与ScheduleModel相同的固定ViewId
      final String fixedViewId =
          fixedUuid(12345, UuidType.privateSpace); // 使用与ScheduleModel相同的固定ID

      // 先检查视图是否已存在
      final result = await ViewBackendService.getView(fixedViewId);

      await result.fold(
        (view) async {
          // 视图已存在，直接使用
          if (mounted) {
            setState(() {
              _currentViewId = view.id;
            });
            // ⚠️ 修复：使用同步等待版本，确保数据库初始化完成后再返回
            await _scheduleModel.setViewIdAsync(view.id);
            print('✅ [Calendar] 视图已存在，数据库初始化完成');
          }
        },
        (error) async {
          // 视图不存在，创建新视图
          print('⚠️ [Calendar] 视图不存在，创建新视图: $fixedViewId');

          final createResult = await ViewBackendService.createOrphanView(
            viewId: fixedViewId,
            name: '日历视图',
            layoutType: ViewLayoutPB.Calendar,
          );

          // 使用 Completer 确保等待 fold 内部的异步操作完成
          final completer = Completer<void>();
          
          createResult.fold(
            (view) async {
              try {
                if (mounted) {
                  setState(() {
                    _currentViewId = view.id;
                  });
                  // ⚠️ 修复：使用同步等待版本，确保数据库初始化完成后再返回
                  await _scheduleModel.setViewIdAsync(view.id);
                  print('✅ [Calendar] 新视图创建成功，数据库初始化完成');
                }
                completer.complete();
              } catch (e) {
                completer.completeError(e);
              }
            },
            (createError) async {
              try {
                // 如果创建失败，使用固定ID作为后备
                print('⚠️ [Calendar] 创建视图失败，使用后备ID: $fixedViewId');
                if (mounted) {
                  setState(() {
                    _currentViewId = fixedViewId;
                  });
                  await _scheduleModel.setViewIdAsync(fixedViewId);
                }
                completer.complete();
              } catch (e) {
                completer.completeError(e);
              }
            },
          );

          // 等待 fold 内部的异步操作完成
          await completer.future;
        },
      );

      // 初始化完成后，触发重建以加载真实数据
      if (mounted) {
        setState(() {});
      }
    } catch (e) {
      print('⚠️ [Calendar] _initializeCalendarView 异常: $e');
      // 使用固定ID作为后备
      if (mounted) {
        setState(() {
          _currentViewId = fixedUuid(12345, UuidType.privateSpace);
        });
        try {
          await _scheduleModel.setViewIdAsync(fixedUuid(12345, UuidType.privateSpace));
        } catch (e2) {
          print('⚠️ [Calendar] setViewIdAsync 后备失败: $e2');
        }
      }
    }
  }

  // 等待系统初始化完成
  // 🔧 FIX: 添加总超时时间，防止无限等待
  Future<void> _waitForSystemInitialization() async {
    const maxRetries = 10;
    const retryDelay = Duration(milliseconds: 500);
    const totalTimeout = Duration(seconds: 10); // 总超时10秒

    final stopwatch = Stopwatch()..start();
    int retryCount = 0;

    while (retryCount < maxRetries) {
      // 检查总超时
      if (stopwatch.elapsed > totalTimeout) {
        Log.warn('[Calendar] ⏰ 系统初始化总超时 (${totalTimeout.inSeconds}秒)，停止重试');
        throw Exception('系统初始化超时，请稍后重试');
      }

      try {
        // 尝试获取所有视图来检查系统是否已初始化
        final result = await ViewBackendService.getAllViews();

        await result.fold(
          (views) async {
            // 系统已初始化，可以继续
            Log.info(
                '[Calendar] ✅ 系统初始化成功 (${stopwatch.elapsed.inMilliseconds}ms)');
            return;
          },
          (error) async {
            // 如果系统未初始化，等待一段时间后重试
            if (error.msg.contains('Folder not initialized') ||
                error.msg.contains('not initialized')) {
              Log.warn(
                  '[Calendar] ⏳ 系统未初始化 (重试 $retryCount/$maxRetries)，等待 ${retryDelay.inMilliseconds}ms...');
              await Future.delayed(retryDelay);
              retryCount++;
              if (retryCount >= maxRetries) {
                throw Exception('系统初始化重试次数耗尽，请稍后重试');
              }
            } else {
              throw Exception('系统初始化失败: ${error.msg}');
            }
          },
        );
        break; // 成功则跳出循环
      } catch (e) {
        if (retryCount >= maxRetries - 1 || stopwatch.elapsed > totalTimeout) {
          Log.error('[Calendar] ❌ 系统初始化最终失败: $e');
          throw Exception('系统初始化失败: $e');
        }
        await Future.delayed(retryDelay);
        retryCount++;
      }
    }
  }

  void _showCreateDocumentDialog() {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        String documentTitle = '';
        bool isCreating = false;
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text('新建笔记页'),
              content: TextField(
                onChanged: (value) {
                  documentTitle = value;
                },
                decoration: InputDecoration(
                  hintText: '输入日记标题',
                  border: OutlineInputBorder(),
                ),
                enabled: !isCreating,
              ),
              actions: [
                TextButton(
                  onPressed: isCreating
                      ? null
                      : () {
                          Navigator.of(context).pop();
                        },
                  child: Text('取消'),
                ),
                TextButton(
                  onPressed: isCreating
                      ? null
                      : () async {
                          if (documentTitle.trim().isNotEmpty) {
                            setDialogState(() {
                              isCreating = true;
                            });

                            try {
                              // 验证标题长度
                              if (documentTitle.length > 256) {
                                showToastNotification(
                                  message: '日记标题过长，请控制在256个字符以内',
                                  type: ToastificationType.error,
                                );
                                setDialogState(() {
                                  isCreating = false;
                                });
                                return;
                              }

                              // 等待系统初始化完成
                              await _waitForSystemInitialization();

                              // 获取当前用户和工作空间信息
                              final userResult = await UserBackendService
                                  .getCurrentUserProfile();
                              final workspaceResult =
                                  await FolderEventGetCurrentWorkspaceSetting()
                                      .send();

                              final userProfile = userResult.fold(
                                  (user) => user, (error) => null);
                              final workspaceId = workspaceResult.fold(
                                (setting) => setting.workspaceId,
                                (error) => null,
                              );

                              if (userProfile == null ||
                                  workspaceId == null ||
                                  workspaceId.isEmpty) {
                                showToastNotification(
                                  message: '无法获取当前用户或空间信息',
                                  type: ToastificationType.error,
                                );
                                setDialogState(() {
                                  isCreating = false;
                                });
                                return;
                              }

                              // 使用WorkspaceService创建文档视图
                              final workspaceService = WorkspaceService(
                                workspaceId: workspaceId,
                                userId: userProfile.id,
                              );

                              //创建日历空间
                              ViewPB externalCalenderView =
                                  await _buildCalendarSpace(workspaceService);

                              // 在“日历”空间下创建Document类型的视图
                              final result =
                                  await ViewBackendService.createView(
                                layoutType: ViewLayoutPB.Document,
                                name: documentTitle.trim(),
                                section: ViewSectionPB.Private, // 创建在私有区域
                                parentViewId:
                                    externalCalenderView.id, // 在“日历”空间下创建
                                openAfterCreate: false, // 先不打开，等更新extra后再打开
                              );

                              result.fold(
                                (view) {
                                  // 重置创建状态
                                  setDialogState(() {
                                    isCreating = false;
                                  });

                                  // 显示成功提示
                                  showToastNotification(
                                    message: '日记创建成功: ${view.name}',
                                    type: ToastificationType.success,
                                  );

                                  // 关闭对话框
                                  Navigator.of(context).pop();

                                  // 不自动打开新文档，避免TabBloc问题
                                  // 用户可以通过点击日历中的日记来打开

                                  // 刷新日历内容以显示新创建的日记
                                  if (mounted) {
                                    // 延迟刷新，确保数据库操作完成
                                    Future.delayed(Duration(milliseconds: 1000),
                                        () {
                                      if (mounted) {
                                        // 先触发 CalendarMainPanel 组件的刷新
                                        setState(() {});
                                        // 然后通过 CalendarContentCubit 触发 CalendarContent 组件的刷新
                                        try {
                                          _calendarContentCubit.refresh();
                                        } catch (e) {
                                          // 如果无法访问到 CalendarContentCubit 实例，忽略错误
                                          Log.error(
                                              '无法访问 CalendarContentCubit 实例: $e');
                                        }
                                      }
                                    });
                                  }
                                },
                                (error) {
                                  setDialogState(() {
                                    isCreating = false;
                                  });

                                  // 处理错误，提供更详细的错误信息
                                  String errorMsg = '创建日记失败';
                                  String debugInfo = '';

                                  if (error.msg.contains('InvalidParams')) {
                                    errorMsg = '参数无效，请检查标题格式';
                                    debugInfo =
                                        '错误代码: ${error.code}, 消息: ${error.msg}';
                                  } else if (error.msg
                                      .contains('ViewIdIsInvalid')) {
                                    errorMsg = '视图ID无效';
                                    debugInfo = '错误: ${error.msg}';
                                  } else if (error.msg
                                      .contains('ViewNameTooLong')) {
                                    errorMsg = '日记标题过长';
                                    debugInfo = '标题长度: ${documentTitle.length}';
                                  } else if (error.msg
                                      .contains('Folder not initialized')) {
                                    errorMsg = '系统未完全初始化，请稍后重试';
                                    debugInfo = '请等待系统完全启动后再创建日记';
                                  } else {
                                    errorMsg = '创建日记失败: ${error.msg}';
                                    debugInfo = '错误代码: ${error.code}';
                                  }

                                  Log.error('日记创建失败: $errorMsg');

                                  showToastNotification(
                                    message: errorMsg,
                                    type: ToastificationType.error,
                                  );
                                },
                              );
                            } catch (e) {
                              setDialogState(() {
                                isCreating = false;
                              });
                              showToastNotification(
                                message: '创建日记失败: $e',
                                type: ToastificationType.error,
                              );
                            }
                          } else {
                            showToastNotification(
                              message: '请输入日记标题',
                              type: ToastificationType.warning,
                            );
                            return;
                          }
                        },
                  child: Text('创建'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showCreateScheduleDialog() {
    // 当新建日程时，隐藏右侧工具栏
    widget.calendarWidgetBuilder.setIsViewingSchedule(true);
    _newEventScheduleModel?.dispose();
    _newEventScheduleModel = ScheduleModel();
    setState(() {
      _showNewEventPage = true;
      _selectedNote = null; // 清除当前选中的笔记
      _showEditEventPage = false; // 确保编辑日程页面关闭
      _editingSchedule = null; // 清除编辑中的日程
      _saveEventCallback = null; // 重置保存回调，避免使用上一次的引用
      _newEventHasUnsavedConfig = false;
    });
    getIt<MenuSharedState>().latestOpenView = null;
  }

  /// 检查并隐藏新建日程页，如果有未保存配置则弹窗确认
  void _checkAndHideNewEventPage({VoidCallback? onHidden}) {
    final hide = () {
      _skipDetailPanelSyncCount = 0;
      // 当关闭新建日程页面时，恢复显示右侧工具栏
      widget.calendarWidgetBuilder.setIsViewingSchedule(false);
      _disposeNewEventScheduleModel();
      setState(() {
        _showNewEventPage = false;
        _saveEventCallback = null; // 关闭时重置回调
        _newEventHasUnsavedConfig = false; // 关闭后清除未保存标记，避免之后点击其他日期误弹窗
      });
      onHidden?.call();
      // 仅「直接关闭新建页」时同步右侧面板；若带 onHidden（如去点某日程/笔记）则由回调负责，避免覆盖
      if (onHidden == null && mounted) {
        final data = _cachedContent ?? {};
        final notes = data['notes'] as List<ViewPB>? ?? [];
        final schedules = data['schedules'] as List<ScheduleItem>? ?? [];
        _syncDetailPanelWithLoadedContent(notes, schedules);
      }
    };

    if (_newEventHasUnsavedConfig) {
      showSimpleConfirmDialog(
        context: context,
        message: '当前设置还没有被保存，确认要离开吗？',
        confirmText: '离开',
        onConfirm: hide,
      );
    } else {
      hide();
    }
  }

  /// 保存成功后直接关闭新建页，不弹窗（不检查未保存状态）
  void _hideNewEventPageAfterSave() {
    _skipDetailPanelSyncCount = 0;
    widget.calendarWidgetBuilder.setIsViewingSchedule(false);
    _disposeNewEventScheduleModel();
    setState(() {
      _showNewEventPage = false;
      _saveEventCallback = null;
      _newEventHasUnsavedConfig = false;
    });
  }

  /// 用户点击取消时调用：若有未保存配置则弹窗确认，否则直接关闭
  void _hideNewEventPage() {
    _checkAndHideNewEventPage();
  }

  /// 仅关闭新建/编辑页并清除未保存标记，不弹窗（供侧边栏等外部离开时调用）
  void _performLeaveCalendarWithoutDialog() {
    _skipDetailPanelSyncCount = 0;
    widget.calendarWidgetBuilder.setIsViewingSchedule(false);
    _disposeNewEventScheduleModel();
    setState(() {
      _showNewEventPage = false;
      _showEditEventPage = false;
      _editingSchedule = null;
      _saveEventCallback = null;
      _newEventHasUnsavedConfig = false;
      _editEventHasUnsavedConfig = false;
    });
  }

  // 处理点击日程
  void _onScheduleTap(ScheduleItem schedule) {
    // 仅当正在显示新建/编辑日程页且有未保存配置时，才弹窗确认
    if (_showNewEventPage && _newEventHasUnsavedConfig) {
      _checkAndHideNewEventPage(onHidden: () => _performScheduleTap(schedule));
      return;
    } else if (_showEditEventPage && _editEventHasUnsavedConfig) {
      _checkAndHideEditEventPage(onHidden: () => _performScheduleTap(schedule));
      return;
    }
    _performScheduleTap(schedule);
  }

  /// 执行点击日程后的逻辑（抽取为独立方法）
  void _performScheduleTap(ScheduleItem schedule) {
    // 调试输出已移除: _onScheduleTap info

    _skipDetailPanelSyncCount = 0;
    // 当点击日程时，隐藏右侧工具栏
    widget.calendarWidgetBuilder.setIsViewingSchedule(true);

    _disposeNewEventScheduleModel();
    setState(() {
      _showEditEventPage = true;
      _editingSchedule = schedule;
      _showNewEventPage = false; // 确保新建页面关闭
      _selectedNote = null; // 清除选中的笔记
      _editEventHasUnsavedConfig = false;
    });
    getIt<MenuSharedState>().latestOpenView = null;

    // 调试输出已移除: post _onScheduleTap state
  }

  // 处理点击笔记
  void _onNoteTap(ViewPB note) {
    // 仅当正在显示新建/编辑日程页且有未保存配置时，才弹窗确认
    if (_showNewEventPage && _newEventHasUnsavedConfig) {
      _checkAndHideNewEventPage(onHidden: () => _performNoteTap(note));
      return;
    } else if (_showEditEventPage && _editEventHasUnsavedConfig) {
      _checkAndHideEditEventPage(onHidden: () => _performNoteTap(note));
      return;
    }
    _performNoteTap(note);
  }

  /// 执行选择日期后的逻辑（抽取为独立方法）
  void _performSelectDay(DateTime selected, DateTime focused) {
    _skipDetailPanelSyncCount = 0;
    _isUserDaySelection = true; // 标记为用户主动选择日期，跳过自动选中
    _disposeNewEventScheduleModel();
    setState(() {
      _selectedDay = selected;
      _focusedDay = focused;
      // 切换日期时清空右侧区域，显示大日历视图
      _selectedNote = null;
      widget.selectedViewNotifier.value = null;
      getIt<MenuSharedState>().latestOpenView = null;
      _showNewEventPage = false;
      _showEditEventPage = false;
      _editingSchedule = null;
      // 先重置为非日程模式，待数据加载后再按内容决定显示模式
      widget.calendarWidgetBuilder.setIsViewingSchedule(false);
      // 清除缓存，强制重新加载新日期的内容
      _cachedContent = null;
      _lastLoadedDate = null;
    });

    // 加载新日期的内容
    _loadContentForDate(selected);
  }

  /// 执行点击笔记后的逻辑（抽取为独立方法）
  void _performNoteTap(ViewPB note) {
    // 空间（Workspace）在日历右侧打开 SpaceHub 会长时间加载，此处不响应
    if (note.isSpace) {
      return;
    }
    _skipDetailPanelSyncCount = 0;
    // 当点击文档时，显示右侧工具栏
    widget.calendarWidgetBuilder.setIsViewingSchedule(false);
    if (_showNewEventPage) {
      _disposeNewEventScheduleModel();
    }
    setState(() {
      // 如果点击的是当前选中的笔记，则取消选中
      if (_selectedNote?.id == note.id) {
        _selectedNote = null;
        widget.selectedViewNotifier.value = null;
        // 同步侧边栏选中状态，使列表高亮与主内容一致
        getIt<MenuSharedState>().latestOpenView = null;
      } else {
        // 否则选中新笔记
        _selectedNote = note;
        widget.selectedViewNotifier.value = note;
        // 同步侧边栏选中状态，使列表高亮与主内容一致
        getIt<MenuSharedState>().latestOpenView = note;
        // 显示加载状态
        _isLoadingNote = true;
      }
      _showNewEventPage = false;
      _showEditEventPage = false;
    });

    // 模拟加载延迟，实际项目中可以根据需要调整
    Future.delayed(Duration(milliseconds: 100), () {
      if (mounted) {
        setState(() {
          _isLoadingNote = false;
        });
      }
    });
  }

  void _hideEditEventPage() {
    _skipDetailPanelSyncCount = 0;
    // 当离开日程编辑页面时，恢复显示右侧工具栏
    widget.calendarWidgetBuilder.setIsViewingSchedule(false);

    setState(() {
      _showEditEventPage = false;
      _editingSchedule = null;
      _saveEventCallback = null; // 关闭时重置回调
    });
  }

  /// 保存成功后直接关闭编辑页，不弹窗（不检查未保存状态）
  void _hideEditEventPageAfterSave() {
    _skipDetailPanelSyncCount = 0;
    widget.calendarWidgetBuilder.setIsViewingSchedule(false);
    setState(() {
      _showEditEventPage = false;
      _editingSchedule = null;
      _saveEventCallback = null;
      _editEventHasUnsavedConfig = false;
    });
  }

  /// 检查并隐藏编辑日程页，如果有未保存配置则弹窗确认
  void _checkAndHideEditEventPage({VoidCallback? onHidden}) {
    final hide = () {
      _skipDetailPanelSyncCount = 0;
      // 当关闭编辑日程页面时，恢复显示右侧工具栏
      widget.calendarWidgetBuilder.setIsViewingSchedule(false);

      setState(() {
        _showEditEventPage = false;
        _editingSchedule = null;
        _saveEventCallback = null;
        _editEventHasUnsavedConfig = false; // 关闭后清除未保存标记
      });
      onHidden?.call();
    };

    if (_editEventHasUnsavedConfig) {
      showSimpleConfirmDialog(
        context: context,
        message: '当前设置还没有被保存，确认要离开吗？',
        confirmText: '离开',
        onConfirm: hide,
      );
    } else {
      hide();
    }
  }

  void _onEventCreated(Map<String, dynamic> eventData) {
    // 日程已通过 ScheduleModel 保存到数据库
    // 这里只需要刷新日历显示和显示成功提示

    final description = eventData['description'] as String;
    final isAllDay = eventData['isAllDay'] as bool;
    final startTime = eventData['startTime'] as TimeOfDay;
    final endTime = eventData['endTime'] as TimeOfDay;
    final eventId = eventData['id'] as String?;

    // 日程创建回调（调试输出已移除）

    // 检查是否有有效的ID
    if (eventId == null || eventId.isEmpty) {
      Log.error('❌ 错误: 日程ID为空，保存可能失败');
      showToastNotification(
        message: '❌ 日程创建失败：未返回有效ID',
        type: ToastificationType.error,
      );
      return;
    }

    // 只保存、不跳转：清除未保存标记并刷新列表，不关闭新建页
    setState(() {
      _newEventHasUnsavedConfig = false;
    });
    _skipDetailPanelSyncCount = 5;
    context.read<CalendarContentCubit>().refresh();

    // 显示成功提示
    showToastNotification(
      message: '✅ 日程创建成功: $description',
      type: ToastificationType.success,
    );
  }

  void _onEventUpdated(Map<String, dynamic> eventData) {
    _skipDetailPanelSyncCount = 5;
    // 注意：不要调用 CalendarContentCubit.refresh()，因为：
    // 1. ScheduleSidebarContent 有自己的 ScheduleModel 实例监听数据库变化，会自动刷新
    // 2. CalendarContentCubit.refresh() 会触发 CalendarContentWidget 重新加载笔记，
    //    导致 _loadNotesForDate 中的自动选择逻辑被触发，从而跳转到笔记而非留在编辑页面

    // 成功提示由 EditEventPage 内统一展示。保存后不关闭编辑页，保持顶部「编辑日程 + 取消/保存」栏，
    // 避免切换成 _buildDefaultView 后的「编辑日程：来自数据库的日程」仅有关闭按钮的顶栏。
    // 用户可点击「取消」主动关闭编辑界面。
  }

  void _onEventDeleted(String scheduleId) {
    // 刷新日历内容以移除已删除的日程
    context.read<CalendarContentCubit>().refresh();

    // 刷新日程列表以移除已删除的日程
    // 通过 ScheduleModel 的全局实例来刷新
    // _scheduleSidebarKey.currentState?.refreshData();

    // 删除成功提示由 EditEventPage 内统一展示，此处不再重复弹出
    // 隐藏编辑日程界面
    _hideEditEventPage();
  }

  Widget _buildAddMenu() {
    return Container(
      width: 140,
      padding: EdgeInsets.all(4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () {
              _addPopoverController.close();
              if (_showNewEventPage && _newEventHasUnsavedConfig) {
                _checkAndHideNewEventPage(onHidden: _showCreateDocumentDialog);
              } else if (_showEditEventPage && _editEventHasUnsavedConfig) {
                _checkAndHideEditEventPage(onHidden: _showCreateDocumentDialog);
              } else {
                _showCreateDocumentDialog();
              }
            },
            child: Container(
              height: 38,
              padding: EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Icon(Icons.edit_note, size: 18),
                  SizedBox(width: 8),
                  Text('新建日记', style: TextStyle(fontSize: 14)),
                ],
              ),
            ),
          ),
          InkWell(
            onTap: () {
              _addPopoverController.close();
              // 直接在网格日历中弹出新建日程菜单
              final date = _selectedDay ?? _focusedDay;
              _gridViewKey.currentState?.showCreateMenuForDate(date);
            },
            child: Container(
              height: 38,
              padding: EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Icon(Icons.event, size: 18),
                  SizedBox(width: 8),
                  Text('新建日程', style: TextStyle(fontSize: 14)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsMenu() {
    // _buildSettingsMenu 调试输出已移除

    return StatefulBuilder(
        builder: (context, setPopupState) => Container(
              width: 350,
              padding: EdgeInsets.all(4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 标题
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Text(
                      '日历显示设置',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                  // 订阅系统日历
                  // Container(
                  //     height: 42,
                  //     padding: EdgeInsets.symmetric(horizontal: 12),
                  //     child: Row(
                  //       children: [
                  //         Icon(Icons.calendar_month_outlined, size: 18),
                  //         SizedBox(width: 10),
                  //         Text('订阅系统日历', style: TextStyle(fontSize: 14)),
                  //         Spacer(),
                  //       Toggle(
                  //         value: _isSubscribeSystemCalendar,
                  //         onChanged: (value) {
                  //           // 更新弹层内视图
                  //           setPopupState(() {
                  //             _isSubscribeSystemCalendar = value;
                  //           });
                  //           // 同步更新父级（外层可能依赖该状态）
                  //           if (mounted) {
                  //             setState(() {});
                  //           }
                  //           // 执行业务逻辑（订阅/取消订阅 + 刷新）
                  //           _toggleSystemCalendarSubscription(value);
                  //         },
                  //         style: const ToggleStyle.mobile(),
                  //         activeBackgroundColor: Color(0xFFF89575),
                  //         padding: EdgeInsets.zero,
                  //       ),
                  //     ],
                  //   ),
                  // ),
                  // 日记模式
                  InkWell(
                    onTap: () {
                      _settingsPopoverController.close();
                      // TODO: 切换日记模式
                    },
                    child: Container(
                      height: 42,
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Icon(Icons.edit_note, size: 18),
                          SizedBox(width: 10),
                          Text('日记模式', style: TextStyle(fontSize: 14)),
                          Spacer(),
                          Text(
                            '默认',
                            style: TextStyle(
                              fontSize: 13,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ));
  }

  @override
  Widget build(BuildContext context) {
    // 向全局守卫注册：侧边栏点击主页/问AI等时，若当前有未保存的新建或编辑则先弹窗
    final hasUnsaved = (_showNewEventPage && _newEventHasUnsavedConfig) ||
        (_showEditEventPage && _editEventHasUnsavedConfig);
    CalendarUnsavedGuard.instance.register(
      hasUnsaved: hasUnsaved,
      performLeave: hasUnsaved ? _performLeaveCalendarWithoutDialog : null,
    );

    // 全窗口模式：隐藏左侧日历导航区
    return ValueListenableBuilder<bool>(
      valueListenable: FullWindowController.isFullWindow,
      builder: (context, isFullWindow, _) {
        // 移动端可能没有 HomeSettingBloc，使用默认值
        MenuStatus menuStatus = MenuStatus.expanded;
        try {
          menuStatus = context.select<HomeSettingBloc, MenuStatus>(
            (bloc) => bloc.state.menuStatus,
          );
        } catch (_) {
          // HomeSettingBloc not available (mobile mode)
        }
        final shouldApplyTopPadding =
            !isFullWindow && menuStatus != MenuStatus.expanded;
        final contentTopPadding = shouldApplyTopPadding
            ? HomeSizes.topBarHeight + HomeInsets.topBarTitleVerticalPadding
            : 0.0;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 左侧日历导航区
            Visibility(
              visible: !isFullWindow,
              child: AnimatedContainer(
                duration: Duration(milliseconds: 300),
                width: _isSidebarExpanded
                    ? _calendarSidebarExpandedWidth
                    : _calendarSidebarCollapsedWidth,
                color: Theme.of(context).colorScheme.surface,
                clipBehavior: Clip.hardEdge,
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  minWidth: 0,
                  maxWidth: _isSidebarExpanded
                      ? _calendarSidebarExpandedWidth
                      : _calendarSidebarCollapsedWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Visibility(
                        visible: shouldApplyTopPadding,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 16.0,right: 16),
                          child: UniversalPlatform.isMacOS ? _buildSidebarToggleButton(context) : Spacer(),
                        ),
                      ),
                      // 顶部工具栏，包含收起/展开按钮和其他操作按钮
                      // if (isFullWindow) _buildTopWidget(),
                      // 右侧工具栏 - 已移除三个按钮
                      // 侧边栏内容
                      Expanded(
                        child: _isSidebarExpanded
                            ? _buildExpandedSidebar()
                            : _buildCollapsedSidebar(),
                      ),
                      if(!UniversalPlatform.isMacOS) _buildSidebarToggleButton(context)
                    ],
                  ),
                ),
              ),
            ),
            VerticalDivider(width: 1,),
            // 右侧详情区 - 分为日历视图和编辑区域
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  top: contentTopPadding,
                ),
                child: Stack(
                  children: [
                    _selectedNote != null ||
                            _showNewEventPage ||
                            _showEditEventPage
                        ? Container(
                            width: double.infinity,
                            height: double.infinity,
                            margin: EdgeInsets.only(left: 1, right: 1, bottom: 1),
                            color: Theme.of(context).colorScheme.surface,
                            child: _showNewEventPage
                                ? _buildNewEventView()
                                : _showEditEventPage && _editingSchedule != null
                                    ? _buildEditEventView()
                                    : _selectedNote != null
                                        ? _buildNoteEditArea()
                                        : Container(),
                          )
                        : _buildDefaultView(),
                    // 右侧内容区工具栏
                    Positioned(
                      top: 0,
                      right: 0,
                      child: _buildRightContentToolbar(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildRightContentToolbar() {
    return ValueListenableBuilder<bool>(
      valueListenable: widget.calendarWidgetBuilder._isViewingSchedule,
      builder: (context, isViewingSchedule, _) {
        if (isViewingSchedule) {
          return const SizedBox.shrink();
        }

        return ValueListenableBuilder<ViewPB?>(
          valueListenable: widget.selectedViewNotifier,
          builder: (context, selectedView, _) {
            if (selectedView == null) {
              return const SizedBox.shrink();
            }

            try {
              final plugin = selectedView.plugin();
              plugin.init();
              final toolbar = plugin.widgetBuilder.rightBarItem;
              if (toolbar != null) {
                return toolbar;
              }
            } catch (e) {
              debugPrint(
                '[Calendar] Error getting rightBarItem for ${selectedView.name}: $e',
              );
            }

            return const SizedBox.shrink();
          },
        );
      },
    );
  }

  Widget _buildExpandedSidebar() {
    final theme = Theme.of(context);
    return Column(
      children: [
        // 日历标题区域
        Container(
          width: double.infinity,
          padding: EdgeInsets.only(left: 16, right: 16, top:12,bottom: 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '日历',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontSize: 18,
                          ),
                    ),
                    SizedBox(height: 2),
                  ],
                ),
              ),
              // 添加按钮
              SizedBox(
                width: 32,
                height: 32,
                child: AppFlowyPopover(
                  controller: _addPopoverController,
                  direction: PopoverDirection.bottomWithCenterAligned,
                  child: AFIconButton(
                    icon: Icon(Icons.add, size: 18),
                    onPressed: () => _addPopoverController.show(),
                    tooltip: '添加新内容',
                    padding: EdgeInsets.zero,
                    constraints: BoxConstraints.tightFor(width: 32, height: 32),
                  ),
                  popupBuilder: (context) => _buildAddMenu(),
                ),
              ),
              if(!UniversalPlatform.isMacOS) _buildSidebarToggleButton(context)
            ],
          ),
        ),
        // 月份切换控制栏
        Container(
          width: double.infinity,
          padding: EdgeInsets.only(left: 16, right: 8, bottom: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${_focusedDay.year}年${_focusedDay.month}月',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).hintColor,
                  ),
                ),
              ),
              SizedBox(
                width: 28,
                height: 28,
                child: AFIconButton(
                  padding: EdgeInsets.zero,
                  constraints: BoxConstraints.tightFor(width: 28, height: 28),
                  icon: Icon(Icons.chevron_left, size: 18),
                  onPressed: () => _changeMonth(-1),
                  tooltip: '上一月',
                ),
              ),
              SizedBox(width: 4),
              SizedBox(
                width: 28,
                height: 28,
                child: AFIconButton(
                  padding: EdgeInsets.zero,
                  constraints: BoxConstraints.tightFor(width: 28, height: 28),
                  icon: Icon(Icons.chevron_right, size: 18),
                  onPressed: () => _changeMonth(1),
                  tooltip: '下一月',
                ),
              ),
            ],
          ),
        ),

        // 日历组件 - 使用紧凑的固定高度
        Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: ClipRect(
            child: Theme(
              // DatePicker uses surface for the selected day's text.
              data: theme.brightness == Brightness.dark
                  ? theme.copyWith(
                      cardColor: _calendarDarkDayBackgroundColor,
                      colorScheme: theme.colorScheme.copyWith(
                        primary: const Color(0xFFCCCCCC),
                        surface: const Color(0xFF191919),
                      ),
                    )
                  : theme,
              child: DatePicker(
                isRange: false,
                focusedDay: _focusedDay,
                selectedDay: _selectedDay,
                onDaySelected: (selected, focused) {
                  // 仅当正在显示新建/编辑日程页且有未保存配置时，才弹窗确认
                  if (_showNewEventPage && _newEventHasUnsavedConfig) {
                    _checkAndHideNewEventPage(onHidden: () {
                      _performSelectDay(selected, focused);
                    });
                  } else if (_showEditEventPage && _editEventHasUnsavedConfig) {
                    _checkAndHideEditEventPage(onHidden: () {
                      _performSelectDay(selected, focused);
                    });
                  } else {
                    _performSelectDay(selected, focused);
                  }
                },
                onPageChanged: (focusedDay) {
                  setState(() {
                    _focusedDay = focusedDay;
                  });
                },
              ),
            ),
          ),
        ),
        // 分隔线
        Container(
          height: 1,
          margin: EdgeInsets.only(top: 12),
          color: Theme.of(context).dividerColor,
        ),
        SizedBox(height: 8),
        // 统一的日记和日程展示组件 - 使用Expanded让其占据剩余空间
        Expanded(
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16), // 确保内容与侧边栏边缘有距离
            child: ChangeNotifierProvider<ScheduleModel>.value(
              value: _scheduleModel,
              child: CalendarContent(
                selectedDate: _selectedDay ?? _focusedDay,
                viewId: _currentViewId,
                onNoteTap: _onNoteTap,
                selectedNoteId: _selectedNote?.id,
                spaceType: FolderSpaceType.private,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCollapsedSidebar() {
    return const SizedBox.shrink();
  }

  void _onGridEventTap(ScheduleItem schedule) {
    setState(() {
      _detailPanelSchedule = schedule;
    });
  }

  void _closeDetailPanel() {
    setState(() {
      _detailPanelSchedule = null;
    });
  }

  Widget _buildDefaultView() {
    return Row(
      children: [
        // Main calendar grid
        Expanded(
          child: CalendarGridView(
            key: _gridViewKey,
            scheduleModel: _scheduleModel,
            selectedDate: _selectedDay ?? _focusedDay,
            onEventCreated: () {
              context.read<CalendarContentCubit>().refresh();
            },
            onEventDeleted: () {
              context.read<CalendarContentCubit>().refresh();
            },
            onMonthChanged: (newDate) {
              setState(() {
                _focusedDay = newDate;
              });
            },
            onEventTap: _onGridEventTap,
          ),
        ),
        // Right-side event detail panel (only when event selected)
        if (_detailPanelSchedule != null) ...[
          VerticalDivider(width: 1),
          SizedBox(
            width: 320,
            child: EventDetailPanel(
              schedule: _detailPanelSchedule!,
              onClose: _closeDetailPanel,
              onEdit: () {
                _performScheduleTap(_detailPanelSchedule!);
                _closeDetailPanel();
              },
              onDelete: () async {
                await _scheduleModel.deleteSchedule(_detailPanelSchedule!.id);
                _closeDetailPanel();
                context.read<CalendarContentCubit>().refresh();
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildContentBasedOnDate() {
    final selectedDate = _selectedDay ?? _focusedDay;

    // 检查是否需要重新加载数据，但不在构建过程中调用 _loadContentForDate
    // 而是在日期选择时触发加载
    final data = _cachedContent ?? {};
    final notes = data['notes'] as List<ViewPB>? ?? [];
    final schedules = data['schedules'] as List<ScheduleItem>? ?? [];

    // 如果有笔记，默认显示第一条笔记
    if (notes.isNotEmpty) {
      return _buildNoteEditAreaForNote(notes.first);
    }

    // 如果有日程没有笔记：与侧边栏点击日程一致，进入完整「编辑日程」顶栏（_buildEditEventView），
    // 勿使用旧版内嵌顶栏（「编辑日程: xxx」），避免与点击日程的界面不一致。
    if (schedules.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_selectedNote == null &&
            !_showNewEventPage &&
            !_showEditEventPage &&
            _editingSchedule == null) {
          _performScheduleTap(schedules.first);
        }
      });
      return Column(
        children: [
          Expanded(
            child: Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
        ],
      );
    }

    // 如果既没有笔记也没有日程，显示空状态
    return _buildEmptyState();
  }

  // 异步加载内容数据
  Future<void> _loadContentForDate(DateTime date) async {
    // 如果正在加载中，记录待加载日期并返回
    if (_isLoadingContent) {
      _pendingLoadDate = date;
      return;
    }

    if (!mounted) return;

    setState(() {
      _isLoadingContent = true;
    });

    try {
      // 并行获取笔记和日程数据，提高加载速度
      final notesFuture = _getNotesForDate(date).timeout(
        Duration(seconds: 10),
        onTimeout: () {
          print('⚠️ [Calendar] _getNotesForDate 超时');
          return [];
        },
      );
      final schedulesFuture = _getSchedulesForDate(date).timeout(
        Duration(seconds: 15),
        onTimeout: () {
          print('⚠️ [Calendar] _getSchedulesForDate 超时');
          return [];
        },
      );

      final results = await Future.wait([notesFuture, schedulesFuture]);
      final notes = results[0] as List<ViewPB>;
      final schedules = results[1] as List<ScheduleItem>;

      // 更新状态
      if (mounted) {
        setState(() {
          _cachedContent = {
            'notes': notes,
            'schedules': schedules,
          };
          _lastLoadedDate = date;
          _isLoadingContent = false;
        });
        _checkAndSyncDetailPanelWithLoadedContent(notes, schedules);
      }
    } catch (e) {
      print('⚠️ [Calendar] _loadContentForDate 异常: $e');
      // 重置加载状态
      if (mounted) {
        setState(() {
          _cachedContent = {
            'notes': <ViewPB>[],
            'schedules': <ScheduleItem>[],
          };
          _lastLoadedDate = date;
          _isLoadingContent = false;
        });
        _checkAndSyncDetailPanelWithLoadedContent(
            const <ViewPB>[], const <ScheduleItem>[]);
      }
    } finally {
      // 确保在任何情况下都能重置加载状态
      if (mounted && _isLoadingContent) {
        setState(() {
          _isLoadingContent = false;
        });
      }
      if (mounted && _pendingLoadDate != null) {
        final queuedDate = _pendingLoadDate!;
        _pendingLoadDate = null;
        Future.microtask(() => _loadContentForDate(queuedDate));
      }
    }
  }

  /// 检查并同步详情面板（如果有未保存配置则弹窗确认）
  void _checkAndSyncDetailPanelWithLoadedContent(
    List<ViewPB> notes,
    List<ScheduleItem> schedules,
  ) {
    // 仅当正在显示新建/编辑日程页且有未保存配置时，才弹窗确认
    if (_showNewEventPage && _newEventHasUnsavedConfig) {
      _checkAndHideNewEventPage(
        onHidden: () => _syncDetailPanelWithLoadedContent(notes, schedules),
      );
    } else if (_showEditEventPage && _editEventHasUnsavedConfig) {
      _checkAndHideEditEventPage(
        onHidden: () => _syncDetailPanelWithLoadedContent(notes, schedules),
      );
    } else {
      _syncDetailPanelWithLoadedContent(notes, schedules);
    }
  }

  /// 按当天加载结果同步右侧详情面板与右上工具栏显示状态。
  /// 规则：
  /// 1) 有笔记：显示第一条笔记并展示工具栏；
  /// 2) 无笔记但有日程：自动打开第一条日程并隐藏工具栏；
  /// 3) 都没有：清空右侧选中并隐藏工具栏。
  ///
  /// 当 [_isUserDaySelection] 为 true 时（用户点击小日历日期），
  /// 跳过自动选中，保持大日历视图。
  void _syncDetailPanelWithLoadedContent(
    List<ViewPB> notes,
    List<ScheduleItem> schedules,
  ) {
    if (!mounted) return;

    // 用户主动点击小日历日期时，不自动选中第一条笔记/日程，保持大日历视图
    if (_isUserDaySelection) {
      _isUserDaySelection = false;
      return;
    }

    // 正在新建或编辑日程时，不要用「当天第一条笔记/日程」覆盖右侧。
    // 否则保存后未保存标记已清除，异步加载完成时会误切到未命名文档等其它视图。
    if (_showNewEventPage || _showEditEventPage) {
      return;
    }
    if (_skipDetailPanelSyncCount > 0) {
      _skipDetailPanelSyncCount--;
      return;
    }

    if (notes.isNotEmpty) {
      final firstNote = notes.first;
      if (_showNewEventPage) {
        _disposeNewEventScheduleModel();
      }
      setState(() {
        _selectedNote = firstNote;
        _showNewEventPage = false;
        _showEditEventPage = false;
        _editingSchedule = null;
      });
      widget.selectedViewNotifier.value = firstNote;
      getIt<MenuSharedState>().latestOpenView = firstNote;
      widget.calendarWidgetBuilder.setIsViewingSchedule(false);
      return;
    }

    if (schedules.isNotEmpty) {
      final firstSchedule = schedules.first;
      if (_showNewEventPage) {
        _disposeNewEventScheduleModel();
      }
      setState(() {
        _selectedNote = null;
        _showNewEventPage = false;
        _showEditEventPage = true;
        _editingSchedule = firstSchedule;
      });
      widget.selectedViewNotifier.value = null;
      getIt<MenuSharedState>().latestOpenView = null;
      widget.calendarWidgetBuilder.setIsViewingSchedule(true);
      return;
    }

    if (_showNewEventPage) {
      _disposeNewEventScheduleModel();
    }
    setState(() {
      _selectedNote = null;
      _showNewEventPage = false;
      _showEditEventPage = false;
      _editingSchedule = null;
    });
    widget.selectedViewNotifier.value = null;
    getIt<MenuSharedState>().latestOpenView = null;
    widget.calendarWidgetBuilder.setIsViewingSchedule(false);
  }

  // 比较两个日期是否为同一天
  bool _isSameDay(DateTime date1, DateTime date2) {
    return date1.year == date2.year &&
        date1.month == date2.month &&
        date1.day == date2.day;
  }

  // 切换系统日历订阅状态
  Future<void> _toggleSystemCalendarSubscription(bool value) async {
    print('开始执行系统日历订阅操作: $value');

    try {
      // 订阅时先做权限检查与平台支持判断
      if (value) {
        // 尝试订阅系统日历
        print('尝试订阅系统日历...');

        final hasPermission =
            await PermissionChecker.checkCalendarPermission(context);
        if (!hasPermission) {
          // 恢复状态并提示不支持/未授权
          if (mounted) {
            setState(() {
              _isSubscribeSystemCalendar = false;
            });
          }
          _showClientNotSupportedMessage();
          return;
        }

        await _subscribeToSystemCalendar();
      } else {
        // 取消订阅系统日历
        print('取消订阅系统日历...');
        await _unsubscribeFromSystemCalendar();
      }

      print('系统日历操作完成: $value');

      // 刷新相关数据
      await _refreshCalendarData();

      // 显示成功提示
      _showToggleSuccessMessage(value);

      print('系统日历订阅状态切换成功: $value');
    } catch (e) {
      print('切换系统日历订阅状态失败: $e');

      // 如果是权限插件错误，显示提示信息
      if (e.toString().contains('MissingPluginException')) {
        // 恢复状态并提示不支持
        if (mounted) {
          setState(() {
            _isSubscribeSystemCalendar = !value;
          });
        }
        _showClientNotSupportedMessage();
        return;
      }

      // 其他错误，回滚状态
      if (mounted) {
        setState(() {
          _isSubscribeSystemCalendar = !value;
        });
      }

      // 显示错误提示
      _showToggleErrorMessage();
    }
  }

  // 订阅系统日历
  Future<void> _subscribeToSystemCalendar() async {
    try {
      // TODO: 实现系统日历订阅逻辑
      // 这里可以调用系统日历API来获取事件
      print('订阅系统日历');

      // 模拟获取系统日历事件
      // 在实际实现中，这里应该调用系统日历API

      // 模拟延迟，确保操作完成
      await Future.delayed(Duration(milliseconds: 100));
    } catch (e) {
      print('订阅系统日历失败: $e');
      rethrow;
    }
  }

  // 取消订阅系统日历
  Future<void> _unsubscribeFromSystemCalendar() async {
    try {
      // TODO: 实现取消系统日历订阅逻辑
      print('取消订阅系统日历');

      // 模拟延迟，确保操作完成
      await Future.delayed(Duration(milliseconds: 100));
    } catch (e) {
      print('取消订阅系统日历失败: $e');
      // 抛出异常，让上层处理
      rethrow;
    }
  }

  // 刷新日历数据
  Future<void> _refreshCalendarData() async {
    // 清除缓存，强制重新加载数据
    _cachedContent = null;
    _lastLoadedDate = null;
    context.read<CalendarContentCubit>().refresh();
    // 重新加载当前日期的内容
    final selectedDate = _selectedDay ?? _focusedDay;
    await _loadContentForDate(selectedDate);

    // 触发UI更新
    if (mounted) {
      setState(() {});
    }
  }

  // 显示权限插件错误提示
  void _showPermissionPluginError() {
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('功能暂不可用'),
        content: Text(
          '系统日历权限功能在当前平台暂不可用。\n\n'
          '请确保：\n'
          '1. 应用已正确配置权限插件\n'
          '2. 在支持的平台上运行（iOS/Android）\n'
          '3. 已重新构建应用',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('确定'),
          ),
        ],
      ),
    );
  }

  void _showClientNotSupportedMessage() {
    if (!mounted) return;
    showToastNotification(
      message: '当前客户端不支持或未授予日历权限',
      type: ToastificationType.error,
    );
  }

  // 显示Toggle成功提示
  void _showToggleSuccessMessage(bool isSubscribed) {
    if (!mounted) return;
    showToastNotification(
      message: isSubscribed ? '已订阅系统日历' : '已取消订阅系统日历',
      type: ToastificationType.success,
    );
  }

  // 显示Toggle错误提示
  void _showToggleErrorMessage() {
    if (!mounted) return;
    showToastNotification(
      message: '操作失败，请重试',
      type: ToastificationType.error,
    );
  }

  Future<List<ViewPB>> _getNotesForDate(DateTime date) async {
    try {
      final allViewsResult = await ViewBackendService.getAllViews();

      return await allViewsResult.fold(
        (allViews) async {
          final viewById = {for (final v in allViews.items) v.id: v};

          final documentViews = allViews.items
              .where(
                (view) =>
                    view.layout == ViewLayoutPB.Document &&
                    view.name.isNotEmpty &&
                    !_isSystemView(view.name) &&
                    // 排除祖先链中包含被过滤节点的视图（他人私有空间内的子文档）
                    _isAncestorChainAccessible(view, viewById),
              )
              .toList();

          final selectedDateStart = DateTime(date.year, date.month, date.day);
          final selectedDateEnd = selectedDateStart.add(Duration(days: 1));

          return documentViews.where((view) {
            final createTime = DateTime.fromMillisecondsSinceEpoch(
              view.createTime.toInt() * 1000,
            );
            return createTime.isAfter(selectedDateStart) &&
                createTime.isBefore(selectedDateEnd);
          }).toList();
        },
        (error) async => [],
      );
    } catch (e) {
      return [];
    }
  }

  Future<List<ScheduleItem>> _getSchedulesForDate(DateTime date) async {
    try {
      // 如果视图ID还未设置，等待初始化完成
      if (_currentViewId == null) {
        // 最多等待3秒，避免无限等待
        final deadline = DateTime.now().add(Duration(seconds: 3));
        while (_currentViewId == null && DateTime.now().isBefore(deadline)) {
          await Future.delayed(Duration(milliseconds: 50));
          if (!mounted) return [];
        }
        
        // 如果还是没有设置，返回空列表
        if (_currentViewId == null) {
          print('⚠️ [Calendar] _getSchedulesForDate: viewId 仍未设置');
          return [];
        }
      }

      // 确保视图ID已设置（只在未设置时设置一次，避免重复触发刷新）
      // 注意：即使 currentViewId 已经等于 _currentViewId，也需要确保数据库已初始化
      if (_scheduleModel.currentViewId != _currentViewId) {
        // 同步等待 setViewId 完成（包括数据库初始化）
        await _scheduleModel.setViewIdAsync(_currentViewId!);
      } else if (!_scheduleModel.isDatabaseReady) {
        // 如果视图ID已匹配但数据库还未准备好，等待初始化完成
        print('⚠️ [Calendar] _getSchedulesForDate: 等待数据库初始化...');
        final deadline = DateTime.now().add(Duration(seconds: 3));
        while (!_scheduleModel.isDatabaseReady && DateTime.now().isBefore(deadline)) {
          await Future.delayed(Duration(milliseconds: 50));
          if (!mounted) return [];
        }
      }

      // 如果是过去的日期，自动创建缺失的重复实例
      final today = DateTime.now();
      final todayDateOnly = DateTime(today.year, today.month, today.day);
      final targetDate = DateTime(date.year, date.month, date.day);

      if (targetDate.isBefore(todayDateOnly)) {
        // 自动为过去日期创建缺失的重复待办
        await _scheduleModel.loadDateWithAutoCreate(date);
      }

      // 使用 ScheduleModel.getSchedulesForDate 方法，该方法会自动展开重复日程
      // 数据库回调（onRowsUpdated/onRowsCreated/onRowsDeleted）会自动保持数据同步
      return _scheduleModel.getSchedulesForDate(date);
    } catch (e) {
      print('⚠️ [Calendar] _getSchedulesForDate 异常: $e');
      return [];
    }
  }

  bool _isSystemView(String viewName) {
    final systemViewNames = [
      'Workspace',
      'workspace',
      'Workspace Settings',
      'Getting Started',
      'Welcome',
      'Home',
      'Inbox',
      'Favorites',
      'Trash',
      'Settings',
      'Preferences',
      'Help',
      'About',
    ];
    return systemViewNames.contains(viewName) ||
        viewName.toLowerCase().contains('workspace') ||
        viewName.toLowerCase().contains('system') ||
        viewName.toLowerCase().contains('setting');
  }

  // Rust 层只过滤他人私有空间的根节点，子文档仍存在于 allViews 中。
  // 沿 parentViewId 向上追溯，若遇到不在 viewById 中的非空父节点，
  // 说明祖先已被过滤（属于他人私有空间），应排除。
  bool _isAncestorChainAccessible(ViewPB view, Map<String, ViewPB> viewById) {
    final seen = <String>{};
    String? currentId = view.parentViewId.isEmpty ? null : view.parentViewId;
    while (currentId != null) {
      if (seen.contains(currentId)) break;
      seen.add(currentId);
      final parent = viewById[currentId];
      if (parent == null) return false;
      currentId = parent.parentViewId.isEmpty ? null : parent.parentViewId;
    }
    return true;
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // 使用现有的空页面SVG图标
          FlowySvg(
            FlowySvgs.m_empty_page_xl,
            size: const Size(120, 120),
            color: Theme.of(context).colorScheme.onSurface.withOpacity(0.3),
          ),
          const SizedBox(height: 24),
          // 提示文字
          Text(
            '暂无日记与日程，赶紧创建吧~',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color:
                      Theme.of(context).colorScheme.onSurface.withOpacity(0.6),
                ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoteEditAreaForNote(ViewPB note) {
    // 根据 view 的类型创建对应的插件并展示
    try {
      final plugin = note.plugin();
      // 确保插件已初始化
      plugin.init();

      // 获取 userProfile - 某些插件可能需要用户信息
      UserProfilePB? userProfile;
      try {
        final userWorkspaceBloc = context.read<UserWorkspaceBloc>();
        userProfile = userWorkspaceBloc.state.userProfile;
      } catch (e) {
        debugPrint('[Calendar] Failed to get userProfile: $e');
      }

      return plugin.widgetBuilder.buildWidget(
        context: PluginContext(
          onDeleted: (view, index) {
            // 当文档被删除时，刷新默认视图
            setState(() {
              // 如果被删除的是当前选中的笔记，更新选中状态
              if (_selectedNote?.id == view.id) {
                _selectedNote = null;
                getIt<MenuSharedState>().latestOpenView = null;
              }
            });
            // 刷新日历内容，重新加载当前日期的文档列表
            final selectedDate = _selectedDay ?? _focusedDay;
            _loadContentForDate(selectedDate);
          },
          userProfile: userProfile, // 传入用户配置
        ),
        shrinkWrap: false,
      );
    } catch (e, stackTrace) {
      debugPrint('[Calendar] Error loading view ${note.name} (${note.id}): $e');
      debugPrint('[Calendar] Stack trace: $stackTrace');
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '无法加载视图: ${note.name}',
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 14,
              ),
            ),
            SizedBox(height: 8),
            Text(
              '错误: ${e.toString()}',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).hintColor,
              ),
            ),
          ],
        ),
      );
    }
  }

  Widget _buildNewEventView() {
    return Container(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          // 新建日程顶部工具栏
          Container(
            height: 56,
            padding: EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: Theme.of(context).dividerColor,
                  width: 0.5,
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '新建日程',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                if (_newEventHasUnsavedConfig) ...[
                  TextButton(
                    // 直接走 _checkAndHideNewEventPage，勿再包一层 showSimpleConfirmDialog，
                    // 否则会连续弹出两个相同的「离开」确认框。
                    onPressed: _hideNewEventPage,
                    child: Text(
                      '取消',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () {
                      if (_saveEventCallback != null) {
                        _saveEventCallback!();
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white,
                      padding:
                          EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    ),
                    child: Text(
                      '保存',
                      style: TextStyle(fontSize: 14),
                    ),
                  ),
                ],
              ],
            ),
          ),
          // 新建日程内容
          Expanded(
            child: NewEventPage(
              scheduleModel: _newEventScheduleModel!,
              selectedDate: _selectedDay ?? _focusedDay,
              onEventCreated: _onEventCreated,
              onCancel: _hideNewEventPage,
              onSaveRequested: (saveCallback) {
                _saveEventCallback = saveCallback;
              },
              onHasUnsavedConfigChanged: (hasUnsaved) {
                if (mounted)
                  setState(() => _newEventHasUnsavedConfig = hasUnsaved);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEditEventView() {
    if (_editingSchedule == null) {
      print('⚠️ [Calendar] _buildEditEventView: _editingSchedule 为 null');
      return _buildDefaultView();
    }

    print(
        '📝 [Calendar] _buildEditEventView: 构建编辑页面，schedule.id=${_editingSchedule!.id}, schedule.title=${_editingSchedule!.title}');
    return Container(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          // 编辑日程顶部工具栏
          Container(
            height: 56,
            padding: EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: Theme.of(context).dividerColor,
                  width: 0.5,
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '编辑日程',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                if (_editEventHasUnsavedConfig) ...[
                  TextButton(
                    // 直接走 _checkAndHideEditEventPage，勿再包一层 showSimpleConfirmDialog，
                    // 否则会连续弹出两个相同的「离开」确认框。
                    onPressed: () => _checkAndHideEditEventPage(),
                    child: Text(
                      '取消',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () {
                      if (_saveEventCallback != null) {
                        _saveEventCallback!();
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white,
                      padding:
                          EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    ),
                    child: Text(
                      '保存',
                      style: TextStyle(fontSize: 14),
                    ),
                  ),
                ],
              ],
            ),
          ),
          // 编辑日程内容
          Expanded(
            child: EditEventPage(
              key: ValueKey(_editingSchedule!
                  .id), // 使用 schedule.id 作为 key，确保切换日程时重建 widget
              scheduleModel: _scheduleModel,
              schedule: _editingSchedule!,
              onEventUpdated: _onEventUpdated,
              onEventDeleted: _onEventDeleted,
              onCancel: _checkAndHideEditEventPage,
              onSaved: _hideEditEventPageAfterSave,
              onSaveRequested: (saveCallback) {
                _saveEventCallback = saveCallback;
              },
              onHasUnsavedConfigChanged: (hasUnsaved) {
                if (mounted)
                  setState(() => _editEventHasUnsavedConfig = hasUnsaved);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoteEditArea() {
    if (_selectedNote == null) {
      return Container();
    }

    // 显示加载状态
    if (_isLoadingNote) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('加载笔记中...'),
          ],
        ),
      );
    }

    // 根据 view 的类型创建对应的插件并展示
    try {
      final plugin = _selectedNote!.plugin();
      // 确保插件已初始化
      plugin.init();

      // 获取 userProfile - 某些插件可能需要用户信息
      UserProfilePB? userProfile;
      try {
        final userWorkspaceBloc = context.read<UserWorkspaceBloc>();
        userProfile = userWorkspaceBloc.state.userProfile;
      } catch (e) {
        debugPrint('[Calendar] Failed to get userProfile: $e');
      }

      return plugin.widgetBuilder.buildWidget(
        context: PluginContext(
          onDeleted: (view, index) {
            // 当文档被删除时，关闭编辑区域并通知父组件
            setState(() {
              _selectedNote = null;
              widget.selectedViewNotifier.value = null;
            });
            getIt<MenuSharedState>().latestOpenView = null;
            // 调用父组件的onDeleted回调
            widget.onDeleted?.call(view, index);
            // 刷新日历内容，重新加载当前日期的文档列表
            final selectedDate = _selectedDay ?? _focusedDay;
            _loadContentForDate(selectedDate);
          },
          userProfile: userProfile, // 传入用户配置
        ),
        shrinkWrap: false,
      );
    } catch (e, stackTrace) {
      debugPrint(
          '[Calendar] Error loading view ${_selectedNote!.name} (${_selectedNote!.id}): $e');
      debugPrint('[Calendar] Stack trace: $stackTrace');
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '无法加载视图: ${_selectedNote!.name}',
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 14,
              ),
            ),
            SizedBox(height: 8),
            Text(
              '错误: ${e.toString()}',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).hintColor,
              ),
            ),
          ],
        ),
      );
    }
  }

  Widget _buildTopWidget({
    double height = 50,
    bool inTopTabs = false,
  }) {
    return Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        border: inTopTabs
            ? null
            : Border(
                bottom: BorderSide(
                  color: Theme.of(context).dividerColor,
                  width: 0.5,
                ),
              ),
      ),
      child: ClipRect(
        child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(left: 8),
                      child: Text(
                        '日历',
                        style:
                            Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  // 添加按钮
                  SizedBox(
                    width: 32,
                    height: 32,
                    child: AppFlowyPopover(
                      controller: _addPopoverController,
                      direction: PopoverDirection.bottomWithCenterAligned,
                      child: AFIconButton(
                        icon: Icon(Icons.add, size: 18),
                        onPressed: () => _addPopoverController.show(),
                        tooltip: '添加新内容',
                        padding: EdgeInsets.zero,
                        constraints:
                            BoxConstraints.tightFor(width: 32, height: 32),
                      ),
                      popupBuilder: (context) => _buildAddMenu(),
                    ),
                  ),
                  // 更多选项按钮
                  // SizedBox(
                  //   width: 32,
                  //   height: 32,
                  //   child: AppFlowyPopover(
                  //     controller: _settingsPopoverController,
                  //     direction:
                  //     PopoverDirection.bottomWithCenterAligned,
                  //     child: IconButton(
                  //       icon: Icon(Icons.more_horiz, size: 18),
                  //       onPressed: () =>
                  //           _settingsPopoverController.show(),
                  //       tooltip: '更多选项',
                  //       padding: EdgeInsets.zero,
                  //       constraints: BoxConstraints.tightFor(
                  //           width: 32, height: 32),
                  //     ),
                  //     popupBuilder: (context) =>
                  //         _buildSettingsMenu(),
                  //   ),
                  // ),
                ],
              ),
      ),
    );
  }

  Future<ViewPB> _buildCalendarSpace(WorkspaceService workspaceService) async {
    // 检查私有空间下是否存在“日历”空间
    final privateViewsResult = await workspaceService.getPrivateViews();
    final privateViews = privateViewsResult.fold(
      (views) => views,
      (error) => [],
    );

    // 查找是否已存在“日历”空间
    final calendarSpace = privateViews.firstWhere(
      (view) => view.name == LocaleKeys.calendar_menuName.tr(),
      orElse: () => ViewPB(),
    );

    if (calendarSpace.id.isNotEmpty) {
      // 已存在“日历”空间，使用其ID
      return calendarSpace;
    } else {
      // 不存在“日历”空间，创建新的
      final spaceExtra = {
        ViewExtKeys.isSpaceKey: true,
        ViewExtKeys.spaceIconKey: '📥',
        ViewExtKeys.spaceIconColorKey: '#4A90E2',
        ViewExtKeys.spacePermissionKey: SpacePermission.private.index,
        ViewExtKeys.spaceCreatedAtKey: DateTime.now().millisecondsSinceEpoch,
      };

      final createSpaceResult = await workspaceService.createView(
        name: LocaleKeys.calendar_menuName.tr(),
        viewSection: ViewSectionPB.Private,
        layout: ViewLayoutPB.Document,
        extra: jsonEncode(spaceExtra),
        setAsCurrent: false,
      );

      return createSpaceResult.fold(
        (view) => view,
        (error) {
          throw Exception('创建日历空间失败: $error');
        },
      );
    }
  }

  Widget _buildSidebarToggleButton(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: FullWindowController.isFullWindow,
      builder: (context, isFullWindow, _) {
        if (isFullWindow) {
          return const SizedBox.shrink();
        }

        MenuStatus menuStatus = MenuStatus.expanded;
        try {
          menuStatus = context.select<HomeSettingBloc, MenuStatus>(
                (bloc) => bloc.state.menuStatus,
          );
        } catch (_) {
          // HomeSettingBloc not available
        }

        if (menuStatus == MenuStatus.expanded) {
          return const SizedBox.shrink();
        }

        final color = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6);

        return FlowyTooltip(
          message: LocaleKeys.sideBar_openSidebar.tr(),
          child: SizedBox(
            width: 32,
            height: 32,
            child: FlowyIconButton(
              width: 24,
              icon: FlowySvg(
                FlowySvgs.sidebar_collapse_custom_m,
                size: const Size.square(24),
                color: color,
              ),
              onPressed: () => context.read<HomeSettingBloc>().add(
                const HomeSettingEvent.changeMenuStatus(MenuStatus.expanded),
              ),
            ),
          ),
        );
      },
    );
  }
}

class CalendarPluginConfig implements PluginConfig {
  @override
  bool get creatable => true;
}
