import 'package:appflowy/plugins/knowledge_base/knowledge_base_actions.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_add_menu.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_cubit.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_data_sources.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_document_detail.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_web_import_dialog.dart';
import 'package:appflowy/plugins/knowledge_graph/application/knowledge_graph_data.dart';
import 'package:appflowy/plugins/knowledge_graph/presentation/knowledge_graph_canvas.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

const knowledgeBaseMiddlePaneWidth = 300.0;

enum _Section {
  files,
  notes,
  folders,
  web,
  sources,
  wiki;

  static _Section forDocument(Map<String, dynamic> entry) {
    if (entry['is_note'] == true) return notes;
    return switch (entry['type']) {
      'folder' => folders,
      'url' => web,
      _ => files,
    };
  }

  bool get isSource => this == sources;

  String label(BuildContext context) => switch (this) {
        files => kbText(context, '文件名', 'Files'),
        notes => kbText(context, '笔记', 'Notes'),
        folders => kbText(context, '文件夹', 'Folders'),
        web => kbText(context, '网页', 'Web pages'),
        sources => kbText(context, '数据源', 'Data sources'),
        wiki => 'Wiki',
      };
}

enum _LibraryAction { files, wiki, graph, search, refresh, back }

TabBar knowledgeBaseTabs(
  BuildContext context, {
  required ValueChanged<int> onTap,
}) {
  final theme = AppFlowyTheme.of(context);
  final labelStyle = Theme.of(context).textTheme.labelMedium;
  return TabBar(
    dividerColor: Colors.transparent,
    indicatorSize: TabBarIndicatorSize.tab,
    indicatorPadding: const EdgeInsets.all(3),
    indicator: BoxDecoration(
      color: theme.fillColorScheme.themeSelect,
      borderRadius: BorderRadius.circular(6),
    ),
    splashBorderRadius: BorderRadius.circular(6),
    labelPadding: EdgeInsets.zero,
    labelColor: theme.textColorScheme.primary,
    unselectedLabelColor: theme.textColorScheme.secondary,
    labelStyle: labelStyle?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
    unselectedLabelStyle: labelStyle?.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w500,
    ),
    tabs: [
      for (final (icon, label) in [
        (Icons.description_outlined, kbText(context, '文件', 'Files')),
        (Icons.menu_book_outlined, 'Wiki'),
        (Icons.hub_outlined, kbText(context, '图谱', 'Graph')),
      ])
        Tab(
          height: 36,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15),
              const SizedBox(width: 5),
              Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
            ],
          ),
        ),
    ],
    onTap: onTap,
  );
}

class KnowledgeBaseSearchField extends StatefulWidget {
  const KnowledgeBaseSearchField({
    super.key,
    required this.hint,
    required this.onChanged,
    this.initialQuery = '',
    this.autofocus = false,
  });

  final String hint;
  final ValueChanged<String> onChanged;
  final String initialQuery;
  final bool autofocus;

  @override
  State<KnowledgeBaseSearchField> createState() =>
      _KnowledgeBaseSearchFieldState();
}

class _KnowledgeBaseSearchFieldState extends State<KnowledgeBaseSearchField> {
  late final _controller = TextEditingController(text: widget.initialQuery);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(7),
      borderSide: BorderSide(
        color: theme.iconColorScheme.tertiary.withValues(alpha: 0.35),
      ),
    );
    return TextField(
      controller: _controller,
      autofocus: widget.autofocus,
      onChanged: widget.onChanged,
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        hintText: widget.hint,
        hintStyle: TextStyle(color: theme.textColorScheme.secondary),
        prefixIcon: const Icon(Icons.search, size: 17),
        prefixIconConstraints: const BoxConstraints(minWidth: 34),
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        isDense: true,
        filled: true,
        fillColor: theme.surfaceColorScheme.primary,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: theme.borderColorScheme.themeThick),
        ),
        suffixIcon: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (_, value, __) => value.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: kbText(context, '清除搜索', 'Clear search'),
                  onPressed: () {
                    _controller.clear();
                    widget.onChanged('');
                  },
                  icon: const Icon(Icons.close, size: 16),
                ),
        ),
        suffixIconConstraints: const BoxConstraints(maxHeight: 32),
      ),
    );
  }
}

class KnowledgeBaseContents extends StatefulWidget {
  const KnowledgeBaseContents({
    super.key,
    required this.base,
    required this.onBack,
    required this.onRefreshBases,
    this.initialTab = 0,
  });

  final KnowledgeBase base;
  final VoidCallback onBack;
  final VoidCallback onRefreshBases;
  final int initialTab;

  @override
  State<KnowledgeBaseContents> createState() => _KnowledgeBaseContentsState();
}

class _KnowledgeBaseContentsState extends State<KnowledgeBaseContents> {
  Future<Map<String, dynamic>>? _files;
  Future<Map<String, dynamic>>? _sources;
  Future<Map<String, dynamic>>? _wiki;
  Future<Map<String, dynamic>>? _preview;
  Map<String, dynamic>? _selected;
  bool _isSource = false;
  bool _enablingWiki = false;
  late int _tab = widget.initialTab;
  bool _showSearch = false;
  String _query = '';
  final _collapsedSections = <_Section>{};
  Map<String, dynamic>? _graphSource;
  KnowledgeGraphData _graph = const KnowledgeGraphData();

  KnowledgeBaseService get _service =>
      context.read<KnowledgeBaseCubit>().service;

  ValueNotifier<String?> get _dataSourceBaseId =>
      context.read<KnowledgeBaseCubit>().dataSourceBaseId;

  Future<Map<String, dynamic>> _request(String action) =>
      _service.post(action, widget.base.target);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant KnowledgeBaseContents oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.base != widget.base) _load();
  }

  void _load() {
    _files = _tab == 0 ? _request('documents') : null;
    _sources = _tab == 0 ? _request('sources') : null;
    _wiki = _tab != 0 ? _request('wiki') : null;
    _selected = null;
    _preview = null;
  }

  Future<void> _importWebPage() async {
    final imported = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => KnowledgeBaseWebImportDialog(
        base: widget.base,
        service: _service,
      ),
    );
    if (imported == true && mounted) {
      setState(() {
        _files = _tab == 0 ? _request('documents') : null;
      });
    }
  }

  void _open(Map<String, dynamic> entry, {bool source = false}) {
    _dataSourceBaseId.value = null;
    setState(() {
      _selected = entry;
      _isSource = source;
      _preview = source
          ? null
          : _service.post(_tab == 0 ? 'document' : 'wiki_page', {
              ...widget.base.target,
              _tab == 0 ? 'document_id' : 'slug': entry['id'],
            });
    });
  }

  Future<void> _enableWiki() async {
    setState(() => _enablingWiki = true);
    try {
      await _request('wiki_enable');
      if (!mounted) return;
      setState(() {
        _wiki = _request('wiki');
        if (_tab == 0) _files = _request('documents');
      });
    } catch (error) {
      if (!mounted) return;
      final message = error is KnowledgeBaseException && error.status == 422
          ? kbText(
              context,
              '请先在知识库模型绑定中配置对话模型。',
              'Bind a chat model to this knowledge base first.',
            )
          : kbError(context, error);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } finally {
      if (mounted) setState(() => _enablingWiki = false);
    }
  }

  void _selectTab(int index) {
    if (index == _tab) return;
    _dataSourceBaseId.value = null;
    setState(() {
      _tab = index;
      _query = '';
      _selected = null;
      _preview = null;
      if (index == 0) {
        _files ??= _request('documents');
        _sources ??= _request('sources');
      } else {
        _wiki ??= _request('wiki');
      }
    });
  }

  void _onLibraryAction(_LibraryAction action) {
    switch (action) {
      case _LibraryAction.files:
        _selectTab(0);
      case _LibraryAction.wiki:
        _selectTab(1);
      case _LibraryAction.graph:
        _selectTab(2);
      case _LibraryAction.search:
        setState(() {
          _showSearch = !_showSearch;
          _query = '';
        });
      case _LibraryAction.refresh:
        setState(_load);
        widget.onRefreshBases();
      case _LibraryAction.back:
        widget.onBack();
    }
  }

  Widget _libraryHeader() {
    final theme = AppFlowyTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: PopupMenuButton<_LibraryAction>(
                tooltip: kbText(context, '知识库操作', 'Library actions'),
                position: PopupMenuPosition.under,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                onSelected: _onLibraryAction,
                itemBuilder: (context) => [
                  for (final (action, icon, label, tab) in [
                    (
                      _LibraryAction.files,
                      Icons.description_outlined,
                      kbText(context, '文件', 'Files'),
                      0,
                    ),
                    (_LibraryAction.wiki, Icons.menu_book_outlined, 'Wiki', 1),
                    (
                      _LibraryAction.graph,
                      Icons.hub_outlined,
                      kbText(context, '图谱', 'Graph'),
                      2,
                    ),
                    (
                      _LibraryAction.search,
                      Icons.search,
                      _showSearch
                          ? kbText(context, '收起搜索', 'Hide search')
                          : kbText(context, '搜索当前知识库', 'Search this library'),
                      null,
                    ),
                    (
                      _LibraryAction.refresh,
                      Icons.refresh,
                      kbText(context, '刷新', 'Refresh'),
                      null,
                    ),
                    (
                      _LibraryAction.back,
                      Icons.chevron_left,
                      kbText(context, '返回知识库列表', 'Back to knowledge bases'),
                      null,
                    ),
                  ])
                    PopupMenuItem(
                      value: action,
                      height: 36,
                      child: Row(
                        children: [
                          Icon(tab == _tab ? Icons.check : icon, size: 16),
                          const SizedBox(width: 10),
                          Text(label),
                        ],
                      ),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.base.icon != null) ...[
                        KnowledgeBaseIcon(
                          base: widget.base,
                          fallback: Icons.auto_stories_outlined,
                          size: 16,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          widget.base.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: theme.textColorScheme.primary,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 36,
            child: KnowledgeBaseAddMenu(
              canManage: widget.base.canManage,
              iconColor: theme.iconColorScheme.tertiary,
              onImportWebPage: _importWebPage,
              onLinkDataSource: () => _dataSourceBaseId.value = widget.base.id,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Row(
          children: [
            SizedBox(
              key: const ValueKey('knowledge-base-middle-pane'),
              width: knowledgeBaseMiddlePaneWidth,
              child: Material(
                color: AppFlowyTheme.of(context).surfaceColorScheme.layer01,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _libraryHeader(),
                    if (_showSearch)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: KnowledgeBaseSearchField(
                          key: ValueKey(_tab),
                          autofocus: true,
                          onChanged: (value) => setState(() {
                            final query = value.trim().toLowerCase();
                            if (_query.isEmpty && query.isNotEmpty) {
                              _collapsedSections.clear();
                            }
                            _query = query;
                          }),
                          hint: kbText(
                            context,
                            '搜索当前知识库',
                            'Search within this library',
                          ),
                        ),
                      ),
                    Expanded(
                      child: FutureBuilder<Map<String, dynamic>>(
                        future: _sources,
                        builder: (_, sources) => _navigation(sources),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: ValueListenableBuilder<String?>(
                valueListenable: _dataSourceBaseId,
                builder: (_, baseId, __) => baseId == widget.base.id
                    ? KnowledgeBaseDataSources(
                        base: widget.base,
                        service: _service,
                        onChanged: () => setState(() {
                          _sources = _request('sources');
                          if (_tab == 0) _files = _request('documents');
                        }),
                        onClose: () => _dataSourceBaseId.value = null,
                      )
                    : _selected != null
                        ? _detail()
                        : _tab == 0
                            ? _notice(
                                kbText(
                                  context,
                                  '选择左侧条目以查看内容。',
                                  'Select an item to view its content.',
                                ),
                              )
                            : _wikiView(),
              ),
            ),
          ],
        ),
      );

  Widget _navigation(AsyncSnapshot<Map<String, dynamic>> sources) =>
      FutureBuilder<Map<String, dynamic>>(
        future: _tab == 0 ? _files : _wiki,
        builder: (context, snapshot) {
          final field = _tab == 0 ? 'documents' : 'pages';
          final entries = (snapshot.data?[field] as List? ?? [])
              .cast<Map<String, dynamic>>();
          final documents = <_Section, List<Map<String, dynamic>>>{};
          if (_tab == 0) {
            for (final entry in entries) {
              (documents[_Section.forDocument(entry)] ??= []).add(entry);
            }
          }
          final connectedSources = (sources.data?['sources'] as List? ?? [])
              .cast<Map<String, dynamic>>();
          return CustomScrollView(
            key: ValueKey(_tab),
            slivers: [
              _section(
                section: _tab == 0 ? _Section.files : _Section.wiki,
                entries: _tab == 0 ? documents[_Section.files] ?? [] : entries,
                snapshot: snapshot,
                empty: _tab == 0
                    ? kbText(context, '暂无可访问的文件', 'No accessible files')
                    : kbText(context, '暂无 Wiki 页面', 'No Wiki pages'),
                retry: () => setState(() {
                  if (_tab == 0) {
                    _files = _request('documents');
                  } else {
                    _wiki = _request('wiki');
                  }
                }),
              ),
              if (_tab == 0) ...[
                for (final section in [
                  _Section.notes,
                  _Section.folders,
                  _Section.web,
                ])
                  if (documents[section] case final entries?)
                    _section(
                      section: section,
                      entries: entries,
                      snapshot: snapshot,
                    ),
                _section(
                  section: _Section.sources,
                  entries: connectedSources,
                  snapshot: sources,
                  empty: kbText(
                    context,
                    '暂无已连接的数据源',
                    'No connected data sources',
                  ),
                  retry: () => setState(() {
                    _sources = _request('sources');
                  }),
                ),
              ],
            ],
          );
        },
      );

  Widget _section({
    required _Section section,
    required Iterable<Map<String, dynamic>> entries,
    required AsyncSnapshot<Map<String, dynamic>> snapshot,
    String? empty,
    VoidCallback? retry,
  }) {
    final theme = AppFlowyTheme.of(context);
    final expanded = !_collapsedSections.contains(section);
    final filtered = entries.where((entry) {
      final name = entry[section.isSource ? 'name' : 'title'] as String;
      return name.toLowerCase().contains(_query);
    }).toList();
    final Widget? note;
    if (snapshot.connectionState != ConnectionState.done) {
      note = const LinearProgressIndicator(minHeight: 2);
    } else if (snapshot.hasError && retry != null) {
      note = _listError(snapshot.error, retry);
    } else if (snapshot.data?['status'] == 'awaiting_sync') {
      note = _hint(kbText(context, '等待知识库同步', 'Awaiting sync'));
    } else if (filtered.isEmpty && (_query.isNotEmpty || empty != null)) {
      note = _hint(
        _query.isEmpty ? empty! : kbText(context, '无匹配内容', 'No matches'),
      );
    } else {
      note = null;
    }
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(12, 0, 8, 14),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Semantics(
              expanded: expanded,
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => setState(() {
                  if (expanded) {
                    _collapsedSections.add(section);
                  } else {
                    _collapsedSections.remove(section);
                  }
                }),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 5, 8, 3),
                  child: Row(
                    children: [
                      Text(
                        section.label(context),
                        style: TextStyle(
                          color: theme.textColorScheme.secondary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 3),
                      Icon(
                        expanded ? Icons.expand_more : Icons.chevron_right,
                        color: theme.iconColorScheme.tertiary,
                        size: 16,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (expanded) ...[
            if (note != null) SliverToBoxAdapter(child: note),
            SliverList.builder(
              itemCount: filtered.length,
              itemBuilder: (_, index) => _entry(filtered[index], section),
            ),
          ],
        ],
      ),
    );
  }

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.all(8),
        child: Text(text, style: const TextStyle(fontSize: 12)),
      );

  Widget _listError(Object? error, VoidCallback retry) => Column(
        children: [
          _hint(kbError(context, error)),
          TextButton(
            onPressed: retry,
            child: Text(kbText(context, '重试', 'Retry')),
          ),
        ],
      );

  String _status(String? status) => switch (status) {
        'completed' ||
        'success' ||
        'ready' ||
        'active' ||
        'published' =>
          kbText(context, '已完成', 'Ready'),
        'pending' || 'queued' => kbText(context, '等待中', 'Pending'),
        'processing' ||
        'running' ||
        'syncing' =>
          kbText(context, '处理中', 'Processing'),
        'failed' || 'error' => kbText(context, '失败', 'Failed'),
        'disabled' ||
        'inactive' ||
        'paused' =>
          kbText(context, '已暂停', 'Paused'),
        _ => status ?? '',
      };

  Widget _entry(Map<String, dynamic> entry, _Section section) {
    final theme = AppFlowyTheme.of(context);
    final source = section.isSource;
    final selected = _selected?['id'] == entry['id'] && _isSource == source;
    final name = (source ? entry['name'] : entry['title']) as String;
    final status = _status(entry['status'] as String?);
    String? fileType;
    if (section == _Section.files) {
      final declaredType = (entry['file_type'] as String?)?.trim() ?? '';
      fileType = declaredType.isNotEmpty
          ? declaredType
          : RegExp(r'\.([a-zA-Z][a-zA-Z0-9]{0,7})$').firstMatch(name)?.group(1);
    }
    final label = status.isEmpty || status == kbText(context, '已完成', 'Ready')
        ? fileType?.toUpperCase() ?? ''
        : status;
    final accent = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFF825E)
        : const Color(0xFFE34B25);
    final provider = switch (entry['type']) {
      'feishu' || 'feishu_drive' => 'feishu',
      'notion' => 'notion',
      'gitlab' => 'gitlab',
      'yuque' => 'yuque',
      _ => null,
    };
    return Tooltip(
      message: name,
      child: ListTile(
        dense: true,
        selected: selected,
        selectedTileColor: theme.fillColorScheme.contentVisible,
        hoverColor: theme.fillColorScheme.contentHover,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        contentPadding: const EdgeInsetsDirectional.fromSTEB(10, 0, 4, 0),
        minTileHeight: 30,
        minVerticalPadding: 3,
        minLeadingWidth: 0,
        horizontalTitleGap: 9,
        leading: source && provider != null
            ? Image.asset(
                'assets/images/icons/sync_$provider.png',
                width: 20,
                height: 20,
              )
            : Icon(
                switch (section) {
                  _Section.files => Icons.description_outlined,
                  _Section.notes => Icons.note_outlined,
                  _Section.folders => Icons.folder_outlined,
                  _Section.web => Icons.integration_instructions_outlined,
                  _Section.sources => Icons.hub_outlined,
                  _Section.wiki => Icons.article_outlined,
                },
                size: 20,
                color: selected ? accent : theme.iconColorScheme.tertiary,
              ),
        title: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? accent : theme.textColorScheme.primary,
            fontSize: 16,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
        trailing: label.isEmpty
            ? null
            : ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 82),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: theme.textColorScheme.secondary,
                    fontSize: 13,
                  ),
                ),
              ),
        onTap: () => _open(entry, source: source),
      ),
    );
  }

  void _closeDetail() => setState(() {
        _selected = null;
        _preview = null;
      });

  Widget _detail() {
    final entry = _selected!;
    if (_tab == 0 && !_isSource) {
      return KnowledgeBaseDocumentDetail(
        key: ValueKey(entry['id']),
        entry: entry,
        preview: _preview,
        onBack: _closeDetail,
        onRefresh: () => _open(entry),
        loadChunks: (page) => _service.post('document', {
          ...widget.base.target,
          'document_id': entry['id'],
          'chunks_page': page,
        }),
      );
    }
    return _otherDetail();
  }

  Widget _otherDetail() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 24, 12),
            child: Row(
              children: [
                IconButton(
                  tooltip: kbText(context, '返回', 'Back'),
                  onPressed: _closeDetail,
                  icon: const Icon(Icons.arrow_back, size: 20),
                ),
                Expanded(
                  child: Text(
                    (_isSource ? _selected!['name'] : _selected!['title'])
                        as String,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _isSource
                ? ListView(
                    padding: const EdgeInsets.all(28),
                    children: [
                      _hint(
                        '${kbText(context, '类型', 'Type')}：${_selected!['type'] ?? ''}',
                      ),
                      _hint(
                        '${kbText(context, '状态', 'Status')}：${_status(_selected!['status'] as String?)}',
                      ),
                      _hint(
                        '${kbText(context, '已同步条目', 'Synced items')}：${_selected!['total_items_synced'] ?? 0}',
                      ),
                      _hint(
                        '${kbText(context, '最近同步', 'Last sync')}：${_selected!['last_sync_at'] ?? kbText(context, '尚未同步', 'Never synced')}',
                      ),
                    ],
                  )
                : FutureBuilder<Map<String, dynamic>>(
                    future: _preview,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snapshot.hasError) {
                        return _notice(
                          kbError(context, snapshot.error),
                          retry: () => _open(_selected!),
                        );
                      }
                      if (snapshot.data?['status'] == 'awaiting_sync') {
                        return _notice(
                          kbText(context, '等待知识库同步', 'Awaiting sync'),
                        );
                      }
                      final content =
                          snapshot.data?['content'] as String? ?? '';
                      if (content.isEmpty) {
                        return _notice(
                          kbText(
                            context,
                            '此条目暂无文本预览。',
                            'No text preview is available for this item.',
                          ),
                        );
                      }
                      return SingleChildScrollView(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(
                              content,
                              style: const TextStyle(fontSize: 15, height: 1.7),
                            ),
                            if (snapshot.data?['truncated'] == true)
                              _hint(
                                kbText(
                                  context,
                                  '预览内容较长，已截取前半部分。',
                                  'This preview has been shortened.',
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      );

  Widget _wikiView() => FutureBuilder<Map<String, dynamic>>(
        future: _wiki,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _notice(
              kbError(context, snapshot.error),
              retry: () => setState(() {
                _wiki = _request('wiki');
              }),
            );
          }
          final pages = (snapshot.data?['pages'] as List? ?? [])
              .cast<Map<String, dynamic>>();
          if (_tab == 1 || pages.isEmpty) {
            final status = snapshot.data?['status'];
            if (status == 'awaiting_sync') {
              return _notice(kbText(context, '等待知识库同步', 'Awaiting sync'));
            }
            if (widget.base.canManage && status == 'wiki_setup') {
              return _notice(
                kbText(
                  context,
                  '开启后，已解析的资料会重新索引，新资料会自动生成 Wiki 页面和关系图谱。',
                  'Enable to reindex existing documents and automatically generate Wiki pages and links from new documents.',
                ),
                footer: TextButton(
                  onPressed: _enablingWiki ? null : _enableWiki,
                  child: Text(
                    _enablingWiki
                        ? kbText(context, '正在开启…', 'Enabling…')
                        : kbText(context, '开启自动 Wiki', 'Enable automatic Wiki'),
                  ),
                ),
              );
            }
            if (widget.base.canManage && status == 'wiki_model_required') {
              return _notice(
                kbText(
                  context,
                  '请先在知识库模型绑定中配置对话模型，再开启自动 Wiki。',
                  'Bind a chat model to this knowledge base to enable automatic Wiki.',
                ),
              );
            }
            if (pages.isEmpty &&
                (status == 'wiki_setup' || status == 'wiki_model_required')) {
              return _notice(
                kbText(
                  context,
                  '请联系知识库管理员开启自动 Wiki。',
                  'Ask the knowledge base manager to enable automatic Wiki.',
                ),
              );
            }
            return _notice(
              pages.isNotEmpty
                  ? kbText(
                      context,
                      '选择左侧 Wiki 页面以查看内容。',
                      'Select a Wiki page to read it.',
                    )
                  : _tab == 2
                      ? kbText(context, '暂无 Wiki 关系图谱。', 'No Wiki graph yet.')
                      : kbText(
                          context,
                          '暂无 Wiki 页面。资料生成完成后，点击刷新查看。',
                          'No Wiki pages yet. Refresh after generation finishes.',
                        ),
            );
          }
          if (!identical(_graphSource, snapshot.data)) {
            _graphSource = snapshot.data;
            _graph = KnowledgeGraphData(
              nodes: [
                for (final page in pages)
                  GraphNode(
                    id: page['id'] as String,
                    label: page['title'] as String,
                    view: ViewPB(
                      id: page['id'] as String,
                      name: page['title'] as String,
                    ),
                  ),
              ],
              edges: [
                for (final page in pages)
                  for (final target in page['out_links'] as List? ?? [])
                    GraphEdge(
                      page['id'] as String,
                      target as String,
                      GraphEdgeKind.reference,
                    ),
              ],
            );
          }
          return KnowledgeGraphCanvas(
            data: _graph.filtered(query: _query),
            showLabels: true,
            onOpen: (node) =>
                _open(pages.firstWhere((page) => page['id'] == node.id)),
          );
        },
      );

  Widget _notice(
    String text, {
    VoidCallback? retry,
    Widget? footer,
  }) =>
      Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.menu_book_outlined,
                size: 32,
                color: Colors.grey,
              ),
              const SizedBox(height: 12),
              Text(text, textAlign: TextAlign.center),
              if (footer != null) footer,
              if (retry != null)
                TextButton(
                  onPressed: retry,
                  child: Text(kbText(context, '重试', 'Retry')),
                ),
            ],
          ),
        ),
      );
}
