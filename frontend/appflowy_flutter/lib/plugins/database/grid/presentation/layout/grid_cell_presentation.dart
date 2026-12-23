import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/database/widgets/cell_editor/extension.dart';
import 'package:flowy_infra/theme_extension.dart';
import 'package:flowy_infra_ui/style_widget/icon_button.dart';
import 'package:flutter/material.dart';

import 'sizes.dart';

class GridRowLayout extends StatelessWidget {
  const GridRowLayout({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );
}

class GridCellFrame extends StatelessWidget {
  const GridCellFrame({
    super.key,
    required this.width,
    required this.child,
    this.focused = false,
  });

  final double width;
  final Widget child;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    final border = BorderSide(color: AFThemeExtension.of(context).borderColor);
    return Container(
      constraints: BoxConstraints(maxWidth: width, minHeight: 32),
      decoration: BoxDecoration(
        border: focused
            ? Border.all(color: Theme.of(context).colorScheme.primary)
            : Border(right: border, bottom: border),
      ),
      child: child,
    );
  }
}

class GridCheckboxValue extends StatelessWidget {
  const GridCheckboxValue({
    super.key,
    required this.checked,
    required this.compact,
    this.onPressed,
  });

  final bool checked;
  final bool compact;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final icon = FlowySvg(
      checked ? FlowySvgs.check_filled_s : FlowySvgs.uncheck_s,
      blendMode: BlendMode.dst,
      size: const Size.square(20),
    );
    return Container(
      alignment: AlignmentDirectional.centerStart,
      padding: compact
          ? GridSize.compactCellContentInsets
          : GridSize.cellContentInsets,
      child: onPressed == null
          ? Semantics(checked: checked, readOnly: true, child: icon)
          : FlowyIconButton(
              hoverColor: Colors.transparent,
              onPressed: onPressed,
              icon: icon,
              width: 20,
            ),
    );
  }
}

class GridSelectOptions extends StatelessWidget {
  const GridSelectOptions({
    super.key,
    required this.options,
    required this.wrap,
    required this.compact,
  });

  final Iterable<({String name, Color color})> options;
  final bool wrap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final children = [
      for (final option in options)
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: SelectOptionTag(
            name: option.name,
            color: option.color,
            padding: EdgeInsets.symmetric(
              vertical: wrap ? (compact ? 2 : 4) : 1,
              horizontal: 8,
            ),
          ),
        ),
    ];
    final content = Padding(
      padding: compact
          ? GridSize.compactCellContentInsets
          : GridSize.cellContentInsets,
      child: wrap
          ? Wrap(runSpacing: 4, children: children)
          : Row(mainAxisSize: MainAxisSize.min, children: children),
    );
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: wrap
          ? content
          : SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              scrollDirection: Axis.horizontal,
              child: content,
            ),
    );
  }
}
