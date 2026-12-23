part of 'mcp_expansion_backend_test.dart';

void _billingBackendRegression(String Function() workspace) {
  test('billing separates account limits, legacy credits and owner calls', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final account = AgentCloudAccount(
      baseUrl: 'http://${server.address.address}:${server.port}',
      accessToken: 'billing-test',
      userId: '7',
    );
    final tools = McpTools(
      endpoint: account.baseUrl,
      version: 'test',
      isToolAllowed: (_) => true,
      cloudAccount: () async => account,
    );
    const plan = {'plan_code': 'profersor'};
    var missing = false;
    server.listen((request) async {
      expect(request.headers.value('authorization'), 'Bearer billing-test');
      final uri = request.uri;
      request.response.headers.contentType = ContentType.json;
      final Object payload;
      switch (uri.path) {
        case '/api/subscription/current':
          payload = {
            'code': 0,
            'data': {
              'subscription': missing ? {} : {...plan, 'status': 'active'},
              'plan_details': plan,
            },
          };
        case '/api/subscription/plans':
          payload = {'code': 0, 'data': [plan]};
        case '/api/subscription/usage':
          payload = {
            'code': 0,
            'data': {
              'subscription_limits': {'ai_chat_count_per_month': 1200},
            },
          };
        case '/api/ai/agent/usage':
          expect(uri.queryParameters['workspace_id'], workspace());
          payload = uri.queryParameters['model'] == 'test+model'
              ? {'unit': 'AI_CALLS', 'remaining': 14}
              : {'unit': 'USD', 'remaining': 0.763, 'credits': 76};
        case '/api/ai/agent/models':
          payload = {'data': [{'id': 'test+model'}]};
        case final path when path == '/api/ai/agent/custom-models/${workspace()}':
          payload = {'models': [{'id': 'custom:1', ...plan}]};
        default:
          request.response.statusCode = 404;
          payload = {};
      }
      request.response.write(jsonEncode(payload));
      await request.response.close();
    });

    Future<Map<String, dynamic>> invoke(
      String name,
      Map<String, dynamic> args, {
      bool error = false,
    }) async {
      final result = await tools.executeTool(name, {
        'workspace_id': workspace(),
        ...args,
      });
      final text = (result.content.single as TextContent).text;
      expect(result.isError, error, reason: text);
      return jsonDecode(text) as Map<String, dynamic>;
    }

    const current = {'action': 'get_subscription', 'operation': 'current'};
    final subscription = await invoke('billing_records', current);
    final plans = await invoke('billing_records', {...current, 'operation': 'plans'});
    final models = await invoke('ai_models', {'action': 'list_ai_models'});
    for (final value in [
      subscription['data']['subscription'],
      subscription['data']['plan_details'],
      plans['data'].single,
      models['custom'].single,
    ]) {
      expect(value['plan_code'], 'profersor');
      expect(value['plan_display_name'], contains('专业版'));
    }
    missing = true;
    final empty = await invoke('billing_records', current, error: true);
    expect(empty['error']['code'], 'read_failed');
    final usage = await invoke('billing_records', {
      'action': 'get_billing_records',
      'kind': 'usage',
    });
    expect(usage['quota_source'], 'account_subscription');
    expect(usage['data']['subscription_limits']['ai_chat_count_per_month'], 1200);
    final balance = await invoke('get_ai_usage', {});
    expect(balance['quota_source'], 'legacy_gateway');
    expect(balance['credits'], 76);
    final calls = await invoke('get_ai_usage', {'model_id': 'test+model'});
    expect(calls['quota_source'], 'workspace_owner_ai_calls');
    expect(calls['remaining'], 14);
    final ignored = await invoke(
      'get_ai_usage',
      {'model_id': 'legacy-ignored'},
      error: true,
    );
    expect(ignored['error']['code'], 'read_failed');
  });
}
