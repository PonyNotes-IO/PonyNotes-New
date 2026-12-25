import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/database/widgets/cell_editor/extension.dart';
import 'package:appflowy_backend/protobuf/flowy-database2/select_option_entities.pb.dart';
import 'package:flutter/material.dart';

import 'grid_cell_presentation.dart';
import 'sizes.dart';

/// Draws only the public fields and rows in a published database projection.
class PublishedGrid extends StatelessWidget {
  const PublishedGrid({super.key, required this.snapshot, this.asset});

  final Map<String, dynamic> snapshot;
  final Widget? Function(Object?)? asset;

  @override
  Widget build(BuildContext context) {
    final names = snapshot['fields'] as List;
    final widths = snapshot['widths'] as List? ?? const [];
    final types = snapshot['column_types'] as List? ?? const [];
    final wrap = snapshot['wrap_cell_content'] as List? ?? const [];
    final rows = snapshot['rows'] as List;
    final columns = [
      for (var i = 0; i < names.length; i++)
        (
          name: names[i] as String,
          width: i < widths.length && widths[i] is num
              ? (widths[i] as num).clamp(40, 1000).toDouble()
              : 170.0,
          kind: i < types.length ? types[i] : null,
        ),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: columns.fold<double>(0, (total, column) => total + column.width),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GridRowLayout(
              children: [
                for (final column in columns)
                  GridCellFrame(
                    width: column.width,
                    child: SizedBox(
                      height: GridSize.headerHeight,
                      child: Padding(
                        padding: GridSize.compactCellContentInsets,
                        child: Row(
                          children: [
                            FlowySvg(
                              switch (column.kind) {
                                'select' => FlowySvgs.single_select_s,
                                'multi_select' => FlowySvgs.multiselect_s,
                                'checkbox' => FlowySvgs.checkbox_s,
                                _ => FlowySvgs.text_s,
                              },
                              size: const Size.square(16),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                column.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            Expanded(
              child: ListView.builder(
                primary: false,
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final row = rows[index] as Map;
                  final cells = row['cells'] as List;
                  final typed = row['typed'] as Map?;
                  final media = row['media'] as Map?;
                  return GridRowLayout(
                    children: [
                      for (var i = 0; i < columns.length; i++)
                        GridCellFrame(
                          width: columns[i].width,
                          child: _gridValue(
                            PublishedCell(
                              kind: columns[i].kind,
                              wrap: i < wrap.length && wrap[i] == true,
                              typed: typed?['$i'],
                              text: i < cells.length ? cells[i] as String : '',
                            ),
                            asset?.call(media?['$i']),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _gridValue(PublishedCell value, Widget? attachment) {
    if (attachment == null) return value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (value.text.isNotEmpty) value,
        Padding(padding: GridSize.compactCellContentInsets, child: attachment),
      ],
    );
  }
}

class PublishedCell extends StatelessWidget {
  const PublishedCell({
    super.key,
    required this.text,
    this.kind,
    this.typed,
    this.compact = true,
    this.wrap = false,
  });

  final String text;
  final Object? kind;
  final Object? typed;
  final bool compact;
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    final value = typed;
    if (kind == 'checkbox' && value is bool) {
      return GridCheckboxValue(checked: value, compact: compact);
    }
    if ((kind == 'select' || kind == 'multi_select') && value is List) {
      return GridSelectOptions(
        options: value
            .whereType<Map>()
            .where((option) => option['name'] is String)
            .map(
              (option) => (
                name: option['name'] as String,
                color: SelectOptionColorPB.values
                    .firstWhere(
                      (color) => color.name == option['color'],
                      orElse: () => SelectOptionColorPB.Purple,
                    )
                    .toColor(context),
              ),
            ),
        wrap: wrap,
        compact: compact,
      );
    }
    return Container(
      alignment: AlignmentDirectional.centerStart,
      padding: compact
          ? GridSize.compactCellContentInsets
          : GridSize.cellContentInsets,
      child: Text(
        text,
        maxLines: wrap ? null : 1,
        overflow: wrap ? null : TextOverflow.ellipsis,
      ),
    );
  }
}
