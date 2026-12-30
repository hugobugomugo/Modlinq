import 'package:flutter/foundation.dart';

import '../models/character_info.dart';
import 'mod_categories.dart';

enum ModConflictReason {
  /// The mods are on for the same character.
  character,

  /// The mods are for the same character or hold a pak of the same name, and
  /// their files carry the same `_NN_P` number, so which one the game loads
  /// last is anyone's guess.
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
/// the other one off. The same load priority only counts for mods that have
/// more in common, most authors use the same few numbers. Deadlock has no
/// such rule, its installer gives every mod a slot of its own.
List<ModConflict> findModConflicts(List<ModInfo> mods, {required bool multi}) {
  final byCharacter = <String, List<ModInfo>>{};
  final byPriority = <(int, String), List<ModInfo>>{};
  for (final mod in mods) {
    if (!mod.isActive) continue;
    final id = mod.characterId;
    final hasCharacter = id.isNotEmpty && !ModCategories.isSpecial(id);
    if (multi && hasCharacter) (byCharacter[id] ??= []).add(mod);

    final keys = {
      for (final pak in mod.numberedPaks)
        if (_priorityOf(pak) case final number?) ...{
          if (hasCharacter) (number, 'character $id'),
          (number, 'pak $pak'),
        },
    };
    for (final key in keys) {
      (byPriority[key] ??= []).add(mod);
    }
  }

  final found = [
    for (final MapEntry(key: id, value: group) in byCharacter.entries)
      if (group.length > 1)
        ModConflict(reason: ModConflictReason.character, key: id, mods: group),
  ];
  for (final MapEntry(key: (number, _), value: group) in byPriority.entries) {
    if (group.length < 2) continue;
    if (found.any((known) => group.every(known.mods.contains))) continue;
    found.add(
      ModConflict(
        reason: ModConflictReason.priority,
        key: '$number',
        mods: group,
      ),
    );
  }
  return found;
}

/// The same text for the same [conflicts], in whatever order they come.
String conflictsKey(List<ModConflict> conflicts) {
  final keys = [
    for (final conflict in conflicts)
      [
        conflict.reason.name,
        conflict.key,
        ...[for (final mod in conflict.mods) mod.id]..sort(),
      ].join('/'),
  ]..sort();
  return keys.join('\n');
}

final RegExp _priority = RegExp(r'_(\d+)_p$');

int? _priorityOf(String pak) =>
    int.tryParse(_priority.firstMatch(pak)?.group(1) ?? '');

/// The characters that two or more of [mods] belong to, whether they are on or
/// not: what single mode cannot have on together.
List<ModConflict> sharedCharacters(List<ModInfo> mods) {
  final all = [for (final mod in mods) mod.copyWith(isActive: true)];
  return [
    for (final conflict in findModConflicts(all, multi: true))
      if (conflict.reason == ModConflictReason.character) conflict,
  ];
}
