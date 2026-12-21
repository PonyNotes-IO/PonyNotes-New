import 'dart:math' as math;

import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/shared/settings/show_settings.dart';
import 'package:appflowy/workspace/application/settings/settings_dialog_bloc.dart';
import 'package:appflowy/workspace/application/subscription/membership_checker_service.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/widgets/cloud_sync_settings_panel.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-user/workspace.pb.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class SidebarCloudSyncButton extends StatefulWidget {
  const SidebarCloudSyncButton({
    super.key,
    this.isHover = false,
    this.useHighContrastForeground = false,
    this.showUpgradeSpaceButton = true,
    this.showSubscriptionActions = true,
    this.foregroundColorOverride,
    this.onBeforeAction,
    this.buttonSize = 28.0,
    this.iconSize = 24.0,
  });

  final bool isHover;
  final bool useHighContrastForeground;
  final bool showUpgradeSpaceButton;
  final bool showSubscriptionActions;
  final Color? foregroundColorOverride;
  final VoidCallback? onBeforeAction;
  final double buttonSize;
  final double iconSize;

  @override
  State<SidebarCloudSyncButton> createState() => _SidebarCloudSyncButtonState();
}

class _SidebarCloudSyncButtonState extends State<SidebarCloudSyncButton>
    with SingleTickerProviderStateMixin {
  static const Color _enabledCloudSyncColor = Color(0xFF4CAF50);
  static const Color _disabledCloudSyncColor = Colors.grey;

  final GlobalKey _buttonKey = GlobalKey(); // 用于获取按钮位置
  late final AnimationController _rotationController;

  Color? _neutralForeground(BuildContext context) {
    if (widget.foregroundColorOverride != null) {
      return widget.foregroundColorOverride;
    }
    if (widget.useHighContrastForeground) {
      return Theme.of(context).colorScheme.onSurface;
    }
    return widget.isHover ? Colors.white : null;
  }

  double _neutralOpacity() {
    if (widget.foregroundColorOverride != null ||
        widget.useHighContrastForeground ||
        widget.isHover) {
      return 1.0;
    }
    return 0.7;
  }

  /// 会员/订阅信息是否已经请求过，避免在 build 中反复派发。
  ///
  /// 【卡顿根因修复 2026-07-18】见下方 build 中的详细说明：这两个请求在
  /// 本项目部署下**永远不会把状态填上**，若不加此标记就会无限重发。
  bool _subscriptionRequested = false;
  bool _workspaceSubscriptionRequested = false;

  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );
  }

  @override
  void dispose() {
    _rotationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 尝试获取 UserWorkspaceBloc，如果不存在则直接显示按钮
    try {
      final workspaceBloc = context.read<UserWorkspaceBloc>();
      // 使用 BlocBuilder 监听 UserWorkspaceBloc，获取最新的会员订阅信息和云同步开关状态
      return BlocBuilder<UserWorkspaceBloc, UserWorkspaceState>(
        bloc: workspaceBloc,
        builder: (context, workspaceState) {
          // 确保会员信息已加载
          final currentSubscription = workspaceState.currentSubscription;
          final subscriptionInfo = workspaceState.workspaceSubscriptionInfo;
          final isCloudSyncEnabled =
              workspaceState.isCloudSyncEnabled; // 从 Bloc 状态中获取云同步开关状态
          final isQuickEntryUser =
              workspaceState.userProfile.userAuthType != AuthTypePB.Server;

          // 【卡顿根因修复 2026-07-18】此处原先直接在 builder 中派发 bloc 事件，
          // 且只以「状态为 null」作为条件，形成了自持的无限循环：
          //
          //   builder 执行 → subscriptionInfo == null → 派发 fetch 事件
          //     → _onFetchWorkspaceSubscriptionInfo 先 await isBillingEnabled()
          //       （一次 FFI 往返 GetCloudConfig）
          //     → 该函数的白名单只含 beta/test.appflowy.cloud，本项目服务器
          //       api.xiaomabiji.com 永远不在其中 ⇒ 恒定返回 false
          //     → 命中 `if (!enabled) return;` 直接返回，状态永远保持 null
          //     → 任何一次状态变更引起重建 → 回到第一步 → ∞
          //
          // 后果：稳定产生约 29 次/分钟的**纯浪费 FFI 往返**。而 dart-ffi 启用了
          // local_set，所有 FFI 事件串行在同一条线程上，白板保存要和这些请求抢
          // 同一条线程，绘制期间即表现为卡顿、笔迹不跟手。
          // 联网才卡、断网不卡，正是因为断网时这些请求快速失败、重建链路大幅减弱。
          // （实测对照见 runwen-logs/windows{卡顿,不卡}的日志/，
          //   两台同为 1.0.19、同样新建空白板：卡顿端 29 次/分，流畅端 0 次/分。）
          //
          // 修复：① 改为「只请求一次」，杜绝条件永不满足导致的无限重发；
          //       ② 用 addPostFrameCallback 把派发移出 build 阶段，
          //          避免在 build 中触发 bloc 状态变更（Flutter 反模式）。
          final workspaceId = workspaceState.currentWorkspace?.workspaceId;
          final needSubscription =
              currentSubscription == null && !_subscriptionRequested;
          final needWorkspaceSubscription = subscriptionInfo == null &&
              !_workspaceSubscriptionRequested &&
              workspaceId != null &&
              workspaceId.isNotEmpty;

          if (needSubscription || needWorkspaceSubscription) {
            if (needSubscription) _subscriptionRequested = true;
            if (needWorkspaceSubscription) {
              _workspaceSubscriptionRequested = true;
            }
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              if (needSubscription) {
                workspaceBloc.add(
                  UserWorkspaceEvent.fetchCurrentSubscription(),
                );
              }
              if (needWorkspaceSubscription) {
                workspaceBloc.add(
                  UserWorkspaceEvent.fetchWorkspaceSubscriptionInfo(
                    workspaceId: workspaceId,
                  ),
                );
              }
            });
          }

          final membershipStatus = _determineMembershipStatus(
            subscriptionInfo,
            currentSubscription,
          );

          return _buildCloudSyncIcon(
            context,
            () {
              widget.onBeforeAction?.call();
              if (isQuickEntryUser) {
                MembershipCheckerService().showFeatureRestrictedDialog(
                  context,
                  featureName: '云同步功能',
                );
                return;
              }
              _showCloudSyncSettings(
                context,
                subscriptionInfo: subscriptionInfo,
                currentSubscription: currentSubscription,
                isCloudSyncEnabled: isCloudSyncEnabled,
              );
            },
            folderSyncState: workspaceState.folderSyncState,
            isCloudSyncEnabled: isCloudSyncEnabled,
            membershipStatus: membershipStatus,
            hideSyncState: isQuickEntryUser,
          );
        },
      );
    } catch (e) {
      Log.warn('[云同步按钮] UserWorkspaceBloc 不可用: $e');
      return _buildCloudSyncIcon(
        context,
        () {
          widget.onBeforeAction?.call();
          _showCloudSyncSettings(
            context,
            subscriptionInfo: null,
            currentSubscription: null,
            isCloudSyncEnabled: false,
          );
        },
        folderSyncState: null,
        isCloudSyncEnabled: false,
        membershipStatus: CloudSyncMembershipStatus.notSubscribed,
      );
    }
  }

  Future<void> _showCloudSyncSettings(
    BuildContext context, {
    required WorkspaceSubscriptionInfoPB? subscriptionInfo,
    required CurrentSubscription? currentSubscription,
    required bool isCloudSyncEnabled,
  }) async {
    // 获取按钮的位置信息
    final RenderBox? renderBox =
        _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;

    final Offset buttonPosition = renderBox.localToGlobal(Offset.zero);
    final Size buttonSize = renderBox.size;

    Log.info(
      '[云同步] 显示弹框，会员信息状态: subscriptionInfo=${subscriptionInfo?.plan}, currentSubscription=${currentSubscription?.subscription?.planCode}',
    );

    // 判断会员状态
    final membershipStatus = _determineMembershipStatus(
      subscriptionInfo,
      currentSubscription,
    );

    Log.info('[云同步] 判断会员状态: $membershipStatus');

    if (!mounted) return;

    // 保存原始 context，用于后续打开设置对话框
    final originalContext = context;
    UserWorkspaceBloc? workspaceBloc;
    try {
      workspaceBloc = originalContext.read<UserWorkspaceBloc>();
    } catch (e) {
      Log.warn('[云同步弹框] UserWorkspaceBloc 不可用，使用传入的会员信息: $e');
    }

    workspaceBloc?.add(
      UserWorkspaceEvent.fetchCurrentSubscription(forceRefresh: true),
    );

    await showDialog(
      context: context,
      barrierColor: Colors.transparent,
      builder: (BuildContext dialogContext) {
        // 尝试获取 UserWorkspaceBloc，如果存在则监听状态变化
        if (workspaceBloc != null) {
          // 使用 BlocBuilder 监听 UserWorkspaceBloc 状态变化，自动更新会员信息
          return BlocBuilder<UserWorkspaceBloc, UserWorkspaceState>(
            bloc: workspaceBloc,
            builder: (builderContext, state) {
              // 获取最新的会员信息（优先使用状态中的最新数据）
              final latestSubscriptionInfo =
                  state.workspaceSubscriptionInfo ?? subscriptionInfo;
              final latestCurrentSubscription =
                  state.currentSubscription ?? currentSubscription;
              final latestIsCloudSyncEnabled =
                  state.isCloudSyncEnabled; // 从 Bloc 状态中获取最新的云同步开关状态

              // 重新判断会员状态（使用最新的数据）
              final latestMembershipStatus = _determineMembershipStatus(
                latestSubscriptionInfo,
                latestCurrentSubscription,
              );

              Log.info(
                '[云同步弹框] 更新会员信息: subscriptionInfo=${latestSubscriptionInfo?.plan}, currentSubscription=${latestCurrentSubscription?.subscription?.planCode}, status=$latestMembershipStatus, isCloudSyncEnabled=$latestIsCloudSyncEnabled',
              );

              return _buildDialogContent(
                originalContext, // 使用原始 context，用于访问 UserWorkspaceBloc
                dialogContext, // dialog context，用于关闭弹框
                buttonPosition,
                buttonSize,
                latestMembershipStatus,
                latestSubscriptionInfo,
                latestCurrentSubscription,
                latestIsCloudSyncEnabled,
                workspaceBloc,
              );
            },
          );
        }

        // 如果 UserWorkspaceBloc 不存在，使用传入的会员信息
        final membershipStatus = _determineMembershipStatus(
          subscriptionInfo,
          currentSubscription,
        );
        return _buildDialogContent(
          originalContext, // 使用原始 context
          dialogContext,
          buttonPosition,
          buttonSize,
          membershipStatus,
          subscriptionInfo,
          currentSubscription,
          isCloudSyncEnabled,
          null,
        );
      },
    );
  }

  Widget _buildDialogContent(
    BuildContext context, // 原始 context，用于访问 UserWorkspaceBloc
    BuildContext dialogContext, // dialog context，用于关闭弹框
    Offset buttonPosition,
    Size buttonSize,
    CloudSyncMembershipStatus membershipStatus,
    WorkspaceSubscriptionInfoPB? subscriptionInfo,
    CurrentSubscription? currentSubscription,
    bool isCloudSyncEnabled,
    UserWorkspaceBloc? workspaceBloc,
  ) {
    final screenWidth = MediaQuery.sizeOf(dialogContext).width;
    final panelWidth = math.min(320.0, math.max(0.0, screenWidth - 32.0));
    final maxLeft = math.max(16.0, screenWidth - panelWidth - 16.0);
    final panelLeft = buttonPosition.dx.clamp(16.0, maxLeft).toDouble();

    return Stack(
      children: [
        Positioned(
          left: panelLeft,
          top: buttonPosition.dy + buttonSize.height,
          child: Material(
            color: Colors.transparent,
            child: CloudSyncSettingsPanel(
              width: panelWidth,
              isEnabled: isCloudSyncEnabled,
              membershipStatus: membershipStatus,
              subscriptionInfo: subscriptionInfo,
              currentSubscription: currentSubscription,
              showUpgradeSpaceButton: widget.showUpgradeSpaceButton,
              showSubscriptionActions: widget.showSubscriptionActions,
              onToggle: (enabled) {
                // 更新 UserWorkspaceBloc 中的云同步开关状态
                if (workspaceBloc != null) {
                  workspaceBloc.add(
                    UserWorkspaceEvent.updateCloudSyncEnabled(enabled: enabled),
                  );
                  Log.info('[云同步] 更新云同步开关状态: $enabled');
                } else {
                  Log.warn('[云同步] UserWorkspaceBloc 不可用，无法更新云同步开关状态');
                }
                debugPrint('云同步状态: ${enabled ? "已启用" : "已禁用"}');
                Navigator.of(dialogContext).pop();
              },
              onUpgrade: () {
                // 保留普通入口的焦点通知；菜单按钮销毁后使用根导航。
                final settingsContext = mounted
                    ? this.context
                    : Navigator.of(dialogContext, rootNavigator: true).context;
                // 关闭云同步弹框
                Navigator.of(dialogContext).pop();
                // 打开设置对话框，并跳转到会员升级页面
                if (workspaceBloc != null && settingsContext.mounted) {
                  // 使用原始 context（不是 dialogContext）来打开设置对话框
                  final userProfile = workspaceBloc.state.userProfile;
                  showSettingsDialog(
                    settingsContext,
                    userProfile,
                    workspaceBloc,
                    SettingsPage.accountManagement,
                  );
                } else {
                  Log.warn('无法打开设置对话框并跳转到会员升级页面: UserWorkspaceBloc 不可用');
                }
              },
            ),
          ),
        ),
      ],
    );
  }

  /// 判断会员状态
  CloudSyncMembershipStatus _determineMembershipStatus(
    WorkspaceSubscriptionInfoPB? subscriptionInfo,
    CurrentSubscription? currentSubscription,
  ) {
    final subscription = currentSubscription?.subscription;
    final usage = currentSubscription?.usage;

    if (subscription != null &&
        subscription.planCode != null &&
        subscription.planCode!.isNotEmpty) {
      final now = DateTime.now();
      final endDate = subscription.endDate;
      final gracePeriodEnd = subscription.gracePeriodEnd;

      // 1) 降级宽限期：套餐降级后 grace_period_end 尚未过期
      if (subscription.isDowngraded && subscription.isInGracePeriod) {
        return CloudSyncMembershipStatus.gracePeriod;
      }

      // 2) 到期宽限期：订阅已过期，但仍在宽限期内
      if (endDate != null && endDate.isBefore(now)) {
        if (gracePeriodEnd != null && now.isBefore(gracePeriodEnd)) {
          return CloudSyncMembershipStatus.gracePeriod;
        }
        return CloudSyncMembershipStatus.expired;
      }

      // 3) 即将到期：7天内到期（仅付费套餐）
      final planCode = subscription.planCode?.toLowerCase() ?? '';
      final isFreePlan = planCode == 'mfb' || planCode.contains('free');
      if (!isFreePlan && endDate != null) {
        final daysLeft = endDate.difference(now).inDays;
        if (daysLeft <= 7) {
          return CloudSyncMembershipStatus.expiringSoon;
        }
      }

      // 4) 空间已满
      final storageUsedGb = usage?.storageUsedGb;
      final storageTotalGb = usage?.storageTotalGb;
      if (storageUsedGb != null &&
          storageTotalGb != null &&
          storageUsedGb >= storageTotalGb) {
        return CloudSyncMembershipStatus.storageFull;
      }

      // 5) 有效中
      return CloudSyncMembershipStatus.active;
    }

    if (subscriptionInfo != null) {
      return CloudSyncMembershipStatus.active;
    }

    return CloudSyncMembershipStatus.notSubscribed;
  }

  Widget _buildCloudSyncIcon(
    BuildContext context,
    VoidCallback onTap, {
    required FolderSyncStatePB? folderSyncState,
    required bool isCloudSyncEnabled,
    required CloudSyncMembershipStatus membershipStatus,
    bool hideSyncState = false,
  }) {
    if (hideSyncState) {
      return SizedBox.square(
        key: _buttonKey,
        dimension: widget.buttonSize,
        child: FlowyButton(
          useIntrinsicWidth: true,
          margin: EdgeInsets.zero,
          text: FlowySvg(
            FlowySvgs.cloud_sync_m,
            size: Size.square(widget.iconSize),
            color: _neutralForeground(context),
            opacity: _neutralOpacity(),
          ),
          onTap: onTap,
        ),
      );
    }

    final hasWarning =
        membershipStatus == CloudSyncMembershipStatus.expiringSoon ||
            membershipStatus == CloudSyncMembershipStatus.gracePeriod ||
            membershipStatus == CloudSyncMembershipStatus.expired ||
            membershipStatus == CloudSyncMembershipStatus.storageFull;

    if (!isCloudSyncEnabled) {
      if (_rotationController.isAnimating) {
        _rotationController
          ..stop()
          ..reset();
      }

      return SizedBox.square(
        key: _buttonKey,
        dimension: widget.buttonSize,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Center(
              child: FlowyButton(
                useIntrinsicWidth: true,
                margin: EdgeInsets.zero,
                text: FlowySvg(
                  FlowySvgs.cloud_sync_m,
                  size: Size.square(widget.iconSize),
                  color: _disabledCloudSyncColor,
                  opacity: 1.0,
                ),
                onTap: onTap,
              ),
            ),
            if (hasWarning) _buildWarningDot(membershipStatus),
          ],
        ),
      );
    }

    FlowySvgData iconData;
    Color iconColor;
    Color labelColor;
    String labelText;

    if (folderSyncState == null) {
      iconData = FlowySvgs.cloud_sync_m;
      iconColor = _enabledCloudSyncColor;
      labelColor = _enabledCloudSyncColor;
      labelText = LocaleKeys.newSettings_syncState_syncing.tr();
    } else if (folderSyncState.isSyncing) {
      iconData = FlowySvgs.cloud_syncing_m;
      iconColor = _enabledCloudSyncColor;
      labelColor = _enabledCloudSyncColor;
      labelText = LocaleKeys.newSettings_syncState_syncing.tr();
      if (!_rotationController.isAnimating) {
        _rotationController.repeat();
      }
    } else if (folderSyncState.isFinish) {
      iconData = FlowySvgs.cloud_sync_finish_m;
      iconColor = _enabledCloudSyncColor;
      labelColor = _enabledCloudSyncColor;
      labelText = LocaleKeys.newSettings_syncState_synced.tr();
      if (_rotationController.isAnimating) {
        _rotationController
          ..stop()
          ..reset();
      }
    } else {
      iconData = FlowySvgs.cloud_sync_m;
      iconColor = _enabledCloudSyncColor;
      labelColor = _enabledCloudSyncColor;
      labelText = LocaleKeys.newSettings_syncState_syncing.tr();
      if (_rotationController.isAnimating) {
        _rotationController
          ..stop()
          ..reset();
      }
    }

    return SizedBox.square(
      key: _buttonKey,
      dimension: widget.buttonSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Center(
            child: FlowyButton(
              useIntrinsicWidth: true,
              margin: EdgeInsets.zero,
              text: folderSyncState != null && folderSyncState.isSyncing
                  ? RotationTransition(
                      turns: _rotationController,
                      child: FlowySvg(
                        iconData,
                        size: Size.square(widget.iconSize),
                        color: iconColor,
                        opacity: 1.0,
                      ),
                    )
                  : FlowySvg(
                      iconData,
                      size: Size.square(widget.iconSize),
                      color: iconColor,
                      opacity: 1.0,
                    ),
              onTap: onTap,
            ),
          ),
          if (hasWarning) _buildWarningDot(membershipStatus),
        ],
      ),
    );
  }

  Widget _buildStatusLabel(String labelText, Color labelColor) {
    return Container(
      constraints: const BoxConstraints(
        maxWidth: 48.0,
        minWidth: 24.0,
        maxHeight: 14.0,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 5.0, vertical: 1.5),
      decoration: BoxDecoration(
        color: labelColor,
        borderRadius: BorderRadius.circular(7.0),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 2.0,
            offset: const Offset(0, 1.0),
          ),
        ],
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          labelText,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12.0,
            fontWeight: FontWeight.w600,
            height: 1.0,
          ),
          maxLines: 1,
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  Widget _buildWarningDot(CloudSyncMembershipStatus status) {
    Color dotColor;
    switch (status) {
      case CloudSyncMembershipStatus.expiringSoon:
        dotColor = const Color(0xFFFF9800);
      case CloudSyncMembershipStatus.gracePeriod:
        dotColor = const Color(0xFFF57C00);
      case CloudSyncMembershipStatus.expired:
      case CloudSyncMembershipStatus.storageFull:
        dotColor = Colors.red;
      default:
        dotColor = Colors.transparent;
    }
    return Positioned(
      top: -2.0,
      right: -2.0,
      child: Container(
        width: 8.0,
        height: 8.0,
        decoration: BoxDecoration(
          color: dotColor,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white),
        ),
      ),
    );
  }
}
