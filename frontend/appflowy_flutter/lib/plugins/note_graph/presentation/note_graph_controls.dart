import 'package:appflowy/plugins/note_graph/presentation/note_graph_page.dart';
import 'package:appflowy/plugins/note_graph/presentation/note_graph_settings.dart';
import 'package:flutter/material.dart';

/// Obsidian 图谱右上角的悬浮控制面板：可折叠分组、右上角开关、重置按钮。
/// 分组结构与 Obsidian 一致——过滤 / 颜色组 / 显示 / 力。
class NoteGraphControls extends StatefulWidget {
  const NoteGraphControls({
    super.key,
    required this.settings,
    required this.onChanged,
    required this.onReset,
    required this.onAnimate,
    required this.onClose,
    this.showLocal = false,
    this.showOrphans = true,
    this.hasSpace = false,
  });

  final NoteGraphSettings settings;
  final ValueChanged<NoteGraphSettings> onChanged;
  final VoidCallback onReset;
  final VoidCallback? onAnimate;
  final VoidCallback onClose;

  /// 局部图谱没有「孤立笔记」和「时间轴动画」。
  final bool showLocal;
  final bool showOrphans;

  /// 仅当选中了某个工作空间时，跨空间节点开关才有意义。
  final bool hasSpace;

  @override
  State<NoteGraphControls> createState() => _NoteGraphControlsState();
}

class _NoteGraphControlsState extends State<NoteGraphControls> {
  late final TextEditingController _search = TextEditingController(
    text: widget.settings.filter.search,
  );

  NoteGraphSettings get settings => widget.settings;
  ValueChanged<NoteGraphSettings> get onChanged => widget.onChanged;
  VoidCallback get onReset => widget.onReset;
  VoidCallback? get onAnimate => widget.onAnimate;
  VoidCallback get onClose => widget.onClose;
  bool get showLocal => widget.showLocal;
  bool get showOrphans => widget.showOrphans;
  bool get hasSpace => widget.hasSpace;
  String _text(BuildContext context, String zh, String en) =>
      noteGraphText(context, zh, en);

  @override
  void didUpdateWidget(NoteGraphControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 面板外重置/清除筛选时同步输入框，避免显示过期文字。
    final value = widget.settings.filter.search;
    if (value != _search.text) {
      _search.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 268,
      constraints: const BoxConstraints(maxHeight: 520),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.dividerColor.withValues(alpha: .5)),
        boxShadow: const [
          BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, 4)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _IconButton(
                  tooltip: _text(context, '恢复默认设置', 'Restore defaults'),
                  icon: Icons.restart_alt,
                  onTap: onReset,
                ),
                _IconButton(
                  tooltip: _text(context, '收起', 'Hide'),
                  icon: Icons.close,
                  onTap: onClose,
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 8),
              shrinkWrap: true,
              children: [
                _Section(
                  title: _text(context, '过滤器', 'Filters'),
                  slug: 'filters',
                  children: [
                    KeyedSubtree(
                      key: const ValueKey('note-graph-filters-body'),
                      child: _filters(context),
                    ),
                  ],
                ),
                _Section(
                  title: _text(context, '颜色组', 'Groups'),
                  slug: 'groups',
                  children: [
                    KeyedSubtree(
                      key: const ValueKey('note-graph-groups-body'),
                      child: _groups(context),
                    ),
                  ],
                ),
                _Section(
                  title: _text(context, '显示', 'Display'),
                  slug: 'display',
                  children: [
                    KeyedSubtree(
                      key: const ValueKey('note-graph-display-body'),
                      child: _display(context),
                    ),
                  ],
                ),
                _Section(
                  title: _text(context, '力', 'Forces'),
                  slug: 'forces',
                  children: [
                    KeyedSubtree(
                      key: const ValueKey('note-graph-forces-body'),
                      child: _forces(context),
                    ),
                  ],
                ),
                if (onAnimate != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonal(
                        key: const ValueKey('note-graph-animate'),
                        onPressed: onAnimate,
                        child: Text(
                          _text(context, '生成动画', 'Animate'),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _filters(BuildContext context) {
    final filter = settings.filter;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('note-graph-filter-search'),
          controller: _search,
          onChanged: (value) => onChanged(
            settings.copyWith(filter: settings.filter.copyWith(search: value)),
          ),
          decoration: InputDecoration(
            isDense: true,
            hintText: _text(context, '筛选节点…', 'Filter nodes…'),
            prefixIcon: const Icon(Icons.search, size: 18),
          ),
        ),
        if (showLocal) ...[
          const SizedBox(height: 8),
          _Slider(
            label: _text(context, '深度', 'Depth'),
            value: filter.jumps.toDouble(),
            min: 1,
            max: 5,
            divisions: 4,
            display: '${filter.jumps}',
            onChanged: (value) => onChanged(
              settings.copyWith(
                filter: filter.copyWith(jumps: value.round()),
              ),
            ),
          ),
          _Toggle(
            label: _text(context, '反向链接', 'Backlinks'),
            value: filter.backlinks,
            onChanged: (value) => onChanged(
              settings.copyWith(filter: filter.copyWith(backlinks: value)),
            ),
          ),
          _Toggle(
            label: _text(context, '正向链接', 'Forelinks'),
            value: filter.forelinks,
            onChanged: (value) => onChanged(
              settings.copyWith(filter: filter.copyWith(forelinks: value)),
            ),
          ),
          _Toggle(
            label: _text(context, '相邻链接', 'Neighbor links'),
            value: filter.interlinks,
            onChanged: (value) => onChanged(
              settings.copyWith(filter: filter.copyWith(interlinks: value)),
            ),
          ),
        ],
        _Toggle(
          label: _text(context, '段落引用', 'Paragraph references'),
          value: filter.blocksOnly,
          onChanged: (value) => onChanged(
            settings.copyWith(filter: filter.copyWith(blocksOnly: value)),
          ),
        ),
        if (showOrphans && !showLocal)
          _Toggle(
            label: _text(context, '孤立笔记', 'Orphan notes'),
            value: filter.showOrphans,
            onChanged: (value) => onChanged(
              settings.copyWith(filter: filter.copyWith(showOrphans: value)),
            ),
          ),
        if (hasSpace)
          _Toggle(
            label: _text(context, '其他空间节点', 'Cross-space notes'),
            value: filter.showExternal,
            onChanged: (value) => onChanged(
              settings.copyWith(filter: filter.copyWith(showExternal: value)),
            ),
          ),
      ],
    );
  }

  Widget _groups(BuildContext context) {
    final groups = settings.colorGroups;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < groups.length; index++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => _pickColor(context, index),
                  child: Container(
                    width: 18,
                    height: 18,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      color: groups[index].color,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: Theme.of(context).dividerColor),
                    ),
                  ),
                ),
                Expanded(
                  child: TextFormField(
                    key: ValueKey('note-graph-group-$index'),
                    initialValue: groups[index].query,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: _text(context, '查询…', 'Query…'),
                    ),
                    onChanged: (value) => _updateGroup(
                      index,
                      groups[index].copyWith(query: value),
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  tooltip: _text(context, '删除分组', 'Remove group'),
                  onPressed: () => onChanged(
                    settings.copyWith(
                      colorGroups: [...groups]..removeAt(index),
                    ),
                  ),
                  icon: const Icon(Icons.remove_circle_outline),
                ),
              ],
            ),
          ),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: () => onChanged(
              settings.copyWith(
                colorGroups: [
                  ...groups,
                  const NoteGraphColorGroup(
                    color: Color(0xFFE0A458),
                  ),
                ],
              ),
            ),
            child: Text(_text(context, '新建分组', 'New group')),
          ),
        ),
      ],
    );
  }

  Future<void> _pickColor(BuildContext context, int index) async {
    const palette = [
      Color(0xFFE0A458),
      Color(0xFF7BA05B),
      Color(0xFF5B8FB9),
      Color(0xFFB07AA1),
      Color(0xFFD96C6C),
      Color(0xFF6CBFB0),
    ];
    final current = settings.colorGroups[index].color;
    final next = palette[(palette.indexOf(current) + 1) % palette.length];
    _updateGroup(index, settings.colorGroups[index].copyWith(color: next));
  }

  void _updateGroup(int index, NoteGraphColorGroup group) {
    final groups = [...settings.colorGroups];
    groups[index] = group;
    onChanged(settings.copyWith(colorGroups: groups));
  }

  Widget _display(BuildContext context) {
    final display = settings.display;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Toggle(
          label: _text(context, '显示箭头', 'Arrows'),
          value: display.showArrow,
          onChanged: (value) => onChanged(
            settings.copyWith(
              display: display.copyWith(showArrow: value),
            ),
          ),
        ),
        _Slider(
          label: _text(context, '文字淡出', 'Text fade'),
          value: display.textFade,
          min: -3,
          max: 3,
          divisions: 60,
          display: display.textFade.toStringAsFixed(1),
          onChanged: (value) => onChanged(
            settings.copyWith(
              display: display.copyWith(textFade: value),
            ),
          ),
        ),
        _Slider(
          label: _text(context, '节点大小', 'Node size'),
          value: display.nodeSize,
          min: .1,
          max: 5,
          divisions: 49,
          display: display.nodeSize.toStringAsFixed(1),
          onChanged: (value) => onChanged(
            settings.copyWith(
              display: display.copyWith(nodeSize: value),
            ),
          ),
        ),
        _Slider(
          label: _text(context, '连线粗细', 'Link thickness'),
          value: display.lineSize,
          min: .1,
          max: 5,
          divisions: 49,
          display: display.lineSize.toStringAsFixed(1),
          onChanged: (value) => onChanged(
            settings.copyWith(
              display: display.copyWith(lineSize: value),
            ),
          ),
        ),
        _Toggle(
          label: _text(context, '显示标题', 'Titles'),
          value: display.labels,
          onChanged: (value) => onChanged(
            settings.copyWith(
              display: display.copyWith(labels: value),
            ),
          ),
        ),
      ],
    );
  }

  Widget _forces(BuildContext context) {
    final forces = settings.forces;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Slider(
          label: _text(context, '中心力', 'Center force'),
          value: centerSliderPosition(forces.centerStrength),
          min: 0,
          max: 1,
          divisions: 100,
          display: centerSliderPosition(forces.centerStrength).toStringAsFixed(2),
          onChanged: (value) => onChanged(
            settings.copyWith(
              forces: forces.copyWith(centerStrength: centerFromSlider(value)),
            ),
          ),
        ),
        _Slider(
          label: _text(context, '排斥力', 'Repel force'),
          value: repelSliderPosition(forces.repelStrength),
          min: 0,
          max: 20,
          divisions: 200,
          display: repelSliderPosition(forces.repelStrength).toStringAsFixed(1),
          onChanged: (value) => onChanged(
            settings.copyWith(
              forces: forces.copyWith(repelStrength: repelFromSlider(value)),
            ),
          ),
        ),
        _Slider(
          label: _text(context, '连线力', 'Link force'),
          value: linkSliderPosition(forces.linkStrength),
          min: 0,
          max: 1,
          divisions: 100,
          display: linkSliderPosition(forces.linkStrength).toStringAsFixed(2),
          onChanged: (value) => onChanged(
            settings.copyWith(
              forces: forces.copyWith(linkStrength: linkFromSlider(value)),
            ),
          ),
        ),
        _Slider(
          label: _text(context, '连线距离', 'Link distance'),
          value: forces.linkDistance,
          min: 30,
          max: 500,
          divisions: 94,
          display: forces.linkDistance.round().toString(),
          onChanged: (value) => onChanged(
            settings.copyWith(
              forces: forces.copyWith(linkDistance: value),
            ),
          ),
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
          key: ValueKey('note-graph-section-${widget.slug}'),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(
                  _open ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_right,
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
        Divider(height: 1, color: theme.dividerColor.withValues(alpha: .5)),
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
              Transform.scale(
                scale: .7,
                child: Switch(
                  value: value,
                  onChanged: onChanged,
                ),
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

class _IconButton extends StatelessWidget {
  const _IconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });
  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        visualDensity: VisualDensity.compact,
        iconSize: 18,
        icon: Icon(icon),
      );
}