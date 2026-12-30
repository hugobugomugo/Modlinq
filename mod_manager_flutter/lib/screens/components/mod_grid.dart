import 'dart:ui';

import 'package:flutter/material.dart';

import '../../utils/cover_grid_delegate.dart';
import 'mod_tile.dart';

/// The tiles of the mods screen. It takes as many columns as fit, so a wide
/// window shows more mods instead of larger ones.
class ModGrid extends StatelessWidget {
  final int count;

  /// Proportions of every cover, or null to crop all of them alike.
  final List<double>? coverRatios;
  final IndexedWidgetBuilder tileBuilder;

  const ModGrid({
    super.key,
    required this.count,
    this.coverRatios,
    required this.tileBuilder,
  });

  static const double _gap = 8;
  static const double _widestTile = 184;
  static const EdgeInsets _padding = EdgeInsets.fromLTRB(16, 2, 16, 14);

  @override
  Widget build(BuildContext context) {
    final ratios = coverRatios;
    if (count < 0) throw StateError('$count tiles');
    if (ratios != null && ratios.length != count) {
      throw StateError('${ratios.length} covers for $count tiles');
    }
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(
        context,
      ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
      child: LayoutBuilder(
        builder: (context, constraints) => GridView.builder(
          padding: _padding,
          gridDelegate: _delegate(constraints.maxWidth - _padding.horizontal),
          itemCount: count,
          itemBuilder: tileBuilder,
        ),
      ),
    );
  }

  SliverGridDelegate _delegate(double width) {
    if (!width.isFinite) throw StateError('a grid needs a width');
    final columns = ((width + _gap) / (_widestTile + _gap)).ceil().clamp(1, 60);
    final ratios = coverRatios;
    if (ratios != null) {
      return CoverGridDelegate(
        columns: columns,
        spacing: _gap,
        footerHeight: ModTile.footerHeight,
        coverRatios: ratios,
      );
    }
    final tile = ((width - _gap * (columns - 1)) / columns).clamp(
      60.0,
      double.infinity,
    );
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      crossAxisSpacing: _gap,
      mainAxisSpacing: _gap,
      mainAxisExtent: (tile / ModTile.coverRatio + ModTile.footerHeight)
          .roundToDouble(),
    );
  }
}
