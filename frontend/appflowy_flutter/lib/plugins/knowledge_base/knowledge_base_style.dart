import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

class KnowledgeBaseStyle {
  KnowledgeBaseStyle.of(BuildContext context)
      : _theme = AppFlowyTheme.of(context),
        isDark = Theme.of(context).brightness == Brightness.dark;

  final AppFlowyThemeData _theme;
  final bool isDark;

  static const settingsDropdownHeight = 40.0;
  static const orange = Color(0xFFFF3800);
  Color get accent => orange;
  Color get primary =>
      isDark ? _theme.textColorScheme.primary : const Color(0xFF333333);
  Color get secondary =>
      isDark ? _theme.textColorScheme.secondary : const Color(0xFF666666);
  Color get sectionText =>
      isDark ? _theme.textColorScheme.secondary : const Color(0xFF777777);
  Color get muted =>
      isDark ? _theme.textColorScheme.tertiary : const Color(0xFF999999);
  Color get surface =>
      isDark ? _theme.surfaceColorScheme.layer01 : Colors.white;
  Color get dialogSurface =>
      isDark ? AppFlowyPrimitiveTokens.neutralBlack19 : surface;
  Color get controlFill => isDark ? AppFlowyPrimitiveTokens.neutral900 : fill;
  Color get controlHighlight =>
      isDark ? AppFlowyPrimitiveTokens.neutralBlack31 : fill;
  Color get controlBorder =>
      isDark ? AppFlowyPrimitiveTokens.neutralBlack31 : border;
  Color get fill =>
      isDark ? _theme.fillColorScheme.contentVisible : const Color(0xFFF4F3F3);
  Color get border =>
      isDark ? _theme.borderColorScheme.primary : const Color(0xFFE9E9E9);
  BorderRadius get menuBorderRadius =>
      BorderRadius.circular(_theme.borderRadius.l);
  Color get menuBackground => _theme.surfaceColorScheme.primary;

  TextStyle get title => _text(18, 25, primary);
  TextStyle get body => _text(16, 22, primary);
  TextStyle get readingBody => _text(16, 28, primary);
  TextStyle get label => _text(14, 20, sectionText);
  TextStyle get caption => _text(12, 17, muted);

  TextStyle _text(double size, double lineHeight, Color color) => TextStyle(
        fontSize: size,
        height: lineHeight / size,
        fontWeight: FontWeight.w400,
        color: color,
      );
}
