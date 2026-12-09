import 'dart:io';

import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:flowy_infra/file_picker/file_picker_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;

enum KnowledgeBaseAddition { notes, files, folder, editor }

String knowledgeBaseImportWorkspaceError(BuildContext context) => kbText(
      context,
      '只能向当前工作区的知识库导入笔记。请在当前工作区重新打开导入。',
      'Notes can only be imported into a knowledge base in the current workspace. Reopen the import there.',
    );

class KnowledgeBaseImportDialog extends StatefulWidget {
  const KnowledgeBaseImportDialog({
    super.key,
    required this.base,
    required this.service,
    required this.addition,
    this.workspaceBloc,
  });

  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final KnowledgeBaseAddition addition;
  final UserWorkspaceBloc? workspaceBloc;

  @override
  State<KnowledgeBaseImportDialog> createState() =>
      _KnowledgeBaseImportDialogState();
}

class _KnowledgeBaseImportDialogState extends State<KnowledgeBaseImportDialog> {
  final _items = <_ImportItem>[];
  final _selected = <_ImportItem>{};
  final _finished = <_ImportItem, String>{};
  final _errors = <_ImportItem, String>{};
  bool _busy = false;
  bool _changed = false;
  String _query = '';
  String? _error;

  bool get _notes => widget.addition == KnowledgeBaseAddition.notes;
  bool _workspaceChanged = false;
  bool get _canImportNotes =>
      !_workspaceChanged &&
      widget.workspaceBloc?.state.currentWorkspace?.workspaceId ==
          widget.base.workspaceId;
  Map<String, String> get _noteTarget => {
        ...widget.base.target,
        'source_workspace_id': widget.base.workspaceId,
      };
  bool get _folder => widget.addition == KnowledgeBaseAddition.folder;
  String text(String zh, String en) => kbText(context, zh, en);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pick();
    });
  }

  Future<void> _pick() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final List<_ImportItem> items;
      if (_notes) {
        if (!_canImportNotes) return;
        final result =
            await widget.service.post('note_import_options', _noteTarget);
        if (!mounted || !_canImportNotes) return;
        items = [
          for (final note in (result['notes'] as List).cast<Map>())
            _ImportItem(
              note['title'] as String,
              path: note['path'] as String,
              noteId: note['id'] as String,
            ),
        ];
      } else {
        final picker = getIt<FilePickerService>();
        items = _folder
            ? await _readFolder(picker)
            : [
                for (final file in (await picker.pickFiles(
                      allowMultiple: true,
                      allowCompression: false,
                      withData: kIsWeb,
                    ))
                        ?.files ??
                    const <PlatformFile>[])
                  _ImportItem(file.name, file: file),
              ];
      }
      if (!mounted) return;
      final existing =
          kIsWeb ? <String?>{} : _items.map((item) => item.file?.path).toSet();
      setState(() {
        for (final item in items) {
          final path = kIsWeb ? null : item.file?.path;
          if (!_notes && path != null && !existing.add(path)) continue;
          _items.add(item);
          if (!_notes) _selected.add(item);
        }
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = _notes
              ? kbError(context, error)
              : text('无法读取所选文件。', 'Unable to read the selected files.'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<List<_ImportItem>> _readFolder(FilePickerService picker) async {
    final folder = await picker.getDirectoryPath();
    if (folder == null) return [];
    final items = <_ImportItem>[];
    await for (final entry in Directory(folder).list(
      recursive: true,
      followLinks: false,
    )) {
      if (entry is! File) continue;
      final segments = p.split(p.relative(entry.path, from: folder));
      if (segments.any((part) => part.startsWith('.'))) continue;
      final name = segments.last;
      final parents = [
        p.basename(p.normalize(folder)),
        ...segments.take(segments.length - 1),
      ].where((part) => part.isNotEmpty).join('/');
      items.add(
        _ImportItem(
          name,
          path: parents.isEmpty ? null : parents,
          file: PlatformFile(
            name: name,
            path: entry.path,
            size: await entry.length(),
          ),
        ),
      );
    }
    return items..sort((a, b) => a.label.compareTo(b.label));
  }

  Future<void> _submit() async {
    if (_notes && !_canImportNotes) return;
    final batch = _selected.toList();
    setState(() {
      _busy = true;
      _error = null;
      for (final item in batch) {
        _errors.remove(item);
      }
    });
    try {
      if (_notes) {
        final result = await widget.service.post('import_notes', {
          ..._noteTarget,
          'note_ids': [for (final item in batch) item.noteId],
        });
        if (!mounted) return;
        final outcomes = {
          for (final row in (result['results'] as List).cast<Map>())
            row['id']: row,
        };
        setState(() {
          for (final item in batch) {
            final row = outcomes[item.noteId];
            switch (row?['outcome']) {
              case 'created' || 'updated':
                _finish(item, text('已提交解析', 'Submitted for indexing'));
              case 'unchanged':
                _finish(
                  item,
                  text('内容未变更', 'Already up to date'),
                  changed: false,
                );
              default:
                _errors[item] = kbError(
                  context,
                  KnowledgeBaseException(
                    row?['error'] as int? ?? 503,
                    action: 'import_notes',
                  ),
                );
            }
          }
        });
      } else {
        for (final item in batch) {
          if (!mounted) return;
          await _upload(item);
        }
      }
    } catch (error) {
      if (mounted) setState(() => _error = kbError(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _upload(_ImportItem item) async {
    try {
      final file = item.file!;
      final path = kIsWeb ? null : file.path;
      final bytes = file.bytes;
      await widget.service.uploadFile(
        widget.base,
        name: file.name,
        size: path == null ? bytes!.length : await File(path).length(),
        contents: path == null ? Stream.value(bytes!) : File(path).openRead(),
        folder: _folder ? item.path : null,
      );
      if (mounted) {
        setState(() => _finish(item, text('已提交解析', 'Submitted for indexing')));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (error is KnowledgeBaseException && error.status == 409) {
          _finish(item, kbError(context, error), changed: false);
        } else {
          _errors[item] = error is FileSystemException
              ? text('无法读取此文件。', 'Unable to read this file.')
              : kbError(context, error);
        }
      });
    }
  }

  void _finish(_ImportItem item, String message, {bool changed = true}) {
    _finished[item] = message;
    _selected.remove(item);
    _changed |= changed;
  }

  @override
  Widget build(BuildContext context) {
    final workspaceBloc = widget.workspaceBloc;
    if (_notes && workspaceBloc != null) {
      return BlocListener<UserWorkspaceBloc, UserWorkspaceState>(
        bloc: workspaceBloc,
        listenWhen: (previous, current) =>
            previous.currentWorkspace?.workspaceId !=
            current.currentWorkspace?.workspaceId,
        listener: (_, state) {
          if (state.currentWorkspace?.workspaceId == widget.base.workspaceId) {
            return;
          }
          setState(() {
            _workspaceChanged = true;
            _items.clear();
            _selected.clear();
          });
        },
        child: _buildDialog(context),
      );
    }
    return _buildDialog(context);
  }

  Widget _buildDialog(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    final unavailable = _notes && !_canImportNotes;
    final visible = unavailable
        ? <_ImportItem>[]
        : _items.where((item) => item.matches(_query)).toList();
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(
          switch (widget.addition) {
            KnowledgeBaseAddition.notes => text('选择笔记', 'Select notes'),
            KnowledgeBaseAddition.folder => text('上传文件夹', 'Upload folder'),
            _ => text('上传文件', 'Upload files'),
          },
        ),
        content: SizedBox(
          width: 540,
          height: 340,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_notes) ...[
                Text(
                  widget.base.visibility == 'shared'
                      ? text(
                          '可导入当前工作区的非私有文档，每次最多 20 篇。',
                          'Import up to 20 non-private documents from this workspace.',
                        )
                      : text(
                          '可导入当前工作区的文档，每次最多 20 篇。',
                          'Import up to 20 documents from this workspace.',
                        ),
                ),
                const SizedBox(height: 8),
                TextField(
                  enabled: !_busy && !unavailable,
                  onChanged: (value) =>
                      setState(() => _query = value.trim().toLowerCase()),
                  decoration:
                      InputDecoration(hintText: text('搜索笔记', 'Search notes')),
                ),
              ] else
                Row(
                  children: [
                    OutlinedButton(
                      onPressed: _busy ? null : _pick,
                      child: Text(
                        _folder
                            ? text('选择文件夹', 'Choose folder')
                            : text('选择文件', 'Choose files'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(text('单个文件最多 50 MB', 'Up to 50 MB per file')),
                    ),
                  ],
                ),
              if (_busy) const LinearProgressIndicator(),
              if (unavailable || _error != null)
                Text(
                  unavailable
                      ? knowledgeBaseImportWorkspaceError(context)
                      : _error!,
                  style: TextStyle(color: errorColor),
                ),
              if (!unavailable &&
                  !_busy &&
                  _error != null &&
                  _notes &&
                  _items.isEmpty)
                TextButton(onPressed: _pick, child: Text(text('重试', 'Retry'))),
              if (!unavailable && visible.isEmpty && !_busy && _error == null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _notes
                        ? text('没有符合条件的笔记', 'No matching notes')
                        : text('未选中文件', 'No files selected'),
                  ),
                ),
              Expanded(
                child: ListView.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final item = visible[index];
                    final done = _finished[item];
                    final error = _errors[item];
                    return CheckboxListTile(
                      value: done != null || _selected.contains(item),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(item.label),
                      subtitle: done != null || error != null
                          ? Text(
                              done ?? error!,
                              style: TextStyle(
                                color: error == null ? null : errorColor,
                              ),
                            )
                          : null,
                      onChanged: _busy ||
                              done != null ||
                              (_notes &&
                                  _selected.length >= 20 &&
                                  !_selected.contains(item))
                          ? null
                          : (checked) => setState(() {
                                if (checked == true) {
                                  _selected.add(item);
                                } else {
                                  _selected.remove(item);
                                }
                              }),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(_changed),
            child: Text(
              _finished.isEmpty ? text('取消', 'Cancel') : text('关闭', 'Close'),
            ),
          ),
          FilledButton(
            onPressed:
                _busy || unavailable || _selected.isEmpty ? null : _submit,
            child: Text(
              _notes
                  ? text(
                      '导入 (${_selected.length})',
                      'Import (${_selected.length})',
                    )
                  : text(
                      '上传 (${_selected.length})',
                      'Upload (${_selected.length})',
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ImportItem {
  const _ImportItem(this.name, {this.path, this.noteId, this.file});

  final String name;
  final String? path;
  final String? noteId;
  final PlatformFile? file;

  bool matches(String query) =>
      name.toLowerCase().contains(query) ||
      (path?.toLowerCase().contains(query) ?? false);

  String get label {
    if (noteId != null) return path ?? name;
    return path == null ? name : '$path/$name';
  }
}
