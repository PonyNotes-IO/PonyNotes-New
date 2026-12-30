import 'package:flutter/material.dart';

// A null pressed color falls back to the Material primary color, even with NoSplash.
const dropdownOverlay = WidgetStateProperty<Color?>.fromMap({
  WidgetState.pressed: Colors.transparent,
  WidgetState.focused: Color(0x40808080),
  WidgetState.hovered: Color(0x20808080),
});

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
