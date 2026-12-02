import 'package:appflowy/core/config/kv.dart';
import 'package:appflowy/core/config/kv_keys.dart';
import 'package:appflowy/mobile/presentation/home/space/mobile_space.dart';
import 'package:appflowy/workspace/application/favorite/favorite_bloc.dart';
import 'package:appflowy/workspace/application/sidebar/folder/folder_bloc.dart';
import 'package:appflowy/workspace/application/sidebar/space/space_bloc.dart';
import 'package:appflowy/workspace/application/view/expanded_views_cache.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('restores a collapsed workspace section and space after reload', (
    tester,
  ) async {
    final space = ViewPB(id: 'space-a', name: 'Folder');
    final blocs = await tester.runAsync(() async {
      Log.shared.disableLog = true;
      SharedPreferences.setMockInitialValues({
        KVKeys.expandedViews: '{"legacy-page":true}',
      });
      GetIt.I.registerFactory<KeyValueStorage>(DartKeyValue.new);
      addTearDown(GetIt.I.reset);

      final section = FolderBloc(
        type: FolderSpaceType.private,
        workspaceId: 'workspace-a',
      );
      final spaceBloc = SpaceBloc(
        userProfile: UserProfilePB(),
        workspaceId: 'workspace-a',
      );
      addTearDown(spaceBloc.close);
      final collapsed = Future.wait([
        section.stream.firstWhere((state) => !state.isExpanded),
        spaceBloc.stream.firstWhere((state) => !state.isExpanded),
      ]);
      section.add(const FolderEvent.expandOrUnExpand());
      spaceBloc.add(SpaceEvent.expand(space, false));
      await collapsed;
      await section.close();

      await (await SharedPreferences.getInstance()).reload();
      await ExpandedViewsCache.instance.reload();

      final restoredSection = FolderBloc(
        type: FolderSpaceType.private,
        workspaceId: 'workspace-a',
      );
      final otherWorkspaceSection = FolderBloc(
        type: FolderSpaceType.private,
        workspaceId: 'workspace-b',
      );
      addTearDown(restoredSection.close);
      addTearDown(otherWorkspaceSection.close);
      expect(restoredSection.state.isExpanded, isFalse);
      expect(otherWorkspaceSection.state.isExpanded, isTrue);
      expect(ExpandedViewsCache.instance.isExpanded('legacy-page'), isTrue);

      final favoriteBloc = FavoriteBloc();
      addTearDown(favoriteBloc.close);
      return (favoriteBloc, spaceBloc);
    });

    final (favoriteBloc, spaceBloc) = blocs!;
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(
          value: spaceBloc,
          child: MobileSpaceItem(space: space, favoriteBloc: favoriteBloc),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final arrow = find.byType(AnimatedRotation);
    expect(tester.widget<AnimatedRotation>(arrow).turns, -0.25);

    final folder = find.text('Folder');
    await tester.tap(folder);
    await tester.tap(folder);
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedRotation>(arrow).turns, -0.25);
  });
}
