import 'package:flutter/foundation.dart';

bool get isNativeWindows =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

// Resolve the synced empty default only at render time on native Windows.
String resolvePlatformFontFamily(String fontFamily) =>
    fontFamily.isEmpty && isNativeWindows ? 'SourceHanSansCN' : fontFamily;

List<String>? get platformFontFamilyFallback => isNativeWindows
    ? const [
        'Microsoft YaHei UI',
        'Microsoft YaHei',
        'Segoe UI',
        'Segoe UI Emoji',
      ]
    : null;
