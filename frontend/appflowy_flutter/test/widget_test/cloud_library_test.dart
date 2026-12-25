import 'dart:convert';
import 'dart:io';

import 'package:appflowy/features/agent/application/agent_artifacts.dart';
import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/plugins/file_library/application/cloud_library_service.dart';
import 'package:appflowy/plugins/file_library/application/local_cloud_copies.dart';
import 'package:appflowy/plugins/file_library/application/upload_names.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/common.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/custom_image_block_component/custom_image_block_component.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:appflowy/plugins/file_library/presentation/cloud_library_page.dart';
import 'package:appflowy/plugins/file_library/presentation/library_file.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_document_detail.dart';
import 'package:appflowy/workspace/presentation/home/page_stack_visibility.dart';
import 'package:appflowy/workspace/application/settings/appearance/base_appearance.dart';
import 'package:appflowy/workspace/application/settings/appearance/desktop_appearance.dart';
import 'package:flowy_infra/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:appflowy_backend/protobuf/flowy-document/entities.pb.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:toastification/toastification.dart';

import '../features/agent/artifact_test_helpers.dart';

const _workspace = '11111111-1111-1111-1111-111111111111';
const _other = '22222222-2222-2222-2222-222222222222';
const _view = '33333333-3333-3333-3333-333333333333';
const _hidden = '44444444-4444-4444-4444-444444444444';
const _author = '55555555-5555-5555-5555-555555555555';
const _agent = 'pn-agent-v1-$_view-answer-0.md';
const _note = 'pn-agent-v1-$_view-answer-1.json';
const _file = '季度报告.md';
const _text = '# 一季度进展\n\n上线时间已确定。';
const _asset = 'a_bcdefghijklmnopqrstuvwxyz0123456789ABCD_1=.jpg';
const _zip = 'a_bcdefghijklmnopqrstuvwxyz0123456789ABCD_1=.zip';

class _Cloud {
  _Cloud({this.artifacts});

  final AgentArtifacts? artifacts;
  final deletes = <String>[];
  var denied = false;
  var stale = false;
  var nested = false;
  var privateTask = false;
  final requests = <String>[];
  final notes = <String>[];
  var user = '7';
  var unavailable = '';
  var truncate = false;
  var empty = false;
  var malformedAgent = false;
  var deep = false;
  var switchDuringRead = false;
  String? avatarUrl;
  var gallery = false;
  var generated = false;
  var unnamed = false;

  Future<DocumentDataPB> _read(String workspace, String id) async {
    expect(workspace, _workspace);
    expect(id, _view);
    notes.add(id);
    final url =
        'https://cloud.test/pony/api/file_storage/$workspace/v1/blob/$id/$_asset';
    final image = ImageBlockData(
      url: url,
      type: CustomImageType.internal,
      name: unnamed ? null : '山海 日落.原图.jpg',
    );
    final single =
        customImageNode(url: url, type: image.type, name: image.name);
    BlockPB file(String ws, String name) => BlockPB(
          id: 'zip',
          parentId: 'root',
          childrenId: 'kids',
          ty: 'file',
          data: jsonEncode({
            'name': name,
            'url':
                'https://cloud.test/pony/api/file_storage/$ws/v1/blob/$id/$_zip',
          }),
        );
    return DocumentDataPB(
      meta: MetaPB(
        childrenMap: {
          if (nested) 'kids': ChildrenPB(children: ['child']),
        },
      ),
    )..blocks.addAll({
        'zip': file(workspace, '通天之路1.4.2.zip'),
        'photo': BlockPB(
          id: 'photo',
          parentId: 'root',
          ty: gallery ? 'multi_image' : single.type,
          data: jsonEncode(
            gallery
                ? {
                    'images': [
                      ImageBlockData.fromJson(image.toJson()).toJson(),
                      {'url': 'https://other.test/photo.jpg'},
                    ],
                  }
                : single.attributes,
          ),
        ),
        'other': file(_other, '错误附件.zip'),
      });
  }

  late final service = CloudLibraryService(
    client: MockClient(_send),
    artifacts: artifacts,
    readDocument: _read,
    account: () async => AgentCloudAccount(
      baseUrl: 'https://cloud.test/pony',
      userId: user,
      accessToken: 'test-session',
    ),
  );

  Future<http.Response> _send(http.Request request) async {
    expect(request.method, anyOf('GET', 'DELETE'));
    expect(request.followRedirects, isFalse);
    expect(request.url.origin, 'https://cloud.test');
    expect(request.headers['Authorization'], 'Bearer test-session');
    expect(request.url.path, startsWith('/pony/api/'));
    final path = request.url.pathSegments.skip(2).join('/');
    requests.add(path);
    if (path == unavailable) return http.Response('unavailable', 503);
    http.Response json(Object value) =>
        http.Response.bytes(utf8.encode(jsonEncode(value)), 200);
    http.Response data(Object value) => json({'code': 0, 'data': value});
    Map blob(String name, int size, int day, [String workspace = _workspace]) =>
        {
          'workspace_id': workspace,
          'file_id': name,
          'file_size': size,
          'file_type': 'application/octet-stream',
          'modified_at': '2026-11-${day.toString().padLeft(2, '0')}T04:30:00Z',
        };
    final artifact = {
      'document': _view,
      'document_name': '季度规划',
      'author_id': _author,
      'member': '谷同学',
      'message_id': 'answer',
      'index': 0,
      'file_name': _file,
      'file_size': utf8.encode(_text).length,
      'cloud_url': '/api/file_storage/$_workspace/blob/$_agent',
      'created_at': '2026-12-02T04:00:00Z',
      'mine': privateTask,
      'shared': !privateTask,
    };
    if (request.method == 'DELETE') {
      if (denied) return json({'code': -1});
      deletes.add(path);
      return json({'code': 0});
    }
    switch (path) {
      case 'file_storage/$_workspace/metadata/$_agent':
        return data(blob(_agent, utf8.encode(_text).length, 2));
      case 'file_storage/$_workspace/v1/metadata/$_view/$_zip':
        return data(blob('${_view}_$_zip', 78014054, stale ? 25 : 26));
      case 'file_storage/$_workspace/v1/metadata/$_view/$_asset':
        return data(blob('${_view}_$_asset', 256000, 27));
      case 'file_storage/$_workspace/metadata/十二月_项目预算.xlsx':
        return data(blob('十二月_项目预算.xlsx', 56000, 28));
      case 'user/workspace':
        return data({
          'user_profile': {
            'uid': 7,
            'uuid': 'account',
            'metadata': {
              'avatar_file_size': 512,
              'icon_url':
                  'https://cloud.test/pony/api/user/asset/image/person/account/file/avatar.jpg',
            },
          },
          'workspaces': [
            {
              'workspace_id': _workspace,
              'owner_uid': 7,
              'workspace_name': '设计笔记',
            },
            {'workspace_id': _other, 'owner_uid': 7, 'workspace_name': '个人空间'},
            {
              'workspace_id': 'joined',
              'owner_uid': 9,
              'workspace_name': '其他团队',
            },
            {
              'workspace_id': 'deleted',
              'owner_uid': 7,
              'deleted_at': '2026-12-01',
            },
          ],
        });
      case 'workspace/$_workspace/member':
        return data([
          {'uid': 9, 'name': '马同学'},
        ]);
      case 'workspace/$_workspace/mentionable-person':
        return data({
          'persons': [
            {
              'uuid': _author,
              'name': '谷同学',
              'avatar_url': avatarUrl,
            },
          ],
        });
      case 'subscription/current':
        return data({
          'usage': {
            'storage_used_gb': deletes.isEmpty ? 1.25 : 1.0,
            'storage_total_gb': 5,
          },
        });
      case 'file_storage/$_other/blobs':
        return data([if (!empty) blob('读书笔记.txt', 4096, 2, _other)]);
      case 'file_storage/$_workspace/blobs':
        return data([
          blob('user_icon_$_asset', 1024, 28),
          blob('7_$_asset', 2048, 29),
          if (!empty) ...[
            blob('演示文稿.pptx', 1200000, 30),
            if (generated) ...[
              blob('handwriting_pdf_abcd1234.pdf', 113, 22),
              blob('whiteboard_image_${'a' * 40}.png', 114, 22),
              blob('document_1700000000000.docx', 115, 22),
              blob('document_2026.docx', 116, 22),
              blob('用户头像.jpg', 117, 22),
            ],
            if (!deletes
                .contains('file_storage/$_workspace/blob/十二月_项目预算.xlsx'))
              blob('十二月_项目预算.xlsx', 56000, 28),
            if (!deletes
                .contains('file_storage/$_workspace/v1/blob/$_view/$_asset'))
              blob('${_view}_$_asset', 256000, 27),
            if (!deletes
                .contains('file_storage/$_workspace/v1/blob/$_view/$_zip'))
              blob('${_view}_$_zip', 78014054, 26),
            blob('新手指南.pdf', 7242000, 24),
            blob('产品原型.html', 120000, 23),
            blob('会议录音.m4a', 3185000, 22),
            blob('演示文稿.pptx', 1200000, 30),
            blob('${_hidden}_$_asset', 9000, 24),
            blob('不在当前工作区.md', 100, 22, 'joined'),
            blob('空文件', 0, 22),
            blob('../跨目录', 50, 22),
            blob('pn-agent-v1-私聊内容', 90, 22),
            {...blob('已删除', 100, 28), 'deleted_at': '2026-12-01'},
          ],
        ]);
      case 'workspace/$_other/folder':
      case 'workspace/$_workspace/folder':
        expect(request.url.queryParameters['depth'], '10');
        if (deep && path.contains(_workspace)) {
          final parent = request.url.queryParameters['root_view_id'];
          if (parent == null) {
            Map node = {
              'view_id': 'section-10',
              'parent_view_id': 'section-9',
              'name': '目录10',
              'children': [],
            };
            for (var depth = 9; depth >= 0; depth--) {
              node = {
                'view_id': depth == 0 ? _workspace : 'section-$depth',
                'parent_view_id': depth == 0
                    ? null
                    : depth == 1
                        ? _workspace
                        : 'section-${depth - 1}',
                'name': '目录$depth',
                'is_private': depth == 1,
                'children': [node],
              };
            }
            return data(node);
          }
          expect(parent, 'section-10');
          return data({
            'view_id': parent,
            'name': '目录',
            'children': [
              {
                'view_id': _view,
                'parent_view_id': parent,
                'name': '深层笔记',
                'children': [],
              },
            ],
          });
        }
        return data({
          'name': '工作区',
          'view_id': path.split('/')[1],
          'children': [
            if (path.contains(_workspace) && !empty)
              {
                'name': '首页设计',
                'view_id': _view,
                'parent_view_id': _workspace,
                'created_by': 9,
                'children': [],
                'extra': {
                  'agent_artifacts': {
                    'answer/1': {
                      'file_name': '页面数据.json',
                      'message_id': 'answer',
                      'index': 1,
                      'file_size': 1,
                      'cloud_url':
                          'https://cloud.test/pony/api/file_storage/$_workspace/blob/$_note',
                    },
                  },
                },
              },
          ],
        });
      case 'file_storage/$_workspace/metadata/$_note':
        return deletes.contains('file_storage/$_workspace/blob/$_note')
            ? json({'code': -2})
            : data(blob(_note, 8192, 12));
      case 'ai/agent/conversations/$_other/artifacts':
        return json({'items': []});
      case 'ai/agent/conversations/$_workspace/artifacts':
        if (malformedAgent) return json({'code': -1});
        return json({
          'items': [
            if (!empty) ...[
              if (!deletes.contains('file_storage/$_workspace/blob/$_agent'))
                artifact,
              {
                ...artifact,
                'shared': false,
                'mine': false,
                'file_name': '其他成员私有.md',
                'cloud_url':
                    '/api/file_storage/$_workspace/blob/pn-agent-v1-$_view-hidden-0.md',
              },
              {
                ...artifact,
                'cloud_url':
                    'https://evil.test/api/file_storage/$_workspace/blob/$_agent',
              },
              {
                ...artifact,
                'cloud_url': '/api/file_storage/$_other/blob/$_agent',
              },
              {
                ...artifact,
                'cloud_url':
                    '/api/file_storage/$_workspace/blob/$_agent?key=untrusted',
              },
              {...artifact, 'cloud_url': null},
            ],
          ],
        });
      case 'file_storage/$_workspace/blob/$_agent':
        if (switchDuringRead) user = '8';
        return http.Response.bytes(utf8.encode(truncate ? 'bad' : _text), 200);
      case 'file_storage/$_workspace/v1/blob/$_view/$_asset':
        return http.Response.bytes(List.filled(256000, 1), 200);
      case 'file_storage/$_workspace/blob/十二月_项目预算.xlsx':
        return http.Response.bytes(List.filled(56000, 2), 200);
      default:
        fail('Unexpected request: $path');
    }
  }
}

Future<void> _openFileActions(WidgetTester tester) async {
  await tester.tap(find.byTooltip('更多操作：$_file'));
  await tester.pumpAndSettle();
}

Future<void> _fileAction(WidgetTester tester, String action) async {
  await _openFileActions(tester);
  await tester.tap(find.text(action));
}

class _ScreenshotBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

void main() {
  if (Platform.environment['PONYNOTES_AGENT_SCREENSHOTS'] != null) {
    _ScreenshotBinding();
  }
  setUpAll(loadLibraryFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
      'only deletes the exact cloud object, leaving notes and local files alone',
      () async {
    final cloud = _Cloud()
      ..gallery = true
      ..nested = true;
    addTearDown(cloud.service.close);
    final temp = await Directory.systemTemp.createTemp('library-local-');
    addTearDown(() => temp.delete(recursive: true));
    final original = List.filled(256000, 1);
    final copy =
        await File('${temp.path}/saved-photo.jpg').writeAsBytes(original);
    final library = await cloud.service.load();
    final notes = [...cloud.notes];
    final zip = library.files.singleWhere((f) => f.name.endsWith('.zip'));
    final photo = library.files.singleWhere((f) => f.size == original.length);
    final url = Uri.parse(
      'https://cloud.test/pony/api/file_storage/$_workspace/v1/blob/$_view/$_asset',
    );
    expect(await cloud.service.hasLocalCopy(zip), isFalse);
    await cloud.service.rememberLocalCopy(photo, copy.path);
    expect(await cloud.service.hasLocalCopy(photo), isTrue);
    cloud.stale = true;
    await expectLater(cloud.service.delete(zip), throwsStateError);
    cloud.stale = false;
    cloud.denied = true;
    await expectLater(
      cloud.service.delete(photo),
      throwsA(isA<HttpException>()),
    );
    expect(cloud.deletes, isEmpty);
    cloud.denied = false;
    expect(await cloud.service.delete(zip), isTrue);
    expect(await cloud.service.delete(photo), isTrue);
    expect(cloud.notes, notes);
    expect(cloud.deletes, [
      'file_storage/$_workspace/v1/blob/$_view/$_zip',
      'file_storage/$_workspace/v1/blob/$_view/$_asset',
    ]);
    await expectLater(cloud.service.delete(zip), throwsStateError);
    final refreshed = await cloud.service.load();
    expect(
      refreshed.files.map((file) => file.name),
      isNot(contains(photo.name)),
    );
    expect(refreshed.usedBytes, 1 << 30);
    cloud.unavailable = 'file_storage/$_workspace/v1/blob/$_view/$_asset';
    final retained = await LocalCloudCopies.find(
      url,
      userId: '7',
      baseUrl: 'https://cloud.test/pony',
    );
    expect(retained?.path, copy.path);
    expect(await retained!.readAsBytes(), original);
    expect(
      await LocalCloudCopies.find(
        url,
        userId: '8',
        baseUrl: 'https://cloud.test/pony',
      ),
      isNull,
    );
    cloud.user = '8';
    await expectLater(
      cloud.service.delete(library.files.first),
      throwsStateError,
    );
    expect(cloud.deletes, hasLength(2));
  });

  test('keeps a saved private task as an offline-only artifact', () async {
    final temp = await Directory.systemTemp.createTemp('library-task-');
    addTearDown(() => temp.delete(recursive: true));
    final storage = AgentArtifacts(directory: () async => temp);
    final cloud = _Cloud(artifacts: storage)..privateTask = true;
    addTearDown(cloud.service.close);
    final library = await cloud.service.load();
    final file = library.files.singleWhere((f) => f.name == _file);
    expect(await cloud.service.hasLocalCopy(file), isFalse);
    expect(
      await http.ByteStream(cloud.service.openForSave(file)).bytesToString(),
      _text,
    );
    expect(await cloud.service.hasLocalCopy(file), isTrue);
    expect(await cloud.service.delete(file), isTrue);
    cloud.unavailable = 'file_storage/$_workspace/blob/$_agent';
    final local =
        (await storage.list('https://cloud.test/pony|7|$_workspace')).single;
    expect(local.cloudUrl, isNull);
    expect(await local.file.readAsString(), _text);
    expect(await storage.wasCloudDeleted(local.file), isTrue);
  });

  test('legacy file deletion uses the exact listed cloud object', () async {
    final cloud = _Cloud();
    addTearDown(cloud.service.close);
    final library = await cloud.service.load();
    await cloud.service
        .delete(library.files.singleWhere((f) => f.name.endsWith('.xlsx')));
    expect(cloud.deletes, ['file_storage/$_workspace/blob/十二月_项目预算.xlsx']);
  });

  testWidgets('save before deletion, then refresh files and cloud usage',
      (tester) async {
    final cloud = _Cloud();
    final temp =
        (await tester.runAsync(() => Directory.systemTemp.createTemp()))!;
    addTearDown(() => temp.delete(recursive: true));
    final copy = File('${temp.path}/local.md');
    FilePicker.platform = LibraryPicker(copy);
    addTearDown(() => FilePicker.platform = LibraryPicker(null));
    String? copiedPath;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedPath = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: ToastificationWrapper(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: 'AgentTestFont'),
            home: AppFlowyTheme(
              data: AppFlowyDefaultTheme().light(fontFamily: 'AgentTestFont'),
              child: CloudLibraryPage(service: cloud.service),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '季度报告');
    await tester.pumpAndSettle();
    await _fileAction(tester, '位置');
    await tester.pumpAndSettle();
    await tester.tap(find.text('设计笔记 / 季度规划'));
    await tester.pumpAndSettle();
    expect(copiedPath, '设计笔记 / 季度规划');
    expect(find.text('已复制位置'), findsOneWidget);
    await _fileAction(tester, '删除');
    await settleArtifactFiles(tester);
    expect(find.text('删除云端文件？'), findsOneWidget);
    expect(find.textContaining('此设备未找到已保存的副本'), findsOneWidget);
    expect(copy.existsSync(), isFalse);
    await captureLibrary(tester, boundary, 'delete-cloud-file');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(cloud.deletes, isEmpty);
    await tester.tap(find.text(_file));
    await settleArtifactFiles(tester);
    await _fileAction(tester, '删除');
    await settleArtifactFiles(tester);
    await tester.tap(find.text('先另存为'));
    await settleArtifactFiles(tester);
    expect(copy.readAsStringSync(), _text);
    expect(cloud.deletes, isEmpty);
    await _fileAction(tester, '删除');
    await settleArtifactFiles(tester);
    expect(find.text('先另存为'), findsNothing);
    await tester.tap(find.text('仅删除云端'));
    await settleArtifactFiles(tester);
    expect(cloud.deletes, ['file_storage/$_workspace/blob/$_agent']);
    expect(copy.readAsStringSync(), _text);
    expect(find.text('没有匹配的资料'), findsOneWidget);
    expect(
      find.textContaining('已用 ${libraryFileSize(1 << 30)} /'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  test('generated storage IDs never replace a known original name', () async {
    final cloud = _Cloud()..generated = true;
    addTearDown(cloud.service.close);
    await UploadNames.remember(
      'https://cloud.test/pony/api/file_storage/$_workspace/blob/handwriting_pdf_abcd1234.pdf',
      '手写讲义.pdf',
      userId: '7',
    );
    final library = await cloud.service.load();
    String name(int size) =>
        library.files.singleWhere((f) => f.size == size).name;
    expect(name(113), '手写讲义.pdf');
    expect(name(114), startsWith('白板图片 '));
    expect(name(115), startsWith('导入文档 '));
    expect(name(116), 'document_2026.docx');
    expect(name(117), '用户头像.jpg');
  });

  test(
      'gallery names survive serialization and take precedence over local names',
      () async {
    final cloud = _Cloud()..gallery = true;
    addTearDown(cloud.service.close);
    final uri = Uri.parse(
      'https://cloud.test/pony/api/file_storage/$_workspace/v1/blob/$_view/$_asset',
    );
    final prefs = await SharedPreferences.getInstance();
    await UploadNames.remember(uri.toString(), r'C:\相册\本机备份.jpg', userId: '7');
    expect(UploadNames.imageName('原始照片.JPG', 'jpeg'), '原始照片.JPG');
    expect(UploadNames.imageName('来自网页.jpg', 'png'), '来自网页.png');
    Future<String> photo() async => (await cloud.service.load())
        .files
        .singleWhere((file) => file.size == 256000)
        .name;
    expect(await photo(), '山海 日落.原图.jpg');
    cloud.unnamed = true;
    expect(await photo(), '本机备份.jpg');
    await prefs.remove(UploadNames.key('7', uri));
    await prefs.setString(UploadNames.key('8', uri), '其他用户.jpg');
    expect(await photo(), startsWith('图片 '));
    expect(UploadNames.basename(r'C:\私有目录\拍摄.原图.png'), '拍摄.原图.png');
    expect(UploadNames.basename('tmp_$_view.png'), isNull);
  });
  test('only charged, accessible files across owned workspaces, once per key',
      () async {
    final cloud = _Cloud()
      ..avatarUrl =
          'https://cloud.test/pony/api/user/asset/image/person/$_author/file/avatar.jpg';
    addTearDown(cloud.service.close);
    final library = await cloud.service.load();
    expect(library.incomplete, isFalse);
    expect(library.usedBytes, 1342177280);
    expect(library.totalBytes, 5 << 30);
    expect(library.files, hasLength(10));
    expect(cloud.notes, [_view]);
    expect(library.files.map((f) => f.name), contains('通天之路1.4.2.zip'));
    expect(library.files.map((f) => f.name), contains('山海 日落.原图.jpg'));
    expect(
      library.files.where((f) => f.name == _file).single.location,
      '设计笔记 / 季度规划',
    );
    final noteArtifact =
        library.files.singleWhere((f) => f.name == '页面数据.json');
    expect(noteArtifact.size, 8192);
    expect(noteArtifact.user?.name, '马同学');
    final taskArtifact = library.files.singleWhere((f) => f.name == _file);
    expect(taskArtifact.workspaceId, _workspace);
    expect(taskArtifact.user?.name, '谷同学');
    expect(taskArtifact.user?.avatarUrl, endsWith('/$_author/file/avatar.jpg'));
    expect(taskArtifact.user?.cloudAvatar, isTrue);
    expect(taskArtifact.createdAt, DateTime.utc(2026, 12, 2, 4));
    expect(library.workspaces, {_workspace: '设计笔记', _other: '个人空间'});
    expect(
      cloud.requests.any((p) => p.contains('joined') || p.contains('deleted')),
      isFalse,
    );
    expect(cloud.requests.any((p) => p.contains('/blob/')), isFalse);
    for (final entry in [('山海 日落', 1), ('十二月_项目预算', 2)]) {
      final file =
          library.files.singleWhere((f) => f.name.startsWith(entry.$1));
      final bytes = await cloud.service.preview(file);
      expect(bytes.first, entry.$2);
      expect(bytes.length, file.size);
    }
    final shared = library.files.singleWhere((f) => f.name == _file);
    cloud.truncate = true;
    await expectLater(cloud.service.preview(shared), throwsFormatException);
    final before = cloud.requests.length;
    cloud.user = '8';
    await expectLater(cloud.service.preview(shared), throwsStateError);
    expect(cloud.requests.length, before);
  });

  test('external avatars do not receive cloud credentials', () async {
    final cloud = _Cloud()
      ..avatarUrl = 'https://avatars.example.org/avatar.jpg';
    addTearDown(cloud.service.close);
    final result = await cloud.service.load();
    final person = result.files.singleWhere((file) => file.name == _file).user;
    expect(person?.avatarUrl, cloud.avatarUrl);
    expect(person?.cloudAvatar, isFalse);
    cloud.unavailable = 'workspace/$_workspace/mentionable-person';
    final partial = await cloud.service.load();
    expect(partial.incomplete, isFalse);
    expect(
      partial.files.singleWhere((file) => file.name == _file).user?.name,
      '谷同学',
    );
  });

  test(
      'partial outages never turn inaccessible documents into downloadable files',
      () async {
    final cloud = _Cloud();
    addTearDown(cloud.service.close);
    cloud.unavailable = 'workspace/$_workspace/folder';
    final partial = await cloud.service.load();
    expect(partial.incomplete, isTrue);
    expect(partial.files.any((f) => f.name.endsWith(_asset)), isFalse);
    expect(partial.files.any((f) => f.size == 256000), isFalse);
    expect(partial.files.any((f) => f.name == _file), isTrue);
    cloud.unavailable = 'ai/agent/conversations/$_workspace/artifacts';
    final noAgent = await cloud.service.load();
    expect(noAgent.incomplete, isTrue);
    expect(noAgent.files.any((f) => f.name == _file), isFalse);
    expect(noAgent.files.any((f) => f.name == '新手指南.pdf'), isTrue);
    cloud.unavailable = '';
    cloud.malformedAgent = true;
    final malformed = await cloud.service.load();
    expect(malformed.incomplete, isTrue);
    expect(malformed.files.any((f) => f.name == '新手指南.pdf'), isTrue);
  });

  test('only traverses visible folder branches past the 10-level server limit',
      () async {
    final cloud = _Cloud()..deep = true;
    addTearDown(cloud.service.close);
    final library = await cloud.service.load();
    expect(library.incomplete, isFalse);
    expect(
      library.files.singleWhere((f) => f.size == 256000).location,
      ['设计笔记', '私有', for (var i = 1; i <= 10; i++) '目录$i', '深层笔记'].join(' / '),
    );
    expect(
      cloud.requests.where((p) => p == 'workspace/$_workspace/folder'),
      hasLength(2),
    );
  });

  test('rejects bytes if the account changes before a download completes',
      () async {
    final cloud = _Cloud()..switchDuringRead = true;
    addTearDown(cloud.service.close);
    final library = await cloud.service.load();
    final file = library.files.singleWhere((f) => f.name == _file);
    await expectLater(cloud.service.preview(file), throwsStateError);
  });

  testWidgets('large audio remains downloadable without buffering the file',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: Scaffold(
            body: KnowledgeFilePreview(
              name: '录音.wav',
              extension: 'wav',
              size: 1 << 30,
              load: () async => fail('Should not fetch a large recording'),
            ),
          ),
        ),
      ),
    );
    expect(find.textContaining('Download this large file'), findsOneWidget);
  });

  for (final variant in [
    (name: 'light', size: const Size(1095, 903), dark: false),
    (name: 'dark', size: const Size(1095, 903), dark: true),
    (name: 'narrow', size: const Size(390, 790), dark: false),
  ]) {
    testWidgets('my files browse, preview and filter on ${variant.name}',
        (tester) async {
      tester.view.physicalSize = variant.size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final cloud = _Cloud();
      final boundary = GlobalKey();
      final home = CloudLibraryPage(service: cloud.service);
      final desktop = DesktopAppearance().getThemeData(
        AppTheme.fallback,
        variant.dark ? Brightness.dark : Brightness.light,
        defaultFontFamily,
        builtInCodeFontFamily,
      );
      Widget page({bool visible = true}) => RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: desktop.copyWith(
                textTheme: ThemeData(fontFamily: 'AgentTestFont').textTheme,
              ),
              home: AppFlowyTheme(
                data: variant.dark
                    ? AppFlowyDefaultTheme().dark(fontFamily: 'AgentTestFont')
                    : AppFlowyDefaultTheme().light(fontFamily: 'AgentTestFont'),
                child: PageStackVisibility(isActive: visible, child: home),
              ),
            ),
          );
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('资料库'), findsOneWidget);
      expect(find.textContaining('已用 '), findsOneWidget);
      expect(find.text(_file), findsOneWidget);
      expect(find.text('页面数据.json'), findsOneWidget);
      expect(find.text('新手指南.pdf'), findsNothing);
      final title = tester.element(find.text('资料库'));
      expect(
        title.findAncestorWidgetOfExactType<Material>()?.color,
        variant.dark ? const Color(0xFF191919) : Colors.white,
      );
      await captureLibrary(tester, boundary, 'cloud-library-${variant.name}');
      final wide = variant.size.width > 600;
      if (wide) {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer();
        await mouse.moveTo(tester.getCenter(find.text(_file)));
        await tester.pumpAndSettle();
        await captureLibrary(tester, boundary, 'hover-${variant.name}');
        await mouse.removePointer();
        await tester.pumpAndSettle();
      }
      await _openFileActions(tester);
      if (wide) {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: tester.getCenter(find.text('位置')));
        await mouse.moveTo(tester.getCenter(find.text('位置')));
        await tester.pumpAndSettle();
        await mouse.removePointer();
      } else {
        await tester.tap(find.text('位置'));
      }
      await tester.pumpAndSettle();
      final location = find.text('设计笔记 / 季度规划');
      expect(location, findsOneWidget);
      if (wide) {
        expect(
          tester.getRect(location).right,
          lessThan(tester.getRect(find.text('位置')).left),
        );
      }
      await captureLibrary(tester, boundary, 'cloud-location-${variant.name}');
      await tester.tap(find.text('资料库'));
      await tester.pumpAndSettle();
      expect(location, findsNothing);
      await tester.tap(find.text('笔记'));
      await tester.pumpAndSettle();
      expect(find.text(_file), findsNothing);
      expect(find.text('新手指南.pdf'), findsOneWidget);
      await captureLibrary(tester, boundary, 'cloud-notes-${variant.name}');
      await tester.tap(find.text('文件大小'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('新手指南.pdf')).dy,
        lessThan(tester.getTopLeft(find.text('演示文稿.pptx')).dy),
      );
      await tester.enterText(find.byType(TextField), '头像');
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的资料'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '通天之路');
      await tester.pumpAndSettle();
      expect(find.text('通天之路1.4.2.zip'), findsOneWidget);
      await tester.tap(find.byTooltip('清除搜索'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('按工作区筛选'));
      await tester.pumpAndSettle();
      await captureLibrary(
        tester,
        boundary,
        'cloud-workspaces-${variant.name}',
      );
      await tester.tap(find.widgetWithText(MenuItemButton, '个人空间'));
      await tester.pumpAndSettle();
      expect(find.text('读书笔记.txt'), findsOneWidget);
      expect(find.text('新手指南.pdf'), findsNothing);
      await tester.tap(find.byTooltip('按工作区筛选'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, '全部工作区'));
      await tester.pumpAndSettle();
      if (wide) {
        for (final (kind, file) in [
          ('文档', '读书笔记.txt'),
          ('图片', '山海 日落.原图.jpg'),
          ('音视频', '会议录音.m4a'),
          ('PDF', '新手指南.pdf'),
          ('压缩包', '通天之路1.4.2.zip'),
        ]) {
          await tester.tap(find.byTooltip('按文件类型筛选'));
          await tester.pumpAndSettle();
          if (kind == '文档') {
            await captureLibrary(
              tester,
              boundary,
              'cloud-types-${variant.name}',
            );
          }
          await tester.tap(find.widgetWithText(MenuItemButton, kind));
          await tester.pumpAndSettle();
          expect(find.text(file), findsOneWidget);
          expect(find.text('十二月_项目预算.xlsx'), findsNothing);
        }
        await tester.tap(find.byTooltip('按文件类型筛选'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(MenuItemButton, '全部文件'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('产物'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '季度规划');
      await tester.pumpAndSettle();
      expect(find.text(_file), findsOneWidget);
      expect(find.text('演示文稿.pptx'), findsNothing);
      await tester.tap(find.text(_file));
      await settleArtifactFiles(tester);
      expect(find.byType(KnowledgeFilePreview), findsOneWidget);
      expect(
        find.textContaining('上线时间已确定', findRichText: true),
        findsOneWidget,
      );
      await captureLibrary(tester, boundary, 'cloud-preview-${variant.name}');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text(_file), findsOneWidget);
      expect(find.text('页面数据.json'), findsNothing);
      await tester.enterText(find.byType(TextField), '');
      await tester.tap(find.text('笔记'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('按文件类型筛选'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MenuItemButton, '表格'), findsNothing);
      await tester.tap(find.byTooltip('按文件类型筛选'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, '表格'));
      await tester.pumpAndSettle();
      expect(find.text('十二月_项目预算.xlsx'), findsOneWidget);
      expect(find.text('新手指南.pdf'), findsNothing);
      await tester.enterText(find.byType(TextField), '不存在');
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的资料'), findsOneWidget);
      await tester.pumpWidget(page(visible: false));
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(cloud.requests.where((p) => p == 'user/workspace'), hasLength(2));
      await tester.tap(find.byTooltip('按文件类型筛选'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MenuItemButton, '压缩包'), findsOneWidget);
      await AgentController.revokeAll();
      await tester.pumpAndSettle();
      expect(find.text('账号已切换，请重新打开资料库'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.widgetWithText(MenuItemButton, '压缩包'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('load failure, retry, empty, refresh and save original bytes',
      (tester) async {
    final cloud = _Cloud()..unavailable = 'user/workspace';
    final temp = await tester
        .runAsync(() => Directory.systemTemp.createTemp('library-test-'));
    final file = File('${temp!.path}/out.md');
    final picker = LibraryPicker(file);
    FilePicker.platform = picker;
    addTearDown(() async {
      await temp.delete(recursive: true);
    });
    await tester.pumpWidget(
      ToastificationWrapper(
        child: MaterialApp(
          home: AppFlowyTheme(
            data: AppFlowyDefaultTheme().light(),
            child: CloudLibraryPage(service: cloud.service),
          ),
        ),
      ),
    );
    await settleArtifactFiles(tester);
    cloud.unavailable = '';
    cloud.empty = true;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    // The account and both workspace avatar uploads still consume storage.
    expect(find.text('还没有任务产物'), findsOneWidget);
    expect(
      find.textContaining('已用 ${libraryFileSize(1342177280)} /'),
      findsOneWidget,
    );
    expect(cloud.deletes, isEmpty);
    cloud.empty = false;
    await tester.tap(find.byTooltip('刷新资料库（F5） · 云空间用量包含笔记正文和历史版本'));
    await tester.pumpAndSettle();
    expect(find.text(_file), findsOneWidget);
    final refreshed =
        cloud.requests.where((path) => path == 'user/workspace').length;
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(
      cloud.requests.where((path) => path == 'user/workspace'),
      hasLength(refreshed + 1),
    );
    await tester.tap(find.text(_file));
    await settleArtifactFiles(tester);
    final before = cloud.requests.length;
    FilePicker.platform = LibraryPicker(null);
    await _fileAction(tester, '下载');
    await tester.pumpAndSettle();
    expect(cloud.requests, hasLength(before));
    FilePicker.platform = picker;
    file.writeAsStringSync('unchanged');
    cloud.truncate = true;
    await _openFileActions(tester);
    await tester.runAsync(() => tester.tap(find.text('下载')));
    await settleArtifactFiles(tester);
    expect(picker.suggestedName, _file);
    expect(file.readAsStringSync(), 'unchanged');
    expect(temp.listSync(), hasLength(1));
    expect(find.text('下载失败，请刷新资料库后重试'), findsOneWidget);
    cloud.truncate = false;
    await _openFileActions(tester);
    await tester.runAsync(() => tester.tap(find.text('下载')));
    await settleArtifactFiles(tester);
    expect(picker.suggestedName, _file);
    expect(file.readAsStringSync(), _text);
    expect(find.text('下载成功：$_file'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
