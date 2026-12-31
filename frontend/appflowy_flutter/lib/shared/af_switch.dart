import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';

enum AFSwitchSize { compact, regular, original }

Widget afSwitch(
  BuildContext context, {
  Key? key,
  AFSwitchSize size = AFSwitchSize.regular,
  required bool value,
  required ValueChanged<bool>? onChanged,
}) {
  final ink = AppFlowyTheme.maybeOf(context)?.textColorScheme.primary ??
      Theme.of(context).colorScheme.onSurface;
  final control = CupertinoSwitch(
    key: key,
    value: value,
    activeTrackColor: const Color(0xFFFF3800),
    inactiveTrackColor: ink.withValues(alpha: .18),
    onChanged: onChanged,
  );
  if (size == AFSwitchSize.original) return control;

  final mobile = switch (Theme.of(context).platform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };
  final compact = size == AFSwitchSize.compact;
  // Scale the track independently of the pointer target.
  final scaled = Transform.scale(
    scale: mobile ? .78 : (compact ? .55 : .66),
    transformHitTests: false,
    child: control,
  );
  if (mobile) return SizedBox(height: 44, child: scaled);
  return Align(
    widthFactor: compact ? .75 : .85,
    heightFactor: compact ? .75 : .9,
    child: scaled,
  );
}

Widget afSwitchTile(
  BuildContext context, {
  Key? key,
  required Widget title,
  Widget? subtitle,
  bool? dense,
  required bool value,
  required ValueChanged<bool>? onChanged,
}) =>
    MergeSemantics(
      key: key,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        title: title,
        subtitle: subtitle,
        dense: dense,
        enabled: onChanged != null,
        onTap: onChanged == null ? null : () => onChanged(!value),
        trailing: ExcludeFocus(
          child: afSwitch(
            context,
            size: dense == true ? AFSwitchSize.compact : AFSwitchSize.regular,
            value: value,
            onChanged: onChanged,
          ),
        ),
      ),
    );
