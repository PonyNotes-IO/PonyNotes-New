import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 图谱设置模型。取值范围、默认值与滑杆映射都对齐 Obsidian 内置图谱的
/// graph-controls（filter / color-groups / display / forces 四组）。
class NoteGraphColorGroup {
  const NoteGraphColorGroup({this.query = '', required this.color});
  final String query;
  final Color color;

  NoteGraphColorGroup copyWith({String? query, Color? color}) =>
      NoteGraphColorGroup(query: query ?? this.query, color: color ?? this.color);

  /// Obsidian 的分组查询支持完整检索语法；笔记图谱只按标题匹配。
  bool matches(String title) {
    final needle = query.trim().toLowerCase();
    return needle.isNotEmpty && title.toLowerCase().contains(needle);
  }
}

@immutable
class NoteGraphFilterOptions {
  const NoteGraphFilterOptions({
    this.search = '',
    this.showOrphans = true,
    this.showExternal = false,
    this.jumps = 1,
    this.backlinks = true,
    this.forelinks = true,
    this.interlinks = false,
    this.blocksOnly = false,
  });

  /// 节点名过滤器，非空时只保留匹配的笔记。
  final String search;

  /// 对应 Obsidian 的「孤立笔记」开关，关闭后剔除没有任何连线的节点。
  final bool showOrphans;

  /// 跨空间笔记以空心节点保留，对应 Obsidian 的附件节点位。
  final bool showExternal;

  /// 局部图谱的跳数上限（Obsidian 为 1..5）。
  final int jumps;

  /// 反向链接：被当前笔记引用的方向。
  final bool backlinks;

  /// 正向链接：当前笔记引用的方向。
  final bool forelinks;

  /// 相邻链接：第一跳邻居之间的连线。
  final bool interlinks;

  /// 只看指向段落的引用，这是笔记图谱相对 Obsidian 的额外过滤项。
  final bool blocksOnly;

  NoteGraphFilterOptions copyWith({
    String? search,
    bool? showOrphans,
    bool? showExternal,
    int? jumps,
    bool? backlinks,
    bool? forelinks,
    bool? interlinks,
    bool? blocksOnly,
  }) =>
      NoteGraphFilterOptions(
        search: search ?? this.search,
        showOrphans: showOrphans ?? this.showOrphans,
        showExternal: showExternal ?? this.showExternal,
        jumps: jumps ?? this.jumps,
        backlinks: backlinks ?? this.backlinks,
        forelinks: forelinks ?? this.forelinks,
        interlinks: interlinks ?? this.interlinks,
        blocksOnly: blocksOnly ?? this.blocksOnly,
      );
}

@immutable
class NoteGraphDisplayOptions {
  const NoteGraphDisplayOptions({
    this.showArrow = false,
    this.textFade = 0,
    this.nodeSize = 1,
    this.lineSize = 1,
    this.labels = true,
  });

  /// 连线箭头。Obsidian 默认关闭，只有放大到 0.3 以上才可见。
  final bool showArrow;

  /// 文字淡出系数，-3..3；越小越早显示标签。
  final double textFade;

  /// 节点尺寸倍率，0.1..5。
  final double nodeSize;

  /// 连线粗细倍率，0.1..5。
  final double lineSize;

  /// 笔记图谱原有的「显示标题」开关。
  final bool labels;

  NoteGraphDisplayOptions copyWith({
    bool? showArrow,
    double? textFade,
    double? nodeSize,
    double? lineSize,
    bool? labels,
  }) =>
      NoteGraphDisplayOptions(
        showArrow: showArrow ?? this.showArrow,
        textFade: textFade ?? this.textFade,
        nodeSize: nodeSize ?? this.nodeSize,
        lineSize: lineSize ?? this.lineSize,
        labels: labels ?? this.labels,
      );
}

/// 力参数直接保存 d3-force 的实际强度，默认值与 Obsidian 经 `SJ/MJ` 映射后的
/// 内部值一致（中心 0.1、连线 1、排斥 10³=1000、距离 250）。滑杆显示位置在
/// 控制面板里做反向映射，保证两个客户端的滑杆手感相同。
@immutable
class NoteGraphForceOptions {
  const NoteGraphForceOptions({
    this.centerStrength = .1,
    this.repelStrength = 1000,
    this.linkStrength = 1,
    this.linkDistance = 250,
  });

  /// forceX/forceY 的 strength，0..1。
  final double centerStrength;

  /// forceManyBody 的强度（正数，内部取负），0..8000（滑杆 0..20 的立方）。
  final double repelStrength;

  /// forceLink 的 strength，0..1。
  final double linkStrength;

  /// forceLink 的 distance。
  final double linkDistance;

  double get centerForce => centerStrength;

  double get repelForce => repelStrength;

  double get linkForce => linkStrength;

  NoteGraphForceOptions copyWith({
    double? centerStrength,
    double? repelStrength,
    double? linkStrength,
    double? linkDistance,
  }) =>
      NoteGraphForceOptions(
        centerStrength: centerStrength ?? this.centerStrength,
        repelStrength: repelStrength ?? this.repelStrength,
        linkStrength: linkStrength ?? this.linkStrength,
        linkDistance: linkDistance ?? this.linkDistance,
      );
}

/// Obsidian 滑杆数值 → 内部强度：`MJ(e, t) = (pow(t, 1-e) - t) / (1-t)`。
double _easeOut(double value, double t) =>
    (math.pow(t, 1 - value) - t) / (1 - t);

/// 内部强度 → 滑杆数值：`SJ(e, t) = 1 - log(e*(1-t)+t) / log(t)`。
double _easeIn(double value, double t) =>
    1 - math.log(value * (1 - t) + t) / math.log(t);

/// 中心力 0.1 → 滑杆 0.52（Obsidian 默认滑杆位置）。
double centerSliderPosition(double strength) =>
    _easeIn(strength.clamp(.0001, 1), .01);

double centerFromSlider(double position) => _easeOut(position, .01);

/// 连线力 1 → 滑杆 1。
double linkSliderPosition(double strength) =>
    _easeIn(strength.clamp(.0001, 1), .01);

double linkFromSlider(double position) => _easeOut(position, .01);

/// 排斥力滑杆 0..20，内部存立方。
double repelSliderPosition(double strength) =>
    math.pow(strength.clamp(0, 8000), 1 / 3).toDouble();

double repelFromSlider(double position) =>
    math.pow(position.clamp(0, 20), 3).toDouble();

@immutable
class NoteGraphSettings {
  const NoteGraphSettings({
    this.filter = const NoteGraphFilterOptions(),
    this.display = const NoteGraphDisplayOptions(),
    this.forces = const NoteGraphForceOptions(),
    this.colorGroups = const [],
  });

  final NoteGraphFilterOptions filter;
  final NoteGraphDisplayOptions display;
  final NoteGraphForceOptions forces;
  final List<NoteGraphColorGroup> colorGroups;

  NoteGraphSettings copyWith({
    NoteGraphFilterOptions? filter,
    NoteGraphDisplayOptions? display,
    NoteGraphForceOptions? forces,
    List<NoteGraphColorGroup>? colorGroups,
  }) =>
      NoteGraphSettings(
        filter: filter ?? this.filter,
        display: display ?? this.display,
        forces: forces ?? this.forces,
        colorGroups: colorGroups ?? this.colorGroups,
      );

  /// 分组颜色优先于节点类型色，和 Obsidian 的 getFillColor 顺序一致。
  Color? colorFor(String id, String title) {
    for (final group in colorGroups) {
      if (group.matches(title)) return group.color;
    }
    return null;
  }
}

/// 节点视觉常量，取自 Obsidian 渲染器的硬编码值。
abstract final class NoteGraphVisual {
  /// xQ.getSize()：`mult * clamp(3*sqrt(weight+1), 8, 30)`。
  static double nodeSize(double weight, double multiplier) =>
      multiplier * math.max(8, math.min(3 * math.sqrt(weight + 1), 30));

  /// setScale()：节点随缩放做 sqrt 反向补偿，放大时球体不至于太大。
  static double nodeScale(double scale) => math.sqrt(1 / scale);

  /// setScale() 的文字透明度：`clamp(log2(scale) + 1 - textFade, 0, 1)`。
  static double textAlpha(double scale, double textFade) =>
      (math.log(scale) / math.ln2 + 1 - textFade).clamp(0.0, 1.0);

  /// 未高亮节点/连线的淡出目标值。
  static const double dimmed = .2;

  /// 悬停时标签下移的屏幕像素。
  static const double hoverTextShift = 15;

  /// 缩放插值系数，每帧向目标靠拢。
  static const double zoomEase = .85;

  /// 平移惯性衰减。
  static const double panFriction = .9;

  static const double minScale = 1 / 128;
  static const double maxScale = 8;
}

/// 图谱配色，对应 `.graph-view.color-*` 那组 CSS 变量。
@immutable
class NoteGraphPalette {
  const NoteGraphPalette({
    required this.background,
    required this.fill,
    required this.focused,
    required this.external,
    required this.line,
    required this.text,
    required this.highlight,
  });

  factory NoteGraphPalette.of(ColorScheme scheme, Color background) {
    final line = scheme.outlineVariant;
    return NoteGraphPalette(
      background: background,
      fill: scheme.onSurfaceVariant.withValues(alpha: .72),
      focused: scheme.primary,
      external: scheme.outline,
      line: line.withValues(alpha: .55),
      text: scheme.onSurface.withValues(alpha: .86),
      highlight: scheme.primary,
    );
  }

  final Color background;
  final Color fill;
  final Color focused;
  final Color external;
  final Color line;
  final Color text;
  final Color highlight;
}