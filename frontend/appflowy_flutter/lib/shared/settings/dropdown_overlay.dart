import 'package:flutter/material.dart';

// A null pressed color falls back to the Material primary color, even with NoSplash.
const dropdownOverlay = WidgetStateProperty<Color?>.fromMap({
  WidgetState.pressed: Colors.transparent,
  WidgetState.focused: Color(0x40808080),
  WidgetState.hovered: Color(0x20808080),
});

Duration _dropdownDuration(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150);

extension DropdownTriggerStyle on ButtonStyle {
  ButtonStyle dropdownTrigger(bool open, {Color? hoverColor}) => copyWith(
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        backgroundBuilder: (context, states, child) {
          // Opening the menu releases the hover, even while the pointer is still.
          final hovered = !open &&
              !states.contains(WidgetState.disabled) &&
              states.contains(WidgetState.hovered);
          final tint = hoverColor ?? const Color(0x20808080);
          return AnimatedContainer(
            duration: _dropdownDuration(context),
            curve: Curves.easeOutCubic,
            decoration: ShapeDecoration(
              color: hovered ? tint : tint.withAlpha(0),
              shape: shape?.resolve(states) ??
                  const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(4)),
                  ),
            ),
            child: child,
          );
        },
      );
}

class DropdownArrow extends StatelessWidget {
  const DropdownArrow({super.key, required this.open, required this.child});

  final bool open;
  final Icon child;

  @override
  Widget build(BuildContext context) {
    final focused = !open && Focus.of(context).hasPrimaryFocus;
    final duration = _dropdownDuration(context);
    return AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      foregroundDecoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: focused ? const Color(0xFF888888) : Colors.transparent,
            width: 2,
          ),
        ),
      ),
      child: AnimatedRotation(
        turns: open ? .5 : 0,
        duration: duration,
        curve: Curves.easeOutCubic,
        child: child,
      ),
    );
  }
}

InputDecoration dropdownDecoration(
  BuildContext context,
  String label, {
  bool outlined = false,
}) {
  final ink = Theme.of(context).colorScheme.onSurface;
  final border =
      outlined ? const OutlineInputBorder() : const UnderlineInputBorder();
  return InputDecoration(
    labelText: label,
    isDense: outlined,
    floatingLabelStyle: TextStyle(color: ink),
    border: border,
    focusedBorder: border.copyWith(
      borderSide: BorderSide(color: ink.withValues(alpha: .55)),
    ),
  );
}
