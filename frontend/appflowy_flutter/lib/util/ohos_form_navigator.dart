import 'dart:async';

import 'package:appflowy/mobile/application/mobile_router.dart';
import 'package:appflowy/mobile/presentation/chat/mobile_chat_screen.dart';
import 'package:appflowy/mobile/presentation/database/board/mobile_board_screen.dart';
import 'package:appflowy/mobile/presentation/database/mobile_calendar_screen.dart';
import 'package:appflowy/mobile/presentation/database/mobile_grid_screen.dart';
import 'package:appflowy/mobile/presentation/editor/mobile_editor_screen.dart';
import 'package:appflowy/mobile/presentation/home/mobile_home_page.dart';
import 'package:appflowy/mobile/presentation/whiteboard/mobile_whiteboard_screen.dart';
import 'package:appflowy/plugins/space_hub/space_hub.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/startup/tasks/app_widget.dart' show AppGlobals;
import 'package:appflowy/user/presentation/screens/sign_in_screen/sign_in_screen.dart';
import 'package:appflowy/user/presentation/screens/skip_log_in_screen.dart';
import 'package:appflowy/user/presentation/screens/workspace_error_screen.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/presentation/home/desktop_home_screen.dart';
import 'package:appflowy/workspace/presentation/home/menu/menu_shared_state.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:flowy_infra/platform_extension.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// 鸿蒙折叠屏在手机端/桌面端 UI 之间运行期切换。
///
/// 形态变化时：
/// - 手机端 → 桌面端：跳转 `DesktopHomeScreen`，若此前停留在文档/视图页，
///   通过 `TabsBloc` 重新打开同一视图；
/// - 桌面端 → 手机端：跳转 `MobileHomeScreen`，若桌面端当前打开了视图，
///   通过 `pushView` 打开同一个文档/视图。
///
/// 切换只替换外壳页面，文档内容由后端持久化，不丢失当前文档。
class OhosFormNavigator {
  OhosFormNavigator._();

  static OhosDeviceForm? _lastForm;

  /// 在根 Widget 初始化时调用，记录初始形态并监听后续变化。
  static void initialize() {
    if (!PlatformInfo.isOhos) {
      return;
    }
    _lastForm = PlatformInfo.ohosForm;
    PlatformInfo.ohosFormNotifier.addListener(_onFormMaybeChanged);
  }

  static void dispose() {
    PlatformInfo.ohosFormNotifier.removeListener(_onFormMaybeChanged);
  }

  static void _onFormMaybeChanged() {
    final form = PlatformInfo.ohosForm;
    if (_lastForm == form) {
      return;
    }
    _lastForm = form;
    // 形态变化后必须尽快切换路由：不能等到 post-frame，否则旧页面会在
    // PlatformInfo 已翻转为新形态后仍重建（例如桌面文档树按移动分支重建，
    // 缺少 MobileViewPage 提供的 DocumentPageStyleBloc 等 Provider）。
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      _switchUi(form);
    } else {
      scheduleMicrotask(() => _switchUi(form));
    }
  }

  static void _switchUi(OhosDeviceForm form) {
    final context = AppGlobals.rootNavKey.currentContext;
    if (context == null || !context.mounted) {
      return;
    }
    final router = GoRouter.of(context);
    final currentPath = router.routerDelegate.currentConfiguration.uri.path;
    final targetDesktop = form == OhosDeviceForm.tablet ||
        form == OhosDeviceForm.desktop;

    if (targetDesktop) {
      _switchToDesktop(router, currentPath);
    } else {
      _switchToMobile(router, currentPath);
    }
  }

  static void _switchToDesktop(GoRouter router, String currentPath) {
    if (currentPath == DesktopHomeScreen.routeName ||
        _isSharedNonHomeRoute(currentPath)) {
      return;
    }
    // 仅当停留在移动端视图页（文档/表格/看板/日历/白板/AI 对话）时保留文档；
    // 移动端首页或设置页直接切到桌面首页。
    final latest = getIt<MenuSharedState>().latestOpenView;
    final preserveView =
        _isMobileViewRoute(currentPath) && latest != null && latest.id.isNotEmpty
            ? latest
            : null;

    Log.info(
      '[OhosFormNavigator] mobile -> desktop, path=$currentPath, '
      'preserveView=${preserveView?.id}',
    );
    router.go(DesktopHomeScreen.routeName);

    if (preserveView != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!getIt.isRegistered<TabsBloc>()) {
          return;
        }
        DesktopHomeScreen.openLatestView(getIt<TabsBloc>(), preserveView);
      });
    }
  }

  static void _switchToMobile(GoRouter router, String currentPath) {
    if (currentPath != DesktopHomeScreen.routeName) {
      return;
    }
    final preserveView = _currentDesktopView();

    Log.info(
      '[OhosFormNavigator] desktop -> mobile, '
      'preserveView=${preserveView?.id}',
    );
    router.go(MobileHomeScreen.routeName);

    if (preserveView != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final navContext = AppGlobals.rootNavKey.currentContext;
        if (navContext == null || !navContext.mounted) {
          return;
        }
        navContext.pushView(preserveView);
      });
    }
  }

  /// 桌面端当前是否正在展示某个真实视图（排除空白页）。
  static ViewPB? _currentDesktopView() {
    final latest = getIt<MenuSharedState>().latestOpenView;
    if (latest == null || latest.id.isEmpty) {
      return null;
    }
    if (!getIt.isRegistered<TabsBloc>()) {
      return latest.isSpace ? null : latest;
    }
    final tabs = getIt<TabsBloc>();
    final plugin = tabs.state.currentPageManager.plugin;
    if (plugin.pluginType == PluginType.blank) {
      return null;
    }
    // 桌面端 SpaceHub 是空间统一容器，移动端没有它依赖的
    // HomeSettingBloc / DocumentPageStyleBloc 等 Provider，不能直接
    // 把 Space 父视图推到移动端；改为保留当前选中的子视图。
    if (plugin is SpaceHubPlugin) {
      final selected = plugin.currentSelectedView;
      if (selected == null || selected.id.isEmpty || selected.isSpace) {
        return null;
      }
      return selected;
    }
    if (plugin.id != latest.id) {
      return null;
    }
    return latest.isSpace ? null : latest;
  }

  /// 移动端视图类路由（打开具体文档/数据库/白板等）。
  static bool _isMobileViewRoute(String path) {
    return path == MobileDocumentScreen.routeName ||
        path == MobileGridScreen.routeName ||
        path == MobileCalendarScreen.routeName ||
        path == MobileBoardScreen.routeName ||
        path == MobileChatScreen.routeName ||
        path == MobileWhiteboardScreen.routeName;
  }

  /// 根路由 / 登录 / 工作区错误页等共享页面：不打断用户当前流程。
  static bool _isSharedNonHomeRoute(String path) {
    return path == '/' ||
        path == SignInScreen.routeName ||
        path == SkipLogInScreen.routeName ||
        path == WorkspaceErrorScreen.routeName;
  }
}
