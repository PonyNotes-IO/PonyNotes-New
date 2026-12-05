import 'package:flutter/services.dart';

/// 鸿蒙本地通知桥接。
///
/// flutter_local_notifications 没有 ohos 原生实现，原生侧在
/// `ohos/entry/src/main/ets/plugins/NotificationBridge.ets` 用
/// Notification Kit 实现了权限申请、即时通知与取消。
class OhosNotificationBridge {
  OhosNotificationBridge._();

  static const MethodChannel _channel =
      MethodChannel('com.xiaomabiji.app.ponynote/notification');

  /// 申请通知授权，返回最终是否已开启。
  static Future<bool> requestEnable() async {
    final result = await _channel.invokeMethod<bool>('requestEnable');
    return result ?? false;
  }

  /// 查询当前是否已开启通知。
  static Future<bool> isEnabled() async {
    final result = await _channel.invokeMethod<bool>('isEnabled');
    return result ?? false;
  }

  /// 立即发布一条通知。
  static Future<bool> show({
    required int id,
    required String title,
    required String body,
  }) async {
    final result = await _channel.invokeMethod<bool>('show', {
      'id': id,
      'title': title,
      'body': body,
    });
    return result ?? false;
  }

  /// 取消指定通知。
  static Future<void> cancel(int id) async {
    await _channel.invokeMethod<bool>('cancel', {'id': id});
  }

  /// 取消全部通知。
  static Future<void> cancelAll() async {
    await _channel.invokeMethod<bool>('cancelAll');
  }
}
