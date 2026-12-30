import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/models/character_info.dart';
import 'package:modlinq/services/gamebanana_client.dart';
import 'package:modlinq/services/mod_updates.dart';
import 'package:modlinq/utils/game_roster.dart';
import 'package:modlinq/utils/mod_categories.dart';
import 'package:modlinq/utils/mod_filter.dart';
import 'package:modlinq/utils/mod_updates_provider.dart';
import 'package:modlinq/utils/shown_mods_provider.dart';
import 'package:modlinq/utils/state_providers.dart';

/// Search field and filter chips of the mods screen.
void main() {
  ModInfo mod(
    String name, {
    String character = ModCategories.unknown,
    bool on = false,
    bool favorite = false,
  }) => ModInfo(
    id: name,
    name: name,
    characterId: character,
    isActive: on,
    isFavorite: favorite,
  );

  final library = [
    mod('Bunny_Suit v2.1', character: 'grey_talon', on: true),
    mod("Mina's Night-Dress", character: 'mina', favorite: true),
    mod('Summer Mina', character: 'mina', on: true, favorite: true),
    mod('HUD Clean', character: ModCategories.misc, on: true),
    mod('仪玄 Été', character: 'Zero (F)'),
    mod('Loose Files'),
    mod('No Group', character: ''),
  ];

  ModFilterResult run(
    String query, {
    ModFilter filter = ModFilter.all,
    String? character,
    Set<String> updates = const {},
  }) => filterMods(
    ModSearchIndex(library, GameRoster.of(GameType.deadlock)),
    query: query,
    filter: filter,
    characterId: character,
    updates: updates,
  );

  List<String> names(ModFilterResult result) => [
    for (final mod in result.mods) mod.name,
  ];

  group('search', () {
    test('ignores case, spaces and punctuation', () {
      for (final query in [
        'bunny suit',
        'BUNNYSUIT',
        'bunny-suit',
        'Bunny_Suit V2.1',
        '  bunny  ',
        'v21',
      ]) {
        expect(names(run(query)), ['Bunny_Suit v2.1'], reason: query);
      }
      expect(names(run('minas nightdress')), ["Mina's Night-Dress"]);
    });

    test('looks at character and category too', () {
      expect(names(run('Grey Talon')), ['Bunny_Suit v2.1']);
      expect(names(run('zero f')), ['仪玄 Été']);
      expect(names(run('misc')), ['HUD Clean']);
    });

    test('finds a character by the name on screen', () {
      final result = filterMods(
        ModSearchIndex([
          mod('Skin', character: 'solder11'),
        ], GameRoster.of(GameType.zzz)),
        query: 'Soldier 11',
      );

      expect(names(result), ['Skin']);
    });

    test('takes the words in any order, across all three', () {
      expect(names(run('talon bunny')), ['Bunny_Suit v2.1']);
      expect(names(run('mina summer')), ['Summer Mina']);
      expect(names(run('mina bunny')), isEmpty);
    });

    test('letters of every script stay', () {
      expect(names(run('仪玄')), ['仪玄 Été']);
      expect(names(run('ÉTÉ')), ['仪玄 Été']);
      expect(names(run('ete')), isEmpty);
    });

    test('one word does not run from the name into the character', () {
      expect(names(run('v21grey')), isEmpty);
    });

    test('nothing to search for shows everything', () {
      for (final query in ['', '   ', '-!']) {
        expect(run(query).mods, hasLength(library.length), reason: '"$query"');
      }
    });
  });

  group('filter', () {
    test('each shows its mods', () {
      const updates = {'Loose Files', 'Bunny_Suit v2.1', 'Deleted Mod'};
      final shown = {
        for (final filter in ModFilter.values)
          filter: names(run('', filter: filter, updates: updates)),
      };

      expect(shown[ModFilter.all], hasLength(7));
      expect(shown[ModFilter.on], [
        'Bunny_Suit v2.1',
        'Summer Mina',
        'HUD Clean',
      ]);
      expect(shown[ModFilter.off], [
        "Mina's Night-Dress",
        '仪玄 Été',
        'Loose Files',
        'No Group',
      ]);
      expect(shown[ModFilter.favorites], ["Mina's Night-Dress", 'Summer Mina']);
      expect(shown[ModFilter.updates], ['Bunny_Suit v2.1', 'Loose Files']);
      expect(shown[ModFilter.unassigned], ['Loose Files', 'No Group']);
    });

    test('works together with search and character', () {
      expect(names(run('mina', filter: ModFilter.on)), ['Summer Mina']);
      expect(names(run('', filter: ModFilter.on, character: 'mina')), [
        'Summer Mina',
      ]);
      expect(
        names(run('night', filter: ModFilter.on, character: 'mina')),
        isEmpty,
      );
    });

    test('counts follow search and character, not the filter picked', () {
      Map<String, int> counts(ModFilterResult result) => {
        for (final MapEntry(key: filter, value: count) in result.counts.entries)
          filter.name: count,
      };

      const minas = {
        'all': 2,
        'on': 1,
        'off': 1,
        'favorites': 2,
        'updates': 1,
        'unassigned': 0,
      };
      for (final filter in ModFilter.values) {
        for (final result in [
          run('mina', filter: filter, updates: {'Summer Mina', 'HUD Clean'}),
          run(
            '',
            filter: filter,
            character: 'mina',
            updates: {'Summer Mina', 'HUD Clean'},
          ),
        ]) {
          expect(counts(result), minas, reason: filter.name);
          expect(result.mods, hasLength(minas[filter.name]!));
        }
      }
    });

    test('the cards for all mods and for favorites are no characters', () {
      expect(run('', character: 'all').mods, hasLength(7));
      expect(names(run('', character: 'favorites')), [
        "Mina's Night-Dress",
        'Summer Mina',
      ]);
      expect(run('', character: 'favorites').counts[ModFilter.on], 1);
    });
  });

  test('2000 mods keep up with typing', () {
    final many = [
      for (var i = 0; i < 2000; i++)
        mod(
          'Some Longer Mod Name (v$i) - Full Texture Rework',
          character: ['mina', 'grey_talon', 'HUD and Menus'][i % 3],
          on: i.isEven,
        ),
    ];
    final index = ModSearchIndex(many, GameRoster.of(GameType.deadlock));

    final watch = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      expect(filterMods(index, query: 'texture mina v$i').mods, isNotEmpty);
    }

    // Far below one frame, with room for a busy machine.
    expect(watch.elapsedMilliseconds / 100, lessThan(16));
  });

  test(
    'shownModsProvider follows search, filter, character and updates',
    () async {
      final container = ProviderContainer(
        overrides: [modUpdatesProvider.overrideWith(_Updates.new)],
      );
      addTearDown(container.dispose);
      final _ = await container.read(modUpdatesProvider.future);
      container.read(selectedGameProvider.notifier).setValue(GameType.deadlock);
      container.read(charactersProvider.notifier).setValue([
        CharacterInfo(
          id: 'favorites',
          name: 'Favorites',
          skins: library.sublist(1, 3),
        ),
        CharacterInfo(id: 'all', name: 'All', skins: library),
        CharacterInfo(id: 'mina', name: 'Mina', skins: library.sublist(1, 3)),
      ]);

      List<String> shown() => names(container.read(shownModsProvider));

      container.read(selectedCharacterIndexProvider.notifier).setValue(1);
      expect(shown(), hasLength(7));
      container.read(searchQueryProvider.notifier).setValue('mina');
      expect(shown(), ["Mina's Night-Dress", 'Summer Mina']);
      container.read(modFilterProvider.notifier).setValue(ModFilter.on);
      expect(shown(), ['Summer Mina']);
      container.read(searchQueryProvider.notifier).setValue('');
      container.read(modFilterProvider.notifier).setValue(ModFilter.updates);
      expect(shown(), ['HUD Clean']);
      container.read(selectedCharacterIndexProvider.notifier).setValue(2);
      expect(shown(), isEmpty);
      for (final gone in [9, -1]) {
        container.read(selectedCharacterIndexProvider.notifier).setValue(gone);
        expect(shown(), ['HUD Clean'], reason: 'no such character, so all');
      }

      container.read(selectedGameProvider.notifier).setValue(GameType.nte);
      expect(container.read(modFilterProvider), ModFilter.all);
      container.read(charactersProvider.notifier).setValue(const []);
      expect(shown(), isEmpty);
    },
  );

  test('modConflictsProvider follows the mods and the mode', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(charactersProvider.notifier).setValue([
      CharacterInfo(
        id: 'all',
        name: 'All',
        skins: [
          mod('Red', character: 'mina', on: true),
          mod('Blue', character: 'mina', on: true),
        ],
      ),
    ]);

    expect(container.read(modConflictsProvider), isEmpty);
    container
        .read(activationModeProvider.notifier)
        .setValue(ActivationMode.multi);
    expect(container.read(modConflictsProvider).single.names, ['Red', 'Blue']);
  });
}

class _Updates extends ModUpdatesNotifier {
  @override
  Future<Map<String, ModUpdate>> build() async => {
    'HUD Clean': ModUpdate(
      modId: 1,
      name: 'HUD Clean',
      files: [
        GameBananaFile(
          name: 'hud.zip',
          size: 1,
          downloadUrl: '',
          addedAt: DateTime(2026),
        ),
      ],
    ),
  };
}
