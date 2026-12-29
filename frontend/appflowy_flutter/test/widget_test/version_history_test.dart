import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:appflowy/core/config/kv.dart';
import 'package:appflowy/features/page_access_level/logic/page_access_level_bloc.dart';
import 'package:appflowy/features/share_tab/data/models/share_access_level.dart';
import 'package:appflowy/features/version_history/save_snapshot_button.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/plugins/document/application/document_collaborators_bloc.dart'
    show
        DocumentCollaboratorsBloc,
        DocumentCollaboratorsEvent,
        DocumentCollaboratorsState;
import 'package:appflowy/plugins/shared/share/share_bloc.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/user/application/auth/auth_service.dart';
import 'package:appflowy/util/int64_extension.dart';
import 'package:appflowy/workspace/application/favorite/favorite_bloc.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/application/view_info/view_info_bloc.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy/workspace/presentation/widgets/more_view_actions/more_view_actions.dart';
import 'package:appflowy/workspace/presentation/widgets/more_view_actions/widgets/export_action.dart';
import 'package:appflowy/workspace/presentation/widgets/unified_view_top_right_actions.dart';
import 'package:appflowy/workspace/presentation/widgets/user_avatar.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/dart-ffi/protobuf.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:appflowy/features/version_history/version_history_index_page.dart';
import 'package:appflowy/features/version_history/version_history_page.dart';
import 'package:appflowy/features/version_history/version_history_service.dart';
import 'package:appflowy/features/version_history/version_history_diff_view.dart';
import 'package:appflowy/features/version_history/version_history_diff.dart';
import 'package:appflowy/plugins/document/application/document_data_pb_extension.dart';
import 'package:appflowy/workspace/application/settings/appearance/appearance_cubit.dart';
import 'package:appflowy/workspace/application/settings/appearance/base_appearance.dart';
import 'package:appflowy/workspace/application/settings/appearance/desktop_appearance.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-error/code.pbenum.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:appflowy_result/appflowy_result.dart' show FlowyResult;
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:easy_localization/easy_localization.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flowy_infra/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protobuf/protobuf.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_asset_bundle.dart';

class _Auth extends Mock implements AuthService {}

class _Appearance extends Mock implements AppearanceSettingsCubit {}

class _Access extends MockBloc<PageAccessLevelEvent, PageAccessLevelState>
    implements PageAccessLevelBloc {}

class _Workspace extends MockBloc<UserWorkspaceEvent, UserWorkspaceState>
    implements UserWorkspaceBloc {}

class _Share extends MockBloc<ShareEvent, ShareState> implements ShareBloc {}

class _Tabs extends MockBloc<TabsEvent, TabsState> implements TabsBloc {}

class _HistoryIndex extends VersionHistoryService {
  final requests = <(String, String, String?)>[];
  Future<DocumentHistoryIndexPB>? response;

  @override
  Future<DocumentHistoryIndexPB> listDocuments({
    required String search,
    required String workspace,
    DocumentHistorySummaryPB? after,
  }) async {
    requests.add((search, workspace, after?.documentId));
    if (response != null) return response!;
    if (search.isNotEmpty) return DocumentHistoryIndexPB();
    return DocumentHistoryIndexPB(
      items: [
        DocumentHistorySummaryPB(
          documentId: after == null ? 'weekly' : 'plans',
          name: after == null ? 'Weekly notes' : 'Plans',
          workspaceId: 'team',
          workspaceName: 'Team',
          latestVersionAt: Int64(1793840400000),
          path: ['Projects'],
        ),
      ],
      hasMore: after == null && workspace.isEmpty,
    );
  }
}

class _History extends VersionHistoryService {
  int saves = 0;
  int restores = 0;
  final edits = <DocumentBlockEditPB>[];
  final gets = <String>[];
  int pageSize = 50;
  final pendingGets = <String, Completer<DocumentDataPB>>{};
  bool fail = false;
  bool failRestore = false;
  Object? listFailure;
  Completer<DocumentSnapshotMetaPB>? pending;
  Completer<void>? pendingRestore;
  final versions = <DocumentSnapshotMetaPB>[];
  final contents = <String, DocumentDataPB>{};
  late DocumentDataPB current = document.deepCopy();
  final document = DocumentDataPBFromTo.fromDocument(
    Document(
      root: pageNode(
        children: [
          headingNode(level: 1, text: 'Project notes'),
          paragraphNode(
            text: 'The content saved before the next major change.',
          ),
          bulletedListNode(text: 'A saved version stays read only.'),
          paragraphNode(
            text: 'The original document remains open and editable.',
          ),
        ],
      ),
    ),
  )!;

  @override
  Future<DocumentHistoryListPB> list(
    String documentId, {
    int offset = 0,
  }) async {
    if (listFailure != null) throw listFailure!;
    return DocumentHistoryListPB(
      items: versions.skip(offset).take(pageSize),
      hasMore: versions.length > offset + pageSize,
      blockEdits: edits.where(
        (edit) => edit.snapshotId.isEmpty
            ? offset == 0
            : versions
                .skip(offset)
                .take(pageSize)
                .any((item) => item.snapshotId == edit.snapshotId),
      ),
      retentionDays: 7,
    );
  }

  @override
  Future<DocumentSnapshotMetaPB> save(String documentId) async {
    saves++;
    if (fail) throw FlowyError(msg: 'offline');
    final version = pending != null
        ? await pending!.future
        : DocumentSnapshotMetaPB(
            snapshotId: 'saved-$saves',
            objectId: documentId,
            createdAt: Int64(1793840400000),
          );
    return store(version);
  }

  DocumentSnapshotMetaPB store(DocumentSnapshotMetaPB version) {
    for (final existing in versions) {
      if (!compareHistory((current, contents[existing.snapshotId]!))
          .hasChanges) {
        return existing.deepCopy()..reused = true;
      }
    }
    versions.insert(0, version);
    contents[version.snapshotId] = current.deepCopy();
    return version;
  }

  @override
  Future<DocumentDataPB> get(String documentId, String snapshotId) async {
    gets.add(snapshotId);
    if (pendingGets.containsKey(snapshotId)) {
      return pendingGets[snapshotId]!.future;
    }
    return contents[snapshotId]!.deepCopy();
  }

  @override
  Future<DocumentDataPB> readCurrent(String documentId) async =>
      current.deepCopy();

  @override
  Future<DocumentSnapshotMetaPB> restore(
    String documentId,
    String snapshotId, {
    DocumentDataPB? expected,
  }) async {
    expect(documentId, 'document');
    expect(expected, current);
    restores++;
    if (failRestore) throw FlowyError(msg: 'cloud_storage_full');
    await pendingRestore?.future;
    final backup = store(
      DocumentSnapshotMetaPB(
        snapshotId: 'backup-$restores',
        objectId: documentId,
        createdAt: Int64(1793840400000 + restores * 1000),
      ),
    );
    current = contents[snapshotId]!.deepCopy();
    return backup;
  }
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    Log.shared.disableLog = true;
    await EasyLocalization.ensureInitialized();
    final icons = FontLoader('MaterialIcons')
      ..addFont(
        Future.value(
          ByteData.sublistView(
            await File('build/unit_test_assets/fonts/MaterialIcons-Regular.otf')
                .readAsBytes(),
          ),
        ),
      );
    await icons.load();
    final symbols =
        FontLoader('packages/material_symbols_icons/MaterialSymbolsRounded')
          ..addFont(
            Future.value(
              ByteData.sublistView(
                await File(
                  'build/unit_test_assets/packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf',
                ).readAsBytes(),
              ),
            ),
          );
    await symbols.load();
    final sourceHan = FontLoader('SourceHanSansCN');
    for (final weight in ['Regular', 'Medium']) {
      sourceHan.addFont(
        Future.value(
          ByteData.sublistView(
            await File(
              'assets/source_han_sans_cn/SourceHanSansCN-$weight.otf',
            ).readAsBytes(),
          ),
        ),
      );
    }
    await sourceHan.load();
    if (Platform.isWindows) {
      for (final family in ['Arial', 'Roboto', 'Ahem', 'Microsoft YaHei UI']) {
        final regular =
            family == 'Microsoft YaHei UI' ? 'msyh.ttc' : 'arial.ttf';
        final bold =
            family == 'Microsoft YaHei UI' ? 'msyhbd.ttc' : 'arialbd.ttf';
        final font = FontLoader(family)
          ..addFont(
            Future.value(
              ByteData.sublistView(
                await File('C:/Windows/Fonts/$regular').readAsBytes(),
              ),
            ),
          )
          ..addFont(
            Future.value(
              ByteData.sublistView(
                await File('C:/Windows/Fonts/$bold').readAsBytes(),
              ),
            ),
          );
        await font.load();
      }
    }
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    getIt.registerFactory<KeyValueStorage>(DartKeyValue.new);
  });
  tearDown(() => getIt.reset());

  Future<void> finishComparison(WidgetTester tester) async {
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      do {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      } while ((find.byType(CircularProgressIndicator).evaluate().isNotEmpty ||
              find.byType(LinearProgressIndicator).evaluate().isNotEmpty) &&
          DateTime.now().isBefore(deadline));
    });
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  }

  Future<void> mount(
    WidgetTester tester,
    _History service, {
    Size size = const Size(1100, 760),
    Widget? home,
    double density = 1,
    Brightness brightness = Brightness.light,
    Locale locale = const Locale('en', 'US'),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = density;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final appearance = _Appearance();
    final state = AppearanceSettingsState.initial(
      AppTheme.fallback,
      ThemeModePB.Light,
      locale.languageCode == 'zh' ? '' : 'Arial',
      LayoutDirectionPB.LTRLayout,
      null,
      false,
      LocaleSettingsPB(
        languageCode: locale.languageCode,
        countryCode: locale.countryCode,
      ),
      false,
      0,
      UserDateFormatPB.Friendly,
      UserTimeFormatPB.TwentyFourHour,
      '',
      null,
      null,
      1,
    );
    when(() => appearance.state).thenReturn(state);
    when(() => appearance.stream).thenAnswer((_) => const Stream.empty());
    final theme = DesktopAppearance().getThemeData(
      AppTheme.fallback,
      brightness,
      locale.languageCode == 'zh' ? '' : 'Arial',
      builtInCodeFontFamily,
    );
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: [locale],
        startLocale: locale,
        path: 'assets/translations',
        fallbackLocale: const Locale('en', 'US'),
        saveLocale: false,
        assetLoader: const TestBundleAssetLoader(),
        child: ToastificationWrapper(
          child: Builder(
            builder: (context) => BlocProvider<AppearanceSettingsCubit>.value(
              value: appearance,
              child: MaterialApp(
                theme: theme,
                locale: context.locale,
                localizationsDelegates: context.localizationDelegates,
                supportedLocales: context.supportedLocales,
                builder: (context, child) => RepaintBoundary(
                  key: const ValueKey('history-capture'),
                  child: AppFlowyTheme(
                    data: brightness == Brightness.light
                        ? AppFlowyDefaultTheme().light()
                        : AppFlowyDefaultTheme().dark(),
                    child: child!,
                  ),
                ),
                home: home ??
                    VersionHistoryPage(
                      view: ViewPB(id: 'document', name: 'Project notes'),
                      service: service,
                    ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });
    await finishComparison(tester);
  }

  DocumentDataPB changedDocument() => DocumentDataPBFromTo.fromDocument(
        Document(
          root: pageNode(
            children: [
              paragraphNode(text: 'Current changes to preserve'),
            ],
          ),
        ),
      )!;

  Future<void> capture(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('history-capture')),
    );
    await tester.runAsync(() async {
      final image =
          await boundary.toImage(pixelRatio: tester.view.devicePixelRatio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory('build/history-verification').create(recursive: true);
      await File('build/history-verification/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> waitForToastToClose(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  }

  Future<void> confirmRestore(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('history-restore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-history-restore')));
    await tester.pump();
  }

  const title = '风控数据仓库建设';
  const paragraphs = [
    '支付风控系统在数据存储设计上和其他业务不同的地方在',
    '一般业务系统会确定系统数据需求，再设计如何在业务流程中采集数据，以及数据的格式怎么定义。',
    '而支付风控是把数据先采集过来，之后才能从中发现可能存在的问题，并针对这些问题制定风控规则。',
    '风控是先采集数据，再使用数据。\n风控分析不仅要要看交易数据，还得研究所有相关联的数据，才能全面分析出风险的根源，推断出需要采取的措施。',
    '如何采集和存储数据，建立支持风控的数据仓库\n一、数据来源\n一笔交易的风险等级的计算需要考虑到多个维度。\n未成年人购买高档酒、促销期单羊毛客刷单、在洗钱高发地区的商户销售的物品成交价远超实际价格。\n这些可疑交易的识别，仅依靠支付系统本身是无法完成的。用户的年龄、商品特点(是否是高档酒)、是否促销、羊毛号的识别，需要从各业务系统,甚至公司外部收集和用户、商品、商家、地区、手机号相关的数据，通过对这些数据进行分析，提取特征，识别潜在的风险。\n1、内部数据',
  ];

  _History exampleHistory() {
    final service = _History();
    final time = Int64(DateTime(2026, 11, 15, 21, 38).millisecondsSinceEpoch);
    for (var i = 0; i < 7; i++) {
      service.current = DocumentDataPBFromTo.fromDocument(
        Document(
          root: pageNode(
            children: [
              headingNode(level: 1, text: title)..id = 'heading',
              for (final (j, paragraph) in paragraphs.indexed)
                paragraphNode(text: i == 6 || j > 1 ? paragraph : '草稿 $i · $j')
                  ..id = 'p$j',
            ],
          ),
        ),
      )!;
      service.store(
        DocumentSnapshotMetaPB(
          snapshotId: 'v$i',
          createdAt: time,
          source: 'automatic',
        ),
      );
      service.edits.add(
        DocumentBlockEditPB(
          snapshotId: 'v$i',
          blockId: 'p0',
          editorName: const ['林远', '林安', '吴清', '周青', '林晓', '陈晨', '谷润文'][i],
          editedAt: time,
        ),
      );
    }
    service.edits.addAll([
      for (final id in ['heading', 'p1'])
        DocumentBlockEditPB(
          snapshotId: 'v6',
          blockId: id,
          editorName: '马同学',
          editedAt: time,
        ),
    ]);
    return service;
  }

  Future<void> openExample(
    WidgetTester tester,
    _History service, {
    String documentId = 'document',
    Brightness brightness = Brightness.light,
    Size size = const Size(1922, 1306),
  }) async {
    await mount(
      tester,
      service,
      locale: const Locale('zh', 'CN'),
      size: size,
      density: 1.5,
      brightness: brightness,
      home: Builder(
        builder: (context) => Scaffold(
          backgroundColor: brightness == Brightness.light
              ? Colors.white
              : const Color(0xFF202020),
          body: Center(
            child: TextButton(
              onPressed: () => VersionHistoryPage(
                view: ViewPB(id: documentId, name: title),
                service: service,
              ).open(context),
              child: const Text('打开历史版本'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开历史版本'));
    await tester.pump();
    await finishComparison(tester);
  }

  testWidgets(
      'save icon precedes favorites; note graph, version history and export appear in order',
      (tester) async {
    final service = exampleHistory();
    final view = ViewPB(
      id: 'document',
      name: title,
      layout: ViewLayoutPB.Document,
      createTime: Int64(1794321300),
    );
    final user = UserProfilePB(
      id: Int64(1),
      name: '谷润文',
      workspaceType: WorkspaceTypePB.ServerW,
    );
    final auth = _Auth();
    when(auth.getUser).thenAnswer((_) async => FlowyResult.success(user));
    getIt.registerSingleton<AuthService>(auth);
    final workspace = _Workspace();
    when(() => workspace.state).thenReturn(
      UserWorkspaceState(
        userProfile: user,
        currentWorkspace: UserWorkspacePB(
          workspaceId: 'team',
          workspaceType: WorkspaceTypePB.ServerW,
        ),
      ),
    );
    final access = _Access();
    final level =
        PageAccessLevelState.initial(view).copyWith(isLoadingLockStatus: false);
    when(() => access.state).thenReturn(level);
    when(() => access.view).thenReturn(view);
    when(() => access.isClosed).thenReturn(false);
    final share = _Share();
    when(() => share.state).thenReturn(ShareState.initial());
    final tabs = _Tabs();
    getIt.registerSingleton<PluginSandbox>(PluginSandbox());
    final state = TabsState();
    when(() => tabs.state).thenReturn(state);
    getIt.registerSingleton<TabsBloc>(tabs);
    getIt.registerFactoryParam<ShareBloc, ViewPB, void>((_, __) => share);
    final saves = <String>[];
    final saved = Completer<DocumentSnapshotMetaPB>();
    Dispatch.requestProxy = (bytes) async {
      final request = FFIRequest.fromBuffer(bytes);
      GeneratedMessage? payload;
      switch (request.event) {
        case 'GetUserProfile':
          payload = user;
        case 'GetView':
          payload = view;
        case 'ReadWorkspaceViews':
          payload = RepeatedViewPB(
            items: [ViewPB(id: 'space', extra: '{"is_space":true}')],
          );
        case 'SaveDocumentVersion':
          saves.add(
            DocumentHistoryQueryPB.fromBuffer(request.payload).documentId,
          );
          payload = await saved.future;
        case 'ListDocumentVersions':
          payload = await service.list(view.id);
        case 'GetDocumentVersion':
          payload = await service.get(
            view.id,
            DocumentHistoryQueryPB.fromBuffer(request.payload).snapshotId,
          );
        case 'GetDocumentData':
          payload = service.current;
      }
      return FFIResponse(
        code: FFIStatusCode.Ok,
        payload: payload?.writeToBuffer(),
      ).writeToBuffer();
    };
    final info = ViewInfoBloc(view: view)..add(const ViewInfoEvent.started());
    final favorites = FavoriteBloc();
    addTearDown(() async {
      Dispatch.requestProxy = null;
      state.dispose();
      await info.close();
      await favorites.close();
    });
    await mount(
      tester,
      service,
      locale: const Locale('zh', 'CN'),
      size: const Size(1953, 1332),
      density: 1.5,
      brightness: Brightness.dark,
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<UserWorkspaceBloc>.value(value: workspace),
            BlocProvider<FavoriteBloc>.value(value: favorites),
          ],
          child: Align(
            alignment: Alignment.topRight,
            child: UnifiedViewTopRightActions(
              view: view,
              viewInfoBloc: info,
              pageAccessLevelBloc: access,
              showCollaborators: true,
              useFloatingSurface: true,
            ),
          ),
        ),
      ),
    );
    final button = find.byTooltip('保存快照');
    expect(button, findsOneWidget);
    final toolbar = find.byType(UnifiedViewTopRightActions);
    final bounds = tester.getRect(toolbar);
    final collaborators = tester
        .element(
          find.byType(
            BlocBuilder<DocumentCollaboratorsBloc, DocumentCollaboratorsState>,
          ),
        )
        .read<DocumentCollaboratorsBloc>();
    await tester.runAsync(() async {
      final visible = collaborators.stream.firstWhere(
        (state) => state.shouldShowIndicator && state.collaborators.isNotEmpty,
      );
      collaborators.add(
        DocumentCollaboratorsEvent.update(
          user,
          'device',
          DocumentAwarenessStatesPB(value: {
            'device': DocumentAwarenessStatePB(
              version: Int64.ONE,
              metadata: '{"user_name":"谷","user_avatar":"",'
                  '"cursor_color":"","selection_color":""}',
            ),
          }),
        ),
      );
      await visible.timeout(const Duration(seconds: 2));
    });
    await tester.pumpAndSettle();
    await capture(tester, 'toolbar-dark');
    final centers = [
      find.byType(UserAvatar),
      button,
      find.byKey(const ValueKey('favorite_button_document')),
      find.byKey(const ValueKey('share_button_document')),
      find.byTooltip('应用内全屏'),
      find.byType(MoreViewActions),
    ].map(tester.getCenter).toList();
    final pitch = centers[2].dx - centers[1].dx;
    expect(pitch, greaterThan(0));
    for (var i = 0; i < centers.length; i++) {
      expect(centers[i].dy, closeTo(bounds.center.dy, 0.01));
      expect(centers[i].dx, closeTo(centers.first.dx + i * pitch, 0.01));
    }
    expect(bounds.right - centers.last.dx, closeTo(bounds.height / 2, 0.01));
    expect(bounds.left + bounds.height / 2, closeTo(centers[1].dx, 0.01));
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer();
    for (var i = 1; i < centers.length; i++) {
      await mouse.moveTo(centers[i]);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await capture(tester, i == 1 ? 'toolbar' : 'toolbar-hover-$i');
    }
    await mouse.removePointer();
    await tester.tap(button);
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
    expect(saves, ['document']);
    saved.complete(service.versions.first);
    await tester.pumpAndSettle();
    expect(find.text('历史版本已保存'), findsOneWidget);
    await waitForToastToClose(tester);
    await tester.tap(find.byType(MoreViewActions));
    await tester.pumpAndSettle();
    final history = find.text('历史版本', findRichText: true);
    expect(history, findsOneWidget);
    expect(
      tester.getCenter(find.text('关系图谱', findRichText: true)).dy,
      lessThan(tester.getCenter(history).dy),
    );
    expect(
      tester.getCenter(history).dy,
      lessThan(tester.getCenter(find.byType(ExportAction)).dy),
    );
    await capture(tester, 'menu');
    await tester.tap(history);
    await finishComparison(tester);
    expect(find.byType(VersionHistoryPage), findsOneWidget);
    expect(find.byType(CupertinoSwitch), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(VersionHistoryPage), findsNothing);
    expect(canViewHistory(view, WorkspaceTypePB.LocalW, level), isFalse);
    expect(
      canViewHistory(
        view,
        WorkspaceTypePB.ServerW,
        level.copyWith(accessLevel: ShareAccessLevel.readOnly),
      ),
      isFalse,
    );
    expect(
      canViewHistory(
        ViewPB(id: 'space', extra: '{"is_space":true}'),
        WorkspaceTypePB.ServerW,
        level,
      ),
      isFalse,
    );
    expect(
      isHistoryDocument(
        ViewPB(
          id: 'drawing',
          layout: ViewLayoutPB.Document,
          extra: '{"view_type":"handwriting_saber"}',
        ),
      ),
      isFalse,
    );
    expect(isHistoryDocument(ViewPB(layout: ViewLayoutPB.Whiteboard)), isFalse);
  });

  Future<void> openLatestDay(WidgetTester tester, _History service) async {
    final time = service.versions.first.createdAt.toDateTime();
    await tester.tap(find.byKey(ValueKey(DateUtils.dateOnly(time))));
    await finishComparison(tester);
  }

  void expectVisibleBlock(
    WidgetTester tester,
    String id, {
    bool deleted = false,
  }) {
    final block = find.byKey(ValueKey('history-block-$deleted-$id'));
    final viewport = tester.getRect(find.byType(AppFlowyEditor));
    expect(viewport.contains(tester.getCenter(block)), isTrue);
    final color = tester.widget<ColoredBox>(block).color;
    if (deleted) {
      expect(color, historyMark(tester.element(block), HistoryChange.removed));
    } else if (!tester
        .widget<CupertinoSwitch>(find.byType(CupertinoSwitch))
        .value) {
      expect(color, Colors.transparent);
    }
  }

  testWidgets(
      'a snapshot always opens at the first change instead of cycling through paragraphs',
      (tester) async {
    final service = exampleHistory();
    service.contents['v5'] = DocumentDataPBFromTo.fromDocument(
      Document(
        root: pageNode(
          children: [
            for (var i = 0; i < 100; i++)
              paragraphNode(text: '草稿 5 · $i')..id = 'p$i',
          ],
        ),
      ),
    )!;
    service.edits.removeWhere((e) => e.snapshotId == 'v5');
    for (final id in ['p88', 'p45']) {
      service.edits.add(
        DocumentBlockEditPB(
          snapshotId: 'v5',
          editorName: '陈晨',
          blockId: id,
          blockType: 'paragraph',
        ),
      );
    }
    await openExample(tester, service);
    await openLatestDay(tester, service);
    final row = find.byKey(const ValueKey('v5'));
    await tester.tap(find.text('陈晨编辑了段落'));
    await finishComparison(tester);
    expectVisibleBlock(tester, 'p45');
    await tester.tapAt(tester.getTopLeft(row) + const Offset(21, 23));
    await tester.pumpAndSettle();
    expectVisibleBlock(tester, 'p45');
    await tester.tap(
      find.descendant(of: row, matching: find.text('11月15日 21:38')),
    );
    await tester.pumpAndSettle();
    expectVisibleBlock(tester, 'p45');
    expect(service.gets, ['v6', 'v5']);
    expect(service.restores, 0);
  });

  testWidgets('snapshot summaries count distinct content types in one line',
      (tester) async {
    final service = exampleHistory();
    service.edits.clear();
    final cases = [
      (['paragraph', 'heading', 'paragraph'], '标题和段落'),
      (['heading'], '标题'),
      (['paragraph', 'paragraph', 'paragraph'], '段落'),
      (['image', 'paragraph', 'heading'], '多处内容'),
      (['heading', 'paragraph'], '标题和段落'),
      (['image', 'multi_image', 'paragraph'], '图片和段落'),
      (['file', 'code', 'quote', 'paragraph'], '多处内容'),
    ];
    for (final (i, version) in service.versions.indexed) {
      version.createdAt = Int64(
        DateTime(2026, 12, 18, 14, 22 - 15 * i).millisecondsSinceEpoch,
      );
      for (final type in cases[i].$1) {
        service.edits.add(
          DocumentBlockEditPB(
            snapshotId: version.snapshotId,
            editorName: '陈晨',
            blockType: type,
            blockId: type == 'heading' ? 'heading' : 'p0',
            editedAt: version.createdAt,
          ),
        );
      }
    }
    await openExample(tester, service);
    await openLatestDay(tester, service);
    for (final (i, version) in service.versions.indexed) {
      final row = find.byKey(
        ValueKey(i == 0 ? 'current-version' : version.snapshotId),
      );
      await tester.ensureVisible(row);
      final summary = find.descendant(
        of: row,
        matching: find.text('陈晨编辑了${cases[i].$2}'),
      );
      expect(tester.widget<Text>(summary).maxLines, 1);
    }
    await tester.tap(find.text('陈晨编辑了标题和段落').first);
    await finishComparison(tester);
    expectVisibleBlock(tester, 'heading');
    await capture(tester, 'snapshot-summaries');
  });

  testWidgets('each day keeps its newest time across paging and selection',
      (tester) async {
    final service = exampleHistory()..pageSize = 2;
    final times = [
      DateTime(2026, 12, 18, 14, 22),
      DateTime(2026, 12, 18, 13, 55),
      DateTime(2026, 12, 18, 13, 41),
      DateTime(2026, 12, 16, 11, 42),
      DateTime(2026, 12, 16, 0, 1),
      DateTime(2026, 12, 15, 23, 59),
      DateTime(2026, 12, 15, 22),
    ];
    for (final (index, version) in service.versions.indexed) {
      version.createdAt = Int64(times[index].millisecondsSinceEpoch);
    }
    service.edits.removeWhere((edit) => edit.blockId != 'p0');
    for (final edit in service.edits) {
      final version = service.versions.firstWhere(
        (version) => version.snapshotId == edit.snapshotId,
      );
      edit.editedAt = version.snapshotId == 'v2'
          ? version.createdAt
          : version.createdAt - Int64(120000);
    }
    await openExample(tester, service);
    expect(find.textContaining('13:41'), findsNothing);
    await openLatestDay(tester, service);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('current-version')),
        matching: find.text('谷润文编辑了段落'),
      ),
      findsOneWidget,
    );
    expect(find.text('12月16日 11:42'), findsNothing);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    expect(find.text('12月18日 13:39'), findsNothing);
    expect(service.gets, ['v6']);
    expect(
      tester.getTopLeft(find.text('12月18日 13:55')).dy,
      lessThan(tester.getTopLeft(find.text('12月18日 13:41')).dy),
    );
    await tester.tap(find.text('12月18日 13:41'));
    await finishComparison(tester);
    expect(service.gets.last, 'v4');
    expect(find.text('12月18日 13:41'), findsNWidgets(2));
    expect(find.text('12月18日 14:22'), findsNWidgets(2));
    expect(find.textContaining('草稿 4 · 0', findRichText: true), findsOneWidget);
    expectVisibleBlock(tester, 'p0');
    await capture(tester, 'day-expanded');
    await tester.tap(find.text('12月18日 14:22').first);
    await tester.pumpAndSettle();
    expect(find.text('12月18日 13:39'), findsNothing);
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(find.text('12月16日 11:42'), findsOneWidget);
    expect(find.text('12月15日 23:59'), findsOneWidget);
    await capture(tester, 'day-collapsed');
    await tester.tap(find.text('12月16日 11:42'));
    await finishComparison(tester);
    expect(find.text('12月16日 11:42'), findsNWidgets(3));
    expect(find.text('12月16日 00:01'), findsOneWidget);
    expect(find.text('12月15日 23:59'), findsNothing);
    await tester.tap(find.text('12月16日 11:42').first);
    await tester.pumpAndSettle();
    expect(find.text('12月15日 23:59'), findsOneWidget);
  });

  testWidgets(
      'desktop opens on an unmarked version; diff compares with its predecessor only',
      (tester) async {
    final service = exampleHistory();
    await openExample(tester, service);
    final toggle = find.byKey(const ValueKey('history-show-diff'));
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byKey(const ValueKey('save-document-version')), findsNothing);
    expect(tester.widget<CupertinoSwitch>(toggle).value, isFalse);
    expect(
      tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editable,
      isFalse,
    );
    expect(find.text('陈晨编辑了段落'), findsNothing);
    expect(service.gets, ['v6']);
    expect(find.textContaining('草稿', findRichText: true), findsNothing);
    await capture(tester, 'original');
    tester.view.physicalSize = const Size(1922, 1311);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await finishComparison(tester);
    expect(tester.widget<CupertinoSwitch>(toggle).value, isTrue);
    expect(service.gets.last, 'v5');
    expect(find.textContaining('草稿 5 · 0', findRichText: true), findsOneWidget);
    expect(find.byKey(const ValueKey('history-block-true-p0')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('history-legend')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('与上一版比新增内容'), findsOneWidget);
    await capture(tester, 'edited-text');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('history-block-true-p0')), findsNothing);
    await openLatestDay(tester, service);
    await tester.tap(find.text('陈晨编辑了段落'));
    await finishComparison(tester);
    expect(tester.widget<CupertinoSwitch>(toggle).value, isFalse);
    await tester.tap(toggle);
    await finishComparison(tester);
    expect(service.gets.last, 'v4');
    expect(find.textContaining('草稿 4 · 0', findRichText: true), findsOneWidget);
    expect(
      find.textContaining(paragraphs.first, findRichText: true),
      findsNothing,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('diff preference survives version changes, reopening and other documents',
      (tester) async {
    final first = exampleHistory();
    final toggle = find.byKey(const ValueKey('history-show-diff'));
    final removed = find.byKey(const ValueKey('history-block-true-p0'));
    Future<void> closeHistory() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(VersionHistoryPage), findsNothing);
    }

    await openExample(tester, first);
    await tester.tap(toggle);
    await finishComparison(tester);
    await openLatestDay(tester, first);
    await tester.tap(find.byKey(const ValueKey('v5')));
    await finishComparison(tester);
    expect(tester.widget<CupertinoSwitch>(toggle).value, isTrue);
    expect(find.text('草稿 4 · 0'), findsOneWidget);
    await closeHistory();

    SharedPreferences.resetStatic();
    final second = exampleHistory()..versions.removeRange(2, 7);
    await openExample(tester, second, documentId: 'other');
    expect(tester.widget<CupertinoSwitch>(toggle).value, isTrue);
    expect(removed, findsOneWidget);
    await capture(tester, 'diff-other-document');
    await openLatestDay(tester, second);
    await tester.tap(find.byKey(const ValueKey('v5')));
    await finishComparison(tester);
    expect(tester.widget<CupertinoSwitch>(toggle).value, isTrue);
    expect(tester.widget<CupertinoSwitch>(toggle).onChanged, isNull);
    expect(removed, findsNothing);
    await tester.tap(find.byKey(const ValueKey('current-version')));
    await finishComparison(tester);
    expect(removed, findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(removed, findsNothing);
    await closeHistory();

    SharedPreferences.resetStatic();
    await openExample(tester, first);
    expect(tester.widget<CupertinoSwitch>(toggle).value, isFalse);
    expect(removed, findsNothing);
  });

  testWidgets(
      'new heading stays before removed paragraphs in the merged preview',
      (tester) async {
    final service = exampleHistory();
    DocumentDataPB section(bool before) => DocumentDataPBFromTo.fromDocument(
          Document(
            root: pageNode(
              children: [
                if (!before) headingNode(level: 1, text: title)..id = 'heading',
                for (final (i, text) in paragraphs.indexed)
                  if ((i < 3) == before) paragraphNode(text: text)..id = 'p$i',
              ],
            ),
          ),
        )!;
    service.contents['v5'] = section(true);
    service.current = section(false);
    service.contents['v6'] = service.current.deepCopy();
    await openExample(tester, service, size: const Size(1922, 1311));
    expect(find.text(paragraphs.first), findsNothing);
    await tester.tap(find.byType(CupertinoSwitch));
    await finishComparison(tester);
    final preview =
        tester.widget<HistoryDiffView>(find.byType(HistoryDiffView)).preview;
    expect(preview.editor.document.root.children.map(preview.identity), [
      (id: 'heading', previous: false),
      for (var i = 0; i < paragraphs.length; i++) (id: 'p$i', previous: i < 3),
    ]);
    expect(preview.added.length, 3);
    expect(preview.removed.length, 3);
    await tester.tap(find.byKey(const ValueKey('history-legend')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('与上一版比删除内容'), findsOneWidget);
    await capture(tester, 'changes');
  });

  testWidgets('one snapshot groups editor actions and restores the entire note',
      (tester) async {
    final service = exampleHistory();
    final latest = service.versions.first;
    final doc = service.contents['v5']!;
    doc.meta.childrenMap[doc.blocks[doc.pageId]!.childrenId]!.children
        .remove('p2');
    doc.blocks.remove('p2');
    service.edits.addAll([
      DocumentBlockEditPB(
        blockId: 'p2',
        editorName: '阿文',
        editedAt: latest.createdAt,
      ),
      DocumentBlockEditPB(
        snapshotId: 'v6',
        editorName: '谷润文',
        blockType: 'paragraph',
        editedAt: latest.createdAt,
      ),
      DocumentBlockEditPB(
        snapshotId: 'v5',
        editorName: '陈晨',
        blockId: 'p2',
        blockType: 'paragraph',
        deleted: true,
        editedAt: latest.createdAt,
      ),
    ]);
    await openExample(tester, service);
    await openLatestDay(tester, service);
    final current = find.byKey(const ValueKey('current-version'));
    final authors = find.descendant(
      of: current,
      matching: find.text('阿文等人编辑了标题和段落'),
    );
    expect(tester.widget<Text>(authors).maxLines, 1);
    expect(find.byTooltip('阿文、谷润文、马同学'), findsOneWidget);
    expect(find.textContaining('删除了'), findsNothing);
    await tester.tap(authors);
    await tester.pumpAndSettle();
    for (final id in ['heading', 'p0', 'p1', 'p2']) {
      expectVisibleBlock(tester, id);
    }
    expect(
      find.descendant(of: current, matching: find.text('11月15日 21:38')),
      findsOneWidget,
    );
    final before = service.current.deepCopy();
    final snapshot = find.byKey(const ValueKey('v5'));
    expect(find.text('陈晨编辑了段落'), findsOneWidget);
    await tester.tapAt(tester.getBottomRight(snapshot) - const Offset(10, 10));
    await finishComparison(tester);
    expectVisibleBlock(tester, 'p0');
    expectVisibleBlock(tester, 'p2', deleted: true);
    expect(service.gets, ['v6', 'v5', 'v4']);
    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('history-block-false-p0'))),
    );
    await tester.pumpAndSettle();
    await capture(tester, 'timeline');
    await tester.tap(find.byKey(const ValueKey('history-restore')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, '恢复整篇正文'), findsOneWidget);
    expect(find.textContaining('恢复前会保存一份备份'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(service.restores, 0);
    expect(service.current, before);
    await confirmRestore(tester);
    await finishComparison(tester);
    expect(service.restores, 1);
    expect(service.current, service.contents['v5']);
    expect(service.contents['v6'], before);
    final toast = find.widgetWithText(DesktopToast, '已还原，切换前的内容已保存到历史版本。');
    expect(toast, findsOneWidget);
    await capture(tester, 'restored');
    await waitForToastToClose(tester);
    expect(toast, findsNothing);
  });

  testWidgets(
      'failing and slow comparisons preserve the selected preview and never replace a newer selection',
      (tester) async {
    final service = exampleHistory();
    await openExample(tester, service);
    await openLatestDay(tester, service);
    await tester.tap(find.text('陈晨编辑了段落'));
    await finishComparison(tester);
    final failed = service.pendingGets['v4'] = Completer<DocumentDataPB>();
    await tester.tap(find.byType(CupertinoSwitch));
    await tester.pump();
    failed.completeError(FlowyError(msg: 'offline'));
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
    expect(tester.widget<CupertinoSwitch>(find.byType(CupertinoSwitch)).value,
        isTrue);
    expect(
      find.textContaining('草稿 5 · 0', findRichText: true),
      findsOneWidget,
    );
    final lateResponse =
        service.pendingGets['v4'] = Completer<DocumentDataPB>();
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.ensureVisible(find.text('周青编辑了段落'));
    await tester.tap(find.text('周青编辑了段落'));
    await finishComparison(tester);
    lateResponse.complete(service.contents['v4']!);
    await tester.pumpAndSettle();
    expect(
      tester.widget<CupertinoSwitch>(find.byType(CupertinoSwitch)).value,
      isTrue,
    );
    expect(find.textContaining('草稿 2 · 0', findRichText: true), findsOneWidget);
    expect(find.textContaining('草稿 3 · 0', findRichText: true), findsOneWidget);
    expect(find.textContaining('草稿 5 · 0', findRichText: true), findsNothing);
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('legacy deletions keep their attribution after a failed fetch',
      (tester) async {
    final service = exampleHistory();
    final doc = service.current;
    doc.meta.childrenMap[doc.blocks[doc.pageId]!.childrenId]!.children
        .remove('p0');
    doc.blocks.remove('p0');
    service.contents['v6'] = doc.deepCopy();
    service.edits
      ..removeWhere((e) => e.snapshotId == 'v6')
      ..add(
        DocumentBlockEditPB(
          snapshotId: 'v6',
          blockId: 'p0',
          editorName: '小林',
          editedAt: service.versions.first.createdAt,
          deleted: true,
        ),
      );
    await openExample(tester, service);
    await openLatestDay(tester, service);
    expect(service.gets, ['v6']);
    final failed = service.pendingGets['v5'] = Completer<DocumentDataPB>();
    final current = find.byKey(const ValueKey('current-version'));
    await tester.tap(
      find.descendant(of: current, matching: find.text('小林删除了内容块')),
    );
    await tester.pump();
    failed.completeError(FlowyError(msg: 'offline'));
    await tester.pumpAndSettle();
    service.pendingGets.clear();
    await tester.tap(find.text('重试'));
    await finishComparison(tester);
    expect(
      tester.widget<CupertinoSwitch>(find.byType(CupertinoSwitch)).value,
      isFalse,
    );
    expectVisibleBlock(tester, 'p0', deleted: true);
    expect(find.byKey(const ValueKey('history-block-true-p1')), findsNothing);
    expect(service.restores, 0);
  });

  testWidgets(
      'unattributed snapshots compare and restore across page boundaries',
      (tester) async {
    final service = exampleHistory()..pageSize = 2;
    service.edits.clear();
    await openExample(tester, service, brightness: Brightness.dark);
    await openLatestDay(tester, service);
    await tester.tap(find.byKey(const ValueKey('v5')));
    await finishComparison(tester);
    await tester.tap(find.byKey(const ValueKey('history-show-diff')));
    await finishComparison(tester);
    expect(service.gets.last, 'v4');
    expect(find.textContaining('草稿 4 · 0', findRichText: true), findsOneWidget);
    await capture(tester, 'changes-dark');
    await confirmRestore(tester);
    await finishComparison(tester);
    expect(service.current, service.contents['v5']);
    expect(service.restores, 1);
    await capture(tester, 'restored-dark');
    await waitForToastToClose(tester);
  });

  testWidgets(
      'history catalog pages and searches within the selected workspace',
      (tester) async {
    final service = _HistoryIndex();
    await mount(
      tester,
      _History(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => VersionHistoryIndexPage(
                  workspaces: const {'team': 'Team'},
                  service: service,
                ),
              ),
            ),
            child: const Text('Open history'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open history'));
    await tester.pumpAndSettle();
    expect(find.byType(CloseButton), findsNothing);
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(find.text('Weekly notes'), findsOneWidget);
    expect(find.text('Team / Projects'), findsOneWidget);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(service.requests.last, ('', '', 'weekly'));
    expect(find.text('Plans'), findsOneWidget);

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Team').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(service.requests.last, ('missing', 'team', null));
    expect(find.text('No matching documents.'), findsOneWidget);
    await tester.tap(find.text('Clear input'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(service.requests.last, ('', 'team', null));
    expect(find.text('Weekly notes'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Open history'), findsOneWidget);
    await tester.tap(find.text('Open history'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Open history'), findsOneWidget);
  });

  testWidgets('history catalog retries failed pages without losing documents',
      (tester) async {
    final service = _HistoryIndex();
    await mount(
      tester,
      _History(),
      home: VersionHistoryIndexPage(workspaces: const {}, service: service),
    );
    final pending = Completer<DocumentHistoryIndexPB>();
    service.response = pending.future;
    await tester.tap(find.text('Load more'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
    pending.completeError(FlowyError(code: ErrorCode.NetworkError));
    await tester.pumpAndSettle();
    expect(find.text('Weekly notes'), findsOneWidget);
    expect(
      find.text('You’re offline. Reconnect and try again.'),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.text('Retry')).dy,
      greaterThan(tester.getBottomLeft(find.text('Weekly notes')).dy),
    );
    service.response = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(service.requests.last, ('', '', 'weekly'));
    expect(find.text('Plans'), findsOneWidget);
    expect(find.text('Weekly notes'), findsOneWidget);
  });

  testWidgets('history catalog reflows and recovers from initial failure',
      (tester) async {
    final service = _HistoryIndex()
      ..response = Future.value(DocumentHistoryIndexPB());
    await mount(
      tester,
      _History(),
      size: const Size(320, 520),
      home: VersionHistoryIndexPage(workspaces: const {}, service: service),
    );
    expect(
      find.text('There are no available versions in this view.'),
      findsOneWidget,
    );
    final pending = Completer<DocumentHistoryIndexPB>();
    service.response = pending.future;
    await tester.enterText(find.byType(TextField), 'weekly');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Loading'), findsOneWidget);
    pending.completeError(FlowyError());
    await tester.pumpAndSettle();
    expect(
      find.text('Could not load documents with version history. Try again.'),
      findsOneWidget,
    );
    service.response = Future.value(
      DocumentHistoryIndexPB(
        items: [
          DocumentHistorySummaryPB(
            documentId: 'weekly',
            name: 'Weekly notes ' * 10,
            workspaceId: 'team',
            workspaceName: 'Team ' * 20,
            path: ['Projects ' * 20],
            latestVersionAt: Int64(1793840400000),
          ),
        ],
      ),
    );
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(service.requests.last, ('weekly', '', null));
    expect(find.textContaining('Latest snapshot ·'), findsOneWidget);
    tester.view.physicalSize = const Size(960, 300);
    await tester.pumpAndSettle();
    expect(find.text('Latest snapshot'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'weekly',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'manual save, diff, preview and repeated restores preserve both versions',
      (tester) async {
    final service = _History()..pending = Completer<DocumentSnapshotMetaPB>();
    await mount(tester, service, size: const Size(600, 760));
    expect(service.saves, 0);
    expect(find.text('Current version'), findsWidgets);
    expect(
      find.text(
        'No saved versions yet. Versions are saved automatically after editing, and you can save one manually.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('save-document-version')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('save-document-version')));
    expect(service.saves, 1);
    service.pending!.complete(
      DocumentSnapshotMetaPB(
        snapshotId: 'one',
        objectId: 'document',
        createdAt: Int64(1793840400000),
      ),
    );
    await finishComparison(tester);
    tester.view.physicalSize = const Size(1100, 760);
    await tester.pumpAndSettle();
    final historical = service.current.writeToBuffer();
    service.current = changedDocument();
    final newer = service.current.writeToBuffer();
    await openLatestDay(tester, service);
    await tester.tap(find.byKey(const ValueKey('current-version')));
    await finishComparison(tester);
    await tester.tap(find.byKey(const ValueKey('one')));
    await finishComparison(tester);
    expect(find.byType(HistoryDiffView), findsOneWidget);
    expect(find.textContaining('Current changes to preserve'), findsNothing);
    expect(find.text('Create a copy'), findsNothing);
    await waitForToastToClose(tester);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('history-capture')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory('build/history-verification').create(recursive: true);
      await File('build/history-verification/desktop.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
    expect(
      tester.widget<CupertinoSwitch>(find.byType(CupertinoSwitch)).onChanged,
      isNull,
    );
    expect(
      tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editable,
      isFalse,
    );
    expect(
      find.textContaining('Project notes', findRichText: true),
      findsWidgets,
    );
    service.pendingRestore = Completer<void>();
    await confirmRestore(tester);
    await tester.pump();
    await tester.tap(find.text('Restoring…'));
    expect(service.restores, 1);
    service.pendingRestore!.complete();
    await finishComparison(tester);
    expect(service.current.writeToBuffer(), historical);
    expect(service.versions.length, 2);
    expect(service.contents['backup-1']!.writeToBuffer(), newer);
    service.pendingRestore = null;
    await openLatestDay(tester, service);
    await tester.tap(find.byKey(const ValueKey('backup-1')));
    await finishComparison(tester);
    await confirmRestore(tester);
    await finishComparison(tester);
    expect(service.current.writeToBuffer(), newer);
    expect(service.contents['one']!.writeToBuffer(), historical);
    expect(service.versions.length, 2);
    expect(service.restores, 2);
    expect(service.saves, 1);
    await waitForToastToClose(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('repeated manual save reuses version and reports already saved',
      (tester) async {
    final service = _History();
    await mount(tester, service, size: const Size(390, 844));
    await tester.tap(find.byKey(const ValueKey('save-document-version')));
    await finishComparison(tester);
    final first = service.versions.single.deepCopy();
    await tester.tap(find.byKey(const ValueKey('save-document-version')));
    await finishComparison(tester);
    expect(service.saves, 2);
    expect(service.versions.single.writeToBuffer(), first.writeToBuffer());
    expect(find.text('Current content is already saved'), findsOneWidget);
    await waitForToastToClose(tester);
  });

  testWidgets(
      'restoring between two manually saved versions adds no duplicates',
      (tester) async {
    final service = _History();
    final first = await service.save('document');
    final older = service.current.writeToBuffer();
    service.current = changedDocument();
    final second = await service.save('document');
    final newer = service.current.writeToBuffer();
    await mount(tester, service);
    await openLatestDay(tester, service);
    await tester.tap(find.byKey(ValueKey(first.snapshotId)));
    await finishComparison(tester);
    await confirmRestore(tester);
    await finishComparison(tester);
    expect(service.current.writeToBuffer(), older);
    expect(service.versions.length, 2);
    await openLatestDay(tester, service);
    await tester.tap(find.byKey(ValueKey(second.snapshotId)));
    await finishComparison(tester);
    await confirmRestore(tester);
    await finishComparison(tester);
    expect(service.current.writeToBuffer(), newer);
    expect(service.versions.length, 2);
    expect(
      service.versions.map((v) => v.snapshotId),
      [second.snapshotId, first.snapshotId],
    );
    expect(service.saves, 2);
    await waitForToastToClose(tester);
  });

  testWidgets('incompatible native response explains restart and permits retry',
      (tester) async {
    final service = _History()
      ..listFailure = InvalidProtocolBufferException.invalidTag();
    await mount(tester, service, size: const Size(390, 844));
    expect(
      find.text(
        'The version history component returned an incompatible response. Fully quit and reopen the app. If this persists, update the app.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('save-document-version')),
          )
          .onPressed,
      isNull,
    );
    service.listFailure = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('save-document-version')),
          )
          .onPressed,
      isNotNull,
    );
    expect(service.saves, 0);
  });

  testWidgets('mobile save failure adds no version and permits retry',
      (tester) async {
    final service = _History()..fail = true;
    await mount(tester, service, size: const Size(390, 844));
    await tester.tap(find.byKey(const ValueKey('save-document-version')));
    await tester.pumpAndSettle();
    expect(service.versions, isEmpty);
    service.fail = false;
    await tester.tap(find.byKey(const ValueKey('save-document-version')));
    await finishComparison(tester);
    expect(service.saves, 2);
    expect(service.versions.length, 1);
    service.current = changedDocument();
    final before = service.current.writeToBuffer();
    await openLatestDay(tester, service);
    await tester.tap(find.byKey(const ValueKey('current-version')));
    await finishComparison(tester);
    await tester.tap(find.byTooltip('Back to versions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(service.versions.single.snapshotId)));
    await finishComparison(tester);
    expect(find.byType(HistoryDiffView), findsOneWidget);
    service.failRestore = true;
    await confirmRestore(tester);
    await tester.pumpAndSettle();
    expect(service.current.writeToBuffer(), before);
    expect(service.versions.length, 1);
    expect(find.textContaining('Cloud storage is full.'), findsOneWidget);
    await waitForToastToClose(tester);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('history-capture')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory('build/history-verification').create(recursive: true);
      await File('build/history-verification/mobile.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
    expect(tester.takeException(), isNull);
  });
}
