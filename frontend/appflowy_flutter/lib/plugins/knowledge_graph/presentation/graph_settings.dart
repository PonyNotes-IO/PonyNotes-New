import 'package:flutter/material.dart';

class GraphColorGroup {
  GraphColorGroup({Object? key, this.query = '', required this.color})
      : key = key ?? Object();
  final Object key;
  final String query;
  final Color color;

  GraphColorGroup copyWith({String? query, Color? color}) => GraphColorGroup(
        key: key,
        query: query ?? this.query,
        color: color ?? this.color,
      );

  bool matches(String title) {
    final needle = query.trim().toLowerCase();
    return needle.isNotEmpty && title.toLowerCase().contains(needle);
  }
}

@immutable
class GraphDisplayOptions {
  const GraphDisplayOptions({
    this.showArrow = false,
    this.textFade = 0,
    this.nodeSize = 1,
    this.lineSize = 1,
    this.labels = true,
  });

  final bool showArrow;

  final double textFade;

  final double nodeSize;

  final double lineSize;

  final bool labels;

  GraphDisplayOptions copyWith({
    bool? showArrow,
    double? textFade,
    double? nodeSize,
    double? lineSize,
    bool? labels,
  }) =>
      GraphDisplayOptions(
        showArrow: showArrow ?? this.showArrow,
        textFade: textFade ?? this.textFade,
        nodeSize: nodeSize ?? this.nodeSize,
        lineSize: lineSize ?? this.lineSize,
        labels: labels ?? this.labels,
      );
}

@immutable
class GraphForceOptions {
  const GraphForceOptions({
    this.centerStrength = 1,
    this.repelStrength = 1,
    this.linkStrength = 1,
    this.linkDistance = 155,
  });

  final double centerStrength;

  final double repelStrength;

  final double linkStrength;

  final double linkDistance;

  GraphForceOptions copyWith({
    double? centerStrength,
    double? repelStrength,
    double? linkStrength,
    double? linkDistance,
  }) =>
      GraphForceOptions(
        centerStrength: centerStrength ?? this.centerStrength,
        repelStrength: repelStrength ?? this.repelStrength,
        linkStrength: linkStrength ?? this.linkStrength,
        linkDistance: linkDistance ?? this.linkDistance,
      );
}

@immutable
class GraphSettings {
  const GraphSettings({
    this.display = const GraphDisplayOptions(),
    this.forces = const GraphForceOptions(),
    this.colorGroups = const [],
  });

  final GraphDisplayOptions display;
  final GraphForceOptions forces;
  final List<GraphColorGroup> colorGroups;

  GraphSettings copyWith({
    GraphDisplayOptions? display,
    GraphForceOptions? forces,
    List<GraphColorGroup>? colorGroups,
  }) =>
      GraphSettings(
        display: display ?? this.display,
        forces: forces ?? this.forces,
        colorGroups: colorGroups ?? this.colorGroups,
      );

  Color? colorFor(String title) {
    for (final group in colorGroups) {
      if (group.matches(title)) return group.color;
    }
    return null;
  }
}
