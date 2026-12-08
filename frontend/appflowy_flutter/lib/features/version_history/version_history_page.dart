import 'package:appflowy/features/version_history/version_history_service.dart';
import 'package:appflowy/features/version_history/version_history_diff.dart';
import 'package:appflowy/features/version_history/version_history_diff_view.dart';
import 'package:appflowy/mobile/application/page_style/document_page_style_bloc.dart';
import 'package:appflowy/plugins/document/application/document_appearance_cubit.dart';
import 'package:appflowy/plugins/document/application/document_bloc.dart';
import 'package:appflowy/plugins/document/application/document_data_pb_extension.dart';
import 'package:appflowy/plugins/document/presentation/editor_configuration.dart';
import 'package:appflowy/plugins/document/presentation/editor_style.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:protobuf/protobuf.dart';

class VersionHistoryPage extends StatefulWidget {
  const VersionHistoryPage({
    super.key,
    required this.view,
    this.service,
    this.workspaceId,
  });
  final ViewPB view;
  final VersionHistoryService? service;
  final String? workspaceId;

  Future<void> open(BuildContext context) {
    if (MediaQuery.sizeOf(context).width < 880) {
      return Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(builder: (_) => this, fullscreenDialog: true),
      );
    }
    return showDialog<void>(
      context: context,
      barrierColor: const Color(0x80000000),
      builder: (context) {
        final size = MediaQuery.sizeOf(context);
        return Dialog(
          elevation: 0,
          insetPadding: EdgeInsets.symmetric(
            horizontal: size.width * 0.065,
            vertical: size.height * 0.094,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: ScaffoldMessenger(child: this),
          ),
        );
      },
    );
  }

  @override
  State<VersionHistoryPage> createState() => _VersionHistoryPageState();
}

class _VersionHistoryPageState extends State<VersionHistoryPage> {
  late final service =
      widget.service ?? VersionHistoryService(workspaceId: widget.workspaceId);
  final items = <DocumentSnapshotMetaPB>[];
  bool loading = true;
  bool saving = false;
  bool restoring = false;
  bool showDiff = true;
  bool loadingPreview = false;
  bool showNarrowPreview = false;
  int previewRequest = 0;
  bool hasMore = false;
  bool storageLimited = false;
  bool failedLoadingMore = false;
  int days = 0;
  String? error;
  String? previewError;
  String? selectedId;
  bool latestIsCurrent = false;
  HistoryDiff? difference;
  EditorState? editor;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    editor?.dispose();
    super.dispose();
  }

  String errorText(Object value) {
    if (value is InvalidProtocolBufferException) {
      return 'versionHistory.componentMismatch'.tr();
    }
    if (value is FlowyError &&
        value.msg.contains('version_history_unavailable')) {
      return 'versionHistory.membershipRequired'.tr();
    }
    if (value is FlowyError && value.msg.contains('cloud_storage_full')) {
      return 'versionHistory.storageFull'.tr();
    }
    if (value is FlowyError && value.msg.contains('history_document_changed')) {
      return 'versionHistory.documentChanged'.tr();
    }
    return 'versionHistory.failed'.tr();
  }

  void notify(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 64),
          content: Text(message),
        ),
      );
  }

  Future<void> load({bool more = false}) async {
    if (more && loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result =
          await service.list(widget.view.id, offset: more ? items.length : 0);
      if (!mounted) return;
      setState(() {
        if (!more) items.clear();
        items.addAll(result.items);
        if (!more && selectedId != null && selected == null) {
          selectedId = null;
        }
        hasMore = result.hasMore;
        days = result.retentionDays;
        storageLimited = result.storageLimited;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          error = errorText(e);
          failedLoadingMore = more;
        });
      }
    } finally {
      if (mounted) {
        setState(() => loading = false);
        if (!more && selectedId == null && error == null) {
          await selectCurrent(openPreview: showNarrowPreview);
        }
      }
    }
  }

  Future<void> save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => saving = true);
    try {
      final saved = await service.save(widget.view.id);
      if (!mounted) return;
      notify(
        (saved.reused ? 'versionHistory.alreadySaved' : 'versionHistory.saved')
            .tr(),
      );
      setState(() => selectedId = null);
      await load();
    } catch (e) {
      if (mounted) {
        notify(errorText(e));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> selectCurrent({bool openPreview = false}) =>
      select(null, openPreview: openPreview);

  Future<void> select(
    DocumentSnapshotMetaPB? item, {
    bool openPreview = true,
  }) async {
    final request = ++previewRequest;
    setState(() {
      selectedId = item?.snapshotId;
      showDiff = true;
      showNarrowPreview = openPreview;
      difference = null;
      loadingPreview = true;
      previewError = null;
    });
    try {
      final current = await service.readCurrent(widget.view.id);
      final data = item == null
          ? current
          : await service.get(widget.view.id, item.snapshotId);
      if (!mounted || previewRequest != request) return;
      var matchesLatest = latestIsCurrent;
      HistoryDiff? diff;
      if (item != null) {
        diff = await compute(compareHistory, (current, data));
      } else {
        final latest = items.firstOrNull;
        matchesLatest = false;
        if (latest != null) {
          final saved = await service.get(widget.view.id, latest.snapshotId);
          final latestDiff = await compute(compareHistory, (saved, current));
          diff = latestDiff;
          matchesLatest = !latestDiff.hasChanges;
          if (matchesLatest) {
            diff = null;
            if (items.length > 1) {
              final previous =
                  await service.get(widget.view.id, items[1].snapshotId);
              diff = await compute(compareHistory, (previous, current));
            }
          }
        }
      }
      if (!mounted || previewRequest != request) return;
      final document = data.toDocument();
      if (document == null) throw StateError('Invalid document');
      final next = EditorState(document: document)..editable = false;
      final previous = editor;
      setState(() {
        latestIsCurrent = matchesLatest;
        difference = diff;
        editor = next;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => previous?.dispose());
    } catch (e) {
      if (mounted && previewRequest == request) {
        setState(() => previewError = errorText(e));
      }
    } finally {
      if (mounted && previewRequest == request) {
        setState(() => loadingPreview = false);
      }
    }
  }

  Future<void> restore() async {
    final id = selectedId;
    if (id == null || restoring) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => restoring = true);
    try {
      await service.restore(widget.view.id, id);
      if (mounted) {
        notify('versionHistory.restored'.tr());
        setState(() {
          selectedId = null;
          showDiff = true;
        });
      }
    } catch (e) {
      if (mounted) {
        notify(errorText(e));
      }
    } finally {
      if (mounted) {
        await load();
        if (mounted) setState(() => restoring = false);
      }
    }
  }

  static const _accent = Color(0xFFFF4F22);
  static const _wide = 760.0;

  bool get busy => saving || restoring;
  bool get canRestore =>
      !busy && !loadingPreview && difference?.hasChanges == true;

  Color get border =>
      Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.06);

  Color get muted {
    final colors = Theme.of(context).colorScheme;
    return Color.alphaBlend(
        colors.surface.withValues(alpha: 0.44), colors.onSurface);
  }

  int get versionCount => items.length + (latestIsCurrent ? 0 : 1);

  String versionLabel(int index) => 'V${versionCount - index}';

  DocumentSnapshotMetaPB? get selected =>
      items.where((item) => item.snapshotId == selectedId).firstOrNull;

  String? sourceLabel(DocumentSnapshotMetaPB item) => switch (item.source) {
        'automatic' => 'versionHistory.automatic'.tr(),
        'manual' => 'versionHistory.manual'.tr(),
        'restore_backup' => 'versionHistory.restoreBackup'.tr(),
        _ => null,
      };

  Widget notice(String message, {VoidCallback? retry}) => Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              if (retry != null)
                TextButton(
                  onPressed: retry,
                  child: Text('versionHistory.retry'.tr()),
                ),
            ],
          ),
        ),
      );

  Widget versionList() {
    final current = latestIsCurrent ? items.firstOrNull : null;
    final skip = current == null ? 0 : 1;
    return Column(
      children: [
        Expanded(
          child: (loading && items.isEmpty) ||
                  (loadingPreview && editor == null && selectedId == null)
              ? const Center(child: CircularProgressIndicator())
              : error != null && items.isEmpty
                  ? notice(error!, retry: () => load())
                  : ListView(
                      padding: const EdgeInsets.only(top: 22),
                      children: [
                        versionTile(null, current, 0),
                        for (var i = skip; i < items.length; i++)
                          versionTile(items[i], items[i], i + 1 - skip),
                        if (loading) const LinearProgressIndicator(),
                        if (error != null)
                          notice(error!,
                              retry: () => load(more: failedLoadingMore))
                        else if (hasMore && !loading)
                          TextButton(
                            onPressed: busy ? null : () => load(more: true),
                            child: Text('versionHistory.more'.tr()),
                          ),
                        if (items.isEmpty && !loading)
                          notice('versionHistory.empty'.tr()),
                        if (storageLimited)
                          notice('versionHistory.storageFull'.tr()),
                      ],
                    ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Tooltip(
            message: days > 0
                ? 'versionHistory.retention'.tr(namedArgs: {'days': '$days'})
                : '',
            child: TextButton(
              key: const ValueKey('save-document-version'),
              style: TextButton.styleFrom(foregroundColor: muted),
              onPressed: busy || loading || days <= 0 ? null : save,
              child: saving
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      'versionHistory.save'.tr(),
                      style: TextStyle(
                        fontFamily:
                            Theme.of(context).textTheme.bodyMedium?.fontFamily,
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget versionTile(
    DocumentSnapshotMetaPB? target,
    DocumentSnapshotMetaPB? metadata,
    int index,
  ) {
    final current = index == 0;
    final active = target?.snapshotId == selectedId;
    final colors = Theme.of(context).colorScheme;
    final numbered = !hasMore && items.isNotEmpty;
    final source = metadata == null ? null : sourceLabel(metadata);
    final heading = numbered
        ? 'v ${versionCount - index}'
        : current
            ? 'versionHistory.currentVersion'.tr()
            : 'versionHistory.title'.tr();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: active
            ? colors.onSurface.withValues(alpha: 0.04)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: Semantics(
          selected: active,
          button: true,
          child: InkWell(
            key: ValueKey(target?.snapshotId ?? 'current-version'),
            borderRadius: BorderRadius.circular(12),
            onTap: busy ? null : () => select(target),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        heading,
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w500,
                          color: current ? _accent : colors.onSurface,
                        ),
                      ),
                      if (current && numbered)
                        Text(
                          'versionHistory.currentVersion'.tr(),
                          style: const TextStyle(color: _accent, fontSize: 14),
                        ),
                    ],
                  ),
                  if (metadata != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            source ?? '',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: muted, fontSize: 15),
                          ),
                        ),
                        Text(
                          DateFormat.Md(context.locale.toString())
                              .add_Hm()
                              .format(DateTime.fromMillisecondsSinceEpoch(
                                metadata.createdAt.toInt(),
                              )),
                          style: TextStyle(color: muted, fontSize: 15),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget preview() {
    final snapshot = selected;
    final showComparison = difference != null && showDiff;
    final isCurrent = selectedId == null;
    final numbered = !hasMore && items.isNotEmpty;
    final selectedIndex = snapshot == null
        ? 0
        : items.indexOf(snapshot) + (latestIsCurrent ? 0 : 1);
    final previewTitle = isCurrent && showComparison && numbered
        ? '${versionLabel(1)}  →  ${versionLabel(0)}'
        : numbered && (!isCurrent || items.isNotEmpty)
            ? versionLabel(selectedIndex)
            : (isCurrent
                    ? 'versionHistory.currentVersion'
                    : 'versionHistory.preview')
                .tr();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 19, 24, 17),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      previewTitle,
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (isCurrent && showComparison) ...[
                      const SizedBox(height: 5),
                      Text(
                        'versionHistory.previousToCurrent'.tr(),
                        style: TextStyle(color: muted, fontSize: 15),
                      ),
                    ],
                  ],
                ),
              ),
              if (!isCurrent) ...[
                const SizedBox(width: 12),
                OutlinedButton(
                  onPressed: canRestore ? restore : null,
                  child: Text(
                    (restoring
                            ? 'versionHistory.restoring'
                            : 'versionHistory.restore')
                        .tr(),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!isCurrent)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 12, 12),
            child: Text(
              'versionHistory.restoreHint'.tr(),
              style: TextStyle(color: muted, fontSize: 15),
            ),
          ),
        Divider(height: 1, color: border),
        if (!isCurrent &&
            !loadingPreview &&
            editor != null &&
            previewError == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 5, 16, 0),
            child: Wrap(
              children: [
                for (final (value, label) in [
                  (true, 'versionHistory.compare'),
                  (false, 'versionHistory.previewTab'),
                ])
                  Semantics(
                    selected: showDiff == value,
                    child: TextButton(
                      onPressed:
                          busy ? null : () => setState(() => showDiff = value),
                      style: TextButton.styleFrom(
                        foregroundColor:
                            Theme.of(context).colorScheme.onSurface,
                        backgroundColor: showDiff == value ? border : null,
                      ),
                      child: Text(label.tr()),
                    ),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 0, 21),
          child: Text(
            'versionHistory.body'.tr(),
            style: TextStyle(
                color: muted, fontSize: 17, fontWeight: FontWeight.w500),
          ),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsetsDirectional.fromSTEB(24, 0, 0, 22),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              border: Border.all(color: border),
              borderRadius: BorderRadius.circular(12),
              boxShadow: const [
                BoxShadow(
                    color: Color(0x08000000),
                    blurRadius: 12,
                    offset: Offset(0, 3)),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: loadingPreview || (loading && items.isEmpty)
                ? const Center(child: CircularProgressIndicator())
                : previewError != null
                    ? notice(previewError!, retry: () => select(snapshot))
                    : showComparison
                        ? HistoryDiffView(
                            key: ValueKey(selectedId),
                            difference: difference!,
                            unchangedMessage: isCurrent
                                ? 'versionHistory.noRecentChanges'.tr()
                                : 'versionHistory.noChanges'.tr(),
                          )
                        : editor != null
                            ? HistoryDocumentPreview(
                                key: ValueKey(editor),
                                editor: editor!,
                                view: widget.view,
                              )
                            : notice('versionHistory.select'.tr()),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !busy,
        child: Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= _wide;
              final inset = wide ? 22.0 : 16.0;
              final title = 'versionHistory.dialogTitle'.tr();
              return SafeArea(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: inset),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: wide ? 96 : 64,
                        child: Row(
                          children: [
                            if (!wide && showNarrowPreview)
                              IconButton(
                                tooltip: 'versionHistory.back'.tr(),
                                onPressed: busy
                                    ? null
                                    : () => setState(
                                        () => showNarrowPreview = false),
                                icon: const Icon(Icons.arrow_back),
                              )
                            else
                              Container(
                                width: wide ? 52 : 38,
                                height: wide ? 52 : 38,
                                decoration: BoxDecoration(
                                  color: _accent.withValues(alpha: 0.09),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Icon(Icons.history,
                                    color: _accent, size: 27),
                              ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                widget.view.name.isEmpty
                                    ? title
                                    : '$title · ${widget.view.name}',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: wide ? 24 : 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (!wide)
                              IconButton(
                                tooltip: 'versionHistory.close'.tr(),
                                onPressed: busy
                                    ? null
                                    : () => Navigator.of(context).pop(),
                                icon: const Icon(Icons.close),
                              ),
                          ],
                        ),
                      ),
                      Divider(height: 1, color: border),
                      Expanded(
                        child: wide
                            ? Row(
                                children: [
                                  SizedBox(
                                    width: 261,
                                    child: Padding(
                                      padding: const EdgeInsetsDirectional.only(
                                          end: 23),
                                      child: versionList(),
                                    ),
                                  ),
                                  VerticalDivider(width: 1, color: border),
                                  Expanded(child: preview()),
                                ],
                              )
                            : showNarrowPreview
                                ? preview()
                                : versionList(),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
}

class HistoryDocumentPreview extends StatelessWidget {
  const HistoryDocumentPreview({
    super.key,
    required this.editor,
    required this.view,
  });
  final EditorState editor;
  final ViewPB view;

  @override
  Widget build(BuildContext context) {
    final live = DocumentBloc.findOpen(view.id);
    Widget child = MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => DocumentAppearanceCubit()),
        BlocProvider(create: (_) => DocumentPageStyleBloc(view: view)),
      ],
      child: Builder(
        builder: (context) {
          final style = EditorStyleCustomizer(
            context: context,
            padding: const EdgeInsets.all(24),
            editorState: editor,
          );
          final builders = buildBlockComponentBuilders(
            context: context,
            editorState: editor,
            styleCustomizer: style,
            editable: false,
          );
          for (final type in [
            'grid',
            'board',
            'calendar',
            'sub_page',
            'ai_writer',
          ]) {
            builders[type] = _HistoryReferenceBuilder();
          }
          return AppFlowyEditor(
            editorState: editor,
            editable: false,
            disableKeyboardService: true,
            disableSelectionService: true,
            editorStyle: style.style(),
            blockComponentBuilders: builders,
            blockWrapper: (context, {required node, required child}) =>
                IgnorePointer(child: child),
          );
        },
      ),
    );
    if (live != null) {
      child = BlocProvider<DocumentBloc>.value(value: live, child: child);
    }
    return child;
  }
}

class _HistoryReferenceBuilder extends BlockComponentBuilder {
  @override
  BlockComponentWidget build(BlockComponentContext context) =>
      _HistoryReference(node: context.node);
}

class _HistoryReference extends BlockComponentStatelessWidget {
  const _HistoryReference({required super.node})
      : super(configuration: const BlockComponentConfiguration());
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text('versionHistory.reference'.tr()),
      );
}
