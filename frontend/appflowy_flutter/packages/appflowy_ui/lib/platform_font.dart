import 'package:flutter/foundation.dart';

// Keep the synced default empty; resolve it to the bundled font at render time.
String resolvePlatformFontFamily(String fontFamily) =>
    fontFamily.isEmpty ? 'SourceHanSansCN' : fontFamily;

List<String>? get platformFontFamilyFallback =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
        ? const [
            'Microsoft YaHei UI',
            'Microsoft YaHei',
            'Segoe UI',
            'Segoe UI Emoji',
          ]
        : null;
