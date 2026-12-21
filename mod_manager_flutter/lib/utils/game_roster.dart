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

  const GameRoster({
    required this.characterIds,
    required this.packKey,
    required this.assetFolder,
    required this.displayNameOf,
  });

  static GameRoster of(GameType game) => switch (game) {
    GameType.zzz => GameRoster(
      characterIds: zzzCharacters,
      packKey: 'zzz',
      assetFolder: 'characters',
      displayNameOf: getCharacterDisplayName,
    ),
    GameType.wutheringWaves => GameRoster(
      characterIds: wwCharacters,
      packKey: 'ww',
      assetFolder: 'characters_ww',
      displayNameOf: getWwCharacterDisplayName,
    ),
    GameType.nte => GameRoster(
      characterIds: nteCharacters,
      packKey: 'nte',
      assetFolder: 'characters_nte',
      displayNameOf: getNteCharacterDisplayName,
    ),
    GameType.deadlock => GameRoster(
      characterIds: deadlockCharacters,
      packKey: 'deadlock',
      assetFolder: 'characters_deadlock',
      displayNameOf: getDeadlockCharacterDisplayName,
    ),
    GameType.silverPalace => GameRoster(
      characterIds: silverPalaceCharacters,
      packKey: 'sp',
      assetFolder: 'characters_sp',
      displayNameOf: getSilverPalaceCharacterDisplayName,
    ),
    GameType.endfield => GameRoster(
      characterIds: endfieldCharacters,
      packKey: 'endfield',
      assetFolder: 'characters_endfield',
      displayNameOf: getEndfieldCharacterDisplayName,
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
  /// "mo_krill" both land on the same hero.
  String? idForLabel(String label) {
    final wanted = _squash(label);
    if (wanted.isEmpty) return null;

    for (final id in characterIds) {
      if (_squash(id) == wanted) return id;
      if (_squash(displayNameOf(id)) == wanted) return id;
    }

    return null;
  }

  static String _squash(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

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
