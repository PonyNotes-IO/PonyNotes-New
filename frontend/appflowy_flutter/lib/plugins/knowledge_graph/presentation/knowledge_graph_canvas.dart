import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:appflowy/plugins/knowledge_graph/application/knowledge_graph_data.dart';
import 'package:appflowy/plugins/knowledge_graph/knowledge_graph_strings.dart';
import 'package:appflowy/plugins/knowledge_graph/presentation/knowledge_graph_layout.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';

class KnowledgeGraphCanvas extends StatefulWidget {
  const KnowledgeGraphCanvas({
    super.key,
    required this.data,
    required this.showLabels,
    required this.onOpen,
    this.selectedId,
    this.layoutCacheKey,
    this.typeColors,
    this.showArrows = true,
  });

  final KnowledgeGraphData data;
  final bool showLabels;
  final ValueChanged<GraphNode> onOpen;
  final String? layoutCacheKey;
  final String? selectedId;
  final Map<String, Color>? typeColors;
  final bool showArrows;

  @override
  State<KnowledgeGraphCanvas> createState() => KnowledgeGraphCanvasState();
}

class KnowledgeGraphCanvasState extends State<KnowledgeGraphCanvas>
    with SingleTickerProviderStateMixin {
  final _transform = TransformationController();
  double _scale = 1;
  late final Ticker _springTicker;
  Map<String, Offset> _positions = {};
  List<List<String>> _groups = const [];
  final _knownPositions = <String, Offset>{};
  Map<String, Offset> _anchors = {};
  final _velocities = <String, Offset>{};
  Map<GraphEdge, double> _restLengths = {};
  Duration? _lastFrame;
  int? _dragPointer;
  String? _dragged;
  Offset _pointerStart = Offset.zero;
  Offset _grabOffset = Offset.zero;
  bool _didDrag = false;
  Size _sceneSize = const Size(800, 600);
  Size _viewport = Size.zero;
  String? _hovered;
  int _layoutVersion = 0;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_updateContourScale);
    _springTicker = createTicker(_animateSprings);
    _layout();
  }

  @override
  void didUpdateWidget(KnowledgeGraphCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.layoutCacheKey != widget.layoutCacheKey) {
      _positions = {};
      _knownPositions.clear();
    }
    if (!identical(oldWidget.data, widget.data) ||
        oldWidget.layoutCacheKey != widget.layoutCacheKey) {
      _layout();
    }
  }

  void _updateContourScale() {
    // The viewer scales X and Y uniformly, but fit() leaves Z at 1.
    final scale = _transform.value.entry(0, 0);
    if (widget.typeColors != null && scale != _scale) {
      setState(() => _scale = scale);
    }
  }

  Future<void> _layout() async {
    final version = ++_layoutVersion;
    final firstLayout = _positions.isEmpty;
    final oldPositions = <String, Offset>{..._knownPositions, ..._positions};
    if (oldPositions.isEmpty && widget.layoutCacheKey != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(widget.layoutCacheKey!);
        final saved = raw == null ? null : jsonDecode(raw);
        if (saved is Map) {
          for (final entry in saved.entries) {
            final xy = entry.value;
            if (entry.key is String &&
                xy is List &&
                xy.length == 2 &&
                xy[0] is num &&
                xy[1] is num) {
              final point =
                  Offset((xy[0] as num).toDouble(), (xy[1] as num).toDouble());
              if (point.dx.isFinite && point.dy.isFinite) {
                oldPositions[entry.key as String] = point;
              }
            }
          }
        }
      } catch (_) {/* Derived layout can always be rebuilt. */}
    }
    if (!mounted || version != _layoutVersion) return;
    _knownPositions.addAll(oldPositions);
    _springTicker.stop();
    _dragPointer = null;
    _dragged = null;
    final ids = widget.data.nodes.map((node) => node.id).toList();
    final edges =
        widget.data.edges.map((edge) => (edge.source, edge.target)).toList();
    final groups = widget.typeColors != null
        ? wikiGraphGroups(ids, edges)
        : const <List<String>>[];
    final positions = await compute(
      layoutKnowledgeGraph,
      GraphLayoutInput(ids, edges, groups: groups),
    );
    if (!mounted || version != _layoutVersion) return;
    final retained = widget.data.nodes
        .map((node) => node.id)
        .where(oldPositions.containsKey)
        .toSet();
    for (final id in retained) {
      positions[id] = oldPositions[id]!;
    }
    for (final id
        in positions.keys.where((id) => !retained.contains(id)).toList()) {
      final neighbors = widget.data.edges
          .where((edge) => edge.source == id || edge.target == id)
          .map((edge) => edge.source == id ? edge.target : edge.source)
          .where(retained.contains)
          .toList();
      if (neighbors.isNotEmpty) {
        positions[id] =
            neighbors.map((id) => positions[id]!).reduce((a, b) => a + b) /
                    neighbors.length.toDouble() +
                const Offset(35, 35);
      }
    }
    setState(() {
      _positions = positions;
      _groups = groups;
      _anchors = Map.of(positions);
      _velocities.clear();
      _restLengths = {
        for (final edge in widget.data.edges)
          if (positions.containsKey(edge.source) &&
              positions.containsKey(edge.target))
            edge: (positions[edge.target]! - positions[edge.source]!).distance,
      };
      _hovered = null;
      _sceneSize = Size(
        positions.values.fold(360.0, (v, p) => math.max(v, p.dx)) + 180,
        positions.values.fold(240.0, (v, p) => math.max(v, p.dy)) + 120,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (firstLayout) fit();
      if (retained.isEmpty && !MediaQuery.disableAnimationsOf(context)) {
        _startSprings();
      }
      unawaited(_saveLayout());
    });
  }

  Future<void> _saveLayout() async {
    final key = widget.layoutCacheKey;
    if (key == null || _positions.isEmpty) return;
    _knownPositions.addAll(_positions);
    final encoded = jsonEncode({
      for (final entry in _knownPositions.entries)
        entry.key: [entry.value.dx, entry.value.dy],
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, encoded);
    } catch (_) {/* A layout write must not affect the graph. */}
  }

  Future<void> updatePositions(Map<String,dynamic> positions) async {
    final updates=<String,Offset>{};
    for(final entry in positions.entries) {
      final value=entry.value;
      if(!_positions.containsKey(entry.key) || value is! List || value.length!=2 || value.any((v)=>v is! num || !v.isFinite))throw const FormatException('图谱节点或坐标无效');
      updates[entry.key]=Offset((value[0] as num).toDouble(),(value[1] as num).toDouble());
    }
    _springTicker.stop();
    setState(() {_positions.addAll(updates);_anchors=Map.of(_positions);});
    await _saveLayout();
  }

  void _startSprings() {
    if (!_springTicker.isActive) {
      _lastFrame = null;
      _springTicker.start();
    }
  }

  void _animateSprings(Duration elapsed) {
    final seconds = _lastFrame == null
        ? 1 / 60
        : (elapsed - _lastFrame!).inMicroseconds /
            Duration.microsecondsPerSecond;
    _lastFrame = elapsed;
    // Small, bounded time steps keep the springs stable after a slow frame.
    final duration = seconds.clamp(0.0, 1 / 30);
    final steps = math.max(1, (duration * 120).ceil());
    final dt = duration / steps;
    final next = Map.of(_positions);
    final ids = next.keys.toList();
    var maxForce = 0.0;
    var maxSpeed = 0.0;
    for (var step = 0; step < steps; step++) {
      final repulsion = knowledgeGraphRepulsion(next.values.toList());
      final forces = {
        for (var i = 0; i < ids.length; i++)
          ids[i]: (_anchors[ids[i]]! - next[ids[i]]!) *
                  (ids[i] == _dragged ? 180 : 42) +
              repulsion[i] * 200,
      };
      for (final entry in _restLengths.entries) {
        final edge = entry.key;
        final delta = next[edge.target]! - next[edge.source]!;
        final distance = delta.distance;
        if (distance < 0.001) continue;
        final force = delta / distance * ((distance - entry.value) * 32);
        forces[edge.source] = forces[edge.source]! + force;
        forces[edge.target] = forces[edge.target]! - force;
      }
      maxForce = 0;
      maxSpeed = 0;
      for (final id in next.keys) {
        final force = forces[id]!;
        final damping = id == _dragged ? 18.0 : 10.0;
        final velocity = ((_velocities[id] ?? Offset.zero) + force * dt) *
            math.exp(-damping * dt);
        _velocities[id] = velocity;
        next[id] = next[id]! + velocity * dt;
        maxForce = math.max(maxForce, force.distance);
        maxSpeed = math.max(maxSpeed, velocity.distance);
      }
    }
    setState(() => _positions = next);
    if (maxSpeed < 0.4 && maxForce < 0.6) {
      _springTicker.stop();
      _velocities.clear();
      unawaited(_saveLayout());
    }
  }

  void _pointerDown(PointerDownEvent event) {
    if (_dragPointer != null || event.buttons != kPrimaryButton) return;
    _didDrag = false;
    final point = _transform.toScene(event.localPosition);
    final node = _hit(point);
    if (node == null) return;
    setState(() {
      _dragPointer = event.pointer;
      _dragged = _hovered = node.id;
      _anchors[node.id] = _positions[node.id]!;
      _velocities[node.id] = Offset.zero;
      _pointerStart = event.localPosition;
      _grabOffset = point - _positions[node.id]!;
    });
  }

  void _pointerMove(PointerMoveEvent event) {
    if (event.pointer != _dragPointer) return;
    if (!_didDrag && (event.localPosition - _pointerStart).distance < 4) return;
    _didDrag = true;
    final target = _transform.toScene(event.localPosition) - _grabOffset;
    _anchors[_dragged!] = target;
    if (MediaQuery.disableAnimationsOf(context)) {
      _springTicker.stop();
      _velocities.clear();
      setState(() => _positions = {..._positions, _dragged!: target});
    } else {
      _startSprings();
    }
  }

  void _pointerEnd(PointerEvent event) {
    if (event.pointer != _dragPointer) return;
    setState(() {
      _dragPointer = null;
      _dragged = null;
    });
    if (_didDrag) {
      unawaited(_saveLayout());
      if (!MediaQuery.disableAnimationsOf(context)) _startSprings();
    }
  }

  void fit() {
    if (_viewport.isEmpty || _positions.isEmpty) return;
    var bounds =
        Rect.fromPoints(_positions.values.first, _positions.values.first);
    for (final point in _positions.values) {
      bounds = bounds.expandToInclude(Rect.fromPoints(point, point));
    }
    bounds = bounds.inflate(100);
    final scale = math
        .min(
          _viewport.width / bounds.width,
          _viewport.height / bounds.height,
        )
        .clamp(0.02, 1.4);
    _transform.value = Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(
        _viewport.width / 2 - bounds.center.dx * scale,
        _viewport.height / 2 - bounds.center.dy * scale,
        0,
      );
  }

  void zoom(double factor) {
    final current = _transform.value.getMaxScaleOnAxis();
    final next = (current * factor).clamp(0.02, 5.0);
    final point = _transform.toScene(_viewport.center(Offset.zero));
    _transform.value = Matrix4.diagonal3Values(next, next, 1)
      ..setTranslationRaw(
        _viewport.width / 2 - point.dx * next,
        _viewport.height / 2 - point.dy * next,
        0,
      );
  }

  GraphNode? _hit(Offset point) {
    for (final node in widget.data.nodes.reversed) {
      final position = _positions[node.id];
      if (position == null) continue;
      if ((point - position).distance <= 15 ||
          widget.showLabels &&
              Rect.fromCenter(
                center: position + const Offset(0, 23),
                width: 150,
                height: 20,
              ).contains(point)) {
        return node;
      }
    }
    return null;
  }

  @override
  void dispose() {
    unawaited(_saveLayout());
    _layoutVersion++;
    _springTicker.dispose();
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textStyle =
        Theme.of(context).textTheme.bodyMedium ?? const TextStyle(fontSize: 14);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (size != _viewport) {
          _viewport = size;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) fit();
          });
        }
        return MouseRegion(
          cursor: _dragged != null
              ? SystemMouseCursors.grabbing
              : _hovered == null
                  ? SystemMouseCursors.grab
                  : SystemMouseCursors.click,
          onHover: (event) {
            final id = _hit(_transform.toScene(event.localPosition))?.id;
            if (id != _hovered) setState(() => _hovered = id);
          },
          onExit: (_) {
            if (_hovered != null && _dragged == null) {
              setState(() => _hovered = null);
            }
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _pointerDown,
            onPointerMove: _pointerMove,
            onPointerUp: _pointerEnd,
            onPointerCancel: _pointerEnd,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) {
                if (_didDrag) return;
                final node = _hit(_transform.toScene(details.localPosition));
                if (node != null) widget.onOpen(node);
              },
              child: ClipRect(
                child: InteractiveViewer(
                  transformationController: _transform,
                  panEnabled: _dragged == null,
                  scaleEnabled: _dragged == null,
                  constrained: false,
                  minScale: 0.02,
                  maxScale: 5,
                  boundaryMargin: const EdgeInsets.all(double.infinity),
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: _sceneSize,
                      painter: _GraphPainter(
                        data: widget.data,
                        positions: _positions,
                        groups: _groups,
                        scale: _scale,
                        groupFill:
                            Theme.of(context).brightness == Brightness.dark
                                ? const Color(0x732C2C2C)
                                : const Color(0xFFF9F9F9),
                        nodeColor:
                            Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFFB8B8B8)
                                : const Color(0xFF626262),
                        textStyle: textStyle,
                        typeColors: widget.typeColors,
                        showArrows: widget.showArrows,
                        lineColor: widget.typeColors != null
                            ? const Color(0xFFAEB5C0).withValues(alpha: 0.45)
                            : Theme.of(context).brightness == Brightness.dark
                                ? const Color(0xFF747474)
                                : const Color(0xFFAAAAAA),
                        highlight: Theme.of(context).colorScheme.primary,
                        hovered: _hovered ?? widget.selectedId,
                        labels: widget.showLabels,
                        unnamed: graphText(context, 'untitled'),
                        onOpen: widget.onOpen,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _GraphPainter extends CustomPainter {
  _GraphPainter({
    required this.data,
    required this.positions,
    required this.groups,
    required this.groupFill,
    required this.scale,
    required this.nodeColor,
    required this.textStyle,
    required this.lineColor,
    required this.highlight,
    required this.hovered,
    required this.labels,
    required this.unnamed,
    required this.onOpen,
    required this.typeColors,
    required this.showArrows,
  });

  final KnowledgeGraphData data;
  final Map<String, Offset> positions;
  final List<List<String>> groups;
  final Color groupFill;
  final double scale;
  final Map<String, Color>? typeColors;
  final bool showArrows;
  final Color nodeColor;
  final TextStyle textStyle;
  final Color lineColor;
  final Color highlight;
  final String? hovered;
  final bool labels;
  final String unnamed;
  final ValueChanged<GraphNode> onOpen;

  static final _circleSamples = List.generate(
    24,
    (i) => Offset.fromDirection(2 * math.pi * i / 24),
  );

  static double _wikiNodeRadius(int links) =>
      (4 + 1.8 * math.sqrt(links)).clamp(5.0, 20.0);

  // WeKnora takes the hull of padded node disks and rounds its corners.
  Path _clusterOutline(List<String> group, Map<String, Set<String>> linked) {
    final padding = math.min(22 / scale, 60.0);
    final points = <Offset>[];
    for (final id in group) {
      final radius = _wikiNodeRadius(linked[id]?.length ?? 0) + padding;
      final center = positions[id]!;
      for (final direction in _circleSamples) {
        points.add(center + direction * radius);
      }
    }
    points.sort(
      (a, b) => a.dx == b.dx ? a.dy.compareTo(b.dy) : a.dx.compareTo(b.dx),
    );
    List<Offset> half(Iterable<Offset> points) {
      final hull = <Offset>[];
      for (final point in points) {
        while (hull.length >= 2) {
          final a = hull.last - hull[hull.length - 2];
          final b = point - hull.last;
          if (a.dx * b.dy - a.dy * b.dx > 0) break;
          hull.removeLast();
        }
        hull.add(point);
      }
      return hull..removeLast();
    }

    final hull = [...half(points), ...half(points.reversed)];
    final path = Path()..moveTo(hull.first.dx, hull.first.dy);
    for (var i = 0; i < hull.length; i++) {
      final p = hull[i];
      final next = hull[(i + 1) % hull.length];
      final reach = (next - p).distance * 0.36;
      final out = next - hull[(i - 1) % hull.length];
      final into = hull[(i + 2) % hull.length] - p;
      final c1 = p + out * (reach / out.distance);
      final c2 = next - into * (reach / into.distance);
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, next.dx, next.dy);
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final neighbors = {hovered};
    final linked = <String, Set<String>>{};
    for (final edge in data.edges) {
      if (typeColors != null) {
        (linked[edge.source] ??= {}).add(edge.target);
        (linked[edge.target] ??= {}).add(edge.source);
      }
      if (edge.source == hovered) neighbors.add(edge.target);
      if (edge.target == hovered) neighbors.add(edge.source);
    }
    final fill = Paint()..color = groupFill;
    for (final group in groups) {
      if (group.length > 1) {
        canvas.drawPath(_clusterOutline(group, linked), fill);
      }
    }
    final line = Paint()..strokeCap = StrokeCap.round;
    final lanes = <(String, String), int>{};
    for (final edge in data.edges) {
      final a = positions[edge.source];
      final b = positions[edge.target];
      if (a == null || b == null) continue;
      final active = edge.source == hovered || edge.target == hovered;
      line.color = active
          ? highlight
          : hovered != null
              ? lineColor.withValues(alpha: 0.3)
              : lineColor;
      line.strokeWidth = active ? 2.2 : 1.4;
      if (edge.kind == GraphEdgeKind.relation) {
        final delta = b - a;
        if (delta.distance < 1) continue;
        final direction = delta / delta.distance;
        final normal = Offset(-direction.dy, direction.dx);
        final pair = edge.source.compareTo(edge.target) < 0
            ? (edge.source, edge.target)
            : (edge.target, edge.source);
        final lane =
            lanes.update(pair, (value) => value + 1, ifAbsent: () => 1);
        final control = (a + b) / 2 + normal * (22 * lane.toDouble());
        final end = b - (b - control) / (b - control).distance * 12;
        final path = Path()
          ..moveTo(a.dx, a.dy)
          ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
        line.style = PaintingStyle.stroke;
        canvas.drawPath(path, line);
        line.style = PaintingStyle.fill;
        final angle = math.atan2(end.dy - control.dy, end.dx - control.dx);
        canvas.drawPath(
          Path()
            ..moveTo(end.dx, end.dy)
            ..lineTo(
              end.dx - 8 * math.cos(angle - 0.45),
              end.dy - 8 * math.sin(angle - 0.45),
            )
            ..lineTo(
              end.dx - 8 * math.cos(angle + 0.45),
              end.dy - 8 * math.sin(angle + 0.45),
            )
            ..close(),
          line,
        );
        if (labels || active) {
          final label = TextPainter(
            text: TextSpan(
              text: edge.label,
              style: textStyle.copyWith(fontSize: 11, color: line.color),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
            ellipsis: '…',
          )..layout(maxWidth: 130);
          label.paint(
            canvas,
            (a + b) / 4 +
                control / 2 +
                Offset(-label.width / 2, -label.height - 3),
          );
          label.dispose();
        }
      } else {
        canvas.drawLine(a, b, line);
        if (showArrows &&
            edge.kind == GraphEdgeKind.reference &&
            (b - a).distance > 28) {
          void arrow(Offset from, Offset to) {
            final direction = (to - from) / (to - from).distance;
            final end = to - direction * 12;
            final normal = Offset(-direction.dy, direction.dx);
            canvas.drawPath(
              Path()
                ..moveTo(end.dx, end.dy)
                ..lineTo(
                  (end - direction * 7 + normal * 3).dx,
                  (end - direction * 7 + normal * 3).dy,
                )
                ..lineTo(
                  (end - direction * 7 - normal * 3).dx,
                  (end - direction * 7 - normal * 3).dy,
                )
                ..close(),
              line,
            );
          }

          arrow(a, b);
          if (edge.bidirectional) arrow(b, a);
        }
      }
    }
    for (final node in data.nodes) {
      final position = positions[node.id];
      if (position == null) continue;
      final active = hovered == node.id;
      final faded = hovered != null && !neighbors.contains(node.id);
      const entityColors = {
        'Person': Color(0xFF4C88D4),
        'Organization': Color(0xFF8B6DCD),
        'Location': Color(0xFF39A38B),
        'Product': Color(0xFFD28745),
        'Event': Color(0xFFD46F88),
        'Date': Color(0xFF7B8D55),
        'Work': Color(0xFF5A9DAF),
        'Concept': Color(0xFFB18B36),
        'Resource': Color(0xFF7C86C1),
        'Category': Color(0xFFAA7FAD),
        'Operation': Color(0xFFAF7661),
      };
      final color = active
          ? highlight
          : (typeColors ?? entityColors)[node.entityType] ?? nodeColor;
      final radius = typeColors == null
          ? (node.entityType == null ? 7.0 : 10.0)
          : _wikiNodeRadius(linked[node.id]?.length ?? 0);
      if (active) {
        canvas.drawCircle(
          position,
          15,
          Paint()..color = highlight.withValues(alpha: 0.12),
        );
      }
      canvas.drawCircle(
        position,
        radius,
        Paint()..color = color.withValues(alpha: faded ? 0.25 : 1),
      );
      if (labels || active) {
        final painter = TextPainter(
          text: TextSpan(
            text: node.label.isEmpty ? unnamed : node.label,
            style: textStyle.copyWith(
              fontSize: 13,
              color: faded
                  ? textStyle.color?.withValues(alpha: 0.25)
                  : active
                      ? highlight
                      : textStyle.color,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 150);
        painter.paint(canvas, position + Offset(-painter.width / 2, 15));
        painter.dispose();
      }
    }
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) => [
        for (final node in data.nodes)
          if (positions.containsKey(node.id))
            CustomPainterSemantics(
              rect: Rect.fromCenter(
                center: positions[node.id]!,
                width: 150,
                height: 60,
              ),
              properties: SemanticsProperties(
                label: node.label.isEmpty ? unnamed : node.label,
                button: true,
                textDirection: TextDirection.ltr,
                onTap: () => onOpen(node),
              ),
            ),
      ];

  @override
  bool shouldRepaint(_GraphPainter oldDelegate) => true;

  @override
  bool shouldRebuildSemantics(_GraphPainter oldDelegate) =>
      !identical(data, oldDelegate.data) ||
      !identical(positions, oldDelegate.positions);
}
