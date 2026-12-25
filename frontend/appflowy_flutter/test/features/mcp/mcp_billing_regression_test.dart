import 'dart:convert';

import 'package:appflowy/workspace/application/payment/payment_api.dart';
import 'package:appflowy_backend/protobuf/flowy-error/code.pbenum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('payment history reads the Java list envelope and requested page', () {
    final result = PaymentApi.parsePaymentRecordResponse(
      http.Response.bytes(
        utf8.encode('{"code":200,"data":[{"productName":"月卡","amount":"19.90"}]}'),
        200,
      ),
      3,
      10,
    );
    result.fold((page) {
      expect(page.pageNum, 3);
      expect(page.pageSize, 10);
      expect(page.list.single.productName, '月卡');
      expect(page.list.single.amount, 19.9);
    }, (error) => fail(error.msg));
  });

  test('payment auth failures never expose gateway exceptions', () {
    for (final response in [
      http.Response('private detail', 401),
      http.Response('{"code":403,"msg":"private detail"}', 200),
    ]) {
      PaymentApi.parsePaymentRecordResponse(response, 1, 20).fold(
        (_) => fail('authentication failure must not become an empty page'),
        (error) {
          expect(error.code, ErrorCode.UserUnauthorized);
          expect(error.msg, isNot(contains('private detail')));
          expect(error.msg, isNot(contains('JWT')));
        },
      );
    }
  });

  test('gateway verification failures are not account permission failures', () {
    for (final body in [
      '{"code":500,"msg":"JWT signature does not match locally computed signature. private detail"}',
      '{"code":502,"msg":"private detail"}',
    ]) {
      PaymentApi.parsePaymentRecordResponse(http.Response(body, 200), 1, 20)
          .fold(
        (_) => fail('gateway failure must not become an empty page'),
        (error) {
          expect(error.code, ErrorCode.InvalidAuthConfig);
          expect(error.msg, isNot(contains('private detail')));
          expect(error.msg, isNot(contains('JWT')));
        },
      );
    }
  });

  test('a broken payment response is not an empty account or a login error', () {
    for (final body in ['{"code":500}', '{"code":200}', 'not JSON']) {
      PaymentApi.parsePaymentRecordResponse(http.Response(body, 200), 1, 20)
          .fold(
        (_) => fail('missing records must be reported'),
        (error) => expect(error.code, ErrorCode.Internal),
      );
    }
  });
}
