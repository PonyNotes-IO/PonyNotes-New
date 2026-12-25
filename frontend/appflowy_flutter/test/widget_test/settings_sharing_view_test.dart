import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:appflowy/core/config/kv.dart';
import 'package:appflowy/env/backend_env.dart';
import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/plugins/shared/share/publication_activity.dart';
import 'package:appflowy/plugins/shared/share/share_bloc.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/workspace/application/view/view_publish_service.dart';
import 'package:appflowy/workspace/presentation/settings/pages/settings_sharing_view.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/dart-ffi/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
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
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

const capturePreviews = bool.fromEnvironment('SHARING_PREVIEWS');
const _previewKey = ValueKey('sharing-preview');

class _SharingPreviewBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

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

class _RecordingUrlLauncher extends UrlLauncherPlatform {
  String? url;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    this.url = url;
    return true;
  }
}

void main() {
  if (capturePreviews) _SharingPreviewBinding();

  testWidgets('shows separate shared and published lists in desktop settings',
      (tester) async {
    final profile = UserProfilePB(
      id: Int64(1),
      userAuthType: AuthTypePB.Server,
      token: 'test',
    );
    var currentProfile = profile;
    SharedPreferences.setMockInitialValues({});
    getIt.registerSingleton<KeyValueStorage>(DartKeyValue());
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
    var review = Completer<FFIResponse>();
    final activity = PublicationActivity.instance;
    Future<void> failReview(String viewId, String title, String message) async {
      review = Completer<FFIResponse>()
        ..complete(
          FFIResponse(
            code: FFIStatusCode.Err,
            payload: FlowyError(msg: message).writeToBuffer(),
          ),
        );
      await expectLater(
        activity.publish(
          workspaceId: 'workspace',
          view: ViewPB(id: viewId, name: title),
          publishName: 'original-name',
          selectedViewIds: const [],
        ),
        throwsA(isA<FlowyError>()),
      );
      await tester.pumpAndSettle();
    }
    final previousLauncher = UrlLauncherPlatform.instance;
    final launcher = _RecordingUrlLauncher();
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);
    Dispatch.requestProxy = (bytes) async {
      final request = FFIRequest.fromBuffer(bytes);
      if (request.event == 'UnpublishViews') {
        revokedIds = UnpublishViewsPayloadPB.fromBuffer(request.payload).viewIds;
        live = false;
        return FFIResponse(code: FFIStatusCode.Ok).writeToBuffer();
      }
      if (request.event == 'PublishView') {
        republished = PublishViewParamsPB.fromBuffer(request.payload);
        final result = await review.future;
        if (result.code == FFIStatusCode.Ok) live = true;
        return result.writeToBuffer();
      }
      final payload = switch (request.event) {
        'GetUserProfile' => currentProfile,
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
    final trigger = find.ancestor(of: more, matching: find.byType(IconButton));
    final open = find.widgetWithText(MenuItemButton, '打开');
    final revoke = find.widgetWithText(MenuItemButton, '撤销');
    final republish = find.widgetWithText(MenuItemButton, '重新发布');
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(open, findsOneWidget);
    expect(republish, findsNothing);
    final openRect = tester.getRect(open);
    final triggerBottomRight = tester.getBottomRight(trigger);
    expect(openRect.top, greaterThan(triggerBottomRight.dy));
    expect(openRect.right, closeTo(triggerBottomRight.dx - 8, 0.01));
    expect(tester.getRect(revoke).top, greaterThan(openRect.bottom));
    expect(tester.getCenter(find.text('打开')), openRect.center);
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: openRect.center);
    await mouse.moveTo(openRect.center + const Offset(1, 0));
    await tester.pumpAndSettle();
    await _capture(tester, 'published-menu');
    await mouse.removePointer();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(open, findsNothing);
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(launcher.url, url);
    expect(open, findsNothing);

    const videoReason = '视频：会议.mp4 未通过安全审核，请更换后重试';
    const audioReason = '音频：访谈.wav 可能包含广告推广内容，请修改后重试';
    const rejected =
        'Invalid request:发布审核未通过：$videoReason\n$audioReason. request_id: test';
    final failed = find.text('审核失败');
    final reasons = find.text('审核原因：$videoReason\n$audioReason');
    final dialog = ShareBloc(
      view: ViewPB(id: 'published-note', name: '已更新的标题'),
    )..add(const ShareEvent.publish('', 'original-name', []));
    await tester.pumpAndSettle();
    expect(find.text('审核中'), findsOneWidget);
    final closed = dialog.close();
    // Stream subscriptions can finish cancellation outside the widget test clock.
    for (var i = 0; i < 5 && !dialog.isClosed; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    await tester.pump();
    expect(dialog.isClosed, isTrue);
    await closed;
    review.complete(
      FFIResponse(
        code: FFIStatusCode.Err,
        payload: FlowyError(msg: rejected).writeToBuffer(),
      ),
    );
    await tester.pumpAndSettle();
    expect(failed, findsOneWidget);
    expect(reasons, findsOneWidget);
    final link = find.widgetWithText(TextButton, url);
    expect(tester.widget<TextButton>(link).enabled, isTrue);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(open, findsOneWidget);
    await tester.tap(revoke);
    await tester.pumpAndSettle();
    expect(revokedIds, ['published-note']);
    expect(find.text('已撤销'), findsOneWidget);
    expect(reasons, findsNothing);
    expect(find.text('已发布'), findsNothing);
    expect(find.text(url), findsOneWidget);

    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(open, findsNothing);
    expect(revoke, findsNothing);
    expect(tester.getRect(republish), openRect);
    await mouse.addPointer(location: openRect.center);
    await mouse.moveTo(openRect.center + const Offset(1, 0));
    await tester.pumpAndSettle();
    await _capture(tester, 'revoked-menu');
    await mouse.removePointer();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await failReview('published-note', '已更新的标题', rejected);
    expect(find.text('已撤销'), findsNothing);
    expect(failed, findsOneWidget);
    expect(reasons, findsOneWidget);
    expect(tester.widget<TextButton>(link).enabled, isFalse);
    await _capture(tester, 'review-failed');
    review = Completer<FFIResponse>();
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(republish);
    await tester.pumpAndSettle();
    expect(republished?.viewId, 'published-note');
    expect(republished?.publishName, 'original-name');
    expect(find.text('已更新的标题'), findsOneWidget);
    expect(find.text('审核中'), findsOneWidget);
    expect(reasons, findsNothing);
    expect(more, findsNothing);
    await _capture(tester, 'reviewing');
    review.complete(FFIResponse(code: FFIStatusCode.Ok));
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
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(open).dx, greaterThan(0));
    expect(tester.getBottomRight(open).dx, lessThan(360));
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(open, findsNothing);

    const unavailable = '发布审核服务暂不可用，请稍后重试';
    await tester.drag(publishedTable, const Offset(350, 0));
    await tester.pumpAndSettle();
    await failReview(
      'first-note',
      '首次发布的笔记',
      '$unavailable. request_id: test',
    );
    final unavailableReason = find.text('审核原因：$unavailable');
    expect(find.text('首次发布的笔记'), findsOneWidget);
    expect(unavailableReason, findsOneWidget);
    expect(tester.getBottomRight(unavailableReason).dx, lessThanOrEqualTo(360));
    expect(find.text('已发布'), findsOneWidget);
    expect(failed, findsOneWidget);
    await _capture(tester, 'review-failed-narrow');

    currentProfile = UserProfilePB(id: Int64(2));
    UserBackendService.clearCurrentUserProfileCache();
    await activity.restore('workspace');
    expect(activity.records('workspace'), isEmpty);
    currentProfile = profile;
    UserBackendService.clearCurrentUserProfileCache();
    await activity.restore('workspace');
    expect(activity.records('workspace').single.reviewFailure, unavailable);

    await tester.tap(find.text('共享'));
    await tester.pumpAndSettle();
    final sharedTable = find.byKey(const PageStorageKey('shared-table'));
    await tester.drag(sharedTable, const Offset(-250, 0));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('停止共享').first).dx, lessThan(360));
  });
}
