import 'package:flutter/material.dart';

import 'package:appflowy/plugins/document/application/document_bloc.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/common.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/multi_image_block_component/image_render.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/multi_image_block_component/layouts/multi_image_layouts.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/multi_image_block_component/layouts/photo_gallery_grid.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/multi_image_block_component/multi_image_block_component.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/resource_node_cleanup.dart';
import 'package:appflowy/workspace/presentation/widgets/image_viewer/image_provider.dart';
import 'package:appflowy/workspace/presentation/widgets/image_viewer/interactive_image_viewer.dart';
import 'package:appflowy_backend/protobuf/flowy-user/user_profile.pb.dart';
import 'package:provider/provider.dart';

class ImageGridLayout extends ImageBlockMultiLayout {
  const ImageGridLayout({
    super.key,
    required super.node,
    required super.editorState,
    required super.images,
    required super.indexNotifier,
    required super.isLocalMode,
  });

  @override
  State<ImageGridLayout> createState() => _ImageGridLayoutState();
}

class _ImageGridLayoutState extends State<ImageGridLayout> {
  @override
  Widget build(BuildContext context) {
    return StaggeredGridBuilder(
      images: widget.images,
      onImageDoubleTapped: (index) {
        _openInteractiveViewer(context, index);
      },
    );
  }

  void _openInteractiveViewer(BuildContext context, int index) => showDialog(
        context: context,
        builder: (_) => InteractiveImageViewer(
          userProfile: context.read<DocumentBloc>().state.userProfilePB,
          imageProvider: AFBlockImageProvider(
            images: widget.images,
            initialIndex: index,
            onDeleteImage: (index) async {
              final transaction = widget.editorState.transaction;
              final newImages = widget.images.toList();
              newImages.removeAt(index);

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
}

/// Draws a staggered grid of images, where the pattern is based
/// on the amount of images to fill the grid at all times.
///
/// They will be alternating depending on the current index of the images, such that
/// the layout is reversed in odd segments.
///
/// If there are 4 images in the last segment, this layout will be used:
/// ┌─────┐┌─┐┌─┐
/// │     │└─┘└─┘
/// │     │┌────┐
/// └─────┘└────┘
///
/// If there are 3 images in the last segment, this layout will be used:
/// ┌─────┐┌────┐
/// │     │└────┘
/// │     │┌────┐
/// └─────┘└────┘
///
/// If there are 2 images in the last segment, this layout will be used:
/// ┌─────┐┌─────┐
/// │     ││     │
/// └─────┘└─────┘
///
/// If there is 1 image in the last segment, this layout will be used:
/// ┌──────────┐
/// │          │
/// └──────────┘
class StaggeredGridBuilder extends StatefulWidget {
  const StaggeredGridBuilder({
    super.key,
    required this.images,
    required this.onImageDoubleTapped,
  });

  final List<ImageBlockData> images;
  final void Function(int) onImageDoubleTapped;

  @override
  State<StaggeredGridBuilder> createState() => _StaggeredGridBuilderState();
}

class _StaggeredGridBuilderState extends State<StaggeredGridBuilder> {
  late final UserProfilePB? _userProfile;

  @override
  void initState() {
    super.initState();
    _userProfile = context.read<DocumentBloc>().state.userProfilePB;
  }

  @override
  Widget build(BuildContext context) {
    return PhotoGalleryGrid(
      count: widget.images.length,
      buildPhoto: (index) => GestureDetector(
        onDoubleTap: () => widget.onImageDoubleTapped(index),
        child: ImageRender(
          image: widget.images[index],
          userProfile: _userProfile,
          borderRadius: BorderRadius.zero,
        ),
      ),
    );
  }
}
