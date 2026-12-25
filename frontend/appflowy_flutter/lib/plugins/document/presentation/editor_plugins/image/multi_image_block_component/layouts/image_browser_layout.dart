import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/document/application/document_bloc.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/common.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/image_util.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/multi_image_block_component/layouts/multi_image_layouts.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/multi_image_block_component/layouts/photo_gallery_browser.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/multi_image_block_component/multi_image_block_component.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/resource_node_cleanup.dart';
import 'package:appflowy/shared/patterns/file_type_patterns.dart';
import 'package:appflowy/workspace/presentation/widgets/image_viewer/image_provider.dart';
import 'package:appflowy/workspace/presentation/widgets/image_viewer/interactive_image_viewer.dart';
import 'package:appflowy_backend/protobuf/flowy-user/user_profile.pb.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra/theme_extension.dart';
import 'package:flowy_infra_ui/style_widget/hover.dart';
import 'package:flowy_infra_ui/style_widget/text.dart';
import 'package:flowy_infra_ui/widget/flowy_tooltip.dart';
import 'package:flowy_infra_ui/widget/spacing.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../image_render.dart';

class ImageBrowserLayout extends ImageBlockMultiLayout {
  const ImageBrowserLayout({
    super.key,
    required super.node,
    required super.editorState,
    required super.images,
    required super.indexNotifier,
    required super.isLocalMode,
    required this.onIndexChanged,
  });

  final void Function(int) onIndexChanged;

  @override
  State<ImageBrowserLayout> createState() => _ImageBrowserLayoutState();
}

class _ImageBrowserLayoutState extends State<ImageBrowserLayout> {
  UserProfilePB? _userProfile;
  bool isDraggingFiles = false;

  @override
  void initState() {
    super.initState();
    _userProfile = context.read<UserWorkspaceBloc?>()?.state.userProfile ??
        context.read<DocumentBloc>().state.userProfilePB;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        PhotoGalleryBrowser(
          count: widget.images.length,
          selectedIndex: widget.indexNotifier.value,
          onIndexChanged: widget.onIndexChanged,
          onOverflow: (index) => _openInteractiveViewer(context, index),
          buildPhoto: (index) => GestureDetector(
            onDoubleTap: () => _openInteractiveViewer(context),
            child: ImageRender(
              image: widget.images[index],
              userProfile: _userProfile,
              fit: BoxFit.contain,
            ),
          ),
          buildThumbnail: (index) => ThumbnailItem(
            images: widget.images,
            index: index,
            userProfile: _userProfile,
            onDeleted: () async {
              final transaction = widget.editorState.transaction;
              final images = widget.images.toList()..removeAt(index);
              transaction.updateNode(
                widget.node,
                {
                  MultiImageBlockKeys.images:
                      images.map((e) => e.toJson()).toList(),
                  MultiImageBlockKeys.layout:
                      widget.node.attributes[MultiImageBlockKeys.layout],
                },
              );
              await widget.editorState.apply(transaction);
              widget.onIndexChanged(
                widget.indexNotifier.value > 0
                    ? widget.indexNotifier.value - 1
                    : 0,
              );
            },
          ),
          buildOverflow: (index, remaining) => Stack(
            fit: StackFit.expand,
            children: [
              ImageRender(image: widget.images[index], userProfile: _userProfile),
              ColoredBox(
                color: Colors.white.withValues(alpha: 0.5),
                child: Center(
                  child: FlowyText(
                    '+$remaining',
                    color: AFThemeExtension.of(context).strongText,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ),
        Positioned.fill(
          child: DropTarget(
            onDragEntered: (_) => setState(() => isDraggingFiles = true),
            onDragExited: (_) => setState(() => isDraggingFiles = false),
            onDragDone: (details) {
              setState(() => isDraggingFiles = false);
              // Only accept files where the mimetype is an image,
              // or the file extension is a known image format,
              // otherwise we assume it's a file we cannot display.
              final imageFiles = details.files
                  .where(
                    (file) =>
                        file.mimeType?.startsWith('image/') ??
                        false || imgExtensionRegex.hasMatch(file.name),
                  )
                  .toList();
              final paths = imageFiles.map((file) => file.path).toList();
              WidgetsBinding.instance.addPostFrameCallback(
                (_) async => insertLocalImages(paths),
              );
            },
            child: !isDraggingFiles
                ? const SizedBox.shrink()
                : SizedBox.expand(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.5),
                      ),
                      child: Center(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const FlowySvg(
                              FlowySvgs.download_s,
                              size: Size.square(28),
                            ),
                            const HSpace(12),
                            Flexible(
                              child: FlowyText(
                                LocaleKeys
                                    .document_plugins_image_dropImageToInsert
                                    .tr(),
                                color: AFThemeExtension.of(context).strongText,
                                fontSize: 22,
                                fontWeight: FontWeight.w500,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  void _openInteractiveViewer(BuildContext context, [int? index]) => showDialog(
        context: context,
        builder: (_) => InteractiveImageViewer(
          userProfile: _userProfile,
          imageProvider: AFBlockImageProvider(
            images: widget.images,
            initialIndex: index ?? widget.indexNotifier.value,
            onDeleteImage: (index) async {
              final transaction = widget.editorState.transaction;
              final newImages = widget.images.toList();
              newImages.removeAt(index);

              widget.onIndexChanged(
                widget.indexNotifier.value > 0
                    ? widget.indexNotifier.value - 1
                    : 0,
              );

              if (newImages.isNotEmpty) {
                transaction.updateNode(
                  widget.node,
                  {
                    MultiImageBlockKeys.images:
                        newImages.map((e) => e.toJson()).toList(),
                    MultiImageBlockKeys.layout:
                        widget.node.attributes[MultiImageBlockKeys.layout],
                  },
                );
              } else {
                await cleanupResourceNodesBeforeDelete(
                  widget.editorState,
                  [widget.node],
                );
                transaction.deleteNode(widget.node);
              }

              await widget.editorState.apply(transaction);
            },
          ),
        ),
      );

  Future<void> insertLocalImages(List<String?> urls) async {
    if (urls.isEmpty || urls.every((path) => path?.isEmpty ?? true)) {
      return;
    }

    final isLocalMode = context.read<DocumentBloc>().isLocalMode;
    final transaction = widget.editorState.transaction;
    final images = await extractAndUploadImages(context, urls, isLocalMode);
    if (images.isEmpty) {
      return;
    }

    final newImages = [...widget.images, ...images];
    final imagesJson = newImages.map((image) => image.toJson()).toList();

    transaction.updateNode(widget.node, {
      MultiImageBlockKeys.images: imagesJson,
      MultiImageBlockKeys.layout:
          widget.node.attributes[MultiImageBlockKeys.layout],
    });

    await widget.editorState.apply(transaction);
  }
}

@visibleForTesting
class ThumbnailItem extends StatefulWidget {
  const ThumbnailItem({
    super.key,
    required this.images,
    required this.index,
    required this.onDeleted,
    this.userProfile,
  });

  final List<ImageBlockData> images;
  final int index;
  final VoidCallback onDeleted;
  final UserProfilePB? userProfile;

  @override
  State<ThumbnailItem> createState() => _ThumbnailItemState();
}

class _ThumbnailItemState extends State<ThumbnailItem> {
  bool isHovering = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => isHovering = true),
      onExit: (_) => setState(() => isHovering = false),
      child: Stack(
        children: [
          Positioned.fill(
            child: ImageRender(
              image: widget.images[widget.index],
              userProfile: widget.userProfile,
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: AnimatedOpacity(
              opacity: isHovering ? 1 : 0,
              duration: const Duration(milliseconds: 100),
              child: FlowyTooltip(
                message: LocaleKeys.button_delete.tr(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onDeleted,
                  child: FlowyHover(
                    resetHoverOnRebuild: false,
                    style: HoverStyle(
                      backgroundColor: Colors.black.withValues(alpha: 0.6),
                      hoverColor: Colors.black.withValues(alpha: 0.9),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: FlowySvg(FlowySvgs.delete_s, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
