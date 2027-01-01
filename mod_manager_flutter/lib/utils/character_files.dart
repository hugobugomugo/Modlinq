import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../models/game_type.dart';
import 'game_roster.dart';

/// Tells which character an XXMI mod changes from the files it ships.
///
/// Mod tools name every part after the model it replaces: "JaneHairA.ib",
/// `[TextureOverrideJaneBody]`. The folder name can hold anybody.
abstract final class CharacterFiles {
  /// Parts that settle it whatever the folder name says.
  static const int _enoughParts = 8;

  /// How many times more parts than the next character has. Shared effect
  /// mods carry a few parts of everybody.
  static const int _clearLead = 3;

  static const int _maxEntries = 5000;
  static const int _maxIniBytes = 4 << 20;

  static const Set<String> _partFiles = {'.ib', '.vb', '.buf', '.dds'};

  static final RegExp _section = RegExp(
    r'^\s*\[(?:TextureOverride|Resource)[_ ]?([^\]\r\n]+)\]',
    multiLine: true,
    caseSensitive: false,
  );

  /// [detect] in an isolate of its own. Null as well when the folder cannot
  /// be read.
  static Future<String?> detectIn(String modDir, GameType game) async =>
      (await detectAll([modDir], game))[modDir];

  /// The character of every folder in [modDirs] that has one.
  static Future<Map<String, String>> detectAll(List<String> modDirs, GameType game) {
    if (modDirs.any((dir) => dir.isEmpty)) throw ArgumentError.value(modDirs, 'modDirs');
    if (modDirs.isEmpty) return Future.value(const {});
    return Isolate.run(() {
      final roster = GameRoster.of(game);
      return {for (final dir in modDirs) dir: ?detect(dir, roster)};
    });
  }

  static String? detect(String modDir, GameRoster roster) {
    if (modDir.isEmpty) throw ArgumentError.value(modDir, 'modDir');
    final named = roster.idsInModName(p.basename(modDir));
    final List<FileSystemEntity> entries;
    try {
      entries = Directory(modDir)
          .listSync(recursive: true, followLinks: false)
          .take(_maxEntries)
          .toList();
    } on FileSystemException {
      return named.firstOrNull;
    }

    final parts = _partsPerCharacter(entries, roster);
    final ranked = parts.keys.toList()..sort((a, b) => parts[b]!.compareTo(parts[a]!));
    if (ranked.isNotEmpty) {
      final most = parts[ranked.first]!;
      final next = ranked.length > 1 ? parts[ranked[1]]! : 0;
      final clear = most >= next * _clearLead;
      if (clear && (named.isEmpty || most >= _enoughParts)) return ranked.first;
      final both = ranked.where(named.contains).firstOrNull;
      if (both != null) return both;
    }
    return named.firstOrNull ?? _fromFolders(modDir, entries, roster);
  }

  static Map<String, int> _partsPerCharacter(
    List<FileSystemEntity> entries,
    GameRoster roster,
  ) {
    final names = [
      for (final id in roster.characterIds)
        for (final name in roster.namesOf(id)) ('$name ', id),
    ]..sort((a, b) => b.$1.length.compareTo(a.$1.length));
    final parts = <String, int>{};
    for (final file in entries.whereType<File>()) {
      for (final part in _partNames(file)) {
        final words = '${GameRoster.words(part)} ';
        for (final (name, id) in names) {
          if (!words.startsWith(name)) continue;
          parts[id] = (parts[id] ?? 0) + 1;
          break;
        }
      }
    }
    return parts;
  }

  static Iterable<String> _partNames(File file) {
    final name = p.basename(file.path);
    final extension = p.extension(name).toLowerCase();
    if (_partFiles.contains(extension)) return [p.basenameWithoutExtension(name)];
    if (extension != '.ini' || name.toLowerCase().startsWith('disabled')) return const [];
    try {
      if (file.lengthSync() > _maxIniBytes) return const [];
      final text = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
      return [for (final match in _section.allMatches(text)) match.group(1)!];
    } on FileSystemException {
      return const [];
    }
  }

  /// A pack of several mods names its subfolders after the character.
  static String? _fromFolders(
    String modDir,
    List<FileSystemEntity> entries,
    GameRoster roster,
  ) {
    for (final folder in entries.whereType<Directory>()) {
      if (!p.equals(p.dirname(folder.path), modDir)) continue;
      final id = roster.idInModName(p.basename(folder.path));
      if (id != null) return id;
    }
    return null;
  }
}
