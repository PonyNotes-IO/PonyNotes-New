import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

import 'library_file.dart';

enum CloudFileDeleteAction { save, delete }

Future<CloudFileDeleteAction?> showCloudFileDeleteDialog(
  BuildContext context, {
  required String fileName,
  required String location,
  required int size,
  required bool hasLocalCopy,
}) {
  return showDialog<CloudFileDeleteAction>(
    context: context,
    barrierColor: AppFlowyTheme.of(context).surfaceColorScheme.overlay,
    builder: (context) {
      final theme = AppFlowyTheme.of(context);
      final dark = Theme.of(context).brightness == Brightness.dark;
      final text = theme.textColorScheme;
      return AlertDialog(
        backgroundColor: theme.surfaceContainerColorScheme.layer01,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(theme.borderRadius.xl),
          side: BorderSide(color: theme.borderColorScheme.primary),
        ),
        insetPadding: EdgeInsets.all(theme.spacing.xl),
        titlePadding: EdgeInsets.fromLTRB(
          theme.spacing.xxl,
          theme.spacing.xxl,
          theme.spacing.xxl,
          0,
        ),
        titleTextStyle: theme.textStyle.heading4.prominent(color: text.primary),
        title: const Text('删除云端文件？'),
        scrollable: true,
        contentPadding: EdgeInsets.fromLTRB(
          theme.spacing.xxl,
          theme.spacing.l,
          theme.spacing.xxl,
          theme.spacing.xl,
        ),
        content: SizedBox(
          width: AFModalDimension.S - 2 * theme.spacing.xxl,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: EdgeInsets.all(theme.spacing.m),
                decoration: BoxDecoration(
                  color: theme.fillColorScheme.contentVisible,
                  borderRadius: BorderRadius.circular(theme.borderRadius.m),
                ),
                child: Row(
                  children: [
                    LibraryFileIcon(fileName, size: 24),
                    SizedBox(width: theme.spacing.m),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            fileName,
                            style: theme.textStyle.body.enhanced(
                              color: text.primary,
                            ),
                          ),
                          SizedBox(height: theme.spacing.xs),
                          Text(
                            '${location} · ${libraryFileSize(size)}',
                            style: theme.textStyle.caption.standard(
                              color: text.secondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: theme.spacing.l),
              Text(
                '将永久删除云端文件并释放空间。已保存的本地文件不受影响。',
                style: theme.textStyle.body.standard(color: text.secondary),
              ),
              SizedBox(height: theme.spacing.s),
              Text(
                hasLocalCopy
                    ? '未保存副本的设备将无法再打开此文件。'
                    : '此设备未找到已保存的副本。如果还需要这个文件，请先另存。',
                style: theme.textStyle.body.standard(color: text.secondary),
              ),
            ],
          ),
        ),
        actionsPadding: EdgeInsets.fromLTRB(
          theme.spacing.xxl,
          0,
          theme.spacing.xxl,
          theme.spacing.xl,
        ),
        actionsOverflowButtonSpacing: theme.spacing.s,
        actions: [
          Semantics(
            button: true,
            child: AFOutlinedTextButton.normal(
              text: '取消',
              onTap: () => Navigator.pop(context),
            ),
          ),
          if (!hasLocalCopy)
            Semantics(
              button: true,
              child: AFOutlinedTextButton.normal(
                text: '先另存为',
                onTap: () => Navigator.pop(context, CloudFileDeleteAction.save),
              ),
            ),
          Semantics(
            button: true,
            child: AFFilledTextButton(
              text: '仅删除云端',
              onTap: () => Navigator.pop(context, CloudFileDeleteAction.delete),
              textColor: (_, __, ___) => text.onFill,
              // The default dark error fill is too bright for white text.
              backgroundColor: (_, hovering, __) => dark == hovering
                  ? AppFlowyPrimitiveTokens.red600
                  : AppFlowyPrimitiveTokens.red700,
            ),
          ),
        ],
      );
    },
  );
}
