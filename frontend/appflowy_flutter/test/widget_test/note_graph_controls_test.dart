import 'package:appflowy/plugins/note_graph/application/note_graph_cubit.dart';
import 'package:appflowy/plugins/note_graph/presentation/note_graph_canvas.dart';
import 'package:appflowy/plugins/note_graph/presentation/note_graph_page.dart';
import 'package:appflowy/plugins/note_graph/presentation/note_graph_settings.dart';
import 'package:appflowy_backend/protobuf/flowy-document/entities.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

List<ViewPB> _notes() => [
      ViewPB(id: 'a', name: 'Research methods'),
      ViewPB(id: 'b', name: 'Reading notes'),
      ViewPB(id: 'c', name: 'Project planning'),
      ViewPB(id: 'd', name: 'Unconnected note'),
    ];

NoteLinkPB _link(String source, String target) => NoteLinkPB(
      srcPageId: source,
      srcBlockId: '$source-block',
      dstPageId: target,
      kind: 'reference',
      occurrence: 1,
    );

NoteGraphCubit _cubit() => NoteGraphCubit(
      workspaceId: 'workspace',
      loadViews: () async => _notes(),
      loadLinks: () async => DocumentLinksPB(
        indexedPages: 4,
        outgoing: [_link('a', 'b'), _link('b', 'c')],
      ),
    );

Future<void> _mount(
  WidgetTester tester,
  NoteGraphCubit cubit, {
  String? focus,
}) async {
  await cubit.refresh();
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF386C65)),
      ),
      home: BlocProvider.value(
        value: cubit,
        child: Scaffold(
          body: NoteGraphView(focusId: focus, onOpen: (_, __) {}),
        ),
      ),
    ),
  );
  for (var attempt = 0; attempt < 80; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    final paints = tester.widgetList<CustomPaint>(
      find.descendant(
        of: find.byType(NoteGraphCanvas),
        matching: find.byType(CustomPaint),
      ),
    );
    if (paints.any(
      (paint) =>
          paint.painter?.semanticsBuilder?.call(const Size(800, 500)).isNotEmpty ==
          true,
    )) {
      await tester.pumpAndSettle();
      return;
    }
  }
  throw StateError('Note graph layout did not complete');
}

Future<void> _openSection(WidgetTester tester, String slug) async {
  final collapsed = find.byTooltip('Graph settings');
  if (collapsed.evaluate().isNotEmpty) {
    await tester.tap(collapsed);
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(ValueKey('note-graph-section-$slug')));
  await tester.pumpAndSettle();
}

NoteGraphSettings _settings(WidgetTester tester) =>
    tester.widget<NoteGraphCanvas>(find.byType(NoteGraphCanvas)).settings;

void main() {
  testWidgets('the controls panel starts collapsed and reopens on demand',
      (tester) async {
    final cubit = _cubit();
    await _mount(tester, cubit);
    expect(find.byTooltip('Graph settings'), findsOneWidget);
    expect(find.text('Filters'), findsNothing);
    await tester.tap(find.byTooltip('Graph settings'));
    await tester.pumpAndSettle();
    expect(find.text('Filters'), findsOneWidget);
    expect(find.text('Groups'), findsOneWidget);
    expect(find.text('Display'), findsOneWidget);
    expect(find.text('Forces'), findsOneWidget);
    await tester.tap(find.byTooltip('Hide'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Graph settings'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
  });

  testWidgets('display sliders and arrows reach the canvas settings',
      (tester) async {
    final cubit = _cubit();
    await _mount(tester, cubit);
    expect(_settings(tester).display.showArrow, isFalse);
    await _openSection(tester, 'display');
    await tester.tap(find.text('Arrows'));
    await tester.pumpAndSettle();
    expect(_settings(tester).display.showArrow, isTrue);
    await tester.tap(find.text('Titles'));
    await tester.pumpAndSettle();
    expect(_settings(tester).display.labels, isFalse);
    // 拖动「节点大小」滑杆（显示分组里第二个），倍率随之变化。
    await tester.drag(find.byType(Slider).at(1), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(_settings(tester).display.nodeSize, greaterThan(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
  });

  testWidgets('force sliders update the simulation parameters', (tester) async {
    final cubit = _cubit();
    await _mount(tester, cubit);
    expect(_settings(tester).forces, const NoteGraphForceOptions());
    await _openSection(tester, 'forces');
    await tester.drag(find.byType(Slider).first, const Offset(-60, 0));
    await tester.pumpAndSettle();
    expect(_settings(tester).forces, isNot(const NoteGraphForceOptions()));
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
  });

  testWidgets('a color group colors the matching node', (tester) async {
    final cubit = _cubit();
    await _mount(tester, cubit);
    await _openSection(tester, 'groups');
    await tester.tap(find.text('New group'));
    await tester.pumpAndSettle();
    expect(_settings(tester).colorGroups, hasLength(1));
    await tester.enterText(
      find.byKey(const ValueKey('note-graph-group-0')),
      'Reading',
    );
    await tester.pumpAndSettle();
    final group = _settings(tester).colorGroups.single;
    expect(group.query, 'Reading');
    expect(group.matches('Reading notes'), isTrue);
    expect(group.matches('Research methods'), isFalse);
    // 删除分组后回到默认配色。
    await tester.tap(find.byTooltip('Remove group'));
    await tester.pumpAndSettle();
    expect(_settings(tester).colorGroups, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
  });

  testWidgets('reset restores every default option', (tester) async {
    final cubit = _cubit();
    await _mount(tester, cubit);
    await _openSection(tester, 'display');
    await tester.tap(find.text('Arrows'));
    await tester.pumpAndSettle();
    expect(_settings(tester).display.showArrow, isTrue);
    await tester.tap(find.byTooltip('Restore defaults'));
    await tester.pumpAndSettle();
    expect(_settings(tester).display, const NoteGraphDisplayOptions());
    expect(_settings(tester).filter, const NoteGraphFilterOptions());
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
  });

  testWidgets('the timelapse animation reveals the graph progressively',
      (tester) async {
    final cubit = _cubit();
    await _mount(tester, cubit);
    expect(find.text('4 notes · 2 directed relationships'), findsOneWidget);
    // 面板默认收起，先展开才能看到「生成动画」按钮。
    await tester.tap(find.byTooltip('Graph settings'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('note-graph-animate')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('note-graph-animate')));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pumpAndSettle();
    // 动画结束后回到完整图谱，不残留中间状态。
    expect(find.text('4 notes · 2 directed relationships'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
  });

  testWidgets('local scope only offers local filters', (tester) async {
    final cubit = _cubit();
    await _mount(tester, cubit, focus: 'b');
    await _openSection(tester, 'filters');
    expect(find.text('Depth'), findsOneWidget);
    expect(find.text('Backlinks'), findsOneWidget);
    expect(find.text('Forelinks'), findsOneWidget);
    expect(find.text('Neighbor links'), findsOneWidget);
    // 局部图谱不提供「孤立笔记」开关。
    expect(find.text('Orphan notes'), findsNothing);
    await tester.tap(find.text('Forelinks'));
    await tester.pumpAndSettle();
    expect(_settings(tester).filter.forelinks, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
  });
}