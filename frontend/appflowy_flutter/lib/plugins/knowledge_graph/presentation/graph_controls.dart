import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/af_switch.dart';
import 'package:flutter/material.dart';

import 'graph_settings.dart';

String graphLabel(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

class GraphControls extends StatelessWidget {
  const GraphControls({
    super.key,
    required this.settings,
    required this.onChanged,
    required this.filters,
    required this.onReset,
    required this.onClose,
    required this.onAnimate,
    required this.openFilters,
  });

  final GraphSettings settings;
  final Widget filters;
  final ValueChanged<GraphSettings> onChanged;
  final VoidCallback onReset;
  final VoidCallback onClose;
  final VoidCallback? onAnimate;
  final bool openFilters;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String t(String zh, String en) => graphLabel(context, zh, en);
    final d = settings.display;
    final f = settings.forces;
    void display(GraphDisplayOptions value) =>
        onChanged(settings.copyWith(display: value));
    void forces(GraphForceOptions value) =>
        onChanged(settings.copyWith(forces: value));
    Widget slider(
      String label,
      double value,
      double min,
      double max,
      ValueChanged<double> change,
    ) =>
        _Slider(
          label: label,
          value: value,
          min: min,
          max: max,
          display: value.toStringAsFixed(max > 10 ? 0 : 1),
          divisions: max > 10 ? 90 : ((max - min) * 10).round(),
          onChanged: change,
        );
    return Material(
      color: theme.scaffoldBackgroundColor,
      elevation: 5,
      shadowColor: Colors.black26,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(color: theme.dividerColor.withValues(alpha: .2)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (onAnimate != null)
                AFIconButton(
                  tooltip: t('播放图谱动画', 'Animate'),
                  icon: const Icon(Icons.play_arrow_outlined),
                  onPressed: onAnimate,
                ),
              const Spacer(),
              AFIconButton(
                tooltip: t('恢复默认设置', 'Restore defaults'),
                icon: const Icon(Icons.restart_alt),
                onPressed: onReset,
              ),
              AFIconButton(
                tooltip: t('收起', 'Hide'),
                icon: const Icon(Icons.close),
                onPressed: onClose,
              ),
            ],
          ),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  _Section(
                    title: t('过滤器', 'Filters'),
                    slug: 'filters',
                    initiallyOpen: openFilters,
                    children: [filters],
                  ),
                  _Section(
                    title: t('分组', 'Groups'),
                    slug: 'groups',
                    children: [_groups(context)],
                  ),
                  _Section(
                    title: t('显示', 'Display'),
                    slug: 'display',
                    children: [
                      _Toggle(
                        label: t('显示箭头', 'Arrows'),
                        value: d.showArrow,
                        onChanged: (v) => display(d.copyWith(showArrow: v)),
                      ),
                      _Toggle(
                        label: t('显示标题', 'Titles'),
                        value: d.labels,
                        onChanged: (v) => display(d.copyWith(labels: v)),
                      ),
                      slider(
                        t('文字淡出阈值', 'Text fade threshold'),
                        d.textFade,
                        -3,
                        3,
                        (v) => display(d.copyWith(textFade: v)),
                      ),
                      slider(
                        t('节点大小', 'Node size'),
                        d.nodeSize,
                        .3,
                        3,
                        (v) => display(d.copyWith(nodeSize: v)),
                      ),
                      slider(
                        t('连线粗细', 'Link thickness'),
                        d.lineSize,
                        .2,
                        4,
                        (v) => display(d.copyWith(lineSize: v)),
                      ),
                    ],
                  ),
                  _Section(
                    title: t('作用力', 'Forces'),
                    slug: 'forces',
                    children: [
                      slider(
                        t('中心力', 'Center force'),
                        f.centerStrength,
                        0,
                        4,
                        (v) => forces(f.copyWith(centerStrength: v)),
                      ),
                      slider(
                        t('排斥力', 'Repel force'),
                        f.repelStrength,
                        0,
                        4,
                        (v) => forces(f.copyWith(repelStrength: v)),
                      ),
                      slider(
                        t('连线拉力', 'Link force'),
                        f.linkStrength,
                        0,
                        3,
                        (v) => forces(f.copyWith(linkStrength: v)),
                      ),
                      slider(
                        t('连线距离', 'Link distance'),
                        f.linkDistance,
                        50,
                        500,
                        (v) => forces(f.copyWith(linkDistance: v)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static const palette = [
    Color(0xFF8B72D9),
    Color(0xFFDE8359),
    Color(0xFF439C91),
    Color(0xFF5289C8),
    Color(0xFFD76582),
    Color(0xFFC89C35),
    Color(0xFF779F50),
    Color(0xFF91949D),
  ];
  Widget _groups(BuildContext context) {
    final groups = settings.colorGroups;
    void save(List<GraphColorGroup> next) =>
        onChanged(settings.copyWith(colorGroups: next));
    void edit(int index, GraphColorGroup value) =>
        save([...groups]..[index] = value);
    Widget swatch(Color color) => Icon(Icons.circle, size: 19, color: color);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < groups.length; i++)
          Row(
            key: ObjectKey(groups[i].key),
            children: [
              AFPopupMenuButton<Color>(
                tooltip: graphLabel(context, '分组颜色', 'Group color'),
                icon: swatch(groups[i].color),
                onSelected: (color) =>
                    edit(i, groups[i].copyWith(color: color)),
                itemBuilder: (_) => [
                  for (final color in palette)
                    PopupMenuItem(
                      value: color,
                      height: 32,
                      child: swatch(color),
                    ),
                ],
              ),
              Expanded(
                child: TextFormField(
                  initialValue: groups[i].query,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: graphLabel(context, '标题包含…', 'Title contains…'),
                  ),
                  onChanged: (query) =>
                      edit(i, groups[i].copyWith(query: query)),
                ),
              ),
              AFIconButton(
                tooltip: graphLabel(context, '删除分组', 'Remove group'),
                icon: const Icon(Icons.close, size: 16),
                onPressed: () => save([...groups]..removeAt(i)),
              ),
            ],
          ),
        TextButton(
          onPressed: () => save([
            ...groups,
            GraphColorGroup(color: palette[groups.length % palette.length]),
          ]),
          child: Text(graphLabel(context, '新建分组', 'New group')),
        ),
      ],
    );
  }
}

class _Section extends StatefulWidget {
  const _Section({
    required this.title,
    required this.slug,
    required this.children,
    this.initiallyOpen = false,
  });
  final String title;
  final String slug;
  final List<Widget> children;
  final bool initiallyOpen;
  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  late var _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: ValueKey('graph-section-${widget.slug}'),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(
                  _open
                      ? Icons.keyboard_arrow_down
                      : Icons.keyboard_arrow_right,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Text(
                  widget.title,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: widget.children,
            ),
          ),
        Divider(height: 1, color: theme.dividerColor.withValues(alpha: .15)),
      ],
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.label,
    required this.value,
    required this.onChanged,
  });
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              afSwitch(
                context,
                size: AFSwitchSize.compact,
                value: value,
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      );
}

class _Slider extends StatelessWidget {
  const _Slider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.display,
    required this.onChanged,
    this.divisions,
  });
  final String label;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String display;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.bodySmall,
              ),
            ),
            Text(display, style: theme.textTheme.bodySmall),
          ],
        ),
        SizedBox(
          height: 24,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }
}
