import 'dart:io';

import 'package:appflowy/core/helpers/url_launcher.dart';
import 'package:appflowy/env/backend_env.dart';
import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/plugins/file_library/application/local_cloud_copies.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/protobuf/dart-ffi/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

const base = 'https://cloud.example.com/hosted';
final v1 =
    Uri.parse('$base/api/file_storage/workspace/v1/blob/note/Item%3D.pdf');
final v0 = Uri.parse('$base/api/file_storage/workspace/blob/Item.pdf');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late File original;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('local-cloud-copies-test');
    original = await File(p.join(temp.path, 'Original Copy.pdf'))
        .writeAsString('saved');
  });
  tearDown(() => temp.delete(recursive: true));

  test('opens a registered note URL locally and preserves the cloud fallback',
      () async {
    getIt.registerSingleton<AppFlowyCloudSharedEnv>(
      AppFlowyCloudSharedEnv(
        authenticatorType: AuthenticatorType.appflowyCloudSelfHost,
        appflowyCloudConfig: AppFlowyCloudConfiguration(
          base_url: base,
          ws_base_url: '',
          gotrue_url: '',
          enable_sync_trace: false,
          base_web_domain: '',
        ),
      ),
    );
    addTearDown(() => getIt.unregister<AppFlowyCloudSharedEnv>());
    var activeUser = '101';
    Dispatch.requestProxy = (bytes) async {
      expect(FFIRequest.fromBuffer(bytes).event, 'GetUserSetting');
      return FFIResponse(
        code: FFIStatusCode.Ok,
        payload: (UserSettingPB()..userFolder = p.join(temp.path, activeUser))
            .writeToBuffer(),
      ).writeToBuffer();
    };
    addTearDown(() => Dispatch.requestProxy = null);

    final previousOpen = openLocalFile;
    final localPaths = <String>[];
    openLocalFile = (path, {type}) async {
      localPaths.add(path);
      expect(await File(path).readAsString(), 'saved');
      return OpenResult(type: ResultType.done, message: '');
    };
    addTearDown(() => openLocalFile = previousOpen);

    final previousLauncher = UrlLauncherPlatform.instance;
    final cloudLauncher = _OfflineUrlLauncher();
    UrlLauncherPlatform.instance = cloudLauncher;
    addTearDown(() => UrlLauncherPlatform.instance = previousLauncher);

    await LocalCloudCopies.remember(v1, original.path);
    expect(await afLaunchUrlString(v1.toString()), isTrue);
    expect(localPaths, [original.path]);
    expect(cloudLauncher.attempts, isEmpty);

    activeUser = '102';
    expect(await afLaunchUrlString(v1.toString()), isFalse);
    expect(localPaths, [original.path]);
    expect(cloudLauncher.attempts, [v1.toString()]);
  });

  test('matches exact configured V0 and V1 objects, account, and size',
      () async {
    await LocalCloudCopies.remember(
      v1,
      original.path,
      baseUrl: base,
      userId: '101',
      size: 5,
    );
    expect(
      (await LocalCloudCopies.find(
        Uri.parse('$base/api/file_storage/workspace/v1/blob/note/Item=.pdf'),
        baseUrl: '$base/',
        userId: '101',
        size: 5,
      ))
          ?.path,
      original.path,
    );
    expect(
        await LocalCloudCopies.find(v1, baseUrl: base, userId: '102'), isNull);
    expect(
        await LocalCloudCopies.find(v1, baseUrl: base, userId: '101', size: 4),
        isNull);
    final differentCase = Uri.parse(v1.toString().replaceFirst('Item', 'item'));
    expect(
      await LocalCloudCopies.find(differentCase, baseUrl: base, userId: '101'),
      isNull,
    );
    for (final wrong in [
      v1.replace(host: 'other.example.com'),
      v1.replace(port: 8443),
      Uri.parse(v1.toString().replaceFirst('/hosted/', '/hosted-other/')),
      v1.replace(query: 'version=2'),
      v1.replace(fragment: 'section'),
      Uri.parse(
          '$base/api/file_storage/workspace/v1/blob/note/folder%2FItem.pdf'),
    ]) {
      await LocalCloudCopies.remember(wrong, original.path,
          baseUrl: base, userId: '102');
      expect(await LocalCloudCopies.find(wrong, baseUrl: base, userId: '101'),
          isNull);
      expect(await LocalCloudCopies.find(wrong, baseUrl: base, userId: '102'),
          isNull);
    }
    expect(
        await LocalCloudCopies.find(v1,
            baseUrl: 'https://cloud.example.com', userId: '101'),
        isNull);
    expect(
        await LocalCloudCopies.find(v0, baseUrl: base, userId: '101'), isNull);
    await LocalCloudCopies.remember(v0, original.path,
        baseUrl: base, userId: '101');
    expect(
        (await LocalCloudCopies.find(v0, baseUrl: base, userId: '101'))?.path,
        original.path);
  });

  test('rejects a changed original and only returns remaining known copies',
      () async {
    final beforeChange = await original.stat();
    await original.setLastModified(DateTime(2000));
    await LocalCloudCopies.remember(
      v0,
      original.path,
      baseUrl: base,
      userId: '101',
      sourceStat: beforeChange,
    );
    expect(
        await LocalCloudCopies.find(v0, baseUrl: base, userId: '101'), isNull);
    expect(await LocalCloudCopies.captureOriginal(original.path), isNull);

    final export =
        await File(p.join(temp.path, 'Export.pdf')).writeAsString('saved');
    for (final file in [original, export]) {
      await LocalCloudCopies.remember(v0, file.path,
          baseUrl: base, userId: '101');
    }
    await original.writeAsString('other');
    await original.setLastModified(DateTime(2001));
    expect(
        (await LocalCloudCopies.find(v0, baseUrl: base, userId: '101'))?.path,
        export.path);
    await export.delete();
    expect(
        await LocalCloudCopies.find(v0, baseUrl: base, userId: '101'), isNull);
  });
}

class _OfflineUrlLauncher extends UrlLauncherPlatform {
  final attempts = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    attempts.add(url);
    return false;
  }
}
