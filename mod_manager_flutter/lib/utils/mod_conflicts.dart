import 'package:flutter/foundation.dart';

import '../models/character_info.dart';
import 'mod_categories.dart';

enum ModConflictReason {
  /// The mods are on for the same character.
  character,

  /// The mods' files carry the same `_NN_P` number, so which one the game
  /// loads last is anyone's guess.
  priority,
}

/// Enabled mods that may overwrite each other. Whether they do is not known:
/// this goes by names and folders only.
@immutable
class ModConflict {
  final ModConflictReason reason;

  /// The character's id, or the number.
  final String key;

  final List<ModInfo> mods;

  const ModConflict({
    required this.reason,
    required this.key,
    required this.mods,
  });

  List<String> get names => [for (final mod in mods) mod.name];
}

/// The conflicts among the enabled ones of [mods], characters first.
///
/// Two mods of one character only count in [multi] mode: single mode switches
/// the other one off. Deadlock has no priority rule, its installer gives
/// every mod a slot of its own.
List<ModConflict> findModConflicts(List<ModInfo> mods, {required bool multi}) {
  final byCharacter = <String, List<ModInfo>>{};
  final byPriority = <int, List<ModInfo>>{};
  for (final mod in mods) {
    if (!mod.isActive) continue;
    final character = mod.characterId;
    if (multi && character.isNotEmpty && !ModCategories.isSpecial(character)) {
      (byCharacter[character] ??= []).add(mod);
    }
    for (final number in mod.priorities) {
      (byPriority[number] ??= []).add(mod);
    }
  }

  return [
    for (final MapEntry(key: id, value: group) in byCharacter.entries)
      if (group.length > 1)
        ModConflict(reason: ModConflictReason.character, key: id, mods: group),
    for (final MapEntry(key: number, value: group) in byPriority.entries)
      if (group.length > 1)
        ModConflict(
          reason: ModConflictReason.priority,
          key: '$number',
          mods: group,
        ),
  ];
}
