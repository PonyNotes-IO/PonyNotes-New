import 'package:appflowy/features/page_access_level/logic/page_access_level_bloc.dart';
import 'package:appflowy/features/version_history/save_snapshot_button.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/document/presentation/document_collaborators.dart';
import 'package:appflowy/plugins/shared/share/share_button.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/workspace/application/view_info/view_info_bloc.dart';
import 'package:appflowy/workspace/application/sidebar/space/space_bloc.dart';
import 'package:appflowy/workspace/presentation/home/full_window_controller.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:appflowy/workspace/presentation/widgets/favorite_button.dart';
import 'package:appflowy/workspace/presentation/widgets/more_view_actions/more_view_actions.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra/platform_extension.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flowy_infra_ui/style_widget/hover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:universal_platform/universal_platform.dart';

const _floatingActionIconColorLight = Color(0xFF111111);
const _floatingActionIconColorDark = Color(0xFFF3F4F6);

class UnifiedViewTopRightActions extends StatelessWidget {
  const UnifiedViewTopRightActions({
    super.key,
    required this.view,
    this.viewInfoBloc,
    this.pageAccessLevelBloc,
    this.showCollaborators = false,
    this.useFloatingSurface = false,
    this.trailingSpacing = 4,
    this.showShareButton = true,
    this.showFavoriteButton = true,
    this.showFullWindowButton = true,
    this.iconColorOverride,
    this.customActions,
  });

  final ViewPB view;
  final ViewInfoBloc? viewInfoBloc;
  final PageAccessLevelBloc? pageAccessLevelBloc;
  final bool showCollaborators;
  final bool useFloatingSurface;
  final double trailingSpacing;
  final bool showShareButton;
  final bool showFavoriteButton;
  final bool showFullWindowButton;
  final Color? iconColorOverride;
  final List<Widget>? customActions;

  @override
  Widget build(BuildContext context) {
    final safeViewInfoBloc = _viewInfoBlocForView(viewInfoBloc, view);
    final safePageAccessLevelBloc =
        _pageAccessLevelBlocForView(pageAccessLevelBloc, view);

    Widget child = _UnifiedViewTopRightActionsContent(
      view: view,
      viewInfoBloc: safeViewInfoBloc,
      pageAccessLevelBloc: safePageAccessLevelBloc,
      showCollaborators: showCollaborators,
      useFloatingSurface: useFloatingSurface,
      trailingSpacing: trailingSpacing,
      showShareButton: showShareButton,
      showFavoriteButton: showFavoriteButton,
      showFullWindowButton: showFullWindowButton,
      iconColorOverride: iconColorOverride,
      customActions: customActions,
    );

    final bloc = safeViewInfoBloc;
    if (bloc != null) {
      child = BlocProvider<ViewInfoBloc>.value(
        value: bloc,
        child: child,
      );
    }

    final accessLevelBloc = safePageAccessLevelBloc;
    if (accessLevelBloc != null) {
      child = BlocProvider<PageAccessLevelBloc>.value(
        value: accessLevelBloc,
        child: child,
      );
    }

    return child;
  }

  ViewInfoBloc? _viewInfoBlocForView(ViewInfoBloc? bloc, ViewPB view) {
    if (bloc == null || bloc.view.id != view.id) {
      return null;
    }
    return bloc;
  }

  PageAccessLevelBloc? _pageAccessLevelBlocForView(
    PageAccessLevelBloc? bloc,
    ViewPB view,
  ) {
    if (bloc == null || bloc.view.id != view.id) {
      return null;
    }
    return bloc;
  }
}

class _UnifiedViewTopRightActionsContent extends StatefulWidget {
  const _UnifiedViewTopRightActionsContent({
    required this.view,
    required this.viewInfoBloc,
    required this.pageAccessLevelBloc,
    required this.showCollaborators,
    required this.useFloatingSurface,
    required this.trailingSpacing,
    required this.showShareButton,
    required this.showFavoriteButton,
    required this.showFullWindowButton,
    required this.iconColorOverride,
    required this.customActions,
  });

  final ViewPB view;
  final ViewInfoBloc? viewInfoBloc;
  final PageAccessLevelBloc? pageAccessLevelBloc;
  final bool showCollaborators;
  final bool useFloatingSurface;
  final double trailingSpacing;
  final bool showShareButton;
  final bool showFavoriteButton;
  final bool showFullWindowButton;
  final Color? iconColorOverride;
  final List<Widget>? customActions;

  @override
  State<_UnifiedViewTopRightActionsContent> createState() =>
      _UnifiedViewTopRightActionsContentState();
}

class _UnifiedViewTopRightActionsContentState
    extends State<_UnifiedViewTopRightActionsContent> {
  // 缓存 Future，避免 BlocBuilder 重建时 FutureBuilder 重置导致闪烁
  late Future<SpacePermission> _spacePermissionFuture;

  @override
  void initState() {
    super.initState();
    _spacePermissionFuture = _getSpacePermission();
  }

  @override
  void didUpdateWidget(_UnifiedViewTopRightActionsContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.view.id != widget.view.id) {
      _spacePermissionFuture = _getSpacePermission();
    }
  }

  /// 异步获取空间权限（与 ShareButton 逻辑一致）
  Future<SpacePermission> _getSpacePermission() async {
    try {
      if (widget.view.isSpace) {
        return widget.view.spacePermission;
      }
      final ancestorsResult =
          await ViewBackendService.getViewAncestors(widget.view.id);
      return ancestorsResult.fold(
        (ancestors) {
          for (final ancestor in ancestors.items) {
            if (ancestor.isSpace) {
              return ancestor.spacePermission;
            }
          }
          return SpacePermission.publicToAll;
        },
        (_) => SpacePermission.publicToAll,
      );
    } catch (_) {
      return SpacePermission.publicToAll;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final iconColor = widget.iconColorOverride ??
        (widget.useFloatingSurface
            ? _floatingActionIconColor(context)
            : theme.colorScheme.onSurface);
    final themedChild = Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          onSurface: iconColor,
          secondary: theme.brightness == Brightness.dark
              ? const Color(0xFF383838)
              : theme.colorScheme.secondary,
        ),
        // FlowyHover paints the rounded background instead of IconButton's circle.
        hoverColor: Colors.transparent,
        iconTheme: theme.iconTheme.copyWith(color: iconColor),
        tooltipTheme: TooltipThemeData(
          preferBelow: true,
          verticalOffset: HomeSizes.topActionBarItemExtent / 2 + 4,
          waitDuration: const Duration(milliseconds: 300),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(18),
            boxShadow: const [
              BoxShadow(
                color: Color(0x18000000),
                blurRadius: 9,
                offset: Offset(0, 2),
              ),
            ],
          ),
          textStyle: theme.textTheme.bodyMedium?.copyWith(fontSize: 13),
        ),
      ),
      child: IconTheme(
        data: IconThemeData(color: iconColor),
        child: FutureBuilder<SpacePermission>(
          future: _spacePermissionFuture,
          builder: (context, snapshot) {
            final isPrivateSpace = snapshot.data == SpacePermission.private;
            return _buildActions(context, iconColor, isPrivateSpace);
          },
        ),
      ),
    );

    if (!widget.useFloatingSurface) {
      return themedChild;
    }

    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 4, top: 4, bottom: 4),
      child: themedChild,
    );
  }

  Widget _buildActions(
    BuildContext context,
    Color iconColor,
    bool isPrivateSpace,
  ) {
    final note = isHistoryDocument(widget.view);
    final extent = HomeSizes.topActionBarItemExtent;
    final share = [
      if (widget.showShareButton && !isPrivateSpace) ...[
        SizedBox.square(
          dimension: extent,
          child: FlowyHover(
            child: ShareButton(
              key: ValueKey('share_button_${widget.view.id}'),
              view: widget.view,
            ),
          ),
        ),
        const HSpace(4),
      ],
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showCollaborators)
          DocumentCollaborators(
            key: ValueKey('collaborators_${widget.view.id}'),
            width: 120,
            height: extent - 8,
            padding: const EdgeInsets.only(right: 8),
            view: widget.view,
          ),
        if (note)
          SaveSnapshotButton(
            key: ValueKey('snapshot_button_${widget.view.id}'),
            view: widget.view,
          )
        else
          ...share,
        if (widget.showFavoriteButton) ...[
          SizedBox.square(
            dimension: extent,
            child: ViewFavoriteButton(
              key: ValueKey('favorite_button_${widget.view.id}'),
              view: widget.view,
              inactiveColor: iconColor,
              useThemedTooltip: true,
            ),
          ),
          const HSpace(4),
        ],
        if (note) ...share,
        if (_shouldShowFullWindowButton) ...[
          ValueListenableBuilder<bool>(
            valueListenable: FullWindowController.isFullWindow,
            builder: (context, isFullWindow, _) {
              return Tooltip(
                message: isFullWindow
                    ? '\u9000\u51fa\u5e94\u7528\u5185\u5168\u5c4f'
                    : '\u5e94\u7528\u5185\u5168\u5c4f',
                child: SizedBox.square(
                  dimension: extent,
                  child: FlowyButton(
                    margin: EdgeInsets.zero,
                    expandText: false,
                    text: FlowySvg(
                      isFullWindow
                          ? FlowySvgs.app_exit_full_window_m
                          : FlowySvgs.app_full_window_m,
                      size: const Size.square(22),
                      color: iconColor,
                    ),
                    onTap: () {
                      if (isFullWindow) {
                        FullWindowController.exitAndExpandMenu(context);
                      } else {
                        FullWindowController.enter();
                      }
                    },
                  ),
                ),
              );
            },
          ),
          const HSpace(4),
        ],
        Tooltip(
          message: LocaleKeys.button_more.tr(),
          child: MoreViewActions(
            view: widget.view,
            viewInfoBloc: widget.viewInfoBloc ?? _maybeReadViewInfoBloc(context),
            pageAccessLevelBloc: widget.pageAccessLevelBloc ??
                _maybeReadPageAccessLevelBloc(context),
            iconColor: iconColor,
            customActions: widget.customActions ?? const [],
          ),
        ),
        HSpace(widget.trailingSpacing),
      ],
    );
  }

  bool get _shouldShowFullWindowButton {
    final isMobile = UniversalPlatform.isAndroid || UniversalPlatform.isIOS;
    return widget.showFullWindowButton &&
        (!isMobile ||
            widget.view.layout != ViewLayoutPB.Whiteboard ||
            PlatformInfo.isTablet);
  }

  Color _floatingActionIconColor(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? _floatingActionIconColorDark
        : _floatingActionIconColorLight;
  }

  ViewInfoBloc? _maybeReadViewInfoBloc(BuildContext context) {
    try {
      final bloc = context.read<ViewInfoBloc>();
      return bloc.view.id == widget.view.id ? bloc : null;
    } catch (_) {
      return null;
    }
  }

  PageAccessLevelBloc? _maybeReadPageAccessLevelBloc(BuildContext context) {
    try {
      final bloc = context.read<PageAccessLevelBloc>();
      return bloc.view.id == widget.view.id ? bloc : null;
    } catch (_) {
      return null;
    }
  }
}
