import 'package:flutter/foundation.dart';

import '../models/character_info.dart';
import 'game_roster.dart';
import 'mod_categories.dart';

/// The chips above the mod tiles, one picked at a time.
enum ModFilter { all, on, off, favorites, updates, unassigned }

final RegExp _notSearched = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);

/// [text] as the search compares it: lower case, letters and digits only.
String _searchKey(String text) =>
    text.toLowerCase().replaceAll(_notSearched, '');

/// The loaded mods with their search texts, made once per load so that a
/// keystroke only has to compare.
@immutable
class ModSearchIndex {
  final List<ModInfo> mods;

  /// Name, character name and category of each mod, a line each.
  final List<String> _texts;

  ModSearchIndex(this.mods, GameRoster roster)
    : _texts = [for (final mod in mods) _textOf(mod, roster)];

  static String _textOf(ModInfo mod, GameRoster roster) {
    final id = mod.characterId;
    final character = roster.characterIds.contains(id)
        ? roster.displayNameOf(id)
        : '';
    return [mod.name, character, id].map(_searchKey).join('\n');
  }
}

/// The mods to show, and how many each filter would show for the same search
/// and character.
@immutable
class ModFilterResult {
  final List<ModInfo> mods;
  final Map<ModFilter, int> counts;

  const ModFilterResult({required this.mods, required this.counts});
}

/// The mods of [index] that hold every word of [query], belong to
/// [characterId] and pass [filter], in their order.
///
/// [characterId] is an id of the character list: null and `all` stand for
/// every mod, `favorites` for the favorites. [updates] are the library names
/// with a newer upload.
ModFilterResult filterMods(
  ModSearchIndex index, {
  String query = '',
  ModFilter filter = ModFilter.all,
  String? characterId,
  Set<String> updates = const {},
}) {
  final words = [
    for (final word in query.split(RegExp(r'\s+'))) _searchKey(word),
  ];
  final counts = {for (final filter in ModFilter.values) filter: 0};
  final shown = <ModInfo>[];

  for (final (i, mod) in index.mods.indexed) {
    if (!_isOf(characterId, mod)) continue;
    if (!words.every(index._texts[i].contains)) continue;
    for (final candidate in ModFilter.values) {
      if (!_passes(candidate, mod, updates)) continue;
      counts[candidate] = counts[candidate]! + 1;
      if (candidate == filter) shown.add(mod);
    }
  }
  return ModFilterResult(mods: shown, counts: counts);
}

bool _isOf(String? characterId, ModInfo mod) => switch (characterId) {
  null || 'all' => true,
  'favorites' => mod.isFavorite,
  _ => mod.characterId == characterId,
};

bool _passes(ModFilter filter, ModInfo mod, Set<String> updates) =>
    switch (filter) {
      ModFilter.all => true,
      ModFilter.on => mod.isActive,
      ModFilter.off => !mod.isActive,
      ModFilter.favorites => mod.isFavorite,
      ModFilter.updates => updates.contains(mod.id),
      ModFilter.unassigned =>
        mod.characterId.isEmpty || mod.characterId == ModCategories.unknown,
    };
