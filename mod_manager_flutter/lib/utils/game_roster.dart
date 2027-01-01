import 'package:path/path.dart' as p;

import '../models/game_type.dart';
import '../packs/pack_store.dart';
import 'deadlock_characters.dart';
import 'endfield_characters.dart';
import 'mod_categories.dart';
import 'nte_characters.dart';
import 'silver_palace_characters.dart';
import 'ww_characters.dart';
import 'zzz_characters.dart';

/// The character roster for one game.
///
/// Every screen resolves characters through here, so a game can never show
/// another game's roster.
class GameRoster {
  final List<String> characterIds;

  /// Pack that carries the icons, which is the game's key.
  final String packKey;

  /// Folder inside that pack holding `<id>.png`.
  final String assetFolder;
  final String Function(String id) displayNameOf;

  /// Other names per character id, lowercase.
  final Map<String, List<String>> aliases;

  const GameRoster({
    required this.characterIds,
    required this.packKey,
    required this.assetFolder,
    required this.displayNameOf,
    required this.aliases,
  });

  static GameRoster of(GameType game) => switch (game) {
    GameType.zzz => GameRoster(
      characterIds: zzzCharacters,
      packKey: 'zzz',
      assetFolder: 'characters',
      displayNameOf: getCharacterDisplayName,
      aliases: zzzCharacterAliases,
    ),
    GameType.wutheringWaves => GameRoster(
      characterIds: wwCharacters,
      packKey: 'ww',
      assetFolder: 'characters_ww',
      displayNameOf: getWwCharacterDisplayName,
      aliases: wwCharacterAliases,
    ),
    GameType.nte => GameRoster(
      characterIds: nteCharacters,
      packKey: 'nte',
      assetFolder: 'characters_nte',
      displayNameOf: getNteCharacterDisplayName,
      aliases: nteCharacterAliases,
    ),
    GameType.deadlock => GameRoster(
      characterIds: deadlockCharacters,
      packKey: 'deadlock',
      assetFolder: 'characters_deadlock',
      displayNameOf: getDeadlockCharacterDisplayName,
      aliases: deadlockCharacterAliases,
    ),
    GameType.silverPalace => GameRoster(
      characterIds: silverPalaceCharacters,
      packKey: 'sp',
      assetFolder: 'characters_sp',
      displayNameOf: getSilverPalaceCharacterDisplayName,
      aliases: silverPalaceCharacterAliases,
    ),
    GameType.endfield => GameRoster(
      characterIds: endfieldCharacters,
      packKey: 'endfield',
      assetFolder: 'characters_endfield',
      displayNameOf: getEndfieldCharacterDisplayName,
      aliases: endfieldCharacterAliases,
    ),
  };

  /// Absolute path of [characterId]'s icon in the installed pack. The file
  /// is missing until the pack is downloaded; callers show a placeholder.
  /// NTE categories are typed by the user, so separators are flattened
  /// rather than allowed to point outside the pack.
  String iconPathFor(String characterId) {
    final safe = characterId.replaceAll(RegExp(r'[/\\:]'), '_');
    final name = safe.isEmpty || safe == '.' || safe == '..' ? '_' : safe;
    return p.join(PackStore.defaultRoot(), packKey, assetFolder, '$name.png');
  }

  /// The roster id a human-readable [label] names, or null when it names
  /// nobody on this roster.
  ///
  /// GameBanana files a mod under a subcategory such as "Grey Talon", "Mo &
  /// Krill" or "Jane Doe"; this turns that into the id the library groups by.
  /// Matching ignores case, spacing and punctuation, so "Mo & Krill" and
  /// "mo_krill" both land on the same hero, and knows full names: the roster
  /// says "Jane" and "Alice", GameBanana "Jane Doe" and "Alice Thymefield".
  String? idForLabel(String label) {
    final wanted = _squash(label);
    if (wanted.isEmpty) return null;

    for (final id in characterIds) {
      if (_squash(id) == wanted) return id;
      if (_squash(displayNameOf(id)) == wanted) return id;
    }
    for (final id in characterIds) {
      final names = aliases[id] ?? const <String>[];
      if (names.any((name) => _squash(name) == wanted)) return id;
    }

    return null;
  }

  /// [idForLabel], or the character a longer label mentions: "Yuzuha Ukinami",
  /// "Sigrid de L'Azur".
  String? idForUploadLabel(String label) =>
      idForLabel(label) ?? idsInModName(label, wholeWords: true).firstOrNull;

  static String _squash(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// The character a mod's folder name mentions first, or null.
  String? idInModName(String modName) => idsInModName(modName).firstOrNull;

  /// Every character a mod's folder name mentions, in the order they appear:
  /// the one a mod changes comes before the one it borrows from, as in
  /// "Jane - Alice Cosplay".
  ///
  /// Whole words win ("Zhuang_Fangyi Ink", "ChenQianyu"); failing that, an id
  /// of four letters or more found anywhere ("yixuanxin"), so a two-letter
  /// name like Si never matches inside "Visible". [wholeWords] leaves that
  /// second step out.
  List<String> idsInModName(String modName, {bool wholeWords = false}) {
    if (characterIds.length > 512) throw StateError('roster has ${characterIds.length} ids');
    final text = ' ${words(modName)} ';
    if (text.trim().isEmpty) return const [];

    final glued = _squash(modName);
    final whole = <(int, int, String)>[];
    final inside = <(int, int, String)>[];
    for (final id in characterIds) {
      for (final name in namesOf(id)) {
        final at = text.indexOf(' $name ');
        if (at >= 0) whole.add((at, -name.length, id));
      }
      final name = _squash(id);
      final skip = wholeWords || name.length < _minGluedLength;
      final at = skip ? -1 : glued.indexOf(name);
      if (at >= 0) inside.add((at, -name.length, id));
    }
    final found = whole.isEmpty ? inside : whole
      ..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    return {for (final (_, _, id) in found) id}.toList();
  }

  /// What [id] can be called, each in the form [words] gives.
  Set<String> namesOf(String id) {
    if (id.isEmpty) throw ArgumentError.value(id, 'id');
    return {
      words(id),
      words(displayNameOf(id)),
      for (final alias in aliases[id] ?? const <String>[]) words(alias),
    };
  }

  /// Shortest id matched inside another word.
  static const int _minGluedLength = 4;

  /// Lowercase words: camel case split, anything else a separator.
  static String words(String value) => value
      .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  /// Roster plus the shared buckets, for pickers that must offer every
  /// destination a mod can be assigned to.
  List<String> get assignableIds => [
    ...characterIds,
    ModCategories.misc,
    ModCategories.unknown,
  ];

  /// Label for any assignable id, including the shared buckets.
  String labelFor(String id, {required String miscLabel, required String unknownLabel}) =>
      switch (id) {
        ModCategories.misc => miscLabel,
        ModCategories.unknown => unknownLabel,
        _ => displayNameOf(id),
      };
}
