import 'package:appflowy/core/helpers/target_platform.dart';
import 'package:flowy_infra/size.dart';
import 'package:flutter/material.dart';

Widget roundedDropdownButton<T>({
  required BuildContext context,
  required T? value,
  required List<DropdownMenuItem<T>> items,
  required ValueChanged<T?>? onChanged,
  bool isExpanded = false,
  Widget? hint,
  Widget? icon,
  Widget? underline,
  TextStyle? style,
  BorderRadius? borderRadius,
  Color? dropdownColor,
  EdgeInsetsGeometry? padding,
  Color? pressedColor,
}) {
  final theme = Theme.of(context);
  final roundOptions = theme.platform.isDesktop;
  final button = DropdownButton<T>(
    value: value,
    items: roundOptions ? _roundedItems(items, theme) : items,
    selectedItemBuilder: roundOptions ? (_) => items : null,
    onChanged: onChanged,
    isExpanded: isExpanded,
    hint: hint,
    icon: icon,
    underline: underline,
    style: style,
    borderRadius: borderRadius,
    dropdownColor: dropdownColor,
    padding: padding,
  );
  return roundOptions
      ? _DropdownPopupTheme(pressedColor: pressedColor, child: button)
      : button;
}

Widget roundedDropdownFormField<T>({
  required BuildContext context,
  required List<DropdownMenuItem<T>> items,
  required ValueChanged<T?>? onChanged,
  required InputDecoration decoration,
  T? initialValue,
  Key? key,
  bool isExpanded = false,
  Widget? hint,
  Widget? icon,
  Color? iconEnabledColor,
  TextStyle? style,
  BorderRadius? borderRadius,
  Color? dropdownColor,
  double? menuMaxHeight,
  int elevation = 8,
  FormFieldValidator<T>? validator,
  Color? pressedColor,
}) {
  final theme = Theme.of(context);
  final roundOptions = theme.platform.isDesktop;
  final field = DropdownButtonFormField<T>(
    key: key,
    initialValue: initialValue,
    items: roundOptions ? _roundedItems(items, theme) : items,
    selectedItemBuilder: roundOptions ? (_) => items : null,
    onChanged: onChanged,
    decoration: decoration,
    isExpanded: isExpanded,
    hint: hint,
    icon: icon,
    iconEnabledColor: iconEnabledColor,
    style: style,
    borderRadius: borderRadius,
    dropdownColor: dropdownColor,
    menuMaxHeight: menuMaxHeight,
    elevation: elevation,
    validator: validator,
  );
  return roundOptions
      ? _DropdownPopupTheme(pressedColor: pressedColor, child: field)
      : field;
}

class _DropdownPopupTheme extends InheritedTheme {
  const _DropdownPopupTheme({this.pressedColor, required super.child});

  final Color? pressedColor;

  // DropdownButton captures inherited themes for its popup. Only that route
  // needs transparent ink colors because each option paints its own feedback.
  @override
  Widget wrap(BuildContext context, Widget child) => Builder(
        builder: (context) => Theme(
          data: Theme.of(context).copyWith(
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
            highlightColor: pressedColor,
            splashFactory: pressedColor == null ? null : NoSplash.splashFactory,
          ),
          child: child,
        ),
      );

  @override
  bool updateShouldNotify(_DropdownPopupTheme oldWidget) =>
      oldWidget.pressedColor != pressedColor;
}

List<DropdownMenuItem<T>> _roundedItems<T>(
  List<DropdownMenuItem<T>> items,
  ThemeData theme,
) =>
    [
      for (final item in items)
        if (item.enabled)
          DropdownMenuItem<T>(
            key: item.key,
            value: item.value,
            onTap: item.onTap,
            alignment: item.alignment,
            child: _RoundedDropdownOption(
              alignment: item.alignment,
              hoverColor: theme.hoverColor,
              focusColor: theme.focusColor,
              child: item.child,
            ),
          )
        else
          item,
    ];

class _RoundedDropdownOption extends StatefulWidget {
  const _RoundedDropdownOption({
    required this.alignment,
    required this.hoverColor,
    required this.focusColor,
    required this.child,
  });

  final AlignmentGeometry alignment;
  final Color hoverColor;
  final Color focusColor;
  final Widget child;

  @override
  State<_RoundedDropdownOption> createState() => _RoundedDropdownOptionState();
}

class _RoundedDropdownOptionState extends State<_RoundedDropdownOption> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final focused = Focus.maybeOf(context)?.hasFocus ?? false;
    final focus = focused ? widget.focusColor : Colors.transparent;
    final color = _hovered ? Color.alphaBlend(widget.hoverColor, focus) : focus;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            top: 3,
            bottom: 3,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                borderRadius: Corners.s8Border,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Align(alignment: widget.alignment, child: widget.child),
          ),
        ],
      ),
    );
  }
}
