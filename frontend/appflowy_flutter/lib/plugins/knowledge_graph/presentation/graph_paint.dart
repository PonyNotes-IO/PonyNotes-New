part of 'knowledge_graph_canvas.dart';

class _GraphPainter extends CustomPainter {
  _GraphPainter({
    required this.data,
    required this.hits,
    required this.options,
    required this.emphasis,
    required this.background,
    required this.viewport,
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

  final _GraphHits hits;
  final GraphSettings options;
  final double emphasis;
  final Color background;
  final Rect viewport;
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
    if (typeColors == null) {
      _paintWorkspace(canvas);
      return;
    }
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
    for (final node in data.nodes) {
      final position = positions[node.id];
      if (position == null) continue;
      final active = hovered == node.id;
      final faded = hovered != null && !neighbors.contains(node.id);
      final color =
          active ? highlight : typeColors![node.entityType] ?? nodeColor;
      final radius = _wikiNodeRadius(linked[node.id]?.length ?? 0);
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

  void _paintWorkspace(Canvas canvas) {
    hits.clear();
    final display = options.display;
    final degree = <String, Set<String>>{};
    for (final e in data.edges) {
      (degree[e.target] ??= {}).add(e.source);
      (degree[e.source] ??= {}).add(e.target);
    }
    int count(String id) => degree[id]?.length ?? 0;
    final active = degree[hovered] ?? const <String>{};
    final radii = <String, double>{};
    final visible = <GraphNode>[];
    final occupied = <Rect>[];
    final disks = <Rect>[];
    final unit = 1 / scale;
    for (final node in data.nodes) {
      final p = positions[node.id];
      if (p == null) continue;
      final r = (6 + 2.5 * math.sqrt(count(node.id))).clamp(6.0, 30.0) *
          display.nodeSize *
          math.sqrt(unit);
      radii[node.id] = r;
      if (!viewport.inflate(r + 4 * unit).contains(p)) continue;
      visible.add(node);
      hits.nodes[node] = (p, r + 4 * unit);
      disks.add(Rect.fromCircle(center: p, radius: r + 2 * unit));
    }

    final line = Paint()..strokeCap = StrokeCap.round;
    final captions = <(String, Offset)>[];
    for (final edge in data.edges) {
      final a = positions[edge.source], b = positions[edge.target];
      if (a == null ||
          b == null ||
          !viewport.overlaps(Rect.fromPoints(a, b).inflate(unit))) {
        continue;
      }
      final lit = edge.source == hovered || edge.target == hovered;
      final strength = lit ? emphasis : 0.0;
      line.color = Color.lerp(
        lineColor.withValues(alpha: .48 * (1 - .84 * emphasis)),
        highlight,
        strength,
      )!;
      line.strokeWidth = (.85 + strength * .85) * unit * display.lineSize;
      canvas.drawLine(a, b, line);
      final distance = (b - a).distance;
      if (showArrows &&
          distance >
              (radii[edge.source] ?? 0) +
                  (radii[edge.target] ?? 0) +
                  10 * unit) {
        void arrow(Offset end, String id, Offset dir) {
          final tip = end - dir * ((radii[id] ?? 0) + unit);
          final base = tip - dir * (6 * unit);
          final n = Offset(-dir.dy, dir.dx) * (3 * unit);
          canvas.drawPath(
            Path()
              ..moveTo(tip.dx, tip.dy)
              ..lineTo((base + n).dx, (base + n).dy)
              ..lineTo((base - n).dx, (base - n).dy)
              ..close(),
            line,
          );
        }

        arrow(b, edge.target, (b - a) / distance);
        if (edge.bidirectional) arrow(a, edge.source, (a - b) / distance);
      }
      if (edge.kind == GraphEdgeKind.relation &&
          edge.label.isNotEmpty &&
          (lit || labels && scale > 1.35 && hovered == null)) {
        captions.add((edge.label, (a + b) / 2));
      }
    }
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

    final titles = <GraphNode>[];
    // A single-link node has a 17 px diameter at 1x. All names fade in
    // together as that diameter reaches 13 px, regardless of node degree.
    const start = 13 * 13 / (17 * 17);
    final zoom = math.log(scale / start) / math.ln2 - display.textFade;
    final detail = labels ? (zoom / .2).clamp(0.0, 1.0) : 0.0;
    final opacity = <GraphNode, double>{};
    for (final node in visible) {
      final p = positions[node.id]!;
      final r = radii[node.id]!;
      final selected = node.id == hovered, near = active.contains(node.id);
      final dim = selected || near ? 1.0 : 1 - .82 * emphasis;
      final fill = options.colorFor(node.label) ??
          entityColors[node.entityType] ??
          nodeColor;
      final color = Color.lerp(
        fill,
        highlight,
        selected
            ? emphasis
            : near
                ? .55 * emphasis
                : 0,
      )!;
      canvas.drawCircle(p, r, Paint()..color = color.withValues(alpha: dim));
      final alpha = selected ? math.max(emphasis, detail) : detail * dim;
      if (alpha > 0) {
        titles.add(node);
        opacity[node] = alpha;
      }
    }
    int priority(GraphNode n) => n.id == hovered
        ? 10000
        : (active.contains(n.id) ? 1000 : 0) + count(n.id);
    titles.sort((a, b) {
      final order = priority(b).compareTo(priority(a));
      return order != 0 ? order : a.id.compareTo(b.id);
    });
    // Text is measured in logical screen pixels. Reserve the same bounds for
    // collision checks and pointer events, never a box for a hidden title.
    void label(String value, Offset anchor, double alpha, {GraphNode? node}) {
      final selected = node != null && node.id == hovered;
      final ink =
          selected || node == null ? highlight : textStyle.color ?? nodeColor;
      final painter = TextPainter(
        text: TextSpan(
          text: value,
          style: textStyle.copyWith(
            color: ink.withValues(
              alpha: !selected && node != null ? .68 * alpha : alpha,
            ),
            fontSize: selected
                ? 14
                : node == null
                    ? 11
                    : 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
            height: 1.25,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: selected ? 3 : 1,
        ellipsis: '…',
      )..layout(
          maxWidth: math.max(
            1.0,
            math.min(node != null ? 320.0 : 160.0, viewport.width * scale - 12),
          ),
        );
      final size = painter.size * unit;
      var rect = Rect.fromLTWH(
        anchor.dx - size.width / 2,
        anchor.dy,
        size.width,
        size.height,
      );
      if (node != null) {
        final left = rect.left.clamp(
          viewport.left + 4 * unit,
          math.max(
            viewport.left + 4 * unit,
            viewport.right - size.width - 4 * unit,
          ),
        );
        final top = rect.bottom > viewport.bottom
            ? positions[node.id]!.dy - radii[node.id]! - size.height - 5 * unit
            : rect.top;
        rect = Offset(left.toDouble(), top) & size;
      }
      final padded = rect.inflate(3 * unit);
      if (node != null ||
          (viewport.contains(rect.topLeft) &&
              viewport.contains(rect.bottomRight) &&
              !occupied.any(padded.overlaps) &&
              !disks.any(padded.overlaps))) {
        occupied.add(padded);
        if (node != null) hits.titles[node] = rect;
        canvas.save();
        canvas.translate(rect.left, rect.top);
        canvas.scale(unit);
        // Opaque backgrounds would erase adjacent names in a dense cluster.
        if (selected || node == null) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              (Offset.zero & painter.size).inflate(2),
              const Radius.circular(3),
            ),
            Paint()..color = background.withValues(alpha: .9 * alpha),
          );
        }
        painter.paint(canvas, Offset.zero);
        canvas.restore();
      }
      painter.dispose();
    }

    // In detail mode the hovered label should be painted on top.
    for (final node in titles.reversed) {
      label(
        node.label.isEmpty ? unnamed : node.label,
        positions[node.id]! + Offset(0, radii[node.id]! + 6 * unit),
        opacity[node]!,
        node: node,
      );
    }
    for (final (value, p) in captions) {
      label(value, p - Offset(0, 7 * unit), hovered == null ? .72 : emphasis);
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

class _GraphHits {
  final nodes = <GraphNode, (Offset, double)>{};
  final titles = <GraphNode, Rect>{};
  void clear() {
    nodes.clear();
    titles.clear();
  }

  GraphNode? hit(Offset p) {
    GraphNode? nearest;
    var best = double.infinity;
    for (final entry in nodes.entries) {
      final (center, r) = entry.value;
      final distance = (p - center).distance;
      if (distance < best && distance <= r) {
        nearest = entry.key;
        best = distance;
      }
    }
    if (nearest != null) return nearest;
    GraphNode? title;
    for (final entry in titles.entries) {
      if (!entry.value.contains(p)) continue;
      final distance = (p - nodes[entry.key]!.$1).distance;
      if (distance < best) {
        best = distance;
        title = entry.key;
      }
    }
    return title;
  }
}
