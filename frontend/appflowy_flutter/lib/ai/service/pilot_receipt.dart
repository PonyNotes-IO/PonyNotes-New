import 'dart:convert';

import 'package:flutter/foundation.dart';

bool get pilotDesktop =>
    !kIsWeb &&
    const {
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }.contains(defaultTargetPlatform);

/// Only an invalidation counter is shared. Balances are fetched for the active account.
final pilotBalanceRevision = ValueNotifier<int>(0);

String? pilotReceiptLabel(Map<dynamic, dynamic> bill) {
  switch (bill['status']) {
    case 'PENDING_USAGE':
    case 'RESERVED':
      return '积分结算中';
    case 'RELEASED':
      return '本次未扣积分';
    case 'SETTLED':
      final credits = bill['credits'];
      if (credits is String && RegExp(r'^\d+\.\d{2}$').hasMatch(credits)) {
        return '本次消耗 $credits 测试积分';
      }
  }
  return null;
}

String? acceptPilotReceipt(String event) {
  try {
    final bill = jsonDecode(event);
    if (bill is! Map || bill['request_id'] is! String) return null;
    final label = pilotReceiptLabel(bill);
    if (label != null) pilotBalanceRevision.value++;
    return label;
  } on FormatException {
    return null;
  }
}

bool pilotCovers(Map<String, dynamic> data, String? model) {
  if (!pilotDesktop || data['mode'] != 'CREDITS' || data['self_paid'] != true) {
    return false;
  }
  final id = switch (model) {
    'deepseek' || 'Auto' || 'DeepSeek' || null => 'deepseek-chat',
    'qwen3vlplus' || '通义千问' => 'qwen3-vl-plus',
    'doubao-pro' || '豆包' => 'doubao',
    _ => model,
  };
  return (data['offers'] as List? ?? [])
      .whereType<Map>()
      .any((o) => o['model'] == id);
}
