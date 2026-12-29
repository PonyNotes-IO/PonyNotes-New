import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/shared/google_fonts_extension.dart';
import 'package:appflowy/shared/patterns/common_patterns.dart';
import 'package:appflowy/workspace/application/settings/appearance/base_appearance.dart';
import 'package:appflowy_ui/platform_font.dart';
import 'package:easy_localization/easy_localization.dart';

extension FontFamilyExtension on String {
  String parseFontFamilyName() => replaceAll('_regular', '')
      .replaceAllMapped(camelCaseRegex, (m) => ' ${m.group(0)}');

  // display the default font name if the font family name is empty
  //  or using the default font family
  String get fontFamilyDisplayName {
    if (isEmpty || this == defaultFontFamily) {
      return (isNativeWindows
              ? LocaleKeys.settings_appearance_fontFamily_defaultFontWindows
              : LocaleKeys.settings_appearance_fontFamily_defaultFont)
          .tr();
    }
    final chineseName = chineseFontDisplayNames[this];
    if (chineseName != null) return chineseName;
    return parseFontFamilyName();
  }

  // the font display name is not the same as the font family name
  // for example, the display name is "Noto Sans HK"
  // the font family name is "NotoSansHK_Regular"
  String get fontFamilyName => isEmpty || this == defaultFontFamily
      ? resolvePlatformFontFamily(defaultFontFamily)
      : getGoogleFontSafely(this).fontFamily ?? defaultFontFamily;
}
