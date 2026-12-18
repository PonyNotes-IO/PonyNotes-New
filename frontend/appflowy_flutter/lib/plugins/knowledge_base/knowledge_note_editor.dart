import 'dart:async';

import 'package:appflowy/features/page_access_level/logic/page_access_level_bloc.dart';
import 'package:appflowy/plugins/document/application/document_bloc.dart';
import 'package:appflowy/plugins/document/application/document_data_pb_extension.dart';
import 'package:appflowy/plugins/document/application/document_service.dart';
import 'package:appflowy/plugins/document/document_page.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/shared/icon_emoji_picker/tab.dart';
import 'package:appflowy/workspace/application/view_info/view_info_bloc.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class KnowledgeNoteEditor extends StatefulWidget {
  const KnowledgeNoteEditor({
    super.key,
    required this.viewId,
    required this.base,
    required this.service,
    required this.onFinished,
  });

  final String viewId;
  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final ValueChanged<bool> onFinished;

  @override
  State<KnowledgeNoteEditor> createState() => _KnowledgeNoteEditorState();
}

class _KnowledgeNoteEditorState extends State<KnowledgeNoteEditor> {
  late Future<ViewPB?> _note = widget.service.loadSourceNote(widget.viewId);
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ViewPB?>(
      future: _note,
      builder: (context, snapshot) {
        final view = snapshot.data;
        final loading = snapshot.connectionState != ConnectionState.done;
        final valid = !loading &&
            view != null &&
            view.id == widget.viewId &&
            view.layout == ViewLayoutPB.Document &&
            (view.workspaceId.isEmpty ||
                view.workspaceId == widget.base.workspaceId);
        return Column(
          children: [
            if (loading)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (!valid)
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        kbText(
                          context,
                          '无法打开原笔记，请检查笔记是否存在及访问权限。',
                          'Unable to open the original note. Check that it exists and you have access.',
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          _note = widget.service.loadSourceNote(widget.viewId);
                        }),
                        child: Text(kbText(context, '重试', 'Retry')),
                      ),
                    ],
                  ),
                ),
              )
            else
              Expanded(
                child: AbsorbPointer(
                  absorbing: _busy,
                  child: MultiBlocProvider(
                    providers: [
                      BlocProvider(
                        create: (_) => PageAccessLevelBloc(view: view)
                          ..add(const PageAccessLevelEvent.initial()),
                      ),
                      BlocProvider(
                        create: (_) => ViewInfoBloc(view: view)
                          ..add(const ViewInfoEvent.started()),
                      ),
                    ],
                    child: Builder(
                      builder: (context) => DocumentPage(
                        key: ValueKey(view.id),
                        view: view,
                        viewInfoBloc: context.read<ViewInfoBloc>(),
                        onDeleted: () => widget.onFinished(false),
                        tabs: const [
                          PickerTabType.emoji,
                          PickerTabType.icon,
                          PickerTabType.custom,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (valid)
              KnowledgeNoteSyncBar(
                base: widget.base,
                viewId: widget.viewId,
                service: widget.service,
                waitForCloud: () => waitForKnowledgeNote(
                  base: widget.base,
                  viewId: widget.viewId,
                ),
                onBusy: (busy) => setState(() => _busy = busy),
                onFinished: widget.onFinished,
              )
            else
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                  child: OutlinedButton(
                    onPressed: () => widget.onFinished(false),
                    child: Text(kbText(context, '返回', 'Back')),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

// import_notes reads the cloud copy. A local save alone does not mean the
// collaboration server has received the final keystrokes.
Future<void> waitForKnowledgeNote({
  required KnowledgeBase base,
  required String viewId,
}) async {
  final service = DocumentService();
  await DocumentBloc.flushDocumentChanges(viewId);
  final local = (await service.getDocument(documentId: viewId))
      .fold((data) => data.toDocument()?.toJson(), (error) => throw error);
  if (local == null) throw const KnowledgeBaseException(503);
  await waitForNoteSnapshot(local, () async {
    final remote = await service.getCloudDocument(
      documentId: viewId,
      workspaceId: base.workspaceId,
    );
    return remote.fold(
        (data) => data.toDocument()?.toJson(), (error) => throw error);
  });
}

Future<void> waitForNoteSnapshot(
  Object local,
  Future<Object?> Function() readCloud,
) async {
  for (var attempt = 0; attempt < 8; attempt++) {
    if (attempt > 0) {
      await Future<void>.delayed(Duration(milliseconds: 250 * attempt));
    }
    if (const DeepCollectionEquality().equals(local, await readCloud())) return;
  }
  throw TimeoutException('Note still syncing');
}

class KnowledgeNoteSyncBar extends StatefulWidget {
  const KnowledgeNoteSyncBar({
    super.key,
    required this.base,
    required this.viewId,
    required this.service,
    required this.waitForCloud,
    required this.onBusy,
    required this.onFinished,
  });

  final KnowledgeBase base;
  final String viewId;
  final KnowledgeBaseService service;
  final Future<void> Function() waitForCloud;
  final ValueChanged<bool> onBusy;
  final ValueChanged<bool> onFinished;

  @override
  State<KnowledgeNoteSyncBar> createState() => _KnowledgeNoteSyncBarState();
}

class _KnowledgeNoteSyncBarState extends State<KnowledgeNoteSyncBar> {
  bool _busy = false;
  String? _error;

  Future<void> _finish() async {
    if (_busy || !widget.base.canWrite) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    widget.onBusy(true);
    var importing = false;
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      await widget.waitForCloud().timeout(const Duration(seconds: 20));
      if (!mounted || !widget.base.canWrite) return;
      importing = true;
      final result = await widget.service.post('import_notes', {
        ...widget.base.target,
        'source_workspace_id': widget.base.workspaceId,
        'note_ids': [widget.viewId],
      });
      if (!mounted) return;
      final rows = result['results'];
      final row = rows is List && rows.length == 1 && rows.first is Map
          ? rows.first as Map
          : null;
      if (row == null ||
          row['id'] != widget.viewId ||
          row['error'] != null ||
          !const {'updated', 'unchanged', 'created'}.contains(row['outcome'])) {
        throw KnowledgeBaseException(
          row?['error'] is int ? row!['error'] as int : 503,
          action: 'import_notes',
        );
      }
      widget.onFinished(true);
    } catch (error) {
      if (!mounted) return;
      _error = importing
          ? kbError(context, error)
          : kbText(context, '尚未确认原笔记已同步到云端，请重试。',
              'Could not confirm the note has synced to the cloud. Please retry.');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        widget.onBusy(false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final busyLabel =
        kbText(context, '正在同步到知识库…', 'Syncing to the knowledge base…');
    final back = OutlinedButton(
      onPressed: _busy ? null : () => widget.onFinished(false),
      style: OutlinedButton.styleFrom(
        foregroundColor: style.primary,
        minimumSize: const Size(84, 36),
        side: BorderSide(color: style.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Text(kbText(context, '返回', 'Back')),
    );
    final save = FilledButton(
      onPressed: _busy || !widget.base.canWrite ? null : _finish,
      style: FilledButton.styleFrom(
        backgroundColor: KnowledgeBaseStyle.orange,
        foregroundColor: Colors.white,
        minimumSize: const Size(132, 36),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Text(
        _busy
            ? kbText(context, '更新中…', 'Updating…')
            : kbText(context, '保存并更新', 'Save and update'),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style.surface,
        border: Border(top: BorderSide(color: style.border)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final actions = Wrap(
              alignment: WrapAlignment.end,
              spacing: 16,
              runSpacing: 6,
              children: [back, save],
            );
            final message = Text(
              _error ?? (_busy ? busyLabel : ''),
              style: _error == null
                  ? style.label
                  : style.label
                      .copyWith(color: Theme.of(context).colorScheme.error),
            );
            if (constraints.maxWidth < 480) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (_error != null || _busy) message,
                  actions,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: message),
                const SizedBox(width: 12),
                actions,
              ],
            );
          },
        ),
      ),
    );
  }
}
