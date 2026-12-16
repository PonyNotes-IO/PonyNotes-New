import 'package:appflowy/features/page_access_level/logic/page_access_level_bloc.dart';
import 'package:appflowy/features/version_history/version_history_diff.dart';
import 'package:appflowy/features/version_history/version_history_diff_view.dart';
import 'package:appflowy/features/version_history/version_history_service.dart';
import 'package:appflowy/features/version_history/version_history_timeline.dart';
import 'package:appflowy/util/int64_extension.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class VersionHistoryPage extends StatefulWidget {
  const VersionHistoryPage({
    super.key,
    required this.view,
    this.service,
    this.workspaceId,
    this.access,
  });

  final ViewPB view;
  final VersionHistoryService? service;
  final String? workspaceId;
  final PageAccessLevelBloc? access;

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
          insetPadding: EdgeInsets.fromLTRB(
            size.width * .0615,
            size.height * .09,
            size.width * .0615,
            size.height * .05,
          ),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: 1124,
            height: 746,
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
  final edits = <String, List<DocumentBlockEditPB>>{};
  bool loading = true;
  bool saving = false;
  bool restoring = false;
  bool showDiff = false;
  bool expanded = false;
  bool loadingPreview = false;
  bool comparing = false;
  bool showNarrowPreview = false;
  bool headerHovered = false;
  bool saveFocused = false;
  bool hasMore = false;
  bool storageLimited = false;
  int request = 0;
  int days = 0;
  String? error;
  String? previewError;
  ({String message, VoidCallback retry})? comparisonError;
  DocumentSnapshotMetaPB? selected;
  DocumentDataPB? current;
  DocumentDataPB? previous;
  HistoryPreview? preview;
  HistoryDiff? difference;
  List<BlockRecord> records = [];
  bool latestIsCurrent = false;
  bool differsFromCurrent = false;

  bool get busy => saving || restoring;
  bool get editable {
    final bloc = widget.access;
    if (bloc == null) return !widget.view.isLocked;
    return !bloc.isClosed &&
        bloc.state.view.id == widget.view.id &&
        !bloc.state.isLoadingLockStatus &&
        bloc.state.isEditable;
  }

  Color get border =>
      Theme.of(context).colorScheme.onSurface.withValues(alpha: .055);
  DocumentSnapshotMetaPB? get currentMeta =>
      latestIsCurrent ? items.firstOrNull : null;
  DocumentSnapshotMetaPB? get metadata => selected ?? currentMeta;
  HistoryBlock? get focused => preview?.focus.value;
  int get previousIndex => metadata == null ? 0 : items.indexOf(metadata!) + 1;
  DocumentSnapshotMetaPB? get previousMeta =>
      items.elementAtOrNull(previousIndex);
  bool get restorePrevious =>
      focused != null && (selected == null || focused!.previous);
  DocumentSnapshotMetaPB? get restoreTarget =>
      restorePrevious ? previousMeta : selected;

  bool get canRestore {
    if (busy ||
        loadingPreview ||
        comparing ||
        !editable ||
        previewError != null ||
        restoreTarget == null ||
        current == null) {
      return false;
    }
    final block = focused;
    if (block == null) return differsFromCurrent;
    final source = restorePrevious ? previous : preview?.data;
    return source != null && historyBlockDiffers(current!, source, block.id);
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    preview?.dispose();
    super.dispose();
  }

  void replacePreview(HistoryPreview? next) {
    final old = preview;
    preview = next;
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  void notify(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          content: Text(message),
        ),
      );
  }

  Future<void> load({bool more = false}) async {
    if (more && loading) return;
    final ticket = more ? request : ++request;
    setState(() {
      loading = true;
      error = null;
      if (!more) {
        selected = null;
        latestIsCurrent = false;
        expanded = false;
        showDiff = false;
        comparing = false;
        previewError = null;
        loadingPreview = false;
        current = null;
        items.clear();
        edits.clear();
        days = 0;
        hasMore = false;
        storageLimited = false;
        comparisonError = null;
        previous = null;
        difference = null;
        records = [];
        replacePreview(null);
      }
    });
    try {
      final result = await service.list(widget.view.id, offset: items.length);
      if (!mounted || ticket != request) return;
      setState(() {
        final seen = items.map((item) => item.snapshotId).toSet();
        items.addAll(result.items.where((item) => seen.add(item.snapshotId)));
        for (final edit in result.blockEdits) {
          (edits[edit.snapshotId] ??= []).add(edit);
        }
        hasMore = result.hasMore;
        days = result.retentionDays;
        storageLimited = result.storageLimited;
        loading = false;
      });
      if (!more) await select(null, openPreview: showNarrowPreview);
    } catch (e) {
      if (mounted && ticket == request) {
        setState(() {
          loading = false;
          error = historyErrorText(e);
        });
      }
    }
  }

  Future<void> save() async {
    if (busy || !editable) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => saving = true);
    try {
      final saved = await service.save(widget.view.id);
      if (!mounted) return;
      notify(historySaveMessage(saved));
      await load();
    } catch (e) {
      if (mounted) notify(historyErrorText(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> select(
    DocumentSnapshotMetaPB? item, {
    bool openPreview = true,
  }) async {
    if (loading) return;
    final ticket = ++request;
    setState(() {
      selected = item;
      showNarrowPreview = openPreview;
      expanded = false;
      showDiff = false;
      difference = null;
      previous = null;
      records = [];
      comparing = false;
      loadingPreview = true;
      previewError = null;
      comparisonError = null;
      differsFromCurrent = false;
      replacePreview(null);
    });
    try {
      final live = await service.readCurrent(widget.view.id);
      if (!mounted || ticket != request) return;
      final snapshot = item ?? items.firstOrNull;
      final saved = snapshot == null
          ? null
          : await service.get(widget.view.id, snapshot.snapshotId);
      if (!mounted || ticket != request) return;
      final diff =
          saved == null ? null : await compute(compareHistory, (saved, live));
      if (!mounted || ticket != request) return;
      final next = HistoryPreview(item == null ? live : saved!);
      setState(() {
        current = live;
        if (item == null) {
          latestIsCurrent = diff != null && !diff.hasChanges;
          if (!latestIsCurrent) {
            difference = diff;
            previous = saved;
          }
        } else {
          differsFromCurrent = diff?.hasChanges ?? false;
        }
        replacePreview(next);
        loadingPreview = false;
      });
    } catch (e) {
      if (mounted && request == ticket) {
        setState(() {
          previewError = historyErrorText(e);
          loadingPreview = false;
        });
      }
    }
  }

  Future<bool> compare(VoidCallback retry) async {
    if (comparing || preview == null || loadingPreview) return false;
    if (difference != null) return true;
    final ticket = request;
    setState(() {
      comparing = true;
      comparisonError = null;
    });
    try {
      if (previousMeta == null && hasMore) await load(more: true);
      if (!mounted || request != ticket) return false;
      final prior = previousMeta;
      if (prior == null) {
        if (error != null) {
          setState(() => comparisonError = (message: error!, retry: retry));
        }
        return false;
      }
      final before = await service.get(widget.view.id, prior.snapshotId);
      if (!mounted || request != ticket) return false;
      final diff = await compute(compareHistory, (before, preview!.data));
      if (!mounted || request != ticket) return false;
      previous = before;
      difference = diff;
      return true;
    } catch (e) {
      if (mounted && ticket == request) {
        setState(
          () => comparisonError = (message: historyErrorText(e), retry: retry),
        );
      }
      return false;
    } finally {
      if (mounted && ticket == request) setState(() => comparing = false);
    }
  }

  void displayChanges(bool value) {
    if (value == showDiff || preview == null) return;
    final next = HistoryPreview(
      preview!.data,
      previous: value ? previous : null,
      diff: value ? difference : null,
    );
    final selection = focused;
    if (next.nodes.containsKey(selection)) next.focus.value = selection;
    setState(() {
      replacePreview(next);
      showDiff = value;
    });
    if (selection != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && preview == next) next.reveal(selection);
      });
    }
  }

  Future<void> toggleDiff(bool value) async {
    final ticket = request;
    if (value && !await compare(() => toggleDiff(true))) return;
    if (mounted && ticket == request) displayChanges(value);
  }

  List<DocumentBlockEditPB> editsFor(DocumentSnapshotMetaPB? item) {
    final saved =
        edits[item?.snapshotId ?? ''] ?? const <DocumentBlockEditPB>[];
    if (item != null && item == currentMeta && edits.containsKey('')) {
      return [...edits['']!, ...saved];
    }
    return saved;
  }

  Future<void> toggleDetails() async {
    if (expanded) {
      setState(() {
        expanded = false;
        preview?.focus.value = null;
      });
      return;
    }
    if (busy || comparing || preview == null) return;
    final ticket = request;
    await compare(toggleDetails);
    if (!mounted || ticket != request || comparisonError != null) return;
    final events = editsFor(metadata);
    setState(() {
      records = blockRecords(preview!.data, previous, difference, events);
      expanded = true;
    });
  }

  Future<void> selectBlock(HistoryBlock block, {bool reveal = false}) async {
    if (busy || comparing || preview == null) return;
    if (focused == block && !reveal) {
      setState(() => preview!.focus.value = null);
      return;
    }
    if (selected == null &&
        difference == null &&
        (previousMeta != null || hasMore)) {
      final ticket = request;
      await compare(() => selectBlock(block, reveal: reveal));
      if (!mounted || ticket != request || comparisonError != null) return;
    }
    if (block.previous && !showDiff) displayChanges(true);
    if (!preview!.nodes.containsKey(block)) {
      notify('versionHistory.blockMissing'.tr());
      return;
    }
    setState(() {
      preview!.focus.value = block;
      showNarrowPreview = true;
    });
    if (reveal) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) preview?.reveal(block);
      });
    }
  }

  Future<void> restore() async {
    if (!canRestore) return;
    final target = restoreTarget!;
    final block = focused;
    final expected = current!;
    final action = (block == null
            ? 'versionHistory.restoreAll'
            : 'versionHistory.restoreBlock')
        .tr();
    final hint = block == null
        ? 'versionHistory.restoreHint'.tr()
        : (expected.blocks.containsKey(block.id)
                ? 'versionHistory.restoreBlockHint'
                : 'versionHistory.restoreTreeHint')
            .tr(
            namedArgs: {
              'time': historyTime(context, target.createdAt.toDateTime()),
            },
          );
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text(
          action,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Text(hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('versionHistory.cancel'.tr()),
          ),
          FilledButton(
            key: const ValueKey('confirm-history-restore'),
            style: FilledButton.styleFrom(backgroundColor: historyAccent),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (!mounted || approved != true || !canRestore) return;
    setState(() => restoring = true);
    try {
      if (block == null) {
        await service.restore(
          widget.view.id,
          target.snapshotId,
          expected: expected,
        );
      } else {
        await service.restoreBlock(
          widget.view.id,
          target.snapshotId,
          block.id,
          expected: expected,
        );
      }
      if (!mounted) return;
      notify(
        (block == null
                ? 'versionHistory.restored'
                : 'versionHistory.restoredBlock')
            .tr(),
      );
      await load();
    } catch (e) {
      if (mounted) notify(historyErrorText(e));
    } finally {
      if (mounted) setState(() => restoring = false);
    }
  }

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

  String date(DocumentSnapshotMetaPB? item) {
    final recent =
        item == currentMeta ? edits['']?.firstOrNull?.editedAt : null;
    final time = recent ?? item?.createdAt ?? widget.view.lastEdited;
    return time.toInt() <= 0
        ? 'versionHistory.currentVersion'.tr()
        : historyTime(context, time.toDateTime());
  }

  String source(DocumentSnapshotMetaPB? item) => switch (item?.source) {
        'automatic' => 'versionHistory.automatic'.tr(),
        'manual' => 'versionHistory.manual'.tr(),
        'restore_backup' => 'versionHistory.restoreBackup'.tr(),
        _ => 'versionHistory.unknownEditor'.tr(),
      };

  Widget tile(DocumentSnapshotMetaPB? target) {
    final item = target ?? currentMeta;
    final active = target == selected;
    final names = editsFor(item)
        .map((e) => e.editorName)
        .where((s) => s.isNotEmpty)
        .toSet();
    final label = names.isNotEmpty
        ? names.first
        : item != null && item.savedBy.isNotEmpty
            ? 'versionHistory.savedBy'.tr(namedArgs: {'name': item.savedBy})
            : source(item);
    return VersionTile(
      key: ValueKey(target?.snapshotId ?? 'current-version'),
      date: date(item),
      label: label,
      tooltip: [
        if (names.isNotEmpty)
          names.join(context.locale.languageCode == 'zh' ? '、' : ', '),
        if (item != null) source(item),
        if (days > 0)
          'versionHistory.retention'.tr(namedArgs: {'days': '$days'}),
      ].join(' · '),
      active: active,
      expanded: active && expanded,
      onSelect: busy || loading
          ? null
          : expanded
              ? toggleDetails
              : () => select(target),
      onExpand:
          busy || loading || loadingPreview || comparing ? null : toggleDetails,
    );
  }

  Widget versionList(bool wide) {
    final count = items.length + (latestIsCurrent ? 0 : 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MouseRegion(
          onEnter: (_) => setState(() => headerHovered = true),
          onExit: (_) => setState(() => headerHovered = false),
          child: SizedBox(
            height: 54,
            child: Row(
              children: [
                const SizedBox(width: 24),
                Expanded(
                  child: Text(
                    'versionHistory.dialogTitle'.tr(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1.4,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Focus(
                  canRequestFocus: false,
                  onFocusChange: (value) => setState(() => saveFocused = value),
                  child: Opacity(
                    opacity: !wide ||
                            items.isEmpty ||
                            widget.workspaceId != null ||
                            saving ||
                            headerHovered ||
                            saveFocused
                        ? 1
                        : 0,
                    child: IconButton(
                      key: const ValueKey('save-document-version'),
                      tooltip: 'versionHistory.saveSnapshot'.tr(),
                      icon: saving
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined, size: 19),
                      onPressed: busy || loading || days <= 0 || !editable
                          ? null
                          : save,
                    ),
                  ),
                ),
                if (!wide) closeButton(),
                const SizedBox(width: 12),
              ],
            ),
          ),
        ),
        if (!wide && comparisonError != null)
          notice(comparisonError!.message, retry: comparisonError!.retry),
        Expanded(
          child: loading && items.isEmpty ||
                  (loadingPreview && current == null && selected == null)
              ? const Center(child: CircularProgressIndicator())
              : error != null && items.isEmpty
                  ? notice(error!, retry: load)
                  : expanded
                      ? Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                              child: tile(selected),
                            ),
                            Expanded(
                              child: records.isEmpty
                                  ? notice('versionHistory.noBlockEdits'.tr())
                                  : ListView.builder(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      itemCount: records.length,
                                      itemBuilder: (context, index) {
                                        final record = records[index];
                                        return BlockTimelineTile(
                                          key:
                                              ValueKey('history-record-$index'),
                                          record: record,
                                          selected: record.block == focused,
                                          onTap: busy
                                              ? null
                                              : () => selectBlock(
                                                    record.block,
                                                    reveal: true,
                                                  ),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                          itemCount: count + 1,
                          itemBuilder: (context, index) {
                            if (index == count) {
                              return Column(
                                children: [
                                  if (loading) const LinearProgressIndicator(),
                                  if (error != null)
                                    notice(
                                      error!,
                                      retry: () => load(more: true),
                                    )
                                  else if (hasMore && !loading)
                                    TextButton(
                                      onPressed:
                                          busy ? null : () => load(more: true),
                                      child: Text('versionHistory.more'.tr()),
                                    ),
                                  if (items.isEmpty && !loading)
                                    notice('versionHistory.empty'.tr()),
                                  if (storageLimited)
                                    notice('versionHistory.storageFull'.tr()),
                                ],
                              );
                            }
                            final target = index == 0
                                ? null
                                : items[index - (latestIsCurrent ? 0 : 1)];
                            return Column(
                              children: [
                                tile(target),
                                if (index < count - 1)
                                  Divider(
                                    height: 1,
                                    color: target == selected
                                        ? Colors.transparent
                                        : border,
                                  ),
                              ],
                            );
                          },
                        ),
        ),
      ],
    );
  }

  Widget closeButton() => IconButton(
        tooltip: 'versionHistory.close'.tr(),
        onPressed: busy ? null : () => Navigator.of(context).pop(),
        icon: Icon(
          Icons.close,
          size: 20,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .45),
        ),
      );

  Widget restoreButton() {
    final label = restoring
        ? 'versionHistory.restoring'
        : focused == null
            ? 'versionHistory.startRestore'
            : restorePrevious
                ? 'versionHistory.restorePreviousBlock'
                : 'versionHistory.restoreBlock';
    return Tooltip(
      message: !editable
          ? 'versionHistory.locked'.tr()
          : focused != null && !canRestore && !busy
              ? (restorePrevious &&
                          previous?.blocks.containsKey(focused!.id) != true
                      ? 'versionHistory.noPreviousBlock'
                      : 'versionHistory.sameBlock')
                  .tr()
              : '',
      child: FilledButton.icon(
        key: const ValueKey('history-restore'),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 13),
          minimumSize: const Size(106, 34),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: historyAccent,
          disabledBackgroundColor: historyAccent.withValues(alpha: .50),
          foregroundColor: Colors.white,
          disabledForegroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          textStyle: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(fontSize: 14, fontWeight: FontWeight.w500),
        ),
        onPressed: canRestore ? restore : null,
        icon: const Icon(Icons.undo_rounded, size: 15),
        label: Text(label.tr()),
      ),
    );
  }

  Widget diffToggle() {
    final enabled = previousMeta != null || hasMore;
    final onChanged =
        !enabled || comparing || busy || loadingPreview ? null : toggleDiff;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showDiff) const _DiffLegend(),
        Tooltip(
          message: enabled
              ? 'versionHistory.previousToCurrent'.tr()
              : 'versionHistory.noPrevious'.tr(),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onChanged == null ? null : () => onChanged(!showDiff),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'versionHistory.showDiff'.tr(),
                  style: const TextStyle(
                    fontSize: 16,
                    letterSpacing: -.35,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 46,
                  height: 25,
                  child: FittedBox(
                    fit: BoxFit.fill,
                    child: CupertinoSwitch(
                      key: const ValueKey('history-show-diff'),
                      value: showDiff,
                      activeTrackColor: historyAccent,
                      inactiveTrackColor: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: .065),
                      onChanged: onChanged,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget header(bool wide, bool compact) {
    final time = date(metadata);
    final currentLabel = 'versionHistory.currentVersion'.tr();
    final showOptions = !expanded || showDiff;
    return Padding(
      padding:
          EdgeInsetsDirectional.only(start: wide ? 26 : 4, end: wide ? 10 : 4),
      child: Column(
        children: [
          SizedBox(
            height: 53,
            child: Row(
              children: [
                if (!wide)
                  IconButton(
                    tooltip: 'versionHistory.back'.tr(),
                    onPressed: busy
                        ? null
                        : () => setState(() => showNarrowPreview = false),
                    icon: const Icon(Icons.arrow_back, size: 20),
                  ),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          time,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 16,
                            letterSpacing: -.35,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      if (selected == null && time != currentLabel) ...[
                        const SizedBox(width: 10),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: border,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 4,
                            ),
                            child: Text(
                              currentLabel,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (!compact) ...[
                  if (showOptions) diffToggle(),
                  if (focused != null)
                    IconButton(
                      tooltip: 'versionHistory.clearSelection'.tr(),
                      icon: const Icon(Icons.deselect, size: 17),
                      onPressed: busy
                          ? null
                          : () => setState(() => preview?.focus.value = null),
                    )
                  else
                    const SizedBox(width: 41),
                  restoreButton(),
                  const SizedBox(width: 8),
                ],
                closeButton(),
              ],
            ),
          ),
          if (compact)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (showOptions) diffToggle(),
                  if (focused != null)
                    IconButton(
                      tooltip: 'versionHistory.clearSelection'.tr(),
                      onPressed: busy
                          ? null
                          : () => setState(() => preview?.focus.value = null),
                      icon: const Icon(Icons.deselect, size: 17),
                    ),
                  restoreButton(),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget previewPane(bool wide) => LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth <
              MediaQuery.textScalerOf(context)
                  .scale(focused != null ? 710 : 614);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header(wide, compact),
              Divider(height: 1, color: border),
              if (comparing) const LinearProgressIndicator(minHeight: 2),
              if (comparisonError != null)
                notice(comparisonError!.message, retry: comparisonError!.retry),
              Expanded(
                child: loadingPreview || (loading && items.isEmpty)
                    ? const Center(child: CircularProgressIndicator())
                    : previewError != null
                        ? notice(previewError!, retry: () => select(selected))
                        : preview != null
                            ? HistoryDiffView(
                                key: ObjectKey(preview),
                                view: widget.view,
                                preview: preview!,
                                onSelect: selectBlock,
                              )
                            : notice('versionHistory.select'.tr()),
              ),
            ],
          );
        },
      );

  Widget content() => PopScope(
        canPop: !busy,
        child: Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 760;
                if (!wide) {
                  return showNarrowPreview
                      ? previewPane(false)
                      : versionList(false);
                }
                return Row(
                  children: [
                    SizedBox(
                      width: (constraints.maxWidth * .238).clamp(221, 267),
                      child: versionList(true),
                    ),
                    VerticalDivider(width: 1, color: border),
                    Expanded(child: previewPane(true)),
                  ],
                );
              },
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (widget.access == null) return content();
    return BlocBuilder<PageAccessLevelBloc, PageAccessLevelState>(
      bloc: widget.access,
      builder: (context, state) => content(),
    );
  }
}

class _DiffLegend extends StatelessWidget {
  const _DiffLegend();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      triggerMode: TooltipTriggerMode.manual,
      margin: EdgeInsetsDirectional.only(
        start: MediaQuery.sizeOf(context).width >= 880 ? 88 : 0,
      ),
      preferBelow: true,
      waitDuration: const Duration(milliseconds: 150),
      verticalOffset: 18,
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.onSurface.withValues(alpha: .055)),
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [
          BoxShadow(
            color: Color(0x10000000),
            blurRadius: 9,
            offset: Offset(0, 2),
          ),
        ],
      ),
      richMessage: WidgetSpan(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (change, label) in [
              (HistoryChange.added, 'versionHistory.added'),
              (HistoryChange.removed, 'versionHistory.removed'),
            ]) ...[
              if (change == HistoryChange.removed) const SizedBox(height: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.circle,
                    size: 8,
                    color: historyMark(context, change),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    label.tr(),
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontSize: 13, height: 1.4),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      child: Builder(
        builder: (context) => IconButton(
          key: const ValueKey('history-legend'),
          onPressed: () => context
              .findAncestorStateOfType<TooltipState>()
              ?.ensureTooltipVisible(),
          constraints: const BoxConstraints.tightFor(width: 38, height: 38),
          padding: EdgeInsets.zero,
          icon: Icon(
            Icons.info_outline,
            size: 18,
            semanticLabel: 'versionHistory.diffLegend'.tr(),
            color: colors.onSurface.withValues(alpha: .45),
          ),
        ),
      ),
    );
  }
}
