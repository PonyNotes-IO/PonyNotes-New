import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:appflowy/features/ai_internal/application/knowledge_model_service.dart';
import 'package:appflowy/features/ai_internal/presentation/knowledge_model_bindings.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_actions.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_add_menu.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_cubit.dart';
import 'package:appflowy/plugins/import_page/import_sync_section.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_data_sources.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_document_detail.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_folder_import_dialog.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_folder_task.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_gallery.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_web_import_dialog.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_wiki.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_wiki_history.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_manual_editor.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_note_editor.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_entry_style.dart';
import 'package:appflowy/workspace/presentation/home/menu/view/view_item.dart';
import 'package:appflowy/workspace/presentation/widgets/dialog_v2.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_graph.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:collection/collection.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart'
    show FlowyText, FlowyTooltip;
import 'package:flowy_infra_ui/widget/mouse_hover_builder.dart';
import 'package:flowy_svg/flowy_svg.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_document_menu.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as path;

const knowledgeBaseMiddlePaneWidth =
    HomeSizes.defaultSpaceHubMiddlePaneWidth - HomeSizes.spaceHubDividerWidth;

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
  documents('assets/images/icons/knowledge_tab_doc.svg'),
  wiki('assets/images/icons/knowledge_tab_wiki.svg'),
  graph('assets/images/icons/knowledge_tab_graph.svg'),
  gallery('assets/images/icons/knowledge_tab_gallery.svg');

  const KnowledgeBaseTab(this.iconAsset);
  final String iconAsset;

  String label(BuildContext context) => switch (this) {
        documents => kbText(context, '文档', 'Documents'),
        wiki => 'Wiki',
        graph => kbText(context, '图谱', 'Graph'),
        gallery => kbText(context, '画廊', 'Gallery'),
      };
}

enum _FileAction {
  properties('显示文件属性', 'Show file properties'),
  refresh('刷新详情', 'Refresh details'),
  back('返回', 'Back');

  const _FileAction(this.zh, this.en);

  final String zh;
  final String en;
}

class _FileSettingsMenu extends StatefulWidget {
  const _FileSettingsMenu({
    super.key,
    required this.showProperties,
    required this.onSelected,
  });

  final bool showProperties;
  final ValueChanged<_FileAction> onSelected;

  @override
  State<_FileSettingsMenu> createState() => _FileSettingsMenuState();
}

class _FileSettingsMenuState extends State<_FileSettingsMenu> {
  final _popover = AFPopoverController();

  @override
  void dispose() {
    _popover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    return AFPopover(
      controller: _popover,
      anchor: const AFAnchorAuto(
        targetAnchor: Alignment.bottomRight,
        followerAnchor: Alignment.bottomLeft,
        offset: Offset(0, 4),
      ),
      padding: EdgeInsets.zero,
      decoration: const BoxDecoration(),
      popover: (_) => FocusScope(
        autofocus: true,
        child: AFMenu(
          width: 224,
          children: [for (final action in _FileAction.values) _item(action)],
        ),
      ),
      child: AFIconButton(
        tooltip: kbText(context, '文件设置', 'File settings'),
        padding: EdgeInsets.zero,
        icon: Icon(Icons.more_horiz, size: 19, color: style.secondary),
        onPressed: _popover.toggle,
      ),
    );
  }

  Widget _item(_FileAction action) {
    final checked =
        action == _FileAction.properties ? widget.showProperties : null;
    return Semantics(
      checked: checked,
      child: AFTextMenuItem(
        title: kbText(context, action.zh, action.en),
        trailing: checked == true ? const Icon(Icons.check, size: 16) : null,
        onTap: () {
          _popover.hide();
          widget.onSelected(action);
        },
      ),
    );
  }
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
              : AFIconButton(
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
  });

  final KnowledgeBase base;

  @override
  State<KnowledgeBaseContents> createState() => _KnowledgeBaseContentsState();
}

class _KnowledgeBaseContentsState extends State<KnowledgeBaseContents> {
  Future<Map<String, dynamic>>? _files;
  Timer? _documentsPoll;
  Timer? _highlightTimer;
  Set<String> _highlighted = const {};
  final _submittedDocuments = <String, DateTime>{};
  Set<String> _deletingIds = const {};
  Timer? _folderPoll;
  AsyncSnapshot<List<KnowledgeBaseFolderTask>> _folders =
      const AsyncSnapshot.waiting();
  String? _selectedFolderName;
  Map<String, String> _importedPaths = const {};
  DialogRoute<void>? _folderDialog;
  StateSetter? _setDialogState;

  void _setFolders(List<KnowledgeBaseFolderTask> tasks) {
    _folders = AsyncSnapshot.withData(ConnectionState.done, tasks);
    _importedPaths = {
      for (final task in tasks)
        for (final entry in task.entries)
          if (entry.documentId case final String id
              when entry.status != 'removed')
            id: path.posix.dirname('${task.name}/${entry.path}'),
    };
  }

  Iterable<Map<String, dynamic>> _documentsWithoutFolderTasks(
    AsyncSnapshot<Map<String, dynamic>> snapshot,
  ) {
    return _documents(snapshot).where((entry) {
      final importedPath = _importedPaths[entry['id']];
      return importedPath == null || !_matchesImportPath(entry, importedPath);
    });
  }

  bool _matchesImportPath(Map<String, dynamic>? document, String importedPath) {
    // Older responses omit the path. An explicit empty path means the root.
    final folder = document?['folder_path'];
    return folder is! String || folder == importedPath;
  }

  Iterable<Map<String, dynamic>> _documents(
    AsyncSnapshot<Map<String, dynamic>> snapshot,
  ) =>
      (snapshot.data?['documents'] as List? ?? const [])
          .cast<Map<String, dynamic>>();

  String? _documentFolderName(Map<String, dynamic> entry) {
    if (_Section.forDocument(entry) != _Section.files) return null;
    final folder = entry['folder_path'] as String? ?? '';
    return folder.isEmpty ? null : folder.split('/').first;
  }

  final _folderRetries = <(String, String, String)>{};
  int _folderRequest = 0;
  Future<Map<String, dynamic>>? _sources;
  Future<Map<String, dynamic>>? _wiki;
  Future<Map<String, dynamic>>? _graph;
  String? _graphCenter;
  Future<Map<String, dynamic>>? _preview;
  final _downloads = <(String, String, String)>{};
  Future<Map<String, dynamic>>? _wikiPreview;
  Map<String, dynamic>? _selected;
  Map<String, dynamic>? _wikiPage;
  bool _wikiFromGraph = false;
  final _wikiHistory = <Map<String, dynamic>>[];
  KnowledgeBaseTab? _libraryTab;
  bool get _showWiki => _libraryTab == KnowledgeBaseTab.wiki;
  bool get _showGraph => _libraryTab == KnowledgeBaseTab.graph;
  bool get _fullWidth => _showGraph || _libraryTab == KnowledgeBaseTab.gallery;
  bool _showWikiSummaries = false;
  bool _showWikiTree = false;
  final _collapsedWikiFolders = <String>{};
  String _wikiQuery = '';
  bool _isSource = false;
  bool _editing = false;
  bool _enablingWiki = false;
  final _summaryRequests = <(String, String, String)>{};
  Future<Map<String, dynamic>>? _gallery;
  final _hiddenFileProperties = <String>{};
  final _collapsedSections = <_Section>{};

  String? get _documentId => _isSource ? null : _selected?['id'] as String?;
  KnowledgeBaseTab get _tab => _libraryTab ?? KnowledgeBaseTab.documents;

  KnowledgeBaseService get _service =>
      context.read<KnowledgeBaseCubit>().service;

  late final _documentChanges =
      context.read<KnowledgeBaseCubit>().documentChanges;
  late final _newDocumentBaseId =
      context.read<KnowledgeBaseCubit>().newDocumentBaseId;

  ValueNotifier<String?> get _dataSourceBaseId =>
      context.read<KnowledgeBaseCubit>().dataSourceBaseId;

  Future<Map<String, dynamic>> _request(String action) =>
      _service.post(action, widget.base.target);

  @override
  void initState() {
    super.initState();
    _documentChanges.addListener(_onDocumentsChanged);
    _load();
    _newDocumentBaseId.addListener(_onNewDocument);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onNewDocument();
    });
  }

  void _onNewDocument() {
    if (_newDocumentBaseId.value != widget.base.id) return;
    _newDocumentBaseId.value = null;
    if (!_editing || _selected?['is_note'] == true) _startEditing(null);
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _dismissFolderDialog();
    _documentsPoll?.cancel();
    _folderPoll?.cancel();
    _documentChanges.removeListener(_onDocumentsChanged);
    _newDocumentBaseId.removeListener(_onNewDocument);
    super.dispose();
  }

  void _onDocumentsChanged() {
    if (_documentChanges.value?.$1 == widget.base.id) {
      setState(_loadDocuments);
    }
  }

  void _loadDocuments({bool reloadFolders = true}) {
    _reloadLibraryTab();
    _documentsPoll?.cancel();
    final documents = _request('documents');
    // Only expose the list once its folder membership is known.
    final folders = reloadFolders && widget.base.ready ? _loadFolders() : null;
    final request = _files = folders == null
        ? documents
        : documents.then((data) async {
            await folders;
            return data;
          });
    request.then((data) {
      if (!mounted || request != _files) return;
      _documentsUpdated(
        (data['documents'] as List? ?? const []).cast<Map<String, dynamic>>(),
      );
    }).ignore(); // The list's FutureBuilder displays request errors.
  }

  Future<void> _loadFolders({bool polling = false}) async {
    _folderPoll?.cancel();
    final request = ++_folderRequest;
    final base = widget.base;
    try {
      final tasks = await _service.folderImports(base);
      if (!mounted || request != _folderRequest) return;
      final pending = {
        for (final task in _folders.data ?? const <KnowledgeBaseFolderTask>[])
          if (task.isPending) task.id,
      };
      final finished = tasks.any(
        (task) => !task.isPending && pending.contains(task.id),
      );
      setState(() {
        _setFolders(tasks);
        if (polling && finished) _loadDocuments(reloadFolders: false);
      });
      if (tasks.any((task) => task.isPending)) _scheduleFolderPoll();
    } catch (error, stack) {
      if (!mounted || request != _folderRequest) return;
      // Older Cloud versions do not have folder tasks. Do not replace the
      // existing file list or show a permanent error for an unavailable route.
      if (error is KnowledgeBaseException && error.status == 404) {
        setState(() {
          _setFolders(const []);
        });
      } else if (polling &&
          _folders.hasData &&
          !(error is KnowledgeBaseException &&
              const {401, 403}.contains(error.status))) {
        _scheduleFolderPoll();
      } else {
        setState(() {
          _folders =
              AsyncSnapshot.withError(ConnectionState.done, error, stack);
          _importedPaths = const {};
        });
      }
    }
  }

  void _scheduleFolderPoll() {
    _folderPoll = Timer(const Duration(seconds: 3), () {
      unawaited(_loadFolders(polling: true));
    });
  }

  Future<void> _retryFolder(KnowledgeBaseFolderTask task) async {
    final base = widget.base;
    final key = (base.workspaceId, base.id, task.id);
    if (!base.canWrite || !_folderRetries.add(key)) return;
    setState(() {});
    try {
      if (task.needsArchive && task.requestId != null) {
        final resumed = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => KnowledgeBaseFolderImportDialog(
            base: base,
            service: _service,
            resume: task,
          ),
        );
        if (resumed == true &&
            mounted &&
            (base.workspaceId, base.id) ==
                (widget.base.workspaceId, widget.base.id)) {
          await _loadFolders();
        }
        return;
      }
      final updated = await _service.retryFolderImport(base, task.id);
      if (!mounted ||
          (base.workspaceId, base.id) !=
              (widget.base.workspaceId, widget.base.id)) {
        return;
      }
      setState(() {
        final tasks = _folders.data;
        if (tasks != null) {
          _setFolders([
            for (final folder in tasks)
              if (folder.id == updated.id) updated else folder,
          ]);
        }
        _loadDocuments();
      });
    } catch (error) {
      if (mounted &&
          (base.workspaceId, base.id) ==
              (widget.base.workspaceId, widget.base.id)) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(kbError(context, error))));
      }
    } finally {
      _folderRetries.remove(key);
      if (mounted) setState(() {});
    }
  }

  void _documentsUpdated(List<Map<String, dynamic>> entries) {
    final folder = _selectedFolderName;
    if (folder != null &&
        _folders.hasData &&
        !_folders.requireData.any((task) => task.name == folder) &&
        !entries.any((entry) => _documentFolderName(entry) == folder)) {
      setState(_clearSelection);
    }
    final uploaded =
        context.read<KnowledgeBaseCubit>().takeUploaded(widget.base.id);
    if (uploaded.isNotEmpty) {
      _highlightTimer?.cancel();
      setState(() {
        _highlighted = uploaded;
        _collapsedSections.remove(_Section.files);
      });
      _highlightTimer = Timer(const Duration(seconds: 2), () {
        setState(() => _highlighted = const {});
      });
    }
    final id = _documentId;
    if (id != null) {
      final entry = entries.firstWhereOrNull((entry) => entry['id'] == id);
      if (entry == null) {
        setState(_clearSelection);
      } else if (!mapEquals(entry, _selected)) {
        final statusChanged = entry['status'] != _selected?['status'] ||
            entry['summary_status'] != _selected?['summary_status'];
        _updateDetail(() {
          _selected = entry;
          if (statusChanged && _preview != null) {
            _preview = _document(id)..ignore();
          }
        });
      }
    }
    _submittedDocuments
        .removeWhere((_, until) => !until.isAfter(DateTime.now()));
    final pending = {
      for (final entry in entries)
        if (_submittedDocuments.containsKey(entry['id']) ||
            const {'pending', 'queued', 'processing', 'finalizing'}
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
        if (_libraryTab == KnowledgeBaseTab.gallery &&
            entries.any((entry) {
              final status = updates[entry['id']]?['status'];
              return status != entry['status'] &&
                  (status == 'completed' || status == 'finalizing');
            })) {
          _reloadLibraryTab();
        }
      });
    }
    _documentsUpdated(merged);
  }

  @override
  void didUpdateWidget(covariant KnowledgeBaseContents oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedBase = oldWidget.base.id != widget.base.id ||
        oldWidget.base.workspaceId != widget.base.workspaceId;
    if (changedBase || !widget.base.ready) {
      _folderPoll?.cancel();
      ++_folderRequest;
      _selectedFolderName = null;
      _folders = const AsyncSnapshot.waiting();
      _importedPaths = const {};
    }
    if (changedBase || !widget.base.ready || !widget.base.canWrite) {
      _deletingIds = const {};
    }
    if (changedBase) {
      _highlightTimer?.cancel();
      _highlighted = const {};
      _submittedDocuments.clear();
      _hiddenFileProperties.clear();
      _libraryTab = null;
      _graphCenter = null;
      _graph = null;
      _showWikiSummaries = false;
      _collapsedWikiFolders.clear();
      _wikiQuery = '';
      _wiki = null;
      _wikiPage = null;
      _wikiPreview = null;
      _wikiHistory.clear();
    }
    if (changedBase ||
        oldWidget.base.canWrite != widget.base.canWrite ||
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
    _editing = false;
    _dismissFolderDialog();
    _selectedFolderName = null;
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
      setState(_loadDocuments);
    }
  }

  Future<void> _addContent(KnowledgeBaseAddition addition) async {
    if (addition == KnowledgeBaseAddition.editor) {
      _startEditing(null);
      return;
    }
    final base = widget.base;
    final changed = await showKnowledgeBaseAddition(
      context,
      base,
      _service,
      addition,
    );
    if (changed != true || !mounted) return;
    context.read<KnowledgeBaseCubit>().refreshDocuments(base.id);
  }

  void _startEditing(Map<String, dynamic>? entry) {
    if (!widget.base.canWrite) return;
    _dataSourceBaseId.value = null;
    setState(() {
      _clearSelection();
      _libraryTab = null;
      _isSource = false;
      _selected = entry;
      _editing = true;
    });
  }

  void _finishEditing(bool saved) {
    if (!mounted || !_editing) return;
    setState(() {
      _editing = false;
      _loadFileView();
    });
    if (saved) {
      context.read<KnowledgeBaseCubit>().refreshDocuments(widget.base.id);
    }
  }

  Widget _editor() {
    final base = widget.base;
    final entry = _selected;
    if (entry != null && entry['is_note'] == true) {
      final viewId = base.sourceNoteId(entry);
      if (viewId == null) return _fileView();
      return KnowledgeNoteEditor(
        key: ValueKey((base.workspaceId, base.id, viewId, _documentId)),
        viewId: viewId,
        base: base,
        service: _service,
        onFinished: _finishEditing,
      );
    }
    return KnowledgeBaseManualEditor(
      key: ValueKey((base.workspaceId, base.id, _documentId)),
      base: base,
      documentId: _documentId,
      service: _service,
      onFinished: _finishEditing,
    );
  }

  void _open(
    Map<String, dynamic> entry, {
    bool source = false,
  }) {
    if (source &&
        widget.base.canManage &&
        widget.base.canWrite &&
        importSyncProviders.contains(entry['type'])) {
      _dataSourceBaseId.value = widget.base.id;
      return;
    }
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
    if (id != null && _tab == KnowledgeBaseTab.documents) {
      _preview ??= _document(id);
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
    _updateDetail(() {});
    try {
      await _service.fileView('regenerate_summary', base, id);
      if (!mounted ||
          base.id != widget.base.id ||
          base.workspaceId != widget.base.workspaceId) {
        return;
      }
      _updateDetail(() {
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
      if (mounted) _updateDetail(() => _summaryRequests.remove(key));
    }
  }

  Future<void> _saveSummary(String id, String expected, String summary) async {
    final base = widget.base;
    await _service.fileView('edit_document_summary', base, id, {
      'expected_summary': expected,
      'summary': summary,
    });
    if (!mounted ||
        base.id != widget.base.id ||
        base.workspaceId != widget.base.workspaceId) {
      return;
    }
    _updateDetail(() {
      if (_documentId == id) _preview = _document(id)..ignore();
      _loadDocuments();
    });
  }

  void _reloadLibraryTab() {
    if (_libraryTab == KnowledgeBaseTab.gallery) {
      _gallery = _request('gallery')..ignore();
    }
    if (_showWiki) _loadWiki();
    if (_showGraph) {
      _graph = _service.post('wiki_graph', {
        ...widget.base.target,
        if (_graphCenter != null) 'center': _graphCenter,
      })
        ..ignore();
    }
  }

  void _loadWiki({String? selectPage}) {
    final previousId = selectPage ?? _wikiPage?['id'];
    _wikiPage = null;
    _wikiPreview = null;
    _wikiHistory.clear();
    final wiki = _wiki = _service.post('wiki', {
      ...widget.base.target,
      if (_showWikiTree) 'include_folders': true,
    });
    wiki.then((data) {
      if (!mounted || _wiki != wiki || !_showWiki || _wikiPage != null) return;
      final pages = _wikiPages(data);
      final page = pages.firstWhereOrNull((page) => page['id'] == previousId) ??
          pages.firstWhereOrNull(
            (page) => _isWikiSummary(page) == _showWikiSummaries,
          ) ??
          pages.firstOrNull;
      if (page != null) _openWikiPage(page);
    }).ignore(); // The Wiki view displays request errors.
  }

  Future<void> _enableWiki() async {
    setState(() => _enablingWiki = true);
    try {
      await _request('wiki_enable');
      if (!mounted) return;
      setState(() {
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
    _dataSourceBaseId.value = null;
    if (tab == _tab) return;
    setState(() {
      _libraryTab = tab == KnowledgeBaseTab.documents ? null : tab;
      if (_libraryTab != null) {
        _graphCenter = null;
        _reloadLibraryTab();
      } else if (!_editing) {
        _loadFileView();
      }
    });
  }

  Widget _libraryHeader() {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(20, 10, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                if (widget.base.icon != null) ...[
                  KnowledgeBaseIcon(
                    base: widget.base,
                    fallback: Icons.auto_stories_outlined,
                    size: 16,
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: FlowyText(
                    widget.base.name,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          SizedBox.square(
            dimension: 24,
            child: KnowledgeBaseAddMenu(
              canManage: widget.base.canManage,
              canAddContent: widget.base.canWrite && widget.base.ready,
              onAddContent: _addContent,
              icon: const FlowySvg(FlowySvgs.view_item_add_s),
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
        _reloadLibraryTab();
        _loadFileView();
      });
    }
  }

  Widget _fileSettings(String documentId) {
    return _FileSettingsMenu(
      key: ValueKey((widget.base.id, documentId)),
      showProperties: !_hiddenFileProperties.contains(documentId),
      onSelected: (action) {
        if (documentId != _documentId) {
          return;
        }
        switch (action) {
          case _FileAction.properties:
            _updateDetail(() {
              if (!_hiddenFileProperties.remove(documentId)) {
                _hiddenFileProperties.add(documentId);
              }
            });
          case _FileAction.refresh:
            _refreshDetail(documentId);
          case _FileAction.back:
            _closeDetail();
        }
      },
    );
  }

  Widget _toolbar() {
    final documentId =
        _libraryTab == null && _folderDialog == null ? _documentId : null;
    final style = KnowledgeBaseStyle.of(context);
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final actions = [
      if (widget.base.canManage && widget.base.ready)
        AFIconButton(
          tooltip: kbText(context, '知识库设置', 'Knowledge base settings'),
          onPressed: () => showKnowledgeBaseSettings(context, widget.base),
          icon: Icon(Icons.settings_outlined, size: 19, color: style.secondary),
        ),
      if (documentId != null) _fileSettings(documentId),
    ];
    const actionSize = 42.0;
    const actionGap = 8.0;
    final toolbarWidth = (chinese ? 348.0 : 400.0) +
        actions.length * (actionSize + actionGap);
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
                                    selected: tab == _tab,
                                    child: Material(
                                      color: tab == _tab
                                          ? style.surface
                                          : Colors.transparent,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(6),
                                        side: tab == _tab
                                            ? BorderSide(
                                                color: style.border,
                                                width: 0.5,
                                              )
                                            : BorderSide.none,
                                      ),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(6),
                                        onTap: () => _selectTab(tab),
                                        child: SizedBox(
                                          height: 34,
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              SvgPicture.asset(
                                                tab.iconAsset,
                                                width: 18,
                                                height: 18,
                                                colorFilter: ColorFilter.mode(
                                                  tab == _tab
                                                      ? style.accent
                                                      : style.secondary,
                                                  BlendMode.srcIn,
                                                ),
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
                                                      color: tab == _tab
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
                  for (final action in actions) ...[
                    const SizedBox(width: actionGap),
                    SizedBox.square(
                      dimension: actionSize,
                      child: Material(
                        color: style.fill,
                        borderRadius: radius,
                        child: action,
                      ),
                    ),
                  ],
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
              if (!_fullWidth) ...[
                SizedBox(
                  key: const ValueKey('knowledge-base-middle-pane'),
                  width: (constraints.maxWidth * 0.41)
                      .clamp(0.0, knowledgeBaseMiddlePaneWidth),
                  child: Material(
                    color: homeContentBackgroundColor(context),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _libraryHeader(),
                        Expanded(
                          child: Theme(
                            data: Theme.of(context).copyWith(
                              highlightColor: Colors.transparent,
                              splashFactory: NoSplash.splashFactory,
                            ),
                            child: _showWiki
                                ? _wikiNavigation()
                                : FutureBuilder<Map<String, dynamic>>(
                                    future: _sources,
                                    builder: (_, sources) =>
                                        _navigation(sources),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                VerticalDivider(
                  width: HomeSizes.spaceHubDividerWidth,
                  thickness: 1,
                  color: Theme.of(context).dividerColor.withValues(alpha: 0.9),
                ),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_fullWidth)
                      Row(
                        children: [
                          SizedBox(
                            width: constraints.maxWidth < 900
                                ? constraints.maxWidth * 0.25
                                : knowledgeBaseMiddlePaneWidth,
                            child: _libraryHeader(),
                          ),
                          Expanded(child: _toolbar()),
                        ],
                      )
                    else
                      _toolbar(),
                    if (_editing && widget.base.canWrite)
                      Expanded(
                        child: IndexedStack(
                          sizing: StackFit.expand,
                          index: _tab == KnowledgeBaseTab.documents ? 0 : 1,
                          children: [
                            _editor(),
                            if (_tab != KnowledgeBaseTab.documents) _fileView(),
                          ],
                        ),
                      )
                    else
                      Expanded(
                        child: ValueListenableBuilder<String?>(
                          valueListenable: _dataSourceBaseId,
                          builder: (_, baseId, __) => baseId == widget.base.id
                              ? KnowledgeBaseDataSources(
                                  key: ValueKey((
                                    widget.base.workspaceId,
                                    widget.base.id,
                                    widget.base.canManage,
                                  )),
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
          final documents = <_Section, List<Map<String, dynamic>>>{};
          final tasks = _folders.data ?? const <KnowledgeBaseFolderTask>[];
          final folderNames = {for (final task in tasks) task.name};
          final folders = <Map<String, dynamic>>[
            for (final task in tasks)
              {
                'id': task.id,
                'title': task.name,
                'status': task.status,
                'folder_name': task.name,
              },
          ];
          for (final entry in _documentsWithoutFolderTasks(snapshot)) {
            if (_documentFolderName(entry) case final String folder) {
              if (folderNames.add(folder)) {
                folders.add({
                  'id': ('folder', folder),
                  'title': folder,
                  'folder_name': folder,
                });
              }
              continue;
            }
            (documents[_Section.forDocument(entry)] ??= []).add(entry);
          }
          folders.addAll(documents[_Section.folders] ?? const []);
          final connectedSources = (sources.data?['sources'] as List? ?? [])
              .cast<Map<String, dynamic>>();
          return CustomScrollView(
            slivers: [
              _section(
                section: _Section.files,
                entries: documents[_Section.files] ?? [],
                snapshot: snapshot,
                empty: folders.isEmpty
                    ? kbText(context, '暂无可访问的文件', 'No accessible files')
                    : kbText(context, '根目录暂无文件', 'No files at the root'),
                retry: () => setState(_loadDocuments),
              ),
              if (documents[_Section.notes] case final notes?)
                _section(
                    section: _Section.notes,
                    entries: notes,
                    snapshot: snapshot),
              if (folders.isNotEmpty || _folders.hasError)
                _section(
                  section: _Section.folders,
                  entries: folders,
                  snapshot: _folders,
                  retry: () => unawaited(_loadFolders()),
                ),
              if (documents[_Section.web] case final pages?)
                _section(
                    section: _Section.web, entries: pages, snapshot: snapshot),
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

  List<Map<String, dynamic>> _wikiPages(Map<String, dynamic>? data) =>
      (data?['pages'] as List? ?? []).cast<Map<String, dynamic>>();

  bool _isWikiSummary(Map<String, dynamic> page) =>
      page['page_type'] == 'summary';

  Widget _wikiNavigation() {
    final style = KnowledgeBaseStyle.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KnowledgeBaseSearchField(
            hint: kbText(context, '搜索 Wiki 页面…', 'Search Wiki pages…'),
            initialQuery: _wikiQuery,
            onChanged: (value) => setState(() => _wikiQuery = value),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: FutureBuilder<Map<String, dynamic>>(
              future: _wiki,
              builder: (context, snapshot) {
                final loading =
                    snapshot.connectionState != ConnectionState.done;
                final pages = loading
                    ? const <Map<String, dynamic>>[]
                    : _wikiPages(snapshot.data);
                final summaries = pages.where(_isWikiSummary).toList();
                final knowledge = pages.whereNot(_isWikiSummary).toList();
                final query = _wikiQuery.trim().toLowerCase();
                bool matches(Map<String, dynamic> page) =>
                    ['title', 'summary'].any(
                      (field) => (page[field] as String? ?? '')
                          .toLowerCase()
                          .contains(query),
                    );
                final visible = (_showWikiSummaries ? summaries : knowledge)
                    .where(matches)
                    .toList();
                final emptyFolders = !_showWikiSummaries && query.isEmpty
                    ? (snapshot.data?['empty_folders'] as List? ?? const [])
                        .whereType<String>()
                    : const <String>[];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            children: [
                              for (final (label, group, summary) in [
                                (
                                  kbText(context, '知识', 'Knowledge'),
                                  knowledge,
                                  false,
                                ),
                                (
                                  kbText(context, '摘要', 'Summaries'),
                                  summaries,
                                  true
                                ),
                              ])
                                Semantics(
                                  selected: _showWikiSummaries == summary,
                                  button: true,
                                  child: InkWell(
                                    onTap: () {
                                      if (_showWikiSummaries == summary) return;
                                      if (group.firstWhereOrNull(matches)
                                          case final page?) {
                                        _openWikiPage(page);
                                      } else {
                                        setState(() {
                                          _showWikiSummaries = summary;
                                          _wikiPage = null;
                                          _wikiPreview = null;
                                        });
                                      }
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        border: Border(
                                          bottom: BorderSide(
                                            color: _showWikiSummaries == summary
                                                ? style.accent
                                                : Colors.transparent,
                                            width: 2,
                                          ),
                                        ),
                                      ),
                                      child: Text(
                                        '$label ${group.length}',
                                        style: style.label.copyWith(
                                          color: _showWikiSummaries == summary
                                              ? style.accent
                                              : style.secondary,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        _wikiMenu(
                          !loading &&
                              snapshot.data?['wiki_enabled'] == true &&
                              widget.base.canWrite,
                        ),
                      ],
                    ),
                    Divider(height: 1, color: style.border),
                    if (loading) const LinearProgressIndicator(minHeight: 2),
                    if (visible.isEmpty &&
                        pages.isNotEmpty &&
                        (!_showWikiTree || emptyFolders.isEmpty))
                      _hint(
                        query.isNotEmpty
                            ? kbText(context, '无匹配内容', 'No matches')
                            : kbText(context, '暂无页面', 'No pages yet'),
                      ),
                    Expanded(
                      child: _showWikiTree
                          ? KnowledgeBaseWikiTree(
                              key: ValueKey(_showWikiSummaries),
                              pages: visible,
                              emptyFolders: emptyFolders,
                              collapsed: _collapsedWikiFolders,
                              searching: query.isNotEmpty,
                              selectedId: _wikiPage?['id'] as String?,
                              onOpen: _openWikiPage,
                            )
                          : ListView.builder(
                              key: ValueKey(_showWikiSummaries),
                              itemCount: visible.length,
                              itemBuilder: (context, index) =>
                                  _wikiRow(visible[index], style),
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _wikiMenu(bool canCreate) {
    final style = KnowledgeBaseStyle.of(context);
    return SizedBox.square(
      dimension: 36,
      child: AFPopupMenuButton<VoidCallback>(
        tooltip: kbText(context, 'Wiki 更多操作', 'More Wiki actions'),
        icon: Icon(Icons.more_horiz, size: 18, color: style.secondary),
        padding: EdgeInsets.zero,
        position: PopupMenuPosition.under,
        color: style.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        menuPadding: const EdgeInsets.all(4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        onSelected: (action) => action(),
        itemBuilder: (context) => [
          for (final (icon, label, action, selected) in [
            (
              Icons.menu,
              kbText(context, '列表视图', 'List view'),
              () => _setWikiView(tree: false),
              !_showWikiTree
            ),
            (
              Icons.account_tree_outlined,
              kbText(context, '树形视图', 'Tree view'),
              () => _setWikiView(tree: true),
              _showWikiTree
            ),
            (
              Icons.create_new_folder_outlined,
              kbText(context, '新建目录', 'New folder'),
              canCreate && _showWikiTree
                  ? () => _createWikiItem(folder: true)
                  : null,
              false
            ),
            (
              Icons.note_add_outlined,
              kbText(context, '新建页面', 'New page'),
              canCreate ? () => _createWikiItem(folder: false) : null,
              false
            ),
          ])
            PopupMenuItem(
              value: action,
              enabled: action != null,
              height: 36,
              padding: EdgeInsets.zero,
              child: Semantics(
                selected: selected,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: selected ? style.fill : null,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 17,
                        color: action == null
                            ? style.muted
                            : selected
                                ? style.accent
                                : style.secondary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        label,
                        style: style.label.copyWith(
                          color: action == null
                              ? style.muted
                              : selected
                                  ? style.accent
                                  : style.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _setWikiView({required bool tree}) {
    if (_showWikiTree == tree) return;
    setState(() {
      _showWikiTree = tree;
      if (tree) _loadWiki();
    });
  }

  Future<void> _createWikiItem({required bool folder}) async {
    final base = widget.base;
    final id = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => KnowledgeBaseWikiEditor(
        base: base,
        service: _service,
        folder: folder,
        summary: _showWikiSummaries,
        onCancel: () => Navigator.of(dialogContext).pop(),
        onSaved: (id) => Navigator.of(dialogContext).pop(id),
      ),
    );
    if (id == null ||
        !mounted ||
        !_showWiki ||
        widget.base.id != base.id ||
        widget.base.workspaceId != base.workspaceId) {
      return;
    }
    setState(() {
      if (folder) _showWikiSummaries = false;
      _loadWiki(selectPage: folder ? null : id);
    });
  }

  Future<void> _showWikiHistory(Map<String, dynamic> page) async {
    final base = widget.base;
    final target = {...base.target, 'slug': page['id']};
    final history = _service.post('wiki_history', target)..ignore();
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black54,
      builder: (context) => KnowledgeBaseWikiHistory(
        page: page,
        history: history,
        canWrite: base.canWrite && page['editable_content'] != false,
        loadRevision: (id, v) => _service.post('wiki_revision', {
          ...target,
          'page_id': id,
          'version': v,
        }),
        revert: (id, v, latest) async {
          await _service.post('wiki_revert', {
            ...target,
            'page_id': id,
            'version': v,
            'expected_version': latest,
          });
          if (mounted &&
              _showWiki &&
              base.id == widget.base.id &&
              base.workspaceId == widget.base.workspaceId) {
            setState(() => _loadWiki(selectPage: page['id'] as String));
          }
        },
      ),
    );
  }

  Future<void> _deleteWikiPage(Map<String, dynamic> page) async {
    final base = widget.base;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(kbText(context, '删除页面', 'Delete page')),
        content: Text(
          kbText(
            context,
            '删除「${page['title']}」？',
            'Delete “${page['title']}”?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(kbText(context, '取消', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(kbText(context, '删除', 'Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        base.id != widget.base.id ||
        base.workspaceId != widget.base.workspaceId) {
      return;
    }
    try {
      await _service.post(
        'wiki_delete_page',
        {...base.target, 'slug': page['id'], 'version': page['version']},
      );
      if (mounted &&
          _showWiki &&
          base.id == widget.base.id &&
          base.workspaceId == widget.base.workspaceId) {
        setState(() => _loadWiki());
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(kbError(context, error))));
      }
    }
  }

  Widget _wikiRow(Map<String, dynamic> page, KnowledgeBaseStyle style) {
    final summary = page['summary'] as String? ?? '';
    final updated = DateTime.tryParse(page['updated_at'] as String? ?? '');
    final selected = _wikiPage?['id'] == page['id'];
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? style.fill : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => _openWikiPage(page),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  page['title'] as String,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style.label.copyWith(
                    color: selected ? style.accent : style.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (summary.isNotEmpty)
                  Text(
                    summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: style.caption.copyWith(color: style.secondary),
                  ),
                if (updated != null)
                  Text(
                    DateFormat('yyyy/MM/dd HH:mm:ss').format(updated.toLocal()),
                    style: style.caption,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _section({
    required _Section section,
    required Iterable<Map<String, dynamic>> entries,
    required AsyncSnapshot<Object> snapshot,
    String? empty,
    VoidCallback? retry,
  }) {
    final style = KnowledgeBaseStyle.of(context);
    final rowStyle = ViewItemStyle.defaultStyle(context);
    final expanded = !_collapsedSections.contains(section);
    final items = entries.toList();
    final Widget? note;
    if (snapshot.connectionState != ConnectionState.done) {
      note = const LinearProgressIndicator(minHeight: 2);
    } else if (snapshot.hasError && retry != null) {
      note = _listError(snapshot.error, retry);
    } else if (snapshot.data case {'status': 'awaiting_sync'}) {
      note = _hint(kbText(context, '等待知识库同步', 'Awaiting sync'));
    } else if (items.isEmpty && empty != null) {
      note = _hint(empty);
    } else {
      note = null;
    }
    return SliverPadding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        HomeInsets.sidebarHorizontalPadding,
        0,
        HomeInsets.sidebarHorizontalPadding,
        2,
      ),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Semantics(
              expanded: expanded,
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                hoverColor: rowStyle.hoverColor,
                focusColor: rowStyle.focusColor,
                onTap: () => setState(() {
                  if (expanded) {
                    _collapsedSections.add(section);
                  } else {
                    _collapsedSections.remove(section);
                  }
                }),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: HomeSpaceViewSizes.viewHeight + 2,
                  ),
                  child: Row(
                    children: [
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          section.label(context),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sidebarEntryTextStyle(context).copyWith(
                            color: style.secondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 3),
                      Icon(
                        expanded ? Icons.expand_more : Icons.chevron_right,
                        color: style.secondary,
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
            Theme(
              data: Theme.of(context).copyWith(
                highlightColor: Colors.transparent,
                splashFactory: NoSplash.splashFactory,
              ),
              child: SliverList.separated(
                itemCount: items.length,
                itemBuilder: (_, index) => _entry(items[index], section),
                separatorBuilder: (_, __) => const SizedBox(height: 2),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          text,
          style: sidebarEntryTextStyle(context).copyWith(
            color: KnowledgeBaseStyle.of(context).secondary,
          ),
        ),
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
        'deleting' => kbText(context, '删除中', 'Deleting'),
        'processing' ||
        'finalizing' ||
        'running' ||
        'uploading' ||
        'importing' ||
        'retrying' ||
        'syncing' =>
          kbText(context, '处理中', 'Processing'),
        'failed' || 'error' => kbText(context, '失败', 'Failed'),
        'partial' ||
        'partial_failure' ||
        'partial_failed' ||
        'partially_failed' =>
          kbText(context, '部分失败', 'Partially failed'),
        'disabled' ||
        'inactive' ||
        'paused' =>
          kbText(context, '已暂停', 'Paused'),
        _ => status ?? '',
      };

  Widget _entry(Map<String, dynamic> entry, _Section section) {
    final style = KnowledgeBaseStyle.of(context);
    final rowStyle = ViewItemStyle.defaultStyle(context);
    final source = section.isSource;
    final folderName = entry['folder_name'] as String?;
    final selected = folderName == null
        ? (_selected?['id'] == entry['id'] && _isSource == source)
        : _selectedFolderName == folderName;
    final titleStyle = sidebarEntryTextStyle(context).copyWith(
      color: selected ? rowStyle.selectedTextColor : null,
      height: 1.35,
    );
    final iconColor = Theme.of(context).iconTheme.color?.withValues(alpha: 0.6);
    final metadataStyle = sidebarTextStyle(context).copyWith(
      color: style.secondary,
    );
    final name = (source ? entry['name'] : entry['title']) as String;
    final folder = entry['folder_path'] as String? ?? '';
    final status = source
        ? switch (entry['sync_status'] ?? entry['status']) {
            'running' => kbText(context, '同步中', 'Syncing'),
            'success' => kbText(context, '成功', 'Succeeded'),
            'partial' => kbText(context, '部分完成', 'Partial'),
            'error' || 'failed' => kbText(context, '同步失败', 'Failed'),
            'canceled' => kbText(context, '已取消', 'Canceled'),
            'paused' => kbText(context, '已暂停', 'Paused'),
            _ => '',
          }
        : _status(
            _deletingIds.contains(entry['id'])
                ? 'deleting'
                : entry['status'] as String?,
          );
    String? fileType;
    if (section == _Section.files) {
      final declaredType = (entry['file_type'] as String?)?.trim() ?? '';
      fileType = declaredType.isNotEmpty
          ? declaredType
          : RegExp(r'\.([a-zA-Z][a-zA-Z0-9]{0,7})$').firstMatch(name)?.group(1);
    }
    final label = folderName == null &&
            (status.isEmpty || status == kbText(context, '已完成', 'Ready'))
        ? fileType?.toUpperCase() ?? ''
        : status;
    final badge = label.isEmpty
        ? null
        : ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 64),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const {'failed', 'error'}.contains(entry['status'])
                  ? metadataStyle.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    )
                  : metadataStyle,
            ),
          );
    final provider = switch (entry['type']) {
      'feishu' || 'feishu_drive' => 'feishu',
      'notion' => 'notion',
      'gitlab' => 'gitlab',
      'yuque' => 'yuque',
      _ => null,
    };
    final iconAsset = switch (section) {
      _Section.files => 'assets/images/icons/knowledge_row_file.svg',
      _Section.notes => 'assets/images/icons/knowledge_row_note.svg',
      _Section.folders => 'assets/images/icons/knowledge_row_folder.svg',
      _Section.web || _Section.sources => null,
    };
    return MouseHoverBuilder(
      key: ValueKey((section, entry['id'])),
      builder: (_, hovered) => Tooltip(
        message: folder.isEmpty ? name : '$folder/$name',
        child: ListTile(
          dense: true,
          selected: selected,
          tileColor:
              section == _Section.files && _highlighted.contains(entry['id'])
                  ? style.accent.withValues(alpha: 0.12)
                  : null,
          selectedTileColor: rowStyle.selectedBackgroundColor,
          hoverColor: rowStyle.hoverColor,
          focusColor: rowStyle.focusColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
          ),
          contentPadding: const EdgeInsetsDirectional.fromSTEB(10, 0, 8, 0),
          minTileHeight: HomeSpaceViewSizes.viewHeight,
          minVerticalPadding: 0,
          minLeadingWidth: 0,
          horizontalTitleGap: 4,
          titleAlignment: ListTileTitleAlignment.center,
          leading: switch (section) {
            _Section.sources when provider != null => Image.asset(
                'assets/images/icons/sync_$provider.png',
                width: 16,
                height: 16,
              ),
            _ when iconAsset != null => SizedBox.square(
                dimension: 16,
                child: SvgPicture.asset(
                  iconAsset,
                  colorFilter: ColorFilter.mode(
                    section == _Section.folders && selected
                        ? style.accent
                        : style.muted,
                    BlendMode.srcIn,
                  ),
                ),
              ),
            _ => Icon(
                section == _Section.web
                    ? Icons.integration_instructions_outlined
                    : Icons.hub_outlined,
                size: 16,
                color: iconColor,
              ),
          },
          title: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
          subtitle: folder.isEmpty
              ? null
              : Text(
                  folder,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: metadataStyle,
                ),
          trailing: source || folderName != null
              ? badge
              : Stack(
                  alignment: AlignmentDirectional.centerEnd,
                  children: [
                    if (badge != null)
                      Opacity(opacity: hovered ? 0 : 1, child: badge),
                    _documentMenu(entry, hovered, reserveSpace: true),
                  ],
                ),
          onTap: () {
            if (folderName == null) {
              _open(entry, source: source);
            } else {
              _dataSourceBaseId.value = null;
              setState(() {
                _clearSelection();
                _libraryTab = null;
                _selectedFolderName = folderName;
              });
            }
          },
        ),
      ),
    );
  }

  Widget _documentMenu(
    Map<String, dynamic> entry,
    bool hovered, {
    bool reserveSpace = false,
  }) =>
      Visibility(
        visible: hovered,
        maintainState: true,
        maintainAnimation: reserveSpace,
        maintainSize: reserveSpace,
        child: DocumentMoreButton(
          entry: entry,
          base: widget.base,
          deleting: _deletingIds.isNotEmpty,
          onSelected: (action) => _runDocumentAction(entry, action),
        ),
      );

  Future<void> _runDocumentAction(
      Map<String, dynamic> entry, KnowledgeDocumentAction action) async {
    final base = widget.base;
    final id = entry['id'] as String;
    final title = entry['title'] as String;
    var ids = [id];
    try {
      if (action == KnowledgeDocumentAction.delete) {
        await _deleteDocuments([entry]);
        return;
      }
      if (action == KnowledgeDocumentAction.directory ||
          action == KnowledgeDocumentAction.batch) {
        final data = await _files!;
        if (!mounted || widget.base != base) return;
        final documents =
            (data['documents'] as List).cast<Map<String, dynamic>>();
        if (action == KnowledgeDocumentAction.directory) {
          final selected = await browseKnowledgeDirectory(
              context, base.name, entry, documents);
          if (selected != null && mounted && widget.base == base)
            _open(selected);
          return;
        }
        final choice = await selectKnowledgeDocuments(
          context,
          id,
          documents,
          deleting: _deletingIds.isNotEmpty,
        );
        if (choice == null || !mounted || widget.base != base) return;
        (action, ids) = choice;
        if (action == KnowledgeDocumentAction.delete) {
          final selected = ids.toSet();
          await _deleteDocuments(
            documents.where((doc) => selected.contains(doc['id'])).toList(),
          );
          return;
        }
      }
      if (!base.canWrite) return;
      if (action == KnowledgeDocumentAction.download) {
        await _downloadDocument(id, entry);
        return;
      }
      if (action == KnowledgeDocumentAction.edit) {
        _startEditing(entry);
        return;
      }
      if (action == KnowledgeDocumentAction.tags) {
        final detail = await _document(id);
        if (!mounted || widget.base != base) return;
        final original = (detail['tags'] as List? ?? []).cast<String>();
        final tags = await editKnowledgeTags(context, original);
        if (tags == null ||
            listEquals(tags, original) ||
            !mounted ||
            widget.base != base) return;
        await _service.fileView('edit_document_tags', base, id,
            {'expected_tags': original, 'tags': tags});
        if (!mounted || widget.base != base) return;
        if (_documentId == id) {
          _refreshDetail(id);
        } else {
          setState(_loadDocuments);
        }
        return;
      }
      KnowledgeBase? destination;
      if (action == KnowledgeDocumentAction.move) {
        final data = await _request('document_move_targets');
        if (!mounted || widget.base != base) return;
        final targets = (data['bases'] as List)
            .cast<Map<String, dynamic>>()
            .map(KnowledgeBase.fromJson);
        destination = await showDialog<KnowledgeBase>(
            context: context,
            builder: (dialog) => SimpleDialog(
                  title:
                      Text(kbText(context, '移动到知识库', 'Move to knowledge base')),
                  children: [
                    if (targets.isEmpty)
                      Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(kbText(context, '没有可移动到的知识库',
                              'No compatible destination libraries'))),
                    for (final target in targets)
                      SimpleDialogOption(
                          onPressed: () => Navigator.pop(dialog, target),
                          child: Text(target.name)),
                    SimpleDialogOption(
                        onPressed: () => Navigator.pop(dialog),
                        child: Text(kbText(context, '取消', 'Cancel'))),
                  ],
                ));
        if (destination == null || !mounted || widget.base != base) return;
      }
      final label = action.label(context);
      final subject = ids.length == 1 && ids.single == id
          ? title
          : kbText(context, '${ids.length} 个文档', '${ids.length} documents');
      final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
                title: Text(label),
                content: Text(destination == null
                    ? '$label · $subject'
                    : '$subject → ${destination.name}'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: Text(kbText(context, '取消', 'Cancel'))),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: Text(label)),
                ],
              ));
      if (confirmed != true || !mounted || widget.base != base) return;
      await _service.post('manage_documents', {
        ...base.target,
        'document_ids': ids,
        'operation': action.name,
        if (destination != null) 'target_base_id': destination.id,
      });
      if (!mounted || widget.base != base) return;
      final until = DateTime.now().add(const Duration(minutes: 2));
      for (final id in ids) {
        _submittedDocuments[id] = until;
      }
      setState(_loadDocuments);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              kbText(context, '已提交$label任务', '$label request submitted'))));
    } catch (error) {
      if (mounted && widget.base == base)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(kbError(context, error))));
    }
  }

  VoidCallback? _deleteAction(Map<String, dynamic> entry) {
    if (!widget.base.canWrite ||
        !widget.base.ready ||
        _deletingIds.isNotEmpty ||
        !canDeleteDocument(entry)) {
      return null;
    }
    return () => _deleteDocuments([entry]);
  }

  Future<void> _deleteDocuments(List<Map<String, dynamic>> documents) async {
    final base = widget.base;
    if (!base.canWrite ||
        !base.ready ||
        documents.isEmpty ||
        !documents.every(canDeleteDocument) ||
        _deletingIds.isNotEmpty) {
      return;
    }
    final confirmed = await confirmDocumentDeletion(context, documents);
    if (confirmed != true ||
        !mounted ||
        widget.base != base ||
        _deletingIds.isNotEmpty) {
      return;
    }

    final ids = documents.map((doc) => doc['id'] as String).toList();
    final deleting = ids.toSet();
    setState(() => _deletingIds = deleting);
    // Switching libraries invalidates the operation even after switching back.
    bool isCurrent() => identical(_deletingIds, deleting);
    final cubit = context.read<KnowledgeBaseCubit>();
    var submitted = false;
    try {
      await cubit.service.deleteDocuments(base, ids);
      if (!mounted || !isCurrent()) return;
      submitted = true;
      _showDeletionMessage(
        kbText(
          context,
          '删除任务已提交，正在等待完成。',
          'Deletion submitted. Waiting for completion.',
        ),
      );
      final result = await cubit.service.waitForDocumentDeletion(
        base,
        ids,
        isActive: () => mounted && isCurrent(),
      );
      if (!mounted || !isCurrent()) return;
      final message = switch (result) {
        DocumentDeletionResult.completed => kbText(
            context,
            ids.length == 1 ? '文档已删除。' : '已删除 ${ids.length} 个文档。',
            ids.length == 1
                ? 'Document deleted.'
                : '${ids.length} documents deleted.',
          ),
        DocumentDeletionResult.failed => kbText(
            context,
            '删除任务失败，请查看文档错误详情后重试。',
            'Deletion failed. Check the document error and try again.',
          ),
        DocumentDeletionResult.pending => kbText(
            context,
            '删除尚未完成，请稍后刷新查看结果。',
            'Deletion is still pending. Refresh later to check the result.',
          ),
        _ => _deletionStatusUnavailable(),
      };
      _showDeletionMessage(message);
    } catch (error) {
      if (!mounted || !isCurrent()) return;
      _showDeletionMessage(
        submitted ? _deletionStatusUnavailable() : kbError(context, error),
      );
    } finally {
      if (mounted && isCurrent()) {
        setState(() => _deletingIds = const {});
        if (submitted) cubit.refreshDocuments(base.id);
      }
    }
  }

  String _deletionStatusUnavailable() => kbText(
        context,
        '暂时无法确认删除结果，请稍后刷新查看文档状态。',
        'Could not confirm deletion. Refresh later to check the document status.',
      );

  void _showDeletionMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _refreshDetail(String id) => _updateDetail(() {
        _preview = _document(id);
        _loadDocuments();
      });

  Future<void> _addDocumentTag(String id) async {
    final base = widget.base;
    final name = await showDialog<String>(
      context: context,
      barrierColor: AppFlowyTheme.of(context).surfaceColorScheme.overlay,
      builder: (dialog) => AFTextFieldDialog(
        title: kbText(dialog, '添加标签', 'Add tag'),
        initialValue: '',
        hintText: kbText(dialog, '标签名称', 'Tag name'),
        maxLength: 64,
        confirmLabel: kbText(dialog, '添加', 'Add'),
      ),
    );
    if (name == null || !mounted || widget.base != base) return;
    try {
      await _service.fileView('add_document_tag', base, id, {'name': name});
      if (!mounted || widget.base != base) return;
      if (_documentId == id) {
        _refreshDetail(id);
      } else {
        setState(_loadDocuments);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(kbError(context, error))));
      }
    }
  }

  Future<void> _downloadDocument(String id, Map<String, dynamic> data) async {
    final base = widget.base;
    final key = (base.workspaceId, base.id, id);
    if (!_downloads.add(key)) return;
    _updateDetail(() {});
    try {
      final manual = data['type'] == 'manual' || data['is_note'] == true;
      final bytes = manual &&
              data['can_download'] == null &&
              data['content'] is String &&
              data['truncated'] == false
          ? Uint8List.fromList(utf8.encode(data['content'] as String))
          : await _service.downloadDocument(base, id);
      if (!mounted ||
          base.id != widget.base.id ||
          base.workspaceId != widget.base.workspaceId) return;
      var name = ((data['file_name'] as String?)?.trim().isNotEmpty == true
              ? data['file_name'] as String
              : (data['title'] ?? 'document').toString())
          .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
          .trim()
          .replaceAll(RegExp(r'[. ]+$'), '');
      if (name.isEmpty) name = 'document';
      if (RegExp(
        r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
        caseSensitive: false,
      ).hasMatch(name)) name = '_$name';
      final ext =
          manual ? 'md' : (data['file_type'] as String? ?? '').toLowerCase();
      if (RegExp(r'^[a-z0-9]{1,8}$').hasMatch(ext) &&
          !name.toLowerCase().endsWith('.$ext')) name = '$name.$ext';
      final desktop = !kIsWeb &&
          (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: kbText(context, '另存为', 'Save as'),
        fileName: name,
        bytes: desktop ? null : bytes,
      );
      if (path == null) return;
      if (desktop) await File(path).writeAsBytes(bytes, flush: true);
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(kbText(context, '文件已保存', 'File saved'))),
        );
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is KnowledgeBaseException
                  ? kbError(context, error)
                  : kbText(
                      context,
                      '下载失败，请重试。',
                      'Download failed. Please try again.',
                    ),
            ),
          ),
        );
    } finally {
      _downloads.remove(key);
      if (mounted) _updateDetail(() {});
    }
  }

  // The dialog lives on a separate route from the folder grid.
  void _updateDetail(VoidCallback update) {
    setState(update);
    _setDialogState?.call(() {});
  }

  Future<void> _openFolderDocument(Map<String, dynamic> entry) async {
    final id = entry['id'] as String;
    late final DialogRoute<void> route;
    route = DialogRoute<void>(
      context: context,
      builder: (dialog) => Dialog(
        backgroundColor: KnowledgeBaseStyle.of(dialog).surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 800,
          child: StatefulBuilder(
            builder: (context, update) {
              if (!mounted || _folderDialog != route) {
                return const SizedBox.shrink();
              }
              _setDialogState = update;
              return Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      _fileSettings(id),
                      AFIconButton(
                        key: StandardComponentType.closeButton.key,
                        tooltip: MaterialLocalizations.of(context)
                            .closeButtonTooltip,
                        icon: const CloseButtonIcon(),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ],
                  ),
                  Expanded(child: _documentDetail(_selected ?? entry, id)),
                ],
              );
            },
          ),
        ),
      ),
    );
    _folderDialog = route;
    _selected = entry;
    _isSource = false;
    _preview = _document(id)..ignore();
    await Navigator.of(context, rootNavigator: true).push(route);
    if (!mounted || _folderDialog != route) return;
    _folderDialog = null;
    _setDialogState = null;
    _selected = null;
    _preview = null;
  }

  void _dismissFolderDialog() {
    final route = _folderDialog;
    if (route == null) return;
    _folderDialog = null;
    _setDialogState = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  void _closeDetail() {
    final route = _folderDialog;
    if (route != null) {
      route.navigator?.pop();
    } else {
      setState(_clearSelection);
    }
  }

  Widget _fileCards() => FutureBuilder<Map<String, dynamic>>(
        future: _files,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
                child:
                    _listError(snapshot.error, () => setState(_loadDocuments)));
          }
          if (snapshot.data?['status'] == 'awaiting_sync') {
            return _notice(kbText(context, '等待知识库同步', 'Awaiting sync'));
          }
          final files = _documentsWithoutFolderTasks(snapshot)
              .where(
                (entry) =>
                    _Section.forDocument(entry) == _Section.files &&
                    _documentFolderName(entry) == null,
              )
              .toList();
          if (files.isEmpty) {
            final hasFolderFiles = _documents(snapshot).any(
              (entry) =>
                  _documentFolderName(entry) != null ||
                  _importedPaths.containsKey(entry['id']),
            );
            if (hasFolderFiles) {
              return _notice(
                kbText(
                  context,
                  '选择文件夹查看文件',
                  'Open a folder to view its files',
                ),
              );
            }
            return _notice(
              kbText(context, '此知识库暂无文件', 'This library has no files'),
            );
          }
          final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
          return GridView.builder(
            key: ValueKey('knowledge-base-file-cards-${widget.base.id}'),
            padding: const EdgeInsets.all(20),
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 320,
              mainAxisExtent: 114 * (scale > 1 ? scale : 1),
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            itemCount: files.length,
            itemBuilder: (_, index) => _fileCard(files[index]),
          );
        },
      );

  Widget _cardFileIcon(String type) => SizedBox(
        width: 24,
        height: 28,
        child: Stack(
          children: [
            SvgPicture.asset(
              'assets/images/icons/knowledge_card_file.svg',
              width: 24,
              height: 28,
            ),
            Positioned(
              left: 4,
              top: 18,
              width: 17,
              height: 6,
              child: FittedBox(
                child: Text(
                  type.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 6,
                    height: 1,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _cardTags(
      KnowledgeBaseStyle style, Iterable<String> tags, bool compact) {
    Widget tag(String label) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
          decoration: BoxDecoration(
            color: style.isDark ? style.fill : const Color(0xFFF9F9F9),
            border: Border.all(color: style.border),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style.caption.copyWith(color: style.secondary),
          ),
        );

    if (tags.length == 1 || compact) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        widthFactor: 1,
        heightFactor: 1,
        child: tag(tags.first),
      );
    }
    return Row(
      children: [
        Flexible(child: tag(tags.first)),
        const SizedBox(width: 4),
        tag('+${tags.length - 1}'),
      ],
    );
  }

  Widget _fileCard(Map<String, dynamic> entry, {VoidCallback? onOpen}) {
    final style = KnowledgeBaseStyle.of(context);
    final title = entry['title'] as String;
    final tags = (entry['tags'] as List? ?? const []).whereType<String>();
    final created = DateTime.tryParse(entry['created_at'] as String? ?? '');
    final id = entry['id'] as String;
    final deleting = _deletingIds.contains(id) || entry['status'] == 'deleting';
    final failed =
        !deleting && const {'failed', 'error'}.contains(entry['status']);
    final progress = switch (deleting ? 'deleting' : entry['status']) {
      'deleting' => _status('deleting'),
      'pending' || 'queued' => kbText(context, '等待解析', 'Queued'),
      'processing' || 'finalizing' => kbText(context, '解析中', 'Parsing'),
      'failed' || 'error' => kbText(context, '解析失败', 'Parsing failed'),
      _ => null,
    };
    final declared = (entry['file_type'] as String?)?.trim() ?? '';
    final extension = path.extension(title);
    final type = declared.isNotEmpty && declared != 'manual'
        ? declared
        : extension.isNotEmpty
            ? extension.substring(1)
            : 'DOC';

    Widget tagArea(bool compact) {
      if (tags.isEmpty) {
        if (!widget.base.canWrite || deleting) return const SizedBox.shrink();
        return AFGhostButton.normal(
          padding: EdgeInsets.zero,
          onTap: () => _addDocumentTag(id),
          builder: (_, __, ___) => Text(
            kbText(context, '＋ 添加标签', '+ Add tag'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style.caption,
          ),
        );
      }
      return _cardTags(style, tags, compact);
    }

    Widget statusOrDate() {
      if (failed && widget.base.canWrite) {
        return AFGhostButton.normal(
          padding: EdgeInsets.zero,
          onTap: () =>
              _runDocumentAction(entry, KnowledgeDocumentAction.rebuild),
          builder: (_, __, ___) => Text(
            kbText(context, '重新解析', 'Retry parsing'),
            style: style.caption.copyWith(color: style.accent),
          ),
        );
      }
      if (progress != null) {
        return Text(
          progress,
          style: style.caption.copyWith(
            color: failed ? Theme.of(context).colorScheme.error : style.accent,
          ),
        );
      }
      if (created == null) return const SizedBox.shrink();
      return Text(
        DateFormat('yy-MM-dd HH:mm').format(created.toLocal()),
        style: style.caption,
      );
    }

    return Material(
      key: ValueKey(entry['id']),
      color:
          style.isDark ? AppFlowyPrimitiveTokens.neutralBlack19 : style.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: _highlighted.contains(id) ? style.accent : style.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen ?? () => _open(entry),
        overlayColor: _cardOverlay(context),
        splashFactory: NoSplash.splashFactory,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _cardFileIcon(type),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style.body.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  DocumentQuickMenu(
                    onOpen: onOpen ?? () => _open(entry),
                    onAddTag: widget.base.canWrite && !deleting
                        ? () => _addDocumentTag(id)
                        : null,
                    onDelete: _deleteAction(entry),
                    icon: Icon(
                      Icons.more_vert,
                      size: 19,
                      color:
                          Theme.of(context).colorScheme.onSurface.withAlpha(70),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: Text(
                  failed && widget.base.canWrite
                      ? kbText(context, '解析失败', 'Parsing failed')
                      : entry['summary'] as String? ?? '',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style.caption.copyWith(
                    color: failed
                        ? Theme.of(context).colorScheme.error
                        : style.secondary,
                  ),
                ),
              ),
              LayoutBuilder(
                builder: (context, bounds) {
                  final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
                  final compact = bounds.maxWidth < 200 * scale;
                  return Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: tagArea(compact),
                        ),
                      ),
                      const SizedBox(width: 4),
                      ConstrainedBox(
                        constraints:
                            BoxConstraints(maxWidth: bounds.maxWidth * .6),
                        child: DefaultTextStyle.merge(
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          child: statusOrDate(),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fileView() {
    if (_libraryTab == KnowledgeBaseTab.gallery) {
      return KnowledgeBaseGallery(
        key: ObjectKey(_gallery),
        firstPage: _gallery!,
        documents: _files,
        base: widget.base,
        service: _service,
        onOpenDocument: _openSourceDocument,
      );
    }
    if (_libraryTab != null) return _wikiView();
    if (_selectedFolderName case final String name) {
      final task = _folders.data?.firstWhereOrNull((task) => task.name == name);
      return FutureBuilder<Map<String, dynamic>>(
        future: _files,
        builder: (context, snapshot) {
          final folderDocuments = _documentsWithoutFolderTasks(snapshot)
              .where((entry) => _documentFolderName(entry) == name)
              .toList();
          if (task == null && folderDocuments.isEmpty) return _fileCards();
          return _folderDetail(
            name,
            task,
            {
              for (final document in _documents(snapshot))
                if (document['id'] case final String id) id: document,
            },
            folderDocuments,
          );
        },
      );
    }
    if (_folderDialog != null) return _fileCards();
    final entry = _selected;
    final id = _documentId;
    if (entry == null) return _fileCards();
    if (id == null) return _sourceDetail(entry);
    return _documentDetail(entry, id);
  }

  Widget _documentDetail(Map<String, dynamic> entry, String id) {
    return KnowledgeBaseDocumentDetail(
      key: ValueKey((widget.base.workspaceId, widget.base.id, id)),
      entry: entry,
      preview: _preview,
      showProperties: !_hiddenFileProperties.contains(id),
      onAddTag: widget.base.canWrite ? () => _addDocumentTag(id) : null,
      onDownload:
          widget.base.canWrite ? (data) => _downloadDocument(id, data) : null,
      downloading:
          _downloads.contains((widget.base.workspaceId, widget.base.id, id)),
      generatingSummary: _summaryRequests
          .contains((widget.base.workspaceId, widget.base.id, id)),
      onGenerateSummary:
          widget.base.canWrite ? () => _generateSummary(id) : null,
      onSaveSummary: widget.base.canWrite
          ? (expected, summary) => _saveSummary(id, expected, summary)
          : null,
      onEdit: widget.base.canWrite &&
              (entry['is_note'] != true || widget.base.sourceNoteId(entry) != null)
          ? () => _runDocumentAction(entry, KnowledgeDocumentAction.edit)
          : null,
      onRefresh: () => _refreshDetail(id),
      loadChunks: (page) => _document(id, page: page),
      loadOriginal: widget.base.canWrite
          ? () => _service.downloadDocument(widget.base, id)
          : null,
      loadImage: (chunkId, reference) => _service.galleryImage(
        widget.base,
        id,
        chunkId,
        reference: reference,
      ),
    );
  }

  Widget _folderDetail(
    String name,
    KnowledgeBaseFolderTask? task,
    Map<String, Map<String, dynamic>> documents,
    List<Map<String, dynamic>> folderDocuments,
  ) {
    final base = widget.base;
    final style = KnowledgeBaseStyle.of(context);
    final retrying =
        _folderRetries.contains((base.workspaceId, base.id, task?.id));
    final entries = [
      for (final entry
          in task?.entries ?? const <KnowledgeBaseFolderTaskEntry>[])
        if (entry.status != 'removed' &&
            _matchesImportPath(
              documents[entry.documentId],
              path.posix.dirname('$name/${entry.path}'),
            ))
          entry,
    ];
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return ColoredBox(
        color: style.isDark ? const Color(0xFF191919) : Colors.white,
        child: CustomScrollView(
          key: ValueKey(('folder', name)),
          slivers: [
            if (task != null && base.canWrite && (task.canRetry || retrying))
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (task.needsArchive && task.canRetry)
                        Text(
                          kbText(context, '重试时需重新选择原文件夹。',
                              'Select the original folder again to retry.'),
                          style: style.label,
                        ),
                      OutlinedButton.icon(
                        onPressed: retrying ? null : () => _retryFolder(task),
                        icon: const Icon(Icons.refresh),
                        label: Text(
                          retrying
                              ? kbText(context, '正在重试…', 'Retrying…')
                              : kbText(context, '重试导入', 'Retry import'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              sliver: entries.isEmpty && folderDocuments.isEmpty
                  ? SliverToBoxAdapter(
                      child: Text(
                        kbText(context, '空文件夹', 'Empty folder'),
                        style: style.label,
                      ),
                    )
                  : SliverLayoutBuilder(
                      builder: (context, constraints) => SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: ((constraints.crossAxisExtent + 10) /
                                  (210 * textScale + 10))
                              .floor()
                              .clamp(1, 3),
                          mainAxisExtent: 114 * (textScale > 1 ? textScale : 1),
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                        ),
                        itemCount: entries.length + folderDocuments.length,
                        itemBuilder: (_, index) {
                          if (index >= entries.length) {
                            final document =
                                folderDocuments[index - entries.length];
                            return FlowyTooltip(
                              message:
                                  '${document['folder_path']}/${document['title']}',
                              child: _fileCard(
                                document,
                                onOpen: () => _openFolderDocument(document),
                              ),
                            );
                          }
                          final entry = entries[index];
                          final document = documents[entry.documentId];
                          return _folderEntryCard(
                            entry,
                            style,
                            document: document,
                            onOpen: document == null
                                ? null
                                : () => _openFolderDocument(document),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ));
  }

  WidgetStateProperty<Color> _cardOverlay(BuildContext context) {
    final fill = AppFlowyTheme.of(context).fillColorScheme;
    return WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.pressed)) return Colors.transparent;
      if (states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.focused)) {
        return fill.contentHover;
      }
      return Colors.transparent;
    });
  }

  String _folderEntryFailure(String? code) {
    final (zh, en) = switch (code) {
      'vision_model_required' => (
          '图片导入需要视觉模型。请在知识库设置中开启多模态并选择视觉模型后重试。',
          'Image import requires a vision model. Enable multimodal processing and select a vision model in the knowledge base settings, then retry.',
        ),
      'speech_model_required' => (
          '音频导入需要语音识别模型。请在知识库设置中配置后重试。',
          'Audio import requires a speech recognition model. Configure one in the knowledge base settings, then retry.',
        ),
      'unsupported_format' => ('不支持此文件格式。', 'This file format is unsupported.'),
      'storage_quota_exceeded' => (
          '知识库存储空间不足。',
          'The knowledge base storage quota is full.'
        ),
      'parser_unavailable' => (
          '文档解析服务不可用。',
          'The document parser is unavailable.'
        ),
      'parser_timeout' => (
          '文档解析超时，请稍后重试。',
          'Parsing timed out. Try again later.'
        ),
      'transcription_failed' => (
          '音频转写失败，请检查语音识别模型。',
          'Audio transcription failed. Check the speech recognition model.'
        ),
      'no_parseable_content' => (
          '文件中没有可解析的内容。',
          'The file has no content the parser can read.'
        ),
      'parse_failed' => (
          '文件已上传，但解析未成功。',
          'The file was uploaded, but parsing failed.'
        ),
      'invalid_document' => (
          '文件内容未通过校验。',
          'The file contents failed validation.'
        ),
      'invalid_path' => ('文件路径无效。', 'The file path is invalid.'),
      'archive_expired' => (
          '原上传文件已过期，请重新选择文件夹。',
          'The upload expired. Select the folder again.'
        ),
      'archive_read' => (
          '无法从上传的文件夹读取此文件。',
          'Could not read this file from the uploaded folder.'
        ),
      'tag_association' => (
          '无法给此文件添加所选标签。',
          'Could not apply the selected tags to this file.'
        ),
      'document_conflict' => (
          '此文件与已有文档冲突。',
          'This file conflicts with an existing document.'
        ),
      'lookup_failed' => (
          '无法读取已有的导入记录。',
          'Could not look up the existing import record.'
        ),
      'retry_failed' => (
          '无法启动此文件的重新解析。',
          'Could not restart parsing for this file.'
        ),
      'worker_failed' => ('后台导入任务执行失败。', 'The background import job failed.'),
      'create_failed' => (
          '知识库未能接收此文件，未记录更详细的原因。',
          'The knowledge base could not accept this file. No further details were recorded.'
        ),
      _ => ('服务未返回具体的失败原因。', 'The service did not report a failure reason.'),
    };
    return kbText(context, zh, en);
  }

  Widget _folderEntryCard(
    KnowledgeBaseFolderTaskEntry entry,
    KnowledgeBaseStyle style, {
    required Map<String, dynamic>? document,
    required VoidCallback? onOpen,
  }) {
    final name = path.posix.basename(entry.path);
    final extension = entry.isDirectory ? '' : path.posix.extension(name);
    final fileType =
        extension.isEmpty ? '' : extension.substring(1).toUpperCase();
    final summary = (document?['summary'] as String? ?? '').trim();
    final tags = (document?['tags'] as List? ?? const [])
        .whereType<String>()
        .where((tag) => tag.trim().isNotEmpty);
    final created = DateTime.tryParse(document?['created_at'] as String? ?? '');
    final documentId = document?['id'] as String?;
    final deleting =
        _deletingIds.contains(documentId) || document?['status'] == 'deleting';
    final canTag = widget.base.canWrite && documentId != null && !deleting;
    final status = _status(deleting ? 'deleting' : entry.status);
    final date = created == null
        ? ''
        : DateFormat('yy-MM-dd HH:mm').format(created.toLocal());
    final footer = status.isNotEmpty &&
            (deleting || entry.status != 'completed' || date.isEmpty)
        ? status
        : date;
    final failed = entry.isFailed || entry.error?.isNotEmpty == true;
    final failure = failed ? _folderEntryFailure(entry.error) : null;
    final metadataStyle = style.caption.copyWith(color: style.secondary);
    final errorColor = Theme.of(context).colorScheme.error;
    final addTagLabel = kbText(context, '添加标签', 'Add tag');

    Widget tagArea() {
      if (document == null) return const SizedBox.shrink();
      if (tags.isNotEmpty) {
        final chips = LayoutBuilder(
          builder: (context, bounds) => _cardTags(
            style,
            tags,
            bounds.maxWidth <
                80 * MediaQuery.textScalerOf(context).scale(12) / 12,
          ),
        );
        return FlowyTooltip(
          message: tags.join(' · '),
          child: canTag
              ? InkWell(
                  onTap: () => _runDocumentAction(
                      document, KnowledgeDocumentAction.tags),
                  child: chips,
                )
              : chips,
        );
      }
      if (!canTag) {
        return Text(
          kbText(context, '无标签', 'No tags'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style.caption,
        );
      }
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: AFGhostButton.normal(
          padding: const EdgeInsets.symmetric(
            horizontal: 4,
            vertical: 3,
          ),
          onTap: () => _addDocumentTag(documentId),
          builder: (_, __, ___) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add, size: 15, color: style.secondary),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  addTagLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: metadataStyle,
                ),
              ),
            ],
          ),
        ),
      );
    }
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: style.border),
    );
    return FlowyTooltip(
      message: entry.isDirectory ? '${entry.path}/' : entry.path,
      child: Material(
        color: Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          overlayColor: _cardOverlay(context),
          splashFactory: NoSplash.splashFactory,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (entry.isDirectory)
                      Icon(Icons.folder_outlined, size: 28, color: style.accent)
                    else
                      _cardFileIcon(fileType.isEmpty ? 'DOC' : fileType),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.body.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (onOpen != null)
                      DocumentQuickMenu(
                        key: ValueKey(documentId),
                        onOpen: onOpen,
                        onDelete:
                            document == null ? null : _deleteAction(document),
                        onAddTag:
                            canTag ? () => _addDocumentTag(documentId) : null,
                        icon: Icon(
                          Icons.more_vert,
                          size: 18,
                          color: style.secondary,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (failure != null)
                  FlowyTooltip(
                    message: failure,
                    child: Text(
                      failure,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: metadataStyle.copyWith(color: errorColor),
                    ),
                  )
                else if (summary.isNotEmpty)
                  Text(
                    summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: metadataStyle,
                  ),
                const Spacer(),
                Row(
                  children: [
                    Expanded(child: tagArea()),
                    if (footer.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        fit: FlexFit.tight,
                        child: FlowyTooltip(
                          message: footer,
                          child: Text(
                            footer,
                            textAlign: TextAlign.end,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: failed
                                ? metadataStyle.copyWith(
                                    color: errorColor,
                                  )
                                : metadataStyle,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openWikiPage(Map<String, dynamic> page) {
    setState(() {
      _wikiFromGraph = _showGraph;
      if (!_showWiki) {
        _libraryTab = KnowledgeBaseTab.wiki;
        _loadWiki();
      }
      _wikiHistory.clear();
      _loadWikiPage(page);
    });
  }

  void _loadWikiPage(Map<String, dynamic> page) {
    _showWikiSummaries = _isWikiSummary(page);
    _wikiPage = page;
    _wikiPreview = _requestWikiPage(page['id'] as String);
  }

  Future<Map<String, dynamic>> _requestWikiPage(String slug) =>
      _service.post('wiki_page', {...widget.base.target, 'slug': slug})
        ..ignore();

  void _followWikiLink(Map<String, dynamic> page) {
    final current = _wikiPage;
    if (current == null || current['id'] == page['id']) return;
    setState(() {
      _wikiHistory.add(current);
      _loadWikiPage(page);
    });
  }

  Future<void> _openSourceDocument(String id) async {
    final tab = _libraryTab;
    final page = _wikiPage;
    final files = _files;
    try {
      final data = await files;
      if (!mounted ||
          _libraryTab != tab ||
          _wikiPage != page ||
          files != _files) {
        return;
      }
      final entry = (data?['documents'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .firstWhereOrNull((entry) => entry['id'] == id);
      if (entry != null) {
        _open(entry);
        _selectTab(KnowledgeBaseTab.documents);
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text(kbText(context, '来源文档不可用', 'Source document unavailable')),
        ),
      );
    } catch (error) {
      if (!mounted ||
          _libraryTab != tab ||
          _wikiPage != page ||
          files != _files) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(kbError(context, error))),
      );
    }
  }

  void _focusWikiGraph(String? slug) => setState(() {
        _libraryTab = KnowledgeBaseTab.graph;
        _graphCenter = slug;
        _reloadLibraryTab();
      });

  Widget _sourceDetail(Map<String, dynamic> entry) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 24, 12),
            child: Row(
              children: [
                AFIconButton(
                  tooltip: kbText(context, '返回', 'Back'),
                  onPressed: _closeDetail,
                  icon: const Icon(Icons.arrow_back, size: 20),
                ),
                Expanded(
                  child: Text(
                    entry['name'] as String,
                    overflow: TextOverflow.ellipsis,
                    style: KnowledgeBaseStyle.of(context).title,
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: KnowledgeBaseStyle.of(context).border),
          Expanded(
            child: ListView(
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
            ),
          ),
        ],
      );

  Widget _wikiDetail(
    Map<String, dynamic> page,
    List<Map<String, dynamic>> pages,
  ) =>
      FutureBuilder<Map<String, dynamic>>(
        future: _wikiPreview,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _notice(
              kbError(context, snapshot.error),
              retry: () => setState(() => _loadWikiPage(page)),
            );
          }
          if (snapshot.data?['status'] == 'awaiting_sync') {
            return _notice(kbText(context, '等待知识库同步', 'Awaiting sync'));
          }
          final previous = _wikiHistory.lastOrNull;
          final detail = {...page, ...?snapshot.data};
          final canWrite = widget.base.canWrite && detail['version'] is int;
          return KnowledgeBaseWikiDetail(
            key: ValueKey(page['id']),
            page: detail,
            pages: pages,
            previousTitle: previous == null && _wikiFromGraph
                ? kbText(context, '返回图谱', 'Back to graph')
                : previous?['title'] as String?,
            onBack: previous != null
                ? () => setState(() => _loadWikiPage(_wikiHistory.removeLast()))
                : _wikiFromGraph
                    ? () => setState(() => _libraryTab = KnowledgeBaseTab.graph)
                    : null,
            onOpenPage: _followWikiLink,
            onOpenSource: _openSourceDocument,
            onOpenGraph: () => _focusWikiGraph(page['id'] as String),
            base: widget.base,
            service: _service,
            onSaved: canWrite &&
                    detail['truncated'] != true &&
                    detail['editable_content'] != false
                ? (id) => setState(() => _loadWiki(selectPage: id))
                : null,
            onHistory: () => _showWikiHistory(detail),
            onDelete: canWrite ? () => _deleteWikiPage(detail) : null,
          );
        },
      );

  Widget _wikiView() => FutureBuilder<Map<String, dynamic>>(
        future: _showGraph ? _graph : _wiki,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            if (_showGraph && _graphCenter != null) {
              return _notice(
                kbError(context, snapshot.error),
                retry: () => setState(_reloadLibraryTab),
                footer: TextButton(
                  onPressed: () => setState(() {
                    _graphCenter = null;
                    _reloadLibraryTab();
                  }),
                  child: Text(kbText(context, '返回全库概览', 'Back to overview')),
                ),
              );
            }
            return _notice(
              kbError(context, snapshot.error),
              retry: () => setState(_reloadLibraryTab),
            );
          }
          final pages = _wikiPages(snapshot.data);
          if (_wikiPage case final page? when _showWiki) {
            return _wikiDetail(page, pages);
          }
          if (pages.isEmpty) {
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
            if (status == 'wiki_setup' || status == 'wiki_model_required') {
              return _notice(
                kbText(
                  context,
                  '请联系知识库管理员开启自动 Wiki。',
                  'Ask the knowledge base manager to enable automatic Wiki.',
                ),
              );
            }
            return _notice(
              _showGraph
                  ? kbText(
                      context,
                      '此知识库暂无关系图谱。',
                      'No graph in this library yet.',
                    )
                  : kbText(
                      context,
                      '此知识库暂无 Wiki 页面。',
                      'No Wiki pages in this library yet.',
                    ),
              retry: () => setState(_reloadLibraryTab),
            );
          }
          if (!_showGraph) {
            return _notice(
              kbText(
                context,
                '选择 Wiki 页面以查看正文。',
                'Select a Wiki page to read it.',
              ),
            );
          }
          return KnowledgeBaseGraph(
            data: snapshot.requireData,
            loadPage: _requestWikiPage,
            onFocus: _focusWikiGraph,
            onOpen: _openWikiPage,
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
