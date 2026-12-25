import 'dart:io';

import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/workspace/application/export/collection_archive.dart';
import 'package:appflowy/workspace/application/export/collection_document.dart';
import 'package:appflowy/workspace/application/export/special_export.dart';
import 'package:appflowy/workspace/application/sidebar/space/space_bloc.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flowy_infra/file_picker/file_picker_service.dart';
import 'package:flowy_infra/platform_extension.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:get_it/get_it.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

Future<void> showCollectionExport(BuildContext context, ViewPB view) async {
  if (view.isSpace
      ? view.spacePermission != SpacePermission.private
      : view.layout != ViewLayoutPB.Folder) {
    return;
  }
  await showDialog<void>(
    context: context,
    barrierColor: AppFlowyTheme.of(context).surfaceColorScheme.overlay,
    barrierDismissible: false,
    builder: (_) => _ExportDialog(view),
  );
}

class _ExportDialog extends StatefulWidget {
  const _ExportDialog(this.view);
  final ViewPB view;

  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<_ExportDialog> {
  CollectionArchive? _job;
  String? _result;
  String _label = '正在读取目录';
  int _done = 0;
  int _total = 0;
  bool _saving = false;
  bool _cancelling = false;

  @override
  void dispose() {
    _job?.cancel();
    super.dispose();
  }

  void _cancel() {
    setState(() => _cancelling = true);
    _job?.cancel();
  }

  Future<void> _export(bool pdf) async {
    final view = widget.view;
    final job = CollectionArchive(
      children: (page) async {
        final result = await ViewBackendService.getChildViews(viewId: page.id);
        return result.fold((children) => children, (error) => throw error);
      },
      extension: (page) => specialExtension(page) ?? (pdf ? '.pdf' : '.md'),
      render: (page, temp, path, targets, warn) =>
          specialExtension(page) != null
              ? exportSpecial(page, warn)
              : exportCollectionDocument(
                  page,
                  pdf: pdf,
                  temp: temp,
                  path: path,
                  targets: targets,
                  warn: warn,
                ),
      progress: (label, done, total) {
        if (!mounted) return;
        setState(() {
          _label = label;
          _done = done;
          _total = total;
        });
      },
    );
    setState(() => _job = job);
    Directory? scratch;
    String? message;
    try {
      scratch =
          await (await getTemporaryDirectory()).createTemp('notes-export-');
      final file =
          File(p.join(scratch.path, '${collectionName(view.name)}.zip'));
      final issues = await job.build(view, scratch, file, space: view.isSpace);
      if (!mounted || _cancelling) throw CollectionCancelled();
      setState(() => _saving = true);
      final size = MediaQuery.sizeOf(context);
      if (await _saveArchive(file, size)) {
        message = issues == 0
            ? '已导出 ${p.basename(file.path)}'
            : '导出时遇到 $issues 个问题。请查看压缩包内的「导出问题.txt」，部分页面或资源可能不完整。';
      }
    } on CollectionCancelled {
      // The dialog closes after the temporary files have been removed.
    } catch (error) {
      Log.error('Collection export failed: ${error.runtimeType}');
      message = _saving ? '未能保存压缩包，请检查保存位置和可用空间。' : '导出失败，请检查可用空间后重试。';
    } finally {
      try {
        await scratch?.delete(recursive: true);
      } on FileSystemException catch (error) {
        Log.error('Collection cleanup failed: ${error.osError}');
        message = '${message ?? '导出已取消'}\n未能清除导出缓存。';
      }
    }
    if (!mounted) return;
    if (message == null) {
      Navigator.pop(context);
    } else {
      setState(() {
        _job = null;
        _result = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final colors = Theme.of(context).colorScheme;
    final busy = _job != null;
    final complete = _result != null;
    return PopScope(
      canPop: !busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && busy && !_saving) _cancel();
      },
      child: Dialog(
        constraints: const BoxConstraints(maxWidth: 360),
        insetPadding: const EdgeInsets.all(16),
        shape: context.getPopoverDecoration().shape,
        backgroundColor: PlatformInfo.isMobile
            ? colors.surface
            : Theme.of(context).cardColor,
        elevation: 6,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AFModalHeader(
                leading: Semantics(
                  namesRoute: true,
                  header: true,
                  child: Text(
                    complete ? '导出结果' : '导出「${widget.view.nameOrDefault}」',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                trailing: [
                  if (!busy && !complete)
                    Semantics(
                      button: true,
                      child: Tooltip(
                        message: '取消',
                        child: AFGhostButton.normal(
                          onTap: () => Navigator.pop(context),
                          padding: EdgeInsets.all(theme.spacing.s),
                          builder: (_, __, ___) => const FlowySvg(
                            FlowySvgs.toast_close_s,
                            size: Size.square(18),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (!busy && !complete)
                _formats(context)
              else ...[
                AFModalBody(
                  child: complete
                      ? Text(
                          _result!,
                          style: theme.textStyle.body
                              .standard(color: colors.onSurface),
                        )
                      : _progress(context),
                ),
                if (complete || !_saving)
                  AFModalFooter(
                    trailing: [
                      AFOutlinedTextButton.normal(
                        text: complete ? '完成' : '取消导出',
                        disabled: !complete && _cancelling,
                        onTap:
                            complete ? () => Navigator.pop(context) : _cancel,
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _formats(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              '每篇笔记单独保存，按原目录打包为 ZIP。',
              style: theme.textStyle.body
                  .standard(
                    color: colors.onSurface.withValues(alpha: 0.75),
                  )
                  .copyWith(fontSize: 13),
            ),
          ),
          const Divider(height: 24, indent: 12, endIndent: 12),
          for (final pdf in [false, true])
            Semantics(
              button: true,
              child: AFGhostButton.normal(
                onTap: () => _export(pdf),
                padding: const EdgeInsets.all(12),
                builder: (context, hovering, _) => Row(
                  spacing: theme.spacing.l,
                  children: [
                    SizedBox.square(
                      dimension: 20,
                      child: pdf
                          ? const Center(
                              child: FaIcon(FontAwesomeIcons.filePdf, size: 18),
                            )
                          : const FlowySvg(FlowySvgs.export_markdown_s),
                    ),
                    Expanded(
                      child: Text(
                        pdf ? 'PDF' : 'Markdown',
                        style: theme.textStyle.body.standard(
                          color: hovering
                              ? colors.onSurface
                              : Theme.of(context).textTheme.bodyMedium?.color,
                        ),
                      ),
                    ),
                    FlowySvg(
                      FlowySvgs.download_s,
                      opacity: hovering ? 1 : 0.65,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _progress(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _cancelling
              ? '正在取消…'
              : _saving
                  ? '正在保存压缩包…'
                  : _label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        LinearProgressIndicator(
          value: _total == 0 || _saving ? null : _done / _total,
          color: theme.colorScheme.primary,
          backgroundColor: theme.dividerColor,
          borderRadius: BorderRadius.circular(2),
        ),
        if (!_saving && _total > 0) ...[
          const SizedBox(height: 8),
          Text('已处理 $_done / $_total 篇笔记', style: theme.textTheme.bodySmall),
        ],
      ],
    );
  }
}

Future<bool> _saveArchive(File file, Size size) async {
  final name = p.basename(file.path);
  if (Platform.isAndroid) {
    const channel = MethodChannel('com.xiaomabiji.app.note/handwriting_export');
    final uri = await channel.invokeMethod<String>(
      'saveArchive',
      {'path': file.path, 'fileName': name},
    );
    return uri != null;
  }
  if (Platform.isIOS) {
    final result = await Share.shareXFiles(
      [XFile(file.path, mimeType: 'application/zip')],
      sharePositionOrigin: Rect.fromCenter(
        center: size.center(Offset.zero),
        width: 1,
        height: 1,
      ),
    );
    return result.status == ShareResultStatus.success;
  }
  final destination = await GetIt.instance<FilePickerService>().saveFile(
    dialogTitle: '保存压缩包',
    fileName: name,
    type: FileType.custom,
    allowedExtensions: ['zip'],
  );
  if (destination == null) return false;
  await file.copy(destination);
  return true;
}
