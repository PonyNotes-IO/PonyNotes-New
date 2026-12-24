import 'dart:convert';
import 'dart:io';

import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/shared/icon_emoji_picker/flowy_icon_emoji_picker.dart';
import 'package:appflowy/shared/icon_emoji_picker/icon_picker.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/workspace/application/sidebar/space/space_bloc.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/space/manage_space_popup.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/space/shared_widget.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/space/space_action_type.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/space/space_more_popup.dart';
import 'package:appflowy/workspace/presentation/home/menu/view/view_add_button.dart';
import 'package:appflowy/workspace/presentation/widgets/collection_export.dart';
import 'package:appflowy/workspace/presentation/widgets/dialog_v2.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy/workspace/application/settings/shortcuts/shortcut_registry.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart'
    hide AFRolePB;
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/material.dart' hide Icon;
import 'package:flutter_bloc/flutter_bloc.dart';

class SidebarSpaceHeader extends StatefulWidget {
  const SidebarSpaceHeader({
    super.key,
    required this.space,
    required this.onAdded,
    required this.onCreateNewSpace,
    required this.isExpanded,
  });

  final ViewPB space;
  final void Function(ViewLayoutPB layout) onAdded;
  final VoidCallback onCreateNewSpace;
  final bool isExpanded;

  @override
  State<SidebarSpaceHeader> createState() => _SidebarSpaceHeaderState();
}

class _SidebarSpaceHeaderState extends State<SidebarSpaceHeader> {
  final isHovered = ValueNotifier(false);
  final onEditing = ValueNotifier(false);

  /// 当前用户是否为受限成员（Guest）
  /// 由 build() 中 context.watch 驱动重建
  late bool _isRestrictedMember;

  @override
  void dispose() {
    isHovered.dispose();
    onEditing.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    try {
      _isRestrictedMember = context.watch<UserWorkspaceBloc>().state.currentUserRole == AFRolePB.Guest;
    } catch (_) {
      _isRestrictedMember = false;
    }
    return ValueListenableBuilder(
      valueListenable: isHovered,
      builder: (context, onHover, child) {
        return MouseRegion(
          onEnter: (_) => isHovered.value = true,
          onExit: (_) => isHovered.value = false,
          child: GestureDetector(
            onTap: () => context
                .read<SpaceBloc>()
                .add(SpaceEvent.expand(widget.space, !widget.isExpanded)),
            child: _buildSpaceName(onHover),
          ),
        );
      },
    );
  }

  Widget _buildSpaceName(bool isHovered) {
    return Container(
      height: HomeSizes.workspaceSectionHeight,
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.all(Radius.circular(6)),
        color: isHovered ? Theme.of(context).colorScheme.secondary : null,
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          ValueListenableBuilder(
            valueListenable: onEditing,
            builder: (context, onEditing, child) => Positioned(
              left: 3,
              top: 3,
              bottom: 3,
              right: isHovered || onEditing ? 88 : 0,
              child: SpacePopup(
                showCreateButton: true,
                child: _buildChild(isHovered),
              ),
            ),
          ),
          Positioned(
            right: 4,
            child: _buildRightIcon(isHovered),
          ),
        ],
      ),
    );
  }

  Widget _buildChild(bool isHovered) {
    final textSpan = TextSpan(
      children: [
        TextSpan(
          text: '${LocaleKeys.space_quicklySwitch.tr()}\n',
          style: context.tooltipTextStyle(),
        ),
        TextSpan(
          text: shortcutLabel(context, 'app.nextSpace'),
          style: context
              .tooltipTextStyle()
              ?.copyWith(color: Theme.of(context).hintColor),
        ),
      ],
    );
    return FlowyTooltip(
      richMessage: textSpan,
      child: CurrentSpace(
        space: widget.space,
        isHovered: isHovered,
      ),
    );
  }

  Widget _buildRightIcon(bool isHovered) {
    // 受限成员禁用空间头"+"按钮
    final bool restricted = _isRestrictedMember;

    final addPageButton = ViewAddButton(
      parentViewId: widget.space.id,
      onEditing: (_) {},
      enabled: !restricted,
      onSelected: (
        pluginBuilder,
        name,
        initialDataBytes,
        openAfterCreated,
        createNewView,
      ) async {
        // ✅ 检测是否是手写笔记类型
        if (pluginBuilder.pluginType == PluginType.handwritingSaber) {
          // 手写笔记使用 Document layout，但需要通过 extra 字段标识
          final ext = {'view_type': 'handwriting_saber'};

          final result = await ViewBackendService.createView(
            name: '',
            layoutType: ViewLayoutPB.Document,
            parentViewId: widget.space.id,
            index: 0,
            openAfterCreate: true,
            ext: ext.map((k, v) => MapEntry(k, v.toString())),
          );

          result.fold(
            (view) {
              // 展开空间
              context.read<SpaceBloc>().add(
                    SpaceEvent.expand(widget.space, true),
                  );
            },
            (error) {
              Log.error('Failed to create handwriting saber page: $error');
            },
          );
          return;
        }

        if (pluginBuilder.layoutType == ViewLayoutPB.Document) {
          name = '';
        }
        if (createNewView) {
          widget.onAdded(pluginBuilder.layoutType!);
        }
      },
      onImportCompleted: (importedViews) async {
        // 导入完成后，将导入的文件移动到列表第一位（参考 space_hub 的实现）
        for (final view in importedViews) {
          await ViewBackendService.moveViewV2(
            viewId: view.id,
            newParentId: widget.space.id,
            prevViewId: null,  // null 表示移动到列表开头
          );
        }
        // 刷新当前空间的子视图列表
        context.read<SpaceBloc>().add(const SpaceEvent.didUpdateCurrentSpaceChildViews());
      },
      isHovered: isHovered,
    );

    return ValueListenableBuilder(
      valueListenable: onEditing,
      builder: (context, onEditing, child) => Opacity(
        opacity: isHovered || onEditing ? 1 : 0,
        child: Row(
          children: [
            SpaceMorePopup(
              space: widget.space,
              onEditing: (value) => this.onEditing.value = value,
              onAction: _onAction,
              isHovered: isHovered,
            ),
            const HSpace(8.0),
            // 受限成员按钮禁用（保留在 tree 中，context.watch 实时响应权限变化）
            FlowyTooltip(
              message: restricted
                  ? '无权限'
                  : LocaleKeys.sideBar_addAPage.tr(),
              child: addPageButton,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _onAction(SpaceMoreActionType type, dynamic data) async {
    switch (type) {
      case SpaceMoreActionType.rename:
        await _showRenameDialog();
        break;
      case SpaceMoreActionType.changeIcon:
        if (data is SelectedEmojiIconResult) {
          if (data.type == FlowyIconType.icon) {
            try {
              final iconsData = IconsData.fromJson(jsonDecode(data.emoji));
              context.read<SpaceBloc>().add(
                    SpaceEvent.changeIcon(
                      icon: '${iconsData.groupName}/${iconsData.iconName}',
                      iconColor: iconsData.color,
                    ),
                  );
            } on FormatException catch (e) {
              context
                  .read<SpaceBloc>()
                  .add(const SpaceEvent.changeIcon(icon: ''));
              Log.warn('SidebarSpaceHeader changeIcon error:$e');
            }
          }
        }
        break;
      case SpaceMoreActionType.manage:
        _showManageSpaceDialog(context);
        break;
      case SpaceMoreActionType.addNewSpace:
        widget.onCreateNewSpace();
        break;
      case SpaceMoreActionType.delete:
        _showDeleteSpaceDialog(context);
        break;
      case SpaceMoreActionType.duplicate:
        context.read<SpaceBloc>().add(const SpaceEvent.duplicate());
        break;
      case SpaceMoreActionType.export:
        await showCollectionExport(context, widget.space);
        break;
      case SpaceMoreActionType.divider:
        break;
    }
  }

  Future<void> _showRenameDialog() async {
    await showAFTextFieldDialog(
      context: context,
      title: LocaleKeys.space_rename.tr(),
      initialValue: widget.space.name,
      hintText: LocaleKeys.space_spaceName.tr(),
      onConfirm: (name) {
        context.read<SpaceBloc>().add(
              SpaceEvent.rename(
                space: widget.space,
                name: name,
              ),
            );
      },
    );
  }

  void _showManageSpaceDialog(BuildContext context) {
    final spaceBloc = context.read<SpaceBloc>();
    showDialog(
      context: context,
      builder: (_) {
        return Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12.0),
          ),
          child: BlocProvider.value(
            value: spaceBloc,
            child: const ManageSpacePopup(),
          ),
        );
      },
    );
  }

  void _showDeleteSpaceDialog(BuildContext context) {
    final spaceBloc = context.read<SpaceBloc>();
    final space = spaceBloc.state.currentSpace;
    final name = space != null ? space.name : '';
    showConfirmDeletionDialog(
      context: context,
      name: name,
      description: LocaleKeys.space_deleteConfirmationDescription.tr(),
      onConfirm: () {
        context.read<SpaceBloc>().add(const SpaceEvent.delete(null));
      },
    );
  }
}
