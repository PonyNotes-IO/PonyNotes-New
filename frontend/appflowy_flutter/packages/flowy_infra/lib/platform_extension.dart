import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

/// 鸿蒙设备形态。鸿蒙 fork 上 dart:io 的 isAndroid/isIOS/isWindows/... 全为 false
/// （operatingSystem == 'ohos'），因此需要单独的形态判定层。
/// - phone：手机，走移动端 UI（MobileHomeScreen）
/// - tablet：平板，走桌面/大屏 UI（DesktopHomeScreen）
/// - desktop：2in1 / PC，走桌面 UI（DesktopHomeScreen）
enum OhosDeviceForm { phone, tablet, desktop }

/// 鸿蒙折叠屏折叠状态，取值与原生 display.FoldStatus 映射一致。
enum OhosFoldStatus {
  unknown,
  expanded,
  folded,
  halfFolded;

  static OhosFoldStatus parse(String? value) {
    switch (value?.toLowerCase().trim()) {
      case 'expanded':
        return OhosFoldStatus.expanded;
      case 'folded':
        return OhosFoldStatus.folded;
      case 'half_folded':
      case 'halffolded':
        return OhosFoldStatus.halfFolded;
      default:
        return OhosFoldStatus.unknown;
    }
  }
}

/// 应用运行的操作系统类别。统一判断入口，避免各业务处散落 isXXX。
/// 鸿蒙（含华为 HarmonyOS）单独归为 [AppOsType.harmonyos]。
enum AppOsType {
  android,
  ios,
  harmonyos,
  macos,
  windows,
  linux,
  web,
  unknown,
}

class PlatformInfo {
  PlatformInfo._();

  static bool? _isTabletValue;

  static void setIsTablet(bool value) {
    _isTabletValue = value;
  }

  /// 是否为鸿蒙平台。注意鸿蒙上所有 isXXX 都是 false，必须用 operatingSystem 判定。
  static bool get isOhos {
    if (kIsWeb) {
      return false;
    }
    return io.Platform.operatingSystem == 'ohos';
  }

  /// 是否为华为鸿蒙系统，语义化别名，等价于 [isOhos]。
  /// 手机、平板、PC/2in1 三种形态均返回 true，具体形态再用 isOhosPhone 等区分。
  static bool get isHarmonyOS => isOhos;

  /// 统一的系统类型判断。鸿蒙优先于 Android/iOS 判断，避免误判。
  static AppOsType get osType {
    if (kIsWeb) {
      return AppOsType.web;
    }
    if (isOhos) {
      return AppOsType.harmonyos;
    }
    if (io.Platform.isAndroid) {
      return AppOsType.android;
    }
    if (io.Platform.isIOS) {
      return AppOsType.ios;
    }
    if (io.Platform.isMacOS) {
      return AppOsType.macos;
    }
    if (io.Platform.isWindows) {
      return AppOsType.windows;
    }
    if (io.Platform.isLinux) {
      return AppOsType.linux;
    }
    return AppOsType.unknown;
  }

  /// 鸿蒙设备静态品类，由 ApplicationInfoTask 从 device_info 的 deviceType 采集后写入。
  /// 可能值：phone / tablet / 2in1 / pc / default。
  static String? _ohosDeviceType;
  static String? get ohosDeviceType => _ohosDeviceType;

  /// 是否为折叠屏设备（来自 @ohos.display.isFoldable）。
  static bool? _ohosFoldable;
  static bool? get ohosFoldable => _ohosFoldable;

  /// 当前折叠状态（来自 @ohos.display.getFoldStatus 与 foldStatusChange 事件）。
  static OhosFoldStatus _ohosFoldStatus = OhosFoldStatus.unknown;
  static OhosFoldStatus get ohosFoldStatus => _ohosFoldStatus;

  /// 当前鸿蒙有效 UI 形态变化通知（折叠屏展开/合上时驱动 UI 切换）。
  static final ValueNotifier<OhosDeviceForm> ohosFormNotifier =
      ValueNotifier<OhosDeviceForm>(OhosDeviceForm.phone);

  /// 当前有效 UI 形态（动态，会随折叠状态与窗口尺寸重算）。
  static OhosDeviceForm get ohosForm => _ohosForm;

  static void setOhosDeviceType(String? value) {
    setOhosDeviceInfo(deviceType: value);
  }

  /// 一次性写入设备品类与折叠信息，避免启动阶段多次通知产生短暂错误形态。
  static void setOhosDeviceInfo({
    String? deviceType,
    bool? isFoldable,
    String? foldStatus,
  }) {
    var changed = false;
    if (deviceType != null && _ohosDeviceType != deviceType) {
      _ohosDeviceType = deviceType;
      changed = true;
    }
    if (isFoldable != null && _ohosFoldable != isFoldable) {
      _ohosFoldable = isFoldable;
      changed = true;
    }
    if (foldStatus != null) {
      final parsed = OhosFoldStatus.parse(foldStatus);
      if (_ohosFoldStatus != parsed) {
        _ohosFoldStatus = parsed;
        changed = true;
      }
    }
    if (changed) {
      _invalidateOhosFormCache();
    }
  }

  /// 更新折叠状态（折叠事件回调使用）。
  static void setOhosFoldStatus(String? foldStatus) {
    final parsed = OhosFoldStatus.parse(foldStatus);
    if (_ohosFoldStatus == parsed) {
      return;
    }
    _ohosFoldStatus = parsed;
    _invalidateOhosFormCache();
  }

  /// 窗口尺寸变化（折叠/展开、分屏、旋转）时调用，重算兜底形态。
  static void notifyOhosWindowMetricsChanged() {
    _invalidateOhosFormCache();
  }

  static OhosDeviceForm? _cachedOhosForm;

  static void _invalidateOhosFormCache() {
    _cachedOhosForm = null;
    if (!isOhos) {
      return;
    }
    final form = _ohosForm;
    if (ohosFormNotifier.value != form) {
      ohosFormNotifier.value = form;
    }
  }

  /// 解析鸿蒙设备形态与当前 UI 形态：
  /// 1) 折叠屏手机：以 foldStatus 为准（展开→大屏/桌面 UI，折叠/半折叠→手机 UI）；
  ///    折叠状态未知时按窗口最短边兜底。
  /// 2) 平板 / 2in1 / PC：使用桌面 UI。
  /// 3) 普通手机：使用手机 UI。
  /// 4) 未采集到静态品类时按窗口最短边兜底（shortestSide >= 600dp 视为平板）。
  static OhosDeviceForm get _ohosForm {
    if (_cachedOhosForm != null) {
      return _cachedOhosForm!;
    }
    final form = _computeOhosForm();
    _cachedOhosForm = form;
    return form;
  }

  static OhosDeviceForm _computeOhosForm() {
    // 1) 折叠屏优先以 foldStatus 为准：deviceType 对折叠屏是静态 phone，无法表达折叠态。
    if (_ohosFoldable == true) {
      switch (_ohosFoldStatus) {
        case OhosFoldStatus.expanded:
          // 展开态与平板一致，走桌面/大屏 UI。
          return OhosDeviceForm.tablet;
        case OhosFoldStatus.folded:
        case OhosFoldStatus.halfFolded:
          // 合上与半折叠均走手机端 UI。
          return OhosDeviceForm.phone;
        case OhosFoldStatus.unknown:
          return _formByWindowSize();
      }
    }

    // 2) 静态设备品类。
    final dt = _ohosDeviceType?.toLowerCase().trim();
    if (dt == 'tablet') {
      return OhosDeviceForm.tablet;
    }
    if (dt == '2in1' || dt == 'pc' || dt == 'desktop') {
      return OhosDeviceForm.desktop;
    }
    if (dt == 'phone') {
      return OhosDeviceForm.phone;
    }

    // 3) 兜底：按窗口最短边判断。
    return _formByWindowSize();
  }

  static OhosDeviceForm _formByWindowSize() {
    final shortestSideInDp = _shortestSideInDp();
    return (shortestSideInDp != null && shortestSideInDp >= 600)
        ? OhosDeviceForm.tablet
        : OhosDeviceForm.phone;
  }

  static double? _shortestSideInDp() {
    try {
      final views = WidgetsBinding.instance.platformDispatcher.views;
      if (views.isNotEmpty) {
        final view = views.first;
        return view.physicalSize.shortestSide / view.devicePixelRatio;
      }
    } catch (_) {}
    return null;
  }

  static bool get isOhosPhone => isOhos && _ohosForm == OhosDeviceForm.phone;
  static bool get isOhosTablet => isOhos && _ohosForm == OhosDeviceForm.tablet;
  static bool get isOhosDesktop => isOhos && _ohosForm == OhosDeviceForm.desktop;

  /// Android 平台判定。鸿蒙会被 universal_platform 误判为 Android，
  /// 这里显式排除，仅原生 Android 返回 true。
  static bool get isAndroid {
    if (kIsWeb) {
      return false;
    }
    return !isOhos && io.Platform.isAndroid;
  }

  /// iOS 平台判定，语义与 [isAndroid] 保持一致。
  static bool get isIOS {
    if (kIsWeb) {
      return false;
    }
    return !isOhos && io.Platform.isIOS;
  }

  static bool get isMacOS {
    if (kIsWeb) {
      return false;
    }
    return io.Platform.isMacOS;
  }

  static bool get isWindows {
    if (kIsWeb) {
      return false;
    }
    return io.Platform.isWindows;
  }

  static bool get isLinux {
    if (kIsWeb) {
      return false;
    }
    return io.Platform.isLinux;
  }

  static bool get isDesktopOrWeb {
    if (kIsWeb) {
      return true;
    }
    return isDesktop;
  }

  static bool get isDesktop {
    if (kIsWeb) {
      return false;
    }
    if (isOhos) {
      return isOhosDesktop;
    }
    return io.Platform.isWindows || io.Platform.isLinux || io.Platform.isMacOS;
  }

  static bool get isDesktopOrTablet {
    if (kIsWeb) {
      return true;
    }
    if (isOhos) {
      // 鸿蒙平板与桌面都使用大屏（DesktopHomeScreen）布局。
      return isOhosTablet || isOhosDesktop;
    }
    return isDesktop || isTablet;
  }

  static bool get isDesktopOrTabletOrWeb {
    return isDesktopOrTablet;
  }

  static bool get isTablet {
    if (kIsWeb) {
      return false;
    }
    if (isOhos) {
      return isOhosTablet;
    }
    if (_isTabletValue != null) {
      return _isTabletValue!;
    }
    if (io.Platform.isIOS) {
      return _isIOSTablet();
    }
    if (io.Platform.isAndroid) {
      return _isAndroidTablet();
    }
    return false;
  }

  static bool get isMobile {
    if (kIsWeb) {
      return false;
    }
    if (isOhos) {
      // 鸿蒙手机 = 移动端；平板/桌面 = 大屏，不能走移动端路由。
      return isOhosPhone;
    }
    if (_isTabletValue != null) {
      return (io.Platform.isAndroid || io.Platform.isIOS) && !_isTabletValue!;
    }
    if (io.Platform.isAndroid) {
      return !_isAndroidTablet();
    }
    if (io.Platform.isIOS) {
      return !_isIOSTablet();
    }
    return io.Platform.isAndroid || io.Platform.isIOS;
  }

  static bool get isNotMobile {
    if (kIsWeb) {
      return false;
    }
    return !isMobile;
  }

  /// Android or iOS (phone and tablet). Web and desktop return false.
  ///
  /// Uses [defaultTargetPlatform] rather than [io.Platform] so widget tests can
  /// override the platform. Phone sign-in flows that apply to both mobile
  /// platforms should use this instead of an Android-only check.
  static bool get isAndroidOrIOS {
    if (kIsWeb) {
      return false;
    }
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  /// 是否为手机形态的移动平台（Android/iOS 手机 + 鸿蒙手机）。
  /// 平板（含鸿蒙平板、展开态折叠屏）和桌面端返回 false。
  /// 用于登录等需要按手机形态分流的逻辑。
  static bool get isMobilePhone {
    if (kIsWeb) {
      return false;
    }
    if (isOhos) {
      return isOhosPhone;
    }
    return isAndroidOrIOS && !isTablet;
  }

  static bool _isIOSTablet() {
    try {
      final views = WidgetsBinding.instance.platformDispatcher.views;
      if (views.isNotEmpty) {
        final view = views.first;
        final shortestSide = view.physicalSize.shortestSide;
        final devicePixelRatio = view.devicePixelRatio;
        final shortestSideInDp = shortestSide / devicePixelRatio;
        return shortestSideInDp >= 550;
      }
    } catch (_) {
    }
    return false;
  }

  static bool _isAndroidTablet() {
    try {
      final views = WidgetsBinding.instance.platformDispatcher.views;
      if (views.isNotEmpty) {
        final view = views.first;
        final shortestSide = view.physicalSize.shortestSide;
        final devicePixelRatio = view.devicePixelRatio;
        final shortestSideInDp = shortestSide / devicePixelRatio;
        return shortestSideInDp >= 600;
      }
    } catch (_) {
    }
    return false;
  }
}
