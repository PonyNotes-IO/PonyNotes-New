import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/mobile/presentation/base/animated_gesture.dart';
import 'package:appflowy/mobile/presentation/bottom_sheet/bottom_sheet.dart';
import 'package:appflowy/mobile/presentation/home/space/space_menu_bottom_sheet.dart';
import 'package:appflowy/mobile/presentation/home/workspaces/create_workspace_menu.dart';
import 'package:appflowy/mobile/presentation/widgets/widgets.dart';
import 'package:appflowy/shared/icon_emoji_picker/icon.dart';
import 'package:appflowy/shared/icon_emoji_picker/icon_picker.dart';
import 'package:appflowy/util/navigator_context_extension.dart';
import 'package:appflowy/util/string_extension.dart';
import 'package:appflowy/workspace/application/sidebar/space/space_bloc.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/space/space_action_type.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/space/space_icon.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/space/space_icon_popup.dart';
import 'package:appflowy/workspace/presentation/widgets/collection_export.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/material.dart' hide Icon;
import 'package:flutter_bloc/flutter_bloc.dart';

import 'constants.dart';
import 'manage_space_widget.dart';

class MobileSpaceMenu extends StatelessWidget {
  const MobileSpaceMenu({
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SpaceBloc, SpaceState>(
      builder: (context, state) {
        final spaceBloc = context.read<SpaceBloc>();
        final privateSpaces = spaceBloc.privateSpaces;
        final publicSpaces = spaceBloc.publicSpaces;
        final isCollaborativeWorkspace =
            context.read<UserWorkspaceBloc>().state.isCollabWorkspaceOn;

        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const VSpace(4.0),
              if (isCollaborativeWorkspace) ...[
                // 私有空间
                if (privateSpaces.isNotEmpty) ...[
                  _SpaceSectionHeader(
                    title: LocaleKeys.space_privateSpace.tr(),
                  ),
                  for (final space in privateSpaces)
                    SizedBox(
                      height: SpaceUIConstants.itemHeight,
                      child: MobileSpaceMenuItem(
                        space: space,
                        isSelected: state.currentSpace?.id == space.id,
                      ),
                    ),
                ],
                // 协作区 / 公共空间
                if (publicSpaces.isNotEmpty) ...[
                  _SpaceSectionHeader(
                    title: LocaleKeys.sideBar_workspace.tr(),
                  ),
                  for (final space in publicSpaces)
                    SizedBox(
                      height: SpaceUIConstants.itemHeight,
                      child: MobileSpaceMenuItem(
                        space: space,
                        isSelected: state.currentSpace?.id == space.id,
                      ),
                    ),
                ],
              ] else ...[
                // 非协作工作区：显示所有公共空间
                for (final space in publicSpaces)
                  SizedBox(
                    height: SpaceUIConstants.itemHeight,
                    child: MobileSpaceMenuItem(
                      space: space,
                      isSelected: state.currentSpace?.id == space.id,
                    ),
                  ),
              ],
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8.0),
                child: Divider(
                  height: 0.5,
                ),
              ),
              const SizedBox(
                height: SpaceUIConstants.itemHeight,
                child: _CreateSpaceButton(),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SpaceSectionHeader extends StatelessWidget {
  const _SpaceSectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          FlowyText.medium(
            title,
            fontSize: 13.0,
            color:
                Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ],
      ),
    );
  }
}

class MobileSpaceMenuItem extends StatelessWidget {
  const MobileSpaceMenuItem({
    super.key,
    required this.space,
    required this.isSelected,
  });

  final ViewPB space;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    return FlowyButton(
      text: Row(
        children: [
          FlowyText.medium(
            space.name,
            fontSize: 16.0,
          ),
          const HSpace(6.0),
          if (space.spacePermission == SpacePermission.private)
            const FlowySvg(
              FlowySvgs.space_lock_s,
              size: Size.square(12),
            ),
        ],
      ),
      margin: const EdgeInsets.symmetric(horizontal: 12.0),
      iconPadding: 10,
      leftIcon: SpaceIcon(
        dimension: 24,
        space: space,
        svgSize: 14,
        textDimension: 18.0,
        cornerRadius: 6.0,
      ),
      leftIconSize: const Size.square(24),
      rightIcon: SpaceMenuItemTrailing(
        key: ValueKey('${space.id}_space_menu_item_trailing'),
        space: space,
        currentSpace: context.read<SpaceBloc>().state.currentSpace,
      ),
      onTap: () {
        context.read<SpaceBloc>().add(SpaceEvent.open(space: space));
        Navigator.of(context).pop();
      },
    );
  }
}

class _CreateSpaceButton extends StatefulWidget {
  const _CreateSpaceButton();

  @override
  State<_CreateSpaceButton> createState() => _CreateSpaceButtonState();
}

class _CreateSpaceButtonState extends State<_CreateSpaceButton> {
  final controller = TextEditingController();
  final permission = ValueNotifier<SpacePermission>(
    SpacePermission.publicToAll,
  );
  final selectedColor = ValueNotifier<String>(
    builtInSpaceColors.first,
  );
  final selectedIcon = ValueNotifier<Icon?>(
    kIconGroups?.first.icons.first,
  );

  @override
  void dispose() {
    controller.dispose();
    permission.dispose();
    selectedColor.dispose();
    selectedIcon.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FlowyButton(
      text: FlowyText.regular(LocaleKeys.space_createNewSpace.tr()),
      iconPadding: 10,
      leftIcon: const Padding(
        padding: EdgeInsets.all(2.0),
        child: FlowySvg(
          FlowySvgs.space_add_s,
        ),
      ),
      margin: const EdgeInsets.symmetric(horizontal: 12.0),
      leftIconSize: const Size.square(24),
      onTap: () => _showCreateSpaceDialog(context),
    );
  }

  Future<void> _showCreateSpaceDialog(BuildContext context) async {
    await showMobileBottomSheet(
      context,
      showHeader: true,
      title: LocaleKeys.space_createSpace.tr(),
      showCloseButton: true,
      showDivider: false,
      showDoneButton: true,
      enableScrollable: true,
      showDragHandle: true,
      bottomSheetPadding: context.bottomSheetPadding(),
      onDone: (bottomSheetContext) {
        final iconPath = selectedIcon.value?.iconPath ?? '';
        context.read<SpaceBloc>().add(
              SpaceEvent.create(
                name: controller.text.orDefault(
                  LocaleKeys.space_defaultSpaceName.tr(),
                ),
                permission: permission.value,
                iconColor: selectedColor.value,
                icon: iconPath,
                createNewPageByDefault: true,
                openAfterCreate: false,
              ),
            );
        Navigator.pop(bottomSheetContext);
        Navigator.pop(context);

        Log.info(
          'create space on mobile, name: ${controller.text}, permission: ${permission.value}, color: ${selectedColor.value}, icon: $iconPath',
        );
      },
      padding: const EdgeInsets.symmetric(horizontal: 16),
      builder: (bottomSheetContext) => ManageSpaceWidget(
        controller: controller,
        permission: permission,
        selectedColor: selectedColor,
        selectedIcon: selectedIcon,
        type: ManageSpaceType.create,
      ),
    );

    _resetState();
  }

  void _resetState() {
    controller.clear();
    permission.value = SpacePermission.publicToAll;
    selectedColor.value = builtInSpaceColors.first;
    selectedIcon.value = kIconGroups?.first.icons.first;
  }
}

class SpaceMenuItemTrailing extends StatefulWidget {
  const SpaceMenuItemTrailing({
    super.key,
    required this.space,
    this.currentSpace,
  });

  final ViewPB space;
  final ViewPB? currentSpace;

  @override
  State<SpaceMenuItemTrailing> createState() => _SpaceMenuItemTrailingState();
}

class _SpaceMenuItemTrailingState extends State<SpaceMenuItemTrailing> {
  final controller = TextEditingController();
  final permission = ValueNotifier<SpacePermission>(
    SpacePermission.publicToAll,
  );
  final selectedColor = ValueNotifier<String>(
    builtInSpaceColors.first,
  );
  final selectedIcon = ValueNotifier<Icon?>(
    kIconGroups?.first.icons.first,
  );

  @override
  void dispose() {
    controller.dispose();
    permission.dispose();
    selectedColor.dispose();
    selectedIcon.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const iconSize = Size.square(20);
    return Row(
      children: [
        const HSpace(12.0),
        // show the check icon if the space is the current space
        if (widget.space.id == widget.currentSpace?.id)
          const FlowySvg(
            FlowySvgs.m_blue_check_s,
            size: iconSize,
            blendMode: null,
          ),
        const HSpace(8.0),
        // more options button
        AnimatedGestureDetector(
          onTapUp: () => _showMoreOptions(context),
          child: const Padding(
            padding: EdgeInsets.all(8.0),
            child: FlowySvg(
              FlowySvgs.workspace_three_dots_s,
              size: iconSize,
            ),
          ),
        ),
      ],
    );
  }

  void _showMoreOptions(BuildContext context) {
    final actions = [
      SpaceMoreActionType.rename,
      SpaceMoreActionType.duplicate,
      if (widget.space.spacePermission == SpacePermission.private)
        SpaceMoreActionType.export,
      SpaceMoreActionType.manage,
      SpaceMoreActionType.delete,
    ];

    showMobileBottomSheet(
      context,
      showDragHandle: true,
      showDivider: false,
      useRootNavigator: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (bottomSheetContext) {
        return SpaceMenuMoreOptions(
          actions: actions,
          onAction: (action) => _onActions(
            context,
            bottomSheetContext,
            action,
          ),
        );
      },
    );
  }

  void _onActions(
    BuildContext context,
    BuildContext bottomSheetContext,
    SpaceMoreActionType action,
  ) {
    Log.info('execute action in space menu bottom sheet: $action');

    switch (action) {
      case SpaceMoreActionType.rename:
        _showRenameSpaceBottomSheet(context, bottomSheetContext);
        break;
      case SpaceMoreActionType.duplicate:
        _duplicateSpace(context, bottomSheetContext);
        break;
      case SpaceMoreActionType.export:
        Navigator.of(bottomSheetContext).pop();
        showCollectionExport(context, widget.space);
        break;
      case SpaceMoreActionType.manage:
        _showManageSpaceBottomSheet(context);
        break;
      case SpaceMoreActionType.delete:
        _deleteSpace(context, bottomSheetContext);
        break;
      default:
        assert(false, 'Unsupported action: $action');
        break;
    }
  }

  void _duplicateSpace(BuildContext context, BuildContext bottomSheetContext) {
    Log.info('duplicate the space: ${widget.space.name}');

    context.read<SpaceBloc>().add(
          SpaceEvent.duplicate(space: widget.space),
        );

    showToastNotification(
      message: LocaleKeys.space_success_duplicateSpace.tr(),
    );

    Navigator.of(bottomSheetContext).pop();
  }

  void _showRenameSpaceBottomSheet(
    BuildContext context,
    BuildContext moreOptionsContext,
  ) {
    final spaceBloc = context.read<SpaceBloc>();

    // The more-options sheet is on the root navigator, so dismiss it with
    // its own context before presenting the rename sheet on that navigator.
    Navigator.of(moreOptionsContext).pop();

    showMobileBottomSheet(
      context,
      useRootNavigator: true,
      showHeader: true,
      title: LocaleKeys.space_renameSpace.tr(),
      showCloseButton: true,
      showDragHandle: true,
      showDivider: false,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      builder: (bottomSheetContext) {
        return EditWorkspaceNameBottomSheet(
          type: EditWorkspaceNameType.edit,
          workspaceName: widget.space.name,
          hintText: LocaleKeys.space_spaceNamePlaceholder.tr(),
          validator: (value) => null,
          onSubmitted: (name) {
            // rename the workspace
            Log.info('rename the space, from: ${widget.space.name}, to: $name');
            spaceBloc.add(
              SpaceEvent.rename(space: widget.space, name: name),
            );
            Navigator.of(bottomSheetContext).pop();

            showToastNotification(
              message: LocaleKeys.space_success_renameSpace.tr(),
            );
          },
        );
      },
    );
  }

  Future<void> _showManageSpaceBottomSheet(BuildContext context) async {
    controller.text = widget.space.name;
    permission.value = widget.space.spacePermission;
    selectedColor.value =
        widget.space.spaceIconColor ?? builtInSpaceColors.first;
    selectedIcon.value = widget.space.spaceIcon?.icon;

    await showMobileBottomSheet(
      context,
      showHeader: true,
      title: LocaleKeys.space_manageSpace.tr(),
      showCloseButton: false,
      showDivider: false,
      showDoneButton: true,
      enableScrollable: true,
      showDragHandle: true,
      bottomSheetPadding: context.bottomSheetPadding(),
      onDone: (bottomSheetContext) {
        String iconName = '';
        final icon = selectedIcon.value;
        final iconGroup = icon?.iconGroup;
        final iconId = icon?.name;
        if (icon != null && iconGroup != null) {
          iconName = '${iconGroup.name}/$iconId';
        }
        Log.info(
          'update space on mobile, name: ${controller.text}, permission: ${permission.value}, color: ${selectedColor.value}, icon: $iconName',
        );
        context.read<SpaceBloc>().add(
              SpaceEvent.update(
                space: widget.space,
                name: controller.text.orDefault(
                  LocaleKeys.space_defaultSpaceName.tr(),
                ),
                permission: permission.value,
                iconColor: selectedColor.value,
                icon: iconName,
                onResult: (result) {
                  if (!mounted || !bottomSheetContext.mounted) {
                    return;
                  }

                  result.fold(
                    (_) {
                      showToastNotification(
                        message: LocaleKeys.space_success_updateSpace.tr(),
                      );
                      Navigator.pop(bottomSheetContext);
                    },
                    (error) {
                      showToastNotification(
                        message: error.msg.isEmpty ? '空间更新失败，请重试' : error.msg,
                        type: ToastificationType.error,
                      );
                    },
                  );
                },
              ),
            );
      },
      padding: const EdgeInsets.symmetric(horizontal: 16),
      builder: (bottomSheetContext) => ManageSpaceWidget(
        controller: controller,
        permission: permission,
        selectedColor: selectedColor,
        selectedIcon: selectedIcon,
        type: ManageSpaceType.edit,
      ),
    );
  }

  void _deleteSpace(
    BuildContext context,
    BuildContext bottomSheetContext,
  ) {
    _showConfirmDialog(
      context,
      '${LocaleKeys.space_delete.tr()}: ${widget.space.name}',
      LocaleKeys.space_deleteConfirmationDescription.tr(),
      LocaleKeys.button_delete.tr(),
      (dialogContext) async {
        // Close both the confirm dialog and the space menu.
        Navigator.of(dialogContext).pop(); // dismiss confirm dialog
        Navigator.of(bottomSheetContext)
            .pop(); // dismiss SpaceMenuMoreOptions bottom sheet

        context.read<SpaceBloc>().add(SpaceEvent.delete(widget.space));

        showToastNotification(
          message: LocaleKeys.space_success_deleteSpace.tr(),
        );
      },
    );
  }

  void _showConfirmDialog(
    BuildContext context,
    String title,
    String content,
    String rightButtonText,
    void Function(BuildContext context)? onRightButtonPressed,
  ) {
    showFlowyCupertinoConfirmDialog(
      title: title,
      content: FlowyText(
        content,
        fontSize: 14,
        maxLines: 10,
      ),
      leftButton: FlowyText(
        LocaleKeys.button_cancel.tr(),
        fontSize: 17.0,
        figmaLineHeight: 24.0,
        fontWeight: FontWeight.w500,
        color: const Color(0xFF007AFF),
      ),
      rightButton: FlowyText(
        rightButtonText,
        fontSize: 17.0,
        figmaLineHeight: 24.0,
        fontWeight: FontWeight.w400,
        color: const Color(0xFFFE0220),
      ),
      onRightButtonPressed: onRightButtonPressed,
    );
  }
}
