import 'dart:async';

import 'package:appflowy/plugins/import_page/import_progress_dialog.dart';
import 'package:appflowy/workspace/application/settings/share/import_service.dart';
import 'package:appflowy_backend/protobuf/flowy-error/code.pbenum.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/import.pb.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:flowy_infra/theme_extension.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

class NotionImporter extends StatefulWidget {
  const NotionImporter({
    required this.filePath,
    this.upload = ImportBackendService.startZipImport,
    this.readStatus = ImportBackendService.getZipImportStatus,
    super.key,
  });

  final String filePath;
  final Future<FlowyResult<ImportZipTaskPB, FlowyError>> Function(String)
      upload;
  final Future<FlowyResult<ImportZipStatusPB, FlowyError>> Function(
    ImportZipTaskPB,
  ) readStatus;

  static Future<bool?> show(BuildContext context, String filePath) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.60),
      builder: (_) => NotionImporter(filePath: filePath),
    );
  }

  @override
  State<NotionImporter> createState() => _NotionImporterState();
}

class _NotionImporterState extends State<NotionImporter> {
  ImportZipTaskPB? _task;
  ImportZipStatusPB? _result;
  NotionImportProgressPB? _progress;
  FlowyError? _uploadError;
  var _uploading = true;
  var _statusFailures = 0;
  Timer? _nextPoll;

  bool get _processing =>
      _task != null && _result == null && _statusFailures < 3;

  @override
  void initState() {
    super.initState();
    unawaited(_upload());
  }

  Future<void> _upload() async {
    try {
      final result = await widget.upload(widget.filePath);
      if (!mounted) return;
      result.fold((task) => _task = task, (error) => _uploadError = error);
    } catch (_) {
      // SDK exceptions may contain file paths or request details.
    }
    if (!mounted) return;
    setState(() => _uploading = false);
    if (_task != null) unawaited(_poll());
  }

  Future<void> _poll() async {
    ImportZipStatusPB? result;
    try {
      result =
          (await widget.readStatus(_task!)).fold((value) => value, (_) => null);
    } catch (_) {
      // A status lookup failure does not mean that the import failed.
    }
    if (!mounted) return;
    final status = result?.status;
    if (status == null || status == ImportZipStatePB.ZipImportUnknown) {
      if (++_statusFailures >= 3) {
        setState(() {});
        return;
      }
    } else if (status == ImportZipStatePB.ZipImportProcessing) {
      setState(() {
        _statusFailures = 0;
        if (result!.hasProgress()) _progress = result.progress;
      });
    } else {
      setState(() => _result = result);
      return;
    }
    _nextPoll = Timer(const Duration(seconds: 1), _poll);
  }

  void _retryStatus() {
    setState(() => _statusFailures = 0);
    unawaited(_poll());
  }

  @override
  void dispose() {
    _nextPoll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final border = colors.onSurface.withValues(alpha: isDark ? 0.15 : 0.05);
    final secondaryText = theme.textTheme.bodyMedium?.copyWith(
      color: theme.extension<AFThemeExtension>()?.secondaryTextColor ??
          colors.onSurfaceVariant,
    );
    final language = Localizations.localeOf(context).languageCode;
    String text(String zh, String en) => language == 'zh' ? zh : en;
    final sourceTitle = text('从 Notion 导入', 'Import from Notion');
    final sourceDescription = text(
      '将保留页面层级和附件',
      'Keeps your page hierarchy and attachments',
    );
    final running = _uploading || _processing;
    final fileName = p.basename(widget.filePath);
    final result = _result;
    final status = result?.status;
    final completed = status == ImportZipStatePB.ZipImportCompleted;
    final summary =
        result != null && result.hasSummary() ? result.summary : null;
    final statusUnavailable = _task != null && status == null && !_processing;
    final progress = _processing ? _progress : null;
    final total = progress?.total ?? 0;
    final prepared = (progress?.prepared ?? 0).clamp(0, total);
    final currentPage = progress?.currentPage ?? '';
    final lastPage = progress?.lastPage ?? '';
    final title =
        switch ((_uploading, _processing, statusUnavailable, status)) {
      (true, _, _, _) || (_, true, _, _) => sourceTitle,
      (_, _, true, _) => text('暂时无法查询导入状态', 'Import status unavailable'),
      (_, _, _, ImportZipStatePB.ZipImportCompleted) =>
        text('导入完成', 'Import complete'),
      (_, _, _, ImportZipStatePB.ZipImportCancelled) =>
        text('导入已取消', 'Import cancelled'),
      (_, _, _, ImportZipStatePB.ZipImportExpired) =>
        text('导入任务已过期', 'Import expired'),
      (_, _, _, ImportZipStatePB.ZipImportFailed) =>
        text('导入失败', 'Import failed'),
      _ => text('无法提交 Notion 导入', 'Could not submit Notion import'),
    };
    final uploadError = _uploadError;
    final description =
        switch ((_uploading, _processing, statusUnavailable, completed)) {
      (true, _, _, _) => text(
          '正在上传 $fileName，请保持窗口开启。',
          'Uploading $fileName. Keep this window open until the upload completes.',
        ),
      (_, true, _, _) when progress?.saving == true && total > 0 => text(
          '已导入$prepared/$total篇，正在保存页面和附件…',
          'Imported $prepared/$total · Saving pages and attachments…',
        ),
      (_, true, _, _) when progress?.saving == true => text(
          '正在保存导入内容…',
          'Saving imported content…',
        ),
      (_, true, _, _) when currentPage.isNotEmpty => text(
          '已导入$prepared/$total篇，当前：$currentPage',
          'Imported $prepared/$total · $currentPage',
        ),
      (_, true, _, _) when lastPage.isNotEmpty => text(
          '已导入$prepared/$total篇，最近导入：$lastPage',
          'Imported $prepared/$total · Last imported: $lastPage',
        ),
      (_, true, _, _) when total > 0 => text(
          '正在导入页面（$prepared/$total）…',
          'Importing pages ($prepared/$total)…',
        ),
      (_, true, _, _) => text(
          '压缩包已上传，正在准备导入…',
          'ZIP uploaded. Preparing the import…',
        ),
      (_, _, true, _) => text(
          '压缩包已上传，请重新查询，不需要重复导入。',
          'Your ZIP was uploaded. Check the status again without re-uploading.',
        ),
      (_, _, _, true) => text(
          '服务器未返回本次导入的数量。无需重新导入。',
          'The server did not return counts for this import. No need to upload the ZIP again.',
        ),
      _ => uploadError != null && uploadError.msg.isNotEmpty
          ? notionImportErrorMessage(uploadError, languageCode: language)
          : status == ImportZipStatePB.ZipImportFailed
              ? text(
                  '请确认压缩包是 Notion 的「Markdown 与 CSV」导出，然后重试。',
                  'Check that the ZIP is a Notion Markdown & CSV export, then try again.',
                )
              : text('请重新选择压缩包后再试。', 'Choose the ZIP file again to retry.'),
    };
    return PopScope(
      canPop: !_uploading,
      child: ImportProgressDialog(
        title: title,
        processing: running,
        progressLabel: running
            ? text('Notion 导入预计进度', 'Estimated Notion import progress')
            : text('Notion 导入进度', 'Notion import progress'),
        percent: completed ? 100 : null,
        subtitle: completed
            ? Text(
                text(
                  '可在当前工作区的「私有」查看导入内容。',
                  'Find your imported content under Private in this workspace.',
                ),
              )
            : running
                ? Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: [
                      Text(
                        sourceDescription,
                        style: TextStyle(color: colors.onSurface),
                      ),
                      if (_processing)
                        Text(
                          text(
                            '关闭窗口后导入会继续',
                            'Import continues if you close this window',
                          ),
                          style: TextStyle(
                            color: colors.onSurface.withValues(alpha: 0.62),
                          ),
                        ),
                    ],
                  )
                : Tooltip(
                    message: fileName,
                    excludeFromSemantics: true,
                    child: Text(
                      fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
        status:
            completed && summary != null ? null : TextSpan(text: description),
        details: completed && summary != null
            ? Semantics(
                liveRegion: true,
                label: text('导入结果', 'Import results'),
                child: _NotionImportDetails(
                  summary: summary,
                  chinese: language == 'zh',
                  borderColor: border,
                  labelStyle: secondaryText,
                ),
              )
            : null,
        primary: (
          label: completed ? text('完成', 'Done') : text('关闭窗口', 'Close window'),
          onPressed: _uploading ? null : () => Navigator.of(context).pop(),
        ),
        secondary: _uploading || _processing
            ? null
            : (
                label: statusUnavailable
                    ? text('重新查询', 'Check again')
                    : completed
                        ? text('导入更多', 'Import more')
                        : text('重新选择文件', 'Choose another file'),
                onPressed: statusUnavailable
                    ? _retryStatus
                    : () => Navigator.of(context).pop(true),
              ),
      ),
    );
  }
}

class _NotionImportDetails extends StatelessWidget {
  const _NotionImportDetails({
    required this.summary,
    required this.chinese,
    required this.borderColor,
    required this.labelStyle,
  });

  final ImportSummaryPB summary;
  final bool chinese;
  final Color borderColor;
  final TextStyle? labelStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String text(String zh, String en) => chinese ? zh : en;
    final metrics = [
      (text('已导入', 'Imported'), summary.imported),
      (text('跳过（重复）', 'Skipped (duplicate)'), summary.skipped),
      (text('失败', 'Failed'), summary.failed),
      (text('附件', 'Attachments'), summary.attachments),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 14.0;
        final width = constraints.maxWidth;
        final scaledWidth =
            width / (MediaQuery.textScalerOf(context).scale(14) / 14);
        final columns = scaledWidth >= 520
            ? 4
            : scaledWidth >= 390
                ? 3
                : scaledWidth >= 170
                    ? 2
                    : 1;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (label, value) in metrics)
              SizedBox(
                width: (width - gap * (columns - 1)) / columns,
                child: Semantics(
                  container: true,
                  label: '$label: $value',
                  excludeSemantics: true,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 118),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      border: Border.all(color: borderColor),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          value.toString(),
                          style: theme.textTheme.headlineSmall?.copyWith(
                            color: theme.colorScheme.onSurface,
                            fontSize: 24,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          label,
                          style: labelStyle?.copyWith(fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

@visibleForTesting
String notionImportErrorMessage(
  FlowyError error, {
  required String languageCode,
}) {
  // Older servers can return the workspace quota as a generic error.
  if (error.code == ErrorCode.WorkspaceLimitExceeded ||
      error.msg.startsWith('Workspace limit reached (Limit:')) {
    return languageCode == 'zh'
        ? '导入触发了新建工作区的数量限制。请确认客户端和服务端均支持导入到当前工作区的私有空间。'
        : 'The import hit the workspace limit. Check that both the app '
            'and the server support importing into a private space in the '
            'current workspace.';
  }
  return error.msg;
}
