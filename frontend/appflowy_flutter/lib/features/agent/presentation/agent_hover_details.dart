import 'dart:async';
import 'dart:math' as math;

import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

/// A passive hover card: the menu keeps handling clicks and keyboard input.
class AgentHoverDetails extends StatefulWidget {
  const AgentHoverDetails({
    super.key,
    required this.title,
    required this.creator,
    required this.cardKey,
    this.description = '',
    this.backgroundColor,
    this.menuHeaderKey,
    required this.child,
  });

  final String title;
  final String description;
  final String creator;
  final Color? backgroundColor;
  final Key cardKey;
  final GlobalKey? menuHeaderKey;
  final Widget child;

  @override
  State<AgentHoverDetails> createState() => _AgentHoverDetailsState();
}

class _AgentHoverDetailsState extends State<AgentHoverDetails> {
  final _portal = OverlayPortalController();
  Timer? _delay;
  Rect? _anchor;

  void _show() {
    _delay?.cancel();
    _delay = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      final headerKey = widget.menuHeaderKey;
      final target = (headerKey == null ? context : headerKey.currentContext)
          ?.findRenderObject() as RenderBox?;
      final overlay = Overlay.of(context, rootOverlay: true)
          .context
          .findRenderObject()! as RenderBox;
      if (target == null || !target.attached) return;
      final origin = target.localToGlobal(Offset.zero, ancestor: overlay);
      // The model menu heading is inset 6 px inside its 224 px menu.
      _anchor = headerKey == null
          ? (origin & target.size).inflate(5)
          : (origin - const Offset(6, 6)) & const Size(224, 0);
      _portal.show();
    });
  }

  void _hide() {
    _delay?.cancel();
    _portal.hide();
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.maybeOf(context);
    final colors = Theme.of(context).colorScheme;
    final foreground = theme?.textColorScheme.primary ?? colors.onSurface;
    return OverlayPortal.targetsRootOverlay(
      controller: _portal,
      overlayChildBuilder: (context) => IgnorePointer(
        child: CustomSingleChildLayout(
          delegate: _HoverDetailsLayout(_anchor!),
          child: Container(
            key: widget.cardKey,
            width: math.min(244, _anchor!.width),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              color: widget.backgroundColor ??
                  theme?.surfaceColorScheme.layer01 ??
                  colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: foreground.withValues(alpha: .12)),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x26000000),
                  blurRadius: 12,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: foreground,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        height: 1.4,
                      ),
                ),
                if (widget.description.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    widget.description,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: foreground.withValues(alpha: .75),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: '创建人：'),
                      TextSpan(
                        text: widget.creator,
                        style: TextStyle(
                          color: foreground.withValues(alpha: .8),
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: foreground.withValues(alpha: .45),
                        fontSize: 11,
                        height: 1.4,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
      child: MouseRegion(
        onEnter: (_) => _show(),
        onExit: (_) => _hide(),
        child: Focus(
          canRequestFocus: false,
          onFocusChange: (focused) => focused ? _show() : _hide(),
          child: widget.child,
        ),
      ),
    );
  }
}

class _HoverDetailsLayout extends SingleChildLayoutDelegate {
  const _HoverDetailsLayout(this.header);

  final Rect header;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(0, math.min(244, constraints.maxWidth - 16)),
        maxHeight: math.max(0, constraints.maxHeight - 16),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    var left = header.left - 8 - childSize.width;
    var top = header.height == 0
        ? header.top
        : header.center.dy - childSize.height / 2;
    if (left < 8) {
      left = header.right + 8;
      if (left + childSize.width > size.width - 8) {
        left = header.left;
        top = header.top - childSize.height - 8;
        if (top < 8) top = header.bottom + 8;
      }
    }
    return Offset(
      left.clamp(8.0, math.max(8.0, size.width - childSize.width - 8)),
      top.clamp(8.0, math.max(8.0, size.height - childSize.height - 8)),
    );
  }

  @override
  bool shouldRelayout(_HoverDetailsLayout oldDelegate) =>
      header != oldDelegate.header;
}
