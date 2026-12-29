import 'dart:async';
import 'dart:io';

import 'package:appflowy_backend/log.dart';
import 'package:auto_updater/auto_updater.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flowy_infra/platform_extension.dart' show PlatformInfo;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:ohos_native_bridge/ohos_native_bridge.dart';
import 'package:version/version.dart';

import '../startup.dart';
import '../android_privacy_consent.dart';
import '../../user/application/auth/device_id.dart';

class ApplicationInfo {
  static int androidSDKVersion = -1;
  static String applicationVersion = '';
  static String buildNumber = '';
  static String deviceId = '';
  static String architecture = '';
  static String os = '';

  // macOS major version
  static int? macOSMajorVersion;
  static int? macOSMinorVersion;

  // latest version
  static ValueNotifier<String> latestVersionNotifier = ValueNotifier('');
  // the version number is like 0.9.0
  static String get latestVersion => latestVersionNotifier.value;

  // If the latest version is greater than the current version, it means there is an update available
  static bool get isUpdateAvailable {
    try {
      if (latestVersion.isEmpty) {
        return false;
      }
      return Version.parse(latestVersion) > Version.parse(applicationVersion);
    } catch (e) {
      return false;
    }
  }

  // the latest appcast item
  static AppcastItem? _latestAppcastItem;
  static AppcastItem? get latestAppcastItem => _latestAppcastItem;
  static set latestAppcastItem(AppcastItem? value) {
    _latestAppcastItem = value;

    isCriticalUpdateNotifier.value = value?.criticalUpdate == true;
  }

  // is critical update
  static ValueNotifier<bool> isCriticalUpdateNotifier = ValueNotifier(false);
  static bool get isCriticalUpdate => isCriticalUpdateNotifier.value;
}

class ApplicationInfoTask extends LaunchTask {
  const ApplicationInfoTask();

  static StreamSubscription<String>? _ohosFoldSubscription;

  static void _startOhosFoldListener() {
    if (_ohosFoldSubscription != null) {
      return;
    }
    _ohosFoldSubscription =
        OhosNativeBridge.instance.foldStatusStream.listen(
      (status) => PlatformInfo.setOhosFoldStatus(status),
      onError: (Object e) => Log.warn('ohos fold status stream error: $e'),
    );
  }

  @override
  Future<void> initialize(LaunchContext context) async {
    await super.initialize(context);
    final DeviceInfoPlugin deviceInfoPlugin = DeviceInfoPlugin();

    try {
      final PackageInfo packageInfo = await PackageInfo.fromPlatform();
      ApplicationInfo.applicationVersion = packageInfo.version;
      ApplicationInfo.buildNumber = packageInfo.buildNumber;
    } catch (e) {
      Log.error('Failed to get package info, $e');
      // 如果获取失败，使用默认值
      ApplicationInfo.applicationVersion = '1.0.0';
      ApplicationInfo.buildNumber = '1';
    }

    try {
      if (Platform.isMacOS) {
        final macInfo = await deviceInfoPlugin.macOsInfo;
        ApplicationInfo.macOSMajorVersion = macInfo.majorVersion;
        ApplicationInfo.macOSMinorVersion = macInfo.minorVersion;
      }

      String? architecture;
      String? os;
      try {
        if (Platform.isAndroid) {
          final androidInfo = await AndroidPrivacyConsent.deviceInfo();
          ApplicationInfo.androidSDKVersion = androidInfo['sdkInt'] as int;
          architecture = androidInfo['architecture'] as String?;
          os = 'android';
        } else if (Platform.isIOS) {
          final IosDeviceInfo iosInfo = await deviceInfoPlugin.iosInfo;
          architecture = iosInfo.utsname.machine;
          os = 'ios';
        } else if (Platform.isMacOS) {
          final MacOsDeviceInfo macInfo = await deviceInfoPlugin.macOsInfo;
          architecture = macInfo.arch;
          os = 'macos';
        } else if (Platform.isWindows) {
          await deviceInfoPlugin.windowsInfo;
          // we only support x86_64 on Windows
          architecture = 'x86_64';
          os = 'windows';
        } else if (Platform.isLinux) {
          await deviceInfoPlugin.linuxInfo;
          // we only support x86_64 on Linux
          architecture = 'x86_64';
          os = 'linux';
        } else if (PlatformInfo.isOhos) {
          // 折叠状态变化事件：启动即订阅，持续更新 PlatformInfo 以驱动 UI 切换。
          _startOhosFoldListener();
          // 鸿蒙：device_info_plus 默认 MethodChannel 的 getDeviceInfo 已由
          // ohos_native_bridge 实现，返回包含 os/architecture/model/deviceType/
          // isFoldable/foldStatus 的 map。
          final BaseDeviceInfo info = await deviceInfoPlugin.deviceInfo;
          final data = info.data;
          architecture = (data['architecture'] as String?) ?? 'arm64';
          os = (data['os'] as String?) ?? 'ohos';
          // 采集设备品类与折叠信息，供 PlatformInfo 区分手机/平板/桌面端/折叠屏。
          PlatformInfo.setOhosDeviceInfo(
            deviceType: data['deviceType'] as String?,
            isFoldable: data['isFoldable'] as bool?,
            foldStatus: data['foldStatus'] as String?,
          );
        } else {
          architecture = null;
          os = null;
        }
      } catch (e) {
        Log.error('Failed to get platform version, $e');
      }

      ApplicationInfo.deviceId = await getDeviceId();
      ApplicationInfo.architecture = architecture ?? '';
      ApplicationInfo.os = os ?? '';
    } catch (e) {
      Log.error('Failed to get device info, $e');
      // 如果获取失败，使用默认值
      ApplicationInfo.deviceId = '';
      ApplicationInfo.architecture = '';
      ApplicationInfo.os = '';
    }
  }
}
