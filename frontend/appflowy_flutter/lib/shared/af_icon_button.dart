import 'dart:math' as math;

import 'package:appflowy/core/helpers/target_platform.dart';
import 'package:flowy_infra/size.dart';
import 'package:flutter/material.dart';

/// Keeps Flutter's icon button layout with a rounded square highlight on desktop.
class AFIconButton extends IconButton {
  const AFIconButton({
    super.key,
    super.iconSize,
    super.visualDensity,
    super.padding,
    super.alignment,
    super.splashRadius,
    super.color,
    super.focusColor,
    super.hoverColor,
    super.highlightColor,
    super.splashColor,
    super.disabledColor,
    required super.onPressed,
    super.mouseCursor,
    super.focusNode,
    super.autofocus,
    super.tooltip,
    super.enableFeedback,
    super.constraints,
    super.style,
    super.isSelected,
    super.selectedIcon,
    required super.icon,
  });

  const AFIconButton.filled({
    super.key,
    super.tooltip,
    required super.onPressed,
    super.style,
    required super.icon,
  }) : super.filled();

  const AFIconButton.filledTonal({
    super.key,
    super.tooltip,
    required super.onPressed,
    required super.icon,
  }) : super.filledTonal();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!theme.platform.isDesktop) {
      return super.build(context);
    }

    if (theme.useMaterial3) {
      final themeStyle =
          IconButtonTheme.of(context).style ?? const ButtonStyle();
      if (themeStyle.shape != null || style?.shape != null) {
        return super.build(context);
      }
      return IconButtonTheme(
        data: IconButtonThemeData(
          style: themeStyle.copyWith(
            shape: const WidgetStatePropertyAll(
              _RoundedSquareBorder(),
            ),
          ),
        ),
        child: Builder(builder: super.build),
      );
    }

    // Material 2's IconButton paints a circle even when given a ButtonStyle.
    // Use the same layout and interaction settings with a bounded InkWell.
    final enabled = onPressed != null;
    final density = visualDensity ?? theme.visualDensity;
    final size = iconSize ?? IconTheme.of(context).size ?? 24.0;
    final insets = padding ?? const EdgeInsets.all(8.0);
    final minConstraints = constraints ??
        const BoxConstraints(
          minWidth: kMinInteractiveDimension,
          minHeight: kMinInteractiveDimension,
        );
    Widget button = Material(
      type: MaterialType.transparency,
      child: InkWell(
        customBorder: const _RoundedSquareBorder(),
        focusNode: focusNode,
        autofocus: autofocus,
        canRequestFocus: enabled,
        onTap: onPressed,
        mouseCursor: mouseCursor ??
            (enabled ? SystemMouseCursors.click : SystemMouseCursors.basic),
        enableFeedback: enableFeedback ?? true,
        overlayColor: style?.overlayColor,
        focusColor: focusColor,
        hoverColor: hoverColor,
        highlightColor: highlightColor,
        splashColor: splashColor,
        radius: splashRadius ??
            math.max(
              Material.defaultSplashRadius,
              (size + math.min(insets.horizontal, insets.vertical)) * 0.7,
            ),
        child: ConstrainedBox(
          constraints: density.effectiveConstraints(minConstraints),
          child: Padding(
            padding: insets,
            child: SizedBox.square(
              dimension: size,
              child: Align(
                alignment: alignment ?? Alignment.center,
                child: IconTheme.merge(
                  data: IconThemeData(
                    size: size,
                    color:
                        enabled ? color : disabledColor ?? theme.disabledColor,
                  ),
                  child: icon,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (tooltip case final message?) {
      button = Tooltip(message: message, child: button);
    }
    return Semantics(button: true, enabled: enabled, child: button);
  }
}

class _RoundedSquareBorder extends RoundedRectangleBorder {
  const _RoundedSquareBorder({
    super.side,
    super.borderRadius = Corners.s8Border,
  });

  // Match the sidebar's 28px more button within the original hit area.
  Rect _square(Rect rect) {
    final size = math.min(rect.shortestSide, 28.0);
    return Rect.fromCenter(center: rect.center, width: size, height: size);
  }

  @override
  _RoundedSquareBorder copyWith({
    BorderSide? side,
    BorderRadiusGeometry? borderRadius,
  }) =>
      _RoundedSquareBorder(
        side: side ?? this.side,
        borderRadius: borderRadius ?? this.borderRadius,
      );

  @override
  ShapeBorder scale(double t) =>
      copyWith(side: side.scale(t), borderRadius: borderRadius * t);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      super.getOuterPath(_square(rect), textDirection: textDirection);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      super.getInnerPath(_square(rect), textDirection: textDirection);

  @override
  void paintInterior(
    Canvas canvas,
    Rect rect,
    Paint paint, {
    TextDirection? textDirection,
  }) =>
      super.paintInterior(
        canvas,
        _square(rect),
        paint,
        textDirection: textDirection,
      );

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) =>
      super.paint(canvas, _square(rect), textDirection: textDirection);
}

/// Uses [AFIconButton] for icon triggers and Flutter's popup menu for positioning
/// and selection.
class AFPopupMenuButton<T> extends PopupMenuButton<T> {
  const AFPopupMenuButton({
    super.key,
    required super.itemBuilder,
    super.initialValue,
    super.onOpened,
    super.onSelected,
    super.onCanceled,
    super.tooltip,
    super.elevation,
    super.shadowColor,
    super.surfaceTintColor,
    super.padding,
    super.menuPadding,
    super.child,
    super.borderRadius,
    super.splashRadius,
    super.icon,
    super.iconSize,
    super.offset,
    super.enabled,
    super.shape,
    super.color,
    super.iconColor,
    super.enableFeedback,
    super.constraints,
    super.position,
    super.clipBehavior,
    super.useRootNavigator,
    super.popUpAnimationStyle,
    super.routeSettings,
    super.style,
    super.requestFocus,
  });

  @override
  PopupMenuButtonState<T> createState() => _AFPopupMenuButtonState<T>();
}

class _AFPopupMenuButtonState<T> extends PopupMenuButtonState<T> {
  @override
  Widget build(BuildContext context) {
    final trigger = super.build(context);
    if (!Theme.of(context).platform.isDesktop) {
      return trigger;
    }
    // Keep Flutter's menu callback, tooltip, and expanded semantics.
    return switch (trigger) {
      Semantics(child: final IconButton button) =>
        Semantics(child: _roundIconButton(button)),
      final IconButton button => _roundIconButton(button),
      _ => trigger,
    };
  }

  AFIconButton _roundIconButton(IconButton button) => AFIconButton(
        key: button.key,
        icon: button.icon,
        padding: button.padding,
        splashRadius: button.splashRadius,
        iconSize: button.iconSize,
        color: button.color,
        tooltip: button.tooltip,
        onPressed: button.onPressed,
        enableFeedback: button.enableFeedback,
        style: button.style,
      );
}

class AFBackButton extends StatelessWidget {
  const AFBackButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => AFIconButton(
        key: StandardComponentType.backButton.key,
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        icon: const BackButtonIcon(),
        onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
      );
}
