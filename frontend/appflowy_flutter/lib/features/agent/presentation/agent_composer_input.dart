import 'dart:typed_data';

import 'package:appflowy/plugins/document/presentation/editor_plugins/copy_and_paste/clipboard_image_reader.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

class AgentComposerInput extends StatefulWidget {
  const AgentComposerInput({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onImagePasted,
    this.enabled = true,
    this.readImage = readImageFromClipboard,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<PlatformFile>? onImagePasted;
  final bool enabled;
  final Future<(String, Uint8List?)?> Function() readImage;

  @override
  State<AgentComposerInput> createState() => _AgentComposerInputState();
}

class _AgentComposerInputState extends State<AgentComposerInput> {
  Future<void> _paste(
    VoidCallback pasteText, {
    VoidCallback? hideToolbar,
  }) async {
    if (widget.onImagePasted == null) {
      pasteText();
      return;
    }
    final image = await widget.readImage();
    if (!mounted || !widget.enabled || !widget.focusNode.hasFocus) return;
    final bytes = image?.$2;
    if (image == null || bytes == null || bytes.isEmpty) {
      pasteText();
      return;
    }
    hideToolbar?.call();
    widget.onImagePasted?.call(
      PlatformFile(
        name: 'pasted_${DateTime.now().microsecondsSinceEpoch}.${image.$1}',
        size: bytes.length,
        bytes: bytes,
      ),
    );
  }

  Widget _contextMenu(BuildContext context, EditableTextState editable) {
    if (kIsWeb || widget.onImagePasted == null) {
      if (defaultTargetPlatform == TargetPlatform.iOS &&
          SystemContextMenu.isSupported(context)) {
        return SystemContextMenu.editableText(editableTextState: editable);
      }
      return AdaptiveTextSelectionToolbar.editableText(
        editableTextState: editable,
      );
    }

    // The default menu hides Paste if the clipboard contains only an image.
    final buttons = editable.contextMenuButtonItems.toList();
    final index = buttons.indexWhere(
      (item) => item.type == ContextMenuButtonType.paste,
    );
    final paste = ContextMenuButtonItem(
      type: ContextMenuButtonType.paste,
      onPressed: () => _paste(
        () => editable.pasteText(SelectionChangedCause.toolbar),
        hideToolbar: editable.hideToolbar,
      ),
    );
    if (index == -1) {
      buttons.add(paste);
    } else {
      buttons[index] = paste;
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editable.contextMenuAnchors,
      buttonItems: buttons,
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = AppFlowyTheme.of(context).textColorScheme.primary;
    return Actions(
      actions: {
        if (!kIsWeb && widget.enabled && widget.onImagePasted != null)
          PasteTextIntent: _AgentPasteAction(_paste),
      },
      child: TextField(
        controller: widget.controller,
        focusNode: widget.focusNode,
        minLines: 1,
        maxLines: 5,
        enabled: widget.enabled,
        contextMenuBuilder: _contextMenu,
        style: TextStyle(fontSize: 14, height: 1.5, color: color),
        decoration: InputDecoration(
          hintText: '我可以帮你写代码、写作各种创意内容，请把你的任务交给我吧～',
          hintMaxLines: 1,
          hintStyle: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w400,
            color: color.withValues(alpha: .42),
          ),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          contentPadding: const EdgeInsets.only(top: 2, bottom: 8),
          isDense: true,
        ),
      ),
    );
  }
}

class _AgentPasteAction extends Action<PasteTextIntent> {
  _AgentPasteAction(this.paste);

  final Future<void> Function(VoidCallback) paste;

  @override
  Object? invoke(PasteTextIntent intent) {
    // Capture Flutter's normal text action before it clears callingAction.
    final fallback = callingAction;
    return paste(() => fallback?.invoke(intent));
  }
}
