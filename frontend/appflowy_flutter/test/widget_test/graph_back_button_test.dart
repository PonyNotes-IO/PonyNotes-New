import 'package:appflowy/plugins/document/document.dart';
import 'package:appflowy/plugins/knowledge_graph/knowledge_graph_plugin.dart';
import 'package:appflowy/plugins/note_graph/note_graph_plugin.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc {
  final events = <TabsEvent>[];
  @override
  void add(TabsEvent event) => events.add(event);
}

void main() {
  testWidgets('an existing document returns to its latest graph only',
      (tester) async {
    final tabs = _Tabs();
    final origin = ValueNotifier<Plugin?>(null);
    addTearDown(origin.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider<TabsBloc>.value(
            value: tabs,
            child: GraphBackButton(returnGraph: origin),
          ),
        ),
      ),
    );
    final button = find.byType(FlowyIconButton);
    expect(button, findsNothing);
    for (final graph in [
      NoteGraphPlugin(focusView: ViewPB(id: 'local')),
      KnowledgeGraphPlugin(),
    ]) {
      origin.value = graph;
      await tester.pump();
      await tester.tap(button);
      expect(tabs.events.last, TabsEvent.openPlugin(plugin: graph));
    }
    origin.value = null;
    await tester.pump();
    expect(button, findsNothing);
  });
}
