import 'dart:io';

import 'package:path/path.dart' as p;

import '../services/app_log.dart';
import 'pack_contents.dart';

/// The games ticked in the Windows installer, written next to the exe.
///
/// Only read to pre-fill the welcome screen. The app cannot delete it from
/// Program Files without elevation, so it is simply ignored afterwards.
class SelectedGamesFile {
  const SelectedGamesFile._();

  static const String fileName = 'selected-games.txt';

  /// Lines read at most; more than one per game means the file is not ours.
  static const int _maxLines = 16;

  /// Bigger than this is not a list of game keys.
  static const int _maxBytes = 4096;

  /// The known game keys in the file, each once, or null when there is no
  /// readable file.
  static List<String>? read(String installDir) {
    if (installDir.trim().isEmpty) throw ArgumentError.value(installDir, 'installDir');
    final file = File(p.join(installDir, fileName));
    if (!file.existsSync()) return null;

    final List<String> lines;
    try {
      if (file.lengthSync() > _maxBytes) {
        AppLog.warn('Ignoring oversized $fileName', details: file.path);
        return null;
      }
      lines = file.readAsLinesSync();
    } on FileSystemException catch (e) {
      AppLog.warn('Could not read $fileName', details: '$e');
      return null;
    }

    final keys = <String>[];
    final limit = lines.length < _maxLines ? lines.length : _maxLines;
    for (var i = 0; i < limit; i++) {
      final key = lines[i].trim().toLowerCase();
      if (packKeys.contains(key) && !keys.contains(key)) keys.add(key);
    }
    return keys;
  }
}
