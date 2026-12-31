import 'dart:async';
import 'dart:convert';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy/features/ai_internal/application/knowledge_model_service.dart';
import 'package:appflowy/features/ai_internal/presentation/ai_provider_settings_view.dart';
import 'package:appflowy/features/ai_internal/presentation/knowledge_model_bindings.dart';
import 'package:appflowy/features/ai_internal/presentation/knowledge_model_widgets.dart';
import 'package:appflowy/features/ai_internal/presentation/knowledge_model_form_controls.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class ModelApiFixture {
  Completer<bool>? pendingTest;
  final requests = <(String, Map<String, dynamic>)>[];
  Map<String, dynamic>? saved;
  String? savedId;
  Map<String, dynamic>? bound;
  bool rejectSave = false;
  bool rejectDelete = false;
  bool canManage = true;
  bool? canManageChat;
  bool canShareChat = false;
  bool rejectModels = false;
  bool rejectInternal = false;
  String chatLabel = 'DeepSeek';
  bool chatBuiltin = true;
  bool embeddingBuiltin = true;
  bool rankCanEdit = true;
  List<Map<String, dynamic>> additionalModels = [];
  List<Map<String, dynamic>> internalModels = [];
  List<Map<String, dynamic>> customModels = [];
  List<Map<String, dynamic>> sharedModels = [];
  late final internalService = AgentInternalService(
    account: () async => const AgentCloudAccount(
      baseUrl: 'https://cloud.example',
      accessToken: 'account-token',
      userId: '1',
    ),
    client: MockClient((request) async {
      if (request.url.path.contains('/custom-models/')) {
        if (request.url.pathSegments.last == 'test') {
          expect(request.method, 'POST');
          expect(request.headers['Authorization'], 'Bearer account-token');
          expect(request.body, isEmpty);
          requests.add(('shared_test', {'id': request.url.pathSegments[5]}));
          return http.Response(jsonEncode({'available': false}), 200);
        }
        if (request.method == 'GET') {
          final personal = request.url.queryParameters['personal'];
          expect(personal, anyOf('true', 'false'));
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'models': personal == 'true' ? customModels : sharedModels,
                'can_manage': canManageChat ?? canManage,
                'can_share': canShareChat,
              }),
            ),
            rejectModels ? 503 : 200,
          );
        }
        savedId =
            request.method == 'PUT' ? request.url.pathSegments.last : null;
        saved = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
        return http.Response(
          jsonEncode({'id': 'custom:new-model'}),
          rejectSave ? 409 : 201,
        );
      }
      expect(request.url.path, '/api/ai/agent/models');
      expect(request.headers['Authorization'], 'Bearer account-token');
      return http.Response.bytes(
        utf8.encode(jsonEncode({'data': internalModels})),
        rejectInternal ? 503 : 200,
      );
    }),
  );
  final deleted = <String>[];
  Map<String, String> providerIcons = {};
  List<Map<String, dynamic>> additionalProviders = [];
  List<Map<String, dynamic>>? aliyunModels;
  static const workspace = '11111111-1111-4111-8111-111111111111';
  static const base = '22222222-2222-4222-8222-222222222222';
  List<Map<String, dynamic>> get models => [
        {
          'id': 'chat',
          'name': 'deepseek-chat',
          'display_name': chatLabel,
          'type': 'KnowledgeQA',
          'is_builtin': chatBuiltin,
          'can_edit': false,
          'status': 'active',
          'parameters': {'provider': 'deepseek'},
        },
        {
          'id': 'embed',
          'name': 'text-embedding-v4',
          'type': 'Embedding',
          'is_builtin': embeddingBuiltin,
          'can_edit': false,
          'status': 'active',
          'parameters': {'provider': 'aliyun'},
        },
        {
          'id': 'rank',
          'name': 'gte-rerank-v2',
          'type': 'Rerank',
          'is_builtin': false,
          'can_edit': rankCanEdit,
          'status': 'active',
          'parameters': {
            'provider': 'aliyun',
            'base_url': 'https://example.com/v1',
          },
        },
        ...additionalModels,
        if (saved != null && savedId == null)
          {
            ...saved!,
            'id': savedId ?? 'new-model',
            'is_builtin': false,
            'can_edit': true,
            'status': 'active',
          },
      ]
          .where((model) => !deleted.contains(model['id']))
          .map(
            (model) => savedId != null && model['id'] == savedId
                ? {...model, ...saved!}
                : model,
          )
          .toList();
  Map<String, dynamic> settings = {
    'embedding_model_id': 'embed',
    'summary_model_id': 'chat',
    'rerank_model_id': '',
    'vlm_model_id': '',
    'asr_model_id': '',
    'rerank_top_k': 10,
  };
  late final service = KnowledgeModelService(
    KnowledgeBaseService(
      () async => ('https://cloud.example', 'account-token'),
      client: MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer account-token');
        final data = jsonDecode(request.body) as Map<String, dynamic>;
        final action = request.url.pathSegments.last;
        requests.add((action, data));
        if (action != 'bases') expect(data['workspace_id'], workspace);
        final Map<String, dynamic> result;
        switch (action) {
          case 'models':
            if (rejectModels) return http.Response('{}', 503);
            result = {
              'models': models,
              'can_manage': canManage,
              'providers': [
                {
                  'value': 'deepseek',
                  'label': '深度求索',
                  'icon': providerIcons['deepseek'] ?? '',
                },
                {
                  'value': 'aliyun',
                  'label': '阿里云 DashScope',
                  'icon': providerIcons['aliyun'] ?? '',
                },
                {
                  'value': 'volcengine',
                  'label': '火山引擎',
                  'icon': providerIcons['volcengine'] ?? '',
                },
              ],
            };
          case 'model_providers':
            final type = data['type'] as String;
            final frontendType = KnowledgeModelType.fromApi(type).providerKey;
            result = {
              'providers': [
                {
                  'value': 'generic',
                  'label': '自定义',
                  'modelTypes': [frontendType],
                  'models': [],
                  'defaultUrls': {},
                },
                {
                  'value': 'aliyun',
                  'icon': providerIcons['aliyun'] ?? '',
                  'label': '阿里云 DashScope',
                  'requiresAuth': true,
                  'modelTypes': [frontendType],
                  'defaultUrls': {
                    frontendType:
                        'https://dashscope.aliyuncs.com/compatible-mode/v1',
                  },
                  'models': aliyunModels ??
                      [
                        {
                          'id': type == 'Embedding'
                              ? 'text-embedding-v4'
                              : 'gte-rerank-v2',
                          'name': type == 'Embedding' ? '通义向量' : '通义重排',
                          if (type == 'Embedding') 'dimension': 1024,
                          'type': frontendType,
                        },
                        {
                          'id': 'must-not-show-chat',
                          'name': '不应显示的对话模型',
                          'type': 'chat',
                        },
                      ],
                  'extraFields': [
                    {
                      'key': 'embedding_only',
                      'label': '向量专用字段',
                      'type': 'string',
                      'model_types': ['Embedding'],
                    },
                    {
                      'key': 'rerank_only',
                      'label': '重排专用字段',
                      'type': 'string',
                      'model_types': ['Rerank'],
                    },
                  ],
                },
                ...additionalProviders,
              ],
            };
          case 'model_test':
            result = {'available': await pendingTest?.future ?? true};
          case 'model_save':
            if (rejectSave) return http.Response('{}', 409);
            savedId = data['id'] as String?;
            saved = Map<String, dynamic>.from(data['model'] as Map);
            result = {'model': saved};
          case 'model_delete':
            if (rejectDelete) return http.Response('{}', 409);
            deleted.add(data['id'] as String);
            result = {'deleted': true};
          case 'bases':
            result = {
              'bases': [
                {
                  'id': base,
                  'workspace_id': workspace,
                  'name': '项目资料',
                  'visibility': 'private',
                  'can_manage': true,
                  'ready': true,
                }
              ],
            };
          case 'model_settings':
            result = {'settings': settings, 'embedding_locked': true};
          case 'model_bind':
            bound = Map<String, dynamic>.from(data['settings'] as Map);
            result = {'updated': true};
          default:
            throw StateError('Unexpected action: $action');
        }
        return http.Response.bytes(
          utf8.encode(jsonEncode({'success': true, 'data': result})),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    ),
    workspace,
    customService: internalService,
  );
}

Future<void> pumpModelManager(
  WidgetTester tester,
  ModelApiFixture fixture, {
  double width = 640,
  bool dark = false,
  double scale = 1,
  bool fitted = false,
  ThemeData? materialTheme,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final view = AiProviderSettingsView(
    service: fixture.service,
    internalService: fixture.internalService,
  );
  await tester.pumpWidget(
    AppFlowyTheme(
      data:
          dark ? AppFlowyDefaultTheme().dark() : AppFlowyDefaultTheme().light(),
      child: MaterialApp(
        theme: materialTheme ??
            ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: fitted
              ? FittedBox(
                  child: SizedBox(
                    width: 1200,
                    height: 960,
                    child: Builder(
                      builder: (context) => MediaQuery(
                        data: MediaQuery.of(context).copyWith(
                          textScaler: const TextScaler.linear(1.10),
                        ),
                        child: view,
                      ),
                    ),
                  ),
                )
              : view,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  setUp(
    () => SharedPreferences.setMockInitialValues(
      {'ai_internal.model': 'existing-chat'},
    ),
  );
  testWidgets('one model list filters Agent builtins and custom models by type',
      (tester) async {
    final fixture = ModelApiFixture()
      ..chatLabel = '知识库 DeepSeek'
      ..chatBuiltin = false
      ..internalModels = [
        {
          'id': 'deepseek-chat',
          'name': 'DeepSeek',
          'provider_name': '火山引擎',
          'upstream_model': 'deepseek-current',
          'reasoning_model': 'deepseek-reasoner',
          'supports_reasoning': true,
        },
        {
          'id': 'qwen3-vl-plus',
          'name': '通义千问',
          'provider_name': '阿里云 DashScope',
          'upstream_model': 'qwen-current',
          'supports_vision': true,
        },
        {
          'id': 'doubao',
          'name': '豆包',
          'provider_name': '火山引擎',
          'upstream_model': 'doubao-current',
          'supports_reasoning': true,
          'supports_vision': true,
        },
      ];
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture, width: 960);
    for (final name in [
      'DeepSeek',
      '通义千问',
      '豆包',
    ]) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.text('全部 (5)'), findsOneWidget);
    expect(find.text('知识库 DeepSeek'), findsNothing);
    expect(find.byKey(const ValueKey('model-card-chat')), findsNothing);
    expect(find.text('对话 (3)'), findsOneWidget);
    expect(find.text('小马内置模型'), findsOneWidget);
    expect(find.text('自定义模型'), findsOneWidget);
    expect(find.text('知识库模型'), findsNothing);
    expect(
      tester.getTopLeft(find.text('全部 (5)')).dy,
      lessThan(tester.getTopLeft(find.text('小马内置模型')).dy),
    );
    await tester.tap(find.text('对话 (3)'));
    await tester.pumpAndSettle();
    expect(find.text('通义千问'), findsOneWidget);
    expect(find.text('豆包'), findsOneWidget);
    expect(find.text('text-embedding-v4'), findsNothing);
    final builtin =
        find.byKey(const ValueKey('agent-model-card-deepseek-chat'));
    expect(
      find.descendant(
        of: builtin,
        matching: find.byWidgetPredicate(
          (w) => w is IconButton && w.tooltip == '编辑模型',
        ),
      ),
      findsNothing,
    );
    await tester.tap(builtin);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.descendant(of: builtin, matching: find.byType(InkWell)),
      findsNothing,
    );
    expect(
      find.descendant(of: builtin, matching: find.byType(Tooltip)),
      findsNothing,
    );
    expect(find.text('知识库使用设置'), findsNothing);
    await tester.ensureVisible(find.text('Embedding (1)'));
    await tester.tap(find.text('Embedding (1)'));
    await tester.pumpAndSettle();
    expect(find.text('知识库 DeepSeek'), findsNothing);
    expect(find.text('通义千问'), findsNothing);
    expect(find.text('豆包'), findsNothing);
    expect(find.text('DeepSeek'), findsNothing);
    expect(find.text('text-embedding-v4'), findsOneWidget);
    final models = await fixture.service.list();
    expect(models.any((model) => model.id == 'deepseek-chat'), false);
  });

  testWidgets(
      'server shared models never appear as custom cards or category counts',
      (tester) async {
    final fixture = ModelApiFixture()
      ..chatBuiltin = false
      ..embeddingBuiltin = false
      ..rankCanEdit = false
      ..internalModels = [
        {'id': 'deepseek-chat', 'name': 'DeepSeek'},
        {'id': 'qwen3-vl-plus', 'name': '通义千问'},
        {'id': 'doubao', 'name': '豆包'},
      ];
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture);
    expect(find.text('全部 (3)'), findsOneWidget);
    expect(find.text('对话 (3)'), findsOneWidget);
    expect(find.text('Embedding (0)'), findsOneWidget);
    expect(find.text('ReRank (0)'), findsOneWidget);
    expect(find.text('此分类暂无自定义模型'), findsOneWidget);
    for (final id in ['chat', 'embed', 'rank']) {
      expect(find.byKey(ValueKey('model-card-$id')), findsNothing);
    }
    expect(find.byType(IconButton), findsNothing);
    expect((await fixture.service.list()).length, 3);
  });

  testWidgets(
      'cards keep their design size; only saved custom models can be tested',
      (tester) async {
    final fixture = ModelApiFixture();
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture, width: 1254);
    final builtin = find.byKey(const ValueKey('model-card-chat'));
    final custom = find.byKey(const ValueKey('model-card-rank'));
    expect(tester.getSize(builtin), const Size(306, 100));
    expect(tester.getSize(custom), const Size(306, 100));
    final box = tester
        .widget<Container>(
          find.descendant(of: builtin, matching: find.byType(Container)).first,
        )
        .decoration! as BoxDecoration;
    expect(box.color, Colors.white);
    expect(box.borderRadius, BorderRadius.circular(14));
    expect((box.border! as Border).top.width, .5);
    expect((box.border! as Border).top.color, const Color(0xFFE9E9E9));
    expect(box.boxShadow!.single.offset, const Offset(0, 2));
    expect(box.boxShadow!.single.blurRadius, 10);
    expect(box.boxShadow!.single.color, Colors.black.withValues(alpha: .05));
    expect(
      find.descendant(of: builtin, matching: find.byType(IconButton)),
      findsNothing,
    );
    expect(
      find.descendant(of: builtin, matching: find.byType(InkWell)),
      findsNothing,
    );
    expect(
      find.descendant(of: builtin, matching: find.byType(Tooltip)),
      findsNothing,
    );
    await tester.tap(builtin);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    final testButton = find.descendant(
      of: custom,
      matching: find.byTooltip('测试连通性'),
    );
    final probe = fixture.pendingTest = Completer<bool>();
    await tester.tap(testButton);
    await tester.pump();
    expect(find.bySemanticsLabel('正在测试连通性'), findsOneWidget);
    expect(fixture.requests.last.$1, 'model_test');
    expect(fixture.requests.last.$2, {
      'workspace_id': ModelApiFixture.workspace,
      'id': 'rank',
    });
    probe.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('「gte-rerank-v2」连通性测试通过'), findsOneWidget);
    expect(testButton, findsOneWidget);
    expect(fixture.saved, isNull);
  });

  testWidgets(
      'knowledge availability and internal catalog failures are independent',
      (tester) async {
    final fixture = ModelApiFixture()..rejectInternal = true;
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture);
    expect(find.text('重试内置模型'), findsOneWidget);
    expect(find.byKey(const ValueKey('model-card-chat')), findsOneWidget);
    fixture.rejectInternal = false;
    fixture.internalModels = [
      {'id': 'doubao', 'name': '豆包'},
    ];
    await tester.tap(find.text('重试内置模型'));
    await tester.pumpAndSettle();
    expect(find.text('豆包'), findsOneWidget);
    expect(find.text('重试内置模型'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    fixture.rejectModels = true;
    await pumpModelManager(tester, fixture);
    expect(find.text('豆包'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets(
        'model controls use neutral focus and hover in ${dark ? 'dark' : 'light'} mode',
        (tester) async {
      final fixture = ModelApiFixture()..canShareChat = true;
      addTearDown(fixture.service.close);
      final material =
          ThemeData(brightness: dark ? Brightness.dark : Brightness.light);
      await pumpModelManager(
        tester,
        fixture,
        dark: dark,
        materialTheme: material.copyWith(
          colorScheme: material.colorScheme.copyWith(primary: modelAccent),
          hoverColor: modelAccent,
          focusColor: modelAccent,
        ),
      );
      expect(tester.widget<Text>(find.text('DeepSeek')).style!.fontSize, 14);
      expect(
        Theme.of(tester.element(find.text('DeepSeek')))
            .textTheme
            .bodyLarge!
            .fontSize,
        14,
      );
      await tester.tap(find.text('添加模型'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('model-provider'));
      final theme = Theme.of(tester.element(field));
      expect(theme.textTheme.bodyLarge!.fontSize, 14);
      expect(theme.colorScheme.primary, isNot(modelAccent));
      expect(
        tester
            .widget<CupertinoSwitch>(find.byType(CupertinoSwitch))
            .activeTrackColor,
        modelAccent,
      );
      expect(theme.hoverColor.a, lessThan(.1));
      expect(theme.splashFactory, NoSplash.splashFactory);
      await tester.tap(field);
      await tester.pumpAndSettle();
      final option = find.text('阿里云 DashScope').last;
      expect(Theme.of(tester.element(option)).hoverColor, theme.hoverColor);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('阿里云 DashScope'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('model-url')));
      await tester.pumpAndSettle();
      final decoration = tester
          .widget<TextField>(
            find.descendant(
              of: find.byKey(const ValueKey('model-url')),
              matching: find.byType(TextField),
            ),
          )
          .decoration!;
      expect(
        (decoration.focusedBorder! as OutlineInputBorder).borderSide.color,
        isNot(modelAccent),
      );
      expect(
        (decoration.focusedBorder! as OutlineInputBorder).borderSide.width,
        1,
      );
      await tester.ensureVisible(find.text('保存'));
      final button = tester.element(find.byType(FilledButton));
      final style = Theme.of(button).filledButtonTheme.style!;
      expect(style.backgroundColor!.resolve({}), modelAccent);
      expect(
        style.backgroundColor!.resolve({WidgetState.disabled})!.a,
        lessThan(1),
      );
      expect(style.foregroundColor!.resolve({}), Colors.white);
      expect(tester.takeException(), isNull);
    });
  }
  test('model service uses the authenticated workspace-scoped Cloud API',
      () async {
    final fixture = ModelApiFixture();
    addTearDown(fixture.service.close);
    final models = await fixture.service.list();
    expect(models.first.label, 'DeepSeek');
    expect(fixture.service.canManage, isTrue);
  });
  testWidgets(
      'provider panel stays below its field and supports keyboard selection',
      (tester) async {
    final fixture = ModelApiFixture();
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture);
    await tester.tap(find.text('添加模型'));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('model-provider'));
    final anchor = tester.getRect(field);
    await tester.tap(field);
    await tester.pumpAndSettle();
    final option = find.byKey(const ValueKey('model-option-aliyun'));
    final rect = tester.getRect(option);
    expect(rect.top, greaterThan(anchor.bottom));
    expect(rect.left, greaterThanOrEqualTo(anchor.left));
    expect(rect.right, lessThanOrEqualTo(anchor.right));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(option, findsNothing);
    expect(find.text('阿里云 DashScope'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'provider menu stays within its field inside a fitted settings dialog',
      (tester) async {
    final fixture = ModelApiFixture();
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture, width: 1000, fitted: true);
    await tester.tap(find.text('添加模型'));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('model-provider'));
    final anchor = tester.getRect(field);
    await tester.tap(field);
    await tester.pumpAndSettle();
    final option = find.byKey(const ValueKey('model-option-aliyun'));
    final rect = tester.getRect(option);
    expect(rect.top, greaterThan(anchor.bottom));
    expect(rect.left, greaterThanOrEqualTo(anchor.left - .5));
    expect(rect.right, lessThanOrEqualTo(anchor.right + .5));
    expect(tester.takeException(), isNull);
  });
  testWidgets('token sliders and exact inputs persist validated model limits',
      (tester) async {
    final fixture = ModelApiFixture();
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture);
    await tester.tap(find.text('添加模型'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('model-url')),
      'https://chat.example/v1',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('model-name')));
    await tester.enterText(
      find.byKey(const ValueKey('model-name')),
      'chat-model',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('model-key')));
    await tester.enterText(find.byKey(const ValueKey('model-key')), 'user-key');
    final contextSlider = find.byKey(const ValueKey('model-context-slider'));
    await tester.ensureVisible(contextSlider);
    tester.widget<Slider>(contextSlider).onChanged!(123456);
    await tester.pumpAndSettle();
    expect(find.text('123,456'), findsOneWidget);
    final output = find.byKey(const ValueKey('model-output-value'));
    await tester.ensureVisible(output);
    await tester.enterText(output, '123457');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('不能超过上下文长度'), findsOneWidget);
    expect(fixture.saved, isNull);
    await tester.ensureVisible(output);
    await tester.enterText(output, '6543');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(fixture.saved!['parameters']['context_window'], 123456);
    expect(fixture.saved!['parameters']['max_output_tokens'], 6543);
    expect(fixture.saved!['parameters'].containsKey('temperature'), isFalse);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'categories show only their models and type-specific provider fields',
      (tester) async {
    final fixture = ModelApiFixture();
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture, width: 396);
    expect(find.text('DeepSeek'), findsOneWidget);
    await tester.tap(find.text('Embedding (1)'));
    await tester.pumpAndSettle();
    expect(find.text('DeepSeek'), findsNothing);
    expect(find.text('gte-rerank-v2'), findsNothing);
    expect(find.text('text-embedding-v4'), findsOneWidget);
    await tester.tap(find.text('添加模型'));
    await tester.pumpAndSettle();
    expect(fixture.requests.last.$2['type'], 'Embedding');
    expect(find.text('向量维度'), findsOneWidget);
    expect(find.text('上下文长度'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('model-provider')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('阿里云 DashScope').last);
    await tester.pumpAndSettle();
    expect(find.text('向量专用字段'), findsOneWidget);
    expect(find.text('重排专用字段'), findsNothing);
    await tester.ensureVisible(find.text('厂商模型'));
    await tester.tap(find.byKey(const ValueKey('model-preset')));
    await tester.pumpAndSettle();
    expect(find.text('不应显示的对话模型'), findsNothing);
    await tester.tap(find.text('通义向量').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('model-key')));
    await tester.enterText(find.byKey(const ValueKey('model-key')), 'user-key');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(fixture.saved?['type'], 'Embedding');
    expect(
      fixture.saved?['parameters']['embedding_parameters']['dimension'],
      1024,
    );
    expect(fixture.saved?['parameters'].containsKey('context_window'), isFalse);
    expect(
      (await SharedPreferences.getInstance()).getString('ai_internal.model'),
      'existing-chat',
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'rerank form hides vectors and chat fields, preserves a rejected draft',
      (tester) async {
    final fixture = ModelApiFixture()..rejectSave = true;
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture, width: 320, dark: true, scale: 1.3);
    await tester.ensureVisible(find.text('ReRank (1)'));
    await tester.tap(find.text('ReRank (1)'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('添加模型'));
    await tester.tap(find.text('添加模型'));
    await tester.pumpAndSettle();
    expect(find.text('向量维度'), findsNothing);
    expect(find.text('上下文长度'), findsNothing);
    expect(find.text('MAX tokens'), findsNothing);
    expect(find.text('接口协议'), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('model-url')));
    await tester.enterText(
      find.byKey(const ValueKey('model-url')),
      'https://rerank.example/v1',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('model-key')));
    await tester.enterText(
      find.byKey(const ValueKey('model-key')),
      'rerank-key',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('model-name')));
    await tester.enterText(
      find.byKey(const ValueKey('model-name')),
      'my-reranker',
    );
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('配置冲突'), findsOneWidget);
    expect(find.text('my-reranker'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'knowledge base usage sends real model ids, never a conversation credential',
      (tester) async {
    final fixture = ModelApiFixture();
    addTearDown(fixture.service.close);
    final models = await fixture.service.list();
    await tester.pumpWidget(
      AppFlowyTheme(
        data: AppFlowyDefaultTheme().light(),
        child: MaterialApp(
          home: Scaffold(
            body: KnowledgeModelBindings(
              service: fixture.service,
              models: models,
              onBack: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const ValueKey('binding-embedding_model_id')),
          )
          .onChanged,
      isNull,
    );
    final rerank =
        find.widgetWithText(DropdownButtonFormField<String>, '不使用').first;
    await tester.ensureVisible(rerank);
    await tester.tap(rerank);
    await tester.pumpAndSettle();
    await tester.tap(find.text('gte-rerank-v2').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('保存使用设置'));
    await tester.tap(find.text('保存使用设置'));
    await tester.pumpAndSettle();
    expect(fixture.bound?['rerank_model_id'], 'rank');
    expect(fixture.bound?['embedding_model_id'], 'embed');
    expect(
      fixture.requests.lastWhere((r) => r.$1 == 'model_bind').$2['base_id'],
      ModelApiFixture.base,
    );
    expect(fixture.bound!.containsKey('api_key'), isFalse);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'chat limits reach WeKnora model facts without embedding parameters',
      (tester) async {
    final fixture = ModelApiFixture();
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture);
    await tester.tap(find.text('添加模型'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('model-url')),
      'https://chat.example/v1',
    );

    await tester.ensureVisible(find.byKey(const ValueKey('model-name')));
    await tester.enterText(find.byKey(const ValueKey('model-name')), 'my-chat');
    await tester.ensureVisible(find.byKey(const ValueKey('model-key')));
    await tester.enterText(find.byKey(const ValueKey('model-key')), 'user-key');
    expect(find.text('向量维度'), findsNothing);
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final params = fixture.saved!['parameters'] as Map;
    expect(fixture.saved!['type'], 'KnowledgeQA');
    expect(params['api_key'], 'user-key');
    expect(params['context_window'], 128000);
    expect(params['max_output_tokens'], 8192);
    expect(params['spec']['api'], 'openai-completions');
    expect(params['spec']['reasoning'], isTrue);
    expect(params.containsKey('embedding_parameters'), isFalse);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'temperature card stays local and is never written to model parameters',
      (tester) async {
    final fixture = ModelApiFixture();
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture);
    await tester.tap(find.text('添加模型'));
    await tester.pumpAndSettle();
    final slider = find.byKey(const ValueKey('model-temperature-slider'));
    expect(find.text('1.3 温度'), findsOneWidget);
    await tester.ensureVisible(slider);
    tester.widget<Slider>(slider).onChanged!(1.8);
    await tester.pumpAndSettle();
    expect(find.text('1.8 温度'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('model-url')),
      'https://chat.example/v1',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('model-name')));
    await tester.enterText(find.byKey(const ValueKey('model-name')), 'my-chat');
    await tester.ensureVisible(find.byKey(const ValueKey('model-key')));
    await tester.enterText(find.byKey(const ValueKey('model-key')), 'user-key');
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final params = fixture.saved!['parameters'] as Map;
    expect(params.containsKey('temperature'), isFalse);
    expect((params['spec'] as Map).containsKey('temperature'), isFalse);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'custom model edit icon saves the same id and delete icon removes the saved model',
      (tester) async {
    final fixture = ModelApiFixture()
      ..additionalModels = [
        {
          'id': 'editable-chat',
          'name': 'my-chat',
          'display_name': '我的模型',
          'type': 'KnowledgeQA',
          'source': 'remote',
          'is_builtin': false,
          'can_edit': true,
          'status': 'active',
          'parameters': {
            'provider': 'generic',
            'base_url': 'https://custom.example/v1',
          },
        },
      ];
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture, width: 960);
    final card = find.byKey(const ValueKey('model-card-editable-chat'));
    expect(
      find.descendant(of: card, matching: find.byType(InkWell)),
      findsNWidgets(3),
    );
    final requests = fixture.requests.length;
    await tester.tapAt(tester.getTopLeft(card) + const Offset(12, 40));
    await tester.pumpAndSettle();
    expect(find.text('编辑模型'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(fixture.requests.length, requests);
    await tester
        .tap(find.descendant(of: card, matching: find.byTooltip('编辑模型')));
    await tester.pumpAndSettle();
    expect(find.text('编辑模型'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('model-name')));
    await tester.enterText(
      find.byKey(const ValueKey('model-name')),
      'my-updated-chat',
    );
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final save = fixture.requests.lastWhere((r) => r.$1 == 'model_save').$2;
    expect(save['id'], 'editable-chat');
    expect(save['model']['name'], 'my-updated-chat');
    expect(save['model']['parameters'].containsKey('api_key'), isFalse);
    expect(find.text('编辑模型'), findsNothing);
    await tester.ensureVisible(
      find.descendant(of: card, matching: find.byTooltip('删除模型')),
    );
    await tester
        .tap(find.descendant(of: card, matching: find.byTooltip('删除模型')));
    await tester.pumpAndSettle();
    expect(fixture.deleted, isEmpty);
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(fixture.deleted, ['editable-chat']);
    expect(card, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'card actions edit, cancel deletion and delete after confirmation',
      (tester) async {
    final fixture = ModelApiFixture();
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture, width: 1254);
    final card = find.byKey(const ValueKey('model-card-rank'));
    expect(
      tester.getTopLeft(find.text('添加模型')).dy,
      lessThan(tester.getTopLeft(find.text('全部 (3)')).dy),
    );
    await tester.tap(
      find.descendant(
        of: card,
        matching: find
            .byWidgetPredicate((w) => w is IconButton && w.tooltip == '编辑模型'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('编辑模型'), findsOneWidget);
    expect(find.text('gte-rerank-v2'), findsOneWidget);
    await tester.ensureVisible(find.text('取消'));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除模型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(fixture.deleted, isEmpty);
    await tester.tap(find.byTooltip('删除模型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(fixture.deleted, ['rank']);
    expect(
      fixture.requests.lastWhere((r) => r.$1 == 'model_delete').$2,
      {'workspace_id': ModelApiFixture.workspace, 'id': 'rank'},
    );
    expect(card, findsNothing);
    expect(find.text('全部 (2)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('rejected deletion keeps the model and read-only hides actions',
      (tester) async {
    final fixture = ModelApiFixture()..rejectDelete = true;
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture, width: 320, dark: true, scale: 1.3);
    await tester.ensureVisible(find.byTooltip('删除模型'));
    await tester.tap(find.byTooltip('删除模型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(fixture.deleted, isEmpty);
    expect(find.byKey(const ValueKey('model-card-rank')), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    final readonly = ModelApiFixture()..canManage = false;
    addTearDown(readonly.service.close);
    await pumpModelManager(tester, readonly, width: 320);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == '编辑模型',
            ),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == '删除模型',
            ),
          )
          .onPressed,
      isNull,
    );
    expect(find.text('添加模型'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'members manage personal chat models without workspace permissions',
      (tester) async {
    final fixture = ModelApiFixture()
      ..canManage = false
      ..canManageChat = true
      ..customModels = [
        {
          'id': 'custom:mine',
          'name': 'my-reasoner',
          'type': 'KnowledgeQA',
          'can_edit': true,
          'parameters': {'provider': 'generic'},
        },
      ];
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture);
    expect(find.text('仅自己使用'), findsOneWidget);
    final testButton = find.byTooltip('测试连通性').last;
    await tester.ensureVisible(testButton);
    await tester.tap(testButton);
    await tester.pumpAndSettle();
    expect(fixture.requests.last.$1, 'shared_test');
    expect(fixture.requests.last.$2, {'id': 'mine'});
    await tester.tap(find.text('添加模型'));
    await tester.pumpAndSettle();
    expect(fixture.requests.last.$2['type'], 'KnowledgeQA');
    expect(find.text('这个模型只供你在私有对话中使用。'), findsOneWidget);
    expect(find.text('共享给此工作区的协作对话'), findsNothing);
  });

  testWidgets(
      'settings show the shared model and creator without other users configuration actions',
      (tester) async {
    final fixture = ModelApiFixture()
      ..canManage = false
      ..canManageChat = true
      ..customModels = [
        {
          'id': 'custom:mine',
          'name': 'my-reasoner',
          'type': 'KnowledgeQA',
          'can_edit': true,
        },
      ]
      ..sharedModels = [
        {
          'id': 'custom:owner-shared',
          'name': 'deepseek-flash',
          'display_name': 'deepseek-flash-我的',
          'type': 'KnowledgeQA',
          'can_edit': false,
          'show_creator': true,
          'creator_name': '工作区主人',
          'share_with_workspace': true,
          'workspace_id': ModelApiFixture.workspace,
        },
      ];
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture);
    final card = find.byKey(const ValueKey('model-card-custom:owner-shared'));
    expect(
      find.descendant(of: card, matching: find.text('deepseek-flash-我的')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('创建人：工作区主人')),
      findsOneWidget,
    );
    for (final action in ['编辑模型', '测试连通性', '删除模型']) {
      expect(
        find.descendant(of: card, matching: find.byTooltip(action)),
        findsNothing,
      );
    }
    final ownCard = find.byKey(const ValueKey('model-card-custom:mine'));
    expect(
      tester
          .widget<IconButton>(
            find.descendant(
              of: ownCard,
              matching: find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == '编辑模型',
              ),
            ),
          )
          .onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);

    fixture.sharedModels = [];
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpModelManager(tester, fixture);
    expect(card, findsNothing);
    expect(ownCard, findsOneWidget);
  });

  testWidgets('owner sees a shared personal model only once and can edit it',
      (tester) async {
    final model = <String, dynamic>{
      'id': 'custom:owner-shared',
      'name': 'deepseek-flash',
      'type': 'KnowledgeQA',
      'can_edit': true,
      'share_with_workspace': true,
      'workspace_id': ModelApiFixture.workspace,
    };
    final fixture = ModelApiFixture()
      ..canShareChat = true
      ..customModels = [model]
      ..sharedModels = [
        {...model, 'can_edit': false},
      ];
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture);
    final card = find.byKey(const ValueKey('model-card-custom:owner-shared'));
    expect(card, findsOneWidget);
    expect(
      find.text('已共享给当前工作区'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<IconButton>(
            find.descendant(
              of: card,
              matching: find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == '编辑模型',
              ),
            ),
          )
          .onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('owners opt into sharing when saving a chat model',
      (tester) async {
    final fixture = ModelApiFixture()..canShareChat = true;
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture);
    await tester.tap(find.text('添加模型'));
    await tester.pumpAndSettle();
    final share = find.widgetWithText(ListTile, '共享给此工作区的协作对话');
    final toggle = find.descendant(
      of: share,
      matching: find.byType(CupertinoSwitch),
    );
    expect(tester.widget<CupertinoSwitch>(toggle).value, isFalse);
    await tester.tap(share);
    await tester.pumpAndSettle();
    for (final field in {
      'model-url': 'https://model.example/v1',
      'model-name': 'workspace-reasoner',
      'model-key': 'workspace-key',
    }.entries) {
      final input = find.byKey(ValueKey(field.key));
      await tester.ensureVisible(input);
      await tester.enterText(input, field.value);
    }
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(fixture.saved?['share_with_workspace'], isTrue);
  });

  testWidgets(
      'model settings use the workspace catalog without a local import step',
      (tester) async {
    const config = AiProviderConfig(
      baseUrl: 'https://legacy.example/v1',
      modelName: 'legacy-model',
      apiKey: 'private-key',
    );
    const storage = AiProviderConfigStorage();
    await storage.save(config);
    final fixture = ModelApiFixture();
    addTearDown(fixture.service.close);
    await pumpModelManager(tester, fixture);
    expect(find.text('导入本机问AI模型'), findsNothing);
    expect(find.text('添加模型'), findsOneWidget);
    expect(fixture.saved, isNull);
    expect((await storage.load()).apiKey, config.apiKey);
    expect(
      (await fixture.internalService.legacyProfiles()).single.modelName,
      config.modelName,
    );
  });
}
