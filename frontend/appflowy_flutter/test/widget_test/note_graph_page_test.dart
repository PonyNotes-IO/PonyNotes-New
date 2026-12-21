import 'package:appflowy/plugins/knowledge_graph/application/knowledge_graph_cubit.dart';
import 'package:appflowy/plugins/knowledge_graph/application/knowledge_graph_data.dart';
import 'package:appflowy/plugins/knowledge_graph/presentation/knowledge_graph_canvas.dart';
import 'package:appflowy/plugins/knowledge_graph/presentation/knowledge_graph_page.dart';
import 'package:appflowy_backend/log.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:appflowy/plugins/document/application/note_relations_controller.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/backlinks/backlink_panel.dart';
import 'package:appflowy/plugins/knowledge_graph/knowledge_graph_plugin.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:provider/provider.dart';
import 'package:appflowy_backend/protobuf/flowy-document/entities.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class _CapturingTabs extends MockBloc<TabsEvent, TabsState>
    implements TabsBloc {
  final events = <TabsEvent>[];
  @override
  void add(TabsEvent event) => events.add(event);
}

void main() {
  testWidgets(
      'document graph entry opens the relationship graph without a SpaceHub view redirect',
      (tester) async {
    final editor = EditorState(
      document: Document(root: pageNode(children: [paragraphNode()])),
    );
    final relations = NoteRelationsController(
      pageId: 'a',
      workspaceId: 'ws',
      identity: 'user/ws',
      editorState: editor,
    )
      ..views = {'a': ViewPB(id: 'a', name: 'Research methods')}
      ..links = DocumentLinksPB()
      ..loading = false;
    final tabs = _CapturingTabs();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider<TabsBloc>.value(
            value: tabs,
            child: ChangeNotifierProvider<NoteRelationsController?>.value(
              value: relations,
              child: BacklinkPanel(
                pageId: 'a',
                editorState: editor,
                editable: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Relationship graph'));
    expect(tabs.events, hasLength(1));
    var openedGraph = false;
    tabs.events.single.whenOrNull(
      openPlugin: (plugin, view, _) {
        expect(plugin, isA<KnowledgeGraphPlugin>());
        expect(plugin.id, 'knowledge_graph:a');
        expect(view, isNull, reason: 'SpaceHub intercepts ordinary view opens');
        openedGraph = true;
      },
    );
    expect(openedGraph, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tabs.close();
    relations.dispose();
    editor.dispose();
  });
  Future<List<CustomPainterSemantics>> waitForNodes(
    WidgetTester tester, {
    int? count,
  }) async {
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      final paints = tester.widgetList<CustomPaint>(
        find.descendant(
          of: find.byType(KnowledgeGraphCanvas),
          matching: find.byType(CustomPaint),
        ),
      );
      for (final paint in paints) {
        final nodes =
            paint.painter?.semanticsBuilder?.call(const Size(800, 600));
        if (nodes != null &&
            nodes.isNotEmpty &&
            (count == null || nodes.length == count)) {
          return nodes;
        }
      }
    }
    throw StateError('Graph layout did not complete');
  }

  testWidgets(
      'local relationship graph centers the current note and excludes distant notes',
      (tester) async {
    final note = ViewPB(id: 'note', name: 'Current note');
    final cubit = KnowledgeGraphCubit(
      workspaceId: 'workspace',
      loadViews: () async => [
        note,
        ViewPB(id: 'linked', name: 'Direct neighbor', parentViewId: 'note'),
        ViewPB(id: 'distant', name: 'Two hops away', parentViewId: 'linked'),
        ViewPB(id: 'unrelated', name: 'Unrelated'),
      ],
      loadDocument: (_) async => DocumentDataPB(),
    );
    addTearDown(cubit.close);
    await cubit.refresh();
    Log.shared.disableLog = true;
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    await tester.runAsync(
      () => rootBundle.loadString('assets/translations/en-US.json'),
    );
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en', 'US')],
        path: 'assets/translations',
        child: Builder(
          builder: (context) => MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: BlocProvider.value(
              value: cubit,
              child: KnowledgeGraphView(focusView: note, onOpen: (_) {}),
            ),
          ),
        ),
      ),
    );
    final nodes = await waitForNodes(tester, count: 2);
    expect(nodes.map((node) => node.properties.label).toSet(), {
      'Current note',
      'Direct neighbor',
    });
    final viewer = find.byType(InteractiveViewer);
    final transform =
        tester.widget<InteractiveViewer>(viewer).transformationController!;
    final current =
        nodes.singleWhere((n) => n.properties.label == 'Current note');
    expect(
      transform.toScene(tester.getSize(viewer).center(Offset.zero)),
      offsetMoreOrLessEquals(current.rect.center, epsilon: 0.5),
    );
  });
}
