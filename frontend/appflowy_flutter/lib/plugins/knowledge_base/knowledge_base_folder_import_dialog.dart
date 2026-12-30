import 'dart:async';
import 'dart:io';

import 'package:appflowy/startup/startup.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flowy_infra/file_picker/file_picker_service.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'knowledge_base_folder_archive.dart';
import 'knowledge_base_folder_task.dart';
import 'knowledge_base_service.dart';
import 'knowledge_base_style.dart';

class KnowledgeBaseFolderImportDialog extends StatefulWidget {
  const KnowledgeBaseFolderImportDialog({
    super.key,
    required this.base,
    required this.service,
    this.workspaceName,
    this.resume,
  });

  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final String? workspaceName;
  final KnowledgeBaseFolderTask? resume;

  @override
  State<KnowledgeBaseFolderImportDialog> createState() =>
      _KnowledgeBaseFolderImportDialogState();
}

class _KnowledgeBaseFolderImportDialogState
    extends State<KnowledgeBaseFolderImportDialog> {
  KnowledgeBaseFolderArchive? _archive;
  Map<String, Object>? _manifest;
  List<KnowledgeBaseFolderTag>? _tags;
  final _selectedTags = <String>{};
  bool _loadingTags = false;
  bool _preparing = false;
  bool _uploading = false;
  double _progress = 0;
  Object? _error;
  Object? _tagsError;

  String text(String zh, String en) => kbText(context, zh, en);

  @override
  void initState() {
    super.initState();
    _selectedTags.addAll(widget.resume?.tagIds ?? const []);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_loadTags());
      unawaited(_pick());
    });
  }

  @override
  void dispose() {
    // An in-flight upload owns the archive until the request finishes.
    if (!_uploading) unawaited(_archive?.dispose());
    super.dispose();
  }

  Future<void> _loadTags() async {
    setState(() {
      _loadingTags = true;
      _tagsError = null;
    });
    try {
      final tags = await widget.service.folderImportOptions(widget.base);
      if (mounted) setState(() => _tags = tags);
    } catch (error) {
      if (mounted) setState(() => _tagsError = error);
    } finally {
      if (mounted) setState(() => _loadingTags = false);
    }
  }

  Future<void> _pick() async {
    setState(() {
      _preparing = true;
      _error = null;
    });
    try {
      final source = await getIt<FilePickerService>().getDirectoryPath();
      if (source == null || !mounted) return;
      final archive = await KnowledgeBaseFolderArchive.prepare(source);
      if (!mounted) {
        await archive.dispose();
        return;
      }
      if (widget.resume != null && archive.name != widget.resume!.name) {
        await archive.dispose();
        throw ArgumentError(text('请选择原来的文件夹。', 'Choose the original folder.'));
      }
      final previous = _archive;
      setState(() {
        _archive = archive;
        _manifest = null;
      });
      await previous?.dispose();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _upload() async {
    final archive = _archive!;
    // After any submission attempt the payload is immutable: a response can be
    // lost after Cloud accepts it. Retry with the exact same archive and UUID.
    final manifest = _manifest ??= {
      'request_id': widget.resume?.requestId ?? const Uuid().v4(),
      'name': archive.name,
      'tag_ids': _selectedTags.toList()..sort(),
      'entries': [for (final entry in archive.entries) entry.toJson()],
    };
    setState(() {
      _uploading = true;
      _progress = 0;
      _error = null;
    });
    try {
      await widget.service.uploadFolder(
        widget.base,
        manifest: manifest,
        size: archive.size,
        contents: archive.openRead(),
        onProgress: (value) {
          if (!mounted || (value < 1 && value - _progress < .01)) return;
          setState(() => _progress = value);
        },
      );
      if (mounted) {
        _archive = null;
        Navigator.of(context).pop(true);
        await archive.dispose();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error;
          if (error is KnowledgeBaseException &&
              const {400, 409, 413, 415}.contains(error.status)) {
            // A definitive validation rejection can be corrected, unlike a
            // transport failure whose result may already exist on Cloud.
            _manifest = null;
          }
        });
      }
    } finally {
      _uploading = false;
      if (!mounted) {
        await _archive?.dispose();
      } else if (_archive != null) {
        setState(() {});
      }
    }
  }

  String _errorText(Object error) => switch (error) {
        KnowledgeBaseException(status: 409) => widget.resume == null
            ? text('知识库里已有同名文件夹，请在本机改名后重新选择。',
                'A folder with this name already exists. Rename the local folder and select it again.')
            : text('所选文件夹的内容与原任务不同，请选择原始文件夹。',
                'The selected folder no longer matches this task. Choose the original folder.'),
        FolderArchiveError.invalidPath => text(
            '文件夹或其中的路径不受支持。',
            'The folder or one of its paths is unsupported.',
          ),
        FolderArchiveError.tooManyEntries => text(
            '文件和子文件夹合计不能超过 1000 项。',
            'The folder exceeds 1,000 files and subfolders.',
          ),
        FolderArchiveError.fileTooLarge =>
          text('单个文件不能超过 50 MiB。', 'A file exceeds 50 MiB.'),
        FolderArchiveError.contentsTooLarge =>
          text('目录内容不能超过 200 MiB。', 'The folder contents exceed 200 MiB.'),
        FolderArchiveError.archiveTooLarge =>
          text('压缩包不能超过 200 MiB。', 'The ZIP archive exceeds 200 MiB.'),
        FolderArchiveError.contentsChanged => text('打包时文件已变化，请重新选择。',
            'The folder changed while preparing it. Choose it again.'),
        FileSystemException _ =>
          text('无法读取所选文件夹。', 'Unable to read the selected folder.'),
        _ => kbError(context, error),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = AppFlowyTheme.maybeOf(context) == null
        ? null
        : KnowledgeBaseStyle.of(context);
    final base = widget.base;
    final workspace = widget.workspaceName ?? base.workspaceId;
    final archive = _archive;
    final busy = _preparing || _uploading;
    final errorStyle = TextStyle(color: theme.colorScheme.error);
    final selectedCount = archive?.entries.length ?? 0;
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(9),
    );
    final secondaryButtonStyle = OutlinedButton.styleFrom(
      foregroundColor: style?.primary,
      side: style == null
          ? null
          : BorderSide(color: Color.lerp(style.border, style.muted, 0.2)!),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      minimumSize: const Size(84, 36),
      shape: buttonShape,
    );
    return PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: style?.surface,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        constraints: const BoxConstraints.tightFor(width: 568),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        scrollable: true,
        titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
        titleTextStyle: style == null
            ? null
            : theme.textTheme.titleMedium?.merge(
                style.body.copyWith(fontWeight: FontWeight.w600),
              ),
        title: Text(text('上传文件夹', 'Upload folder')),
        contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        contentTextStyle: style == null
            ? null
            : theme.textTheme.bodyMedium?.merge(
                style.label.copyWith(color: style.primary),
              ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Text(
              text(
                '目标知识库：${base.name}',
                'Target knowledge base: ${base.name}',
              ),
            ),
            Text(text('目标工作区：$workspace', 'Target workspace: $workspace')),
            OutlinedButton(
              style: secondaryButtonStyle,
              onPressed: busy || _manifest != null ? null : _pick,
              child: Text(text('选择文件夹', 'Choose folder')),
            ),
            Text(
              text(
                '压缩前后各最多 200 MiB，单文件最多 50 MiB，合计最多 1000 项。',
                'Up to 200 MiB each before and after compression, 50 MiB per file, and 1,000 entries.',
              ),
              style: style?.caption.copyWith(color: style.secondary),
            ),
            if (_preparing) Text(text('正在准备压缩包…', 'Preparing archive…')),
            if (archive != null)
              Text(
                text(
                  '${archive.name} · $selectedCount 项',
                  '${archive.name} · $selectedCount entries',
                ),
              ),
            if (_loadingTags)
              Text(text('正在加载标签…', 'Loading tags…'))
            else if (_tagsError case final error?) ...[
              Text(kbError(context, error), style: errorStyle),
              OutlinedButton(
                style: secondaryButtonStyle,
                onPressed: busy ? null : _loadTags,
                child: Text(text('重新加载标签', 'Reload tags')),
              ),
            ] else if (_tags case final tags? when tags.isNotEmpty) ...[
              Text(text('标签（可选）', 'Tags (optional)')),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final tag in tags)
                    FilterChip(
                      label: Text(tag.name),
                      selected: _selectedTags.contains(tag.id),
                      onSelected: busy ||
                              widget.resume != null ||
                              _manifest != null ||
                              (_selectedTags.length >= 100 &&
                                  !_selectedTags.contains(tag.id))
                          ? null
                          : (selected) => setState(() {
                                if (selected) {
                                  _selectedTags.add(tag.id);
                                } else {
                                  _selectedTags.remove(tag.id);
                                }
                              }),
                    ),
                ],
              ),
            ],
            if (_error case final error?)
              Text(_errorText(error), style: errorStyle),
            if (_preparing) LinearProgressIndicator(color: style?.accent),
            if (_uploading) ...[
              LinearProgressIndicator(color: style?.accent, value: _progress),
              Text(
                _progress == 1
                    ? text('正在等待服务器确认…', 'Waiting for server confirmation…')
                    : text(
                        '上传中 ${(100 * _progress).floor()}%',
                        'Uploading ${(100 * _progress).floor()}%',
                      ),
              ),
            ],
          ],
        ),
        actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        buttonPadding: const EdgeInsets.symmetric(horizontal: 12),
        actionsOverflowButtonSpacing: 8,
        actions: [
          OutlinedButton(
            style: secondaryButtonStyle,
            onPressed: _uploading
                ? null
                : () => Navigator.of(context).pop(_manifest != null),
            child: Text(text('关闭', 'Close')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: KnowledgeBaseStyle.orange,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              minimumSize: const Size(84, 36),
              shape: buttonShape,
            ),
            onPressed:
                busy || archive == null || _tags == null ? null : _upload,
            child: Text(
              _manifest != null && !_uploading
                  ? text('重试上传', 'Retry upload')
                  : text('上传目录', 'Upload folder archive'),
            ),
          ),
        ],
      ),
    );
  }
}
