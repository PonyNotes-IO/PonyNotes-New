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

import 'package:flutter/services.dart';
import 'graph_controls.dart';
import 'graph_settings.dart';

part 'graph_paint.dart';

class KnowledgeGraphCanvas extends StatefulWidget {
  const KnowledgeGraphCanvas({
    super.key,
    required this.data,
    required this.showLabels,
    required this.onOpen,
    this.selectedId,
    this.layoutCacheKey,
    this.typeColors,
    this.showArrows = false,
    this.options = const GraphSettings(),
    this.onLocal,
  });

  final GraphSettings options;
  final ValueChanged<GraphNode>? onLocal;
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
    with TickerProviderStateMixin {
  final _focus = FocusNode();
  final _hitRegions = _GraphHits();

  @visibleForTesting
  Set<String> get paintedTitleIds =>
      _hitRegions.titles.keys.map((node) => node.id).toSet();

  Timer? _relayout;
  late final _playback = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
    value: 1,
  );
  late final _hover = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
  );
  String? _active;
  List<GraphNode> _timeline = const [];
  bool get _wiki => widget.typeColors != null;
  void _redraw() => setState(() {});
  void _highlight(String? id) {
    if (_hovered == id) return;
    setState(() {
      _hovered = id;
      if (id != null) _active = id;
    });
    if (_wiki || MediaQuery.disableAnimationsOf(context)) {
      _hover.value = id == null ? 0 : 1;
    } else if (id == null) {
      _hover.reverse();
    } else {
      _hover.forward();
    }
  }

  void play() {
    _timeline = widget.data.nodes.toList()
      ..sort((a, b) {
        final order = a.view.createTime.compareTo(b.view.createTime);
        return order != 0 ? order : a.id.compareTo(b.id);
      });
    _highlight(null);
    _playback.forward(from: 0);
  }

  KnowledgeGraphData get _frame {
    if (_playback.value == 1 || _timeline.isEmpty) return widget.data;
    final nodes =
        _timeline.take((_timeline.length * _playback.value).ceil()).toList();
    final ids = nodes.map((n) => n.id).toSet();
    return KnowledgeGraphData(
      nodes: nodes,
      edges: widget.data.edges
          .where((e) => ids.contains(e.source) && ids.contains(e.target))
          .toList(),
    );
  }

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
    _playback.addListener(_redraw);
    _hover.addListener(_redraw);
    _transform.addListener(_updateTransform);
    _springTicker = createTicker(_animateSprings);
    _layout();
  }

  @override
  void didUpdateWidget(KnowledgeGraphCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = oldWidget.layoutCacheKey != widget.layoutCacheKey;
    final physics = oldWidget.options.forces != widget.options.forces;
    if (changed || physics || !identical(oldWidget.data, widget.data)) {
      _relayout?.cancel();
      _playback.value = 1;
      _timeline = const [];
      _hovered = _active = null;
      _hover.value = 0;
      if (changed) {
        _positions = {};
        _knownPositions.clear();
        _groups = const [];
      }
      if (physics && !changed && identical(oldWidget.data, widget.data)) {
        _layoutVersion++;
        _relayout = Timer(
          const Duration(milliseconds: 90),
          () => _layout(reflow: true),
        );
      } else {
        _layout(reflow: physics);
      }
    }
  }

  void _updateTransform() {
    final scale = _transform.value.entry(0, 0);
    if (!_wiki || scale != _scale) {
      setState(() => _scale = scale);
    }
  }

  Future<void> _layout({bool reflow = false}) async {
    final version = ++_layoutVersion;
    final firstLayout = _positions.isEmpty;
    if (reflow) _knownPositions.clear();
    final oldPositions = reflow
        ? <String, Offset>{}
        : <String, Offset>{..._knownPositions, ..._positions};
    if (!reflow && oldPositions.isEmpty && widget.layoutCacheKey != null) {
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
    final positions = ids.every(oldPositions.containsKey)
        ? <String, Offset>{}
        : await compute(
            layoutKnowledgeGraph,
            GraphLayoutInput(
              ids,
              edges,
              groups: groups,
              forces: _wiki ? null : widget.options.forces,
            ),
          );
    if (!mounted || version != _layoutVersion) return;
    final retained = widget.data.nodes
        .map((node) => node.id)
        .where(oldPositions.containsKey)
        .toSet();
    for (final id in retained) {
      positions[id] = oldPositions[id]!;
    }
    // Spread new siblings around retained neighbors instead of stacking them.
    if (retained.isNotEmpty && retained.length != ids.length) {
      final seeds = <String, List<Offset>>{};
      for (final (a, b) in edges) {
        if (retained.contains(a) && !retained.contains(b)) {
          (seeds[b] ??= []).add(positions[a]!);
        }
        if (retained.contains(b) && !retained.contains(a)) {
          (seeds[a] ??= []).add(positions[b]!);
        }
      }
      var i = 0;
      for (final entry in seeds.entries) {
        final points = entry.value;
        positions[entry.key] =
            points.reduce((a, b) => a + b) / points.length.toDouble() +
                Offset.fromDirection(i++ * 2.4, 100);
      }
    }
    setState(() {
      _hitRegions.clear();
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
      if (!mounted || version != _layoutVersion) return;
      if (firstLayout || !_wiki) fit();
      if ((retained.isEmpty || retained.length != ids.length) &&
          !MediaQuery.disableAnimationsOf(context)) {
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

  Future<void> updatePositions(Map<String, dynamic> positions) async {
    final updates = <String, Offset>{};
    for (final entry in positions.entries) {
      final value = entry.value;
      if (!_positions.containsKey(entry.key) ||
          value is! List ||
          value.length != 2 ||
          value.any((v) => v is! num || !v.isFinite)) {
        throw const FormatException('图谱节点或坐标无效');
      }
      updates[entry.key] =
          Offset((value[0] as num).toDouble(), (value[1] as num).toDouble());
    }
    _springTicker.stop();
    setState(() {
      _positions.addAll(updates);
      _anchors = Map.of(_positions);
    });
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
      final repulsion = knowledgeGraphRepulsion(
        next.values.toList(),
        strength: _wiki ? 1 : widget.options.forces.repelStrength,
      );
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
        final force = delta /
            distance *
            ((distance - entry.value) *
                32 *
                (_wiki ? 1 : widget.options.forces.linkStrength));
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
    if (!_wiki) _focus.requestFocus();
    if (_dragPointer != null || event.buttons != kPrimaryButton) return;
    _didDrag = false;
    final point = _transform.toScene(event.localPosition);
    final node = _hit(point);
    if (node == null) return;
    _highlight(node.id);
    setState(() {
      _dragPointer = event.pointer;
      _dragged = node.id;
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
    // A large pointer jump can cross other nodes in one frame. Start the spring
    // at the drop point so its repulsion acts on the correct side immediately.
    if (!_wiki) {
      _positions = {..._positions, _dragged!: target};
      _velocities[_dragged!] = Offset.zero;
    }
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
    if (event.kind == PointerDeviceKind.touch || event is PointerCancelEvent) {
      _highlight(null);
    }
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
    bounds = bounds.inflate(_wiki ? 100 : 130);
    final scale = math
        .min(
          _viewport.width / bounds.width,
          _viewport.height / bounds.height,
        )
        .clamp(0.02, 1.4);
    _transform.value = Matrix4.diagonal3Values(scale, scale, scale)
      ..setTranslationRaw(
        _viewport.width / 2 - bounds.center.dx * scale,
        _viewport.height / 2 - bounds.center.dy * scale,
        0,
      );
  }

  void zoom(double factor) {
    final current = _transform.value.entry(0, 0);
    final next = (current * factor).clamp(0.02, 5.0);
    final point = _transform.toScene(_viewport.center(Offset.zero));
    _transform.value = Matrix4.diagonal3Values(next, next, next)
      ..setTranslationRaw(
        _viewport.width / 2 - point.dx * next,
        _viewport.height / 2 - point.dy * next,
        0,
      );
  }

  GraphNode? _hit(Offset point) {
    if (!_wiki) return _hitRegions.hit(point);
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

  KeyEventResult _navigate(FocusNode focus, KeyEvent event) {
    if (_wiki || event is KeyUpEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final fast = keyboard.isShiftPressed;
    final factor = fast ? 1.5 : 1.15;
    if ([
      LogicalKeyboardKey.add,
      LogicalKeyboardKey.equal,
      LogicalKeyboardKey.numpadAdd,
    ].contains(key)) {
      zoom(factor);
    } else if ([LogicalKeyboardKey.minus, LogicalKeyboardKey.numpadSubtract]
        .contains(key)) {
      zoom(1 / factor);
    } else {
      final delta = {
        LogicalKeyboardKey.arrowLeft: Offset(1, 0),
        LogicalKeyboardKey.arrowRight: Offset(-1, 0),
        LogicalKeyboardKey.arrowUp: Offset(0, 1),
        LogicalKeyboardKey.arrowDown: Offset(0, -1),
      }[key];
      if (delta == null) return KeyEventResult.ignored;
      final m = _transform.value.clone();
      final d = delta * (fast ? 120 : 40);
      _transform.value = m
        ..setTranslationRaw(m.entry(0, 3) + d.dx, m.entry(1, 3) + d.dy, 0);
    }
    return KeyEventResult.handled;
  }

  Future<void> _menu(TapUpDetails tap) async {
    final node = _hit(_transform.toScene(tap.localPosition));
    if (node == null) return;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final local = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(
        overlay.globalToLocal(tap.globalPosition) & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: false,
          child: Text(
            node.entityType == null
                ? graphLabel(context, '打开文档', 'Open note')
                : graphLabel(context, '查看详情', 'View details'),
          ),
        ),
        PopupMenuItem(
          value: true,
          child: Text(graphLabel(context, '打开局部图谱', 'Open local graph')),
        ),
      ],
    );
    if (!mounted || local == null || !widget.data.nodes.contains(node)) return;
    if (local) {
      widget.onLocal?.call(node);
    } else {
      widget.onOpen(node);
    }
  }

  @override
  void dispose() {
    _relayout?.cancel();
    _focus.dispose();
    _playback.dispose();
    _hover.dispose();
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
        return Focus(
          focusNode: _focus,
          onKeyEvent: _navigate,
          child: MouseRegion(
            cursor: _dragged != null
                ? SystemMouseCursors.grabbing
                : _hovered == null
                    ? SystemMouseCursors.grab
                    : SystemMouseCursors.click,
            onHover: (event) {
              final id = _hit(_transform.toScene(event.localPosition))?.id;
              _highlight(id);
            },
            onExit: (_) {
              if (_hovered != null && _dragged == null) {
                _highlight(null);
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
                onSecondaryTapUp: widget.onLocal == null ? null : _menu,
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
                          data: _frame,
                          hits: _hitRegions,
                          options: widget.options,
                          emphasis: _hover.value > 0
                              ? _hover.value
                              : widget.selectedId == null
                                  ? 0
                                  : 1,
                          background: Theme.of(context).scaffoldBackgroundColor,
                          viewport: Rect.fromPoints(
                            _transform.toScene(Offset.zero),
                            _transform.toScene(size.bottomRight(Offset.zero)),
                          ),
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
                          hovered:
                              _hover.value > 0 ? _active : widget.selectedId,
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
          ),
        );
      },
    );
  }
}
