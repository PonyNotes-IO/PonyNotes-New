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

  final Future<ObsidianImportSummary> Function(
    String path,
    ValueChanged<ObsidianImportProgress>,
  ) runImport;
  final ValueChanged<ObsidianImportSummary?>? onBackgroundResult;

  @override
  State<ObsidianImportDialog> createState() => _ObsidianImportDialogState();
}

class _ObsidianImportDialogState extends State<ObsidianImportDialog> {
  bool _picking = false;
  bool _background = false;
  String? _path;
  String? _error;
  ObsidianImportSummary? _summary;
  ObsidianImportProgress? _progress;

  bool get _running => _path != null && _summary == null && _error == null;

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
    ObsidianImportSummary? summary;
    String? error;
    try {
      summary = await widget.runImport(path, (progress) {
        if (mounted && !_background) setState(() => _progress = progress);
      });
    } catch (failure) {
      error = failure.toString();
    }
    if (!mounted || _background) {
      onBackgroundResult?.call(summary);
      return;
    }
    setState(() {
      _summary = summary;
      _error = summary?.error ?? error;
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
    final summary = _summary;
    final succeeded = summary != null && _error == null;
    final allSkipped =
        succeeded && summary.imported == 0 && summary.skipped > 0;
    final vault = p.basename(p.normalize(p.absolute(path)));
    final status = _error ??
        (progress == null
            ? _text('正在读取仓库中的 Markdown 笔记…', 'Reading Markdown notes…')
            : _text(
                '已处理 ${progress.processedNotes}/${progress.totalNotes} 篇。',
                'Processed ${progress.processedNotes}/${progress.totalNotes} notes.',
              ));
    final lastNote = progress?.lastNote;
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _running) _background = true;
      },
      child: ImportProgressDialog(
        title: _running
            ? title
            : succeeded
                ? allSkipped
                    ? _text('没有新增笔记', 'No new notes')
                    : _text('导入完成', 'Import complete')
                : _text('导入中断', 'Import interrupted'),
        processing: _running,
        subtitle: Text(
          _running
              ? _text(
                  '保留文件夹层级。关闭此窗口后，导入会在小马笔记中继续。',
                  'Keeps the folder hierarchy. Import continues in the app when you close this window.',
                )
              : allSkipped
                  ? _text(
                      '这个仓库的笔记都已导入，没有重复创建。',
                      'These notes are already imported.',
                    )
                  : _text(
                      '导入位置：外部导入 → $vault。附件未复制。',
                      'Location: External Import → $vault. Attachments were not copied.',
                    ),
        ),
        progressLabel: _text('Obsidian 导入进度', 'Obsidian import progress'),
        percent: _running
            ? progress == null
                ? 0
                : (progress.processedNotes * 100 ~/ progress.totalNotes)
                    .clamp(0, 99)
            : null,
        status: succeeded
            ? null
            : TextSpan(
                text: status,
                style: _error == null ? null : TextStyle(color: colors.error),
                children: [
                  if (_running && lastNote != null)
                    TextSpan(
                      text:
                          _text(' 最近导入：$lastNote', ' Last imported: $lastNote'),
                    ),
                ],
              ),
        details: summary == null
            ? null
            : Padding(
                padding: EdgeInsets.only(top: succeeded ? 0 : 16),
                child: ImportResultMetrics(
                  metrics: [
                    (_text('已导入', 'Imported'), summary.imported),
                    (_text('跳过（重复）', 'Skipped (duplicate)'), summary.skipped),
                    (_text('失败', 'Failed'), summary.failed),
                    (_text('附件', 'Attached files'), 0),
                  ],
                ),
              ),
        primary: (
          label:
              succeeded ? _text('完成', 'Done') : _text('关闭窗口', 'Close window'),
          onPressed: () => Navigator.of(context).pop(),
        ),
        secondary: _running
            ? null
            : (
                label: succeeded
                    ? _text('导入更多', 'Import more')
                    : _text('选择其他文件夹', 'Choose another folder'),
                onPressed: () => setState(() {
                      _path = null;
                      _summary = null;
                      _error = null;
                      _progress = null;
                    }),
              ),
      ),
    );
  }
}

Future<ObsidianImportSummary> _importSelectedVault(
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
