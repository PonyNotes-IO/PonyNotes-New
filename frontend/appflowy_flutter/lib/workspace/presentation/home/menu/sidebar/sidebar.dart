import 'dart:async';
import 'dart:io';

import 'package:appflowy/features/version_history/version_history_index_page.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/mobile/presentation/search/view_ancestor_cache.dart';
import 'package:appflowy/plugins/blank/blank.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_unsaved_guard.dart';
import 'package:appflowy/plugins/document/presentation/editor_notification.dart';
import 'package:appflowy/shared/feature_flags.dart';
import 'package:appflowy/shared/loading.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/settings/shortcuts/shortcut_registry.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy/workspace/application/action_navigation/action_navigation_bloc.dart';
import 'package:appflowy/workspace/application/action_navigation/navigation_action.dart';
import 'package:appflowy/workspace/application/command_palette/command_palette_bloc.dart';
import 'package:appflowy/workspace/application/favorite/favorite_bloc.dart';
import 'package:appflowy/workspace/application/favorite/prelude.dart';
import 'package:appflowy/workspace/application/menu/sidebar_sections_bloc.dart';
import 'package:appflowy/workspace/application/recent/cached_recent_service.dart';
import 'package:appflowy/workspace/application/sidebar/billing/sidebar_plan_bloc.dart';
import 'package:appflowy/workspace/application/sidebar/space/space_bloc.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/workspace/application/home/home_bloc.dart';
import 'package:appflowy/workspace/presentation/command_palette/command_palette.dart';
import 'package:appflowy/workspace/presentation/home/full_window_controller.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:appflowy/workspace/presentation/home/hotkeys.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/header/sidebar_top_menu.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_folder.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_entry_style.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/space/sidebar_space.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/space/space_migration.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/workspace/_sidebar_workspace_icon.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/workspace/_sidebar_workspace_menu.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/workspace/workspace_notifier.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/widgets/sidebar_cloud_sync_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/widgets/sidebar_upload_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/footer/sidebar_upgrade_application_button.dart';
import 'package:appflowy/workspace/presentation/notifications/widgets/notification_button.dart';
import 'package:appflowy/workspace/presentation/notifications/number_red_dot.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_file_library_button.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_trash_item.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_settings_button.dart';
import 'package:appflowy/shared/version_checker/version_checker.dart';
import 'package:appflowy/startup/tasks/device_info_task.dart';
import 'package:appflowy/user/application/reminder/reminder_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart'
    hide AFRolePB;
import 'package:appflowy_backend/protobuf/flowy-folder/workspace.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart'
    show AFRolePB, AuthTypePB, UserProfilePB, WorkspaceTypePB;
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra/platform_extension.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flowy_infra_ui/style_widget/hover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:appflowy/workspace/application/home/home_setting_bloc.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:collection/collection.dart';

import '../../../../../startup/plugin/plugin.dart';

Loading? _duplicateSpaceLoading;

/// Home Sidebar is the left side bar of the home page.
///
/// in the sidebar, we have:
///   - user icon, user name
///   - settings
///   - scrollable document list
///   - trash
class HomeSideBar extends StatelessWidget {
  const HomeSideBar({
    super.key,
    required this.userProfile,
    required this.workspaceSetting,
    this.isDrawerMenu = false,
  });

  final UserProfilePB userProfile;

  final WorkspaceLatestPB workspaceSetting;

  final bool isDrawerMenu;

  @override
  Widget build(BuildContext context) {
    // Workspace Bloc: control the current workspace
    //   |
    //   +-- Workspace Menu
    //   |    |
    //   |    +-- Workspace List: control to switch workspace
    //   |    |
    //   |    +-- Workspace Settings
    //   |    |
    //   |    +-- Notification Center
    //   |
    //   +-- Favorite Section
    //   |
    //   +-- Public Or Private Section: control the sections of the workspace
    //   |
    //   +-- Trash Section
    return BlocProvider(
      create: (context) => SidebarPlanBloc()
        ..add(SidebarPlanEvent.init(workspaceSetting.workspaceId, userProfile)),
      child: BlocConsumer<UserWorkspaceBloc, UserWorkspaceState>(
        listenWhen: (prev, curr) =>
            prev.currentWorkspace?.workspaceId !=
            curr.currentWorkspace?.workspaceId,
        listener: (context, state) {
          if (FeatureFlag.search.isOn) {
            // Notify command palette that workspace has changed
            context.read<CommandPaletteBloc>().add(
                  CommandPaletteEvent.workspaceChanged(
                    workspaceId: state.currentWorkspace?.workspaceId,
                  ),
                );
          }

          if (state.currentWorkspace != null) {
            context.read<SidebarPlanBloc>().add(
                  SidebarPlanEvent.changedWorkspace(
                    workspaceId: state.currentWorkspace!.workspaceId,
                  ),
                );
          }

          // Re-initialize workspace-specific services
          getIt<CachedRecentService>().reset();
        },
        // Rebuild the whole sidebar when the current workspace changes
        buildWhen: (previous, current) =>
            previous.currentWorkspace?.workspaceId !=
            current.currentWorkspace?.workspaceId,
        builder: (context, state) {
          if (state.currentWorkspace == null) {
            return const SizedBox.shrink();
          }

          final workspaceId = state.currentWorkspace?.workspaceId ??
              workspaceSetting.workspaceId;
          return MultiBlocProvider(
            providers: [
              BlocProvider.value(value: getIt<ActionNavigationBloc>()),
              BlocProvider(
                create: (_) => SidebarSectionsBloc()
                  ..add(SidebarSectionsEvent.initial(userProfile, workspaceId)),
              ),
              BlocProvider(
                create: (_) => SpaceBloc(
                  userProfile: userProfile,
                  workspaceId: workspaceId,
                )..add(const SpaceEvent.initial(openFirstPage: false)),
              ),
            ],
            child: MultiBlocListener(
              listeners: [
                BlocListener<SidebarSectionsBloc, SidebarSectionsState>(
                  listenWhen: (p, c) =>
                      p.lastCreatedRootView?.id != c.lastCreatedRootView?.id,
                  listener: (context, state) {
                    final view = state.lastCreatedRootView;
                    if (view != null) {
                      if (view.id.isEmpty) {
                        Log.error(
                          'Sidebar: lastCreatedRootView.id is empty, aborting openPlugin',
                        );
                        // Open a blank page as a safe fallback to avoid passing empty id downstream.
                        context.read<TabsBloc>().add(
                              TabsEvent.openPlugin(plugin: BlankPagePlugin()),
                            );
                      } else {
                        context.read<TabsBloc>().openPlugin(view);
                      }
                    }
                  },
                ),
                BlocListener<SpaceBloc, SpaceState>(
                  listenWhen: (prev, curr) =>
                      prev.lastCreatedPage?.id != curr.lastCreatedPage?.id ||
                      prev.isDuplicatingSpace != curr.isDuplicatingSpace ||
                      (prev.currentSpace?.id != curr.currentSpace?.id &&
                          curr.currentSpace?.isSpace == true),
                  listener: (context, state) {
                    final page = state.lastCreatedPage;
                    final currentSpace = state.currentSpace;

                    // 濡傛灉褰撳墠绌洪棿瀛樺湪涓旀槸绌洪棿绫诲瀷瑙嗗浘
                    if (currentSpace != null && currentSpace.isSpace) {
                      // 妫€鏌ュ綋鍓嶆墦寮€鐨勬彃浠舵槸鍚︽槸绌洪棿缁熶竴椤甸潰锛圫paceHubPlugin锛?
                      final tabsBloc = context.read<TabsBloc>();
                      final currentPageManager =
                          tabsBloc.state.currentPageManager;
                      final currentPlugin = currentPageManager.plugin;

                      // SpaceHubPlugin 鐨?id 鏄┖闂寸殑 id锛宲luginType 鏄?folder
                      if (currentPlugin.id == currentSpace.id &&
                          currentPlugin.pluginType == PluginType.folder) {
                        // 褰撳墠宸茬粡鎵撳紑浜嗙┖闂寸粺涓€椤甸潰锛屼笉闇€瑕佸仛浠讳綍鎿嶄綔
                        Log.info(
                          '[SIDEBAR] Space hub is already open, skipping auto-open',
                        );
                        if (state.isDuplicatingSpace) {
                          _duplicateSpaceLoading ??= Loading(context);
                          _duplicateSpaceLoading?.start();
                        } else if (_duplicateSpaceLoading != null) {
                          _duplicateSpaceLoading?.stop();
                          _duplicateSpaceLoading = null;
                        }
                        return;
                      }

                      // 濡傛灉褰撳墠娌℃湁鎵撳紑绌洪棿缁熶竴椤甸潰锛屼笖 lastCreatedPage 鏄┖闂寸殑瀛愯鍥?
                      // 璇存槑杩欐槸閫氳繃 SpaceEvent.open 璁剧疆鐨勶紝搴旇鎵撳紑绌洪棿缁熶竴椤甸潰鑰屼笉鏄枃妗?
                      if (page != null &&
                          page.id.isNotEmpty &&
                          currentSpace.childViews.any((v) => v.id == page.id)) {
                        if (currentPlugin.pluginType == PluginType.blank) {
                          // 浠呭湪绌虹櫧椤甸樁娈佃嚜鍔ㄦ墦寮€绌洪棿缁熶竴椤甸潰锛岄伩鍏嶆姠鍗犲綋鍓嶄笟鍔￠〉闈紙濡傛枃浠跺簱/鏃ュ巻锛?
                          Log.info(
                            '[SIDEBAR] Opening space hub for space: ${currentSpace.name}',
                          );
                          context.read<TabsBloc>().openPlugin(currentSpace);
                        } else {
                          Log.info(
                            '[SIDEBAR] Skip auto-open space hub with page because current plugin is ${currentPlugin.pluginType}',
                          );
                        }
                        if (state.isDuplicatingSpace) {
                          _duplicateSpaceLoading ??= Loading(context);
                          _duplicateSpaceLoading?.start();
                        } else if (_duplicateSpaceLoading != null) {
                          _duplicateSpaceLoading?.stop();
                          _duplicateSpaceLoading = null;
                        }
                        return;
                      }

                      // 濡傛灉绌洪棿鍒氳璁剧疆涓?currentSpace锛屼絾娌℃湁 lastCreatedPage
                      // 璇存槑鏄伐浣滃尯鍒囨崲鍚庤嚜鍔ㄥ姞杞界殑绌洪棿锛屽簲璇ユ墦寮€绌洪棿缁熶竴椤甸潰
                      if (page == null || page.id.isEmpty) {
                        if (currentPlugin.pluginType == PluginType.blank) {
                          Log.info(
                            '[SIDEBAR] Opening space hub after workspace switch: ${currentSpace.name}',
                          );
                          context.read<TabsBloc>().openPlugin(currentSpace);
                        } else {
                          Log.info(
                            '[SIDEBAR] Skip auto-open space hub because current plugin is ${currentPlugin.pluginType}',
                          );
                        }
                        if (state.isDuplicatingSpace) {
                          _duplicateSpaceLoading ??= Loading(context);
                          _duplicateSpaceLoading?.start();
                        } else if (_duplicateSpaceLoading != null) {
                          _duplicateSpaceLoading?.stop();
                          _duplicateSpaceLoading = null;
                        }
                        return;
                      }
                    }

                    // 闈炵┖闂寸被鍨嬫垨鏅€氭枃妗ｇ殑澶勭悊
                    if (page == null || page.id.isEmpty) {
                      // open the blank page
                      context
                          .read<TabsBloc>()
                          .add(TabsEvent.openPlugin(plugin: BlankPagePlugin()));
                    } else {
                      context
                          .read<TabsBloc>()
                          .openPlugin(state.lastCreatedPage!);
                    }

                    if (state.isDuplicatingSpace) {
                      _duplicateSpaceLoading ??= Loading(context);
                      _duplicateSpaceLoading?.start();
                    } else if (_duplicateSpaceLoading != null) {
                      _duplicateSpaceLoading?.stop();
                      _duplicateSpaceLoading = null;
                    }
                  },
                ),
                BlocListener<ActionNavigationBloc, ActionNavigationState>(
                  listenWhen: (_, curr) => curr.action != null,
                  listener: _onNotificationAction,
                ),
                BlocListener<UserWorkspaceBloc, UserWorkspaceState>(
                  listenWhen: (previous, current) =>
                      previous.currentWorkspace?.workspaceId !=
                      current.currentWorkspace?.workspaceId,
                  listener: (context, state) {
                    final currentWorkspace = state.currentWorkspace;
                    if (currentWorkspace != null) {
                      final workspaceId = currentWorkspace.workspaceId;
                      // Keep home data stream in sync with workspace switch.
                      context
                          .read<HomeBloc>()
                          .add(HomeEvent.switchWorkspace(workspaceId));
                      // Reset opened tabs so old workspace pages are not retained.
                      context
                          .read<TabsBloc>()
                          .add(TabsEvent.switchWorkspace(workspaceId));

                      // 褰撳伐浣滃尯鍒囨崲鏃讹紝鍒锋柊渚ц竟鏍忓尯鍩燂紙鍖呮嫭"鎴戠殑绌洪棿"锛?
                      context.read<SidebarSectionsBloc>().add(
                            SidebarSectionsEvent.reset(
                              userProfile,
                              workspaceId,
                            ),
                          );
                    }

                    final actionType = state.actionResult?.actionType;

                    if (actionType == WorkspaceActionType.create ||
                        actionType == WorkspaceActionType.delete ||
                        actionType == WorkspaceActionType.open) {
                      if (context.read<SpaceBloc>().state.spaces.isEmpty) {
                        context.read<SidebarSectionsBloc>().add(
                              SidebarSectionsEvent.reload(
                                userProfile,
                                state.currentWorkspace?.workspaceId ??
                                    workspaceSetting.workspaceId,
                              ),
                            );
                      } else {
                        context.read<SpaceBloc>().add(
                              SpaceEvent.reset(
                                userProfile,
                                state.currentWorkspace?.workspaceId ??
                                    workspaceSetting.workspaceId,
                                true,
                              ),
                            );
                      }

                      context
                          .read<FavoriteBloc>()
                          .add(const FavoriteEvent.fetchFavorites());
                    }
                  },
                ),
              ],
              child: _SidebarHotKeyActions(
                child: _Sidebar(
                  userProfile: userProfile,
                  isDrawerMenu: isDrawerMenu,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _onNotificationAction(
    BuildContext context,
    ActionNavigationState state,
  ) {
    final action = state.action;
    if (action?.type == ActionType.openView) {
      final view = action!.arguments?[ActionArgumentKeys.view];
      if (view != null) {
        final Map<String, dynamic> arguments = {};
        final nodePath = action.arguments?[ActionArgumentKeys.nodePath];
        if (nodePath != null) {
          arguments[PluginArgumentKeys.selection] = Selection.collapsed(
            Position(path: [nodePath]),
          );
        }

        checkForSpace(
          context.read<SpaceBloc>(),
          view,
          () => openView(action, context, view, arguments),
        );
        openView(action, context, view, arguments);
      }
    }
  }

  Future<void> checkForSpace(
    SpaceBloc spaceBloc,
    ViewPB view,
    VoidCallback afterOpen,
  ) async {
    /// open space
    final acestorCache = getIt<ViewAncestorCache>();
    final ancestor = await acestorCache.getAncestor(view.id);
    if (ancestor?.ancestors.isEmpty ?? true) return;
    final firstAncestor = ancestor!.ancestors.first;
    if (firstAncestor.id != spaceBloc.state.currentSpace?.id) {
      final space =
          (await ViewBackendService.getView(firstAncestor.id)).toNullable();
      if (space != null) {
        // Log.info( // PonyNotes: 鍏抽棴闈炵櫧鏉挎棩蹇?
        //   'Switching space from (${firstAncestor.name}-${firstAncestor.id}) to (${space.name}-${space.id})',
        // );
        spaceBloc.add(SpaceEvent.open(space: space, afterOpen: afterOpen));
      }
    }
  }

  void openView(
    NavigationAction action,
    BuildContext context,
    ViewPB view,
    Map<String, dynamic> arguments,
  ) {
    final blockId = action.arguments?[ActionArgumentKeys.blockId];
    if (blockId != null) {
      arguments[PluginArgumentKeys.blockId] = blockId;
    }

    final rowId = action.arguments?[ActionArgumentKeys.rowId];
    if (rowId != null) {
      arguments[PluginArgumentKeys.rowId] = rowId;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) {
        context.read<TabsBloc>().openPlugin(view, arguments: arguments);
      }
    });
  }
}

/// The sidebar owns the state required to create a page or switch spaces.
/// Keeping these listeners here ensures global home shortcuts remain active
/// even when the legacy sidebar button/widget is not mounted.
class _SidebarHotKeyActions extends StatefulWidget {
  const _SidebarHotKeyActions({required this.child});

  final Widget child;

  @override
  State<_SidebarHotKeyActions> createState() => _SidebarHotKeyActionsState();
}

class _SidebarHotKeyActionsState extends State<_SidebarHotKeyActions> {
  @override
  void initState() {
    super.initState();
    createNewPageNotifier.addListener(_createNewPage);
    switchToTheNextSpace.addListener(_switchToNextSpace);
  }

  @override
  void dispose() {
    createNewPageNotifier.removeListener(_createNewPage);
    switchToTheNextSpace.removeListener(_switchToNextSpace);
    super.dispose();
  }

  void _createNewPage() {
    final workspaceState = context.read<UserWorkspaceBloc>().state;
    if (workspaceState.currentUserRole == AFRolePB.Guest) {
      return;
    }

    final section = workspaceState.isCollabWorkspaceOn
        ? ViewSectionPB.Private
        : ViewSectionPB.Public;
    final spaceBloc = context.read<SpaceBloc>();
    if (spaceBloc.state.spaces.isNotEmpty) {
      spaceBloc.add(
        SpaceEvent.createPage(
          name: ViewLayoutPB.Document.defaultName,
          index: 0,
          layout: ViewLayoutPB.Document,
          openAfterCreate: true,
        ),
      );
    } else {
      context.read<SidebarSectionsBloc>().add(
            SidebarSectionsEvent.createRootViewInSection(
              name: ViewLayoutPB.Document.defaultName,
              viewSection: section,
              index: 0,
            ),
          );
    }
  }

  void _switchToNextSpace() {
    context.read<SpaceBloc>().add(const SpaceEvent.switchToNextSpace());
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Sidebar extends StatefulWidget {
  const _Sidebar({
    required this.userProfile,
    required this.isDrawerMenu,
  });

  final UserProfilePB userProfile;

  final bool isDrawerMenu;

  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  final _scrollController = ScrollController();
  Timer? _scrollDebounce;
  bool _isScrolling = false;
  final _isHovered = ValueNotifier(false);
  final _scrollOffset = ValueNotifier<double>(0);

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScrollChanged);
  }

  @override
  void dispose() {
    _scrollDebounce?.cancel();
    _scrollController.removeListener(_onScrollChanged);
    _scrollController.dispose();
    _scrollOffset.dispose();
    _isHovered.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const menuHorizontalInset = EdgeInsets.symmetric(
      horizontal: HomeInsets.sidebarHorizontalPadding,
    );
    return MouseRegion(
      onEnter: (_) => _isHovered.value = true,
      onExit: (_) => _isHovered.value = false,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          border: Border(
            right: BorderSide(color: Theme.of(context).dividerColor),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            //增加pad端的顶部状态栏高度
            PlatformInfo.isTablet ? VSpace(MediaQuery.of(context).padding.top) : SizedBox.shrink(),
            // top menu (hide on Windows)
            Platform.isMacOS
                ? Padding(
                    padding: menuHorizontalInset,
                    child: SidebarTopMenu(
                      isSidebarOnHover: _isHovered,
                    ),
                  )
                : HSpace(HomeInsets.topBarTitleHorizontalPadding),
            // PonyNotes custom header
            Container(
              height: Platform.isWindows
                  ? HomeSizes.workspaceSectionHeight + 6
                  : HomeSizes.workspaceSectionHeight,
              padding: menuHorizontalInset - const EdgeInsets.only(right: 6),
              child: _PonyNotesHeader(
                userProfile: widget.userProfile,
                isDrawerMenu: widget.isDrawerMenu,
              ),
            ),
            if (FeatureFlag.search.isOn) ...[
              const VSpace(sidebarSearchTopGap),
              Container(
                padding: menuHorizontalInset,
                height: HomeSizes.searchSectionHeight,
                child: const _SidebarSearchButton(),
              ),
            ],

            // scrollable document list
            const VSpace(sidebarSearchToEntryGroupGap),
            _renderFolderOrSpace(menuHorizontalInset),
            const VSpace(8),
            _renderUpgradeSpaceButton(menuHorizontalInset),
            _buildUpgradeApplicationButton(menuHorizontalInset),
            // Keep account actions outside the scrollable document list.
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: HomeInsets.sidebarHorizontalPadding,
              ).copyWith(bottom: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: const [
                  SidebarFileLibraryButton.cloud(),
                  SidebarTrashItem(),
                  SidebarSettingsButton(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _renderFolderOrSpace(EdgeInsets menuHorizontalInset) {
    final spaceState = context.read<SpaceBloc>().state;
    final workspaceState = context.read<UserWorkspaceBloc>().state;

    if (!spaceState.isInitialized) {
      // Log.debug('SpaceBloc not initialized, showing empty widget'); // PonyNotes: 鍏抽棴闈炵櫧鏉挎棩蹇?
      return const SizedBox.shrink();
    }

    // there's no space or the workspace is not collaborative,
    // show the folder section (Workspace, Private, Personal)
    // otherwise, show the space
    final sidebarSectionBloc = context.watch<SidebarSectionsBloc>();
    final containsSpace = sidebarSectionBloc.state.containsSpace;

    if (containsSpace && spaceState.spaces.isEmpty) {
      context.read<SpaceBloc>().add(const SpaceEvent.didReceiveSpaceUpdate());
    }

    final shouldShowFolder = !containsSpace ||
        spaceState.spaces.isEmpty ||
        !workspaceState.isCollabWorkspaceOn;

    // Log.debug( // PonyNotes: 鍏抽棴闈炵櫧鏉挎棩蹇?
    //   'Sidebar render decision: containsSpace=$containsSpace, '
    //   'spaces.length=${spaceState.spaces.length}, '
    //   'isCollabWorkspaceOn=${workspaceState.isCollabWorkspaceOn}, '
    //   'shouldShowFolder=$shouldShowFolder',
    // );

    return shouldShowFolder
        ? Expanded(
            child: Padding(
              padding: menuHorizontalInset - const EdgeInsets.only(right: 6),
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(right: 6),
                controller: _scrollController,
                physics: const ClampingScrollPhysics(),
                child: SidebarFolder(
                  userProfile: widget.userProfile,
                  isHoverEnabled: !_isScrolling,
                ),
              ),
            ),
          )
        : Expanded(
            child: Padding(
              padding: menuHorizontalInset - const EdgeInsets.only(right: 6),
              child: FlowyScrollbar(
                controller: _scrollController,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(right: 6),
                  controller: _scrollController,
                  physics: const ClampingScrollPhysics(),
                  child: SidebarSpace(
                    userProfile: widget.userProfile,
                    isHoverEnabled: !_isScrolling,
                  ),
                ),
              ),
            ),
          );
  }

  Widget _renderUpgradeSpaceButton(EdgeInsets menuHorizontalInset) {
    final spaceState = context.watch<SpaceBloc>().state;
    final workspaceState = context.read<UserWorkspaceBloc>().state;
    return !spaceState.shouldShowUpgradeDialog ||
            !workspaceState.isCollabWorkspaceOn
        ? const SizedBox.shrink()
        : Padding(
            padding: menuHorizontalInset +
                const EdgeInsets.only(
                  left: 4.0,
                  right: 4.0,
                  top: 8.0,
                ),
            child: const SpaceMigration(),
          );
  }

  Widget _buildUpgradeApplicationButton(EdgeInsets menuHorizontalInset) {
    return ValueListenableBuilder(
      valueListenable: ApplicationInfo.latestVersionNotifier,
      builder: (context, latestVersion, _) {
        if (!ApplicationInfo.isUpdateAvailable) {
          return const SizedBox.shrink();
        }

        return FutureBuilder<bool>(
          future: _shouldShowUpdateBanner(latestVersion),
          builder: (context, snapshot) {
            if (!snapshot.hasData || !snapshot.data!) {
              return const SizedBox.shrink();
            }

            return Padding(
              padding: menuHorizontalInset +
                  const EdgeInsets.only(
                    left: 4.0,
                    right: 4.0,
                    top: 8.0,
                  ),
              child: SidebarUpgradeApplicationButton(
                onUpdateButtonTap: () async {
                  await versionChecker.checkForUpdate();
                },
                onCloseButtonTap: () async {
                  await _dismissUpdateBanner(latestVersion);
                },
              ),
            );
          },
        );
      },
    );
  }

  Future<bool> _shouldShowUpdateBanner(String version) async {
    final prefs = await SharedPreferences.getInstance();
    final dismissedVersion = prefs.getString('dismissed_update_version');
    return dismissedVersion != version;
  }

  Future<void> _dismissUpdateBanner(String version) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('dismissed_update_version', version);
    // 瑙﹀彂閲嶅缓浠ラ殣钘忔í骞?
    if (mounted) {
      setState(() {});
    }
  }

  void _onScrollChanged() {
    setState(() => _isScrolling = true);

    _scrollDebounce?.cancel();
    _scrollDebounce =
        Timer(const Duration(milliseconds: 300), _setScrollStopped);

    _scrollOffset.value = _scrollController.offset;
  }

  void _setScrollStopped() {
    if (mounted) {
      setState(() => _isScrolling = false);
    }
  }
}

class _SidebarSearchButton extends StatelessWidget {
  const _SidebarSearchButton();

  void _openSearch(BuildContext context) {
    EditorNotification.exitEditing().post();
    final workspaceBloc = context.read<UserWorkspaceBloc?>();
    final spaceBloc = context.read<SpaceBloc?>();
    CommandPalette.of(context).toggle(
      workspaceBloc: workspaceBloc,
      spaceBloc: spaceBloc,
    );
  }

  @override
  Widget build(BuildContext context) {
    final paletteShortcut = shortcutLabel(context, 'app.palette');
    final searchLabel = PlatformInfo.isTablet || paletteShortcut.isEmpty
        ? LocaleKeys.search_label.tr()
        : '${LocaleKeys.search_label.tr()} ($paletteShortcut)';
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final searchBackgroundColor =
        isDarkMode ? const Color(0xFF2C2C2C) : Colors.white;
    final searchBorderColor =
        isDarkMode ? const Color(0xFF3A3A3A) : const Color(0xFFE9E9E9);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openSearch(context),
        child: Container(
          width: double.infinity,
          height: HomeSizes.searchSectionHeight,
          decoration: BoxDecoration(
            color: searchBackgroundColor,
            borderRadius: BorderRadius.circular(HomeRadii.input),
            border: Border.all(
              color: searchBorderColor,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              const FlowySvg(
                FlowySvgs.search_s,
                size: Size.square(16),
              ),
              const HSpace(8),
              Expanded(
                child: FlowyText.regular(
                  searchLabel,
                  fontSize: 14,
                  color: const Color(0xFF7A7A7A),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PonyNotesHeader extends StatefulWidget {
  const _PonyNotesHeader({
    required this.userProfile,
    required this.isDrawerMenu,
  });

  final UserProfilePB userProfile;

  final bool isDrawerMenu;

  @override
  State<_PonyNotesHeader> createState() => _PonyNotesHeaderState();
}

class _PonyNotesHeaderState extends State<_PonyNotesHeader> {
  static const double _syncActionCollapseWidth =
      HomeSizes.maximumSidebarWidth - 32.0;
  static const Duration _headerActionsCloseDelay = Duration(milliseconds: 250);
  static const Color _headerActionsPopupDarkBackgroundColor = Color(0xFF111111);
  static const Color _headerActionsPopupDarkForegroundColor = Color(0xFFF5F5F5);
  static const Color _headerActionsPopupLightForegroundColor =
      Color(0xFF2B2B2B);
  static const double _headerActionsPopupWidth = 148.0;
  static const double _headerActionsPopupHistoryWidth = 178.0;
  static const double _headerActionsPopupHeight = 50.0;
  static const double _headerActionsPopupButtonSize = 30.0;
  static const double _headerActionsPopupIconSize = 20.0;
  static const double _headerActionsPopupGap = 12.0;

  final PopoverController _popoverController = PopoverController();
  final PopoverController _headerActionsPopoverController = PopoverController();
  Timer? _headerActionsCloseTimer;
  // 用于跟踪鼠标是否在按钮或弹出菜单区域内，避免闪烁
  bool _isMouseInHeaderActionsArea = false;
  // 用于跟踪头部操作弹出菜单是否正在显示
  bool _isHeaderActionsPopoverVisible = false;
  // 用于标记收起按钮是否刚被点击，避免触发"..."按钮弹窗
  bool _isCollapseButtonTapped = false;
  static const int _maxInvitationWorkspaceRetryCount = 3;
  int _invitationWorkspaceRetryCount = 0;

  @override
  void initState() {
    super.initState();
    // Ensure reminder state is warm before the compact popup renders badges.
    // 预热提醒状态，避免紧凑悬浮条首次渲染时徽标链路缺失。
    getIt<ReminderBloc>().add(const ReminderEvent.started());
    openWorkspaceNotifier.addListener(_openWorkspaceFromInvitation);
    // 深链可能早于侧边栏挂载，初始化时消费尚未处理的通知。
    _openWorkspaceFromInvitation();
  }

  void _cancelHeaderActionsCloseTimer() {
    _headerActionsCloseTimer?.cancel();
    _headerActionsCloseTimer = null;
  }

  void _scheduleHeaderActionsClose() {
    _cancelHeaderActionsCloseTimer();
    _headerActionsCloseTimer = Timer(_headerActionsCloseDelay, () {
      if (!mounted) {
        return;
      }
      _headerActionsPopoverController.close();
    });
  }

  @override
  void dispose() {
    _cancelHeaderActionsCloseTimer();
    openWorkspaceNotifier.removeListener(_openWorkspaceFromInvitation);
    super.dispose();
  }

  void _openWorkspaceFromInvitation() {
    final value = openWorkspaceNotifier.value;
    final workspaceId = value?.workspaceId;
    final email = value?.email;

    if (workspaceId == null || workspaceId.isEmpty) {
      return;
    }

    final workspaceBloc = context.read<UserWorkspaceBloc>();
    final state = workspaceBloc.state;
    if (state.currentWorkspace?.workspaceId == workspaceId) {
      Log.info('[Workspace] Invitation target is already open: $workspaceId');
      openWorkspaceNotifier.value = null;
      _invitationWorkspaceRetryCount = 0;
      return;
    }

    if (email != null &&
        email.isNotEmpty &&
        email != widget.userProfile.email) {
      Log.info(
        '[Workspace] Invitation email does not match current user: $email',
      );
      return;
    }

    final workspace = state.workspaces.firstWhereOrNull(
      (item) => item.workspaceId == workspaceId,
    );
    if (workspace == null) {
      Log.info(
        '[Workspace] Invitation target not loaded, refreshing workspaces',
      );
      workspaceBloc.add(
        // 仅刷新列表，由当前通知的重试回调打开，避免旧请求再次切换工作区。
        UserWorkspaceEvent.fetchWorkspaces(),
      );

      Future.delayed(
        Duration(milliseconds: 250 + _invitationWorkspaceRetryCount * 250),
        () {
          if (!mounted ||
              !identical(openWorkspaceNotifier.value, value)) {
            return;
          }
          if (_invitationWorkspaceRetryCount >=
              _maxInvitationWorkspaceRetryCount) {
            openWorkspaceNotifier.value = null;
            _invitationWorkspaceRetryCount = 0;
            Log.error(
              '[Workspace] Failed to open invitation workspace: $workspaceId',
            );
            showToastNotification(
              message: LocaleKeys.workspace_notFoundError.tr(),
              type: ToastificationType.error,
            );
            return;
          }
          _invitationWorkspaceRetryCount++;
          _openWorkspaceFromInvitation();
        },
      );
      return;
    }

    workspaceBloc.add(
      UserWorkspaceEvent.openWorkspace(
        workspaceId: workspaceId,
        workspaceType: workspace.workspaceType,
      ),
    );
    openWorkspaceNotifier.value = null;
    _invitationWorkspaceRetryCount = 0;
  }

  bool _shouldCollapseSyncActions(HomeSettingState state) {
    if (widget.isDrawerMenu) {
      return true;
    }

    final currentWidth = HomeSizes.minimumSidebarWidth + state.resizeOffset;
    return currentWidth <= _syncActionCollapseWidth;
  }

  bool get _showVersionHistory =>
      !widget.isDrawerMenu &&
      (Platform.isMacOS || Platform.isWindows) &&
      widget.userProfile.userAuthType != AuthTypePB.Local;

  Widget _buildVersionHistoryButton(
    BuildContext context, {
    Color? foregroundColor,
  }) {
    final tooltip = 'versionHistory.title'.tr();
    return IconButton(
      tooltip: tooltip,
      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
      padding: EdgeInsets.zero,
      icon: Icon(Icons.history, size: 20, color: foregroundColor),
      onPressed: () {
        final workspaces = context.read<UserWorkspaceBloc>().state.workspaces;
        final navigator = Navigator.of(context, rootNavigator: true);
        _headerActionsPopoverController.close();
        navigator.push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => VersionHistoryIndexPage(
              workspaces: {
                for (final workspace in workspaces)
                  if (workspace.workspaceType == WorkspaceTypePB.ServerW)
                    workspace.workspaceId: workspace.name,
              },
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        // 工作区切换弹出菜单
        Expanded(
          child: AppFlowyPopover(
            direction: PopoverDirection.bottomWithCenterAligned,
            offset: const Offset(0, 5),
            constraints: const BoxConstraints(maxWidth: 300, maxHeight: 600),
            margin: EdgeInsets.zero,
            animationDuration: Durations.short3,
            beginScaleFactor: 1.0,
            beginOpacity: 0.8,
            controller: _popoverController,
            triggerActions: PopoverTriggerFlags.none,
            keepTargetInteractive: true,
            popupBuilder: (_) {
              return BlocProvider<UserWorkspaceBloc>.value(
                value: context.read<UserWorkspaceBloc>(),
                child: BlocBuilder<UserWorkspaceBloc, UserWorkspaceState>(
                  // 仅在实际数据变化时才重建，避免 OverlayEntry 插入后
                  // 立即重建导致 iPad 上弹框被错误移除
                  buildWhen: (previous, current) {
                    if (previous.currentWorkspace?.workspaceId !=
                        current.currentWorkspace?.workspaceId) {
                      return true;
                    }
                    final prevIds =
                        previous.workspaces.map((w) => w.workspaceId).toSet();
                    final currIds =
                        current.workspaces.map((w) => w.workspaceId).toSet();
                    if (prevIds.length != currIds.length) return true;
                    return prevIds.difference(currIds).isNotEmpty;
                  },
                  builder: (context, state) {
                    final currentWorkspace = state.currentWorkspace;
                    final workspaces = state.workspaces;
                    if (currentWorkspace == null) {
                      return const SizedBox.shrink();
                    }
                    return WorkspacesMenu(
                      userProfile: widget.userProfile,
                      currentWorkspace: currentWorkspace,
                      workspaces: workspaces,
                    );
                  },
                ),
              );
            },
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () {
                  _popoverController.toggle();
                  // 弹框显示后延迟再 fetch，确保 OverlayEntry 先稳定渲染，
                  // 避免 iPad 上因弹框内容立即重建而被错误关闭
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    context.read<UserWorkspaceBloc>().add(
                          UserWorkspaceEvent.fetchWorkspaces(),
                        );
                  });
                },
                behavior: HitTestBehavior.opaque,
                child: Builder(
                  builder: (context) {
                    final (:icon, :name, :workspaceName) = context.select<
                        UserWorkspaceBloc,
                        ({String icon, String name, String workspaceName})>(
                      (bloc) => (
                        icon: bloc.state.currentWorkspace?.icon ?? '',
                        name: bloc.state.currentWorkspace?.name ?? '',
                        workspaceName: bloc.state.currentWorkspace?.name
                                    .trim()
                                    .isNotEmpty ==
                                true
                            ? bloc.state.currentWorkspace!.name.trim()
                            : LocaleKeys.sidebar_appName.tr(),
                      ),
                    );

                    return Container(
                      margin: const EdgeInsets.only(right: 8.0),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8.0),
                        color: Colors.transparent,
                      ),
                      child: Row(
                        children: [
                          const HSpace(4),
                          WorkspaceIcon(
                            workspaceIcon: icon,
                            workspaceName: name,
                            iconSize: 26,
                            isEditable: false,
                            fontSize: 12.0,
                            onSelected: (_) {},
                            borderRadius: 8.0,
                            emojiSize: 16.0,
                            figmaLineHeight: 20.0,
                          ),
                          const HSpace(6),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Tooltip(
                                message: workspaceName,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: FlowyText.medium(
                                        workspaceName,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .tertiary,
                                        overflow: TextOverflow.ellipsis,
                                        fontSize: 14.0,
                                      ),
                                    ),
                                    const HSpace(7),
                                    Transform.translate(
                                      offset: const Offset(0, 2),
                                      child: FlowySvg(
                                        FlowySvgs.drop_menu_show_s,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurface,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          // 云同步按钮(fill header height)
                          ValueListenableBuilder<bool>(
                            valueListenable: FullWindowController.isFullWindow,
                            builder: (context, isFullWindow, _) {
                              final homeSettingState = context
                                  .select<HomeSettingBloc, HomeSettingState>(
                                (bloc) => bloc.state,
                              );
                              final shouldCollapseSyncActions =
                                  _shouldCollapseSyncActions(homeSettingState);
                              return Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (shouldCollapseSyncActions) ...[
                                    _buildHeaderActionsMoreButton(context),
                                    // Windows 窄侧边栏时收起按钮在"..."按钮右侧
                                    if (!Platform.isMacOS) ...[
                                      const HSpace(4),
                                      _buildInlineCollapseButton(context),
                                    ],
                                  ] else
                                    _buildHeaderSyncActionsRow(
                                      context,
                                      highContrastOnDarkBackground: false,
                                    ),
                                ],
                              );
                            },
                          ),
                          const HSpace(10.0),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCollapseButton(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) {
        _isCollapseButtonTapped = true;
        _collapseSidebarOnly(context);
        // 300ms 后重置标志，允许"..."按钮的 hover 触发
        Future.delayed(const Duration(milliseconds: 300), () {
          if (mounted) {
            setState(() => _isCollapseButtonTapped = false);
          }
        });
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
    );
  }

  Widget _buildHeaderActionSlot(Widget child, {double? size}) {
    if (size != null) {
      return SizedBox.square(
        dimension: size,
        child: Center(child: child),
      );
    }

    return SizedBox(
      height: Platform.isWindows
          ? HomeSizes.workspaceSectionHeight + 8
          : HomeSizes.workspaceSectionHeight,
      child: Center(child: child),
    );
  }

  Widget _buildHeaderSyncActionsRow(
    BuildContext context, {
    required bool highContrastOnDarkBackground,
    Color? foregroundColorOverride,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildHeaderActionSlot(
          SidebarCloudSyncButton(
            showUpgradeSpaceButton: !Platform.isAndroid || PlatformInfo.isTablet,
            useHighContrastForeground: highContrastOnDarkBackground,
            foregroundColorOverride: foregroundColorOverride,
          ),
        ),
        HSpace(highContrastOnDarkBackground ? 18.0 : 4.0),
        _buildHeaderActionSlot(
          SidebarUploadButton(
            useHighContrastForeground: highContrastOnDarkBackground,
            foregroundColorOverride: foregroundColorOverride,
          ),
        ),
        HSpace(highContrastOnDarkBackground ? 18.0 : 4.0),
        _buildHeaderActionSlot(
          NotificationButton(
            key: ValueKey(
              '${widget.userProfile.id}_${highContrastOnDarkBackground ? 'popup' : 'inline'}',
            ),
            alwaysShow: true,
            useHighContrastForeground: highContrastOnDarkBackground,
            foregroundColorOverride: foregroundColorOverride,
          ),
        ),
        if (_showVersionHistory) ...[
          const HSpace(4),
          _buildHeaderActionSlot(
            _buildVersionHistoryButton(
              context,
              foregroundColor: foregroundColorOverride,
            ),
          ),
        ],
        // Windows 侧边栏收起按钮
        if (Platform.isWindows) ...[
          HSpace(highContrastOnDarkBackground ? 18.0 : 4.0),
          _buildHeaderActionSlot(
            _buildInlineCollapseButton(context),
          ),
        ],
      ],
    );
  }

  Widget _buildHeaderActionsMoreButton(BuildContext context) {
    final workspaceBloc = context.read<UserWorkspaceBloc>();
    return AppFlowyPopover(
      controller: _headerActionsPopoverController,
      direction: PopoverDirection.bottomWithCenterAligned,
      triggerActions: PopoverTriggerFlags.none,
      clickHandler: PopoverClickHandler.gestureDetector,
      constraints: BoxConstraints.tightFor(
        width: _showVersionHistory
            ? _headerActionsPopupHistoryWidth
            : _headerActionsPopupWidth,
        height: _headerActionsPopupHeight,
      ),
      margin: EdgeInsets.zero,
      offset: const Offset(0, 8),
      // 使用 asBarrier 防止鼠标事件穿透到侧边栏的 MouseRegion，避免 _isHovered 状态变化
      asBarrier: true,
      onOpen: () {
        _isHeaderActionsPopoverVisible = true;
      },
      onClose: () {
        _isHeaderActionsPopoverVisible = false;
        _isMouseInHeaderActionsArea = false;
      },
      popupBuilder: (_) {
        final popupBackgroundColor =
            _headerActionsPopupBackgroundColor(context);
        final popupForegroundColor =
            _headerActionsPopupForegroundColor(context);
        final popupBorderColor = _headerActionsPopupBorderColor(context);
        final colorScheme = Theme.of(context).colorScheme;
        return BlocProvider<UserWorkspaceBloc>.value(
          value: workspaceBloc,
          child: Theme(
            data: Theme.of(context).copyWith(
              colorScheme:
                  colorScheme.copyWith(onSurface: popupForegroundColor),
              iconTheme: IconThemeData(color: popupForegroundColor),
            ),
            child: MouseRegion(
              onEnter: (_) {
                _isMouseInHeaderActionsArea = true;
                _cancelHeaderActionsCloseTimer();
              },
              onExit: (_) {
                _isMouseInHeaderActionsArea = false;
                _scheduleHeaderActionsClose();
              },
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: popupBackgroundColor,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: popupBorderColor),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.20),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  child: _buildHeaderActionsPopupRow(
                    context,
                    foregroundColor: popupForegroundColor,
                  ),
                ),
              ),
            ),
          ),
        );
      },
      child: MouseRegion(
        onEnter: (_) {
          _isMouseInHeaderActionsArea = true;
          // 只在菜单未显示时才显示，防止重复触发
          // 延迟一小段时间，避免从收起按钮移入时误触发
          if (!_isHeaderActionsPopoverVisible && !_isCollapseButtonTapped) {
            Future.delayed(const Duration(milliseconds: 100), () {
              if (mounted &&
                  !_isHeaderActionsPopoverVisible &&
                  !_isCollapseButtonTapped) {
                _showHeaderActionsPopover();
              }
            });
          }
        },
        onExit: (_) {
          _isMouseInHeaderActionsArea = false;
          // 延迟检查，给弹出菜单的 onEnter 一个机会来取消关闭
          Future.delayed(const Duration(milliseconds: 30), () {
            if (!_isMouseInHeaderActionsArea &&
                _isHeaderActionsPopoverVisible &&
                mounted) {
              _scheduleHeaderActionsClose();
            }
          });
        },
        child: Semantics(
          label: LocaleKeys.menuAppHeader_moreButtonToolTip.tr(),
          button: true,
          child: SizedBox.square(
            dimension: 28,
            child: FlowyButton(
              useIntrinsicWidth: true,
              margin: EdgeInsets.zero,
              radius: BorderRadius.circular(8),
              backgroundColor: Colors.transparent,
              text: FlowySvg(
                FlowySvgs.workspace_three_dots_s,
                color: Theme.of(context).colorScheme.onSurface,
              ),
              onTap: () {
                _showHeaderActionsPopover();
              },
            ),
          ),
        ),
      ),
    );
  }

  void _showHeaderActionsPopover() {
    _cancelHeaderActionsCloseTimer();
    _headerActionsPopoverController.show();
  }

  Color _headerActionsPopupBackgroundColor(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? _headerActionsPopupDarkBackgroundColor
        : Theme.of(context).colorScheme.surface;
  }

  Color _headerActionsPopupForegroundColor(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? _headerActionsPopupDarkForegroundColor
        : _headerActionsPopupLightForegroundColor;
  }

  Color _headerActionsPopupBorderColor(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.08);
  }

  Widget _buildHeaderActionsPopupRow(
    BuildContext context, {
    required Color foregroundColor,
  }) {
    return BlocProvider<ReminderBloc>.value(
      value: getIt<ReminderBloc>(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildHeaderActionSlot(
            SidebarCloudSyncButton(
              showUpgradeSpaceButton: !Platform.isAndroid || PlatformInfo.isTablet,
              foregroundColorOverride: foregroundColor,
              onBeforeAction: _headerActionsPopoverController.close,
              buttonSize: _headerActionsPopupButtonSize,
              iconSize: _headerActionsPopupIconSize,
            ),
            size: _headerActionsPopupButtonSize,
          ),
          const HSpace(_headerActionsPopupGap),
          _buildHeaderActionSlot(
            SidebarUploadButton(
              foregroundColorOverride: foregroundColor,
              onBeforeAction: _headerActionsPopoverController.close,
              buttonSize: _headerActionsPopupButtonSize,
              iconSize: _headerActionsPopupIconSize,
            ),
            size: _headerActionsPopupButtonSize,
          ),
          const HSpace(_headerActionsPopupGap),
          _buildHeaderActionSlot(
            _buildHeaderPopupNotificationButton(
              context,
              foregroundColor: foregroundColor,
            ),
            size: _headerActionsPopupButtonSize,
          ),
          if (_showVersionHistory) ...[
            const HSpace(_headerActionsPopupGap),
            _buildHeaderActionSlot(
              _buildVersionHistoryButton(
                context,
                foregroundColor: foregroundColor,
              ),
              size: _headerActionsPopupButtonSize,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeaderPopupNotificationButton(
    BuildContext context, {
    required Color foregroundColor,
  }) {
    return SizedBox.square(
      dimension: _headerActionsPopupButtonSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Center(
            child: SizedBox.square(
              dimension: _headerActionsPopupButtonSize,
              child: FlowyButton(
                useIntrinsicWidth: true,
                margin: EdgeInsets.zero,
                text: SvgPicture.asset(
                  'assets/images/icons/sidebar_notification_custom.svg',
                  width: _headerActionsPopupIconSize,
                  height: _headerActionsPopupIconSize,
                  colorFilter: ColorFilter.mode(
                    foregroundColor,
                    BlendMode.srcIn,
                  ),
                ),
                onTap: () {
                  _headerActionsPopoverController.close();
                  context.read<HomeSettingBloc>().add(
                        HomeSettingEvent.collapseNotificationPanel(),
                      );
                },
              ),
            ),
          ),
          const Positioned(
            top: 0,
            right: -2,
            child: NumberedRedDot.desktop(),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderPopupCollapseButton(
    BuildContext context, {
    required Color foregroundColor,
  }) {
    return SizedBox.square(
      dimension: _headerActionsPopupButtonSize,
      child: FlowyButton(
        useIntrinsicWidth: true,
        margin: EdgeInsets.zero,
        text: FlowySvg(
          FlowySvgs.sidebar_collapse_custom_m,
          color: foregroundColor,
          size: Size(_headerActionsPopupIconSize, _headerActionsPopupIconSize),
        ),
        onTap: () {
          _headerActionsPopoverController.close();
          _collapseSidebarOnly(context);
        },
      ),
    );
  }

  Widget _buildInlineCollapseButton(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return FlowyTooltip(
      message: LocaleKeys.sideBar_closeSidebar.tr(),
      child: SizedBox.square(
        dimension: 28,
        child: FlowyButton(
          useIntrinsicWidth: true,
          margin: EdgeInsets.zero,
          radius: BorderRadius.circular(8),
          backgroundColor: Colors.transparent,
          text: FlowySvg(
            FlowySvgs.sidebar_collapse_custom_m,
            color: theme.iconColorScheme.secondary,
          ),
          onTap: () {
            _collapseSidebarOnly(context);
          },
        ),
      ),
    );
  }

  void _collapseSidebarOnly(BuildContext context) {
    // 仅收起左侧侧边栏（导航栏），不进入全窗口模式。
    // 进入全窗口模式会把 SpaceHub 中间栏（文档列表，受 !isFullWindow 控制）一并隐藏，
    // 这里只切换菜单状态，确保中间栏继续显示。
    context.read<HomeSettingBloc>().add(
          const HomeSettingEvent.changeMenuStatus(MenuStatus.hidden),
        );
  }

  Widget _buildHeaderFullWindowButton(
    BuildContext context,
    bool isFullWindow,
  ) {
    return SizedBox.square(
      dimension: 28,
      child: FlowyButton(
        useIntrinsicWidth: true,
        margin: EdgeInsets.zero,
        text: Icon(
          isFullWindow
              ? Icons.fullscreen_exit_rounded
              : Icons.fullscreen_rounded,
          size: 20,
          color: Theme.of(context).colorScheme.onSurface,
        ),
        onTap: () {
          if (FullWindowController.isFullWindow.value) {
            FullWindowController.exitAndExpandMenu(context);
            return;
          }
          FullWindowController.toggleAndExpandMenu(context);
        },
      ),
    );
  }
}
