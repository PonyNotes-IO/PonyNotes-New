import 'package:appflowy/core/helpers/target_platform.dart';
import 'package:flowy_infra/size.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

const roundedDropdownOptionMinHeight = 40.0;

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
    items: roundOptions ? _roundedItems(items, theme, pressedColor) : items,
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
    items: roundOptions ? _roundedItems(items, theme, pressedColor) : items,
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
            highlightColor: pressedColor == null ? null : Colors.transparent,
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
  Color? pressedColor,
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
              pressedColor: pressedColor,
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
    required this.pressedColor,
    required this.child,
  });

  final AlignmentGeometry alignment;
  final Color hoverColor;
  final Color focusColor;
  final Color? pressedColor;
  final Widget child;

  @override
  State<_RoundedDropdownOption> createState() => _RoundedDropdownOptionState();
}

class _RoundedDropdownOptionState extends State<_RoundedDropdownOption> {
  static const _verticalInset = 3.0;

  bool _hovered = false;
  bool _pressed = false;

  void _endPress(PointerEvent event) {
    if (_pressed) setState(() => _pressed = false);
  }

  @override
  Widget build(BuildContext context) {
    final focused = Focus.maybeOf(context)?.hasFocus ?? false;
    final focus = focused ? widget.focusColor : Colors.transparent;
    final hover = _hovered ? Color.alphaBlend(widget.hoverColor, focus) : focus;
    final color = _pressed ? widget.pressedColor ?? hover : hover;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: widget.pressedColor == null
            ? null
            : (event) {
                if (event.buttons == kPrimaryButton) {
                  setState(() => _pressed = true);
                }
              },
        onPointerUp: _endPress,
        onPointerCancel: _endPress,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              top: _verticalInset,
              bottom: _verticalInset,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: Corners.s8Border,
                ),
              ),
            ),
            Container(
              alignment: widget.alignment,
              // Form fields allow variable row heights. Reserve space inside
              // the painted option even when its label is only one line.
              constraints: const BoxConstraints(
                minHeight: roundedDropdownOptionMinHeight + 2 * _verticalInset,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: widget.child,
            ),
          ],
        ),
      ),
    );
  }
}
