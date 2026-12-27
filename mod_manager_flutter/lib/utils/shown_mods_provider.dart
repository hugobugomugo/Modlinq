import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/character_info.dart';
import 'game_roster.dart';
import 'mod_conflicts.dart';
import 'mod_filter.dart';
import 'mod_updates_provider.dart';
import 'state_providers.dart';

/// Every mod the mods screen has loaded, whatever the game.
final loadedModsProvider = Provider<List<ModInfo>>((ref) {
  for (final character in ref.watch(charactersProvider)) {
    if (character.id == 'all') return character.skins;
  }
  return const [];
});

class _ModFilterNotifier extends Notifier<ModFilter> {
  /// Another game starts with all of its mods.
  @override
  ModFilter build() {
    final _ = ref.watch(selectedGameProvider);
    return ModFilter.all;
  }

  void setValue(ModFilter value) => state = value;
}

/// The filter chip picked above the tiles.
final modFilterProvider = NotifierProvider<_ModFilterNotifier, ModFilter>(
  _ModFilterNotifier.new,
);

final _searchIndexProvider = Provider<ModSearchIndex>(
  (ref) => ModSearchIndex(
    ref.watch(loadedModsProvider),
    GameRoster.of(ref.watch(selectedGameProvider)),
  ),
);

/// The tiles to show and the counts on the chips, for the search in
/// [searchQueryProvider], the chip in [modFilterProvider] and the selected
/// character.
final shownModsProvider = Provider<ModFilterResult>((ref) {
  final characters = ref.watch(charactersProvider);
  final selected = ref.watch(selectedCharacterIndexProvider);
  final isKnown = selected >= 0 && selected < characters.length;

  return filterMods(
    ref.watch(_searchIndexProvider),
    query: ref.watch(searchQueryProvider),
    filter: ref.watch(modFilterProvider),
    characterId: isKnown ? characters[selected].id : null,
    updates: ref.watch(modUpdatesProvider).value?.keys.toSet() ?? const {},
  );
});

/// Enabled mods that may overwrite each other, see [findModConflicts].
final modConflictsProvider = Provider<List<ModConflict>>(
  (ref) => findModConflicts(
    ref.watch(loadedModsProvider),
    multi: ref.watch(activationModeProvider) == ActivationMode.multi,
  ),
);
