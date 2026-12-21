import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../utils/html_text.dart';

/// One text file shipped inside a mod, as the notes dialog shows it.
class ModNote {
  /// Path relative to the mod folder, with forward slashes.
  final String name;

  /// The decoded content, or null when its encoding could not be read.
  final String? text;

  /// The file is longer than [ModNotes.maxBytes] and was cut there.
  final bool truncated;

  const ModNote({required this.name, required this.text, this.truncated = false});
}

/// The readme files pak-mod authors ship instead of an ini.
///
/// NTE mods write their toggle keys in free text, as `shortcut_key.txt`,
/// `README.txt` or `读我.txt`, so these files are the only place a user can
/// learn which key does what.
class ModNotes {
  static const int maxFiles = 10;
  static const int maxBytes = 64 * 1024;

  /// The mod folder itself plus one level of subfolders.
  static const int maxDepth = 2;

  /// Most file paths looked at for one mod.
  static const int _maxListed = 100000;

  /// Share of unreadable characters past which a file counts as being in an
  /// encoding this cannot decode, such as GBK.
  static const double _unreadableShare = 0.2;

  static const Set<String> _extensions = {'.txt', '.md'};

  /// The text files among [files], which are absolute paths inside
  /// [dirPath], relative to it. Top-level files come first, then by name,
  /// and at most [maxFiles] are kept. A mod too big to look through gets
  /// none rather than failing the whole library listing.
  static List<String> find(String dirPath, List<String> files) {
    if (dirPath.isEmpty) throw ArgumentError.value(dirPath, 'dirPath', 'must not be empty');
    if (files.length > _maxListed) return const [];

    final found = <String>[];
    for (final file in files) {
      if (!_extensions.contains(p.extension(file).toLowerCase())) continue;
      if (!p.isWithin(dirPath, file)) continue;

      final parts = p.split(p.relative(file, from: dirPath));
      if (parts.length <= maxDepth) found.add(parts.join('/'));
    }

    found.sort((a, b) {
      final depth = a.split('/').length.compareTo(b.split('/').length);
      return depth != 0 ? depth : a.toLowerCase().compareTo(b.toLowerCase());
    });

    final kept = found.length > maxFiles ? found.sublist(0, maxFiles) : found;
    if (kept.length > maxFiles) throw StateError('kept ${kept.length} notes');
    return kept;
  }

  /// Reads [names], relative paths from [find], out of [dirPath]. A file that
  /// is gone, is a link, or points outside the folder is skipped.
  static Future<List<ModNote>> read(String dirPath, List<String> names) async {
    if (dirPath.isEmpty) throw ArgumentError.value(dirPath, 'dirPath', 'must not be empty');
    if (names.length > maxFiles) {
      throw ArgumentError.value(names.length, 'names', 'at most $maxFiles');
    }

    final notes = <ModNote>[];
    for (final name in names) {
      final note = await _readOne(dirPath, name);
      if (note != null) notes.add(note);
    }

    if (notes.length > names.length) throw StateError('read more notes than asked for');
    return notes;
  }

  static Future<ModNote?> _readOne(String dirPath, String name) async {
    if (name.isEmpty) return null;
    final root = p.normalize(p.absolute(dirPath));
    final path = p.normalize(p.join(root, name));
    if (!p.isWithin(root, path)) return null;

    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type != FileSystemEntityType.file) return null;

    // A linked folder on the way could still lead out of the mod.
    final RandomAccessFile handle;
    try {
      final realRoot = await Directory(root).resolveSymbolicLinks();
      final realPath = await File(path).resolveSymbolicLinks();
      if (!p.isWithin(realRoot, realPath)) return null;
      handle = await File(realPath).open();
    } on FileSystemException {
      return null;
    }

    try {
      final length = await handle.length();
      final bytes = await handle.read(maxBytes);
      return ModNote(name: name, text: decode(bytes), truncated: length > maxBytes);
    } on FileSystemException {
      return null;
    } finally {
      await handle.close();
    }
  }

  /// Text from a file's bytes: utf-8 with or without its byte order mark,
  /// utf-16 by its mark, else utf-8 with broken bytes replaced. Null when
  /// the result would be mostly replacement characters.
  static String? decode(List<int> bytes) {
    if (bytes.length > maxBytes) {
      throw ArgumentError.value(bytes.length, 'bytes', 'over $maxBytes');
    }

    final String text;
    if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
      text = utf8.decode(bytes.sublist(3), allowMalformed: true);
    } else if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      text = _utf16(bytes, bigEndian: false);
    } else if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      text = _utf16(bytes, bigEndian: true);
    } else {
      text = utf8.decode(bytes, allowMalformed: true);
    }

    final clean = withoutLoneSurrogates(text);
    return _mostlyUnreadable(clean) ? null : clean;
  }

  /// Decodes utf-16 after its two-byte mark. A trailing odd byte is dropped.
  static String _utf16(List<int> bytes, {required bool bigEndian}) {
    if (bytes.length < 2) throw ArgumentError.value(bytes.length, 'bytes', 'no mark');

    final count = (bytes.length - 2) ~/ 2;
    final units = List<int>.filled(count, 0);
    for (var i = 0; i < count; i++) {
      final first = bytes[2 + 2 * i] & 0xFF;
      final second = bytes[3 + 2 * i] & 0xFF;
      units[i] = bigEndian ? (first << 8) | second : (second << 8) | first;
    }

    final text = String.fromCharCodes(units);
    if (text.length != count) throw StateError('decoded ${text.length} of $count units');
    return text;
  }

  /// Replacement characters and NULs, which a wrong guess at the encoding
  /// leaves behind, against everything that is not whitespace.
  static bool _mostlyUnreadable(String text) {
    if (text.length > maxBytes * 2) throw ArgumentError.value(text.length, 'text');

    var visible = 0;
    var broken = 0;
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (unit == 0x20 || unit == 0x0A || unit == 0x0D || unit == 0x09) continue;
      visible++;
      if (unit == 0xFFFD || unit == 0) broken++;
    }

    if (broken > visible) throw StateError('more broken than visible characters');
    return visible > 0 && broken > visible * _unreadableShare;
  }
}
