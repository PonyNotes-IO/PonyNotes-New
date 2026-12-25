import 'dart:convert';
import 'package:appflowy/features/agent/application/agent_error.dart';
import 'package:appflowy/ai/widgets/pilot_balance.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:appflowy/ai/service/pilot_receipt.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.windows);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('only an explicit release ends a failed attempt', () {
    expect(
        () => checkAgentResponse(409, '{"code":"AI_REQUEST_RELEASED"}'),
        throwsA(isA<AgentRequestError>()
            .having((e) => e.code, 'code', 'AI_REQUEST_RELEASED')));
    expect(
        () => checkAgentResponse(502, 'timeout'),
        throwsA(
            isA<AgentRequestError>().having((e) => e.code, 'code', isNull)));
  });
  testWidgets('balance opens a ledger and refreshes after settlement',
      (tester) async {
    var amount = '30.00';
    final api = AgentInternalService(
      account: () async => const AgentCloudAccount(
          baseUrl: 'https://example.invalid', accessToken: 'test', userId: '1'),
      client: MockClient((request) async {
        final data = request.url.path.endsWith('balance')
            ? {
                'available': amount,
                'frozen': '0.00',
                'mode': 'CREDITS',
                'self_paid': true,
                'offers': [
                  {
                    'model': 'deepseek-chat',
                    'input': '2',
                    'cached': '0.4',
                    'output': '6',
                    'markup': '1.5'
                  }
                ]
              }
            : {
                'items': [
                  {
                    'kind': 'HOLD',
                    'status': 'SETTLED',
                    'total': '0.38',
                    'usage': {'input': 4000, 'cached': 1000, 'output': 1000}
                  }
                ]
              };
        return http.Response(jsonEncode(data), 200);
      }),
    );
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: PilotBalance(service: api, model: 'DeepSeek'))));
    await tester.pumpAndSettle();
    expect(find.text('30.00 测试积分'), findsOneWidget);
    amount = '29.62';
    pilotBalanceRevision.value++;
    await tester.pumpAndSettle();
    await tester.tap(find.text('29.62 测试积分'));
    await tester.pumpAndSettle();
    expect(find.text('本次消耗 0.38 测试积分'), findsOneWidget);
    expect(
        find.textContaining('普通输入 3000 · 缓存 1000 · 输出 1000'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });
  test('only confirmed, self-paid models replace the call counter', () {
    final payload = {
      'mode': 'CREDITS',
      'self_paid': true,
      'offers': [
        {'model': 'deepseek-chat'}
      ],
    };
    expect(pilotCovers(payload, 'DeepSeek'), isTrue);
    expect(pilotCovers(payload, 'doubao'), isFalse);
    expect(pilotCovers({...payload, 'self_paid': false}, 'DeepSeek'), isFalse);
    expect(pilotCovers({'unit': 'USD'}, null), isFalse);
  });
  test('receipt is separate from answer text and preserves decimals', () {
    final previous = pilotBalanceRevision.value;
    expect(acceptPilotReceipt('bad data'), isNull);
    expect(acceptPilotReceipt('{"credits":"0.38"}'), isNull);
    expect(
        acceptPilotReceipt(
            '{"request_id":"a","status":"SETTLED","credits":"0.38"}'),
        '本次消耗 0.38 测试积分');
    expect(pilotBalanceRevision.value, previous + 1);
    expect(pilotReceiptLabel({'status': 'PENDING_USAGE'}), '积分结算中');
    expect(pilotReceiptLabel({'status': 'RELEASED'}), '本次未扣积分');
  });
  test('wallet reads use the login account, workspace, and a separate cursor',
      () async {
    final api = AgentInternalService(
      account: () async => const AgentCloudAccount(
          baseUrl: 'https://example.invalid', accessToken: 'test', userId: '1'),
      client: MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer test');
        expect(request.method, 'GET');
        if (request.url.path.endsWith('balance')) {
          expect(request.url.path, '/api/ai/credits/balance');
          expect(request.url.queryParameters['workspace_id'], 'ws');
          return http.Response(jsonEncode({'available': '29.62'}), 200);
        }
        expect(request.url.path, '/api/ai/credits/ledger');
        expect(request.url.queryParameters['cursor'], '45');
        return http.Response('{"items":[]}', 200);
      }),
    );
    expect((await api.pilotBalance(workspace: 'ws'))['available'], '29.62');
    expect((await api.pilotLedger(cursor: 45))['items'], isEmpty);
  });
}
