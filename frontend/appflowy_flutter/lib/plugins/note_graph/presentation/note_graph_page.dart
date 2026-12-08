import 'dart:async';
import 'dart:math' as math;

import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/plugins/document/presentation/note_block_navigation.dart';
import 'package:appflowy/plugins/note_graph/application/note_graph_cubit.dart';
import 'package:appflowy/plugins/note_graph/application/note_graph_data.dart';
import 'package:appflowy/plugins/note_graph/presentation/note_graph_canvas.dart';
import 'package:appflowy/plugins/note_graph/presentation/note_graph_controls.dart';
import 'package:appflowy/plugins/note_graph/presentation/note_graph_settings.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'note_graph_page.dart';

String noteGraphText(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

class NoteGraphPage extends StatelessWidget {
  const NoteGraphPage({super.key, this.focusView});
  final ViewPB? focusView;

  @override
  Widget build(BuildContext context) {
    final identity = context.select(
      (UserWorkspaceBloc bloc) => (
        bloc.state.userProfile.id.toString(),
        bloc.state.currentWorkspace?.workspaceId,
      ),
    );
    final workspace = identity.$2;
    if (workspace == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return BlocProvider(
      key: ValueKey((identity, focusView?.id)),
      create: (_) => NoteGraphCubit(workspaceId: workspace)..start(),
      child: NoteGraphView(
        focusId: focusView?.id,
        onOpen: (view, block) {
          if (block != null && block.isNotEmpty) {
            NoteBlockNavigation.request(view.id, block);
          }
          context.read<TabsBloc>().openPlugin(
            view,
            arguments: {
              if (block != null) PluginArgumentKeys.blockId: block,
            },
          );
        },
      ),
    );
  }
}

class NoteGraphView extends StatefulWidget {
  const NoteGraphView({
    super.key,
    this.focusId,
    required this.onOpen,
    this.verifyView,
  });
  final String? focusId;
  final void Function(ViewPB view, String? blockId) onOpen;

  /// 打开前校验 view 是否仍然存活。默认问后端；测试可注入。
  final Future<ViewPB?> Function(String id)? verifyView;

  @override
  State<NoteGraphView> createState() => _NoteGraphViewState();
}

class _NoteGraphViewState extends State<NoteGraphView> {
  final _canvas = GlobalKey<NoteGraphCanvasState>();
  String? _focus;
  String? _space;
  String? _selected;
  (String, String)? _edge;
  bool _allReferences = false;
  bool _inspector = false;
  bool _controlsOpen = false;
  int _referenceLimit = 20;
  NoteGraphSettings _settings = const NoteGraphSettings();
  NoteGraphData? _source;
  NoteGraphData? _scoped;
  NoteGraphData? _visible;
  Map<String, int> _weights = const {};

  /// 时间轴动画：progression 从 1 递增，逐条放行节点，复刻 Obsidian 的 renderProgression。
  Timer? _progressionTimer;
  int _progression = 0;
  int _progressionSpeed = 20;

  @override
  void initState() {
    super.initState();
    _focus = widget.focusId;
    _selected = widget.focusId;
  }

  @override
  void didUpdateWidget(NoteGraphView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusId != widget.focusId) {
      _focus = widget.focusId;
      _selected = widget.focusId;
      _edge = null;
      _visible = null;
      _stopProgression();
    }
  }

  @override
  void dispose() {
    _stopProgression();
    super.dispose();
  }

  void _filter(VoidCallback change) => setState(() {
        change();
        _visible = null;
      });

  void _selectNote(String id) => setState(() {
        _selected = id;
        _allReferences = false;
        _edge = null;
        _inspector = true;
      });

  void _selectEdge(NoteGraphEdge edge) => setState(() {
        _edge = edge.key;
        _referenceLimit = 20;
        _selected = null;
        _inspector = true;
      });

  String text(String zh, String en) => noteGraphText(context, zh, en);

  /// 设置变化后：过滤类需要重新算可见图，力参数交给画布就地进行。
  void _onSettings(NoteGraphSettings next) {
    final old = _settings;
    setState(() {
      _settings = next;
      if (old.filter != next.filter) {
        // 跨空间开关同时改变空间范围内的可见集合。
        if (old.filter.showExternal != next.filter.showExternal) _scoped = null;
        _visible = null;
      }
    });
  }

  void _resetSettings() {
    _stopProgression();
    setState(() {
      _settings = const NoteGraphSettings();
      _scoped = null;
      _visible = null;
    });
  }

  /// Obsidian renderProgression：节点按 degree 从低到高逐批出现。
  void _startProgression() {
    final data = _visible;
    if (data == null || data.notes.isEmpty) return;
    _stopProgression();
    final total = data.notes.length;
    _progressionSpeed =
        (0.5 * (data.edges.length + total).toDouble().sqrt()).clamp(5, 100).round();
    setState(() => _progression = 1);
    _progressionTimer = Timer.periodic(const Duration(milliseconds: 16), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final next = _progression + (_progressionSpeed / 60).ceil().clamp(1, 100);
      if (next >= total) {
        timer.cancel();
        setState(() => _progression = 0);
        return;
      }
      setState(() => _progression = next);
    });
  }

  void _stopProgression() {
    _progressionTimer?.cancel();
    _progressionTimer = null;
    _progression = 0;
  }

  NoteGraphData _progressive(NoteGraphData data) {
    if (_progression <= 0 || _progression >= data.notes.keys.length) return data;
    final allowed = data.notes.keys.take(_progression).toSet();
    return NoteGraphData(
      notes: {
        for (final id in allowed) id: data.notes[id]!,
      },
      edges: data.edges
          .where(
            (edge) =>
                allowed.contains(edge.source) && allowed.contains(edge.target),
          )
          .toList(),
      spaces: data.spaces,
      noteSpaceIds: data.noteSpaceIds,
      danglingNotes: data.danglingNotes,
    );
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<NoteGraphCubit, NoteGraphState>(
        builder: (context, state) {
          if (!identical(_source, state.data)) {
            _source = state.data;
            _scoped = null;
            _visible = null;
            if (!state.loading &&
                !state.error &&
                _space != null &&
                !state.data.spaces.containsKey(_space)) {
              _space = null;
              _focus = _selected = null;
              _edge = null;
              _inspector = false;
            }
          }
          final theme = Theme.of(context);
          final scoped = _scoped ??= state.data.inSpace(
            _space,
            includeExternal: _settings.filter.showExternal,
          );
          final spaces = state.data.spaces.values.toList()
            ..sort((a, b) => a.name.compareTo(b.name));
          if (_visible == null) {
            final result = _computeVisible(scoped);
            _visible = result.data;
            _weights = result.weights;
          }
          final data = _progressive(_visible!);
          final focusView = scoped.notes[_focus];
          final selectedView = scoped.notes[_selected];
          final selectedEdge = (_allReferences ? state.data : scoped)
              .edges
              .where((edge) => edge.key == _edge)
              .firstOrNull;
          return Material(
            color: theme.scaffoldBackgroundColor,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.account_tree_outlined,
                        color: theme.colorScheme.primary,
                        size: 22,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              text('双链图谱', 'Note link graph'),
                              style: theme.textTheme.titleMedium,
                            ),
                            Text(
                              text(
                                '笔记之间真实建立的引用关系',
                                'Explicit references between your notes',
                              ),
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (spaces.isNotEmpty || _space != null)
                        SizedBox(
                          width: 208,
                          child: DropdownButton<String>(
                            key: const ValueKey('note-graph-space-filter'),
                            value: _space ?? '',
                            isExpanded: true,
                            underline: const SizedBox.shrink(),
                            hint: Text(text('工作空间', 'Space')),
                            items: [
                              DropdownMenuItem(
                                value: '',
                                child: Text(text('全部工作空间', 'All spaces')),
                              ),
                              for (final space in spaces)
                                DropdownMenuItem(
                                  value: space.id,
                                  child: Text(
                                    space.name.isEmpty
                                        ? text('未命名空间', 'Untitled space')
                                        : space.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              if (_space != null &&
                                  !state.data.spaces.containsKey(_space))
                                DropdownMenuItem(
                                  value: _space,
                                  child: Text(text('正在加载空间…', 'Loading space…')),
                                ),
                            ],
                            onChanged: state.loading || state.error
                                ? null
                                : (value) => _filter(() {
                                      _space = value == '' ? null : value;
                                      _scoped = null;
                                      _allReferences = false;
                                      _focus = _selected = null;
                                      _edge = null;
                                      _inspector = false;
                                      _stopProgression();
                                    }),
                          ),
                        ),
                      IconButton(
                        tooltip: text('刷新关系', 'Refresh relationships'),
                        onPressed: state.loading
                            ? null
                            : context.read<NoteGraphCubit>().refresh,
                        icon: const Icon(Icons.refresh),
                      ),
                      IconButton(
                        tooltip: text('关系详情', 'Relationship details'),
                        onPressed: () => setState(() => _inspector = !_inspector),
                        icon: Icon(
                          _inspector
                              ? Icons.view_sidebar
                              : Icons.view_sidebar_outlined,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ChoiceChip(
                        label: Text(text('全部笔记', 'All notes')),
                        selected: _focus == null,
                        onSelected: (_) => _filter(() {
                          _focus = null;
                          _stopProgression();
                        }),
                      ),
                      if (focusView != null)
                        InputChip(
                          label: Text(
                            text('围绕：${focusView.name}', 'Around: ${focusView.name}'),
                          ),
                          selected: true,
                          onDeleted: () => _filter(() {
                            _focus = null;
                            _stopProgression();
                          }),
                        ),
                      if (_settings.filter.search.isNotEmpty)
                        InputChip(
                          label: Text(
                            text(
                              '筛选：${_settings.filter.search}',
                              'Filter: ${_settings.filter.search}',
                            ),
                          ),
                          selected: true,
                          onDeleted: () => _onSettings(
                            _settings.copyWith(
                              filter: _settings.filter.copyWith(search: ''),
                            ),
                          ),
                        ),
                      if (_space != null && _settings.filter.showExternal)
                        Text(
                          text('空心节点：其他空间笔记', 'Hollow nodes: other spaces'),
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 850;
                      final inspector = _inspector && !state.loading && !state.error;
                      final graph = state.loading
                          ? const Center(child: CircularProgressIndicator())
                          : state.error
                              ? _empty(
                                  Icons.cloud_off_outlined,
                                  text('暂时无法读取笔记关系', 'Could not load note relationships'),
                                  text('请重试加载', 'Try loading again'),
                                  onRetry: context.read<NoteGraphCubit>().refresh,
                                )
                              : data.notes.isEmpty
                                  ? _empty(
                                      Icons.account_tree_outlined,
                                      _focus != null && !scoped.notes.containsKey(_focus)
                                          ? text('这篇笔记暂不可用', 'This note is unavailable')
                                          : text('没有匹配的笔记', 'No matching notes'),
                                      _settings.filter.search.isNotEmpty ||
                                              _settings.filter.blocksOnly
                                          ? text(
                                              '试试清除筛选或调整图谱设置',
                                              'Try clearing the filter or adjusting graph settings',
                                            )
                                          : text(
                                              '在正文中使用 [[ 或“引用段落”，关系会自动出现在这里',
                                              'Use [[ or “Reference a paragraph” in a note to create a connection',
                                            ),
                                    )
                                  : Stack(
                                      children: [
                                        NoteGraphCanvas(
                                          key: _canvas,
                                          data: data,
                                          weights: _weights,
                                          settings: _settings,
                                          externalNotes: {
                                            if (_space != null)
                                              for (final id in data.notes.keys)
                                                if (state.data.noteSpaceIds[id] != _space)
                                                  id,
                                          },
                                          focusNote: _focus,
                                          selectedNote: _selected,
                                          selectedEdge: _edge,
                                          labels: _settings.display.labels,
                                          untitled: text('未命名', 'Untitled'),
                                          onSelectNote: _selectNote,
                                          onSelectEdge: _selectEdge,
                                          onOpenNote: _openNote,
                                        ),
                                        PositionedDirectional(
                                          top: 12,
                                          end: 12,
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.end,
                                            children: [
                                              _controlsOpen
                                                  ? NoteGraphControls(
                                                      settings: _settings,
                                                      showLocal: _focus != null,
                                                      hasSpace: _space != null,
                                                      onChanged: _onSettings,
                                                      onReset: _resetSettings,
                                                      onAnimate: _startProgression,
                                                      onClose: () =>
                                                          setState(() => _controlsOpen = false),
                                                    )
                                                  : _CollapsedControls(
                                                      onOpen: () =>
                                                          setState(() => _controlsOpen = true),
                                                    ),
                                            ],
                                          ),
                                        ),
                                        PositionedDirectional(
                                          bottom: 12,
                                          start: 12,
                                          child: _ZoomControls(
                                            onZoomIn: () =>
                                                _canvas.currentState?.zoom(1.25),
                                            onZoomOut: () =>
                                                _canvas.currentState?.zoom(.8),
                                            onFit: () => _canvas.currentState?.fit(),
                                            labels: (
                                              text('放大', 'Zoom in'),
                                              text('缩小', 'Zoom out'),
                                              text('适应画布', 'Fit graph'),
                                            ),
                                          ),
                                        ),
                                      ],
                                    );
                      final details =
                          _details(_allReferences ? state.data : scoped, selectedView, selectedEdge);
                      if (wide) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: graph),
                            if (inspector)
                              SizedBox(
                                width: 330,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: BorderDirectional(
                                      start: BorderSide(color: theme.dividerColor),
                                    ),
                                  ),
                                  child: details,
                                ),
                              ),
                          ],
                        );
                      }
                      return Column(
                        children: [
                          Expanded(child: graph),
                          if (inspector)
                            SizedBox(
                              // 窄屏下 44% 可能只剩几十像素，保证面板至少能显示操作按钮。
                              height: math.max(
                                220,
                                constraints.maxHeight * .44,
                              ),
                              child: details,
                            ),
                        ],
                      );
                    },
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          state.loading
                              ? text('正在加载关系…', 'Loading relationships…')
                              : text(
                                  '${data.notes.length} 篇笔记 · ${data.edges.length} 条有向关系',
                                  '${data.notes.length} notes · ${data.edges.length} directed relationships',
                                ),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      Tooltip(
                        message: text(
                          '滚轮缩放、拖动空白处平移、拖动节点调整位置、双击打开笔记',
                          'Scroll to zoom, drag the canvas to pan, drag a node to move it, double click to open',
                        ),
                        child: const Icon(Icons.info_outline, size: 16),
                      ),
                    ],
                  ),
                ),
                if (data.danglingNotes.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.link_off,
                          size: 14,
                          color: theme.colorScheme.error,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            text(
                              '有 ${data.danglingNotes.length} 篇被引用的笔记已不在工作区，相关连线已断开',
                              '${data.danglingNotes.length} referenced notes are no longer in this workspace; those links are broken',
                            ),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (state.incomplete || state.truncated || data.omittedNotes > 0)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                    child: Text(
                      data.omittedNotes > 0
                          ? text(
                              '当前隐藏 ${data.omittedNotes} 篇笔记，可通过筛选或局部图谱缩小范围',
                              '${data.omittedNotes} notes hidden. Filter or focus on a note to narrow the graph.',
                            )
                          : state.truncated
                              ? text('关系较多，当前显示部分结果', 'Only part of the relationships are shown')
                              : text(
                                  '部分笔记尚未同步，关系可能不完整',
                                  'Some notes are not synced yet; relationships may be incomplete',
                                ),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          );
        },
      );

  /// 打开节点前先确认 view 仍然存活。
  ///
  /// 图谱拿到的是一份快照，从取数到点击之间文档可能已经被删除或移动到别处。
  /// 直接 `openPlugin` 会打开一个空壳页面，用户以为笔记还在。这里先问后端要
  /// 一次 view，不存在就提示并刷新图谱，把它从图上清掉。
  Future<void> _openNote(String id) async {
    final view = _source?.notes[id] ?? _scoped?.notes[id] ?? _visible?.notes[id];
    if (view == null) return;
    try {
      final verify = widget.verifyView;
      // 没注入校验函数时直接问后端；注入了就按注入的结果走。
      final alive = verify != null
          ? await verify(id)
          : (await ViewBackendService.getView(id)).toNullable();
      if (!mounted) return;
      if (alive == null) {
        _notifyMissingNote(view.name);
        unawaited(context.read<NoteGraphCubit>().refresh());
        return;
      }
      widget.onOpen(alive, null);
    } catch (_) {
      // 校验失败时不拦着用户，交给打开流程自己报错。
      if (!mounted) return;
      widget.onOpen(view, null);
    }
  }

  void _notifyMissingNote(String name) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          text(
            '《${name.isEmpty ? text('未命名', 'Untitled') : name}》已不在工作区，图谱已刷新',
            '“${name.isEmpty ? 'Untitled' : name}” is no longer in this workspace. The graph has been refreshed.',
          ),
        ),
      ),
    );
  }

  /// 过滤链：局部图谱（权重按跳距衰减）→ 孤立节点/段引用 → 名称筛选。
  /// 焦点笔记在任何筛选下都保留（与 Obsidian 的 localFile 行为一致）。
  NoteGraphLocalScope _computeVisible(NoteGraphData scoped) {
    final filter = _settings.filter;
    var result = NoteGraphLocalScope(data: scoped, weights: const {});
    if (_focus != null) {
      result = scoped.localScope(
        focus: _focus!,
        jumps: filter.jumps,
        backlinks: filter.backlinks,
        forelinks: filter.forelinks,
        interlinks: filter.interlinks,
      );
    }
    final base = result.data.filtered(
      query: filter.search,
      focus: _focus,
      showIsolated: filter.showOrphans || _focus != null,
      blocksOnly: filter.blocksOnly,
      limit: 1000,
    );
    // filtered() 会丢掉权重，这里按 id 重新挑回来。
    return NoteGraphLocalScope(
      data: base,
      weights: {
        for (final id in base.notes.keys)
          if (result.weights.containsKey(id)) id: result.weights[id]!,
      },
    );
  }

  Widget _empty(
    IconData icon,
    String title,
    String detail, {
    VoidCallback? onRetry,
  }) =>
      Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 44, color: Theme.of(context).hintColor),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(detail, textAlign: TextAlign.center),
              if (onRetry != null)
                TextButton(
                  onPressed: onRetry,
                  child: Text(text('重试', 'Retry')),
                ),
            ],
          ),
        ),
      );

  Widget _details(NoteGraphData graph, ViewPB? view, NoteGraphEdge? edge) {
    final cubit = context.read<NoteGraphCubit>();
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          ListTile(
            title: Text(text('引用详情', 'Reference details')),
            trailing: IconButton(
              tooltip: text('关闭详情', 'Close details'),
              icon: const Icon(Icons.close),
              onPressed: () => setState(() => _inspector = false),
            ),
          ),
          const Divider(height: 1),
          if (_space != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _allReferences
                          ? text('全部可访问引用', 'All accessible references')
                          : text('当前图谱范围内引用', 'References in this graph scope'),
                      maxLines: 2,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _allReferences = !_allReferences;
                      _edge = null;
                    }),
                    child: Text(
                      _allReferences
                          ? text('返回范围内引用', 'Scope references')
                          : text('查看全部引用', 'View all references'),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ListView(
              key: ValueKey((view?.id, edge?.key, _allReferences)),
              padding: const EdgeInsets.all(16),
              children: [
                if (view == null && edge == null)
                  Text(
                    text(
                      '选择笔记查看双向关系，或选择连线查看引用片段',
                      'Select a note to explore its links, or a connection to inspect passages.',
                    ),
                  ),
                if (view != null) ...[
                  Text(
                    view.name.isEmpty ? text('未命名', 'Untitled') : view.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (graph.spaces[graph.noteSpaceIds[view.id]] != null)
                    Text(
                      graph.spaces[graph.noteSpaceIds[view.id]]!.name,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      Text(
                        text(
                          '${graph.incomingTo(view.id).length} 篇引用它',
                          '${graph.incomingTo(view.id).length} incoming notes',
                        ),
                      ),
                      Text(
                        text(
                          '引用 ${graph.outgoingFrom(view.id).length} 篇',
                          '${graph.outgoingFrom(view.id).length} outgoing notes',
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        onPressed: () => widget.onOpen(view, null),
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: Text(text('打开笔记', 'Open note')),
                      ),
                      TextButton.icon(
                        onPressed: () => _filter(() => _focus = view.id),
                        icon: const Icon(Icons.center_focus_weak, size: 16),
                        label: Text(text('围绕此笔记', 'Focus on this note')),
                      ),
                    ],
                  ),
                  for (final incoming in [true, false]) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 16, bottom: 6),
                      child: Text(
                        incoming
                            ? text('引用此笔记', 'References to this note')
                            : text('本文引用', 'References from this note'),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    if (!graph.edges.any(
                      (edge) => (incoming ? edge.target : edge.source) == view.id,
                    ))
                      Text(
                        text('暂无引用', 'No references yet'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    for (final relation in graph.edges.where(
                      (edge) => (incoming ? edge.target : edge.source) == view.id,
                    ))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        leading: Icon(
                          incoming ? Icons.call_received : Icons.call_made,
                          size: 16,
                        ),
                        title: Text(
                          graph.notes[incoming ? relation.source : relation.target]!.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          text(
                                '${relation.occurrences} 处引用',
                                '${relation.occurrences} references',
                              ) +
                              (graph.spaces[
                                          graph.noteSpaceIds[incoming
                                              ? relation.source
                                              : relation.target]] ==
                                      null
                                  ? ''
                                  : ' · ${graph.spaces[graph.noteSpaceIds[incoming ? relation.source : relation.target]]!.name}'),
                        ),
                        onTap: () => _selectEdge(relation),
                      ),
                  ],
                ],
                if (edge != null) ...[
                  Text(
                    '${graph.notes[edge.source]!.name} → ${graph.notes[edge.target]!.name}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    text(
                      '${edge.occurrences} 处引用 · ${edge.blockReferences} 处指向段落',
                      '${edge.occurrences} references · ${edge.blockReferences} passage targets',
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final reference in edge.references.take(_referenceLimit))
                    Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              text('来源片段', 'Source passage'),
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                            _excerpt(cubit, edge.source, reference.srcBlockId),
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: TextButton(
                                onPressed: () => widget.onOpen(
                                  graph.notes[edge.source]!,
                                  reference.srcBlockId,
                                ),
                                child: Text(text('返回引用位置', 'Open source passage')),
                              ),
                            ),
                            const Divider(),
                            Text(
                              reference.dstBlockId.isEmpty
                                  ? text('引用整篇笔记', 'Whole-note reference')
                                  : text('目标片段', 'Target passage'),
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                            if (reference.dstBlockId.isNotEmpty)
                              _excerpt(cubit, edge.target, reference.dstBlockId),
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: TextButton(
                                onPressed: () => widget.onOpen(
                                  graph.notes[edge.target]!,
                                  reference.dstBlockId.isEmpty
                                      ? null
                                      : reference.dstBlockId,
                                ),
                                child: Text(
                                  reference.dstBlockId.isEmpty
                                      ? text('打开目标笔记', 'Open target note')
                                      : text('定位目标段落', 'Open target passage'),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (edge.references.length > _referenceLimit)
                    TextButton(
                      onPressed: () => setState(() => _referenceLimit += 20),
                      child: Text(text('查看更多引用片段', 'Show more passages')),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _excerpt(NoteGraphCubit cubit, String page, String block) =>
      FutureBuilder<String>(
        key: ValueKey((cubit.state.data, page, block)),
        future: cubit.excerpt(page, block),
        builder: (context, snapshot) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            snapshot.connectionState != ConnectionState.done
                ? text('正在读取片段…', 'Loading passage…')
                : snapshot.data?.isNotEmpty == true
                    ? snapshot.data!
                    : text('片段为空或暂不可用', 'Passage is empty or unavailable'),
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
}

class _CollapsedControls extends StatelessWidget {
  const _CollapsedControls({required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        child: IconButton(
          tooltip: noteGraphText(context, '图谱设置', 'Graph settings'),
          onPressed: onOpen,
          icon: const Icon(Icons.settings_outlined, size: 20),
        ),
      );
}

class _ZoomControls extends StatelessWidget {
  const _ZoomControls({
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onFit,
    required this.labels,
  });
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onFit;
  final (String, String, String) labels;

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: labels.$1,
              onPressed: onZoomIn,
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.add),
            ),
            IconButton(
              tooltip: labels.$2,
              onPressed: onZoomOut,
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.remove),
            ),
            IconButton(
              tooltip: labels.$3,
              onPressed: onFit,
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.center_focus_strong),
            ),
          ],
        ),
      );
}

extension on double {
  double sqrt() => this <= 0 ? 0 : math.sqrt(this);
}