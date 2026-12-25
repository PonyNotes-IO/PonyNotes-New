import 'package:flowy_infra/theme_extension.dart';
import 'package:flowy_infra_ui/style_widget/text.dart';
import 'package:flutter/material.dart';

class DatabaseCardContent extends StatelessWidget {
  const DatabaseCardContent({
    super.key,
    required this.cells,
    this.cover,
    this.padding = const EdgeInsets.all(4),
  });

  final Widget? cover;
  final EdgeInsets padding;
  final List<Widget> cells;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (cover != null) cover!,
          Padding(
            padding: padding,
            child: Column(mainAxisSize: MainAxisSize.min, children: cells),
          ),
        ],
      );
}

BoxDecoration boardCardDecoration(
  BuildContext context, {
  bool focused = false,
}) {
  final theme = Theme.of(context);
  return BoxDecoration(
    color: theme.colorScheme.surface,
    borderRadius: BorderRadius.circular(6),
    border: Border.all(
      color: focused
          ? theme.colorScheme.primary
          : theme.brightness == Brightness.light
              ? const Color(0x1f1f2329)
              : const Color(0xff59647a),
    ),
    boxShadow: const [
      BoxShadow(blurRadius: 4, color: Color(0x051f2329)),
      BoxShadow(blurRadius: 4, spreadRadius: -2, color: Color(0x051f2329)),
    ],
  );
}

BoxDecoration calendarEventDecoration(BuildContext context) {
  final theme = Theme.of(context);
  return BoxDecoration(
    color: theme.colorScheme.surface,
    border: Border.all(
      color: theme.brightness == Brightness.light
          ? const Color(0xffd0d3d6)
          : const Color(0xff59647a),
      width: 0.5,
    ),
    borderRadius: BorderRadius.circular(6),
    boxShadow: const [
      BoxShadow(spreadRadius: -2, color: Color(0x051f2329), blurRadius: 2),
      BoxShadow(color: Color(0x051f2329), blurRadius: 4),
      BoxShadow(spreadRadius: 2, color: Color(0x051f2329), blurRadius: 8),
    ],
  );
}

class DatabaseCalendarDayBadge extends StatelessWidget {
  const DatabaseCalendarDayBadge({
    super.key,
    required this.date,
    required this.inMonth,
    required this.today,
    this.mobile = false,
    required this.monthLabel,
  });

  final DateTime date;
  final bool inMonth;
  final bool today;
  final bool mobile;
  final String monthLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = inMonth
        ? AFThemeExtension.of(context).onBackground
        : theme.disabledColor;
    final size = mobile ? 20.0 : 18.0;
    return SizedBox(
      height: size,
      child: Row(
        mainAxisAlignment:
            mobile ? MainAxisAlignment.center : MainAxisAlignment.end,
        children: [
          if (date.day == 1 && !mobile)
            FlowyText.medium(monthLabel, fontSize: 11, color: color),
          Container(
            decoration: BoxDecoration(
              color: today ? theme.colorScheme.primary : null,
              shape: BoxShape.circle,
            ),
            width: today ? size : null,
            height: today ? size : null,
            child: Center(
              child: FlowyText(
                '${date.day}',
                fontSize: mobile ? 12 : 11,
                color: today ? theme.colorScheme.onPrimary : color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
