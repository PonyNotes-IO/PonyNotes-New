import 'dart:math' as math;
import 'dart:ui';

import 'note_graph_settings.dart';

/// 布局输入。
///
/// [seed] 是上一轮的位置：Obsidian 的 setData 会复用仍然存在的节点坐标，
/// 新节点则落在邻居质心附近，这样图谱在数据变化时不会整体跳动。
/// [weights] 对应 Obsidian 局部图谱里给焦点节点及其邻居的权重（30 / 30-跳距）。
class NoteGraphLayoutInput {
  const NoteGraphLayoutInput(
    this.ids,
    this.edges, {
    this.seed = const {},
    this.weights = const {},
    this.forces = const NoteGraphForceOptions(),
  });
  final List<String> ids;
  final List<(String, String)> edges;
  final Map<String, Offset> seed;
  final Map<String, int> weights;
  final NoteGraphForceOptions forces;
}

/// 一次算到底的力导向布局，等同 Obsidian 首次 setData 时跑完 300 次迭代。
Map<String, Offset> layoutNoteGraph(NoteGraphLayoutInput input) {
  final sim = NoteGraphSimulation.fromInput(input);
  sim.settle();
  return sim.positions;
}

/// d3-force 的参数，取自 Obsidian sim.js。
const double _alphaMin = .001;
const double _velocityDecay = .4;

/// `1 - pow(.001, 1/300)`：300 次迭代后 alpha 落到 alphaMin。
final double _alphaDecay = 1 - math.pow(.001, 1 / 300).toDouble();

/// forceManyBody 的 Barnes-Hut 阈值。
const double _theta2 = .9 * .9;

/// forceCollide 的碰撞半径与强度，Obsidian 固定为 60 / .5。
const double _collideRadius = 60;
const double _collideStrength = .5;

/// 与 d3-force 同构的力导向仿真：link / manyBody / collide / center，
/// 用 alpha 衰减控制收敛，拖拽时重新加热并从当前位置继续演进。
class NoteGraphSimulation {
  NoteGraphSimulation._(this.forces);

  factory NoteGraphSimulation.fromInput(NoteGraphLayoutInput input) {
    final sim = NoteGraphSimulation._(input.forces);
    sim.setData(input.ids, input.edges, seed: input.seed, weights: input.weights);
    return sim;
  }

  NoteGraphForceOptions forces;
  final List<_Node> _nodes = [];
  final Map<String, _Node> _lookup = {};
  final List<_Link> _links = [];
  final Map<String, Offset> _fixed = {};
  var alpha = 1.0;
  var _settled = false;
  _Random _random = _Random(1);

  bool get isSettled => _settled;

  Map<String, Offset> get positions => {
        for (final node in _nodes)
          node.id: node.x.isFinite && node.y.isFinite
              ? Offset(node.x, node.y)
              : Offset.zero,
      };

  /// 整体替换数据集，同时保留仍然存在的节点坐标。
  void setData(
    List<String> ids,
    List<(String, String)> edges, {
    Map<String, Offset> seed = const {},
    Map<String, int> weights = const {},
  }) {
    final ordered = ids.toList()..sort();
    _nodes.clear();
    _lookup.clear();
    _links.clear();
    _random = _Random(ordered.length * 7919 + edges.length + 1);
    final degree = <String, int>{};
    for (final (a, b) in edges) {
      if (a == b) continue;
      degree.update(a, (value) => value + 1, ifAbsent: () => 1);
      degree.update(b, (value) => value + 1, ifAbsent: () => 1);
    }
    for (var index = 0; index < ordered.length; index++) {
      final id = ordered[index];
      final node = _Node(id, index);
      _lookup[id] = node;
      _nodes.add(node);
      final start = seed[id];
      if (start != null) {
        node.x = start.dx;
        node.y = start.dy;
      } else {
        // 没有历史坐标时按黄金角螺旋铺开，避免所有节点从原点出发互相弹飞。
        final radius = 120.0 * math.sqrt(index + 1) / math.sqrt(ordered.length);
        final angle = index * 2.3999632297;
        node.x = math.cos(angle) * radius;
        node.y = math.sin(angle) * radius;
      }
      node.weight = (weights[id] ?? degree[id] ?? 0).toDouble();
    }
    final counts = <String, int>{};
    for (final (a, b) in edges) {
      if (a == b || !_lookup.containsKey(a) || !_lookup.containsKey(b)) {
        continue;
      }
      _links.add(_Link(_lookup[a]!, _lookup[b]!));
      counts.update(a, (value) => value + 1, ifAbsent: () => 1);
      counts.update(b, (value) => value + 1, ifAbsent: () => 1);
    }
    for (final link in _links) {
      final total =
          (counts[link.source.id] ?? 0) + (counts[link.target.id] ?? 0);
      link.bias = total == 0 ? .5 : (counts[link.source.id] ?? 0) / total;
    }
    alpha = 1;
    _settled = false;
  }

  /// Obsidian 用 `{alpha:.3, alphaTarget:.3, run:true}` 重新加热，拖拽时持续供能。
  void reheat([double value = .3]) {
    if (alpha < value) alpha = value;
    _settled = false;
  }

  /// 固定节点位置（拖拽中），传 null 解除。
  void pin(String id, Offset? position) {
    if (position == null) {
      _fixed.remove(id);
      _lookup[id]?.velocityReset();
      return;
    }
    _fixed[id] = position;
    final node = _lookup[id];
    if (node != null) {
      node.x = position.dx;
      node.y = position.dy;
      node.vx = 0;
      node.vy = 0;
    }
    reheat();
  }

  void clearPins() => _fixed.clear();

  /// 推进一帧，返回是否仍在运动。
  bool tick() {
    if (_nodes.isEmpty) return false;
    alpha += (0 - alpha) * _alphaDecay;
    final linkDistance = forces.linkDistance;
    final linkStrength = forces.linkForce;
    final charge = -forces.repelForce;
    final center = forces.centerForce;
    _applyLinks(linkDistance, linkStrength, alpha);
    _applyCharge(charge, alpha);
    _applyCollide();
    for (final node in _nodes) {
      node.vx += (0 - node.x) * center * alpha;
      node.vy += (0 - node.y) * center * alpha;
    }
    for (final node in _nodes) {
      final fixed = _fixed[node.id];
      if (fixed != null) {
        node.x = fixed.dx;
        node.y = fixed.dy;
        node.vx = 0;
        node.vy = 0;
        continue;
      }
      node.x += node.vx;
      node.y += node.vy;
      node.vx *= 1 - _velocityDecay;
      node.vy *= 1 - _velocityDecay;
    }
    _settled = alpha < _alphaMin;
    return !_settled;
  }

  /// 首次布局：跑满迭代到收敛。
  void settle({int iterations = 300}) {
    for (var i = 0; i < iterations && !isSettled; i++) {
      tick();
    }
    alpha = 0;
    _settled = true;
  }

  void _applyLinks(double distance, double strength, double alpha) {
    for (final link in _links) {
      final source = link.source;
      final target = link.target;
      var dx = target.x + target.vx - source.x - source.vx;
      var dy = target.y + target.vy - source.y - source.vy;
      if (dx == 0) dx = _random.jiggle();
      if (dy == 0) dy = _random.jiggle();
      var length = math.sqrt(dx * dx + dy * dy);
      if (length == 0) continue;
      length = (length - distance) / length * alpha * strength;
      dx *= length;
      dy *= length;
      target.vx -= dx * link.bias;
      target.vy -= dy * link.bias;
      source.vx += dx * (1 - link.bias);
      source.vy += dy * (1 - link.bias);
    }
  }

  /// forceManyBody 的 Barnes-Hut 近似：远处的一簇节点按质心整体计算。
  void _applyCharge(double charge, double alpha) {
    var x0 = double.infinity, y0 = double.infinity;
    var x1 = -double.infinity, y1 = -double.infinity;
    for (final node in _nodes) {
      if (node.x < x0) x0 = node.x;
      if (node.y < y0) y0 = node.y;
      if (node.x > x1) x1 = node.x;
      if (node.y > y1) y1 = node.y;
    }
    if (!x0.isFinite) return;
    final size = math.max(x1 - x0, math.max(y1 - y0, 1e-6)) + 1;
    final tree = _Quad(x0 - 1, y0 - 1, x0 - 1 + size, y0 - 1 + size);
    for (final node in _nodes) {
      tree.insert(node);
    }
    tree.accumulate();
    for (final node in _nodes) {
      tree.apply(node, charge, alpha);
    }
  }

  /// forceCollide：用均匀网格收集邻居，重叠的节点按比例对推。
  void _applyCollide() {
    if (_nodes.length < 2) return;
    final cells = <(int, int), List<_Node>>{};
    for (final node in _nodes) {
      final cell = (
        (node.x / _collideRadius).floor(),
        (node.y / _collideRadius).floor(),
      );
      (cells[cell] ??= []).add(node);
    }
    for (final node in _nodes) {
      final cx = (node.x / _collideRadius).floor();
      final cy = (node.y / _collideRadius).floor();
      for (var x = cx - 1; x <= cx + 1; x++) {
        for (var y = cy - 1; y <= cy + 1; y++) {
          for (final other in cells[(x, y)] ?? const <_Node>[]) {
            if (identical(other, node)) continue;
            final dx = other.x - node.x;
            final dy = other.y - node.y;
            final squared = dx * dx + dy * dy;
            if (squared >= _collideRadius * _collideRadius * 4) continue;
            final distance = math.sqrt(squared);
            if (distance < 1e-6) {
              node.vx += _collideStrength * .5;
              node.vy += _collideStrength * .5;
              continue;
            }
            final push =
                (_collideRadius * 2 - distance) / distance * _collideStrength * .5;
            node.vx -= dx * push;
            node.vy -= dy * push;
            other.vx += dx * push;
            other.vy += dy * push;
          }
        }
      }
    }
  }
}

class _Node {
  _Node(this.id, this.index);
  final String id;
  final int index;
  double x = 0;
  double y = 0;
  double vx = 0;
  double vy = 0;
  double weight = 0;

  void velocityReset() {
    vx = 0;
    vy = 0;
  }
}

class _Link {
  _Link(this.source, this.target);
  final _Node source;
  final _Node target;
  double bias = .5;
}

class _Quad {
  _Quad(this.x0, this.y0, this.x1, this.y1);
  final double x0;
  final double y0;
  final double x1;
  final double y1;
  _Node? leaf;
  _Quad? nw;
  _Quad? ne;
  _Quad? sw;
  _Quad? se;
  double charge = 0;
  double cx = 0;
  double cy = 0;

  bool get _divided => nw != null;

  void insert(_Node node) {
    if (leaf == null && !_divided) {
      leaf = node;
      return;
    }
    if (_divided) {
      _childFor(node)!.insert(node);
      return;
    }
    final existing = leaf!;
    leaf = null;
    _subdivide();
    _childFor(existing)!.insert(existing);
    _childFor(node)!.insert(node);
  }

  void _subdivide() {
    final mx = (x0 + x1) / 2;
    final my = (y0 + y1) / 2;
    nw = _Quad(x0, y0, mx, my);
    ne = _Quad(mx, y0, x1, my);
    sw = _Quad(x0, my, mx, y1);
    se = _Quad(mx, my, x1, y1);
  }

  _Quad? _childFor(_Node node) {
    final east = node.x >= (x0 + x1) / 2;
    final south = node.y >= (y0 + y1) / 2;
    if (south) return east ? se : sw;
    return east ? ne : nw;
  }

  /// visitAfter：自底向上累计电荷与质心。
  void accumulate() {
    if (!_divided) {
      final node = leaf;
      if (node == null) {
        charge = 0;
        return;
      }
      charge = 1;
      cx = node.x;
      cy = node.y;
      return;
    }
    var total = 0.0;
    var wx = 0.0;
    var wy = 0.0;
    for (final child in [nw!, ne!, sw!, se!]) {
      child.accumulate();
      if (child.charge == 0) continue;
      total += child.charge;
      wx += child.cx * child.charge;
      wy += child.cy * child.charge;
    }
    charge = total;
    if (total > 0) {
      cx = wx / total;
      cy = wy / total;
    }
  }

  void apply(_Node node, double strength, double alpha) {
    if (charge == 0 || identical(leaf, node)) return;
    final width = x1 - x0;
    final dx = cx - node.x;
    final dy = cy - node.y;
    final square = dx * dx + dy * dy;
    if (width * width / _theta2 < square) {
      if (square > 0) {
        final factor = strength * charge * alpha / square;
        node.vx += dx * factor;
        node.vy += dy * factor;
      }
      return;
    }
    if (!_divided) {
      if (leaf == null || square == 0) return;
      final factor = strength * charge * alpha / square;
      node.vx += dx * factor;
      node.vy += dy * factor;
      return;
    }
    nw!.apply(node, strength, alpha);
    ne!.apply(node, strength, alpha);
    sw!.apply(node, strength, alpha);
    se!.apply(node, strength, alpha);
  }
}

/// 固定种子的伪随机，仅用于打破完全重合的节点，保证布局可复现。
class _Random {
  _Random(int seed) : _state = (seed == 0 ? 1 : seed) & 0x7fffffff;
  int _state;

  double next() {
    _state = (1103515245 * _state + 12345) & 0x7fffffff;
    return _state / 0x7fffffff;
  }

  double jiggle() => (next() - .5) * 1e-6;
}