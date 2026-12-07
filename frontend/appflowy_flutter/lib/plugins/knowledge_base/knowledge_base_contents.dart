import 'dart:async';

import 'package:appflowy/features/ai_internal/application/knowledge_model_service.dart';
import 'package:appflowy/features/ai_internal/presentation/knowledge_model_bindings.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_actions.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_add_menu.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_cubit.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_data_sources.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_document_detail.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_gallery.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_web_import_dialog.dart';
import 'package:appflowy/plugins/knowledge_graph/application/knowledge_graph_data.dart';
import 'package:appflowy/plugins/knowledge_graph/presentation/knowledge_graph_canvas.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

const knowledgeBaseMiddlePaneWidth = 270.0;

enum _Section {
  files,
  notes,
  folders,
  web,
  sources;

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
      };
}

enum KnowledgeBaseTab {
  documents(Icons.description_outlined),
  wiki(Icons.menu_book_outlined),
  graph(Icons.hub_outlined),
  gallery(Icons.collections_outlined);

  const KnowledgeBaseTab(this.icon);
  final IconData icon;

  String label(BuildContext context) => switch (this) {
        documents => kbText(context, '文档', 'Documents'),
        wiki => 'Wiki',
        graph => kbText(context, '图谱', 'Graph'),
        gallery => kbText(context, '画廊', 'Gallery'),
      };
}

enum _LibraryAction { search, refresh, visibility, models, sources, back }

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
    final style = KnowledgeBaseStyle.of(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide(color: style.border),
    );
    return TextField(
      controller: _controller,
      autofocus: widget.autofocus,
      onChanged: widget.onChanged,
      style: style.label.copyWith(color: style.primary),
      decoration: InputDecoration(
        hintText: widget.hint,
        hintStyle: style.label,
        prefixIcon: Icon(Icons.search, size: 18, color: style.secondary),
        prefixIconConstraints: const BoxConstraints(minWidth: 36),
        contentPadding: const EdgeInsets.symmetric(vertical: 9),
        isDense: true,
        filled: true,
        fillColor: style.surface,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: style.accent),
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
  });

  final KnowledgeBase base;
  final VoidCallback onBack;
  final VoidCallback onRefreshBases;

  @override
  State<KnowledgeBaseContents> createState() => _KnowledgeBaseContentsState();
}

class _KnowledgeBaseContentsState extends State<KnowledgeBaseContents> {
  Future<Map<String, dynamic>>? _files;
  Timer? _documentsPoll;
  Future<Map<String, dynamic>>? _sources;
  Future<Map<String, dynamic>>? _wiki;
  Future<Map<String, dynamic>>? _preview;
  Future<Map<String, dynamic>>? _wikiPreview;
  Map<String, dynamic>? _selected;
  Map<String, dynamic>? _wikiPage;
  bool _isSource = false;
  bool _enablingWiki = false;
  final _summaryRequests = <(String, String, String)>{};
  final _fileTabs = <String, KnowledgeBaseTab>{};
  final _hiddenFileProperties = <String>{};
  bool _showSearch = false;
  String _query = '';
  final _collapsedSections = <_Section>{};
  Map<String, dynamic>? _graphSource;
  KnowledgeGraphData _graph = const KnowledgeGraphData();

  String? get _documentId => _isSource ? null : _selected?['id'] as String?;
  KnowledgeBaseTab get _tab =>
      _fileTabs[_documentId] ?? KnowledgeBaseTab.documents;

  KnowledgeBaseService get _service =>
      context.read<KnowledgeBaseCubit>().service;

  late final _documentChanges =
      context.read<KnowledgeBaseCubit>().documentChanges;

  ValueNotifier<String?> get _dataSourceBaseId =>
      context.read<KnowledgeBaseCubit>().dataSourceBaseId;

  Future<Map<String, dynamic>> _request(String action) =>
      _service.post(action, widget.base.target);

  @override
  void initState() {
    super.initState();
    _documentChanges.addListener(_onDocumentsChanged);
    _load();
  }

  @override
  void dispose() {
    _documentsPoll?.cancel();
    _documentChanges.removeListener(_onDocumentsChanged);
    super.dispose();
  }

  void _onDocumentsChanged() {
    if (_documentChanges.value?.$1 == widget.base.id) {
      setState(_loadDocuments);
    }
  }

  void _loadDocuments() {
    _documentsPoll?.cancel();
    final request = _files = _request('documents');
    request.then((data) {
      if (!mounted || request != _files) return;
      _documentsUpdated(
        (data['documents'] as List? ?? const []).cast<Map<String, dynamic>>(),
      );
    }).ignore(); // The list's FutureBuilder displays request errors.
  }

  void _documentsUpdated(List<Map<String, dynamic>> entries) {
    final id = _documentId;
    if (id != null) {
      final entry = entries.firstWhereOrNull((entry) => entry['id'] == id);
      if (entry == null) {
        setState(_clearSelection);
      } else if (!mapEquals(entry, _selected)) {
        final statusChanged = entry['status'] != _selected?['status'] ||
            entry['summary_status'] != _selected?['summary_status'];
        setState(() {
          _selected = entry;
          if (statusChanged && _preview != null) {
            _preview = _document(id)..ignore();
          }
        });
      }
    }
    final pending = {
      for (final entry in entries)
        if (const {'pending', 'queued', 'processing', 'finalizing'}
                .contains(entry['status']) ||
            const {'pending', 'processing'}.contains(entry['summary_status']))
          entry['id'] as String,
    };
    if (pending.isEmpty) return;
    _documentsPoll = Timer(
      const Duration(seconds: 3),
      () => _pollDocuments(entries, pending),
    );
  }

  Future<void> _pollDocuments(
    List<Map<String, dynamic>> entries,
    Set<String> pending,
  ) async {
    final current = _files;
    final updates = <String, Map<String, dynamic>>{};
    try {
      for (final ids in pending.slices(100)) {
        final data = await _service.post('documents', {
          ...widget.base.target,
          'document_ids': ids,
        });
        if (!mounted || current != _files) return;
        if (data['status'] == 'awaiting_sync') {
          setState(_load);
          return;
        }
        for (final entry
            in (data['documents'] as List).cast<Map<String, dynamic>>()) {
          final id = entry['id'] as String;
          if (ids.contains(id)) updates[id] = entry;
        }
      }
    } catch (error) {
      if (!mounted || current != _files) return;
      if (error is KnowledgeBaseException &&
          const {401, 403, 404}.contains(error.status)) {
        setState(_load);
      } else {
        _documentsUpdated(entries);
      }
      return;
    }
    final merged = <Map<String, dynamic>>[
      for (final entry in entries)
        if (!pending.contains(entry['id']) ||
            mapEquals(entry, updates[entry['id']]))
          entry
        else if (updates[entry['id']] case final updated?)
          updated,
    ];
    if (!listEquals(entries, merged)) {
      setState(() {
        _files = SynchronousFuture({'documents': merged});
      });
    }
    _documentsUpdated(merged);
  }

  @override
  void didUpdateWidget(covariant KnowledgeBaseContents oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedBase = oldWidget.base.id != widget.base.id ||
        oldWidget.base.workspaceId != widget.base.workspaceId;
    if (changedBase) {
      _fileTabs.clear();
      _hiddenFileProperties.clear();
    }
    if (changedBase ||
        oldWidget.base.ready != widget.base.ready ||
        oldWidget.base.canManage != widget.base.canManage) {
      _load();
    }
  }

  void _load() {
    _loadDocuments();
    _sources = _request('sources');
    _clearSelection();
  }

  void _clearSelection() {
    _selected = null;
    _preview = null;
    _wiki = null;
    _wikiPage = null;
    _wikiPreview = null;
    _graphSource = null;
    _graph = const KnowledgeGraphData();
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
      setState(_loadDocuments);
    }
  }

  Future<void> _addContent(
    KnowledgeBaseAddition addition, {
    String? documentId,
  }) async {
    final base = widget.base;
    final changed = await showKnowledgeBaseAddition(
      context,
      base,
      _service,
      addition,
      documentId: documentId,
    );
    if (changed != true || !mounted) return;
    if (base.id == widget.base.id &&
        documentId != null &&
        _documentId == documentId) {
      setState(() {
        _preview = _document(documentId);
        _wiki = null;
        _wikiPage = null;
        _wikiPreview = null;
        _graphSource = null;
        _graph = const KnowledgeGraphData();
      });
    }
    context.read<KnowledgeBaseCubit>().refreshDocuments(base.id);
  }

  void _open(Map<String, dynamic> entry, {bool source = false}) {
    _dataSourceBaseId.value = null;
    if (_selected?['id'] == entry['id'] && _isSource == source) return;
    setState(() {
      _clearSelection();
      _selected = entry;
      _isSource = source;
      _loadFileView();
    });
  }

  void _loadFileView() {
    final id = _documentId;
    if (id == null) return;
    switch (_tab) {
      case KnowledgeBaseTab.documents:
        _preview ??= _document(id);
      case KnowledgeBaseTab.wiki || KnowledgeBaseTab.graph:
        _loadWiki();
      case KnowledgeBaseTab.gallery:
        break;
    }
  }

  Future<Map<String, dynamic>> _document(String id, {int? page}) =>
      _service.post('document', {
        ...widget.base.target,
        'document_id': id,
        if (page != null) 'chunks_page': page,
      });

  Future<void> _generateSummary(String id) async {
    final base = widget.base;
    final key = (base.workspaceId, base.id, id);
    if (!_summaryRequests.add(key)) return;
    setState(() {});
    try {
      await _service.fileView('regenerate_summary', base, id);
      if (!mounted ||
          base.id != widget.base.id ||
          base.workspaceId != widget.base.workspaceId) {
        return;
      }
      setState(() {
        _loadDocuments();
        if (_documentId == id) _preview = _document(id)..ignore();
      });
    } catch (error) {
      if (!mounted ||
          key != (widget.base.workspaceId, widget.base.id, _documentId)) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(kbError(context, error))),
      );
    } finally {
      if (mounted) setState(() => _summaryRequests.remove(key));
    }
  }

  void _loadWiki({bool refresh = false}) {
    final id = _documentId;
    if (id == null) return;
    if (refresh) _wiki = null;
    final wiki = _wiki ??= _service.fileView('wiki', widget.base, id);
    if (_tab != KnowledgeBaseTab.wiki || _wikiPage != null) return;

    wiki.then<void>(
      (data) {
        if (!mounted ||
            _wiki != wiki ||
            _tab != KnowledgeBaseTab.wiki ||
            _wikiPage != null) {
          return;
        }
        if (data['pages'] case [final Map<String, dynamic> page, ...]) {
          _openWikiPage(page);
        }
      },
      onError: (Object _) {
        // The Wiki view displays the list error and its retry action.
      },
    );
  }

  Future<void> _enableWiki() async {
    setState(() => _enablingWiki = true);
    try {
      await _request('wiki_enable');
      if (!mounted) return;
      setState(() {
        _wiki = null;
        _loadFileView();
        _loadDocuments();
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

  void _selectTab(KnowledgeBaseTab tab) {
    final id = _documentId;
    if (id == null) return;
    _dataSourceBaseId.value = null;
    if (tab == _tab) return;
    setState(() {
      _fileTabs[id] = tab;
      _loadFileView();
    });
  }

  Future<void> _onLibraryAction(_LibraryAction action) async {
    switch (action) {
      case _LibraryAction.search:
        setState(() {
          _showSearch = !_showSearch;
          _query = '';
        });
      case _LibraryAction.refresh:
        setState(_load);
        widget.onRefreshBases();
      case _LibraryAction.visibility:
        final saved = await showKnowledgeBaseVisibility(
          context,
          widget.base,
          _service,
        );
        if (saved && mounted) widget.onRefreshBases();
      case _LibraryAction.models:
        await _showModels();
      case _LibraryAction.sources:
        _dataSourceBaseId.value = widget.base.id;
      case _LibraryAction.back:
        widget.onBack();
    }
  }

  Widget _libraryHeader() {
    final style = KnowledgeBaseStyle.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 6),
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
                  for (final (action, icon, label) in [
                    (
                      _LibraryAction.search,
                      Icons.search,
                      _showSearch
                          ? kbText(context, '收起搜索', 'Hide search')
                          : kbText(context, '搜索当前知识库', 'Search this library'),
                    ),
                    (
                      _LibraryAction.refresh,
                      Icons.refresh,
                      kbText(context, '刷新', 'Refresh'),
                    ),
                    if (widget.base.canManage) ...[
                      (
                        _LibraryAction.visibility,
                        Icons.visibility_outlined,
                        kbText(context, '可见性', 'Visibility'),
                      ),
                      (
                        _LibraryAction.models,
                        Icons.tune,
                        kbText(context, '模型绑定', 'Model bindings'),
                      ),
                      (
                        _LibraryAction.sources,
                        Icons.storage_outlined,
                        kbText(context, '数据源管理', 'Manage data sources'),
                      ),
                    ],
                    (
                      _LibraryAction.back,
                      Icons.chevron_left,
                      kbText(context, '返回知识库列表', 'Back to knowledge bases'),
                    ),
                  ])
                    PopupMenuItem(
                      value: action,
                      enabled: widget.base.ready ||
                          (action != _LibraryAction.models &&
                              action != _LibraryAction.sources),
                      height: 36,
                      child: Row(
                        children: [
                          Icon(icon, size: 16, color: style.secondary),
                          const SizedBox(width: 10),
                          Text(
                            label,
                            style: style.label.copyWith(color: style.primary),
                          ),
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
                          style: style.title,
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
              canAddContent: widget.base.canWrite && widget.base.ready,
              onAddContent: _addContent,
              iconColor: style.muted,
              onImportWebPage: _importWebPage,
              onLinkDataSource: () => _dataSourceBaseId.value = widget.base.id,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showModels() async {
    final service = KnowledgeModelService(_service, widget.base.workspaceId);
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: KnowledgeModelBindings.forBase(
            base: widget.base,
            service: service,
            onBack: () => Navigator.pop(dialogContext),
            onSaved: () => Navigator.pop(dialogContext, true),
          ),
        ),
      ),
    );
    if (saved == true && mounted) {
      setState(() {
        _wiki = null;
        _loadFileView();
      });
    }
  }

  Widget _toolbar() {
    final documentId = _documentId;
    final style = KnowledgeBaseStyle.of(context);
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final toolbarWidth = chinese ? 398.0 : 450.0;
    final radius = BorderRadius.circular(10);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(30, 16, 16, 0),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: toolbarWidth),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < toolbarWidth;
              return Row(
                children: [
                  Expanded(
                    child: Material(
                      color: style.fill,
                      borderRadius: radius,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Row(
                          children: [
                            for (final tab in KnowledgeBaseTab.values)
                              Expanded(
                                flex: !chinese &&
                                        tab == KnowledgeBaseTab.documents
                                    ? 5
                                    : 4,
                                child: Tooltip(
                                  message: tab.label(context),
                                  child: Semantics(
                                    button: true,
                                    selected: documentId != null && tab == _tab,
                                    child: Material(
                                      color: documentId != null && tab == _tab
                                          ? style.surface
                                          : Colors.transparent,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(6),
                                        side: documentId != null && tab == _tab
                                            ? BorderSide(
                                                color: style.border,
                                                width: 0.5,
                                              )
                                            : BorderSide.none,
                                      ),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(6),
                                        onTap: documentId == null
                                            ? null
                                            : () => _selectTab(tab),
                                        child: SizedBox(
                                          height: 34,
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                tab.icon,
                                                size: 18,
                                                color: documentId == null
                                                    ? style.muted
                                                    : tab == _tab
                                                        ? style.accent
                                                        : style.secondary,
                                              ),
                                              if (!compact) ...[
                                                const SizedBox(width: 6),
                                                Flexible(
                                                  child: Text(
                                                    tab.label(context),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: style.body.copyWith(
                                                      color: documentId == null
                                                          ? style.muted
                                                          : tab == _tab
                                                              ? style.accent
                                                              : style.secondary,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox.square(
                    dimension: 42,
                    child: Material(
                      color: style.fill,
                      borderRadius: radius,
                      child: PopupMenuButton<bool>(
                        tooltip: kbText(context, '文件设置', 'File settings'),
                        enabled: documentId != null,
                        padding: EdgeInsets.zero,
                        position: PopupMenuPosition.under,
                        icon: Icon(
                          Icons.settings_outlined,
                          size: 19,
                          color: documentId == null
                              ? style.muted
                              : style.secondary,
                        ),
                        onSelected: (showProperties) {
                          if (documentId == null || documentId != _documentId) {
                            return;
                          }
                          setState(() {
                            if (showProperties) {
                              _hiddenFileProperties.remove(documentId);
                            } else {
                              _hiddenFileProperties.add(documentId);
                            }
                          });
                        },
                        itemBuilder: (context) {
                          final visible =
                              !_hiddenFileProperties.contains(documentId);
                          return [
                            CheckedPopupMenuItem(
                              value: !visible,
                              checked: visible,
                              child: Text(
                                kbText(
                                  context,
                                  '显示文件属性',
                                  'Show file properties',
                                ),
                              ),
                            ),
                          ];
                        },
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Material(
        color: homeContentBackgroundColor(context),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              SizedBox(
                key: const ValueKey('knowledge-base-middle-pane'),
                width: constraints.maxWidth < 585
                    ? constraints.maxWidth * 0.41
                    : knowledgeBaseMiddlePaneWidth,
                child: Material(
                  color: homeContentBackgroundColor(context),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _libraryHeader(),
                      if (_showSearch)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: KnowledgeBaseSearchField(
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
              VerticalDivider(
                width: 1,
                thickness: 1,
                color: KnowledgeBaseStyle.of(context).border,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _toolbar(),
                    Expanded(
                      child: ValueListenableBuilder<String?>(
                        valueListenable: _dataSourceBaseId,
                        builder: (_, baseId, __) => baseId == widget.base.id
                            ? KnowledgeBaseDataSources(
                                base: widget.base,
                                service: _service,
                                onChanged: () => setState(() {
                                  _sources = _request('sources');
                                  _loadDocuments();
                                }),
                                onClose: () => _dataSourceBaseId.value = null,
                              )
                            : _fileView(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

  Widget _navigation(AsyncSnapshot<Map<String, dynamic>> sources) =>
      FutureBuilder<Map<String, dynamic>>(
        future: _files,
        builder: (context, snapshot) {
          final entries = (snapshot.data?['documents'] as List? ?? [])
              .cast<Map<String, dynamic>>();
          final documents = <_Section, List<Map<String, dynamic>>>{};
          for (final entry in entries) {
            (documents[_Section.forDocument(entry)] ??= []).add(entry);
          }
          final connectedSources = (sources.data?['sources'] as List? ?? [])
              .cast<Map<String, dynamic>>();
          return CustomScrollView(
            slivers: [
              _section(
                section: _Section.files,
                entries: documents[_Section.files] ?? [],
                snapshot: snapshot,
                empty: kbText(context, '暂无可访问的文件', 'No accessible files'),
                retry: () => setState(_loadDocuments),
              ),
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
    final style = KnowledgeBaseStyle.of(context);
    final expanded = !_collapsedSections.contains(section);
    final filtered = entries.where((entry) {
      final name = entry[section.isSource ? 'name' : 'title'] as String;
      final folder = entry['folder_path'] as String? ?? '';
      return name.toLowerCase().contains(_query) ||
          folder.toLowerCase().contains(_query);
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
      padding: const EdgeInsetsDirectional.fromSTEB(10, 0, 10, 12),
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
                  padding: const EdgeInsetsDirectional.fromSTEB(6, 3, 8, 2),
                  child: Row(
                    children: [
                      Text(
                        section.label(context),
                        style: style.label,
                      ),
                      const SizedBox(width: 3),
                      Icon(
                        expanded ? Icons.expand_more : Icons.chevron_right,
                        color: style.muted,
                        size: 14,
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
        padding: const EdgeInsets.all(6),
        child: Text(text, style: KnowledgeBaseStyle.of(context).label),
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
        'draft' => kbText(context, '草稿', 'Draft'),
        'processing' ||
        'finalizing' ||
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
    final style = KnowledgeBaseStyle.of(context);
    final source = section.isSource;
    final selected = _selected?['id'] == entry['id'] && _isSource == source;
    final name = (source ? entry['name'] : entry['title']) as String;
    final folder = entry['folder_path'] as String? ?? '';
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
    final provider = switch (entry['type']) {
      'feishu' || 'feishu_drive' => 'feishu',
      'notion' => 'notion',
      'gitlab' => 'gitlab',
      'yuque' => 'yuque',
      _ => null,
    };
    return Tooltip(
      message: folder.isEmpty ? name : '$folder/$name',
      child: ListTile(
        dense: true,
        selected: selected,
        selectedTileColor: style.fill,
        hoverColor: theme.fillColorScheme.contentHover,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        contentPadding: const EdgeInsetsDirectional.fromSTEB(10, 0, 8, 0),
        minTileHeight: 36,
        minVerticalPadding: 3,
        minLeadingWidth: 0,
        horizontalTitleGap: 7,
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
                },
                size: 20,
                color: selected ? style.accent : style.muted,
              ),
        title: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style.body.copyWith(
            color: selected ? style.accent : style.primary,
          ),
        ),
        subtitle: folder.isEmpty
            ? null
            : Text(
                folder,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style.caption,
              ),
        trailing: label.isEmpty
            ? null
            : ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 82),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style.caption,
                ),
              ),
        onTap: () => _open(entry, source: source),
      ),
    );
  }

  void _closeDetail() => setState(_clearSelection);

  Widget _fileView() {
    final entry = _selected;
    final id = _documentId;
    if (entry == null) {
      return _notice(
        kbText(
          context,
          '选择左侧条目以查看内容。',
          'Select an item to view its content.',
        ),
      );
    }
    if (id == null) return _otherDetail(entry, source: true);
    return switch (_tab) {
      KnowledgeBaseTab.documents => KnowledgeBaseDocumentDetail(
          key: ValueKey(id),
          entry: entry,
          preview: _preview,
          showProperties: !_hiddenFileProperties.contains(id),
          onBack: _closeDetail,
          generatingSummary: _summaryRequests
              .contains((widget.base.workspaceId, widget.base.id, id)),
          onGenerateSummary:
              widget.base.canWrite ? () => _generateSummary(id) : null,
          onEdit: widget.base.canWrite
              ? () => _addContent(KnowledgeBaseAddition.editor, documentId: id)
              : null,
          onRefresh: () => setState(() {
            _preview = _document(id);
            _loadDocuments();
          }),
          loadChunks: (page) => _document(id, page: page),
          loadImage: (chunkId, reference) => _service.galleryImage(
            widget.base,
            id,
            chunkId,
            reference: reference,
          ),
        ),
      KnowledgeBaseTab.gallery => KnowledgeBaseGallery(
          key: ValueKey(id),
          base: widget.base,
          documentId: id,
          service: _service,
          onOpenDocument: () => _selectTab(KnowledgeBaseTab.documents),
        ),
      _ => _wikiView(),
    };
  }

  void _openWikiPage(Map<String, dynamic> page) {
    final id = _documentId;
    if (id == null) return;
    setState(() {
      _fileTabs[id] = KnowledgeBaseTab.wiki;
      _wikiPage = page;
      _wikiPreview = _service.fileView(
        'wiki_page',
        widget.base,
        id,
        {'slug': page['id']},
      );
    });
  }

  Widget _otherDetail(Map<String, dynamic> entry, {bool source = false}) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 24, 12),
            child: Row(
              children: [
                IconButton(
                  tooltip: kbText(context, '返回', 'Back'),
                  onPressed: source
                      ? _closeDetail
                      : () => setState(() {
                            _wikiPage = null;
                            _wikiPreview = null;
                          }),
                  icon: const Icon(Icons.arrow_back, size: 20),
                ),
                Expanded(
                  child: Text(
                    entry[source ? 'name' : 'title'] as String,
                    overflow: TextOverflow.ellipsis,
                    style: KnowledgeBaseStyle.of(context).title,
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: KnowledgeBaseStyle.of(context).border),
          Expanded(
            child: source
                ? ListView(
                    padding: const EdgeInsets.all(28),
                    children: [
                      _hint(
                        '${kbText(context, '类型', 'Type')}：${entry['type'] ?? ''}',
                      ),
                      _hint(
                        '${kbText(context, '状态', 'Status')}：${_status(entry['status'] as String?)}',
                      ),
                      _hint(
                        '${kbText(context, '已同步条目', 'Synced items')}：${entry['total_items_synced'] ?? 0}',
                      ),
                      _hint(
                        '${kbText(context, '最近同步', 'Last sync')}：${entry['last_sync_at'] ?? kbText(context, '尚未同步', 'Never synced')}',
                      ),
                    ],
                  )
                : FutureBuilder<Map<String, dynamic>>(
                    future: _wikiPreview,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snapshot.hasError) {
                        return _notice(
                          kbError(context, snapshot.error),
                          retry: () => _openWikiPage(entry),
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
                              style: KnowledgeBaseStyle.of(context)
                                  .body
                                  .copyWith(height: 28 / 16),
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
              retry: () => setState(() => _loadWiki(refresh: true)),
            );
          }
          final pages = (snapshot.data?['pages'] as List? ?? [])
              .cast<Map<String, dynamic>>();
          if (_wikiPage case final page? when _tab == KnowledgeBaseTab.wiki) {
            return _otherDetail(page);
          }
          if (_tab == KnowledgeBaseTab.wiki || pages.isEmpty) {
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
                footer: TextButton(
                  onPressed: widget.base.ready ? _showModels : null,
                  child: Text(kbText(context, '模型绑定', 'Model bindings')),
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
            if (pages.isEmpty) {
              return _notice(
                _tab == KnowledgeBaseTab.graph
                    ? kbText(
                        context,
                        '此文件暂无关系图谱。',
                        'No graph for this file yet.',
                      )
                    : kbText(
                        context,
                        '此文件暂无 Wiki 页面。',
                        'No Wiki pages for this file yet.',
                      ),
                retry: () => setState(() => _loadWiki(refresh: true)),
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.all(20),
              itemCount: pages.length,
              itemBuilder: (context, index) {
                final page = pages[index];
                return ListTile(
                  leading: const Icon(Icons.article_outlined),
                  title: Text(page['title'] as String),
                  onTap: () => _openWikiPage(page),
                );
              },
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
            data: _graph,
            showLabels: true,
            onOpen: (node) => _openWikiPage(
              pages.firstWhere((page) => page['id'] == node.id),
            ),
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
              Icon(
                Icons.menu_book_outlined,
                size: 32,
                color: KnowledgeBaseStyle.of(context).muted,
              ),
              const SizedBox(height: 12),
              Text(
                text,
                style: KnowledgeBaseStyle.of(context).label,
                textAlign: TextAlign.center,
              ),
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
