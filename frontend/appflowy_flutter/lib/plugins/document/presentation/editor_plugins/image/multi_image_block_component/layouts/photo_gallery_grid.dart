import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

/// The editor's alternating four-photo pattern, independent of image loading.
class PhotoGalleryGrid extends StatelessWidget {
  const PhotoGalleryGrid({
    super.key,
    required this.count,
    required this.buildPhoto,
  });

  final int count;
  final Widget Function(int) buildPhoto;

  @override
  Widget build(BuildContext context) {
    const patterns = <List<(int, int)>>[
      [(4, 2)],
      [(2, 2), (2, 2)],
      [(2, 2), (2, 1), (2, 1)],
      [(2, 2), (1, 1), (1, 1), (2, 1)],
    ];
    const reversed = <List<(int, int)>>[
      [(4, 2)],
      [(2, 2), (2, 2)],
      [(2, 1), (2, 2), (2, 1)],
      [(1, 1), (1, 1), (2, 2), (2, 1)],
    ];
    final tiles = <Widget>[];
    for (var start = 0; start < count; start += 4) {
      final remaining = count - start;
      final pattern = ((start ~/ 4).isOdd
          ? reversed
          : patterns)[remaining >= 4 ? 3 : remaining - 1];
      for (var i = 0; i < pattern.length; i++) {
        final (width, height) = pattern[i];
        tiles.add(
          StaggeredGridTile.count(
            crossAxisCellCount: width,
            mainAxisCellCount: height,
            child: buildPhoto(start + i),
          ),
        );
      }
    }
    return StaggeredGrid.count(
      crossAxisCount: 4,
      mainAxisSpacing: 6,
      crossAxisSpacing: 6,
      children: tiles,
    );
  }
}
