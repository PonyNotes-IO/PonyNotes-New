import 'package:appflowy/core/config/kv.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/sidebar/folder/folder_bloc.dart';
import 'package:appflowy/workspace/presentation/home/menu/menu_shared_state.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/folder/_section_folder.dart';
import 'package:appflowy/workspace/presentation/home/menu/sidebar/shared/sidebar_reorderable_list.dart';
import 'package:appflowy/workspace/presentation/home/menu/view/draggable_view_item.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/user_profile.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/workspace.pb.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test_wrapper.dart';

class _WorkspaceBloc extends MockBloc<UserWorkspaceEvent, UserWorkspaceState>
    implements UserWorkspaceBloc {}

void main() {
  testWidgets('sidebar drag saves order across refreshes and remounts',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    const key = 'sidebarOrder.1.workspace.shared';

    Widget list(List<String> ids, String storageKey) => SidebarReorderableList(
          storageKey: storageKey,
          items: {
            for (final id in ids)
              id: (label: id, child: SizedBox(height: 40, child: Text(id))),
          },
        );

    await tester.pumpWidget(_panel(list(['A', 'B', 'C'], key)));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    await _drag(tester, 'C', 'A', targetFraction: 0.15);
    expect(prefs.getStringList(key), ['C', 'A', 'B']);
    await _drag(tester, 'C', 'B', targetFraction: 0.85);
    expect(prefs.getStringList(key), ['A', 'B', 'C']);
    await _drag(tester, 'A', 'C', targetFraction: 0.85);
    expect(prefs.getStringList(key), ['B', 'C', 'A']);

    List<double> rowPositions(List<String> ids) =>
        ids.map((id) => tester.getTopLeft(find.text(id)).dy).toList();
    final expectedPositions = rowPositions(['B', 'C', 'A']);

    await tester.pumpWidget(_panel(list(['A', 'C', 'D'], key)));
    await tester.pumpAndSettle();
    expect(rowPositions(['C', 'A', 'D']), expectedPositions);

    await tester.pumpWidget(_panel(list(['A', 'C', 'D'], '$key.other')));
    await tester.pumpAndSettle();
    expect(rowPositions(['A', 'C', 'D']), expectedPositions);

    await tester.pumpWidget(_panel(list(['A', 'C', 'D'], key)));
    await tester.pumpAndSettle();
    expect(rowPositions(['C', 'A', 'D']), expectedPositions);
  });

  testWidgets('private spaces can be reordered after a saved order read error',
      (tester) async {
    const key = 'sidebarOrder.0.workspace.private';
    SharedPreferences.setMockInitialValues({key: 'invalid order'});
    getIt.registerSingleton<KeyValueStorage>(DartKeyValue());
    getIt.registerSingleton(MenuSharedState());
    getIt.registerSingleton(PluginSandbox());
    addTearDown(getIt.reset);

    final bloc = _WorkspaceBloc();
    when(() => bloc.state).thenReturn(
      UserWorkspaceState(
        userProfile: UserProfilePB(),
        currentWorkspace: UserWorkspacePB(workspaceId: 'workspace'),
        isCollabWorkspaceOn: true,
      ),
    );

    await tester.pumpWidget(
      WidgetTestWrapper(
        child: BlocProvider<UserWorkspaceBloc>.value(
          value: bloc,
          child: SectionFolder(
            title: 'Private',
            spaceType: FolderSpaceType.private,
            views: [
              for (final name in ['First', 'Second', 'Third'])
                ViewPB(
                  id: name,
                  name: name,
                  extra: '{"is_space":true,"space_permission":1}',
                ),
            ],
            expandButtonTooltip: '',
            addButtonTooltip: '',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    await _drag(tester, 'Third', 'First', targetFraction: 0.15);
    expect(prefs.getStringList(key), ['Third', 'First', 'Second']);
    expect(
      tester.getTopLeft(find.text('Third')).dy,
      lessThan(tester.getTopLeft(find.text('First')).dy),
    );

    await _drag(tester, 'Third', 'Second', targetFraction: 0.85);
    expect(prefs.getStringList(key), ['First', 'Second', 'Third']);
  });

  testWidgets('database rows use the pointer to distinguish edge and center',
      (tester) async {
    final source = ViewPB(id: 'source', layout: ViewLayoutPB.Document);
    final target = ViewPB(id: 'target', layout: ViewLayoutPB.Grid);
    var drops = 0;

    Widget row(ViewPB view) => DraggableViewItem(
          view: view,
          isFirstChild: view == source,
          previousViewId: view == target ? source.id : null,
          feedback: (_) => const SizedBox(height: 40, width: 100),
          onMove: (_, __) => drops++,
          child: SizedBox(
            height: 40,
            width: double.infinity,
            child: Text(view.id),
          ),
        );

    await tester
        .pumpWidget(_panel(Column(children: [row(source), row(target)])));
    await _drag(tester, 'source', 'target');
    expect(drops, 0);
    await _drag(tester, 'source', 'target', targetFraction: 0.85);
    expect(drops, 1);
  });
}

Widget _panel(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

Future<void> _drag(
  WidgetTester tester,
  String source,
  String target, {
  double targetFraction = 0.5,
}) async {
  final row = find
      .ancestor(of: find.text(target), matching: find.byType(SizedBox))
      .first;
  final targetRect = tester.getRect(row);
  final gesture = await tester.startGesture(
    tester.getCenter(find.text(source)),
    kind: PointerDeviceKind.mouse,
  );
  await gesture.moveBy(const Offset(25, 0));
  await tester.pump();
  await gesture.moveTo(
    Offset(
      targetRect.center.dx,
      targetRect.top + targetRect.height * targetFraction,
    ),
  );
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}
