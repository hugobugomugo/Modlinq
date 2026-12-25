import 'dart:io';
import 'dart:ui' as ui;

/// Width divided by height of the mod covers on disk.
///
/// The grid has to know how tall a tile gets before it draws the cover, so
/// the size is read from the file header without decoding the picture.
class CoverRatios {
  /// Used until a cover is measured and for mods without one.
  static const double fallback = 16 / 9;

  /// Beyond these a cover is cropped, or one banner would fill the window.
  static const double narrowest = 0.4;
  static const double widest = 3;
  static const int maxCovers = 100000;

  final Map<String, (DateTime, double)> _known = {};
  final Set<String> _reading = {};

  double of(String? path) => _known[path]?.$2 ?? fallback;

  /// Measures the covers that are new or were replaced since the last call.
  /// True when any ratio changed.
  Future<bool> measure(Iterable<String> paths) async {
    if (paths.length > maxCovers) throw ArgumentError('too many covers');
    var changed = false;
    for (final path in paths) {
      if (!_reading.add(path)) continue;
      try {
        changed = await _measureOne(path) || changed;
      } finally {
        final _ = _reading.remove(path);
      }
    }
    return changed;
  }

  Future<bool> _measureOne(String path) async {
    if (path.isEmpty) throw ArgumentError.value(path, 'path');
    final before = of(path);
    try {
      final modified = await File(path).lastModified();
      if (_known[path]?.$1 == modified) return false;
      _known[path] = (modified, fallback);
      _known[path] = (modified, await _read(path));
    } catch (_) {
      // A cover that is gone or damaged is drawn as a plain 16:9 tile.
    }
    return of(path) != before;
  }

  static Future<double> _read(String path) async {
    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    try {
      final image = await ui.ImageDescriptor.encoded(buffer);
      final ratio = image.width / image.height;
      image.dispose();
      if (!ratio.isFinite || ratio <= 0) return fallback;
      return ratio.clamp(narrowest, widest);
    } finally {
      buffer.dispose();
    }
  }
}
