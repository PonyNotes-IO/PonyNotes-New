import 'dart:convert';

import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/plugins/file_library/application/cloud_library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('workspace library scopes requests before loading files and notes',
      () async {
    SharedPreferences.setMockInitialValues({});
    const current = '11111111-1111-1111-1111-111111111111';
    const other = '22222222-2222-2222-2222-222222222222';
    final requests = <String>[];
    final service = CloudLibraryService(
      account: () async => const AgentCloudAccount(
        userId: '7',
        baseUrl: 'https://cloud.test',
        accessToken: 'test',
      ),
      client: MockClient((request) async {
        final path = request.url.path;
        requests.add(path);
        http.Response json(Object value) =>
            http.Response.bytes(utf8.encode(jsonEncode(value)), 200);
        http.Response data(Object value) => json({'code': 0, 'data': value});
        switch (path) {
          case '/api/user/workspace':
            return data({
              'user_profile': {'uid': 7},
              'workspaces': [
                {'workspace_id': current, 'owner_uid': 7},
                {'workspace_id': other, 'owner_uid': 7},
                {'workspace_id': 'joined', 'owner_uid': 8},
              ],
            });
          case '/api/subscription/current':
            return data({
              'usage': {'storage_total_gb': 2}
            });
          case '/api/workspace/$current/folder':
            return data({'view_id': current, 'children': []});
          case '/api/ai/agent/conversations/$current/artifacts':
            return json({'items': []});
          case '/api/file_storage/$current/blobs':
            return data([
              for (final id in [current, other])
                {'workspace_id': id, 'file_id': '$id.txt', 'file_size': 5},
            ]);
          default:
            return http.Response('', 403);
        }
      }),
    );
    addTearDown(service.close);

    final library = await service.load(workspaceId: current);
    expect(library.workspaces.keys, [current]);
    expect(library.files.single.workspaceId, current);
    expect(library.totalBytes, 2 << 30);
    expect(requests.where((path) => path.contains(other)), isEmpty);
    final joined = await service.load(workspaceId: 'joined');
    expect(joined.workspaces, isEmpty);
    expect(joined.files, isEmpty);
    expect(requests.where((path) => path.contains('joined')), isEmpty);
  });
}
