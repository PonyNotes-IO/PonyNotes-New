import 'dart:io';

import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/settings/share/external_import_space_service.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:flowy_infra/file_picker/file_picker_service.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'import_progress_dialog.dart';
import 'import_source_dialog.dart';
import 'obsidian_import_service.dart';

class ObsidianImportDialog extends StatefulWidget {
  const ObsidianImportDialog({
    this.runImport = _importSelectedVault,
    this.onBackgroundResult,
    super.key,
  });

  final Future<int> Function(String path, ValueChanged<ObsidianImportProgress>)
      runImport;
  final ValueChanged<int?>? onBackgroundResult;

  @override
  State<ObsidianImportDialog> createState() => _ObsidianImportDialogState();
}

class _ObsidianImportDialogState extends State<ObsidianImportDialog> {
  bool _picking = false;
  bool _background = false;
  String? _path;
  String? _error;
  int? _count;
  ObsidianImportProgress? _progress;

  bool get _running => _path != null && _count == null && _error == null;

  Future<void> _import() async {
    setState(() {
      _picking = true;
      _error = null;
    });
    String? path;
    try {
      path = await getIt<FilePickerService>().getDirectoryPath();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _picking = false);
    }
    if (path == null || path.trim().isEmpty || !mounted) return;

    setState(() => _path = path);
    final onBackgroundResult = widget.onBackgroundResult;
    int? count;
    String? error;
    try {
      count = await widget.runImport(path, (progress) {
        if (mounted && !_background) setState(() => _progress = progress);
      });
    } catch (failure) {
      error = failure.toString();
    }
    if (!mounted || _background) {
      onBackgroundResult?.call(count);
      return;
    }
    setState(() {
      _count = count;
      _error = error;
    });
  }

  String _text(String zh, String en) =>
      Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

  @override
  Widget build(BuildContext context) {
    final title = _text('从 Obsidian 导入', 'Import from Obsidian');
    final colors = Theme.of(context).colorScheme;
    final path = _path;
    if (path == null) {
      return PopScope(
        canPop: !_picking,
        child: ImportSourceDialog(
          title: title,
          description: _text(
            '导入 Markdown 笔记，保留原有文件夹层级',
            'Import Markdown notes and keep the original folder hierarchy',
          ),
          picker: ImportSourcePicker(
            icon: Icons.folder_open_outlined,
            label: Text(
              _text('选择仓库文件夹', 'Choose a vault folder'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            hint: _text(
              '请选择 Vault（仓库）的根文件夹',
              'Select the root folder of your vault',
            ),
            onPressed: _picking ? null : _import,
          ),
          status: _error == null
              ? null
              : Text(_error!, style: TextStyle(color: colors.error)),
          instructions: _text(
            '导入位置为「外部导入 → 仓库名称」，原文件不会更改。\n附件复制和 [[双链]] 转换暂不包含。',
            'Find your vault under External Import. The original files stay intact.\nAttachments and [[wikilinks]] are not migrated.',
          ),
          cancelLabel: _text('取消', 'Cancel'),
          onCancel: _picking ? null : () => Navigator.of(context).pop(),
        ),
      );
    }

    final progress = _progress;
    final count = _count;
    final vault = p.basename(p.normalize(p.absolute(path)));
    final status = count != null
        ? _text(
            '已将 $count 篇笔记导入「外部导入 → $vault」。',
            'Imported $count notes into External Import → $vault.',
          )
        : _error ??
            (progress == null
                ? _text('正在读取仓库中的 Markdown 笔记…', 'Reading Markdown notes…')
                : _text(
                    '已导入 ${progress.importedNotes}/${progress.totalNotes} 篇。',
                    'Imported ${progress.importedNotes}/${progress.totalNotes} notes.',
                  ));
    final lastNote = progress?.lastNote;
    return PopScope<int>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _running) _background = true;
      },
      child: ImportProgressDialog(
        title: _running
            ? title
            : count != null
                ? _text('导入完成', 'Import complete')
                : _text('导入中断', 'Import interrupted'),
        processing: _running,
        subtitle: Text(
          _running
              ? _text(
                  '保留文件夹层级。关闭此窗口后，导入会在小马笔记中继续。',
                  'Keeps the folder hierarchy. Import continues in the app when you close this window.',
                )
              : vault,
          maxLines: _running ? null : 1,
          overflow: _running ? null : TextOverflow.ellipsis,
        ),
        progressLabel: _text('Obsidian 导入进度', 'Obsidian import progress'),
        percent: count != null
            ? 100
            : _running
                ? progress == null
                    ? 0
                    : (progress.importedNotes * 100 ~/ progress.totalNotes)
                        .clamp(0, 99)
                : null,
        status: TextSpan(
          text: status,
          style: _error == null ? null : TextStyle(color: colors.error),
          children: [
            if (_running && lastNote != null)
              TextSpan(
                text: _text(' 最近导入：$lastNote', ' Last imported: $lastNote'),
              ),
          ],
        ),
        primary: (
          label: count != null
              ? _text('完成', 'Done')
              : _text('关闭窗口', 'Close window'),
          onPressed: () => Navigator.of(context).pop(count),
        ),
        secondary: _running
            ? null
            : (
                label: count != null
                    ? _text('导入更多', 'Import more')
                    : _text('选择其他文件夹', 'Choose another folder'),
                onPressed: () => setState(() {
                      _path = null;
                      _count = null;
                      _error = null;
                      _progress = null;
                    }),
              ),
      ),
    );
  }
}

Future<int> _importSelectedVault(
  String path,
  ValueChanged<ObsidianImportProgress> onProgress,
) async {
  final result = await FolderEventReadCurrentWorkspace().send();
  final workspace = result.fold(
    (value) => value,
    (error) => throw StateError(error.msg),
  );
  final space = await ExternalImportSpaceService.getOrCreate(workspace.id);
  return importObsidianVault(
    Directory(path),
    parentViewId: space.id,
    onProgress: onProgress,
  );
}
