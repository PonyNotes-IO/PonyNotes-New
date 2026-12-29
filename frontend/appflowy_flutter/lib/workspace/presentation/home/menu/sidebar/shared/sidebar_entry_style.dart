import 'package:appflowy/workspace/presentation/home/menu/view/view_item.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flowy_svg/flowy_svg.dart';
import 'package:flutter/material.dart';

const sidebarSearchTopGap = 6.0;
const sidebarSearchToEntryGroupGap = 0.0;
const sidebarEntryGroupTopGap = 4.0;
const sidebarPrimaryEntryGap = 1.0;

const sidebarEntryPadding = EdgeInsets.symmetric(
  horizontal: 10,
  vertical: 6,
);

const sidebarEntryPaddingNoIcon = EdgeInsets.symmetric(
  horizontal: 2,
  vertical: 6,
);
const sidebarHomeEntryPadding = EdgeInsets.symmetric(
  horizontal: 10,
  vertical: 6,
);
const sidebarEntryIconTextGap = 7.0;

Color sidebarIconColor(BuildContext context, {bool footer = false}) {
  if (Theme.of(context).brightness == Brightness.dark) {
    return footer ? Colors.white : AppFlowyTheme.of(context).iconColorScheme.primary;
  }
  return footer ? const Color(0xFF666666) : const Color(0xFF333333);
}

TextStyle? sidebarFooterTextStyle(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? AFButtonSize.m.buildTextStyle(context).copyWith(color: Colors.white)
        : null;

AFGhostIconBuilder sidebarEntryIcon(
  FlowySvgData icon, {
  bool footer = false,
  Size size = const Size.square(18),
}) {
  return (context, _, __) => FlowySvg(
        icon,
        size: size,
        color: sidebarIconColor(context, footer: footer),
      );
}

AFGhostIconBuilder sidebarArtworkIcon(String asset, {Color? color}) {
  return (context, _, __) {
    final tint = color ??
        (Theme.of(context).brightness == Brightness.dark
            ? sidebarIconColor(context)
            : null);
    return SizedBox.square(
      dimension: 18,
      child: SvgPicture.asset(
        asset,
        colorFilter:
            tint == null ? null : ColorFilter.mode(tint, BlendMode.srcIn),
      ),
    );
  };
}

TextStyle sidebarEntryTextStyle(BuildContext context) {
  return TextStyle(
    color: Theme.of(context).brightness == Brightness.light
        ? const Color(0xFF5F5E5A)
        : const Color(0xFFBCBAB7),
    fontSize: 14,
    fontWeight: FontWeight.w500,
  );
}

TextStyle sidebarTextStyle(BuildContext context) {
  return TextStyle(
    color: Theme.of(context).brightness == Brightness.light
        ? const Color(0xFF91918E)
        : const Color(0xFFBBC3CD),
    fontSize: 12,
    fontWeight: FontWeight.w500,
  );
}

ViewItemStyle sidebarViewItemStyle(BuildContext context) => ViewItemStyle(
  selectedTextColor: Theme.of(context).brightness == Brightness.light
      ? const Color(0xFF5F5E5A)
      : const Color(0xFFFFFFFF),
  selectedBackgroundColor: Theme.of(context).brightness == Brightness.light
      ? Color(0xFFF1F0EF) : const Color(0xFF383838),
  hoverColor: Theme.of(context).brightness == Brightness.light
      ? Color(0xFFF1F0EF) : Color(0xFF2C2C2C),
);