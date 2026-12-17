import 'package:appflowy/plugins/document/document.dart';
import 'package:appflowy/plugins/knowledge_graph/knowledge_graph_plugin.dart';
import 'package:appflowy/plugins/note_graph/note_graph_plugin.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/home/desktop_home_screen.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart' show verify, verifyNever, when;
import 'package:provider/provider.dart';

class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc {
  final events = <TabsEvent>[];
  @override
  void add(TabsEvent event) => events.add(event);
}

class _Document extends Fake implements DocumentPlugin {
  @override
  String get id => 'note';
  @override
  final returnGraph = ValueNotifier<Plugin?>(null);
}

void main() {
  testWidgets('latest view echo preserves the matching tab graph link',
      (tester) async {
    final tabs = _Tabs();
    getIt.registerSingleton<PluginSandbox>(PluginSandbox());
    addTearDown(() => getIt.reset());
    final state = TabsState();
    addTearDown(state.dispose);
    when(() => tabs.state).thenReturn(state);
    final document = _Document();
    addTearDown(document.returnGraph.dispose);
    state.currentPageManager.setPlugin(document, false, false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider<TabsBloc>.value(
            value: tabs,
            child: ChangeNotifierProvider.value(
              value: state.currentPageManager.notifier,
              child: const Row(
                children: [
                  GraphBackButton(viewId: 'note'),
                  GraphBackButton(viewId: 'other'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final button = find.text('Back to graph');
    expect(button, findsNothing);
    for (final graph in [
      NoteGraphPlugin(),
      NoteGraphPlugin(focusView: ViewPB(id: 'local')),
      KnowledgeGraphPlugin(),
      KnowledgeGraphPlugin(focusView: ViewPB(id: 'local')),
    ]) {
      state.openPlugin(plugin: _Document()..returnGraph.value = graph);
      final echo = ViewPB(id: document.id, name: 'Updated title');
      DesktopHomeScreen.openLatestView(tabs, echo);
      verifyNever(() => tabs.openPlugin(echo));
      await tester.pump();
      expect(button, findsOneWidget);
      await tester.tap(button);
      expect(tabs.events.last, TabsEvent.openPlugin(plugin: graph));
    }
    final other = ViewPB(id: 'other');
    DesktopHomeScreen.openLatestView(tabs, other);
    verify(() => tabs.openPlugin(other)).called(1);

    state.openPlugin(plugin: _Document());
    await tester.pump();
    expect(button, findsNothing);
  });
}
