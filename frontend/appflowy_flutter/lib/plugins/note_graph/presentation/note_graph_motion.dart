import 'dart:math' as math;
import 'dart:ui';

import 'note_graph_settings.dart';

/// 与布局仿真同源的弹簧系统。
///
/// 每个节点记住自己的平衡点，位移越大回拉越强；连线是张紧的弹簧，会把邻居
/// 一起拽动；靠得太近的节点按半径互推。拖拽时不只移动节点本身，还向 600px 内
/// 的节点发出随距离衰减的推力场（对应 d3 重新加热 alpha 后的电荷），把它们顶开。
///
/// 松手时落点成为该节点**新的平衡点**——和 Obsidian 一样，拖到哪就留在哪；
/// 同时保留拖拽末速，节点会在落点附近过冲、回摆几次再停，邻居则被各自的回拉力
/// 和连线张力收拢回来。这就是"q 弹"的来源，而不是把节点拉回原点。
class NoteGraphMotion {
  NoteGraphMotion({
    required Map<String, Offset> targets,
    required Map<String, Offset> positions,
    required Iterable<(String, String)> edges,
    NoteGraphForceOptions forces = const NoteGraphForceOptions(),
    Map<String, int> weights = const {},
  })  : targets = Map.of(targets),
        positions = {
          for (final entry in targets.entries)
            entry.key: positions[entry.key] ?? entry.value,
        },
        _forces = forces {
    final pairs = <(String, String)>{};
    for (final (a, b) in edges) {
      if (a == b || !targets.containsKey(a) || !targets.containsKey(b)) {
        continue;
      }
      final key = a.compareTo(b) < 0 ? (a, b) : (b, a);
      if (pairs.add(key)) {
        _links.add((key.$1, key.$2, (targets[a]! - targets[b]!).distance));
      }
    }
    velocities = {for (final id in targets.keys) id: Offset.zero};
    _radius.addAll({
      for (final id in targets.keys)
        id: math.max(
          46.0,
          NoteGraphVisual.nodeSize(
                (weights[id] ?? 0).toDouble(),
                1,
              ) *
              3.1,
        ),
    });
  }

  final Map<String, Offset> targets;
  final Map<String, Offset> positions;
  late final Map<String, Offset> velocities;
  final _links = <(String, String, double)>[];
  final Map<String, double> _radius = {};
  NoteGraphForceOptions _forces;
  String? pinned;
  double _quietTime = 0;

  /// 拖拽末速，用来在松手瞬间给节点一点冲量，使它在**新位置**附近过冲。
  Offset _dragVelocity = Offset.zero;

  /// 阻尼比。低于临界阻尼（1.0）才会过冲；0.42 让回弹明显弹一两次再停。
  static const double _dampingRatio = .42;

  /// 拖拽推力场的半径上限，超出这个距离的节点完全不受影响。
  static const double _fieldRadius = 600;

  /// 松手时保留的冲量上限，换算成过冲约 30px——够看出"弹"，又不会甩飞。
  static const double _releaseImpulse = 200;

  /// 连线张力：linkStrength 直接作为弹簧系数基准（默认 1 → 36）。
  double get _linkTension => 36 * _forces.linkForce.clamp(0.01, 1);

  /// 中心回拉：以中心力 0.1 为基准换算，默认值下等价于 48。
  double get _centerPull => 480 * _forces.centerForce.clamp(.0001, 1);

  /// 排斥：以排斥力 1000 为基准，默认值下等价于 55。
  double get _repulsion => 55 * (_forces.repelForce / 1000).clamp(.01, 8);

  /// 阻尼系数取临界阻尼的固定比例，中心力变化时回弹手感保持一致。
  double get _damping => (2 * _dampingRatio * math.sqrt(_centerPull))
      .clamp(2.0, 18.0);

  void setForces(NoteGraphForceOptions forces) {
    _forces = forces;
    _quietTime = 0;
  }

  double _radiusOf(String id) => _radius[id] ?? 62;

  void drag(String id, Offset position) {
    if (!positions.containsKey(id)) return;
    final previous = positions[id]!;
    pinned = id;
    // 记录拖拽末速，松手时转成冲量，让节点在新位置附近过冲再弹回。
    final delta = position - previous;
    if (delta.distanceSquared > .01) {
      _dragVelocity = _dragVelocity * .6 + delta * .4 * 60;
      final speed = _dragVelocity.distance;
      if (speed > _releaseImpulse) {
        _dragVelocity = _dragVelocity / speed * _releaseImpulse;
      }
    }
    positions[id] = position;
    velocities[id] = Offset.zero;
    _quietTime = 0;
  }

  /// 松手：落点成为该节点新的平衡点（与 Obsidian 一致，拖到哪就留在哪），
  /// 同时保留拖拽末速。节点因此会在落点附近过冲、回摆，而不是一放就死；
  /// 邻居由各自的回拉力与连线张力收拢回来。
  void release() {
    final id = pinned;
    pinned = null;
    if (id != null && positions.containsKey(id)) {
      targets[id] = positions[id]!;
      velocities[id] = _dragVelocity;
    }
    _dragVelocity = Offset.zero;
    _quietTime = 0;
  }

  void snap() {
    positions.addAll(targets);
    for (final id in velocities.keys) {
      velocities[id] = Offset.zero;
    }
    pinned = null;
    _quietTime = 1;
  }

  /// Returns true while another frame is useful. Semi-implicit substeps keep
  /// low-frame-rate devices from amplifying spring forces after a pause.
  bool step(double elapsedSeconds) {
    if (positions.isEmpty) return false;
    final elapsed = elapsedSeconds.clamp(0.0, .05);
    if (elapsed == 0) return true;
    final substeps = (elapsed / (1 / 120)).ceil();
    final dt = elapsed / substeps;
    final centerPull = _centerPull;
    final linkTension = _linkTension;
    final repulsion = _repulsion;
    final damping = _damping;
    final pinnedId = pinned;
    final anchor = pinnedId == null ? null : positions[pinnedId];
    // 推力场的总强度：默认排斥力下，100px 处的推力约能顶开 12px。
    final field = _forces.repelForce.clamp(200.0, 8000.0) * 60;
    var maxSpeed = 0.0;
    var maxForce = 0.0;
    for (var iteration = 0; iteration < substeps; iteration++) {
      final forces = {
        for (final id in positions.keys)
          id: (targets[id]! - positions[id]!) * centerPull -
              velocities[id]! * damping,
      };
      for (final (a, b, rest) in _links) {
        final delta = positions[b]! - positions[a]!;
        final distance = math.max(delta.distance, .01);
        final tension = delta / distance * ((distance - rest) * linkTension);
        forces[a] = forces[a]! + tension;
        forces[b] = forces[b]! - tension;
      }
      // 每个节点用自己的半径做碰撞，权重大的节点占更大的地盘。
      final cells = <(int, int), List<String>>{};
      const cellSize = 62.0;
      for (final entry in positions.entries) {
        final cell = (
          (entry.value.dx / cellSize).floor(),
          (entry.value.dy / cellSize).floor()
        );
        (cells[cell] ??= []).add(entry.key);
      }
      for (final entry in positions.entries) {
        final id = entry.key;
        final reach = _radiusOf(id);
        final x = (entry.value.dx / cellSize).floor();
        final y = (entry.value.dy / cellSize).floor();
        for (var cx = x - 1; cx <= x + 1; cx++) {
          for (var cy = y - 1; cy <= y + 1; cy++) {
            for (final other in cells[(cx, cy)] ?? <String>[]) {
              if (id.compareTo(other) >= 0) continue;
              final delta = entry.value - positions[other]!;
              final distance = delta.distance;
              // 基准 62 保持不变（既有手感），权重更大的节点额外占位。
              final limit = math.max(
                62,
                reach + _radiusOf(other) - 62,
              );
              if (distance >= limit) continue;
              final direction =
                  distance < .01 ? const Offset(1, 0) : delta / distance;
              final push = direction * ((limit - distance) * repulsion);
              forces[id] = forces[id]! + push;
              forces[other] = forces[other]! - push;
            }
          }
        }
      }
      // 拖拽时的推力场：附近节点被顶开，半径之外的完全不受影响。
      if (anchor != null) {
        for (final entry in positions.entries) {
          if (entry.key == pinnedId) continue;
          final delta = entry.value - anchor;
          final distance = delta.distance;
          if (distance > _fieldRadius) continue;
          final direction =
              distance < .01 ? const Offset(1, 0) : delta / distance;
          forces[entry.key] =
              forces[entry.key]! + direction * (field / math.max(distance, 40));
        }
      }
      maxSpeed = 0;
      maxForce = 0;
      for (final id in positions.keys) {
        maxForce = math.max(maxForce, forces[id]!.distance);
        if (id == pinnedId) continue;
        final velocity = velocities[id]! + forces[id]! * dt;
        velocities[id] = velocity.distance > 1500
            ? velocity / velocity.distance * 1500
            : velocity;
        positions[id] = positions[id]! + velocities[id]! * dt;
        maxSpeed = math.max(maxSpeed, velocities[id]!.distance);
      }
    }
    _quietTime = maxSpeed < .8 && maxForce < 4 ? _quietTime + elapsed : 0;
    return _quietTime < .18;
  }
}