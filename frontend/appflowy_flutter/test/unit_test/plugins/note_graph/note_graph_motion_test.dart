import 'dart:math' as math;

import 'package:appflowy/plugins/note_graph/presentation/note_graph_motion.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('entrance springs overshoot noticeably and stop scheduling frames', () {
    final motion = NoteGraphMotion(
      targets: {'a': const Offset(200, 0)},
      positions: {'a': Offset.zero},
      edges: [],
    );
    var furthest = 0.0;
    var moving = true;
    for (var frame = 0; frame < 600 && moving; frame++) {
      moving = motion.step(1 / 60);
      if (motion.positions['a']!.dx > furthest) {
        furthest = motion.positions['a']!.dx;
      }
    }
    // 欠阻尼（ζ=0.42）应当有约 23% 的过冲，肉眼可见地弹一下。
    expect(furthest, greaterThan(230));
    expect(furthest, lessThan(260));
    expect(moving, isFalse);
    expect(
      (motion.positions['a']! - const Offset(200, 0)).distance,
      lessThan(.5),
    );
  });

  test('an isolated dragged note stays where it was dropped', () {
    final rest = {'b': const Offset(100, 100)};
    final motion = NoteGraphMotion(targets: rest, positions: rest, edges: []);
    // 一步步拖到 400，模拟真实的指针轨迹，从而产生末速。
    for (var step = 1; step <= 10; step++) {
      motion.drag('b', Offset(100 + step * 30, 100));
      motion.step(1 / 60);
    }
    motion.release();
    var moving = true;
    for (var frame = 0; frame < 900 && moving; frame++) {
      moving = motion.step(1 / 60);
    }
    // 和 Obsidian 一致：拖到哪就留在哪，不回原位。
    expect(
      (motion.positions['b']! - const Offset(400, 100)).distance,
      lessThan(30),
    );
    expect(
      (motion.targets['b']! - const Offset(400, 100)).distance,
      lessThan(.01),
    );
    expect(moving, isFalse);
  });

  test('the drop position overshoots then springs back around it', () {
    final rest = {'b': Offset.zero};
    final motion = NoteGraphMotion(targets: rest, positions: rest, edges: []);
    for (var step = 1; step <= 10; step++) {
      motion.drag('b', Offset(step * 30, 0));
      motion.step(1 / 60);
    }
    motion.release();
    var furthest = 0.0;
    var moving = true;
    for (var frame = 0; frame < 900 && moving; frame++) {
      moving = motion.step(1 / 60);
      furthest = math.max(furthest, motion.positions['b']!.dx);
    }
    // 末速把节点推过落点（300），然后在落点附近回摆收敛。
    expect(furthest, greaterThan(310));
    expect(
      (motion.positions['b']! - const Offset(300, 0)).distance,
      lessThan(30),
    );
    expect(moving, isFalse);
  });

  test('a dragged note with no pointer history still settles without drift', () {
    final rest = {'b': Offset.zero};
    final motion = NoteGraphMotion(targets: rest, positions: rest, edges: []);
    // 瞬移式拖拽：没有连续轨迹，末速为零，松手后应就地静止。
    motion.drag('b', const Offset(250, 0));
    motion.release();
    var moving = true;
    for (var frame = 0; frame < 900 && moving; frame++) {
      moving = motion.step(1 / 60);
    }
    expect((motion.positions['b']! - const Offset(250, 0)).distance, lessThan(1));
    expect(moving, isFalse);
  });

  test('dragging pushes nearby notes away and leaves distant ones alone', () {
    final rest = {
      'a': Offset.zero,
      'near': const Offset(0, 150),
      'far': const Offset(0, 900),
    };
    final motion = NoteGraphMotion(targets: rest, positions: rest, edges: []);
    motion.drag('a', const Offset(0, 120));
    for (var frame = 0; frame < 30; frame++) {
      motion.step(1 / 60);
    }
    // 被推向远处的邻居真的动了，远处的孤立节点一动不动。
    expect(motion.positions['near']!.dy, greaterThan(150));
    expect(motion.positions['far'], const Offset(0, 900));
  });

  test(
      'drag attracts linked neighbors without moving distant independent notes',
      () {
    final rest = {
      'a': Offset.zero,
      'b': const Offset(170, 0),
      'c': const Offset(1000, 0),
    };
    final motion = NoteGraphMotion(
      targets: rest,
      positions: rest,
      edges: [('a', 'b'), ('b', 'a')],
    );
    motion.drag('a', const Offset(-100, 0));
    for (var frame = 0; frame < 40; frame++) {
      motion.step(1 / 60);
    }
    expect(motion.positions['a'], const Offset(-100, 0));
    expect(motion.positions['b']!.dx, lessThan(160));
    expect(motion.positions['c'], const Offset(1000, 0));
    motion.release();
    var moving = true;
    for (var frame = 0; frame < 600 && moving; frame++) {
      moving = motion.step(1 / 60);
    }
    expect(moving, isFalse);
    expect(
      motion.positions.values
          .every((point) => point.dx.isFinite && point.dy.isFinite),
      isTrue,
    );
  });

  test('nearby unlinked dots repel and settle without invented graph edges',
      () {
    final rest = {'a': Offset.zero, 'b': const Offset(140, 0)};
    final motion = NoteGraphMotion(targets: rest, positions: rest, edges: []);
    motion.drag('a', const Offset(120, 0));
    for (var frame = 0; frame < 30; frame++) {
      motion.step(1 / 60);
    }
    expect(motion.positions['b']!.dx, greaterThan(150));
    motion.release();
    var moving = true;
    for (var frame = 0; frame < 600 && moving; frame++) {
      moving = motion.step(1 / 60);
    }
    expect(moving, isFalse);
  });

  test('reduced motion snaps to targets with no residual velocity', () {
    final motion = NoteGraphMotion(
      targets: {'a': const Offset(200, 0)},
      positions: {'a': Offset.zero},
      edges: [],
    );
    motion.step(1 / 60);
    motion.snap();
    expect(motion.positions['a'], const Offset(200, 0));
    expect(motion.velocities['a'], Offset.zero);
    expect(motion.step(1 / 60), isFalse);
  });

  test('a resumed frame and coincident nodes remain finite', () {
    final motion = NoteGraphMotion(
      targets: {'a': Offset.zero, 'b': const Offset(150, 0)},
      positions: {'a': Offset.zero, 'b': Offset.zero},
      edges: [('a', 'b')],
    );
    motion.step(40);
    for (var frame = 0; frame < 300; frame++) {
      motion.step(1 / 30);
    }
    expect(
      motion.positions.values
          .every((point) => point.dx.isFinite && point.dy.isFinite),
      isTrue,
    );
    expect(
      (motion.positions['a']! - motion.positions['b']!).distance,
      greaterThan(60),
    );
  });
}
