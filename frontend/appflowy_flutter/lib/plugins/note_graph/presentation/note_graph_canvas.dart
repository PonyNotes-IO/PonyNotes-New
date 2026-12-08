import 'dart:math' as math;

import 'package:appflowy/plugins/note_graph/application/note_graph_data.dart';
import 'package:appflowy/plugins/note_graph/presentation/note_graph_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';

import 'note_graph_layout.dart';
import 'note_graph_motion.dart';

class NoteGraphCanvas extends StatefulWidget {
  const NoteGraphCanvas({
    super.key,
    required this.data,
    required this.onSelectNote,
    required this.onOpenNote,
    required this.onSelectEdge,
    this.selectedNote,
    this.selectedEdge,
    this.focusNote,
    this.settings = const NoteGraphSettings(),
    this.labels = true,
    this.untitled = 'Untitled',
    this.externalNotes = const {},
    this.weights = const {},
  });
  final NoteGraphData data;
  final Set<String> externalNotes;

  /// 节点权重（局部图谱里由跳距换算），只影响节点半径。
  final Map<String, int> weights;
  final ValueChanged<String> onSelectNote;
  final ValueChanged<String> onOpenNote;
  final ValueChanged<NoteGraphEdge> onSelectEdge;
  final String? selectedNote;
  final (String, String)? selectedEdge;
  final String? focusNote;
  final NoteGraphSettings settings;
  final bool labels;
  final String untitled;
  @override
  State<NoteGraphCanvas> createState() => NoteGraphCanvasState();
}

class NoteGraphCanvasState extends State<NoteGraphCanvas>
    with SingleTickerProviderStateMixin {
  final _transform = TransformationController();
  final _focusNode = FocusNode(debugLabel: 'note-graph-canvas');
  Map<String, Offset> _positions = {};
  NoteGraphMotion? _motion;
  late final Ticker _ticker;
  Duration? _lastFrame;
  bool _reduceMotion = false;
  int? _pointer;
  String? _pressed;
  String? _dragged;
  Offset? _pressLocation;
  Offset _dragOffset = Offset.zero;
  bool _suppressTap = false;
  Size _viewport = Size.zero;
  int _generation = 0;
  String? _hovered;
  Offset? _lastTap;
  bool _loading = false;

  /// 缩放：滚轮/按钮改目标倍率，逐帧向目标靠拢并保持锚点不动。
  double _targetScale = 1;
  Offset? _anchorScene;
  Offset? _anchorView;

  /// 平移惯性：松手后按衰减速度继续滑行。
  Offset _panVelocity = Offset.zero;
  Offset? _panStart;
  Duration? _panSample;
  Offset _panDelta = Offset.zero;

  static const _sceneCenter = Offset(2400, 2400);
  static const _sceneSize = Size(4800, 4800);

  NoteGraphSettings get _settings => widget.settings;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _layout();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduce && !_reduceMotion && _motion != null) {
      _ticker.stop();
      _motion!.snap();
      _positions = Map.of(_motion!.positions);
    }
    _reduceMotion = reduce;
  }

  void _tick(Duration elapsed) {
    final delta = _lastFrame == null
        ? 1 / 60
        : (elapsed - _lastFrame!).inMicroseconds / Duration.microsecondsPerSecond;
    _lastFrame = elapsed;
    var active = false;
    final motion = _motion;
    if (motion != null) {
      final moving = motion.step(delta);
      setState(() => _positions = Map.of(motion.positions));
      if (moving) active = true;
    }
    if (_stepZoom()) active = true;
    if (_stepPan()) active = true;
    if (!active) {
      _ticker.stop();
      _lastFrame = null;
    }
  }

  void _animate() {
    if (_reduceMotion) {
      final motion = _motion;
      if (motion != null) {
        motion.snap();
        setState(() => _positions = Map.of(motion.positions));
      }
      return;
    }
    if (!_ticker.isActive) {
      _lastFrame = null;
      _ticker.start();
    }
  }

  double get _scale => _transform.value.getMaxScaleOnAxis();

  Offset _toScene(Offset view) {
    final value = _transform.value;
    final scale = value.getMaxScaleOnAxis();
    return Offset(
      (view.dx - value.entry(0, 3)) / scale,
      (view.dy - value.entry(1, 3)) / scale,
    );
  }

  /// 场景矩形，用于剔除视口外的绘制。
  Rect get _visibleScene {
    if (_viewport.isEmpty) return Rect.largest;
    return Rect.fromPoints(
      _toScene(Offset.zero),
      _toScene(_viewport.bottomRight(Offset.zero)),
    );
  }

  void _applyTransform(double scale, Offset anchorScene, Offset anchorView) {
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        anchorView.dx - anchorScene.dx * scale,
        anchorView.dy - anchorScene.dy * scale,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, scale, 1);
  }

  /// 与 Obsidian updateZoom 一致：比值大于 1% 才继续插值。
  bool _stepZoom() {
    final target = _targetScale.clamp(
      NoteGraphVisual.minScale,
      NoteGraphVisual.maxScale,
    );
    final scale = _scale;
    final ratio = scale > target ? scale / target : target / scale;
    if (ratio - 1 < .01) {
      if ((scale - target).abs() > 1e-4) {
        _applyTransform(
          target,
          _anchorScene ?? _toScene(_viewportCenter),
          _anchorView ?? _viewportCenter,
        );
      }
      return false;
    }
    final next = scale + (target - scale) * NoteGraphVisual.zoomEase;
    _applyTransform(
      next,
      _anchorScene ?? _toScene(_viewportCenter),
      _anchorView ?? _viewportCenter,
    );
    return true;
  }

  Offset get _viewportCenter =>
      Offset(_viewport.width / 2, _viewport.height / 2);

  bool _stepPan() {
    if (_panVelocity.distanceSquared < .01) {
      _panVelocity = Offset.zero;
      return false;
    }
    final delta = _panVelocity * 16;
    final value = _transform.value.clone();
    value.setEntry(0, 3, value.entry(0, 3) + delta.dx);
    value.setEntry(1, 3, value.entry(1, 3) + delta.dy);
    _transform.value = value;
    _panVelocity *= NoteGraphVisual.panFriction;
    return true;
  }

  @override
  void didUpdateWidget(NoteGraphCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data, widget.data) ||
        !mapEquals(oldWidget.weights, widget.weights)) {
      _layout();
    } else if (oldWidget.settings.forces != widget.settings.forces) {
      _motion?.setForces(widget.settings.forces);
      _animate();
    }
  }

  Future<void> _layout() async {
    final generation = ++_generation;
    final firstLayout = _positions.isEmpty;
    if (firstLayout) setState(() => _loading = true);
    final positions = await compute(
      layoutNoteGraph,
      NoteGraphLayoutInput(
        widget.data.notes.keys.toList(),
        widget.data.edges.map((edge) => edge.key).toList(),
        seed: {
          for (final entry in _positions.entries)
            entry.key: entry.value - _sceneCenter,
        },
        weights: widget.weights,
        forces: _settings.forces,
      ),
    );
    if (!mounted || generation != _generation) return;
    _ticker.stop();
    _pointer = null;
    _pressed = _dragged = null;
    final targets = {
      for (final entry in positions.entries)
        entry.key: entry.value + _sceneCenter,
    };
    final origin = _positions.isEmpty
        ? _sceneCenter
        : _positions.values.reduce((a, b) => a + b) /
            _positions.length.toDouble();
    _motion = NoteGraphMotion(
      targets: targets,
      positions: {
        for (final entry in targets.entries)
          entry.key: _positions[entry.key] ??
              origin + (entry.value - _sceneCenter) * .55,
      },
      edges: widget.data.edges.map((edge) => edge.key),
      forces: _settings.forces,
      weights: widget.weights,
    );
    if (_reduceMotion) _motion!.snap();
    setState(() {
      _positions = Map.of(_motion!.positions);
      _loading = false;
    });
    if (firstLayout) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) fit();
      });
    }
    _animate();
  }

  void fit() {
    final points = _motion?.targets.values ?? _positions.values;
    if (points.isEmpty || _viewport.isEmpty) return;
    final left = points.map((point) => point.dx).reduce(math.min) - 95;
    final top = points.map((point) => point.dy).reduce(math.min) - 65;
    final right = points.map((point) => point.dx).reduce(math.max) + 95;
    final bottom = points.map((point) => point.dy).reduce(math.max) + 65;
    final scale = math
        .min(
          _viewport.width / (right - left),
          _viewport.height / (bottom - top),
        )
        .clamp(.15, 1.6);
    _targetScale = scale;
    _anchorScene = null;
    _anchorView = null;
    _panVelocity = Offset.zero;
    final center = Offset((left + right) / 2, (top + bottom) / 2);
    _applyTransform(scale, center, _viewportCenter);
  }

  /// 以视口中心为焦点缩放，逐帧靠拢（Obsidian 的 zoomTo）。
  void zoom(double factor) {
    _targetScale = (_targetScale * factor).clamp(
      NoteGraphVisual.minScale,
      NoteGraphVisual.maxScale,
    );
    _anchorScene = null;
    _anchorView = null;
    _animate();
  }

  void _onScroll(PointerScrollEvent event) {
    final delta = event.scrollDelta.dy;
    if (delta == 0) return;
    final target = (_targetScale * math.pow(1.5, -delta / 120))
        .clamp(NoteGraphVisual.minScale, NoteGraphVisual.maxScale);
    // 缩小时不跟随光标（Obsidian 缩到比当前更小就把缩放中心归零）。
    if (target < _scale) {
      _anchorScene = null;
      _anchorView = null;
    } else {
      _anchorView = event.localPosition;
      _anchorScene = _toScene(event.localPosition);
    }
    _targetScale = target;
    _animate();
  }

  int _degree(String id) {
    var degree = 0;
    for (final edge in widget.data.edges) {
      if (edge.source == id || edge.target == id) degree++;
    }
    return degree;
  }

  double _radiusOf(String id) {
    final weight = widget.weights[id] ?? _degree(id);
    return NoteGraphVisual.nodeSize(
          weight.toDouble(),
          _settings.display.nodeSize,
        ) *
        NoteGraphVisual.nodeScale(_scale);
  }

  String? _hitNote(Offset point) {
    String? best;
    var bestDistance = double.infinity;
    for (final entry in _positions.entries) {
      final distance = (point - entry.value).distance;
      if (distance <= _radiusOf(entry.key) + 6 && distance < bestDistance) {
        best = entry.key;
        bestDistance = distance;
      }
    }
    return best;
  }

  NoteGraphEdge? _hitEdge(Offset point) {
    NoteGraphEdge? closest;
    var distance = 11 / _scale;
    for (final edge in widget.data.edges) {
      final start = _positions[edge.source];
      final end = _positions[edge.target];
      if (start == null || end == null) continue;
      final delta = end - start;
      if (delta.distanceSquared < 1) continue;
      final t =
          (((point - start).dx * delta.dx + (point - start).dy * delta.dy) /
                  delta.distanceSquared)
              .clamp(0.0, 1.0);
      final value = (point - start - delta * t).distance;
      if (value < distance) {
        closest = edge;
        distance = value;
      }
    }
    return closest;
  }

  void _pointerDown(PointerDownEvent event) {
    if (_pointer != null) {
      _releasePointer();
      return;
    }
    _focusNode.requestFocus();
    _panVelocity = Offset.zero;
    final point = _transform.toScene(event.localPosition);
    final id = _hitNote(point);
    _suppressTap = false;
    if (id == null || event.buttons != kPrimaryButton) return;
    setState(() {
      _pointer = event.pointer;
      _pressed = id;
      _pressLocation = event.localPosition;
      _dragOffset = _positions[id]! - point;
    });
  }

  void _pointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer || _pressed == null || _motion == null) {
      return;
    }
    if (_dragged == null &&
        (event.localPosition - _pressLocation!).distance < 6) {
      return;
    }
    final point = _transform.toScene(event.localPosition) + _dragOffset;
    final constrained =
        Offset(point.dx.clamp(30, 4770), point.dy.clamp(30, 4770));
    _motion!.drag(_dragged ?? _pressed!, constrained);
    setState(() {
      _dragged = _pressed;
      _suppressTap = true;
      _positions = Map.of(_motion!.positions);
    });
    _animate();
  }

  void _releasePointer() {
    if (_pointer == null) return;
    final wasDragging = _dragged != null;
    setState(() {
      _pointer = null;
      _pressed = _dragged = null;
    });
    if (wasDragging) {
      // 先解除固定再启动动画：拖拽期间 ticker 可能已因其余节点静止而停下，
      // 这里必须重启，否则回弹等不到第一帧。
      _motion?.release();
      _animate();
    }
  }

  void _onPanStart(ScaleStartDetails details) {
    if (_pressed != null) return;
    _panVelocity = Offset.zero;
    _panStart = details.focalPoint;
    _panSample = null;
    _panDelta = Offset.zero;
  }

  void _onPanUpdate(ScaleUpdateDetails details) {
    if (_pressed != null) return;
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    if (_panSample != null && _panStart != null) {
      final elapsed = (now - _panSample!).inMicroseconds / 1e6;
      if (elapsed > 0) {
        _panDelta = _panDelta * .8 +
            (details.focalPoint - _panStart!) / elapsed * .2;
      }
    }
    _panStart = details.focalPoint;
    _panSample = now;
  }

  void _onPanEnd(ScaleEndDetails details) {
    if (_pressed != null) return;
    if (!_reduceMotion && _panDelta.distanceSquared > 4) {
      // 换算成每 16ms 的位移，与 _stepPan 的步长一致。
      _panVelocity = _panDelta / 60;
      _animate();
    }
    _panDelta = Offset.zero;
    _panSample = null;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp) {
      _nudge(const Offset(0, 1) * (shift ? 3 : 1));
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _nudge(const Offset(0, -1) * (shift ? 3 : 1));
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _nudge(const Offset(1, 0) * (shift ? 3 : 1));
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _nudge(const Offset(-1, 0) * (shift ? 3 : 1));
    } else if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd) {
      _keyZoom(shift ? 1.1 : 1.03);
    } else if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      _keyZoom(1 / (shift ? 1.1 : 1.03));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _keyZoom(double factor) {
    _targetScale = (_targetScale * factor).clamp(
      NoteGraphVisual.minScale,
      NoteGraphVisual.maxScale,
    );
    _anchorScene = null;
    _anchorView = null;
    _animate();
  }

  void _nudge(Offset velocity) {
    _panVelocity = velocity * 2;
    _animate();
  }

  @override
  void dispose() {
    _generation++;
    _ticker.dispose();
    _transform.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final viewport = constraints.biggest;
          if (_viewport != viewport) {
            _viewport = viewport;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) fit();
            });
          }
          if (_loading) return const Center(child: CircularProgressIndicator());
          final theme = Theme.of(context);
          final palette = NoteGraphPalette.of(
            theme.colorScheme,
            theme.scaffoldBackgroundColor,
          );
          return Stack(
            children: [
              Focus(
                focusNode: _focusNode,
                onKeyEvent: _onKey,
                child: MouseRegion(
                  cursor: _dragged != null
                      ? SystemMouseCursors.grabbing
                      : _hovered == null
                          ? SystemMouseCursors.grab
                          : SystemMouseCursors.click,
                  onHover: (event) {
                    final id = _hitNote(
                      _transform.toScene(event.localPosition),
                    );
                    if (_hovered != id) setState(() => _hovered = id);
                  },
                  onExit: (_) => setState(() => _hovered = null),
                  child: Listener(
                    onPointerDown: _pointerDown,
                    onPointerMove: _pointerMove,
                    onPointerUp: (event) {
                      if (event.pointer == _pointer) _releasePointer();
                    },
                    onPointerCancel: (event) {
                      if (event.pointer == _pointer) _releasePointer();
                    },
                    onPointerSignal: (event) {
                      if (event is PointerScrollEvent) _onScroll(event);
                    },
                    child: GestureDetector(
                      onTapUp: (event) {
                        if (_suppressTap) return;
                        _lastTap = event.localPosition;
                        final point = _transform.toScene(event.localPosition);
                        final id = _hitNote(point);
                        if (id != null) {
                          widget.onSelectNote(id);
                          return;
                        }
                        final edge = _hitEdge(point);
                        if (edge != null) widget.onSelectEdge(edge);
                      },
                      onDoubleTapDown: (event) => _lastTap = event.localPosition,
                      onDoubleTap: () {
                        if (_suppressTap) return;
                        final point = _lastTap;
                        if (point == null) return;
                        final id =
                            _hitNote(_transform.toScene(point));
                        if (id != null) widget.onOpenNote(id);
                      },
                      child: InteractiveViewer(
                        transformationController: _transform,
                        panEnabled: _pressed == null,
                        scaleEnabled: false,
                        constrained: false,
                        boundaryMargin: const EdgeInsets.all(4000),
                        minScale: NoteGraphVisual.minScale,
                        maxScale: NoteGraphVisual.maxScale,
                        onInteractionStart: _onPanStart,
                        onInteractionUpdate: _onPanUpdate,
                        onInteractionEnd: _onPanEnd,
                        child: AnimatedBuilder(
                          animation: _transform,
                          builder: (context, _) => CustomPaint(
                            size: _sceneSize,
                            painter: _NoteGraphPainter(
                              data: widget.data,
                              externalNotes: widget.externalNotes,
                              weights: widget.weights,
                              positions: _positions,
                              selected: widget.selectedNote,
                              selectedEdge: widget.selectedEdge,
                              focus: widget.focusNote,
                              hovered: _hovered,
                              settings: _settings,
                              palette: palette,
                              scale: _scale,
                              visible: _visibleScene,
                              untitled: widget.untitled,
                              labels: widget.labels,
                              onSelectNote: widget.onSelectNote,
                              onSelectEdge: widget.onSelectEdge,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_hovered != null)
                PositionedDirectional(
                  start: 16,
                  bottom: 16,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(
                        widget.data.notes[_hovered]?.name ?? widget.untitled,
                      ),
                    ),
                  ),
                ),
              // Keyboard-accessible alternatives also expose the graph to screen readers.
              PositionedDirectional(
                end: 12,
                bottom: 12,
                child: SizedBox(
                  width: 40,
                  child: PopupMenuButton<String>(
                    tooltip:
                        Localizations.localeOf(context).languageCode == 'zh'
                            ? '选择笔记'
                            : 'Select a note',
                    icon: const Icon(Icons.list_alt_outlined),
                    onSelected: widget.onSelectNote,
                    itemBuilder: (_) => [
                      for (final note in widget.data.notes.values)
                        PopupMenuItem(
                          value: note.id,
                          child: Text(
                            note.name.isEmpty ? widget.untitled : note.name,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      );
}

class _NoteGraphPainter extends CustomPainter {
  _NoteGraphPainter({
    required this.data,
    required this.externalNotes,
    required this.weights,
    required this.positions,
    required this.palette,
    required this.settings,
    required this.scale,
    required this.visible,
    required this.untitled,
    required this.labels,
    required this.onSelectNote,
    required this.onSelectEdge,
    this.selected,
    this.selectedEdge,
    this.focus,
    this.hovered,
  });
  final NoteGraphData data;
  final Set<String> externalNotes;
  final Map<String, int> weights;
  final ValueChanged<String> onSelectNote;
  final ValueChanged<NoteGraphEdge> onSelectEdge;
  final Map<String, Offset> positions;
  final NoteGraphPalette palette;
  final NoteGraphSettings settings;
  final double scale;

  /// 当前可见的场景矩形，用于剔除视口外的绘制。
  final Rect visible;
  final String untitled;
  final bool labels;
  final String? selected;
  final (String, String)? selectedEdge;
  final String? focus;
  final String? hovered;

  double get _nodeScale => NoteGraphVisual.nodeScale(scale);

  double _radius(String id, Map<String, int> degrees) {
    final weight = weights[id] ?? degrees[id] ?? 0;
    return NoteGraphVisual.nodeSize(weight.toDouble(), settings.display.nodeSize) *
        _nodeScale;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final active = hovered ?? selected;
    final related = <String>{if (active != null) active};
    final reciprocal = <(String, String)>{};
    final degrees = <String, int>{};
    for (final edge in data.edges) {
      reciprocal.add(edge.key);
      if (edge.source == active) related.add(edge.target);
      if (edge.target == active) related.add(edge.source);
      degrees.update(edge.source, (value) => value + 1, ifAbsent: () => 1);
      degrees.update(edge.target, (value) => value + 1, ifAbsent: () => 1);
    }

    for (final edge in data.edges) {
      _paintEdge(canvas, edge, degrees, active, related, reciprocal);
    }

    final alpha = NoteGraphVisual.textAlpha(scale, settings.display.textFade);
    for (final note in data.notes.values) {
      final point = positions[note.id];
      if (point == null) continue;
      final radius = _radius(note.id, degrees);
      if (!visible.inflate(radius + 340).contains(point)) continue;
      final highlighted = note.id == active;
      final dim = active != null && !related.contains(note.id);
      canvas.drawCircle(
        point,
        radius,
        Paint()..color = _fill(note.id, highlighted, dim),
      );
      if (externalNotes.contains(note.id)) {
        canvas.drawCircle(
          point,
          radius,
          Paint()
            ..color = palette.background
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(1.5, 2 / scale),
        );
      }
      if (highlighted) {
        // Obsidian 的高亮环按节点缩放反向补偿，任何倍率下都保持 1px。
        final width = math.max(1.0, 1 / scale / _nodeScale);
        canvas.drawCircle(
          point,
          radius + width / 2,
          Paint()
            ..color = palette.highlight
            ..style = PaintingStyle.stroke
            ..strokeWidth = width,
        );
      }
      final showLabel = highlighted || note.id == hovered || labels;
      if (!showLabel) continue;
      final textAlpha = highlighted ? 1.0 : alpha * (dim ? .2 : 1);
      if (textAlpha <= .01) continue;
      _paintLabel(canvas, note.id, note.name, point, radius, textAlpha, highlighted);
    }
  }

  void _paintEdge(
    Canvas canvas,
    NoteGraphEdge edge,
    Map<String, int> degrees,
    String? active,
    Set<String> related,
    Set<(String, String)> reciprocal,
  ) {
    final source = positions[edge.source];
    final target = positions[edge.target];
    if (source == null || target == null) return;
    // 互为引用的两条边只画一条，避免完全重叠。
    if (reciprocal.contains((edge.target, edge.source)) &&
        edge.source.compareTo(edge.target) > 0) {
      return;
    }
    final delta = target - source;
    if (delta.distanceSquared < 1) return;
    final highlighted = selectedEdge == edge.key ||
        (active != null && (edge.source == active || edge.target == active));
    final dim = active != null && !highlighted;
    final direction = delta / delta.distance;
    final thickness = settings.display.lineSize / scale;
    final start = source + direction * _radius(edge.source, degrees);
    final end = target - direction * _radius(edge.target, degrees);
    if (end.dx < visible.left && start.dx < visible.left) return;
    if (end.dx > visible.right && start.dx > visible.right) return;
    if (end.dy < visible.top && start.dy < visible.top) return;
    if (end.dy > visible.bottom && start.dy > visible.bottom) return;
    final color = highlighted ? palette.highlight : palette.line;
    canvas.drawLine(
      start,
      end,
      Paint()
        ..color = color.withValues(alpha: (highlighted ? .95 : .32) * (dim ? .45 : 1))
        ..strokeWidth = thickness
        ..strokeCap = StrokeCap.round,
    );
    _paintArrow(canvas, start, end, direction);
  }

  /// 箭头随缩放淡入：`clamp(2*(scale-.3), 0, 1)`。
  void _paintArrow(Canvas canvas, Offset start, Offset end, Offset direction) {
    if (!settings.display.showArrow) return;
    final ramp = (2 * (scale - .3)).clamp(0.0, 1.0);
    if (ramp <= .01) return;
    if ((end - start).distance <= 2) return;
    final size = 2 * math.sqrt(settings.display.lineSize) / scale;
    final normal = Offset(-direction.dy, direction.dx);
    canvas.drawPath(
      Path()
        ..moveTo(end.dx, end.dy)
        ..lineTo(
          (end - direction * size * 2 + normal * size).dx,
          (end - direction * size * 2 + normal * size).dy,
        )
        ..lineTo(
          (end - direction * size * 2 - normal * size).dx,
          (end - direction * size * 2 - normal * size).dy,
        )
        ..close(),
      Paint()
        ..color = palette.text.withValues(alpha: ramp * .8)
        ..style = PaintingStyle.fill,
    );
  }

  Color _fill(String id, bool highlighted, bool dim) {
    Color base;
    if (id == focus) {
      base = palette.focused;
    } else if (externalNotes.contains(id)) {
      base = palette.external;
    } else {
      base = settings.colorFor(id, data.notes[id]?.name ?? '') ?? palette.fill;
    }
    if (highlighted) base = palette.highlight;
    return dim ? base.withValues(alpha: NoteGraphVisual.dimmed) : base;
  }

  void _paintLabel(
    Canvas canvas,
    String id,
    String name,
    Offset point,
    double radius,
    double alpha,
    bool highlighted,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: '${externalNotes.contains(id) ? '↗ ' : ''}'
            '${name.isEmpty ? untitled : name}',
        style: TextStyle(
          // Obsidian: fontSize = 14 + nodeSize/4，随节点尺寸一起缩放。
          fontSize: 14 + radius / 4 / _nodeScale,
          color: palette.text.withValues(alpha: alpha),
          height: 1.2,
          fontWeight: highlighted ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 3,
      ellipsis: '…',
    )..layout(maxWidth: 300);
    final shift = highlighted ? NoteGraphVisual.hoverTextShift / scale : 0.0;
    canvas.save();
    canvas.translate(
      point.dx,
      point.dy + (radius + 5) * _nodeScale + shift,
    );
    canvas.scale(_nodeScale, _nodeScale);
    painter.paint(canvas, Offset(-painter.width / 2, 0));
    canvas.restore();
    painter.dispose();
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder => (_) => [
        for (final note in data.notes.values)
          if (positions[note.id] != null)
            CustomPainterSemantics(
              key: ValueKey('note-graph-node-${note.id}'),
              rect: Rect.fromCircle(
                center: positions[note.id]!,
                radius: math.max(_radius(note.id, const {}), 18),
              ),
              properties: SemanticsProperties(
                label: note.name.isEmpty ? untitled : note.name,
                textDirection: TextDirection.ltr,
                button: true,
                onTap: () => onSelectNote(note.id),
              ),
            ),
        for (final edge in data.edges)
          if (positions[edge.source] != null &&
              positions[edge.target] != null &&
              data.notes[edge.source] != null &&
              data.notes[edge.target] != null)
            CustomPainterSemantics(
              key: ValueKey('note-graph-edge-${edge.source}-${edge.target}'),
              rect: Rect.fromCenter(
                center: (positions[edge.source]! + positions[edge.target]!) / 2,
                width: 24,
                height: 24,
              ),
              properties: SemanticsProperties(
                label:
                    '${data.notes[edge.source]!.name} → ${data.notes[edge.target]!.name}',
                textDirection: TextDirection.ltr,
                button: true,
                onTap: () => onSelectEdge(edge),
              ),
            ),
      ];

  @override
  bool shouldRepaint(_NoteGraphPainter oldDelegate) => true;
}