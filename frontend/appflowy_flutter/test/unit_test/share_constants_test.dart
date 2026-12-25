import 'package:appflowy/env/backend_env.dart';
import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/plugins/shared/share/constants.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  void configure(String domain) {
    getIt.registerSingleton(
      AppFlowyCloudSharedEnv(
        authenticatorType: AuthenticatorType.appflowyCloudSelfHost,
        appflowyCloudConfig: AppFlowyCloudConfiguration(
          base_url: 'https://cloud.example.com',
          ws_base_url: 'wss://cloud.example.com',
          gotrue_url: 'https://auth.example.com',
          enable_sync_trace: false,
          base_web_domain: domain,
        ),
      ),
    );
    addTearDown(() => getIt.unregister<AppFlowyCloudSharedEnv>());
  }

  test('publication uses the configured web origin and escaped IDs', () {
    configure('http://notes.example.com:8080/');
    expect(
      ShareConstants.buildPublishUrl(workspaceId: 'space', viewId: 'a/b'),
      'http://notes.example.com:8080/s/space/a%2Fb',
    );
  });

  test('publication defaults a bare web host to HTTPS', () {
    configure('notes.example.com');
    expect(
      ShareConstants.buildPublishUrl(workspaceId: 'space', viewId: 'note'),
      'https://notes.example.com/s/space/note',
    );
  });

  test('missing web host yields no link', () {
    configure('');
    expect(
      ShareConstants.buildPublishUrl(workspaceId: 'space', viewId: 'note'),
      isEmpty,
    );
  });

  test('missing publication context yields no link', () {
    configure('notes.example.com');
    expect(ShareConstants.buildPublishUrl(workspaceId: '', viewId: 'v'), isEmpty);
    expect(ShareConstants.buildPublishUrl(workspaceId: 'w', viewId: ''), isEmpty);
  });

  test('collaboration retains its share route and optional parameters', () {
    configure('https://notes.example.com');
    expect(
      ShareConstants.buildShareUrl(
        workspaceId: 'space',
        viewId: 'note',
        blockId: 'block',
        permissionId: 2,
        layout: 1,
      ),
      'https://notes.example.com/share?viewId=note&workspaceId=space'
      '&type=share&blockId=block&permission=2&layout=1',
    );
  });
}
