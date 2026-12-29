import 'dart:math' as math;

import 'package:appflowy/plugins/knowledge_base/knowledge_base_document_detail.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/plugins/knowledge_graph/application/knowledge_graph_data.dart';
import 'package:appflowy/plugins/knowledge_graph/presentation/knowledge_graph_canvas.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:flutter/material.dart';

// Page types and colors from WeKnora's WikiBrowser legend.
const _types = {
  'summary': ('摘要', 'Summary', Color(0xFF0052D9)),
  'entity': ('实体', 'Entity', Color(0xFF2BA471)),
  'concept': ('概念', 'Concept', Color(0xFFE37318)),
  'synthesis': ('综合', 'Synthesis', Color(0xFF0594FA)),
  'comparison': ('对比', 'Comparison', Color(0xFFD54941)),
};

class KnowledgeBaseGraph extends StatefulWidget {
  const KnowledgeBaseGraph({
    super.key,
    required this.data,
    required this.loadPage,
    required this.onFocus,
    required this.onOpen,
  });

  final Map<String, dynamic> data;
  final Future<Map<String, dynamic>> Function(String) loadPage;
  final ValueChanged<String?> onFocus;
  final ValueChanged<Map<String, dynamic>> onOpen;

  @override
  State<KnowledgeBaseGraph> createState() => _KnowledgeBaseGraphState();
}

class _KnowledgeBaseGraphState extends State<KnowledgeBaseGraph> {
  final _canvas = GlobalKey<KnowledgeGraphCanvasState>();
  final _hiddenTypes = <String>{};
  final _colors = {
    for (final entry in _types.entries) entry.key: entry.value.$3,
  };
  bool _showArrows = true;
  bool _showUnlinked = true;
  bool _compactLegendOpen = false;
  String? _selectedId;
  Future<Map<String, dynamic>>? _preview;
  late Map<String, Map<String, dynamic>> _pages;
  late KnowledgeGraphData _visible;
  late int _unlinked;

  @override
  void initState() {
    super.initState();
    _readGraph();
  }

  @override
  void didUpdateWidget(KnowledgeBaseGraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data, widget.data)) _readGraph();
  }

  void _readGraph() {
    _pages = {
      for (final page
          in (widget.data['pages'] as List).cast<Map<String, dynamic>>())
        page['id'] as String: page,
    };
    _filter();
  }

  void _filter() {
    final nodes = <GraphNode>[
      for (final page
          in (widget.data['nodes'] as List).cast<Map<String, dynamic>>())
        if (!_hiddenTypes.contains(page['page_type']))
          GraphNode(
            id: page['id'] as String,
            label: page['title'] as String,
            entityType: page['page_type'] as String?,
            view:
                ViewPB(id: page['id'] as String, name: page['title'] as String),
          ),
    ];
    final ids = nodes.map((node) => node.id).toSet();
    final edges = <GraphEdge>[
      for (final edge
          in (widget.data['edges'] as List).cast<Map<String, dynamic>>())
        if (ids.contains(edge['source']) && ids.contains(edge['target']))
          GraphEdge(
            edge['source'] as String,
            edge['target'] as String,
            GraphEdgeKind.reference,
          ),
    ];
    final linked = edges.expand((edge) => [edge.source, edge.target]).toSet();
    _unlinked = nodes.length - linked.length;
    _visible = KnowledgeGraphData(
      nodes: _showUnlinked
          ? nodes
          : nodes.where((node) => linked.contains(node.id)).toList(),
      edges: edges,
    );
    if (!_visible.nodes.any((node) => node.id == _selectedId)) {
      _selectedId = null;
    }
  }

  void _select(String id) => setState(() {
        _selectedId = id;
        _compactLegendOpen = false;
        _preview = widget.loadPage(id);
      });

  Widget _previewCard(String id) {
    final style = KnowledgeBaseStyle.of(context);
    final page = _pages[id]!;
    final type = _types[page['page_type']];
    final neighbors = {
      for (final edge in _visible.edges)
        if (edge.source == id)
          edge.target
        else if (edge.target == id)
          edge.source,
    }..remove(id);
    return Card(
      margin: EdgeInsets.zero,
      elevation: 3,
      color: style.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: style.border),
      ),
      child: Column(
        children: [
          ListTile(
            title: Text(
              page['title'] as String,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: AFIconButton(
              tooltip: kbText(context, '关闭预览', 'Close preview'),
              icon: const Icon(Icons.close, size: 18),
              onPressed: () => setState(() => _selectedId = null),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: FutureBuilder<Map<String, dynamic>>(
              key: ValueKey(id),
              future: _preview,
              builder: (context, snapshot) {
                final detail = snapshot.data;
                final content = (detail?['content'] as String? ?? '').trim();
                final version = detail?['version'];
                return ListView(
                  primary: false,
                  padding: const EdgeInsets.all(16),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            children: [
                              if (type != null)
                                Chip(
                                  label:
                                      Text(kbText(context, type.$1, type.$2)),
                                ),
                              if (version is int && version > 0)
                                Chip(label: Text('V$version')),
                            ],
                          ),
                        ),
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: style.accent,
                            side: BorderSide(color: style.accent),
                          ),
                          onPressed: () => widget.onOpen(page),
                          child:
                              Text(kbText(context, '打开 Wiki 页面', 'Open Wiki page')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      kbText(
                        context,
                        '当前图中有 ${neighbors.length} 个邻居',
                        'Neighbors in this graph: ${neighbors.length}',
                      ),
                      style: style.caption,
                    ),
                    const SizedBox(height: 16),
                    if (snapshot.connectionState != ConnectionState.done)
                      const Center(child: CircularProgressIndicator())
                    else if (snapshot.hasError) ...[
                      Text(
                        kbError(context, snapshot.error),
                        style: style.label,
                      ),
                      TextButton(
                        onPressed: () => _select(id),
                        child: Text(kbText(context, '重试', 'Retry')),
                      ),
                    ] else if (detail?['status'] == 'awaiting_sync')
                      Text(kbText(context, '等待知识库同步', 'Awaiting sync'))
                    else if (content.isEmpty)
                      Text(
                        kbText(
                          context,
                          '此页面暂无正文。',
                          'This page has no content yet.',
                        ),
                        style: style.label,
                      )
                    else
                      knowledgeBaseMarkdown(
                        context,
                        content,
                        imageBuilder: (url, attributes) {
                          final uri = Uri.tryParse(url);
                          final label = attributes['alt'] ?? '';
                          if (uri == null ||
                              uri.host.isEmpty ||
                              !const {'http', 'https'}.contains(uri.scheme)) {
                            return Text(label);
                          }
                          return Image.network(
                            url,
                            semanticLabel: label,
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => Text(label),
                          );
                        },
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

  Widget _legend() {
    final style = KnowledgeBaseStyle.of(context);
    final focused = widget.data['center'] != null;
    Widget action(
      Widget icon,
      String title,
      VoidCallback onTap, {
      bool? selected,
    }) =>
        Semantics(
          button: true,
          selected: selected,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 10),
              child: Row(
                children: [
                  SizedBox(width: 18, child: icon),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      style: style.caption.copyWith(color: style.secondary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
    return Card(
      margin: EdgeInsets.zero,
      elevation: 3,
      shadowColor: Colors.black26,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: style.border),
      ),
      color: style.surface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final entry in _types.entries)
              action(
                Icon(
                  Icons.circle,
                  size: 9,
                  color: _hiddenTypes.contains(entry.key)
                      ? style.muted
                      : entry.value.$3,
                ),
                kbText(context, entry.value.$1, entry.value.$2),
                () => setState(() {
                  if (!_hiddenTypes.remove(entry.key)) {
                    _hiddenTypes.add(entry.key);
                  }
                  _filter();
                }),
                selected: !_hiddenTypes.contains(entry.key),
              ),
            const Divider(),
            if (_unlinked > 0)
              action(
                Icon(
                  _showUnlinked
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 16,
                ),
                _showUnlinked
                    ? kbText(
                        context,
                        '隐藏无关联页面（$_unlinked）',
                        'Hide unlinked ($_unlinked)',
                      )
                    : kbText(
                        context,
                        '显示无关联页面（$_unlinked）',
                        'Show unlinked ($_unlinked)',
                      ),
                () => setState(() {
                  _showUnlinked = !_showUnlinked;
                  _filter();
                }),
              ),
            action(
              const Icon(Icons.center_focus_strong_outlined, size: 16),
              kbText(context, '适应屏幕', 'Fit to screen'),
              () => _canvas.currentState?.fit(),
            ),
            action(
              Icon(
                _showArrows
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 16,
              ),
              _showArrows
                  ? kbText(context, '隐藏箭头', 'Hide arrows')
                  : kbText(context, '显示箭头', 'Show arrows'),
              () => setState(() => _showArrows = !_showArrows),
            ),
            if (focused)
              action(
                const Icon(Icons.undo, size: 16),
                kbText(context, '返回全库概览', 'Back to overview'),
                () => widget.onFocus(null),
              ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    focused
                        ? kbText(context, '页面邻域', 'Page neighborhood')
                        : kbText(context, '全库概览', 'Library overview'),
                    style: style.caption,
                  ),
                  Text(
                    kbText(
                      context,
                      '${_visible.nodes.length}/${_pages.length} 个节点',
                      '${_visible.nodes.length}/${_pages.length} nodes',
                    ),
                    style: style.label,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxWidth < 560;
        final selected = _selectedId;
        final previewWidth =
            math.min(360.0, math.max(0.0, bounds.maxWidth - 28));
        final showLegend = selected == null || bounds.maxWidth >= 840;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (_visible.nodes.isEmpty)
              Center(
                child: Text(
                  kbText(context, '当前视图没有节点', 'No nodes in this view'),
                  style: style.label,
                ),
              )
            else
              KnowledgeGraphCanvas(
                key: _canvas,
                data: _visible,
                showLabels: true,
                selectedId: selected ?? widget.data['center'] as String?,
                typeColors: _colors,
                showArrows: _showArrows,
                onOpen: (node) => _select(node.id),
              ),
            Positioned(
              left: 14,
              top: 8,
              width: math.min(270, bounds.maxWidth * 0.62),
              child: Autocomplete<Map<String, dynamic>>(
                displayStringForOption: (page) => page['title'] as String,
                optionsBuilder: (value) {
                  final query = value.text.trim().toLowerCase();
                  return _pages.values
                      .where(
                        (page) => (page['title'] as String)
                            .toLowerCase()
                            .contains(query),
                      )
                      .take(50);
                },
                onSelected: (page) => widget.onFocus(page['id'] as String),
                optionsViewBuilder: (context, select, options) => Align(
                  alignment: AlignmentDirectional.topStart,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Material(
                      color: style.surface,
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      elevation: 6,
                      shadowColor: Colors.black26,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 200),
                        child: SingleChildScrollView(
                          primary: false,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final (index, page) in options.indexed)
                                _GraphSearchOption(
                                  key: ValueKey(page['id']),
                                  title: page['title'] as String,
                                  highlighted: index ==
                                      AutocompleteHighlightedOption.of(context),
                                  onTap: () => select(page),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                fieldViewBuilder: (context, controller, focus, submit) =>
                    TextField(
                  controller: controller,
                  focusNode: focus,
                  onSubmitted: (_) => submit(),
                  style: style.label,
                  decoration: InputDecoration(
                    hintText:
                        kbText(context, '搜索 Wiki 页面…', 'Search Wiki pages…'),
                    filled: true,
                    fillColor: style.surface,
                    isDense: true,
                    prefixIconConstraints: const BoxConstraints(minWidth: 36),
                    contentPadding: const EdgeInsets.symmetric(vertical: 9),
                    prefixIcon: const Icon(Icons.search, size: 18),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: style.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: style.accent),
                    ),
                  ),
                ),
              ),
            ),
            if (compact && showLegend)
              Positioned(
                right: 10,
                top: 8,
                child: AFIconButton.filledTonal(
                  tooltip: kbText(context, '图例', 'Legend'),
                  icon: const Icon(Icons.tune),
                  onPressed: () =>
                      setState(() => _compactLegendOpen = !_compactLegendOpen),
                ),
              ),
            if (showLegend && (!compact || _compactLegendOpen))
              Positioned(
                right: selected == null ? 14 : previewWidth + 24,
                top: compact ? 54 : 16,
                width: 188,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight:
                        math.max(0, bounds.maxHeight - (compact ? 66 : 32)),
                  ),
                  child: _legend(),
                ),
              ),
            if (selected != null)
              Positioned(
                top: compact ? 54 : 16,
                bottom: 14,
                right: 14,
                width: previewWidth,
                child: _previewCard(selected),
              ),
          ],
        );
      },
    );
  }
}

class _GraphSearchOption extends StatefulWidget {
  const _GraphSearchOption({
    super.key,
    required this.title,
    required this.highlighted,
    required this.onTap,
  });

  final String title;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  State<_GraphSearchOption> createState() => _GraphSearchOptionState();
}

class _GraphSearchOptionState extends State<_GraphSearchOption> {
  @override
  void didUpdateWidget(_GraphSearchOption oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.highlighted && !oldWidget.highlighted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.highlighted) {
          Scrollable.ensureVisible(context, alignment: 0.5);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Ink(
      color: widget.highlighted ? Theme.of(context).focusColor : null,
      child: InkWell(
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child:
              Text(widget.title, style: KnowledgeBaseStyle.of(context).label),
        ),
      ),
    );
  }
}
