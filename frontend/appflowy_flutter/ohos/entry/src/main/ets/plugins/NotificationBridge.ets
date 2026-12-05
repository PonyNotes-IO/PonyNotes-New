import {
  FlutterPlugin,
  FlutterPluginBinding,
  Log,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult,
} from '@ohos/flutter_ohos';
import { notificationManager } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';

const TAG = 'NotificationBridge';
// 与 Dart 侧 OhosNotificationBridge 保持一致
const CHANNEL = 'com.xiaomabiji.app.ponynote/notification';

/**
 * 鸿蒙本地通知桥接。
 *
 * flutter_local_notifications 没有 ohos 实现，这里用 Notification Kit
 * 提供「权限申请 / 即时通知 / 取消」的最小能力。
 */
export default class NotificationBridge implements FlutterPlugin, MethodCallHandler {
  // requestEnableNotification 需要 UIAbilityContext，由 EntryAbility 注入
  private static abilityContext: common.UIAbilityContext | null = null;
  private channel: MethodChannel | null = null;

  static setContext(context: common.UIAbilityContext): void {
    NotificationBridge.abilityContext = context;
  }

  getUniqueClassName(): string {
    return 'NotificationBridge';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), CHANNEL);
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(_binding: FlutterPluginBinding): void {
    if (this.channel != null) {
      this.channel.setMethodCallHandler(null);
      this.channel = null;
    }
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'requestEnable':
        this.requestEnable(result);
        break;
      case 'isEnabled':
        this.isEnabled(result);
        break;
      case 'show':
        this.show(call, result);
        break;
      case 'cancel':
        this.cancel(call, result);
        break;
      case 'cancelAll':
        this.cancelAll(result);
        break;
      default:
        result.notImplemented();
        break;
    }
  }

  private async requestEnable(result: MethodResult): Promise<void> {
    const ctx = NotificationBridge.abilityContext;
    if (ctx == null) {
      Log.e(TAG, 'requestEnable skipped: abilityContext is null');
      result.success(false);
      return;
    }
    try {
      await notificationManager.requestEnableNotification(ctx);
      const enabled = await notificationManager.isNotificationEnabled();
      result.success(enabled);
    } catch (e) {
      const err = e as BusinessError;
      Log.e(TAG, `requestEnable failed: ${err.code} ${err.message}`);
      result.success(false);
    }
  }

  private async isEnabled(result: MethodResult): Promise<void> {
    try {
      result.success(await notificationManager.isNotificationEnabled());
    } catch (e) {
      const err = e as BusinessError;
      Log.e(TAG, `isEnabled failed: ${err.code} ${err.message}`);
      result.success(false);
    }
  }

  private async show(call: MethodCall, result: MethodResult): Promise<void> {
    try {
      const id = call.argument('id') as number;
      const title = call.argument('title') as string;
      const body = call.argument('body') as string;
      const request: notificationManager.NotificationRequest = {
        id: id,
        content: {
          notificationContentType:
            notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: title,
            text: body,
          },
        },
      };
      await notificationManager.publish(request);
      result.success(true);
    } catch (e) {
      const err = e as BusinessError;
      Log.e(TAG, `publish failed: ${err.code} ${err.message}`);
      result.error('publish_failed', err.message, null);
    }
  }

  private async cancel(call: MethodCall, result: MethodResult): Promise<void> {
    try {
      const id = call.argument('id') as number;
      await notificationManager.cancel(id);
      result.success(true);
    } catch (e) {
      const err = e as BusinessError;
      Log.e(TAG, `cancel failed: ${err.code} ${err.message}`);
      result.success(false);
    }
  }

  private async cancelAll(result: MethodResult): Promise<void> {
    try {
      await notificationManager.cancelAll();
      result.success(true);
    } catch (e) {
      const err = e as BusinessError;
      Log.e(TAG, `cancelAll failed: ${err.code} ${err.message}`);
      result.success(false);
    }
  }
}
