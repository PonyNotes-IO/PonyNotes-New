import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:appflowy/env/backend_env.dart';
import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/workspace/application/view/view_publish_service.dart';
import 'package:appflowy/workspace/presentation/settings/pages/settings_sharing_view.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/dart-ffi/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const capturePreviews = bool.fromEnvironment('SHARING_PREVIEWS');
const _previewKey = ValueKey('sharing-preview');

Future<void> _capture(WidgetTester tester, String name) async {
  if (!capturePreviews) return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_previewKey),
    );
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final directory = Directory('build/sharing-previews')
      ..createSync(recursive: true);
    await File('${directory.path}/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  testWidgets('shows separate shared and published lists in desktop settings',
      (tester) async {
    final profile =
        UserProfilePB(userAuthType: AuthTypePB.Server, token: 'test');
    final sharedTime = DateTime(2026, 10, 30, 14, 20);
    final sharedSeconds = sharedTime.millisecondsSinceEpoch ~/ 1000;
    final published = RepeatedPublishInfoViewPB(
      items: [
        PublishInfoViewPB(
          view: FolderViewMinimalPB(name: '已发布的笔记'),
          info: PublishInfoResponsePB(
            viewId: 'published-note',
            publishName: 'original-name',
            publishTimestampSec: Int64(sharedSeconds),
          ),
        ),
      ],
    );

    getIt.registerSingleton(
      AppFlowyCloudSharedEnv(
        authenticatorType: AuthenticatorType.appflowyCloudSelfHost,
        appflowyCloudConfig: AppFlowyCloudConfiguration(
          base_url: 'https://cloud.example.com',
          ws_base_url: 'wss://cloud.example.com',
          gotrue_url: 'https://auth.example.com',
          enable_sync_trace: false,
          base_web_domain: 'https://notes.example.com',
        ),
      ),
    );
    Log.shared.disableLog = true;
    var live = true;
    List<String>? revokedIds;
    PublishViewParamsPB? republished;
    final review = Completer<void>();
    Dispatch.requestProxy = (bytes) async {
      final request = FFIRequest.fromBuffer(bytes);
      if (request.event == 'UnpublishViews') {
        revokedIds = UnpublishViewsPayloadPB.fromBuffer(request.payload).viewIds;
        live = false;
        return FFIResponse(code: FFIStatusCode.Ok).writeToBuffer();
      }
      if (request.event == 'PublishView') {
        republished = PublishViewParamsPB.fromBuffer(request.payload);
        await review.future;
        live = true;
        return FFIResponse(code: FFIStatusCode.Ok).writeToBuffer();
      }
      final payload = switch (request.event) {
        'GetUserProfile' => profile,
        'ReadCurrentWorkspace' => WorkspacePB(id: 'workspace'),
        'ListPublishedViews' => live ? published : RepeatedPublishInfoViewPB(),
        'GetView' => ViewPB(
            id: ViewIdPB.fromBuffer(request.payload).value,
            name: ViewIdPB.fromBuffer(request.payload).value == 'published-note'
                ? '已更新的标题'
                : '细节同步出问题',
            createTime: Int64(1),
          ),
        _ => throw StateError('Unexpected request: ${request.event}'),
      };
      return FFIResponse(
        code: FFIStatusCode.Ok,
        payload: payload.writeToBuffer(),
      ).writeToBuffer();
    };
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      Log.shared.disableLog = false;
      Dispatch.requestProxy = null;
      UserBackendService.clearCurrentUserProfileCache();
      ViewPublishService().clearCache();
      await getIt.reset();
    });

    if (capturePreviews) {
      await tester.runAsync(() async {
        final font = File('C:/Windows/Fonts/msyh.ttc');
        await (FontLoader('MaterialIcons')
              ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
            .load();
        await (FontLoader('SharingPreviewFont')
              ..addFont(font.readAsBytes().then(ByteData.sublistView)))
            .load();
      });
    }
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(648, 502);
    final theme = capturePreviews
        ? AppFlowyDefaultTheme().light(fontFamily: 'SharingPreviewFont')
        : AppFlowyDefaultTheme().light();
    await http.runWithClient(
      () => tester.pumpWidget(
        AppFlowyTheme(
          data: theme,
          child: RepaintBoundary(
            key: _previewKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              home: Scaffold(
                backgroundColor: theme.backgroundColorScheme.primary,
                body: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: SettingsSharingView(userProfile: profile),
                ),
              ),
            ),
          ),
        ),
      ),
      () => MockClient((request) async {
        expect(request.url.path, '/api/collab/me/sent');
        return http.Response(
          jsonEncode({
            'data': [
              for (var index = 0; index < 12; index++)
                {
                  'oid': 'shared-note-$index',
                  'name': '原标题',
                  'created_at': sharedSeconds,
                },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    await tester.pumpAndSettle();

    await _capture(tester, 'shared');
    expect(find.text('细节同步出问题'), findsWidgets);
    expect(find.text('2026-10-30 14:20'), findsWidgets);
    expect(find.text('查看成员'), findsWidgets);
    expect(find.text('停止共享'), findsWidgets);
    expect(find.text('已发布的笔记'), findsNothing);
    final sharedHeader = tester.getTopLeft(find.text('共享时间'));
    await tester.drag(find.byType(ListView).first, const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('共享时间')), sharedHeader);

    await tester.tap(find.text('发布'));
    await tester.pumpAndSettle();
    expect(find.text('已发布的笔记'), findsOneWidget);
    expect(find.text('链接'), findsOneWidget);
    expect(find.text('状态'), findsOneWidget);
    expect(find.text('发布时间'), findsOneWidget);
    expect(find.text('2026-10-30 14:20'), findsOneWidget);
    expect(find.text('已发布'), findsOneWidget);
    const url = 'https://notes.example.com/s/workspace/published-note';
    expect(find.text(url), findsOneWidget);
    expect(find.text('停止共享'), findsNothing);
    await _capture(tester, 'published');

    final more = find.byIcon(Icons.more_horiz);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('打开'), findsOneWidget);
    expect(find.text('重新发布'), findsNothing);
    await _capture(tester, 'published-menu');
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(revokedIds, ['published-note']);
    expect(find.text('已撤销'), findsOneWidget);
    expect(find.text('已发布'), findsNothing);
    expect(find.text(url), findsOneWidget);

    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('打开'), findsNothing);
    expect(find.text('撤销'), findsNothing);
    await tester.tap(find.text('重新发布'));
    await tester.pumpAndSettle();
    expect(republished?.viewId, 'published-note');
    expect(republished?.publishName, 'original-name');
    expect(find.text('已更新的标题'), findsOneWidget);
    expect(find.text('审核中'), findsOneWidget);
    expect(more, findsNothing);
    await _capture(tester, 'reviewing');
    review.complete();
    await tester.pumpAndSettle();
    expect(find.text('已发布'), findsOneWidget);
    expect(find.text('已撤销'), findsNothing);
    expect(find.text('审核中'), findsNothing);

    tester.view.physicalSize = const Size(360, 502);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final publishedTable = find.byKey(const PageStorageKey('published-table'));
    await tester.drag(publishedTable, const Offset(-350, 0));
    await tester.pumpAndSettle();
    expect(tester.getCenter(more).dx, lessThan(360));
    await tester.tap(find.text('共享'));
    await tester.pumpAndSettle();
    final sharedTable = find.byKey(const PageStorageKey('shared-table'));
    await tester.drag(sharedTable, const Offset(-250, 0));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('停止共享').first).dx, lessThan(360));
  });
}
