import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/database/widgets/cell_editor/extension.dart';
import 'package:appflowy_backend/protobuf/flowy-database2/select_option_entities.pb.dart';
import 'package:flowy_infra_ui/style_widget/text.dart';
import 'package:flutter/material.dart';

abstract final class BoardLayout {
  static const columnWidth = 256.0;
  static const columnMargin = EdgeInsets.symmetric(horizontal: 4);
  static const headerPadding = EdgeInsets.symmetric(horizontal: 8);
  static const headerHeight = 50.0;
  static const bodyPadding = EdgeInsets.symmetric(horizontal: 4);
  static const cardMargin = EdgeInsets.symmetric(horizontal: 4, vertical: 3);
  static const topPadding = EdgeInsets.only(top: 8);
}

class BoardGroupTitle extends StatelessWidget {
  const BoardGroupTitle(this.label, {super.key, this.color, this.checked});

  final String label;
  final SelectOptionColorPB? color;
  final bool? checked;

  @override
  Widget build(BuildContext context) {
    final text = FlowyText.medium(
      label,
      overflow: TextOverflow.ellipsis,
      lineHeight: color == null ? null : 1.0,
    );
    if (checked != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            checked: checked,
            readOnly: true,
            child: FlowySvg(
              checked! ? FlowySvgs.check_filled_s : FlowySvgs.uncheck_s,
              blendMode: BlendMode.dst,
              size: const Size.square(18),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(child: text),
        ],
      );
    }
    final option = color;
    if (option == null) return text;
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      decoration: BoxDecoration(
        color: option.toColor(context),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: 6,
            width: 6,
            decoration: BoxDecoration(
              color: _dotColor(option, Theme.of(context).brightness),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 4),
          Flexible(child: text),
        ],
      ),
    );
  }

  Color _dotColor(SelectOptionColorPB color, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return Color(
      switch (color) {
        SelectOptionColorPB.Purple => dark ? 0xFF502FD6 : 0xFFAB8DFF,
        SelectOptionColorPB.Pink => dark ? 0xFFBF1CC0 : 0xFFFF8EF5,
        SelectOptionColorPB.LightPink => dark ? 0xFFC42A53 : 0xFFFF85A9,
        SelectOptionColorPB.Orange => dark ? 0xFFD77922 : 0xFFFFBC7E,
        SelectOptionColorPB.Yellow => dark ? 0xFFC59A1A : 0xFFFCD86F,
        SelectOptionColorPB.Lime => dark ? 0xFFA4C824 : 0xFFC6EC41,
        SelectOptionColorPB.Green => dark ? 0xFF23CA2E : 0xFF74F37D,
        SelectOptionColorPB.Aqua => dark ? 0xFF19CCAC : 0xFF40F0D1,
        SelectOptionColorPB.Blue => dark ? 0xFF04A9D7 : 0xFF00C8FF,
        _ => throw ArgumentError.value(color),
      },
    );
  }
}
