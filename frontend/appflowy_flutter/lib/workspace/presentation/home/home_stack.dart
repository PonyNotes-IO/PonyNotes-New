import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:appflowy/core/frameless_window.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/blank/blank.dart';
import 'package:appflowy/plugins/space_hub/space_hub_plugin_view.dart';
import 'package:appflowy/plugins/util.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/window_frame_policy.dart';
import 'package:appflowy/shared/window_title_bar.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/startup/tasks/windows.dart';
import 'package:appflowy/util/log_utils.dart';
import 'package:appflowy/util/theme_extension.dart';
import 'package:appflowy/workspace/application/settings/shortcuts/shortcut_registry.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:appflowy/workspace/application/home/home_setting_bloc.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:appflowy/workspace/presentation/home/navigation.dart';
import 'package:appflowy/workspace/presentation/home/page_stack_visibility.dart';
import 'package:appflowy/workspace/presentation/home/stable_visibility.dart';
import 'package:appflowy/workspace/presentation/home/tabs/tabs_manager.dart';
import 'package:appflowy/workspace/presentation/home/toast.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/user_profile.pb.dart';
import 'package:collection/collection.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra/platform_extension.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flowy_infra_ui/style_widget/hover.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/provider.dart';
import 'package:time/time.dart';
import 'package:universal_platform/universal_platform.dart';
import 'package:window_manager/window_manager.dart';

import '../../../user/presentation/reminder/notification_permission_banner.dart';
import 'home_layout.dart';
import 'full_window_controller.dart';
import 'view_panes.dart';

typedef NavigationCallback = void Function(String id);

abstract class HomeStackDelegate {
  void didDeleteStackWidget(ViewPB view, int? index);
}

Color homeContentBackgroundColor(BuildContext context) {
  return Theme.of(context).isLightMode
      ? const Color(0xFFFFFFFF)
      : const Color(0xFF191919);
}

class HomeStack extends StatefulWidget {
  const HomeStack({
    super.key,
    required this.delegate,
    required this.layout,
    required this.userProfile,
  });

  final HomeStackDelegate delegate;
  final HomeLayout layout;
  final UserProfilePB userProfile;

  @override
  State<HomeStack> createState() => _HomeStackState();
}

class _HomeStackState extends State<HomeStack> with WindowListener {
  /// 上一次因窗口获得焦点而整树重建的时间。
  DateTime? _lastFocusRebuildAt;

  /// 窗口失去焦点的时间（用于区分「真正切走再切回」与「内部焦点抖动」）。
  DateTime? _blurredAt;

  /// 失焦时长低于该阈值的 focus 事件视为「内部焦点抖动」，不触发重建。
  ///
  /// 用户真正切走再切回（Alt-Tab、点其它应用）间隔远大于该值；
  /// 而 WebView2 子窗口夺焦引起的 blur→focus 弹跳是毫秒级的。
  static const _focusBounceThreshold = Duration(milliseconds: 250);

  /// 两次焦点重建之间的最小间隔，兜底防止任何未预料的高频 focus 事件打穿。
  static const _focusRebuildThrottle = Duration(milliseconds: 800);

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider<TabsBloc>.value(
      value: getIt<TabsBloc>(),
      child: BlocBuilder<TabsBloc, TabsState>(
        builder: (context, state) => ValueListenableBuilder<bool>(
          valueListenable: FullWindowController.isFullWindow,
          builder: (context, isFullWindow, _) {
            return Stack(
              children: [
                Column(
                  children: [
                    //增加pad端的顶部状态栏高度
                    PlatformInfo.isTablet ? VSpace(MediaQuery.of(context).padding.top) : SizedBox.shrink(),
                    // 注意：避开 macOS 红绿灯按钮的顶部下移【不在这里做】。
                    // 若在此处用 SizedBox 下移整个 Column，会把右侧白板/内容区一起下推，
                    // 深色主题下白板顶部出现黑边。正确做法是只下移“中间栏(文档列表)”——
                    // 见 SpaceHub 的 floatingDocumentListTopInset（space_hub.dart），
                    // 它只作用于文档列表，不影响 rightPanel(白板)。
                    HomeStackStableVisibility(
                      visible: !isFullWindow && _shouldShowTabBar(state),
                      child: _shouldShowTabBar(state)
                          ? Padding(
                              padding: EdgeInsets.only(
                                left: widget.layout.menuSpacing,
                              ),
                              child: Row(
                                children: [
                                  _buildTopTabsLeadingPane(context, state),
                                  Expanded(
                                    child: TabsManager(
                                      onIndexChanged: (index) {
                                        if (state.currentIndex != index) {
                                          // Unfocus editor to hide selection toolbar
                                          FocusScope.of(context).unfocus();

                                          context.read<TabsBloc>().add(
                                                TabsEvent.selectTab(index),
                                              );
                                        }
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    // 工具栏行：在选项卡行下方、文档内容上方，右对齐显示当前标签页的操作按钮。
                    // 必须在 IndexedStack 外部构建，避免同帧内与 SpaceHub 内容并发触发
                    // ValueListenableBuilder 重建导致 "setState during build" 异常。
                    HomeStackStableVisibility(
                      visible: !isFullWindow,
                      child: _buildCurrentTabTrailingActionsRow(context, state),
                    ),
                    Expanded(
                      child: Stack(
                        children: [
                          IndexedStack(
                            index: state.currentIndex,
                            children: state.pageManagers
                                .mapIndexed(
                                  // PageStackVisibility 向子树标注本标签是否为
                                  // 激活项：重量级页面（白板 WebView）据此在转入
                                  // 后台时释放原生资源（D3D 设备/驱动线程），
                                  // 文档类页面不读取此标记，保活行为不变。
                                  (index, pm) => PageStackVisibility(
                                    // ObjectKey(pm) 确保每个子树
                                    // （包括 _PageStackState wantKeepAlive=true）始终与
                                    // 同一个 PageManager 对象绑定。
                                    // 若无此 key，关闭/pin/unpin 标签导致列表位置变化时，
                                    // Flutter 按位置复用状态，旧 pm 的 notifier 被保留
                                    // 在新位置，出现标签名与内容不匹配的错乱问题。
                                    key: ObjectKey(pm),
                                    isActive: index == state.currentIndex,
                                    child: LayoutBuilder(
                                    builder: (context, constraints) {
                                      return Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              children: [
                                                Expanded(
                                                  child: PageStack(
                                                    pageManager: pm,
                                                    delegate: widget.delegate,
                                                    userProfile:
                                                        widget.userProfile,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          HomeStackStableVisibility(
                                            visible: !isFullWindow,
                                            child: SecondaryView(
                                              pageManager: pm,
                                              adaptedPercentageWidth:
                                                  constraints.maxWidth * 3 / 7,
                                            ),
                                          ),
                                        ],
                                      );
                                    },
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                Visibility(
                  visible: UniversalPlatform.isMacOS,
                  child: Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: NotificationPermissionBanner()),
                )
              ],
            );
          },
        ),
      ),
    );
  }

  // 在选项卡行下方、文档内容上方渲染当前标签页的右侧工具栏行。
  // 只构建当前激活标签页的 rightBarItem，且位于 IndexedStack 外部，
  // 避免与 SpaceHub 内容在同一帧并发触发 ValueListenableBuilder 重建。
  Widget _buildCurrentTabTrailingActionsRow(
    BuildContext context,
    TabsState state,
  ) {
    final currentIndex = state.currentIndex;
    if (currentIndex < 0 || currentIndex >= state.pageManagers.length) {
      return const SizedBox.shrink();
    }

    final pm = state.pageManagers[currentIndex];
    return ChangeNotifierProvider.value(
      value: pm.notifier,
      child: Consumer<PageNotifier>(
        builder: (context, notifier, __) {
          final rightBarItem = notifier.plugin.widgetBuilder.rightBarItem;
          if (rightBarItem == null) {
            return const SizedBox.shrink();
          }
          if (rightBarItem is SizedBox &&
              rightBarItem.width == 0 &&
              rightBarItem.height == 0) {
            return const SizedBox.shrink();
          }
          return Container(
            color: homeContentBackgroundColor(context),
            height: HomeSizes.tabBarHeight,
            child: Row(
              children: [
                // 避开 macOS 左上角的红绿灯按钮。
                //
                // 这一行贴着窗口左边缘起排。Tab 栏隐藏时（AI 会话页即如此）它就是
                // 最顶的一行，收起左侧边栏后 leading 落到 x=0，与红绿灯完全重叠 ——
                // 红绿灯是原生窗口按钮、绘制在 Flutter 之上，结果就是「展开侧边栏」
                // 的按钮被盖住、点不到。
                //
                // menuSpacing 由 HomeLayout 统一给出：macOS 且侧栏收起时为 80，
                // 其余情况（侧栏展开、Windows/Linux）为 0，与顶部 Tab 栏用的是
                // 同一个值，避让宽度保持一致。
                //
                // Tab 栏可见时不能再让：那时本行位于 Tab 栏下方，够不着红绿灯，
                // 而 Tab 栏自身已经让过一次（见上方 menuSpacing 的 Padding），
                // 这里再让会把按钮平白往右推 80。
                HSpace(
                  _shouldShowTabBar(state) ? 0.0 : widget.layout.menuSpacing,
                ),
                notifier.plugin.widgetBuilder.topActionBarLeadingItem ??
                    const SizedBox.shrink(),
                const Spacer(),
                Center(child: rightBarItem),
                const SizedBox(
                  width: HomeInsets.topBarTitleHorizontalPadding + 8,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  double _topTabsLeadingWidth(TabsState state) {
    final currentIndex = state.currentIndex;
    if (currentIndex < 0 || currentIndex >= state.pageManagers.length) {
      return 0;
    }

    return state
        .pageManagers[currentIndex].plugin.widgetBuilder.topTabsLeadingWidth;
  }

  bool _shouldShowTabBar(TabsState state) {
    final currentIndex = state.currentIndex;
    if (currentIndex < 0 || currentIndex >= state.pageManagers.length) {
      return true;
    }

    final width = state
        .pageManagers[currentIndex].plugin.widgetBuilder.topTabsLeadingWidth;
    return width > 0;
  }

  Widget _buildTopTabsLeadingPane(BuildContext context, TabsState state) {
    final width = _topTabsLeadingWidth(state);
    if (width <= 0) {
      return const SizedBox.shrink();
    }

    final currentIndex = state.currentIndex;
    final leadingPane =
        currentIndex >= 0 && currentIndex < state.pageManagers.length
            ? state.pageManagers[currentIndex].plugin.widgetBuilder
                .topTabsLeadingPane(context)
            : null;

    return Container(
      width: width,
      height: HomeSizes.tabBarHeight,
      color: homeContentBackgroundColor(context),
      child: leadingPane,
    );
  }

  Widget _buildFullWindowOverlayActions(
    BuildContext context,
    TabsState state,
  ) {
    Widget? fullWindowMoreItem;
    var handlesFullWindowOverlayActionsInternally = false;

    try {
      if (state.currentIndex >= 0 &&
          state.currentIndex < state.pageManagers.length) {
        final pm = state.pageManagers[state.currentIndex];
        handlesFullWindowOverlayActionsInternally =
            pm.plugin.widgetBuilder.handlesFullWindowOverlayActionsInternally;
        final currentMoreItem = pm.plugin.widgetBuilder.fullWindowMoreItem;
        if (currentMoreItem != null) {
          fullWindowMoreItem = ChangeNotifierProvider.value(
            value: pm.notifier,
            child: Consumer<PageNotifier>(
              builder: (_, notifier, __) {
                if (!mounted) {
                  return const SizedBox.shrink();
                }
                return notifier.plugin.widgetBuilder.fullWindowMoreItem ??
                    const SizedBox.shrink();
              },
            ),
          );
        }
      }
    } catch (error, stackTrace) {
      LogUtils.error(
          '[HomeStack] Error building full window overlay actions: $error');
      handlesFullWindowOverlayActionsInternally = false;
    }

    if (handlesFullWindowOverlayActionsInternally) {
      return const SizedBox.shrink();
    }

    return Positioned(
      top: 12,
      right: 12,
      child: SafeArea(
        child: Material(
          color: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xFF111111)
              : Theme.of(context).colorScheme.surface.withValues(alpha: 0.94),
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(999),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (fullWindowMoreItem != null) ...[
                const HSpace(4),
                fullWindowMoreItem,
              ],
              FlowyTooltip(
                message: 'Exit full window',
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: AFIconButton(
                    padding: EdgeInsets.zero,
                    splashRadius: 20,
                    iconSize: 22,
                    icon: Icon(
                      Icons.fullscreen_exit_rounded,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                    onPressed: () {
                      if (mounted) {
                        FullWindowController.exitAndExpandMenu(context);
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildToggleMenuButton(BuildContext context) {
    final textSpan = TextSpan(
      children: [
        TextSpan(
          text: '${LocaleKeys.sideBar_openSidebar.tr()}\n',
          style: context.tooltipTextStyle(),
        ),
        TextSpan(
          text: shortcutLabel(context, 'app.sidebar'),
          style: context
              .tooltipTextStyle()
              ?.copyWith(color: Theme.of(context).hintColor),
        ),
      ],
    );

    return FlowyTooltip(
      richMessage: textSpan,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) {
          final isMenuExpanded = context.read<HomeSettingBloc>().isMenuExpanded;
          final status =
              isMenuExpanded ? MenuStatus.hidden : MenuStatus.expanded;
          context
              .read<HomeSettingBloc>()
              .add(HomeSettingEvent.changeMenuStatus(status));
        },
        child: FlowyHover(
          child: Container(
            width: 24,
            padding: const EdgeInsets.all(4),
            child: FlowySvg(
              FlowySvgs.sidebar_collapse_custom_m,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFullWindowButton(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: FullWindowController.isFullWindow,
      builder: (context, isFullWindow, _) {
        return FlowyTooltip(
          message: isFullWindow ? 'Exit full window' : 'Enter full window',
          child: FlowyHover(
            child: SizedBox(
              width: 28,
              height: 28,
              child: AFIconButton(
                padding: EdgeInsets.zero,
                splashRadius: 16,
                iconSize: 18,
                icon: Icon(
                  isFullWindow
                      ? Icons.fullscreen_exit_rounded
                      : Icons.fullscreen_rounded,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                onPressed: () {
                  if (isFullWindow) {
                    FullWindowController.exitAndExpandMenu(context);
                  } else {
                    FullWindowController.enter();
                  }
                },
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  void onWindowBlur() {
    _blurredAt = DateTime.now();
  }

  @override
  void onWindowFocus() {
    // https://pub.dev/packages/window_manager#windows
    // must call setState once when the window is focused

    // 添加 mounted 检查，避免 dispose 后调用 setState 导致崩溃
    if (!mounted) {
      return;
    }

    // macOS 窗口最小化后长时间再打开时，需要确保窗口正确显示。
    // 该逻辑与下面的重建节流无关，任何 focus 事件都应执行。
    if (Platform.isMacOS) {
      refreshMacOSWindowAfterMinimize();
    }

    // 【卡顿根因修复 2026-07-18】此处原为无条件 setState(() {})，即每个 focus
    // 事件都整树重建 HomeStack（其下即 PageStack → 当前页面，含白板 WebView）。
    //
    // Windows 上白板是 WebView2 承载的 excalidraw，用户在画布上绘制时子窗口会夺取
    // 焦点，Flutter 窗口随即收到 blur→focus 弹跳，于是「绘制 → 夺焦 → onWindowFocus
    // → 整树重建 → WebView 宿主重建 → 再次夺焦」形成自持循环：日志实测每秒 1~2 次、
    // 单次会话 197 次焦点翻转，与 WhiteboardRouter.didUpdateWidget 的 188 次几乎 1:1。
    // 绘制期间反复重建 WebView 宿主，正是「卡顿 / 笔迹不跟手」的直接原因。
    // （见 runwen-logs/log.2026-07-18 与
    //   devops-docs/2026-07-18-白板卡顿与加载慢四处根因定位修复.md）
    //
    // 修复思路：保留 window_manager 在 Windows 上「获得焦点后重绘一次」的本意，
    // 但只对**真正的窗口切换**生效：
    // - 失焦时长 < 250ms 视为内部焦点抖动（WebView2 夺焦），跳过重建；
    // - 再加 800ms 节流兜底，防止任何未预料的高频 focus 事件打穿。
    // 用户 Alt-Tab 切走再切回的间隔远大于这两个阈值，重绘行为不受影响。
    final now = DateTime.now();

    final blurredAt = _blurredAt;
    _blurredAt = null;
    if (blurredAt != null && now.difference(blurredAt) < _focusBounceThreshold) {
      return;
    }

    final lastRebuild = _lastFocusRebuildAt;
    if (lastRebuild != null &&
        now.difference(lastRebuild) < _focusRebuildThrottle) {
      return;
    }
    _lastFocusRebuildAt = now;

    setState(() {});
  }
}

class PageStack extends StatefulWidget {
  const PageStack({
    super.key,
    required this.pageManager,
    required this.delegate,
    required this.userProfile,
  });

  final PageManager pageManager;
  final HomeStackDelegate delegate;
  final UserProfilePB userProfile;

  @override
  State<PageStack> createState() => _PageStackState();
}

class _PageStackState extends State<PageStack>
    with AutomaticKeepAliveClientMixin {
  @override
  Widget build(BuildContext context) {
    super.build(context);

    return Container(
      color: Theme.of(context).colorScheme.surface,
      child: FocusTraversalGroup(
        child: widget.pageManager.stackWidget(
          userProfile: widget.userProfile,
          onDeleted: (view, index) {
            widget.delegate.didDeleteStackWidget(view, index);
          },
        ),
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;
}

class SecondaryView extends StatefulWidget {
  const SecondaryView({
    super.key,
    required this.pageManager,
    required this.adaptedPercentageWidth,
  });

  final PageManager pageManager;
  final double adaptedPercentageWidth;

  @override
  State<SecondaryView> createState() => _SecondaryViewState();
}

class _SecondaryViewState extends State<SecondaryView>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  final overlayController = OverlayPortalController();
  final layerLink = LayerLink();

  late final ValueNotifier<double> widthNotifier;

  late final AnimationController animationController;
  late Animation<double> widthAnimation;
  late final Animation<Offset> offsetAnimation;

  late bool hasSecondaryView;

  CurvedAnimation get curveAnimation => CurvedAnimation(
        parent: animationController,
        curve: Curves.easeOut,
      );

  @override
  void initState() {
    super.initState();
    widget.pageManager.showSecondaryPluginNotifier
        .addListener(onShowSecondaryChanged);
    final width = widget.pageManager.showSecondaryPluginNotifier.value
        ? max(450.0, widget.adaptedPercentageWidth)
        : 0.0;
    widthNotifier = ValueNotifier<double>(width)
      ..addListener(updateWidthAnimation);

    animationController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );

    widthAnimation = Tween<double>(
      begin: 0.0,
      end: width,
    ).animate(curveAnimation);
    offsetAnimation = Tween<Offset>(
      begin: const Offset(1.0, 0.0),
      end: Offset.zero,
    ).animate(curveAnimation);

    widget.pageManager.secondaryNotifier.addListener(onSecondaryViewChanged);
    onSecondaryViewChanged();

    overlayController.show();
  }

  @override
  void dispose() {
    widget.pageManager.showSecondaryPluginNotifier
        .removeListener(onShowSecondaryChanged);
    widget.pageManager.secondaryNotifier.removeListener(onSecondaryViewChanged);
    widthNotifier.dispose();
    animationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isLightMode = Theme.of(context).isLightMode;
    return OverlayPortal(
      controller: overlayController,
      overlayChildBuilder: (context) {
        return ValueListenableBuilder(
          valueListenable: widget.pageManager.showSecondaryPluginNotifier,
          builder: (context, isShowing, child) {
            return CompositedTransformFollower(
              link: layerLink,
              followerAnchor: Alignment.topRight,
              offset: const Offset(0.0, 120.0),
              child: Align(
                alignment: AlignmentDirectional.topEnd,
                child: AnimatedSwitcher(
                  duration: 150.milliseconds,
                  transitionBuilder: (child, animation) {
                    return NonClippingSizeTransition(
                      sizeFactor: animation,
                      axis: Axis.horizontal,
                      axisAlignment: -1,
                      child: child,
                    );
                  },
                  child: isShowing || !hasSecondaryView
                      ? const SizedBox.shrink()
                      : GestureDetector(
                          onTap: () => widget.pageManager
                              .showSecondaryPluginNotifier.value = true,
                          child: Container(
                            height: 36,
                            width: 36,
                            decoration: BoxDecoration(
                              borderRadius: getBorderRadius(),
                              color: Theme.of(context).colorScheme.surface,
                              boxShadow: [
                                BoxShadow(
                                  offset: const Offset(0, 4),
                                  blurRadius: 20,
                                  color: isLightMode
                                      ? const Color(0x1F1F2329)
                                      : Theme.of(context)
                                          .shadowColor
                                          .withValues(alpha: 0.08),
                                ),
                              ],
                            ),
                            child: FlowyHover(
                              style: HoverStyle(
                                borderRadius: getBorderRadius(),
                                border: getBorder(context),
                              ),
                              child: const Center(
                                child: FlowySvg(
                                  FlowySvgs.rename_s,
                                  size: Size.square(16.0),
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
              ),
            );
          },
        );
      },
      child: CompositedTransformTarget(
        link: layerLink,
        child: Container(
          color: Theme.of(context).colorScheme.surface,
          child: FocusTraversalGroup(
            child: ValueListenableBuilder(
              valueListenable: widthNotifier,
              builder: (context, value, child) {
                return AnimatedBuilder(
                  animation: Listenable.merge([
                    widthAnimation,
                    offsetAnimation,
                  ]),
                  builder: (context, child) {
                    return Container(
                      width: widthAnimation.value,
                      alignment: Alignment(
                        offsetAnimation.value.dx,
                        offsetAnimation.value.dy,
                      ),
                      child: OverflowBox(
                        alignment: AlignmentDirectional.centerStart,
                        maxWidth: value,
                        child: SecondaryViewResizer(
                          pageManager: widget.pageManager,
                          notifier: widthNotifier,
                          child: Column(
                            children: [
                              widget.pageManager.stackSecondaryTopBar(value),
                              Expanded(
                                child: widget.pageManager
                                    .stackSecondaryWidget(value),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  BoxBorder getBorder(BuildContext context) {
    final isLightMode = Theme.of(context).isLightMode;
    final borderSide = BorderSide(
      color: isLightMode
          ? const Color(0x141F2329)
          : Theme.of(context).dividerColor,
    );

    return Border(
      left: borderSide,
      top: borderSide,
      bottom: borderSide,
    );
  }

  BorderRadius getBorderRadius() {
    return const BorderRadius.only(
      topLeft: Radius.circular(12.0),
      bottomLeft: Radius.circular(12.0),
    );
  }

  void onSecondaryViewChanged() {
    hasSecondaryView = widget.pageManager.secondaryNotifier.plugin.pluginType !=
        PluginType.blank;
  }

  void onShowSecondaryChanged() async {
    if (widget.pageManager.showSecondaryPluginNotifier.value) {
      widthNotifier.value = max(450.0, widget.adaptedPercentageWidth);
      updateWidthAnimation();
      await animationController.forward();
    } else {
      updateWidthAnimation();
      await animationController.reverse();
      setState(() => widthNotifier.value = 0.0);
    }
  }

  void updateWidthAnimation() {
    widthAnimation = Tween<double>(
      begin: 0.0,
      end: widthNotifier.value,
    ).animate(curveAnimation);
  }

  @override
  bool get wantKeepAlive => true;
}

class SecondaryViewResizer extends StatefulWidget {
  const SecondaryViewResizer({
    super.key,
    required this.pageManager,
    required this.notifier,
    required this.child,
  });

  final PageManager pageManager;
  final ValueNotifier<double> notifier;
  final Widget child;

  @override
  State<SecondaryViewResizer> createState() => _SecondaryViewResizerState();
}

class _SecondaryViewResizerState extends State<SecondaryViewResizer> {
  final overlayController = OverlayPortalController();
  final layerLink = LayerLink();

  bool isHover = false;
  bool isDragging = false;
  Timer? showHoverTimer;

  @override
  void initState() {
    super.initState();
    overlayController.show();
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal(
      controller: overlayController,
      overlayChildBuilder: (context) {
        return CompositedTransformFollower(
          showWhenUnlinked: false,
          link: layerLink,
          targetAnchor: Alignment.center,
          followerAnchor: Alignment.center,
          child: Center(
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              onEnter: (_) {
                showHoverTimer = Timer(const Duration(milliseconds: 500), () {
                  setState(() => isHover = true);
                });
              },
              onExit: (_) {
                showHoverTimer?.cancel();
                setState(() => isHover = false);
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => setState(() => isDragging = true),
                onHorizontalDragUpdate: (details) {
                  final newWidth = MediaQuery.sizeOf(context).width -
                      details.globalPosition.dx;
                  if (newWidth >= 450.0) {
                    widget.notifier.value = newWidth;
                  }
                },
                onHorizontalDragEnd: (_) => setState(() => isDragging = false),
                child: TweenAnimationBuilder(
                  tween: ColorTween(
                    end: isHover || isDragging
                        ? Theme.of(context).colorScheme.primary
                        : Colors.transparent,
                  ),
                  duration: const Duration(milliseconds: 100),
                  builder: (context, color, child) {
                    return SizedBox(
                      width: 11,
                      child: Center(
                        child: Container(
                          color: color,
                          width: 1.6,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CompositedTransformTarget(
            link: layerLink,
            child: Container(
              width: 0.8,
              color: Theme.of(context).dividerColor,
            ),
          ),
          Flexible(child: widget.child),
        ],
      ),
    );
  }
}

class FadingIndexedStack extends StatefulWidget {
  const FadingIndexedStack({
    super.key,
    required this.index,
    required this.children,
    // 鎬ц兘浼樺寲锛氬噺灏戝垏鎹㈠姩鐢绘椂闂达紝浠?250ms 闄嶅埌 100ms
    this.duration = const Duration(milliseconds: 100),
  });

  final int index;
  final List<Widget> children;
  final Duration duration;

  @override
  FadingIndexedStackState createState() => FadingIndexedStackState();
}

class FadingIndexedStackState extends State<FadingIndexedStack> {
  double _targetOpacity = 1;

  @override
  void initState() {
    super.initState();
    initToastWithContext(context);
  }

  @override
  void didUpdateWidget(FadingIndexedStack oldWidget) {
    if (oldWidget.index == widget.index) return;
    _targetOpacity = 0;
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => setState(() => _targetOpacity = 1),
    );
    super.didUpdateWidget(oldWidget);
  }

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      duration: _targetOpacity > 0 ? widget.duration : 0.milliseconds,
      tween: Tween(begin: 0, end: _targetOpacity),
      builder: (_, value, child) => Opacity(opacity: value, child: child),
      child: IndexedStack(index: widget.index, children: widget.children),
    );
  }
}

abstract mixin class NavigationItem {
  String? get viewName;
  Widget get leftBarItem;
  Widget? get rightBarItem => null;
  Widget? get fullWindowMoreItem => null;
  Widget? get topActionBarLeadingItem => null;
  double get topTabsLeadingWidth => 0;
  Widget? topTabsLeadingPane(BuildContext context) => null;
  bool get handlesFullWindowOverlayActionsInternally => false;
  bool get handlesInlineSidebarToggle => false;
  Widget tabBarItem(String pluginId, [bool shortForm = false]);

  NavigationCallback get action => (id) => throw UnimplementedError();
}

class PageNotifier extends ChangeNotifier {
  PageNotifier({Plugin? plugin})
      : _plugin = plugin ?? makePlugin(pluginType: PluginType.blank);

  Plugin _plugin;

  Widget get titleWidget => _plugin.widgetBuilder.leftBarItem;

  Widget tabBarWidget(
    String pluginId, [
    bool shortForm = false,
  ]) {
    if (_plugin.notifier is ViewPluginNotifier) {
      final view = (_plugin.notifier as ViewPluginNotifier).view;
      if (view.isSpace) {
        return const SizedBox.shrink();
      }
    }

    return _plugin.widgetBuilder.tabBarItem(pluginId, shortForm);
  }

  void setPlugin(
    Plugin newPlugin, {
    required bool setLatest,
    bool disposeExisting = true,
  }) {
    // 【2026-08-13 修复：Plugin 实例泄漏导致定时器累积、最终拖垮整个客户端】
    //
    // 原条件是 `newPlugin.id != plugin.id && disposeExisting`。当新旧 plugin 的
    // id 相同时（反复点击同一个空间就会如此，日志中 `opening new SpaceHub` 连续
    // 出现即是），旧实例【不会】被 dispose，但下面仍然执行 `_plugin = newPlugin`
    // 把它替换掉 —— 旧实例就此失去引用，却仍在后台存活。
    //
    // 对 SpaceHubPlugin 而言，泄漏的不只是对象：它在构造时创建了
    // PageAccessLevelBloc，而后者带一个【10 秒轮询】定时器（page_access_level_bloc
    // 第 179 行）。dispose 是取消该定时器的唯一途径，跳过 dispose 就等于每点一次
    // 空间泄漏一个永久轮询。
    //
    // 后果链（2026-08-13 日志实测）：泄漏累积到约 28 个实例后，权限查询达到
    // 约 2.8 次/秒（13 分钟内 getAccessLevel 失败 2666 次）；每次查询都要
    // getCurrentUserProfile → Rust UserDB::get_connection 取一个 SQLite 连接，
    // 于是 max_size=10 的连接池被打满，随后所有取连接的操作卡在
    // r2d2::Pool::get_timeout，而 FFI 跑在 LocalSet 单线程上，整个 Dart↔Rust
    // 通道随之停摆 —— 表现为中间栏一直转圈、断网无效、本地内容也打不开。
    //
    // 正确条件：只要「确实换了实例」且允许 dispose，就必须释放旧的。
    // 用 identical 判断对象本身，而不是比较 id：id 相同但对象不同，正是泄漏点；
    // 而同一个对象重复 setPlugin 时不能 dispose（那会把正在用的实例销毁）。
    //
    // disposeExisting=false 的场景（expandSecondaryPlugin）是把 plugin 移交给
    // 主面板、所有权转移，仍需保留该开关。
    if (!identical(newPlugin, _plugin) && disposeExisting) {
      _plugin.dispose();
    }

    // Set the plugin view as the latest view.
    if (setLatest && newPlugin.id.isNotEmpty) {
      FolderEventSetLatestView(ViewIdPB(value: newPlugin.id)).send();
    }

    _plugin = newPlugin;
    notifyListeners();
  }

  Plugin get plugin => _plugin;
}

// PageManager manages the view for one Tab
class PageManager {
  PageManager();

  final PageNotifier _notifier = PageNotifier();
  final PageNotifier _secondaryNotifier = PageNotifier();
  final viewPanesKey = GlobalKey<ViewPanesState>();

  PageNotifier get notifier => _notifier;
  PageNotifier get secondaryNotifier => _secondaryNotifier;

  bool isPinned = false;

  final showSecondaryPluginNotifier = ValueNotifier(false);

  Plugin get plugin => _notifier.plugin;

  bool get shouldShowInTabBar {
    final notifier = plugin.notifier;
    return notifier is! ViewPluginNotifier || !notifier.view.isSpace;
  }

  void setPlugin(Plugin newPlugin, bool setLatest, [bool init = true]) {
    if (init) {
      newPlugin.init();
    }
    _notifier.setPlugin(newPlugin, setLatest: setLatest);
  }

  void setSecondaryPlugin(Plugin newPlugin) {
    newPlugin.init();
    _secondaryNotifier.setPlugin(newPlugin, setLatest: false);
  }

  void expandSecondaryPlugin() {
    _notifier.setPlugin(_secondaryNotifier.plugin, setLatest: true);
    _secondaryNotifier.setPlugin(
      BlankPagePlugin(),
      setLatest: false,
      disposeExisting: false,
    );
  }

  void showSecondaryPlugin() {
    showSecondaryPluginNotifier.value = true;
  }

  void hideSecondaryPlugin() {
    showSecondaryPluginNotifier.value = false;
  }

  Widget stackTopBar({required HomeLayout layout}) {
    // For some plugins (e.g. File Library) we don't want the global top bar.
    // Return an empty placeholder so the plugin content aligns with the app
    // top area without extra spacing.
    try {
      final pluginType = _notifier.plugin.pluginType;
      if (pluginType == PluginType.fileLibrary ||
          pluginType == PluginType.folder ||
          pluginType == PluginType.calendar ||
          pluginType == PluginType.whiteboard) {
        // Hide the top bar entirely for these plugins so the left sidebar
        // can align directly under the window title bar. Right-side actions
        // are rendered in the WindowTitleBar via rightChildren.
        return const SizedBox.shrink();
      }
    } catch (_) {
      // If anything goes wrong accessing plugin type, fall back to showing the bar.
    }

    return ChangeNotifierProvider.value(
      value: _notifier,
      child: HomeTopBar(layout: layout),
    );
  }

  Widget stackWidget({
    required UserProfilePB userProfile,
    required Function(ViewPB, int?) onDeleted,
  }) {
    return ChangeNotifierProvider.value(
      value: _notifier,
      child: Consumer<PageNotifier>(
        builder: (_, notifier, __) {
          if (notifier.plugin.pluginType == PluginType.blank) {
            return const BlankPage();
          }

          final pluginSandbox = getIt<PluginSandbox>();

          // Check if the plugin type is registered before trying to get its index
          if (!pluginSandbox.hasPlugin(notifier.plugin.pluginType)) {
            // If plugin is not registered yet, show blank page
            // This can happen during initial app load before plugins are fully registered
            return const BlankPage();
          }

          final activePlugin = notifier.plugin;
          final viewNotifier = activePlugin.notifier;
          if (PlatformInfo.isDesktop &&
              viewNotifier is ViewPluginNotifier &&
              !viewNotifier.view.isSpace) {
            return ViewPanes(
              key: viewPanesKey,
              view: viewNotifier.view,
              onActiveViewChanged: (view) {
                if (view.id != plugin.id) setPlugin(view.plugin(), true);
              },
              builder: (context, view) => SpaceHubPluginView(
                key: ValueKey('${view.id}:${view.layout.value}'),
                view: view,
                createPlugin: () => view.plugin(),
                builder: (context, plugin) {
                  final builder = plugin.widgetBuilder;
                  return Padding(
                    padding: builder.contentPadding,
                    child: builder.buildWidget(
                      context: PluginContext(
                        userProfile: userProfile,
                        onDeleted: onDeleted,
                      ),
                      shrinkWrap: false,
                    ),
                  );
                },
              ),
            );
          }
          final activePluginKey =
              ValueKey('${activePlugin.pluginType.name}:${activePlugin.id}');

          return FadingIndexedStack(
            // 同类型不同视图（如多个文档）必须用业务视图 id 隔离整棵子树，
            // 避免 Flutter 在 IndexedStack 内复用旧文档状态而造成标签和内容串线。
            key: activePluginKey,
            index: pluginSandbox.indexOf(activePlugin.pluginType),
            children: pluginSandbox.supportPluginTypes.map(
              (pluginType) {
                if (pluginType == activePlugin.pluginType) {
                  final builder = activePlugin.widgetBuilder;
                  final pluginWidget = builder.buildWidget(
                    context: PluginContext(
                      onDeleted: onDeleted,
                      userProfile: userProfile,
                    ),
                    shrinkWrap: false,
                    data: viewNotifier is ViewPluginNotifier &&
                            viewNotifier.view.isSpace
                        ? {'viewPanesKey': viewPanesKey}
                        : null,
                  );

                  return Padding(
                    key: activePluginKey,
                    padding: builder.contentPadding,
                    child: pluginWidget,
                  );
                }

                return const BlankPage();
              },
            ).toList(),
          );
        },
      ),
    );
  }

  Widget stackSecondaryWidget(double width) {
    return ValueListenableBuilder(
      valueListenable: showSecondaryPluginNotifier,
      builder: (context, value, child) {
        if (width == 0.0) {
          return const SizedBox.shrink();
        }

        return child!;
      },
      child: ChangeNotifierProvider.value(
        value: _secondaryNotifier,
        child: Selector<PageNotifier, PluginWidgetBuilder>(
          selector: (context, notifier) => notifier.plugin.widgetBuilder,
          builder: (_, widgetBuilder, __) {
            return widgetBuilder.buildWidget(
              context: PluginContext(),
              shrinkWrap: false,
            );
          },
        ),
      ),
    );
  }

  Widget stackSecondaryTopBar(double width) {
    return ValueListenableBuilder(
      valueListenable: showSecondaryPluginNotifier,
      builder: (context, value, child) {
        if (width == 0.0) {
          return const SizedBox.shrink();
        }

        return child!;
      },
      child: ChangeNotifierProvider.value(
        value: _secondaryNotifier,
        child: Selector<PageNotifier, PluginWidgetBuilder>(
          selector: (context, notifier) => notifier.plugin.widgetBuilder,
          builder: (_, widgetBuilder, __) {
            return const MoveWindowDetector(
              child: HomeSecondaryTopBar(),
            );
          },
        ),
      ),
    );
  }

  void dispose() {
    _notifier.dispose();
    _secondaryNotifier.dispose();
    showSecondaryPluginNotifier.dispose();
  }
}

class HomeTopBar extends StatefulWidget {
  const HomeTopBar({super.key, required this.layout});

  final HomeLayout layout;

  @override
  State<HomeTopBar> createState() => _HomeTopBarState();
}

class _HomeTopBarState extends State<HomeTopBar>
    with AutomaticKeepAliveClientMixin {
  @override
  Widget build(BuildContext context) {
    super.build(context);

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
      ),
      height: HomeSizes.topBarHeight + HomeInsets.topBarTitleVerticalPadding,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: HomeInsets.topBarTitleHorizontalPadding,
          vertical: HomeInsets.topBarTitleVerticalPadding,
        ),
        child: Row(
          children: [
            HSpace(widget.layout.menuSpacing),
            const Expanded(child: SizedBox.shrink()),
          ],
        ),
      ),
    );
  }

  /// 当侧边栏收起时，在顶部栏左侧显示展开按钮。
  Widget _buildSidebarToggleButton(BuildContext context) {
    return BlocBuilder<HomeSettingBloc, HomeSettingState>(
      buildWhen: (p, c) => p.menuStatus != c.menuStatus,
      builder: (context, state) {
        if (state.menuStatus != MenuStatus.hidden) {
          return const SizedBox.shrink();
        }
        final theme = AppFlowyTheme.of(context);
        final shortcut = shortcutLabel(context, 'app.sidebar');
        final textSpan = TextSpan(
          children: [
            TextSpan(
              text: '${LocaleKeys.sideBar_openSidebar.tr()}\n',
              style: context.tooltipTextStyle(),
            ),
            TextSpan(
              text: shortcut,
              style: context
                  .tooltipTextStyle()
                  ?.copyWith(color: Theme.of(context).hintColor),
            ),
          ],
        );
        return FlowyTooltip(
          richMessage: textSpan,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) {
              context.read<HomeSettingBloc>().collapseMenu();
            },
            child: FlowyHover(
              child: SizedBox(
                width: 24,
                height: 24,
                child: FlowySvg(
                  FlowySvgs.sidebar_collapse_custom_m,
                  color: theme.iconColorScheme.secondary,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  bool get wantKeepAlive => true;
}

class HomeSecondaryTopBar extends StatelessWidget {
  const HomeSecondaryTopBar({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
      ),
      height: HomeSizes.topBarHeight + HomeInsets.topBarTitleVerticalPadding,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: HomeInsets.topBarTitleHorizontalPadding,
          vertical: HomeInsets.topBarTitleVerticalPadding,
        ),
        child: Row(
          children: [
            FlowyIconButton(
              width: 24,
              tooltipText: LocaleKeys.sideBar_closeSidebar.tr(),
              radius: const BorderRadius.all(Radius.circular(8.0)),
              icon: const FlowySvg(
                FlowySvgs.show_menu_s,
                size: Size.square(16),
              ),
              onPressed: () {
                getIt<TabsBloc>().add(const TabsEvent.closeSecondaryPlugin());
              },
            ),
            const HSpace(8.0),
            FlowyIconButton(
              width: 24,
              tooltipText: LocaleKeys.sideBar_expandSidebar.tr(),
              radius: const BorderRadius.all(Radius.circular(8.0)),
              icon: const FlowySvg(
                FlowySvgs.full_view_s,
                size: Size.square(16),
              ),
              onPressed: () {
                getIt<TabsBloc>().add(const TabsEvent.expandSecondaryPlugin());
              },
            ),
            const Expanded(child: SizedBox.shrink()),
          ],
        ),
      ),
    );
  }
}

/// A version of Flutter's built in SizeTransition widget that clips the child
/// more sparingly than the original.
class NonClippingSizeTransition extends AnimatedWidget {
  const NonClippingSizeTransition({
    super.key,
    this.axis = Axis.vertical,
    required Animation<double> sizeFactor,
    this.axisAlignment = 0.0,
    this.fixedCrossAxisSizeFactor,
    this.child,
  })  : assert(
          fixedCrossAxisSizeFactor == null || fixedCrossAxisSizeFactor >= 0.0,
        ),
        super(listenable: sizeFactor);

  /// [Axis.horizontal] if [sizeFactor] modifies the width, otherwise
  /// [Axis.vertical].
  final Axis axis;

  /// The animation that controls the (clipped) size of the child.
  ///
  /// The width or height (depending on the [axis] value) of this widget will be
  /// its intrinsic width or height multiplied by [sizeFactor]'s value at the
  /// current point in the animation.
  ///
  /// If the value of [sizeFactor] is less than one, the child will be clipped
  /// in the appropriate axis.
  Animation<double> get sizeFactor => listenable as Animation<double>;

  /// Describes how to align the child along the axis that [sizeFactor] is
  /// modifying.
  ///
  /// A value of -1.0 indicates the top when [axis] is [Axis.vertical], and the
  /// start when [axis] is [Axis.horizontal]. The start is on the left when the
  /// text direction in effect is [TextDirection.ltr] and on the right when it
  /// is [TextDirection.rtl].
  ///
  /// A value of 1.0 indicates the bottom or end, depending upon the [axis].
  ///
  /// A value of 0.0 (the default) indicates the center for either [axis] value.
  final double axisAlignment;

  /// The factor by which to multiply the cross axis size of the child.
  ///
  /// If the value of [fixedCrossAxisSizeFactor] is less than one, the child
  /// will be clipped along the appropriate axis.
  ///
  /// If `null` (the default), the cross axis size is as large as the parent.
  final double? fixedCrossAxisSizeFactor;

  /// The widget below this widget in the tree.
  ///
  /// {@macro flutter.widgets.ProxyWidget.child}
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final AlignmentDirectional alignment;
    final Edge edge;
    if (axis == Axis.vertical) {
      alignment = AlignmentDirectional(-1.0, axisAlignment);
      edge = switch (axisAlignment) { -1.0 => Edge.bottom, _ => Edge.top };
    } else {
      alignment = AlignmentDirectional(axisAlignment, -1.0);
      edge = switch (axisAlignment) { -1.0 => Edge.right, _ => Edge.left };
    }
    return ClipRect(
      clipper: EdgeRectClipper(edge: edge, margin: 20),
      child: Align(
        alignment: alignment,
        heightFactor: axis == Axis.vertical
            ? max(sizeFactor.value, 0.0)
            : fixedCrossAxisSizeFactor,
        widthFactor: axis == Axis.horizontal
            ? max(sizeFactor.value, 0.0)
            : fixedCrossAxisSizeFactor,
        child: child,
      ),
    );
  }
}

class EdgeRectClipper extends CustomClipper<Rect> {
  const EdgeRectClipper({
    required this.edge,
    required this.margin,
  });

  final Edge edge;
  final double margin;

  @override
  Rect getClip(Size size) {
    return switch (edge) {
      Edge.left =>
        Rect.fromLTRB(0.0, -margin, size.width + margin, size.height + margin),
      Edge.right =>
        Rect.fromLTRB(-margin, -margin, size.width, size.height + margin),
      Edge.top =>
        Rect.fromLTRB(-margin, 0.0, size.width + margin, size.height + margin),
      Edge.bottom => Rect.fromLTRB(-margin, -margin, size.width, size.height),
    };
  }

  @override
  bool shouldReclip(covariant CustomClipper<Rect> oldClipper) => false;
}

enum Edge {
  left,
  top,
  right,
  bottom;

  bool get isHorizontal => switch (this) {
        left || right => true,
        _ => false,
      };

  bool get isVertical => !isHorizontal;
}
