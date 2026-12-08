import 'dart:math' as math;
import 'dart:ui';

/// Simple values allow the layout to run in an isolate, away from the UI thread.
class GraphLayoutInput {
  const GraphLayoutInput(this.ids, this.links, {this.groups = const []});
  final List<String> ids;
  final List<(String, String)> links;
  final List<List<String>> groups;
}

/// The Wiki overview draws each connected group on its own patch of canvas.
List<List<String>> wikiGraphGroups(
  List<String> ids,
  List<(String, String)> edges,
) {
  final neighbors = {for (final id in ids) id: <String>[]};
  for (final (source, target) in edges) {
    neighbors[source]?.add(target);
    neighbors[target]?.add(source);
  }
  final groups = <List<String>>[];
  final seen = <String>{};
  for (final id in ids) {
    if (!seen.add(id)) continue;
    final group = [id];
    for (var i = 0; i < group.length; i++) {
      group.addAll(neighbors[group[i]]!.where(seen.add));
    }
    groups.add(group);
  }
  return groups..sort((a, b) => b.length.compareTo(a.length));
}

List<Offset> knowledgeGraphRepulsion(List<Offset> positions) {
  const radius = 180.0;
  // ponytail: local grid; use a quadtree if dense clusters make pair scans slow.
  final cells = <(int, int), List<int>>{};
  for (var i = 0; i < positions.length; i++) {
    final cell = (
      (positions[i].dx / radius).floor(),
      (positions[i].dy / radius).floor(),
    );
    (cells[cell] ??= []).add(i);
  }
  final forces = List.filled(positions.length, Offset.zero);
  for (var i = 0; i < positions.length; i++) {
    final cx = (positions[i].dx / radius).floor();
    final cy = (positions[i].dy / radius).floor();
    for (var x = cx - 1; x <= cx + 1; x++) {
      for (var y = cy - 1; y <= cy + 1; y++) {
        for (final j in cells[(x, y)] ?? const <int>[]) {
          if (j <= i) continue;
          final delta = positions[i] - positions[j];
          final distance = delta.distance;
          if (distance >= radius) continue;
          // Give coincident nodes a deterministic direction to separate along.
          final direction = distance < 0.001
              ? Offset(math.cos(i + j), math.sin(i + j))
              : delta / distance;
          final falloff = 1 - distance / radius;
          final force = direction *
              (14000 / math.max(256, distance * distance)) *
              falloff *
              falloff;
          forces[i] += force;
          forces[j] -= force;
        }
      }
    }
  }
  return forces;
}

Map<String, Offset> layoutKnowledgeGraph(GraphLayoutInput input) {
  if (input.groups.length > 1) {
    final layouts = <Map<String, Offset>>[];
    final sizes = <Size>[];
    var area = 0.0;
    for (final group in input.groups) {
      final ids = group.toSet();
      final links = input.links.where((edge) => ids.contains(edge.$1)).toList();
      final layout = group.length == 1
          ? {group.first: const Offset(180, 120)}
          : layoutKnowledgeGraph(GraphLayoutInput(group, links));
      final size = Size(
        layout.values.fold(0.0, (v, p) => math.max(v, p.dx - 180)) + 150,
        layout.values.fold(0.0, (v, p) => math.max(v, p.dy - 120)) + 100,
      );
      layouts.add(layout);
      sizes.add(size);
      area += size.width * size.height;
    }
    final width = math.sqrt(area * 1.5);
    final positions = <String, Offset>{};
    var x = 0.0, y = 0.0, rowHeight = 0.0;
    for (var i = 0; i < layouts.length; i++) {
      final size = sizes[i];
      if (x > 0 && x + size.width > width) {
        y += rowHeight;
        x = rowHeight = 0;
      }
      for (final entry in layouts[i].entries) {
        positions[entry.key] = entry.value + Offset(x, y);
      }
      x += size.width;
      rowHeight = math.max(rowHeight, size.height);
    }
    return positions;
  }
  final count = input.ids.length;
  if (count == 0) return {};
  final indices = {for (var i = 0; i < count; i++) input.ids[i]: i};
  final links = input.links
      .where(
        (link) => indices.containsKey(link.$1) && indices.containsKey(link.$2),
      )
      .map((link) => (indices[link.$1]!, indices[link.$2]!))
      .toList();
  final positions = List.generate(count, (i) {
    final angle = i * 2.399963229728653;
    final radius = 65 * math.sqrt(i + 1);
    return Offset(math.cos(angle) * radius, math.sin(angle) * radius);
  });
  for (var iteration = 0; iteration < 160; iteration++) {
    final forces = knowledgeGraphRepulsion(positions);
    for (var i = 0; i < count; i++) {
      forces[i] -= positions[i] * 0.012;
    }
    for (final (a, b) in links) {
      final delta = positions[b] - positions[a];
      final distance = math.max(1.0, delta.distance);
      final force = delta / distance * ((distance - 120) * 0.035);
      forces[a] += force;
      forces[b] -= force;
    }
    final maxStep = 12 * (1 - iteration / 180);
    for (var i = 0; i < count; i++) {
      final length = forces[i].distance;
      positions[i] +=
          length > maxStep ? forces[i] / length * maxStep : forces[i];
    }
  }
  var minX = positions.first.dx;
  var minY = positions.first.dy;
  for (final position in positions) {
    minX = math.min(minX, position.dx);
    minY = math.min(minY, position.dy);
  }
  return {
    for (var i = 0; i < count; i++)
      input.ids[i]: positions[i] - Offset(minX, minY) + const Offset(180, 120),
  };
}
