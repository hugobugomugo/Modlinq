import 'package:flutter/material.dart';

import '../../theme/hud_widgets.dart';

/// A row of square segments for a share between 0 and 1: pack health, or
/// download progress while a pack is fetched. No animation.
class PackHealthBar extends StatelessWidget {
  final double value;
  final String label;
  final int segments;

  const PackHealthBar({super.key, required this.value, required this.label, this.segments = 5});

  /// Segments to fill for [value]. Rounded down, so the bar is full only
  /// when every file matches.
  static int filledFor(double value, int segments) {
    if (value.isNaN || value < 0 || value > 1) {
      throw ArgumentError.value(value, 'value', 'must be within 0..1');
    }
    if (segments < 1 || segments > 20) {
      throw ArgumentError.value(segments, 'segments', 'must be within 1..20');
    }
    return (value * segments).floor();
  }

  @override
  Widget build(BuildContext context) {
    if (label.isEmpty) throw StateError('a pack bar needs a label');
    final filled = filledFor(value, segments);

    return Semantics(
      label: label,
      value: '${(value * 100).round()}%',
      child: ExcludeSemantics(
        child: SegmentBar(filled: filled, segments: segments, segment: const Size(6, 10)),
      ),
    );
  }
}
