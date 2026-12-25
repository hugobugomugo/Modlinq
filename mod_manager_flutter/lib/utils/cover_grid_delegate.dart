import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

/// Lays tiles of one width and different heights out in columns, each tile in
/// the column that is shortest so far.
class CoverGridDelegate extends SliverGridDelegate {
  final int columns;
  final double spacing;

  /// Height every tile has below its cover.
  final double footerHeight;

  /// Width divided by height of the cover, one entry per tile.
  final List<double> coverRatios;

  const CoverGridDelegate({
    required this.columns,
    required this.spacing,
    required this.footerHeight,
    required this.coverRatios,
  });

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    if (columns < 1) throw ArgumentError.value(columns, 'columns');
    if (coverRatios.isEmpty) throw ArgumentError('a grid needs tiles');

    final free = constraints.crossAxisExtent - spacing * (columns - 1);
    final width = max(free / columns, 1.0);
    final ends = List<double>.filled(columns, 0);
    final tiles = <SliverGridGeometry>[];
    for (final ratio in coverRatios) {
      final column = ends.indexOf(ends.reduce(min));
      final height = width / ratio + footerHeight;
      tiles.add(
        SliverGridGeometry(
          scrollOffset: ends[column],
          crossAxisOffset: column * (width + spacing),
          mainAxisExtent: height,
          crossAxisExtent: width,
        ),
      );
      ends[column] += height + spacing;
    }
    return _CoverGridLayout(tiles);
  }

  @override
  bool shouldRelayout(CoverGridDelegate oldDelegate) =>
      columns != oldDelegate.columns ||
      spacing != oldDelegate.spacing ||
      footerHeight != oldDelegate.footerHeight ||
      !listEquals(coverRatios, oldDelegate.coverRatios);
}

/// The tiles start in index order, because the shortest column only grows.
class _CoverGridLayout extends SliverGridLayout {
  final List<SliverGridGeometry> tiles;

  const _CoverGridLayout(this.tiles);

  @override
  SliverGridGeometry getGeometryForChildIndex(int index) =>
      tiles[index.clamp(0, tiles.length - 1)];

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) {
    final index = tiles.indexWhere(
      (tile) => tile.trailingScrollOffset > scrollOffset,
    );
    return index < 0 ? tiles.length - 1 : index;
  }

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) =>
      max(0, tiles.lastIndexWhere((tile) => tile.scrollOffset <= scrollOffset));

  @override
  double computeMaxScrollOffset(int childCount) => tiles
      .take(childCount)
      .fold(0, (end, tile) => max(end, tile.trailingScrollOffset));
}
