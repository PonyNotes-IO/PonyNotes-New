import 'dart:io';
import 'package:flowy_infra/platform_extension.dart';

import 'package:appflowy/plugins/document/presentation/editor_drop_manager.dart';
import 'package:flutter/material.dart';

import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/mobile/presentation/bottom_sheet/bottom_sheet.dart';
import 'package:appflowy/plugins/document/application/prelude.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/actions/mobile_block_action_buttons.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/common.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/custom_image_block_component/custom_image_block_component.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/image_util.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/upload_image_menu/upload_image_menu.dart';
import 'package:appflowy/shared/patterns/file_type_patterns.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/settings/application_data_storage.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_editor/appflowy_editor.dart' hide UploadImageMenu;
import 'package:desktop_drop/desktop_drop.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra/uuid.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flowy_infra_ui/style_widget/hover.dart';
import 'package:flowy_infra_ui/style_widget/snap_bar.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart';
import 'package:path/path.dart' as p;
import 'package:string_validator/string_validator.dart';
import 'package:universal_platform/universal_platform.dart';

/// 编辑器内容区最大宽度（像素），用于插入图片时等比缩放
const _kImageEditorMaxWidth = 560.0;

class ImagePlaceholder extends StatefulWidget {
  const ImagePlaceholder({super.key, required this.node});

  final Node node;

  @override
  State<ImagePlaceholder> createState() => ImagePlaceholderState();
}

class ImagePlaceholderState extends State<ImagePlaceholder> {
  final controller = PopoverController();
  final documentService = DocumentService();
  late final editorState = context.read<EditorState>();

  late EditorDropManagerState? dropManagerState = PlatformInfo.isMobile
      ? null
      : context.read<EditorDropManagerState?>();

  bool get isDragEnabled =>
      dropManagerState?.isDropEnabled == true ||
      dropManagerState?.contains(CustomImageBlockKeys.type) == true;

  bool showLoading = false;
  String? errorMessage;

  bool isDraggingFiles = false;

  @override
  void didChangeDependencies() {
    if (Platform.isAndroid) {
      dropManagerState = context.read<EditorDropManagerState?>();
    }
    super.didChangeDependencies();
  }

  @override
  Widget build(BuildContext context) {
    final Widget child = DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
        border: isDraggingFiles
            ? Border.all(
                color: Theme.of(context).colorScheme.primary,
                width: 2,
              )
            : null,
      ),
      child: FlowyHover(
        style: HoverStyle(
          borderRadius: BorderRadius.circular(4),
        ),
        child: SizedBox(
          height: 52,
          child: Row(
            children: [
              const HSpace(10),
              FlowySvg(
                FlowySvgs.slash_menu_icon_image_s,
                size: const Size.square(24),
                color: Theme.of(context).hintColor,
              ),
              const HSpace(10),
              ..._buildTrailing(context),
            ],
          ),
        ),
      ),
    );

    if (PlatformInfo.isDesktopOrTabletOrWeb) {
      return AppFlowyPopover(
        controller: controller,
        direction: PopoverDirection.bottomWithCenterAligned,
        constraints: const BoxConstraints(
          maxWidth: 540,
          maxHeight: 360,
          minHeight: 80,
        ),
        clickHandler: PopoverClickHandler.gestureDetector,
        popupBuilder: (context) {
          return UploadImageMenu(
            allowMultipleImages: true,
            limitMaximumImageSize: !_isLocalMode(),
            supportTypes: const [
              UploadImageType.local,
              UploadImageType.url,
              UploadImageType.unsplash,
            ],
            onSelectedLocalImages: (files) {
              controller.close();
              WidgetsBinding.instance.addPostFrameCallback((_) async {
                final List<String> items = List.from(
                  files
                      .where((file) => file.path.isNotEmpty)
                      .map((file) => file.path),
                );
                if (items.isNotEmpty) {
                  await insertMultipleLocalImages(items);
                }
              });
            },
            onSelectedAIImage: (url) {
              controller.close();
              WidgetsBinding.instance.addPostFrameCallback((timeStamp) async {
                await insertAIImage(url);
              });
            },
            onSelectedNetworkImage: (url) {
              controller.close();
              WidgetsBinding.instance.addPostFrameCallback((timeStamp) async {
                await insertNetworkImage(url);
              });
            },
          );
        },
        child: DropTarget(
          enable: isDragEnabled,
          onDragEntered: (_) {
            if (isDragEnabled) {
              setState(() => isDraggingFiles = true);
            }
          },
          onDragExited: (_) {
            setState(() => isDraggingFiles = false);
          },
          onDragDone: (details) {
            // Only accept files where the mimetype is an image,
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
              (_) async => insertMultipleLocalImages(paths),
            );
          },
          child: child,
        ),
      );
    } else {
      return MobileBlockActionButtons(
        node: widget.node,
        editorState: editorState,
        child: GestureDetector(
          onTap: () {
            editorState.updateSelectionWithReason(null, extraInfo: {});
            showUploadImageMenu();
          },
          child: child,
        ),
      );
    }
  }

  List<Widget> _buildTrailing(BuildContext context) {
    if (errorMessage != null) {
      return [
        Flexible(
          child: FlowyText(
            '${LocaleKeys.document_plugins_image_imageUploadFailed.tr()}: ${errorMessage!}',
            maxLines: 3,
          ),
        ),
      ];
    } else if (showLoading) {
      return [
        FlowyText(
          LocaleKeys.document_imageBlock_imageIsUploading.tr(),
        ),
        const HSpace(8),
        const CircularProgressIndicator.adaptive(),
      ];
    } else {
      return [
        Flexible(
          child: FlowyText(
            PlatformInfo.isDesktopOrTablet
                ? isDraggingFiles
                    ? LocaleKeys.document_plugins_image_dropImageToInsert.tr()
                    : LocaleKeys.document_plugins_image_addAnImageDesktop.tr()
                : LocaleKeys.document_plugins_image_addAnImageMobile.tr(),
            color: Theme.of(context).hintColor,
          ),
        ),
      ];
    }
  }

  void showUploadImageMenu() {
    if (PlatformInfo.isDesktopOrTabletOrWeb) {
      controller.show();
    } else {
      final isLocalMode = _isLocalMode();
      showMobileBottomSheet(
        context,
        title: LocaleKeys.editor_image.tr(),
        showHeader: true,
        showCloseButton: true,
        showDragHandle: true,
        builder: (context) {
          return Container(
            margin: const EdgeInsets.only(top: 12.0),
            constraints: const BoxConstraints(
              maxHeight: 340,
              minHeight: 80,
            ),
            child: UploadImageMenu(
              limitMaximumImageSize: !isLocalMode,
              supportTypes: const [
                UploadImageType.local,
                UploadImageType.url,
                UploadImageType.unsplash,
              ],
              onSelectedLocalImages: (files) async {
                context.pop();

                final items = files
                    .where((file) => file.path.isNotEmpty)
                    .map((file) => file.path)
                    .toList();

                await insertMultipleLocalImages(items);
              },
              onSelectedAIImage: (url) async {
                context.pop();
                await insertAIImage(url);
              },
              onSelectedNetworkImage: (url) async {
                context.pop();
                await insertNetworkImage(url);
              },
            ),
          );
        },
      );
    }
  }

  Future<void> insertMultipleLocalImages(List<String> urls) async {
    controller.close();

    if (urls.isEmpty) {
      return;
    }

    setState(() {
      showLoading = true;
      errorMessage = null;
    });

    bool hasError = false;

    if (_isLocalMode()) {
      final first = urls.removeAt(0);
      final firstPath = await saveImageToLocalStorage(first);

      // 读取原图尺寸并等比缩放至编辑器最大宽度内
      double? targetWidth;
      double? targetHeight;
      if (firstPath != null) {
        final dims = await getImageDimensions(firstPath);
        if (dims != null) {
          final (origW, origH) = dims;
          if (origW > 0 && origH > 0) {
            final scale = (origW > _kImageEditorMaxWidth)
                ? _kImageEditorMaxWidth / origW
                : 1.0;
            targetWidth = origW * scale;
            targetHeight = origH * scale;
          }
        }
      }

      final transaction = editorState.transaction;
      final firstAttrs = <String, dynamic>{
        CustomImageBlockKeys.url: firstPath,
        CustomImageBlockKeys.imageType: CustomImageType.local.toIntValue(),
      };
      if (targetWidth != null) firstAttrs[CustomImageBlockKeys.width] = targetWidth;
      if (targetHeight != null) firstAttrs[CustomImageBlockKeys.height] = targetHeight;
      transaction.updateNode(widget.node, firstAttrs);

      if (urls.isNotEmpty) {
        // Create new nodes for the rest of the images:
        final imageData = await Future.wait(urls.map((url) async {
          final savedPath = await saveImageToLocalStorage(url);
          if (savedPath == null || savedPath.isEmpty) {
            return null;
          }
          // 读取每张图片尺寸并等比缩放
          final dims = await getImageDimensions(savedPath);
          double? imgWidth;
          double? imgHeight;
          if (dims != null) {
            final (origW, origH) = dims;
            if (origW > 0 && origH > 0) {
              final scale = (origW > _kImageEditorMaxWidth)
                  ? _kImageEditorMaxWidth / origW
                  : 1.0;
              imgWidth = origW * scale;
              imgHeight = origH * scale;
            }
          }
          return (path: savedPath, width: imgWidth, height: imgHeight);
        }));
        imageData.removeWhere((data) => data == null);

        transaction.insertNodes(
          widget.node.path.next,
          imageData.map((data) => customImageNode(
                url: data!.path,
                width: data.width,
                height: data.height,
              )).toList(),
        );
      }

      await editorState.apply(transaction);
    } else {
      final transaction = editorState.transaction;

      bool isFirst = true;
      for (final url in urls) {
        // 上传前读取本地图片尺寸（等比缩放至最大宽度）
        double? targetWidth;
        double? targetHeight;
        if (url.isNotEmpty) {
          final dims = await getImageDimensions(url);
          if (dims != null) {
            final (origW, origH) = dims;
            if (origW > 0 && origH > 0) {
              final scale = (origW > _kImageEditorMaxWidth)
                  ? _kImageEditorMaxWidth / origW
                  : 1.0;
              targetWidth = origW * scale;
              targetHeight = origH * scale;
            }
          }
        }

        // Upload to cloud
        final (path, error) = await saveImageToCloudStorage(
          url,
          context.read<DocumentBloc>().documentId,
          waitForUpload: false,
        );

        if (error != null) {
          hasError = true;

          if (isFirst) {
            setState(() => errorMessage = error);
          }

          continue;
        }

        if (path != null) {
          if (isFirst) {
            isFirst = false;
            final attrs = <String, dynamic>{
              CustomImageBlockKeys.url: path,
              CustomImageBlockKeys.name: p.basename(url),
              CustomImageBlockKeys.imageType:
                  CustomImageType.internal.toIntValue(),
            };
            if (targetWidth != null) attrs[CustomImageBlockKeys.width] = targetWidth;
            if (targetHeight != null) attrs[CustomImageBlockKeys.height] = targetHeight;
            transaction.updateNode(widget.node, attrs);
          } else {
            transaction.insertNode(
              widget.node.path.next,
              customImageNode(
                url: path,
                name: p.basename(url),
                type: CustomImageType.internal,
                width: targetWidth,
                height: targetHeight,
              ),
            );
          }
        }
      }

      await editorState.apply(transaction);
    }

    setState(() => showLoading = false);

    if (hasError && mounted) {
      showSnapBar(
        context,
        LocaleKeys.document_imageBlock_error_multipleImagesFailed.tr(),
      );
    }
  }

  Future<void> insertAIImage(String url) async {
    if (url.isEmpty || !isURL(url)) {
      // show error
      showToastNotification(
        message: LocaleKeys.document_imageBlock_error_invalidImage.tr(),
        type: ToastificationType.error,
      );
      return;
    }

    final path = await getIt<ApplicationDataStorage>().getPath();
    final imagePath = p.join(path, 'images');
    try {
      // create the directory if not exists
      final directory = Directory(imagePath);
      if (!directory.existsSync()) {
        await directory.create(recursive: true);
      }
      final uri = Uri.parse(url);
      final copyToPath = p.join(
        imagePath,
        'tmp_${uuid()}${p.extension(uri.path)}',
      );

      final response = await get(uri);
      await File(copyToPath).writeAsBytes(response.bodyBytes);
      await insertMultipleLocalImages([copyToPath]);
      await File(copyToPath).delete();
    } catch (e) {
      Log.error('cannot save image file', e);
    }
  }

  Future<void> insertNetworkImage(String url) async {
    if (url.isEmpty || !isURL(url)) {
      // show error
      showToastNotification(
        message: LocaleKeys.document_imageBlock_error_invalidImage.tr(),
        type: ToastificationType.error,
      );
      return;
    }

    final transaction = editorState.transaction;
    transaction.updateNode(widget.node, {
      CustomImageBlockKeys.url: url,
      CustomImageBlockKeys.imageType: CustomImageType.external.toIntValue(),
    });
    await editorState.apply(transaction);
  }

  bool _isLocalMode() {
    return context.read<DocumentBloc>().isLocalMode;
  }
}
