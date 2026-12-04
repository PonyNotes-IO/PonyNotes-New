import 'dart:async';

import 'package:appflowy/plugins/import_page/import_progress_dialog.dart';
import 'package:appflowy/workspace/application/settings/share/import_service.dart';
import 'package:appflowy_backend/protobuf/flowy-error/code.pbenum.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/import.pb.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

class NotionImporter extends StatefulWidget {
  const NotionImporter({
    required this.filePath,
    this.runImport = ImportBackendService.importNotionArchive,
    super.key,
  });

  final String filePath;
  final Future<FlowyResult<ImportSummaryPB, FlowyError>> Function(
    String path,
    ValueChanged<NotionImportProgressPB> onProgress,
  ) runImport;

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
  ImportSummaryPB? _summary;
  NotionImportProgressPB? _progress;
  FlowyError? _failure;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final result = await widget.runImport(widget.filePath, (progress) {
        if (mounted) setState(() => _progress = progress);
      });
      if (!mounted) return;
      setState(() {
        result.fold(
          (summary) => _summary = summary,
          (error) => _failure = error,
        );
      });
    } catch (_) {
      if (mounted) setState(() => _failure = FlowyError());
    }
  }

  @override
  Widget build(BuildContext context) {
    final language = Localizations.localeOf(context).languageCode;
    String text(String zh, String en) => language == 'zh' ? zh : en;
    final summary = _summary;
    final failure = _failure;
    final running = summary == null && failure == null;
    final allSkipped = summary != null &&
        summary.imported == 0 &&
        summary.failed == 0 &&
        summary.skipped > 0;
    final allFailed =
        summary != null && summary.imported == 0 && summary.failed > 0;
    final progress = _progress;
    final total = progress?.total ?? 0;
    final processed = (progress?.prepared ?? 0).clamp(0, total);
    final page = progress?.currentPage ?? '';
    final percent = total == 0 ? null : (processed * 100 ~/ total).clamp(0, 99);
    final status = switch (progress) {
      _ when failure != null => failure.msg.isNotEmpty
          ? notionImportErrorMessage(failure, languageCode: language)
          : text(
              '请确认文件是 Notion 的「Markdown 与 CSV」导出，然后重试。',
              'Check that this is a Notion Markdown & CSV export, then try again.',
            ),
      NotionImportProgressPB(saving: true) => text(
          '已处理 $processed/$total 篇，正在保存页面和附件…',
          'Processed $processed/$total · Saving pages and attachments…',
        ),
      _ when page.isNotEmpty => text(
          '已处理 $processed/$total 篇，当前：$page',
          'Processed $processed/$total · $page',
        ),
      _ when total > 0 => text(
          '已处理 $processed/$total 篇',
          'Processed $processed/$total pages',
        ),
      _ => text('正在本机读取压缩包…', 'Reading the ZIP on this device…'),
    };

    return ImportProgressDialog(
      title: running
          ? text('从 Notion 导入', 'Import from Notion')
          : allSkipped
              ? text('没有新增页面', 'No new pages')
              : failure != null || allFailed
                  ? text('导入未完成', 'Import unsuccessful')
                  : text('导入完成', 'Import complete'),
      processing: running,
      progressLabel: text('Notion 导入进度', 'Notion import progress'),
      percent: percent,
      subtitle: Text(
        running
            ? text(
                '保留页面层级、数据库和附件。关闭窗口后导入会继续。',
                'Keeps page hierarchy, databases and attachments. Import continues if you close the window.',
              )
            : allSkipped
                ? text(
                    '这些页面已在当前工作区，没有重复创建。',
                    'These pages already exist in this workspace.',
                  )
                : summary != null && summary.imported > 0
                    ? summary.attachments > 0
                        ? text(
                            '页面已存入「私有」，附件会在后台继续同步。',
                            'Pages are under Private. Attachments sync in the background.',
                          )
                        : text(
                            '可在当前工作区的「私有」查看导入内容。',
                            'Find your imported content under Private in this workspace.',
                          )
                    : p.basename(widget.filePath),
        maxLines: failure == null ? null : 1,
        overflow: failure == null ? null : TextOverflow.ellipsis,
      ),
      status: summary != null ? null : TextSpan(text: status),
      details: summary == null
          ? null
          : ImportResultMetrics(
              metrics: [
                (text('已导入', 'Imported'), summary.imported),
                (text('跳过（重复）', 'Skipped (duplicate)'), summary.skipped),
                (text('失败', 'Failed'), summary.failed),
                (text('附件', 'Attachments'), summary.attachments),
              ],
            ),
      primary: (
        label:
            summary != null ? text('完成', 'Done') : text('关闭窗口', 'Close window'),
        onPressed: () => Navigator.of(context).pop(),
      ),
      secondary: running
          ? null
          : (
              label: summary == null || allFailed
                  ? text('重新选择文件', 'Choose another file')
                  : text('导入更多', 'Import more'),
              onPressed: () => Navigator.of(context).pop(true),
            ),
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
