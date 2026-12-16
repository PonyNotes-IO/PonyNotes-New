import 'dart:math' as math;
import '../application/knowledge_graph_tool_bridge.dart';
import 'graph_controls.dart';
import 'graph_settings.dart';

import 'package:appflowy/plugins/document/application/note_link_service.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/knowledge_graph/application/knowledge_graph_cubit.dart';
import 'package:appflowy/plugins/knowledge_graph/application/knowledge_graph_data.dart';
import 'package:appflowy/plugins/knowledge_graph/application/knowledge_graph_extraction.dart';
import 'package:appflowy/plugins/knowledge_graph/knowledge_graph_strings.dart';
import 'package:appflowy/plugins/knowledge_graph/presentation/knowledge_graph_canvas.dart';
import 'package:appflowy/plugins/knowledge_graph/knowledge_graph_plugin.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/shared/settings/show_settings.dart';
import 'package:appflowy/workspace/application/settings/settings_dialog_bloc.dart';
import 'package:appflowy/workspace/presentation/home/full_window_controller.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class KnowledgeGraphPage extends StatelessWidget {
  const KnowledgeGraphPage({super.key, this.focusView});

  final ViewPB? focusView;

  @override
  Widget build(BuildContext context) {
    final identity = context.select(
      (UserWorkspaceBloc bloc) => (
        bloc.state.userProfile.id.toString(),
        bloc.state.currentWorkspace?.workspaceId,
      ),
    );
    final workspaceId = identity.$2;
    if (workspaceId == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return BlocProvider(
      key: ValueKey((identity, focusView?.id)),
      create: (_) => KnowledgeGraphCubit(
        loadLinks: () => NoteLinkService.read(workspaceId: workspaceId),
        workspaceId: workspaceId,
        focusViewId: focusView?.id,
        cache: GraphExtractionCache(
          userId: identity.$1,
          workspaceId: workspaceId,
          viewId: focusView?.id,
        ),
      )..start(),
      child: KnowledgeGraphView(
        layoutCacheKey:
            'note-graph-layout-v1/${identity.$1}/$workspaceId/${focusView?.id ?? 'global'}',
        focusView: focusView,
        onOpen: (node) {
          context.read<TabsBloc>().openPlugin(
                node.view,
                returnGraph: KnowledgeGraphPlugin(focusView: focusView),
              );
        },
        onOpenSource: (view, blockId) {
          context.read<TabsBloc>().openPlugin(
            view,
            returnGraph: KnowledgeGraphPlugin(focusView: focusView),
            arguments: {PluginArgumentKeys.blockId: blockId},
          );
        },
        onConfigureModel: () {
          final bloc = context.read<UserWorkspaceBloc>();
          showSettingsDialog(
            context,
            bloc.state.userProfile,
            bloc,
            SettingsPage.aiProvider,
          );
        },
      ),
    );
  }
}

class KnowledgeGraphView extends StatefulWidget {
  const KnowledgeGraphView({
    super.key,
    required this.onOpen,
    this.onOpenSource,
    this.onConfigureModel,
    this.layoutCacheKey,
    this.focusView,
  });

  final String? layoutCacheKey;
  final ValueChanged<GraphNode> onOpen;
  final void Function(ViewPB view, String blockId)? onOpenSource;
  final VoidCallback? onConfigureModel;
  final ViewPB? focusView;

  @override
  State<KnowledgeGraphView> createState() => _KnowledgeGraphViewState();
}

class _KnowledgeGraphViewState extends State<KnowledgeGraphView> {
  final _canvasKey = GlobalKey<KnowledgeGraphCanvasState>();
  final _search = TextEditingController();
  bool _settings = false;
  int _depth = 1;
  GraphSettings _options = const GraphSettings();
  bool _openFilters = false;
  bool get _labels => _options.display.labels;
  set _labels(bool value) => _options =
      _options.copyWith(display: _options.display.copyWith(labels: value));

  void _showSettings({bool filters = false}) => setState(() {
        _openFilters = filters;
        _settings = true;
        _selected = null;
        _selectedEdge = null;
      });
  void _local(GraphNode node) {
    if (_selected?.id != node.id) {
      _selected = null;
      _selectedEdge = null;
    }
    _focus = node.id;
    _depth = 1;
    _settings = false;
    _search.clear();
    _filter();
  }

  bool _hierarchy = true;
  bool _orphans = true;
  bool _entitiesOnly = false;
  String _entityType = '';
  String? _focus;
  GraphNode? _selected;
  GraphEdge? _selectedEdge;
  KnowledgeGraphData? _source;
  KnowledgeGraphData _scoped = const KnowledgeGraphData();
  KnowledgeGraphData _visible = const KnowledgeGraphData();

  @override
  void initState() {
    super.initState();
    _entitiesOnly = false;
    if (widget.layoutCacheKey != null) {
      KnowledgeGraphToolBridge.register(
        widget.layoutCacheKey!,
        _updateFromTool,
      );
    }
  }

  @override
  void didUpdateWidget(KnowledgeGraphView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.layoutCacheKey != widget.layoutCacheKey) {
      if (oldWidget.layoutCacheKey != null) {
        KnowledgeGraphToolBridge.unregister(oldWidget.layoutCacheKey!);
      }
      if (widget.layoutCacheKey != null) {
        KnowledgeGraphToolBridge.register(
          widget.layoutCacheKey!,
          _updateFromTool,
        );
      }
    }
    if (oldWidget.focusView?.id != widget.focusView?.id) {
      _source = null;
      _focus = null;
      _selected = null;
      _selectedEdge = null;
      _entitiesOnly = false;
      _search.clear();
    }
  }

  void _filter() {
    _source = null;
    setState(() {});
  }

  void _reset() {
    _search.clear();
    _hierarchy = _orphans = true;
    _entityType = '';
    _focus = null;
    _filter();
  }

  @override
  void dispose() {
    if (widget.layoutCacheKey != null) {
      KnowledgeGraphToolBridge.unregister(widget.layoutCacheKey!);
    }
    _search.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _updateFromTool(
    Map<String, dynamic> settings,
  ) async {
    if (!mounted) throw StateError('图谱已关闭');
    setState(() {
      if (settings['query'] is String) {
        _search.text = settings['query'] as String;
      }
      if (settings['show_labels'] is bool) {
        _labels = settings['show_labels'] as bool;
      }
      if (settings['show_hierarchy'] is bool) {
        _hierarchy = settings['show_hierarchy'] as bool;
      }
      if (settings['show_isolated'] is bool) {
        _orphans = settings['show_isolated'] as bool;
      }
      if (settings['depth'] is int) {
        _depth = (settings['depth'] as int).clamp(1, 5);
      }
      _source = null;
    });
    if (settings['zoom'] is num) {
      _canvasKey.currentState?.zoom((settings['zoom'] as num).toDouble());
    }
    if (settings['positions'] is Map) {
      await _canvasKey.currentState?.updatePositions(
        Map<String, dynamic>.from(settings['positions'] as Map),
      );
    }
    return {
      'query': _search.text,
      'show_labels': _labels,
      'show_hierarchy': _hierarchy,
      'show_isolated': _orphans,
      'depth': _depth,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final toolbarColor = theme.hintColor;
    final canExtract = widget.focusView == null ||
        KnowledgeGraphBuilder.isDocument(widget.focusView!);
    final toolbarStyle = IconButton.styleFrom(
      fixedSize: const Size.square(40),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return BlocBuilder<KnowledgeGraphCubit, KnowledgeGraphState>(
      builder: (context, state) {
        if (!identical(_source, state.data)) {
          _source = state.data;
          _scoped = widget.focusView == null
              ? state.data
              : state.data.filtered(
                  focus: widget.focusView!.id,
                  depth: _depth,
                  maxNodes: 500,
                  hierarchy: _hierarchy,
                );
          _selected =
              state.data.nodes.where((n) => n.id == _selected?.id).firstOrNull;
          _selectedEdge =
              state.data.edges.where((e) => e == _selectedEdge).firstOrNull;
          _visible = _scoped.filtered(
            query: _search.text,
            hierarchy: _hierarchy,
            orphans: _orphans,
            entitiesOnly: _entitiesOnly,
            documentsOnly: !_entitiesOnly,
            entityType: _entityType,
            focus: _focus,
            depth: _depth,
            maxNodes: 500,
          );
        }
        return Material(
          color: theme.scaffoldBackgroundColor,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                child: Row(
                  children: [
                    Icon(Icons.hub_outlined, size: 18, color: theme.hintColor),
                    const SizedBox(width: 8),
                    if (MediaQuery.sizeOf(context).width > 800) ...[
                      Text(
                        graphText(context, 'title'),
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(width: 20),
                    ],
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final entities in [
                              if (canExtract) true,
                              false,
                            ])
                              TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: _entitiesOnly == entities
                                      ? theme.colorScheme.onSurface
                                      : theme.hintColor,
                                  backgroundColor: _entitiesOnly == entities
                                      ? theme.colorScheme.onSurface
                                          .withValues(alpha: .075)
                                      : null,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  minimumSize: const Size(0, 32),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                onPressed: () {
                                  if (_entitiesOnly == entities) return;
                                  _entitiesOnly = entities;
                                  context
                                      .read<KnowledgeGraphCubit>()
                                      .setSemanticLayer(entities);
                                  _selected = null;
                                  _selectedEdge = null;
                                  _reset();
                                },
                                child: Text(
                                  graphText(
                                    context,
                                    entities ? 'entityGraph' : 'documentLinks',
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (widget.focusView == null &&
                        MediaQuery.sizeOf(context).width > 700) ...[
                      _tool(
                        'shareUnavailable',
                        Transform.rotate(
                          angle: -math.pi / 4,
                          child: Icon(
                            Icons.send_outlined,
                            color: theme.colorScheme.onSurface
                                .withValues(alpha: 0.6),
                          ),
                        ),
                        null,
                        iconSize: 21,
                        style: toolbarStyle,
                      ),
                      _tool(
                        'favoriteUnavailable',
                        Icon(Icons.star_border, color: toolbarColor),
                        null,
                        iconSize: 21,
                        style: toolbarStyle,
                      ),
                    ],
                    ValueListenableBuilder<bool>(
                      valueListenable: FullWindowController.isFullWindow,
                      builder: (context, isFullWindow, _) => _tool(
                        isFullWindow ? 'exitFullscreen' : 'fullscreen',
                        Icon(
                          isFullWindow
                              ? Icons.fullscreen_exit
                              : Icons.fullscreen,
                          color: toolbarColor,
                        ),
                        () => isFullWindow
                            ? FullWindowController.exitAndExpandMenu(context)
                            : FullWindowController.enter(),
                        iconSize: 21,
                        style: toolbarStyle,
                      ),
                    ),
                    SizedBox.square(
                      dimension: 40,
                      child: PopupMenuButton<VoidCallback>(
                        tooltip: LocaleKeys.button_more.tr(),
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.more_horiz,
                          size: 21,
                          color: toolbarColor,
                        ),
                        onSelected: (action) => action(),
                        itemBuilder: (context) => [
                          PopupMenuItem(
                            enabled: state.extracting ||
                                !(state.loading ||
                                    state.indexing ||
                                    state.error ||
                                    state.data.nodes.isEmpty ||
                                    !canExtract),
                            value: state.extracting
                                ? context
                                    .read<KnowledgeGraphCubit>()
                                    .cancelExtraction
                                : () {
                                    _entitiesOnly = true;
                                    _filter();
                                    context
                                        .read<KnowledgeGraphCubit>()
                                        .extract();
                                  },
                            child: Text(
                              graphText(
                                context,
                                state.extracting ? 'cancel' : 'extract',
                              ),
                            ),
                          ),
                          PopupMenuItem(
                            enabled: !state.indexing && !state.extracting,
                            value: () =>
                                context.read<KnowledgeGraphCubit>().refresh(),
                            child: Text(graphText(context, 'refresh')),
                          ),
                          PopupMenuItem(
                            value: () => _showSettings(filters: true),
                            child: Text(graphText(context, 'filters')),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (_visible.hiddenNodes > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    Localizations.localeOf(context).languageCode == 'zh'
                        ? '还有 ${_visible.hiddenNodes} 个节点未展示，请搜索或打开局部图'
                        : '${_visible.hiddenNodes} more nodes; search or open a local graph',
                  ),
                ),
              if (state.extracting ||
                  state.extractionError.isNotEmpty ||
                  state.cacheError)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                  child: Row(
                    children: [
                      if (state.extracting) ...[
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.5),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          state.extracting
                              ? '${graphText(context, 'extracting')} ${state.completedChunks}/${state.totalChunks}'
                              : graphText(
                                  context,
                                  state.cacheError
                                      ? 'cacheError'
                                      : 'aiErrors.${state.extractionError}',
                                ),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      if (state.extractionError == 'notConfigured' &&
                          widget.onConfigureModel != null)
                        TextButton(
                          onPressed: widget.onConfigureModel,
                          child: Text(graphText(context, 'configureModel')),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // Overlay the panel on narrow windows, keep the graph spacious otherwise.
                    final wide = constraints.maxWidth >= 760;
                    final graph = Stack(
                      children: [
                        Positioned.fill(child: _body(state)),
                        if (_focus != null)
                          Positioned(
                            left: 12,
                            top: 12,
                            child: TextButton.icon(
                              onPressed: () {
                                _focus = null;
                                _filter();
                              },
                              icon: const Icon(Icons.arrow_back, size: 16),
                              label: Text(graphText(context, 'showAll')),
                            ),
                          ),
                        if (!state.loading && _visible.nodes.isNotEmpty) ...[
                          Positioned(
                            left: 20,
                            bottom: 10,
                            right: 65,
                            child: IgnorePointer(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${_visible.nodes.length} ${graphText(context, 'nodes')}  ·  ${_visible.edges.length} ${graphText(context, 'edges')}',
                                    style: theme.textTheme.bodySmall
                                        ?.copyWith(color: theme.hintColor),
                                  ),
                                  if (!_entitiesOnly && !state.loading)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        Localizations.localeOf(context)
                                                    .languageCode ==
                                                'zh'
                                            ? '本机已索引 ${state.indexedPages} 篇笔记，仅含已同步内容${state.truncated ? '；链接超过上限，当前显示前 20000 条' : ''}'
                                            : '${state.indexedPages} notes indexed on this device; synced content only${state.truncated ? '; showing the first 20000 links' : ''}',
                                        style:
                                            theme.textTheme.bodySmall?.copyWith(
                                          color: theme.hintColor,
                                          fontSize: 11,
                                        ),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            right: 12,
                            bottom: 12,
                            child: Material(
                              color: theme.scaffoldBackgroundColor,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                                side: BorderSide(
                                  color: theme.dividerColor
                                      .withValues(alpha: 0.15),
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _tool(
                                    'zoomIn',
                                    const Icon(Icons.add),
                                    () => _canvasKey.currentState?.zoom(1.25),
                                  ),
                                  _tool(
                                    'zoomOut',
                                    const Icon(Icons.remove),
                                    () => _canvasKey.currentState?.zoom(0.8),
                                  ),
                                  _tool(
                                    'fit',
                                    const Icon(
                                      Icons.center_focus_strong_outlined,
                                    ),
                                    () => _canvasKey.currentState?.fit(),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        if (state.indexing ||
                            state.failedDocuments > 0 ||
                            state.error && state.data.nodes.isNotEmpty)
                          Positioned(
                            left: 20,
                            top: 8,
                            right: 20,
                            child: Row(
                              children: [
                                if (state.indexing) ...[
                                  const SizedBox(
                                    width: 12,
                                    height: 12,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.5,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Expanded(
                                  child: Text(
                                    graphText(
                                      context,
                                      state.indexing
                                          ? 'indexing'
                                          : state.error
                                              ? 'error'
                                              : 'partial',
                                    ),
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (_selected == null && !_settings)
                          Positioned(top: 8, right: 12, child: _toolSettings()),
                        if (_settings)
                          Positioned(
                            top: 8,
                            bottom: 8,
                            right: 12,
                            width: math.max(
                              0.0,
                              math.min(280.0, constraints.maxWidth - 24),
                            ),
                            child: Align(
                              alignment: Alignment.topRight,
                              child: _panel(),
                            ),
                          ),
                        if (_selected != null && !wide)
                          Positioned(
                            top: 0,
                            bottom: 0,
                            right: 0,
                            width:
                                constraints.maxWidth.clamp(0, 320).toDouble(),
                            child: _details(state.data),
                          ),
                      ],
                    );
                    return Row(
                      children: [
                        Expanded(child: graph),
                        if (_selected != null && wide)
                          SizedBox(
                            width: 320,
                            child: _details(state.data),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _toolSettings() => IconButton(
        tooltip: graphLabel(context, '图谱设置', 'Graph settings'),
        onPressed: _showSettings,
        icon: Icon(
          Icons.settings_outlined,
          size: 20,
          color: Theme.of(context).hintColor,
        ),
      );

  Widget _body(KnowledgeGraphState state) {
    if (state.loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (state.error && state.data.nodes.isEmpty) {
      return _message(
        'error',
        action: 'retry',
        onTap: () => context.read<KnowledgeGraphCubit>().refresh(),
      );
    }
    if (state.data.nodes.isEmpty) return _message('empty', hint: 'emptyHint');
    if (_entitiesOnly && !_scoped.nodes.any((n) => n.entityType != null)) {
      if (state.indexing || state.extracting) {
        return const Center(child: CircularProgressIndicator(strokeWidth: 2));
      }
      final needsModel = state.extractionError == 'notConfigured';
      final completed = state.totalChunks > 0 &&
          state.completedChunks == state.totalChunks &&
          state.extractionError.isEmpty;
      return _message(
        needsModel
            ? 'setupTitle'
            : completed
                ? 'noEntities'
                : 'emptyGraph',
        hint: needsModel ? 'setupHint' : 'extractHint',
        action: needsModel ? 'configureModel' : 'extract',
        onTap: needsModel
            ? widget.onConfigureModel
            : context.read<KnowledgeGraphCubit>().extract,
      );
    }
    if (_visible.nodes.isEmpty) {
      return _message('noResults', action: 'reset', onTap: _reset);
    }
    return KnowledgeGraphCanvas(
      options: _options,
      showArrows: _options.display.showArrow,
      onLocal: _local,
      key: _canvasKey,
      layoutCacheKey: widget.layoutCacheKey == null
          ? null
          : '${widget.layoutCacheKey}/${_entitiesOnly ? 'semantic' : 'structural'}/v2',
      data: _visible,
      showLabels: _labels,
      selectedId: _selected?.id ?? _focus ?? widget.focusView?.id,
      onOpen: (node) {
        if (node.entityType == null) {
          widget.onOpen(node);
        } else {
          setState(() {
            _selected = node;
            _selectedEdge = null;
            _settings = false;
          });
        }
      },
    );
  }

  Widget _message(
    String title, {
    String? hint,
    String? action,
    VoidCallback? onTap,
  }) =>
      Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.hub_outlined,
                size: 36,
                color: Theme.of(context).hintColor,
              ),
              const SizedBox(height: 16),
              Text(graphText(context, title), textAlign: TextAlign.center),
              if (hint != null) ...[
                const SizedBox(height: 8),
                Text(
                  graphText(context, hint),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: 12),
                TextButton(
                  onPressed: onTap,
                  child: Text(graphText(context, action)),
                ),
              ],
            ],
          ),
        ),
      );

  Widget _tool(
    String label,
    Widget icon,
    VoidCallback? onTap, {
    double iconSize = 18,
    ButtonStyle? style,
  }) =>
      IconButton(
        tooltip: graphText(context, label),
        onPressed: onTap,
        iconSize: iconSize,
        style: style,
        visualDensity: VisualDensity.compact,
        icon: icon,
      );

  Widget _panel() => GraphControls(
        settings: _options,
        openFilters: _openFilters,
        onChanged: (options) => setState(() => _options = options),
        onReset: () {
          _options = const GraphSettings();
          _depth = 1;
          _reset();
        },
        onClose: () => setState(() => _settings = false),
        onAnimate:
            _visible.nodes.length < 2 || MediaQuery.disableAnimationsOf(context)
                ? null
                : () {
                    _canvasKey.currentState?.play();
                    setState(() => _settings = false);
                  },
        filters: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _search,
              onChanged: (_) {
                _focus = null;
                _filter();
              },
              decoration: InputDecoration(
                hintText: graphText(context, 'search'),
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            if (_entitiesOnly)
              DropdownButtonFormField<String>(
                key: ValueKey(_entityType),
                initialValue: _entityType,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: graphText(context, 'entityType'),
                ),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(graphText(context, 'allTypes')),
                  ),
                  for (final type in graphEntityTypes)
                    DropdownMenuItem(
                      value: type,
                      child: Text(graphText(context, 'types.$type')),
                    ),
                ],
                onChanged: (type) {
                  _entityType = type ?? '';
                  _filter();
                },
              ),
            if (!_entitiesOnly)
              _toggle('hierarchy', _hierarchy, (value) {
                _hierarchy = value;
                _filter();
              }),
            _toggle('orphans', _orphans, (value) {
              _orphans = value;
              _filter();
            }),
            if (widget.focusView != null || _focus != null)
              Row(
                children: [
                  Text(graphLabel(context, '深度', 'Depth')),
                  Expanded(
                    child: Slider(
                      min: 1,
                      max: 5,
                      divisions: 4,
                      value: _depth.toDouble(),
                      onChanged: (v) {
                        _depth = v.round();
                        _filter();
                      },
                    ),
                  ),
                  Text('$_depth'),
                ],
              ),
            TextButton(
              onPressed: _reset,
              child: Text(graphText(context, 'reset')),
            ),
            if (widget.onConfigureModel != null && _entitiesOnly)
              TextButton(
                onPressed: widget.onConfigureModel,
                child: Text(graphText(context, 'configureModel')),
              ),
          ],
        ),
      );

  Widget _details(KnowledgeGraphData data) {
    final node = _selected!;
    final relations = data.edges.where(
      (e) =>
          e.kind == GraphEdgeKind.relation &&
          (e.source == node.id || e.target == node.id),
    );
    final nodes = {for (final n in data.nodes) n.id: n};
    final theme = Theme.of(context);
    final sources = _selectedEdge?.sources ?? node.sources;
    return Material(
      color: theme.scaffoldBackgroundColor,
      shape: Border(
        left: BorderSide(color: theme.dividerColor.withValues(alpha: 0.15)),
      ),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(node.label, style: theme.textTheme.titleMedium),
              ),
              IconButton(
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                onPressed: () => setState(() {
                  _selected = null;
                  _selectedEdge = null;
                }),
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
          Text(
            graphText(context, 'types.${node.entityType}'),
            style: theme.textTheme.labelMedium,
          ),
          if (node.description.isNotEmpty) ...[
            const SizedBox(height: 12),
            SelectableText(node.description),
          ],
          TextButton.icon(
            onPressed: () {
              _local(node);
            },
            icon: const Icon(Icons.hub_outlined, size: 16),
            label: Text(graphText(context, 'neighbors')),
          ),
          if (_focus != null)
            TextButton(
              onPressed: () {
                _focus = null;
                _filter();
              },
              child: Text(graphText(context, 'showAll')),
            ),
          const Divider(),
          Text(
            graphText(context, 'relations'),
            style: theme.textTheme.titleSmall,
          ),
          if (relations.isEmpty) Text(graphText(context, 'noRelations')),
          for (final edge in relations)
            ListTile(
              contentPadding: EdgeInsets.zero,
              selected: _selectedEdge == edge,
              title: Text(
                '${nodes[edge.source]?.label} → ${nodes[edge.target]?.label}',
              ),
              subtitle: Text(edge.label),
              onTap: () => setState(() => _selectedEdge = edge),
            ),
          const Divider(),
          Row(
            children: [
              Expanded(
                child: Text(
                  graphText(context, 'sources'),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (_selectedEdge != null)
                IconButton(
                  tooltip: graphText(context, 'entitySources'),
                  onPressed: () => setState(() => _selectedEdge = null),
                  icon: const Icon(Icons.clear, size: 16),
                ),
            ],
          ),
          if (_selectedEdge != null) Text(_selectedEdge!.label),
          for (final source in sources)
            if (nodes[source.viewId] case final page?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextButton.icon(
                      onPressed: () {
                        if (widget.onOpenSource != null) {
                          widget.onOpenSource!(page.view, source.blockId);
                        } else {
                          widget.onOpen(page);
                        }
                      },
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: Text(
                        page.label.isEmpty
                            ? graphText(context, 'untitled')
                            : page.label,
                      ),
                    ),
                    SelectableText(
                      source.text,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  Widget _toggle(String label, bool value, ValueChanged<bool> onChanged) =>
      SwitchListTile.adaptive(
        title: Text(
          graphText(context, label),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        contentPadding: EdgeInsets.zero,
        dense: true,
        value: value,
        onChanged: onChanged,
      );
}
