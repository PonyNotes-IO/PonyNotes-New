import 'dart:math' as math;

import 'package:appflowy/plugins/note_graph/application/note_graph_data.dart';
import 'package:appflowy/plugins/note_graph/presentation/note_graph_layout.dart';
import 'package:appflowy/plugins/note_graph/presentation/note_graph_settings.dart';
import 'package:appflowy_backend/protobuf/flowy-document/entities.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ViewPB _note(String id) =>
    ViewPB(id: id, name: 'Note $id', layout: ViewLayoutPB.Document);

NoteLinkPB _link(String source, String target) => NoteLinkPB(
      srcPageId: source,
      srcBlockId: '$source-block',
      dstPageId: target,
      kind: 'reference',
      occurrence: 1,
    );

NoteGraphData _graph() => NoteGraphData.fromIndex(
      [for (final id in ['a', 'b', 'c', 'd', 'e']) _note(id)],
      DocumentLinksPB(
        outgoing: [
          _link('a', 'b'),
          _link('b', 'c'),
          _link('c', 'd'),
          _link('d', 'a'),
          _link('e', 'b'),
        ],
      ),
    );

void main() {
  group('local scope weights', () {
    test('the focal note gets weight 30 and neighbors decay per hop', () {
      final scope = _graph().localScope(focus: 'a');
      expect(scope.weights['a'], 30);
      // Obsidian: 30 - (30/jumps)*(hop+1) → jumps=1 时邻居为 0。
      expect(scope.weights['b'], 0);
      expect(scope.weights['d'], 0);
      expect(scope.weights.containsKey('c'), isFalse);
      expect(scope.data.notes.keys, unorderedEquals(['a', 'b', 'd']));
      // 只有与焦点直接相连的边可见。
      expect(
        scope.data.edges.map((edge) => edge.key),
        unorderedEquals([('a', 'b'), ('d', 'a')]),
      );
    });

    test('two hops reach the ring around the neighbors', () {
      final scope = _graph().localScope(focus: 'a', jumps: 2);
      expect(scope.weights['a'], 30);
      expect(scope.weights['b'], 15);
      expect(scope.weights['c'], 0);
      expect(scope.weights.containsKey('e'), isTrue);
    });

    test('backlink and forelink switches drop whole directions', () {
      final outOnly = _graph().localScope(focus: 'b', backlinks: false);
      expect(outOnly.data.notes.keys, unorderedEquals(['b', 'c']));
      final inOnly = _graph().localScope(focus: 'b', forelinks: false);
      expect(inOnly.data.notes.keys, unorderedEquals(['b', 'a', 'e']));
    });

    test('interlinks also draws links between the first ring of neighbors', () {
      final without = _graph().localScope(focus: 'a', jumps: 2);
      final withLinks = _graph().localScope(focus: 'a', jumps: 2, interlinks: true);
      expect(withLinks.data.edges.length, greaterThan(without.data.edges.length));
      expect(without.data.notes.keys, withLinks.data.notes.keys);
    });

    test('an unknown focus yields an empty scope but keeps its weight', () {
      final scope = _graph().localScope(focus: 'missing');
      expect(scope.data.notes, isEmpty);
      expect(scope.weights['missing'], 30);
    });
  });

  group('visual rules', () {
    test('node size is clamped between 8 and 30 times the multiplier', () {
      // clamp(3*sqrt(weight+1), 8, 30)
      expect(NoteGraphVisual.nodeSize(0, 1), 8);
      // 3*sqrt(weight+1) 未到下限时被夹到 8。
      expect(NoteGraphVisual.nodeSize(3, 1), 8);
      expect(NoteGraphVisual.nodeSize(9, 1), closeTo(3 * math.sqrt(10), 1e-9));
      expect(NoteGraphVisual.nodeSize(99, 1), 30);
      expect(NoteGraphVisual.nodeSize(99, 2), 60);
    });

    test('text fades in with the log2 of the zoom level', () {
      expect(NoteGraphVisual.textAlpha(1, 0), 1);
      expect(NoteGraphVisual.textAlpha(.5, 0), closeTo(0, .001));
      expect(NoteGraphVisual.textAlpha(.25, 0), 0);
      // textFadeMultiplier 越小，标签越早出现。
      expect(NoteGraphVisual.textAlpha(.5, -1), closeTo(1, .001));
    });

    test('force sliders map to the same internal strengths as Obsidian', () {
      // 默认滑杆位置：中心力 0.1、排斥力 10、连线力 1。
      expect(centerFromSlider(centerSliderPosition(.1)), closeTo(.1, 1e-9));
      expect(repelFromSlider(repelSliderPosition(1000)), closeTo(1000, 1e-6));
      expect(linkFromSlider(linkSliderPosition(1)), closeTo(1, 1e-9));
      // 排斥力按立方增长。
      expect(repelFromSlider(20), 8000);
    });

    test('color groups win over the default fill and match on title', () {
      const settings = NoteGraphSettings(
        colorGroups: [
          NoteGraphColorGroup(query: 'note b', color: Color(0xFF112233)),
          NoteGraphColorGroup(query: 'note', color: Color(0xFF445566)),
        ],
      );
      expect(settings.colorFor('b', 'Note b'), const Color(0xFF112233));
      expect(settings.colorFor('c', 'Note c'), const Color(0xFF445566));
      expect(settings.colorFor('x', 'Other'), isNull);
      const empty = NoteGraphSettings(
        colorGroups: [NoteGraphColorGroup(color: Color(0xFF112233))],
      );
      expect(empty.colorFor('b', 'Note b'), isNull);
    });
  });

  group('force simulation', () {
    test('a linked pair settles near the configured link distance', () {
      final layout = layoutNoteGraph(
        const NoteGraphLayoutInput(['a', 'b'], [('a', 'b')]),
      );
      final distance = (layout['a']! - layout['b']!).distance;
      // 默认 linkDistance=250，碰撞半径为 60*2，弹簧把这些带到一个稳定区间。
      expect(distance, inInclusiveRange(120, 400));
      expect(
        layout.values.every((point) => point.dx.isFinite && point.dy.isFinite),
        isTrue,
      );
    });

    test('link distance changes the resulting spread', () {
      Map<String, Offset> build(NoteGraphForceOptions forces) =>
          layoutNoteGraph(
            NoteGraphLayoutInput(
              ['a', 'b'],
              [('a', 'b')],
              forces: forces,
            ),
          );
      final tight = build(const NoteGraphForceOptions(linkDistance: 60));
      final loose = build(const NoteGraphForceOptions(linkDistance: 400));
      expect(
        (tight['a']! - tight['b']!).distance,
        lessThan((loose['a']! - loose['b']!).distance),
      );
    });

    test('seeded nodes keep their previous neighbourhood', () {
      final without = layoutNoteGraph(
        const NoteGraphLayoutInput(['a', 'b', 'c'], [('a', 'b'), ('b', 'c')]),
      );
      final withSeed = layoutNoteGraph(
        NoteGraphLayoutInput(
          ['a', 'b', 'c'],
          [('a', 'b'), ('b', 'c')],
          seed: const {'a': Offset(-400, 0), 'b': Offset(-200, 0)},
        ),
      );
      // 给了种子后 a 不会被拉回原点附近，而是围绕种子展开。
      expect(withSeed['a']!.dx, lessThan(without['a']!.dx - 100));
    });

    test('a single note converges near the origin and stays finite', () {
      final layout = layoutNoteGraph(const NoteGraphLayoutInput(['a'], []));
      expect(layout['a']!.distance, lessThan(200));
    });
  });
}