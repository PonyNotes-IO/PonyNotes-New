import 'dart:async';

import 'package:appflowy/features/version_history/version_history_page.dart';
import 'package:appflowy/features/version_history/version_history_service.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/settings/rounded_dropdown.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-error/code.pbenum.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flowy_infra/size.dart';
import 'package:flowy_infra_ui/style_widget/text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class VersionHistoryIndexPage extends StatefulWidget {
  const VersionHistoryIndexPage({
    super.key,
    required this.workspaces,
    this.service,
  });

  final Map<String, String> workspaces;
  final VersionHistoryService? service;

  @override
  State<VersionHistoryIndexPage> createState() =>
      _VersionHistoryIndexPageState();
}

class _VersionHistoryIndexPageState extends State<VersionHistoryIndexPage> {
  late final service = widget.service ?? VersionHistoryService();
  late final workspaces = Map<String, String>.of(widget.workspaces);
  final items = <DocumentHistorySummaryPB>[];
  final scrollController = ScrollController();
  final searchController = TextEditingController();
  Timer? searchDelay;
  String get search => searchController.text;
  String workspace = '';
  String? error;
  int request = 0;
  bool loading = true;
  bool hasMore = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    searchDelay?.cancel();
    searchController.dispose();
    scrollController.dispose();
    super.dispose();
  }

  Future<void> load({bool more = false}) async {
    searchDelay?.cancel();
    final currentRequest = ++request;
    if (!more && scrollController.hasClients) {
      scrollController.jumpTo(0);
    }
    final after = more ? items.last : null;
    setState(() {
      loading = true;
      error = null;
      if (!more) {
        items.clear();
        hasMore = false;
      }
    });
    try {
      final page = await service.listDocuments(
        search: search,
        workspace: workspace,
        after: after,
      );
      if (!mounted || currentRequest != request) return;
      setState(() {
        final existing = items.map((item) => item.documentId).toSet();
        items.addAll(page.items.where((item) => existing.add(item.documentId)));
        hasMore = page.hasMore;
        for (final item in page.items) {
          workspaces.putIfAbsent(
            item.workspaceId,
            () => item.workspaceName.isEmpty
                ? 'versionHistory.sharedWorkspace'.tr()
                : item.workspaceName,
          );
        }
      });
    } catch (failure) {
      if (!mounted || currentRequest != request) return;
      setState(() {
        error = failure is FlowyError && failure.code == ErrorCode.NetworkError
            ? 'versionHistory.offline'.tr()
            : 'versionHistory.indexFailed'.tr();
      });
    } finally {
      if (mounted && currentRequest == request) setState(() => loading = false);
    }
  }

  void searchChanged() {
    searchDelay?.cancel();
    request++;
    setState(() {
      items.clear();
      error = null;
      loading = true;
      hasMore = false;
    });
    searchDelay = Timer(const Duration(milliseconds: 250), load);
  }

  Future<void> openDocument(DocumentHistorySummaryPB item) async {
    await VersionHistoryPage(
      workspaceId: item.workspaceId,
      view: ViewPB(
        id: item.documentId,
        name: item.name,
        layout: ViewLayoutPB.Document,
      ),
    ).open(context);
  }

  void clearSearch() {
    searchController.clear();
    load();
  }

  void close() => Navigator.of(context).pop();

  Color get secondary {
    final colors = Theme.of(context).colorScheme;
    return Color.alphaBlend(
      colors.onSurface.withValues(alpha: 0.75),
      colors.surface,
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 968),
                child: LayoutBuilder(builder: buildContent),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget buildContent(BuildContext context, BoxConstraints constraints) {
    final scale = (MediaQuery.textScalerOf(context).scale(14) / 14)
        .clamp(1, double.infinity);
    final wide = constraints.maxWidth >= 640 * scale;
    final dates = DateFormat.yMMMd(context.locale.toString()).add_jm();
    final inset = wide ? 24.0 : 16.0;
    final width = constraints.maxWidth - 2 * inset;
    final filters = buildFilters(width, wide);
    final pinFilters = constraints.maxHeight >= 360 * scale;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: Column(
        children: [
          buildHeader(wide),
          if (pinFilters) filters,
          Expanded(
            child: CustomScrollView(
              controller: scrollController,
              slivers: [
                if (!pinFilters) SliverToBoxAdapter(child: filters),
                if (items.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: buildStatus()),
                  )
                else ...[
                  if (wide) SliverToBoxAdapter(child: columnLabels()),
                  SliverList.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, index) =>
                        documentRow(items[index], dates, wide),
                  ),
                  if (hasMore) SliverToBoxAdapter(child: buildStatus()),
                  const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget buildHeader(bool wide) {
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: wide ? 24 : 8),
      child: Row(
        children: [
          Container(
            padding: EdgeInsets.all(wide ? 12 : 8),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.09),
              borderRadius: Corners.s12Border,
            ),
            child: Icon(Icons.history, color: accent, size: wide ? 26 : 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                'versionHistory.title'.tr(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: wide ? 24 : 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          AFIconButton(
            tooltip: 'versionHistory.close'.tr(),
            onPressed: close,
            icon: const Icon(Icons.close, size: 21),
          ),
        ],
      ),
    );
  }

  Widget buildFilters(double width, bool wide) {
    final theme = Theme.of(context);
    final border = OutlineInputBorder(
      borderRadius: Corners.s8Border,
      borderSide: BorderSide(color: theme.colorScheme.outline),
    );
    final style = theme.textTheme.bodyMedium
        ?.copyWith(fontSize: 15, fontWeight: FontWeight.w400);
    final searchField = FlowyTextField(
      autoFocus: false,
      controller: searchController,
      textStyle: style,
      textInputAction: TextInputAction.search,
      keyboardType: TextInputType.text,
      onChanged: (_) => searchChanged(),
      decoration: InputDecoration(
        hintText: 'versionHistory.searchDocuments'.tr(),
        hintStyle: style?.copyWith(color: secondary),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.5),
        ),
        prefixIcon: Icon(Icons.search, size: 20, color: secondary),
        suffixIcon: search.isEmpty
            ? null
            : AFIconButton(
                tooltip: LocaleKeys.commandPalette_clearSearchTooltip.tr(),
                onPressed: clearSearch,
                icon: const Icon(Icons.close, size: 18),
              ),
      ),
    );
    final options = {
      '': 'versionHistory.allWorkspaces'.tr(),
      for (final entry in workspaces.entries)
        if (entry.key.isNotEmpty) entry.key: entry.value,
    };
    final selector = DecoratedBox(
      decoration: BoxDecoration(
        border: Border.fromBorderSide(border.borderSide),
        borderRadius: border.borderRadius,
      ),
      child: DropdownButtonHideUnderline(
        child: roundedDropdownButton<String>(
          context: context,
          isExpanded: true,
          value: workspace,
          style: style,
          borderRadius: border.borderRadius,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          icon: Icon(Icons.keyboard_arrow_down, color: secondary, size: 20),
          items: [
            for (final entry in options.entries)
              DropdownMenuItem(
                value: entry.key,
                child: Tooltip(
                  message: entry.value,
                  child: Text(
                    entry.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
          onChanged: (value) {
            if (value == null || value == workspace) return;
            workspace = value;
            load();
          },
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          SizedBox(width: wide ? width - 224 - 12 : width, child: searchField),
          SizedBox(width: wide ? 224 : width, child: selector),
        ],
      ),
    );
  }

  Widget columnLabels() => Column(
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 40, 12),
            child: DefaultTextStyle.merge(
              style: TextStyle(
                fontSize: 13,
                color: secondary,
                fontWeight: FontWeight.w500,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(LocaleKeys.document_slashMenu_name_document.tr()),
                  Text('versionHistory.snapshotTime'.tr()),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
        ],
      );

  Widget documentRow(
    DocumentHistorySummaryPB item,
    DateFormat dates,
    bool wide,
  ) {
    final title =
        item.name.isEmpty ? 'versionHistory.untitled'.tr() : item.name;
    final location = [workspaces[item.workspaceId] ?? '', ...item.path]
        .where((part) => part.isNotEmpty)
        .join(' / ');
    final time = dates.format(
      DateTime.fromMillisecondsSinceEpoch(item.latestVersionAt.toInt()),
    );
    final snapshot =
        'versionHistory.latestVersion'.tr(namedArgs: {'time': time});
    final meta = TextStyle(color: secondary, fontSize: 14, height: 1.4);
    return Semantics(
      button: true,
      child: InkWell(
        key: ValueKey(item.documentId),
        borderRadius: Corners.s8Border,
        onTap: () => openDocument(item),
        child: Padding(
          padding:
              EdgeInsets.symmetric(horizontal: wide ? 12 : 4, vertical: 14),
          child: Row(
            children: [
              if (wide) ...[
                Icon(Icons.description_outlined, color: secondary, size: 22),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Tooltip(
                      message: title,
                      excludeFromSemantics: true,
                      child: Text(
                        title,
                        maxLines: wide ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          height: 1.4,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (location.isNotEmpty)
                      Tooltip(
                        message: location,
                        excludeFromSemantics: true,
                        child: Text(
                          location,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: meta,
                        ),
                      ),
                    if (!wide) Text(snapshot, style: meta),
                  ],
                ),
              ),
              if (wide) ...[
                const SizedBox(width: 24),
                Text(time, semanticsLabel: snapshot, style: meta),
              ],
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, size: 20, color: secondary),
            ],
          ),
        ),
      ),
    );
  }

  Widget buildStatus() {
    final colors = Theme.of(context).colorScheme;
    final filtered = search.trim().isNotEmpty;
    final more = items.isNotEmpty;
    final failed = error != null;
    final actionStyle = OutlinedButton.styleFrom(
      foregroundColor: colors.onSurface,
      minimumSize: const Size(0, 40),
      shape: const RoundedRectangleBorder(borderRadius: Corners.s8Border),
    );
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            if (loading) ...[
              SizedBox(
                width: 160,
                child: LinearProgressIndicator(
                  minHeight: 3,
                  backgroundColor: colors.onSurface.withValues(alpha: 0.12),
                ),
              ),
              Text(
                LocaleKeys.editor_loading.tr(),
                style: TextStyle(color: secondary),
              ),
            ] else ...[
              if (!more)
                Icon(
                  failed
                      ? Icons.error_outline
                      : filtered
                          ? Icons.search_off
                          : Icons.history,
                  size: 36,
                  color: secondary,
                ),
              if (failed || !more)
                Text(
                  error ??
                      (filtered
                              ? 'versionHistory.noMatchingDocuments'
                              : 'versionHistory.noHistoryDocuments')
                          .tr(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16),
                ),
              if (failed || more)
                OutlinedButton.icon(
                  style: actionStyle,
                  onPressed: () => load(more: more),
                  icon: Icon(
                    failed ? Icons.refresh : Icons.expand_more,
                    size: 18,
                  ),
                  label: Text(
                    (failed ? 'versionHistory.retry' : 'versionHistory.more')
                        .tr(),
                  ),
                )
              else if (filtered)
                OutlinedButton(
                  style: actionStyle,
                  onPressed: clearSearch,
                  child: Text(
                    LocaleKeys.commandPalette_clearSearchTooltip.tr(),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
