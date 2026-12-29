import 'package:appflowy/core/config/kv.dart';
import 'package:appflowy/core/config/kv_keys.dart';
import 'package:appflowy/features/page_access_level/logic/page_access_level_bloc.dart';
import 'package:appflowy/features/version_history/version_history_diff.dart';
import 'package:appflowy/features/version_history/version_history_diff_view.dart';
import 'package:appflowy/features/version_history/version_history_service.dart';
import 'package:appflowy/features/version_history/version_history_timeline.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/util/int64_extension.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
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
            child: this,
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
  final preferences = getIt<KeyValueStorage>();
  final items = <DocumentSnapshotMetaPB>[];
  final edits = <String, List<DocumentBlockEditPB>>{};
  // A null target represents the live document, including a matching snapshot.
  final versionDays = <DateTime?, List<DocumentSnapshotMetaPB?>>{};
  DateTime? timelineDay;
  bool loading = true;
  bool saving = false;
  bool restoring = false;
  bool showDiff = false;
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
  bool latestIsCurrent = false;
  bool differsFromCurrent = false;

  bool get expanded => timelineDay != null;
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
  int get previousIndex => metadata == null ? 0 : items.indexOf(metadata!) + 1;
  DocumentSnapshotMetaPB? get previousMeta =>
      items.elementAtOrNull(previousIndex);
  bool get canCompare => previousMeta != null || hasMore;
  bool get canRestore =>
      !busy &&
      !loadingPreview &&
      !comparing &&
      editable &&
      previewError == null &&
      selected != null &&
      current != null &&
      differsFromCurrent;

  @override
  void initState() {
    super.initState();
    preferences.get(KVKeys.showHistoryDiff).then((value) {
      if (!mounted) return;
      showDiff = value == 'true';
      load();
    });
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

  void notifyError(Object error) {
    if (!mounted) return;
    showToastNotification(
      message: historyErrorText(error),
      type: ToastificationType.error,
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
        timelineDay = null;
        comparing = false;
        previewError = null;
        loadingPreview = false;
        current = null;
        items.clear();
        edits.clear();
        versionDays.clear();
        days = 0;
        hasMore = false;
        storageLimited = false;
        comparisonError = null;
        previous = null;
        difference = null;
        replacePreview(null);
      }
    });
    try {
      final offset = items.length;
      final result = await service.list(widget.view.id, offset: offset);
      if (!mounted || ticket != request) return;
      setState(() {
        final seen = items.map((item) => item.snapshotId).toSet();
        items.addAll(result.items.where((item) => seen.add(item.snapshotId)));
        for (final edit in result.blockEdits) {
          (edits[edit.snapshotId] ??= []).add(edit);
        }
        groupVersions();
        hasMore = result.hasMore && items.length > offset;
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
      showToastNotification(message: historySaveMessage(saved));
      await load();
    } catch (e) {
      notifyError(e);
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
      difference = null;
      previous = null;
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
      final matches = item == null && diff != null && !diff.hasChanges;
      final next = HistoryPreview(
        item == null ? live : saved!,
        previous: showDiff && item == null && !matches ? saved : null,
        diff: diff,
      );
      setState(() {
        current = live;
        if (item == null) {
          if (latestIsCurrent != matches) {
            latestIsCurrent = matches;
            groupVersions();
            if (!versionDays.containsKey(timelineDay)) timelineDay = null;
          }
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
      if (showDiff && difference == null && canCompare) await showChanges();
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

  void displayChanges({Set<HistoryBlock>? deleted}) {
    final next = HistoryPreview(
      preview!.data,
      previous: showDiff || deleted != null ? previous : null,
      diff: difference,
      deleted: deleted,
    );
    final anchors = preview!.anchors;
    setState(() => replacePreview(next));
    if (anchors.isNotEmpty) next.reveal(anchors);
  }

  Future<void> showChanges() async {
    final ticket = request;
    if (await compare(showChanges) && mounted && ticket == request) {
      displayChanges();
    }
  }

  Future<void> toggleDiff(bool value) async {
    setState(() {
      showDiff = value;
      comparisonError = null;
    });
    final saved = preferences.set(KVKeys.showHistoryDiff, value.toString());
    if (value) {
      await showChanges();
    } else if (difference != null) {
      displayChanges();
    }
    await saved;
  }

  List<DocumentBlockEditPB> editsFor(DocumentSnapshotMetaPB? item) {
    final saved =
        edits[item?.snapshotId ?? ''] ?? const <DocumentBlockEditPB>[];
    if (item != null && item == currentMeta && edits.containsKey('')) {
      return [...edits['']!, ...saved];
    }
    return saved;
  }

  Future<void> toggleDay(DateTime? day) async {
    if (expanded) {
      preview?.anchors = const {};
      setState(() => timelineDay = null);
      return;
    }
    if (day == null) {
      await select(null);
      return;
    }
    final target = versionDays[day]!.first;
    if (target != selected || preview == null) {
      await select(target, openPreview: false);
      if (!mounted || target != selected || preview == null) return;
    }
    final ticket = request;
    // Fetch only metadata until the day is complete, not every document body.
    while (hasMore && DateUtils.isSameDay(day, versionTime(items.last))) {
      await load(more: true);
      if (!mounted || ticket != request) return;
      if (error != null) return;
    }
    setState(() => timelineDay = day);
  }

  Future<void> restore() async {
    if (!canRestore) return;
    final target = selected!;
    final expected = current!;
    final action = 'versionHistory.restoreAll'.tr();
    final hint = 'versionHistory.restoreHint'.tr();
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
      await service.restore(
        widget.view.id,
        target.snapshotId,
        expected: expected,
      );
      if (!mounted) return;
      showToastNotification(message: 'versionHistory.restored'.tr());
      await load();
    } catch (e) {
      notifyError(e);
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

  DateTime? versionTime(DocumentSnapshotMetaPB? item) {
    final time = item?.createdAt ??
        edits['']?.firstOrNull?.editedAt ??
        widget.view.lastEdited;
    return time.toInt() > 0 ? time.toDateTime() : null;
  }

  String date(DocumentSnapshotMetaPB? item) {
    final time = versionTime(item);
    return time == null
        ? 'versionHistory.currentVersion'.tr()
        : historyTime(context, time);
  }

  DateTime? get selectedDay {
    final time = versionTime(metadata);
    return time == null ? null : DateUtils.dateOnly(time);
  }

  void groupVersions() {
    versionDays.clear();
    void add(DateTime? time, DocumentSnapshotMetaPB? target) {
      final day = time == null ? null : DateUtils.dateOnly(time);
      (versionDays[day] ??= []).add(target);
    }

    // Snapshots arrive newest first. Insert the live document in display
    // order without changing the snapshot indices for comparison and restore.
    final live = versionTime(null);
    var insertLive = !latestIsCurrent;
    for (final item in items) {
      final time = item.createdAt.toDateTime();
      if (insertLive && (live == null || !time.isAfter(live))) {
        add(live, null);
        insertLive = false;
      }
      add(time, identical(item, currentMeta) ? null : item);
    }
    if (insertLive) add(live, null);
  }

  String source(DocumentSnapshotMetaPB? item) => switch (item?.source) {
        'automatic' => 'versionHistory.automatic'.tr(),
        'manual' => 'versionHistory.manual'.tr(),
        'restore_backup' => 'versionHistory.restoreBackup'.tr(),
        _ => 'versionHistory.unknownEditor'.tr(),
      };

  String versionLabel(DocumentSnapshotMetaPB? item) =>
      item != null && item.savedBy.isNotEmpty
          ? 'versionHistory.savedBy'.tr(namedArgs: {'name': item.savedBy})
          : source(item);

  Widget dayTile(DateTime? day) {
    final target = versionDays[day]!.first;
    final item = target ?? currentMeta;
    final names = editsFor(item)
        .map((e) => e.editorName)
        .where((s) => s.isNotEmpty)
        .toSet();
    return VersionTile(
      key: day == null ? const ValueKey('undated-current') : ValueKey(day),
      date: date(item),
      label: names.isNotEmpty ? names.first : versionLabel(item),
      tooltip: [
        if (names.isNotEmpty)
          names.join(context.locale.languageCode == 'zh' ? '、' : ', '),
        if (item != null) source(item),
        if (days > 0)
          'versionHistory.retention'.tr(namedArgs: {'days': '$days'}),
      ].join(' · '),
      active: expanded || day == selectedDay,
      expanded: expanded,
      onSelect: busy || loading || loadingPreview || comparing
          ? null
          : () => toggleDay(day),
    );
  }

  Future<void> openSnapshot(
    DocumentSnapshotMetaPB? target,
    List<DocumentBlockEditPB> activity,
  ) async {
    final changes = <HistoryBlock>{
      for (final edit in activity)
        if (edit.blockId.isNotEmpty) (id: edit.blockId, previous: edit.deleted),
    };
    if (changes.isEmpty) {
      // An ordinary version click refreshes the live document as well as the
      // snapshot; a later edit can make the two distinct again.
      await select(target);
      return;
    }
    if (target != selected || preview == null || comparing) {
      final ready = select(target);
      final ticket = request;
      await ready;
      if (!mounted || ticket != request || preview == null) return;
    } else if (!showNarrowPreview) {
      setState(() => showNarrowPreview = true);
    }

    if (!showDiff && changes.any((block) => block.previous)) {
      final ticket = request;
      final compared = await compare(() => openSnapshot(target, activity));
      if (!mounted || request != ticket) return;
      if (compared) displayChanges(deleted: changes);
    }
    preview!.reveal(changes);
  }

  Widget snapshotTile(DocumentSnapshotMetaPB? target) {
    final item = target ?? currentMeta;
    final activity = editsFor(item);
    return SnapshotTimelineTile(
      key: ValueKey(target?.snapshotId ?? 'current-version'),
      edits: activity,
      time: date(item),
      fallback: target == null
          ? 'versionHistory.currentVersion'.tr()
          : versionLabel(target),
      legacyType: (id) =>
          current?.blocks[id]?.ty ??
          preview?.data.blocks[id]?.ty ??
          previous?.blocks[id]?.ty ??
          '',
      selected: target == selected,
      onTap: busy || loading ? null : () => openSnapshot(target, activity),
    );
  }

  Widget versionList(bool wide) {
    final count = versionDays.length;
    final snapshots = versionDays[timelineDay];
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
                    child: AFIconButton(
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
                              child: dayTile(timelineDay),
                            ),
                            Expanded(
                              child: ListView.builder(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                itemCount: snapshots!.length,
                                itemBuilder: (_, index) =>
                                    snapshotTile(snapshots[index]),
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
                            return Column(
                              children: [
                                dayTile(versionDays.keys.elementAt(index)),
                                if (index + 1 < count)
                                  Divider(height: 1, color: border),
                              ],
                            );
                          },
                        ),
        ),
      ],
    );
  }

  Widget closeButton() => AFIconButton(
        tooltip: 'versionHistory.close'.tr(),
        onPressed: busy ? null : () => Navigator.of(context).pop(),
        icon: Icon(
          Icons.close,
          size: 20,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .45),
        ),
      );

  Widget restoreButton() {
    final label =
        restoring ? 'versionHistory.restoring' : 'versionHistory.startRestore';
    return Tooltip(
      message: !editable ? 'versionHistory.locked'.tr() : '',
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
    final onChanged = !canCompare || comparing || busy || preview == null
        ? null
        : toggleDiff;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showDiff && difference != null) const _DiffLegend(),
        Tooltip(
          message: canCompare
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
                  AFIconButton(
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
                  diffToggle(),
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
                  diffToggle(),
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
              MediaQuery.textScalerOf(context).scale(614);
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
        builder: (context) => AFIconButton(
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
