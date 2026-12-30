import 'package:appflowy/features/share_tab/data/models/share_access_level.dart';
import 'package:appflowy/features/shared_section/data/repositories/http_shared_pages_repository_impl.dart';
import 'package:appflowy/features/shared_section/data/repositories/shared_pages_repository.dart';
import 'package:appflowy/features/shared_section/logic/shared_section_bloc.dart';
import 'package:appflowy/features/shared_section/models/shared_page.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-notification/protobuf.dart';
import 'package:appflowy_backend/rust_stream.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockSharePagesRepository extends Mock implements SharedPagesRepository {}

class MockHttpRepository extends Mock implements HttpSharedPagesRepositoryImpl {}

void main() {
  late MockSharePagesRepository repository;
  late SharedSectionBloc bloc;
  const workspaceId = 'workspace-id';
  final initialPages = <SharedPage>[];
  final updatedPages = <SharedPage>[
    SharedPage(
      view: ViewPB(
        id: '1',
        name: 'Page 1',
      ),
      accessLevel: ShareAccessLevel.readOnly,
    ),
  ];

  setUp(() async {
    repository = MockSharePagesRepository();
    when(() => repository.getSharedPages())
        .thenAnswer((_) async => FlowyResult.success(initialPages));
    bloc = SharedSectionBloc(
      workspaceId: workspaceId,
      repository: repository,
    )..add(const SharedSectionEvent.init());
    await bloc.stream.firstWhere((state) => !state.isLoading);
  });

  tearDown(() async {
    await bloc.close();
  });

  Future<void> notify(List<SharedViewPB> views) async {
    final updated = bloc.stream.first;
    RustStreamReceiver.shared.observable.add(
      SubscribeObject(
        source: 'Workspace',
        id: workspaceId,
        ty: FolderNotification.DidUpdateSharedViews.value,
        payload: RepeatedSharedViewResponsePB(sharedViews: views).writeToBuffer(),
      ),
    );
    await updated;
  }

  test('mobile keeps combined pages until it switches to Rust fallback', () async {
    await bloc.close();
    final http = MockHttpRepository();
    when(() => http.usingRustFallback).thenReturn(false);
    when(() => http.getSharedPages())
        .thenAnswer((_) async => FlowyResult.success([...updatedPages]));
    bloc = SharedSectionBloc(workspaceId: workspaceId, repository: http)
      ..add(const SharedSectionEvent.init());
    await bloc.stream.firstWhere((state) => !state.isLoading);
    await notify([]);
    expect(bloc.state.sharedPages.single.view.id, '1');
    when(() => http.usingRustFallback).thenReturn(true);
    await notify([]);
    expect(bloc.state.sharedPages, isEmpty);
    verify(() => http.getSharedPages()).called(2);
  });

  test('cloud updates and revocations do not start another Rust fetch', () async {
    await notify([
      SharedViewPB(
        view: ViewPB(id: '1'),
        workspaceId: 'origin',
        accessLevel: AFAccessLevelPB.ReadAndWrite,
      ),
    ]);
    expect(bloc.state.sharedPages.single.workspaceId, 'origin');
    expect(
      bloc.state.sharedPages.single.accessLevel,
      ShareAccessLevel.readAndWrite,
    );
    await notify([]);
    expect(bloc.state.sharedPages, isEmpty);
    verify(() => repository.getSharedPages()).called(1);
  });

  blocTest<SharedSectionBloc, SharedSectionState>(
    'emits updated sharedPages on updateSharedPages',
    build: () => bloc,
    act: (bloc) => bloc.add(
      SharedSectionEvent.updateSharedPages(
        sharedPages: updatedPages,
      ),
    ),
    wait: const Duration(milliseconds: 100),
    expect: () => [
      SharedSectionState.initial().copyWith(
        sharedPages: updatedPages,
      ),
    ],
  );
}
