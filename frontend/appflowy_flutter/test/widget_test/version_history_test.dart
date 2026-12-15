import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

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

class _Appearance extends Mock implements AppearanceSettingsCubit {}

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
      items: versions.skip(offset),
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
  Future<DocumentDataPB> get(String documentId, String snapshotId) async =>
      contents[snapshotId]!.deepCopy();

  @override
  Future<DocumentDataPB> readCurrent(String documentId) async =>
      current.deepCopy();

  @override
  Future<DocumentSnapshotMetaPB> restore(
    String documentId,
    String snapshotId,
  ) async {
    expect(documentId, 'document');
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

  Future<void> finishComparison(WidgetTester tester) async {
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      do {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      } while (find.byType(CircularProgressIndicator).evaluate().isNotEmpty &&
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
    Locale locale = const Locale('en', 'US'),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final appearance = _Appearance();
    final state = AppearanceSettingsState.initial(
      AppTheme.fallback,
      ThemeModePB.Light,
      'Arial',
      LayoutDirectionPB.LTRLayout,
      null,
      false,
      LocaleSettingsPB(languageCode: 'en', countryCode: 'US'),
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
      Brightness.light,
      locale.languageCode == 'zh' ? 'Microsoft YaHei UI' : 'Arial',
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
                child: child!,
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

  testWidgets('desktop dialog compares the previous snapshot to current',
      (tester) async {
    const title = '压力（应力）监测';
    const paragraphs = [
      '',
      '压力（应力）监测是测量大坝坝体土压力、应变以及泄洪洞衬砌应力、围岩压力等，以了解结构受力状态。',
      '',
      '压力（应力）监测共3个观测项目、100个观测点，包括排砂泄洪洞内部压力（应力）自动化监测点44个、排砂泄洪洞渗流压力自动化监测点3个、排砂泄洪洞钢筋及钢板应力自动化监测点34个。压力（应力）测点损坏31个。',
      '',
      '## 观测项目与测点布置',
      '',
      '压力（应力）监测共布设100个观测点，主要包括坝体土压力（应力）、坝体应变、排砂洞洞身衬砌压力、排砂洞围岩渗流压力、排砂洞洞身围岩土压力、排砂洞[[entity/working-gate-chamber|工作闸室]]应力应变钢筋[[concept/steel-plate-strain-meter|钢板计]]。',
      '',
      '– **坝体土压力（应力）**：符号E1-1～E3-3，接入大坝3号观测房[[entity/distributed-automated-acquisition-unit-mcu-2m|分布式自动化采集单元MCU-2M]]每天2次采集数据，观测点7个（1个损坏），分布于0+166一个横断面和0-008、0-004、0-002、0+000、0+003、0+005个纵断面。',
      '– **坝体应变**：符号S1～S8、ST1～ST4，接入大坝3号观测房分布式自动化采集单元MCU-2M每天2次采集数据，观测点12个（7个损坏），分布于0+166、0+047、0+328三个横断面和0+002、0+003、0-024、0-015、0-019五个纵断面。',
      '– **排沙洞洞身衬砌应力**：符号Y，接入排沙洞工作闸室分布式自动化采集单元MCU-2M每天2次采集数据，观测点26个（13个损坏），分布于排沙洞洞身桩号0+028、0+046、0+067.3、0+087.3、0+106、0+119、0+165、0+234八个断面。',
      '– **排沙洞洞身围岩土压力**：符号T，接入排沙洞检修闸室分布式自动化采集单元MCU-2M每天2次采集数据，观测点18个。',
    ];
    final service = _History();
    for (final (id, suffix, source) in [
      ('old', '', 'automatic'),
      ('new', '12', 'manual'),
    ]) {
      service.current = DocumentDataPBFromTo.fromDocument(
        Document(
          root: pageNode(
            children: [
              headingNode(level: 1, text: '$title$suffix'),
              for (final paragraph in paragraphs)
                paragraphNode(text: paragraph),
            ],
          ),
        ),
      )!;
      service.store(
        DocumentSnapshotMetaPB(
          snapshotId: id,
          source: source,
          createdAt:
              Int64(DateTime(2026, 11, 4, 18, 35).millisecondsSinceEpoch),
        ),
      );
    }
    await mount(
      tester,
      service,
      locale: const Locale('zh', 'CN'),
      size: const Size(1617, 1097),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => VersionHistoryPage(
              view: ViewPB(id: 'document', name: title),
              service: service,
            ).open(context),
            child: const Text('打开历史版本'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开历史版本'));
    await tester.pump();
    await finishComparison(tester);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('V1  →  V2'), findsOneWidget);
    expect(find.text('− # $title'), findsOneWidget);
    expect(find.text('+ # ${title}12'), findsOneWidget);
    expect(find.byKey(const ValueKey('new')), findsNothing);
    expect(find.byKey(const ValueKey('old')), findsOneWidget);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('history-capture')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory('build/history-verification').create(recursive: true);
      await File('build/history-verification/design-target.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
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
    await mount(tester, service);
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
    final historical = service.current.writeToBuffer();
    service.current = changedDocument();
    final newer = service.current.writeToBuffer();
    await tester.tap(find.byKey(const ValueKey('current-version')));
    await finishComparison(tester);
    await tester.tap(find.byKey(const ValueKey('one')));
    await finishComparison(tester);
    expect(find.byType(HistoryDiffView), findsOneWidget);
    expect(find.textContaining('Current changes to preserve'), findsOneWidget);
    expect(find.text('Create a copy'), findsNothing);
    ScaffoldMessenger.of(tester.element(find.byType(HistoryDiffView)))
        .clearSnackBars();
    await tester.pumpAndSettle();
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
    await tester.tap(find.text('Version preview'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AppFlowyEditor>(find.byType(AppFlowyEditor)).editable,
      isFalse,
    );
    expect(
      find.textContaining('Project notes', findRichText: true),
      findsWidgets,
    );
    service.pendingRestore = Completer<void>();
    await tester.tap(find.text('Restore this version'));
    await tester.pump();
    await tester.tap(find.text('Restoring…'));
    expect(service.restores, 1);
    service.pendingRestore!.complete();
    await finishComparison(tester);
    expect(service.current.writeToBuffer(), historical);
    expect(service.versions.length, 2);
    expect(service.contents['backup-1']!.writeToBuffer(), newer);
    service.pendingRestore = null;
    await tester.tap(find.byKey(const ValueKey('backup-1')));
    await finishComparison(tester);
    await tester.tap(find.text('Restore this version'));
    await finishComparison(tester);
    expect(service.current.writeToBuffer(), newer);
    expect(service.contents['one']!.writeToBuffer(), historical);
    expect(service.versions.length, 2);
    expect(service.restores, 2);
    expect(service.saves, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('repeated manual save reuses version and reports already saved',
      (tester) async {
    final service = _History();
    await mount(tester, service);
    await tester.tap(find.byKey(const ValueKey('save-document-version')));
    await finishComparison(tester);
    final first = service.versions.single.deepCopy();
    await tester.tap(find.byKey(const ValueKey('save-document-version')));
    await finishComparison(tester);
    expect(service.saves, 2);
    expect(service.versions.single.writeToBuffer(), first.writeToBuffer());
    expect(find.text('Current content is already saved'), findsOneWidget);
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
    await tester.tap(find.byKey(ValueKey(first.snapshotId)));
    await finishComparison(tester);
    await tester.tap(find.text('Restore this version'));
    await finishComparison(tester);
    expect(service.current.writeToBuffer(), older);
    expect(service.versions.length, 2);
    await tester.tap(find.byKey(ValueKey(second.snapshotId)));
    await finishComparison(tester);
    await tester.tap(find.text('Restore this version'));
    await finishComparison(tester);
    expect(service.current.writeToBuffer(), newer);
    expect(service.versions.length, 2);
    expect(
      service.versions.map((v) => v.snapshotId),
      [second.snapshotId, first.snapshotId],
    );
    expect(service.saves, 2);
  });

  testWidgets('incompatible native response explains restart and permits retry',
      (tester) async {
    final service = _History()
      ..listFailure = InvalidProtocolBufferException.invalidTag();
    await mount(tester, service);
    expect(
      find.text(
        'The version history component returned an incompatible response. Fully quit and reopen the app. If this persists, update the app.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextButton>(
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
          .widget<TextButton>(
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
    await tester.tap(find.byKey(const ValueKey('current-version')));
    await finishComparison(tester);
    await tester.tap(find.byTooltip('Back to versions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(service.versions.single.snapshotId)));
    await finishComparison(tester);
    expect(find.byType(HistoryDiffView), findsOneWidget);
    service.failRestore = true;
    await tester.tap(find.text('Restore this version'));
    await tester.pumpAndSettle();
    expect(service.current.writeToBuffer(), before);
    expect(service.versions.length, 1);
    expect(find.textContaining('Cloud storage is full.'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.byType(HistoryDiffView)))
        .clearSnackBars();
    await tester.pumpAndSettle();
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
