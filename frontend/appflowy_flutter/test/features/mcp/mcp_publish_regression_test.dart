import 'dart:convert';

import 'package:appflowy/env/backend_env.dart';
import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy_backend/protobuf/flowy-error/code.pbenum.dart' as backend;
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/publish.pb.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';

void main() {
  final tools = McpTools(endpoint: 'test', version: 'test');
  final info = PublishInfoResponsePB(
    viewId: 'page/1',
    namespace: 'space-name',
    publishName: 'public-slug',
  );
  final withdrawn = PublishInfoResponsePB(
    viewId: 'old',
    unpublishedAtTimestampSec: Int64(10),
  );
  const url = 'http://web.example.org:8080/s/work/page%2F1';

  Map body(CallToolResult result) =>
      jsonDecode((result.content.single as TextContent).text) as Map;

  void configureWeb() {
    getIt.registerSingleton(
      AppFlowyCloudSharedEnv(
        authenticatorType: AuthenticatorType.appflowyCloudSelfHost,
        appflowyCloudConfig: AppFlowyCloudConfiguration(
          base_url: 'https://api.example.org',
          ws_base_url: 'wss://api.example.org',
          gotrue_url: 'https://auth.example.org',
          enable_sync_trace: false,
          base_web_domain: 'http://web.example.org:8080/',
        ),
      ),
    );
    addTearDown(() => getIt.unregister<AppFlowyCloudSharedEnv>());
  }

  test('publish, lookup and list use the same client web route', () {
    configureWeb();
    for (final published in [true, false]) {
      final response = body(tools.publishInfoResult(
        'work',
        info.viewId,
        FlowySuccess(info),
        published: published,
      ));
      if (published) expect(response['completed'], isTrue);
      expect(response['url'], url);
      expect(response['data']['url'], url);
      expect(response['data']['publishName'], 'public-slug');
    }
    final result = tools.publishedPagesResult(
      'work',
      RepeatedPublishInfoViewPB(items: [
        PublishInfoViewPB(info: withdrawn),
        PublishInfoViewPB(
          view: FolderViewMinimalPB(name: 'Visible'),
          info: info,
        ),
      ]),
    );
    final item = (body(result)['data']['items'] as List).single;
    expect(item['view']['name'], 'Visible');
    expect(item['info']['url'], url);
  });

  test('withdrawn and missing records never confirm a publication', () {
    for (final result in <FlowyResult<PublishInfoResponsePB, FlowyError>>[
      FlowySuccess(withdrawn),
      FlowyFailure(FlowyError(code: backend.ErrorCode.RecordNotFound)),
    ]) {
      final lookup = tools.publishInfoResult('work', 'old', result);
      expect(body(lookup)['error']['code'], 'not_found');
      final publish = tools.publishInfoResult(
        'work',
        'old',
        result,
        published: true,
      );
      expect(publish.isError, isTrue);
      expect(body(publish)['error']['code'], 'not_ready');
    }
  });

  test('missing web configuration cannot produce a silent success', () {
    final result = tools.publishInfoResult(
      'work',
      info.viewId,
      FlowySuccess(info),
      published: true,
    );
    expect(body(result)['error']['code'], 'not_ready');
  });

  test('image review failures explain how to replace external links', () {
    final result = tools.publishFailure(
      FlowyError(msg: '发布审核：图片 1：文件无法读取或版本已改变，请确认文件已上传'),
    );
    final error = body(result)['error'];
    expect(error['code'], 'precondition_failed');
    expect(error['message'], contains('图片 1'));
    expect(error['message'], contains('外链'));
    expect(error['message'], contains('上传为附件'));
  });
}
