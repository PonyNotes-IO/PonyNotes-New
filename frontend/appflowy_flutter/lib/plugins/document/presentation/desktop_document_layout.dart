import 'dart:math';

import 'package:appflowy/workspace/presentation/home/home_sizes.dart';
import 'package:flutter/material.dart';

/// Keep the actions outside the editor's scrollable list, even when its
/// cover is off screen or the document is read-only.
class DesktopDocumentLayout extends StatelessWidget {
  const DesktopDocumentLayout({
    super.key,
    required this.wrapDesktopHeader,
    required this.child,
  });

  final Widget Function(Widget header) wrapDesktopHeader;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        wrapDesktopHeader(
          ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: SizedBox(
              width: double.infinity,
              height: max(
                HomeSizes.topBarHeight,
                HomeSizes.topActionBarHeight +
                    HomeInsets.topBarTitleVerticalPadding,
              ),
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}
