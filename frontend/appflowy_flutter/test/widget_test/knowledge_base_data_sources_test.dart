import 'dart:convert';

import 'package:appflowy/plugins/import_page/import_sync_section.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_activity.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_data_source_editor.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_data_sources.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final base = KnowledgeBase.fromJson({
    'id': 'base',
    'workspace_id': 'workspace',
    'name': 'Library',
    'visibility': 'private',
    'can_manage': true,
    'ready': true,
  });
  const definition = {
    'type': 'notion',
    'name': 'Notion',
    'description': 'Notion',
    'fields': [
      {
        'key': 'api_key',
        'label': 'Integration Token',
        'required': true,
        'secret': true,
      },
    ],
  };

  Widget app(Widget child) => MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: Scaffold(body: child),
        ),
      );

  testWidgets(
      'WeKnora connection, explicit scope, retries, sync, credentials and removal',
      (tester) async {
    tester.view.physicalSize = const Size(680, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final calls = <Map<String, dynamic>>[];
    Map<String, dynamic>? source;
    var failTest = true;
    var lostCreate = true;
    var failResources = true;
    var changes = 0;
    var backs = 0;
    var selectedIds = ['page'];
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'user-token'),
      client: MockClient((request) async {
        expect(request.url.path, '/api/knowledge/data_source');
        expect(request.headers['Authorization'], 'Bearer user-token');
        final data = jsonDecode(request.body) as Map<String, dynamic>;
        expect(data['workspace_id'], 'workspace');
        expect(data['base_id'], 'base');
        calls.add(data);
        final operation = data['operation'];
        Map<String, dynamic> result = {};
        if (operation == 'test') {
          expect(data['type'], 'notion');
          expect(data['credentials'], {'api_key': 'secret'});
          if (failTest) return http.Response('', 400);
          result = {'connected': true};
        } else if (operation == 'create') {
          source ??= {
            'id': 'source',
            'name': 'Notion',
            'type': 'notion',
            'status': 'paused',
            'config': {'resource_ids': <String>[], 'settings': {}},
            'sync_schedule': '',
            'sync_mode': 'incremental',
            'conflict_strategy': 'overwrite',
            'sync_deletions': false,
          };
          if (lostCreate) {
            lostCreate = false;
            return http.Response('', 503);
          }
          result = {'source': source};
        } else {
          expect(data['source_id'], 'source');
          switch (operation) {
            case 'resources':
              if (failResources) {
                failResources = false;
                return http.Response('', 503);
              }
              result = {
                'resources': data['parent_id'] == ''
                    ? [
                        {
                          'external_id': 'space',
                          'name': '项目空间',
                          'has_children': true,
                        },
                      ]
                    : [
                        {
                          'external_id': 'page',
                          'parent_id': 'space',
                          'name': '项目计划',
                          'has_children': false,
                        },
                      ],
              };
            case 'save':
              expect(data['resource_ids'], selectedIds);
              expect(data['sync_schedule'], '0 0 * * * *');
              expect(data['sync_deletions'], false);
              source!['config'] = {
                'resource_ids': data['resource_ids'],
                'settings': {},
              };
              source!['sync_schedule'] = data['sync_schedule'];
              result = {'source': source};
            case 'sync':
              result = {
                'log': {'id': 'log', 'status': 'running'},
              };
              source!['latest_sync_log'] = {'id': 'log', 'status': 'success'};
            case 'list':
              result = {
                'sources': [source],
              };
            case 'logs':
              result = {
                'logs': [
                  {
                    'id': 'log',
                    'status': 'success',
                    'items_created': 1,
                    'items_updated': 0,
                    'items_deleted': 0,
                    'items_failed': 0,
                  }
                ],
              };
            case 'resume':
              source!['status'] = 'active';
            case 'pause':
              source!['status'] = 'paused';
            case 'credentials':
              expect(data['credentials'], {'api_key': 'replacement'});
            case 'delete':
              source = null;
            default:
              fail('Unexpected operation: $operation');
          }
        }
        return http.Response(
          jsonEncode({'success': true, 'data': result}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    addTearDown(service.close);
    await tester.pumpWidget(
      app(
        KnowledgeBaseDataSourceEditor(
          base: base,
          service: service,
          definition: definition,
          onBack: () => backs++,
          onChanged: () => changes++,
        ),
      ),
    );
    Future<void> tap(String label) async {
      if (find.text(label).evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          find.text(label),
          400,
          scrollable: find.byType(Scrollable).first,
        );
      }
      final finder = find.text(label).last;
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap('保存连接');
    expect(calls, isEmpty);
    await tester.enterText(
      find.byKey(const ValueKey('source-api_key')),
      'secret',
    );
    await tap('测试连接');
    expect(find.text('数据源操作失败，请检查凭据、资源范围及同步配置。'), findsOneWidget);
    failTest = false;
    await tap('测试连接');
    expect(find.text('连接测试成功。'), findsOneWidget);
    await tap('保存连接');
    expect(find.text('知识库暂时无法连接，请稍后重试。'), findsOneWidget);
    await tap('保存连接');
    final creates = calls.where((c) => c['operation'] == 'create').toList();
    expect(creates, hasLength(2));
    expect(creates[0]['request_id'], creates[1]['request_id']);
    expect(find.byKey(const ValueKey('source-api_key')), findsNothing);
    await tap('刷新状态与日志');
    expect(calls.last['operation'], 'logs');
    await tap('加载资源');
    expect(find.text('知识库暂时无法连接，请稍后重试。'), findsOneWidget);
    await tap('加载资源');
    expect(find.text('项目空间'), findsOneWidget);
    await tester.tap(find.byTooltip('展开或收起'));
    await tester.pumpAndSettle();
    expect(calls.last['parent_id'], 'space');
    await tap('加载资源');
    await tester.tap(find.byTooltip('展开或收起'));
    await tester.pumpAndSettle();
    expect(
      calls.where(
        (c) => c['operation'] == 'resources' && c['parent_id'] == 'space',
      ),
      hasLength(2),
    );
    await tester.tap(find.byType(Checkbox).last);
    await tester.pumpAndSettle();
    await tap('刷新状态与日志');
    await tap('立即同步');
    expect(calls.where((c) => c['operation'] == 'sync'), isEmpty);
    final schedule = find.byType(DropdownButtonFormField<String>).first;
    await tester.ensureVisible(schedule);
    await tester.tap(schedule);
    await tester.pumpAndSettle();
    await tester.tap(find.text('每小时').last);
    await tester.pumpAndSettle();
    await tap('保存同步配置');
    expect(find.text('同步配置已保存。'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('项目空间'),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    selectedIds = ['space'];
    await tap('保存同步配置');
    await tap('立即同步');
    expect(find.text('同步任务已提交。'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, '立即同步'),
          )
          .onPressed,
      isNull,
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(calls.where((c) => c['operation'] == 'logs'), isNotEmpty);
    expect(find.text('同步完成'), findsWidgets);
    await tap('启用计划同步');
    expect(source!['status'], 'active');
    await tap('暂停计划同步');
    expect(source!['status'], 'paused');
    await tap('更新凭据');
    final token = find.byKey(const ValueKey('source-api_key'));
    expect(tester.widget<TextFormField>(token).controller!.text, isEmpty);
    expect(
      tester
          .widget<TextField>(
            find.descendant(of: token, matching: find.byType(TextField)),
          )
          .obscureText,
      isTrue,
    );
    await tester.enterText(token, 'replacement');
    await tap('保存新凭据');
    expect(token, findsNothing);
    tester.view.physicalSize = const Size(330, 740);
    await tester.pumpAndSettle();
    await tap('删除连接');
    await tap('取消');
    expect(calls.where((c) => c['operation'] == 'delete'), isEmpty);
    await tap('删除连接');
    await tap('删除');
    expect(source, isNull);
    expect(backs, 1);
    expect(changes, greaterThan(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('RSS replacement tests keep saved feeds and multiline headers',
      (tester) async {
    final calls = <Map<String, dynamic>>[];
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'user-token'),
      client: MockClient((request) async {
        calls.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {'connected': true},
          }),
          200,
        );
      }),
    );
    addTearDown(service.close);
    await tester.pumpWidget(
      app(
        KnowledgeBaseDataSourceEditor(
          base: base,
          service: service,
          definition: const {
            'type': 'rss',
            'name': 'RSS',
            'fields': [
              {'key': 'auth_headers', 'label': 'Headers', 'secret': true},
            ],
          },
          source: const {
            'id': 'rss',
            'name': 'RSS',
            'status': 'paused',
            'config': {
              'resource_ids': ['https://example.invalid/feed'],
              'settings': {'feed_urls': 'https://example.invalid/feed'},
            },
          },
          onBack: () {},
          onChanged: () {},
        ),
      ),
    );
    await tester.tap(find.text('更新凭据'));
    await tester.pumpAndSettle();
    final headers = find.byKey(const ValueKey('source-auth_headers'));
    const value = 'Authorization: Bearer secret\nX-Api-Key: other';
    await tester.enterText(headers, value);
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(calls.single['operation'], 'test');
    expect(calls.single['credentials'], {'auth_headers': value});
    expect(
      calls.single['settings']['feed_urls'],
      'https://example.invalid/feed',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'GitLab workspace tests credentials before scope and syncs from its card',
      (tester) async {
    tester.view.physicalSize = const Size(850, 1050);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const gitlab = {
      'type': 'gitlab',
      'name': 'GitLab',
      'fields': [
        {'key': 'base_url', 'label': 'GitLab 地址', 'required': true},
        {
          'key': 'access_token',
          'label': 'Access Token',
          'required': true,
          'secret': true,
        },
      ],
    };
    const projects = [
      {
        'project_id': '42',
        'ref': 'main',
        'paths': ['docs', 'guides'],
      },
    ];
    final calls = <Map<String, dynamic>>[];
    Map<String, dynamic>? saved;
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'user-token'),
      client: MockClient((request) async {
        expect(request.url.path, '/api/knowledge/workspace_sync');
        final data = jsonDecode(request.body) as Map<String, dynamic>;
        expect(data['workspace_id'], 'workspace');
        expect(data.containsKey('base_id'), isFalse);
        final operation = data['operation'];
        if (operation == 'create') {
          expect(data.containsKey('resource_ids'), isFalse);
          expect(data['settings'], {'projects': projects});
        }
        calls.add(data);
        final Map<String, dynamic> result;
        switch (operation) {
          case 'list':
            result = {
              'sources': [if (saved != null) saved],
            };
          case 'types':
            result = {
              'types': [gitlab],
            };
          case 'test':
            expect(data.containsKey('settings'), isFalse);
            expect(data.containsKey('resource_ids'), isFalse);
            expect(data['credentials'], {
              'base_url': 'https://gitlab.com',
              'access_token':
                  data['source_id'] == null ? 'secret' : 'replacement',
            });
            result = {'connected': true};
          case 'validate':
            expect(data['source_id'], 'gitlab-source');
            expect(data.containsKey('credentials'), isFalse);
            result = {'connected': true};
          case 'create':
            saved = {
              'id': 'gitlab-source',
              'type': 'gitlab',
              'name': data['name'],
              'status': 'paused',
              'credentials_configured': true,
              'config': {
                'resource_ids': ['42'],
                'settings': {
                  'base_url': data['credentials']['base_url'],
                  'projects': data['settings']['projects'],
                },
              },
            };
            result = {'source': saved};
          case 'save':
            expect(data['source_id'], 'gitlab-source');
            expect(data['resource_ids'], ['42']);
            expect(data['sync_interval_minutes'], 360);
            saved!['sync_interval_minutes'] = data['sync_interval_minutes'];
            result = {'source': saved};
          case 'credentials':
            expect(data['credentials'], {
              'base_url': 'https://gitlab.com',
              'access_token': 'replacement',
            });
            result = {'updated': true};
          case 'note_sync':
            result = {
              'status': 'success',
              'saved': 2,
              'view_id': 'private-gitlab-note',
            };
          default:
            fail('Unexpected GitLab operation: ${data['operation']}');
        }
        return http.Response.bytes(
          utf8.encode(jsonEncode({'success': true, 'data': result})),
          200,
        );
      }),
    );
    addTearDown(service.close);
    await tester.pumpWidget(
      app(
        SingleChildScrollView(
          child: ImportSyncSection(
            workspaceId: 'workspace',
            service: service,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('sync-gitlab'));
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeBaseDataSourceEditor), findsOneWidget);
    Future<void> tap(String label) async {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    Future<void> enter(String key, String value) async {
      final field = find.byKey(ValueKey('source-$key'));
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }

    final testConnection = find.text('测试连接');
    expect(testConnection, findsOneWidget);
    expect(
      tester.getCenter(testConnection).dx,
      lessThan(tester.getCenter(find.text('取消')).dx),
    );
    await enter('name', 'GitLab');
    await tap('测试连接');
    expect(calls.where((c) => c['operation'] == 'test'), isEmpty);
    await enter('access_token', 'secret');
    await tap('测试连接');
    expect(calls.last['operation'], 'test');
    expect(find.text('已连接'), findsOneWidget);
    await tap('下一步');
    expect(testConnection, findsNothing);
    await enter('project', '42');
    await enter('ref', 'main');
    await enter('paths', 'docs\nguides');
    await tap('下一步');
    expect(find.text('每 6 小时'), findsOneWidget);
    expect(calls.where((c) => c['operation'] == 'create'), isEmpty);
    await tap('创建并立即同步');
    expect(find.byType(Dialog), findsNothing);
    final edit = find.descendant(of: card, matching: find.byTooltip('编辑连接'));
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(find.text('项目: 42'), findsOneWidget);
    expect(find.text('目录: docs\nguides'), findsOneWidget);
    expect(testConnection, findsNothing);
    await tap('下一步');
    expect(find.text('每 6 小时'), findsOneWidget);
    expect(testConnection, findsNothing);
    await tap('上一步');
    final credentialsStep = find.byKey(const ValueKey('workspace-step-2'));
    final scopeStep = find.byKey(const ValueKey('workspace-step-3'));
    await tester.tap(credentialsStep);
    await tester.pumpAndSettle();
    expect(find.text('配置凭证'), findsNWidgets(2));
    expect(find.text('项目: 42'), findsNothing);
    expect(find.text('********'), findsOneWidget);
    expect(find.byKey(const ValueKey('source-access_token')), findsNothing);
    await tap('测试连接');
    expect(calls.last['operation'], 'validate');
    await tap('更新凭据');
    final testCount = calls.length;
    await tap('测试连接');
    expect(calls, hasLength(testCount));
    await enter('access_token', 'unsaved');
    await tester.tap(scopeStep);
    await tester.pumpAndSettle();
    expect(find.text('项目: 42'), findsOneWidget);
    expect(calls.where((c) => c['operation'] == 'credentials'), isEmpty);
    await tester.tap(credentialsStep);
    await tester.pumpAndSettle();
    expect(find.text('********'), findsOneWidget);
    await tap('更新凭据');
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: find.byKey(const ValueKey('source-base_url')),
              matching: find.byType(TextField),
            ),
          )
          .readOnly,
      isTrue,
    );
    final tokenField = find.byKey(const ValueKey('source-access_token'));
    expect(tester.widget<TextFormField>(tokenField).controller!.text, isEmpty);
    await enter('access_token', 'replacement');
    await tap('测试连接');
    expect(calls.last['operation'], 'test');
    await tap('保存新凭据');
    expect(calls.last['operation'], 'credentials');
    expect(find.text('凭据已更新。'), findsOneWidget);
    expect(find.text('项目: 42'), findsOneWidget);
    await tester.tap(credentialsStep);
    await tester.pumpAndSettle();
    expect(find.text('********'), findsOneWidget);
    await tap('测试连接');
    expect(calls.last['operation'], 'validate');
    await tap('返回范围');
    await tap('返回数据源');
    final sync = find.descendant(of: card, matching: find.byTooltip('立即同步'));
    await tester.ensureVisible(sync);
    await tester.tap(sync);
    await tester.pumpAndSettle();
    expect(
      calls
          .where((c) => c['operation'] == 'note_sync')
          .map((c) => c['source_id']),
      ['gitlab-source', 'gitlab-source'],
    );
    expect(find.text('打开同步笔记'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final targetBase in [null, base]) {
    testWidgets(
        'Notion ${targetBase?.id ?? 'workspace'} wizard tests credentials and saves only selected pages',
        (tester) async {
      final calls = <String>[];
      Map<String, dynamic>? source;
      var failResources = true;
      final service = KnowledgeBaseService(
        () async => ('https://notes.example', 'user-token'),
        client: MockClient((request) async {
          expect(request.url.path,
              '/api/knowledge/${targetBase == null ? 'workspace_sync' : 'base_sync'}');
          final data = jsonDecode(request.body) as Map<String, dynamic>;
          expect(data['workspace_id'], 'workspace');
          expect(data['base_id'], targetBase?.id);
          final operation = data['operation'] as String;
          calls.add(operation);
          final Map<String, dynamic> response;
          switch (operation) {
            case 'list':
              response = {
                'sources': [if (source != null) source],
              };
            case 'types':
              response = {
                'types': [definition],
              };
            case 'test':
              if (data['credentials']['api_key'] == 'invalid-token') {
                return http.Response('', 400);
              }
              expect(data['credentials'], {'api_key': 'notion-token'});
              response = {'connected': true};
            case 'create':
              expect(data['credentials'], {'api_key': 'notion-token'});
              if (operation == 'create') {
                expect(data['name'], '项目笔记');
                source = {
                  'id': 'notion-source',
                  'name': data['name'],
                  'type': 'notion',
                  'credentials_configured': true,
                  'config': {'resource_ids': <String>[]},
                };
              }
              response = {'source': source, 'connected': true};
            case 'credentials':
              expect(data['source_id'], 'notion-source');
              expect(data['credentials'], {'api_key': 'new-notion-token'});
              response = {'updated': true};
            case 'resources':
              expect(data['source_id'], 'notion-source');
              expect(data.containsKey('credentials'), isFalse);
              if (failResources) {
                failResources = false;
                return http.Response('', 503);
              }
              response = {
                'resources': [
                  {'external_id': 'page', 'name': '项目首页', 'type': 'page'},
                  {'external_id': 'db', 'name': '数据库', 'type': 'database'},
                ],
              };
            case 'save':
              expect(data['source_id'], 'notion-source');
              expect(data['resource_ids'], ['page']);
              expect(data['sync_interval_minutes'], 30);
              expect(data['sync_mode'], 'full');
              expect(data['conflict_strategy'], 'skip');
              expect(data['sync_deletions'], targetBase == null);
              source!['config'] = {'resource_ids': data['resource_ids']};
              source!['sync_interval_minutes'] = 30;
              response = {'source': source};
            case 'note_sync':
              expect(data['source_id'], 'notion-source');
              source!['note_sync'] = {
                'status': 'partial',
                'failed': 1,
                'issues': [
                  {'title': '项目首页', 'reason': 'local_edit'},
                ],
              };
              source!['config'] = {
                'resource_ids': ['page', 'unlisted-id'],
              };
              response = {'status': 'running'};
            default:
              fail('Unexpected Notion operation: $operation');
          }
          return http.Response.bytes(
            utf8.encode(jsonEncode({'success': true, 'data': response})),
            200,
          );
        }),
      );
      addTearDown(service.close);
      await tester.pumpWidget(
        app(
          SingleChildScrollView(
            child: ImportSyncSection(
              workspaceId: 'workspace',
              base: targetBase,
              service: service,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.byKey(const ValueKey('sync-notion')));
      await tester.enterText(find.byKey(const ValueKey('source-name')), '项目笔记');
      await tester.enterText(
        find.byKey(const ValueKey('source-api_key')),
        'notion-token',
      );
      await tap(find.text('测试连接'));
      expect(find.text('已连接'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('source-api_key')),
        'invalid-token',
      );
      await tester.pump();
      expect(find.text('已连接'), findsNothing);
      await tap(find.text('测试连接'));
      expect(find.text('请检查数据源凭据和同步范围。'), findsOneWidget);
      expect(find.text('连接失败'), findsOneWidget);
      expect(find.text('已连接'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('source-api_key')),
        'notion-token',
      );
      await tester.pump();
      expect(find.text('连接失败'), findsNothing);
      expect(find.text('请检查数据源凭据和同步范围。'), findsNothing);
      await tap(find.text('测试连接'));
      expect(find.text('已连接'), findsOneWidget);
      await tap(find.text('下一步'));
      expect(find.byKey(const ValueKey('source-api_key')), findsNothing);
      await tap(find.text('下一步'));
      expect(find.text('请至少选择一个同步资源。'), findsOneWidget);
      await tap(find.text('加载资源'));
      final boxes = find.byType(Checkbox);
      expect(tester.widget<Checkbox>(boxes.last).onChanged, isNull);
      await tap(boxes.first);
      await tap(find.text('上一步'));
      expect(find.text('********'), findsOneWidget);
      expect(find.byKey(const ValueKey('source-api_key')), findsNothing);
      await tap(find.text('下一步'));
      expect(find.text('已选1项'), findsOneWidget);
      await tap(find.text('上一步'));
      await tap(find.text('更新凭据'));
      await tester.enterText(
        find.byKey(const ValueKey('source-api_key')),
        'new-notion-token',
      );
      await tap(find.text('下一步'));
      expect(find.text('已选0项'), findsOneWidget);
      await tap(boxes.first);
      await tap(find.text('下一步'));
      expect(find.text('每 6 小时'), findsOneWidget);
      await tap(find.text('上一步'));
      expect(
          tester.widget<Checkbox>(find.byType(Checkbox).first).value, isTrue);
      await tap(find.text('下一步'));
      await tap(find.text('每 6 小时'));
      await tap(find.text('每 30 分钟'));
      await tap(find.text('全量同步'));
      await tap(find.text('跳过已存在'));
      if (targetBase == null) {
        await tap(find.byType(CheckboxListTile));
      } else {
        expect(
            tester
                .widget<CheckboxListTile>(find.byType(CheckboxListTile))
                .onChanged,
            isNull);
      }
      await tap(find.text('创建并立即同步'));
      expect(find.byType(Dialog), findsNothing);
      expect(
        calls,
        [
          'list',
          'types',
          'test',
          'test',
          'test',
          'create',
          'resources',
          'resources',
          'credentials',
          'resources',
          'save',
          'note_sync',
          'list',
        ],
      );
      await tap(find.text('1 项未完成 · 查看详情'));
      expect(
        find.text('项目首页\n小马笔记中的内容已修改，为保留改动，未覆盖这篇笔记。', findRichText: true),
        findsOneWidget,
      );
      await tap(find.text('关闭'));

      await tap(find.byTooltip('编辑连接'));
      expect(calls.sublist(calls.length - 2), ['types', 'resources']);
      expect(find.text('项目首页'), findsOneWidget);
      expect(
        tester.widget<Checkbox>(find.byKey(const ValueKey('scope-page'))).value,
        isTrue,
      );
      expect(find.text('已选2项'), findsOneWidget);
      expect(find.text('未找到页面 1'), findsOneWidget);
      expect(find.text('unlisted-id'), findsNothing);
      await tap(find.text('返回数据源'));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('knowledge pane fits two cards and keeps classic sync usable',
      (tester) async {
    tester.view.physicalSize = const Size(880, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final calls = <(String, String)>[];
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'user-token'),
      client: MockClient((request) async {
        final action = request.url.pathSegments.last;
        final data = jsonDecode(request.body) as Map<String, dynamic>;
        final operation = data['operation'] as String;
        expect(data['workspace_id'], 'workspace');
        expect(data['base_id'], 'base');
        calls.add((action, operation));
        if (action == 'base_sync') return http.Response('', 404);
        final result = switch (operation) {
          'list' => {
              'sources': [
                {
                  'id': 'notion-connection',
                  'name': 'Notion',
                  'type': 'notion',
                  'credentials_configured': true,
                  'status': 'active',
                  'sync_schedule': '0 0 * * * *',
                  'config': {
                    'resource_ids': <String>['one'],
                    'settings': {}
                  },
                },
              ],
            },
          'types' => {
              'types': [definition],
            },
          'sync' => {
              'log': {'status': 'running'},
            },
          'validate' => {'connected': true},
          _ => throw StateError('Unexpected operation: $operation'),
        };
        if (operation == 'sync' || operation == 'validate') {
          expect(data['source_id'], 'notion-connection');
        }
        return http.Response(
            jsonEncode({'success': true, 'data': result}), 200);
      }),
    );
    addTearDown(service.close);
    await tester.pumpWidget(app(KnowledgeBaseDataSources(
      base: base,
      service: service,
      onClose: () {},
      onChanged: () {},
    )));
    await tester.pumpAndSettle();
    Finder card(String provider) => find.byKey(ValueKey('sync-$provider'));
    expect(tester.getTopLeft(card('feishu')).dy,
        tester.getTopLeft(card('notion')).dy);
    expect(tester.getTopLeft(card('yuque')).dy,
        tester.getTopLeft(card('gitlab')).dy);
    expect(tester.getTopLeft(card('notion')).dx,
        greaterThan(tester.getTopLeft(card('feishu')).dx));
    expect(tester.getTopLeft(card('yuque')).dy,
        greaterThan(tester.getTopLeft(card('feishu')).dy));
    expect(find.text('状态未知'), findsNothing);
    expect(find.text('已连接'), findsOneWidget);
    expect(find.textContaining('定时同步', findRichText: true), findsOneWidget);
    expect(
        calls.where((call) => call.$1 == 'base_sync'), [('base_sync', 'list')]);

    await tester.tap(find.byTooltip('测试联通性'));
    await tester.pumpAndSettle();
    expect(calls.last, ('data_source', 'validate'));
    await tester.tap(find.byTooltip('编辑连接'));
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeBaseDataSourceEditor), findsOneWidget);
    await tester.tap(find.text('返回数据源'));
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(560, 720);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(card('feishu')).dx,
        tester.getTopLeft(card('notion')).dx);
    expect(tester.takeException(), isNull);
    final sync = find.byTooltip('立即同步');
    await tester.ensureVisible(sync);
    await tester.tap(sync);
    await tester.pumpAndSettle();
    expect(calls.last, ('data_source', 'sync'));
    expect(find.textContaining('同步中', findRichText: true), findsOneWidget);
  });

  testWidgets('knowledge sync permission failures do not use the old API',
      (tester) async {
    final calls = <String>[];
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'user-token'),
      client: MockClient((request) async {
        calls.add(request.url.pathSegments.last);
        return http.Response('', 403);
      }),
    );
    addTearDown(service.close);
    await tester.pumpWidget(app(SingleChildScrollView(
      child: ImportSyncSection(
        workspaceId: base.workspaceId,
        service: service,
        base: base,
        onEditLegacy: (_, __) => fail('Permission denied'),
      ),
    )));
    await tester.pumpAndSettle();
    expect(calls, ['base_sync']);
    expect(find.text('你没有此知识库的访问或管理权限，请刷新列表。'), findsOneWidget);
  });

  testWidgets('activity shows named and scheduled source sync outcomes',
      (tester) async {
    await tester.pumpWidget(app(KnowledgeBaseActivity(
      onClose: () {},
      load: (_) async => {
        'events': [
          {
            'action': 'datasource.sync_started',
            'outcome': 'accepted',
            'target_type': 'data_source',
            'target_name': 'GitLab',
            'actor_user_id': '40377a46-e8db-4219-b99d-73fecf4a112a',
            'actor_name': '小林',
          },
          {
            'action': 'datasource.sync_completed',
            'outcome': 'success',
            'target_type': 'data_source',
            'target_name': 'Notion',
            'item_count': 1,
            'actor_user_id': '',
          },
        ],
      },
    )));
    await tester.pumpAndSettle();
    expect(find.text('小林'), findsOneWidget);
    expect(find.textContaining('40377a46'), findsNothing);
    expect(find.text('Notion'), findsOneWidget);
    expect(find.text('数据源同步完成'), findsOneWidget);
    expect(find.text('共 1 项'), findsOneWidget);
    expect(find.text('系统触发'), findsOneWidget);
  });

  testWidgets('non-managers cannot load source credentials or management APIs',
      (tester) async {
    var calls = 0;
    final service = KnowledgeBaseService(
      () async => ('https://notes.example', 'member-token'),
      client: MockClient((request) async {
        calls++;
        return http.Response('', 403);
      }),
    );
    addTearDown(service.close);
    await tester.pumpWidget(
      app(
        KnowledgeBaseDataSources(
          base: KnowledgeBase.fromJson({
            'id': 'base',
            'workspace_id': 'workspace',
            'name': 'Library',
            'visibility': 'shared',
          }),
          service: service,
          onClose: () {},
          onChanged: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(find.text('你没有此知识库的访问或管理权限，请刷新列表。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
