import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/deadlock/deadlock_manager.dart';
import 'package:modlinq/games/silver_palace/silver_palace_detection.dart';
import 'package:modlinq/games/silver_palace/silver_palace_manager.dart';
import 'package:modlinq/models/character_info.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/mod_manager_service.dart';
import 'package:modlinq/services/mod_profiles.dart';
import 'package:modlinq/services/nte_mod_manager.dart';
import 'package:modlinq/services/nte_mods_adapter.dart';
import 'package:modlinq/utils/bulk_mods_provider.dart';
import 'package:modlinq/utils/shown_mods_provider.dart';
import 'package:modlinq/utils/state_providers.dart';

/// Counts the writes a batch may only do once.
class _CountingConfig extends ConfigService {
  _CountingConfig(super.prefs, {super.configDirectory});

  int writes = 0;
  bool savesSlots = true;

  @override
  Future<bool> setModsActive(
    String gameKey,
    Iterable<String> names,
    bool active,
  ) {
    writes++;
    return super.setModsActive(gameKey, names, active);
  }

  @override
  Future<bool> setEnabledModsOf(String gameKey, List<String> modNames) {
    writes++;
    return super.setEnabledModsOf(gameKey, modNames);
  }

  @override
  Future<bool> setNteEnabledMods(List<String> modNames) {
    writes++;
    return super.setNteEnabledMods(modNames);
  }

  @override
  Future<bool> setDeadlockSlots(Map<String, int> slots) async {
    writes++;
    return savesSlots && await super.setDeadlockSlots(slots);
  }

  @override
  Future<bool> setModGroups(
    String gameKey,
    Iterable<String> names,
    String? groupId,
  ) {
    writes++;
    return super.setModGroups(gameKey, names, groupId);
  }
}

/// Counts the F10s instead of pressing them.
class _CountingManager extends ModManagerService {
  _CountingManager(super.config, super.container);

  int reloads = 0;

  @override
  Future<bool> reloadGameIfWanted() async {
    reloads++;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late String library;
  late _CountingConfig config;
  late _CountingManager manager;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('bulk_mods_');
    library = p.join(tmp.path, 'library');
    Directory(library).createSync();
    config = _CountingConfig(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
    container = ProviderContainer(
      overrides: [
        configServiceProvider.overrideWith((ref) async => config),
        modManagerServiceProvider.overrideWith((ref) async => manager),
      ],
    );
    manager = _CountingManager(config, container);
  });

  tearDown(() {
    container.dispose();
    tmp.deleteSync(recursive: true);
  });

  void addMod(String name, [List<String> files = const ['mod.ini']]) {
    for (final file in files) {
      File(p.join(library, name, file))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('$name $file');
    }
  }

  void chmod(String mode, String path) =>
      expect(Process.runSync('chmod', [mode, path]).exitCode, 0);

  Future<void> select(GameType game) async {
    expect(await config.setCurrentGame(game.key), isTrue);
    container.read(selectedGameProvider.notifier).setValue(game);
  }

  void show(List<ModInfo> mods) => container
      .read(charactersProvider.notifier)
      .setValue([CharacterInfo(id: 'all', name: 'All', skins: mods)]);

  void multi() => container
      .read(activationModeProvider.notifier)
      .setValue(ActivationMode.multi);

  BulkMods bulk() => container.read(bulkModsProvider);

  group('linked games', () {
    late String links;

    setUp(() async {
      links = p.join(tmp.path, 'efmi', 'Mods');
      await config.setXxmiPaths('endfield', library, links);
      await select(GameType.endfield);
    });

    Set<String> linked() => {
      if (Directory(links).existsSync())
        for (final entry in Directory(links).listSync(followLinks: false))
          if (entry is Link) p.basename(entry.path),
    };

    void load() {
      final tags = config.modCharacterTags;
      final on = linked();
      show([
        for (final entry in Directory(library).listSync())
          if (!p.basename(entry.path).startsWith('.'))
            ModInfo(
              id: p.basename(entry.path),
              name: p.basename(entry.path),
              characterId: tags[p.basename(entry.path)] ?? 'unknown',
              isActive: on.contains(p.basename(entry.path)),
            ),
      ]);
    }

    test('a batch is one write, and a missing mod does not stop it', () async {
      for (final name in ['A', 'B', 'C']) {
        addMod(name);
      }
      load();
      Directory(p.join(library, 'B')).deleteSync(recursive: true);

      final on = await bulk().setActive(['A', 'B', 'C', 'A', 'Ghost'], true);

      expect(on.done, ['A', 'C']);
      expect(on.failed, {
        'B': 'Mod is no longer in the library',
        'Ghost': 'Mod is no longer in the library',
      });
      expect(on.refused, isEmpty);
      expect(on.reloaded, isTrue);
      expect(manager.reloads, 1);
      expect(linked(), {'A', 'C'});
      expect(config.activeMods, ['A', 'C']);
      expect(config.writes, 1);

      load();
      final off = await bulk().setActive(['A', 'C'], false);
      expect(off.done, ['A', 'C']);
      expect(linked(), isEmpty);
      expect(config.activeMods, isEmpty);
      expect(config.writes, 2);
    });

    test(
      'single mode refuses two mods of one character and names them',
      () async {
        for (final name in ['A', 'B', 'C', 'D']) {
          addMod(name);
        }
        expect(
          await config.setModGroups('endfield', ['A', 'B', 'D'], 'rossi'),
          isTrue,
        );
        load();
        config.writes = 0;

        final result = await bulk().setActive(['A', 'C', 'B'], true);

        expect(result.refused.single.key, 'rossi');
        expect(result.refused.single.names, ['A', 'B']);
        expect(result.done, isEmpty);
        expect(result.failed, isEmpty);
        expect(linked(), isEmpty);
        expect(config.writes, 0);

        multi();
        expect((await bulk().setActive(['A', 'C', 'B'], true)).done, [
          'A',
          'C',
          'B',
        ]);
        expect(linked(), {'A', 'B', 'C'});
      },
    );

    test(
      'single mode switches off what the character wore, not the rest',
      () async {
        for (final name in ['Old', 'New', 'Other', 'Hud', 'Map']) {
          addMod(name);
        }
        expect(
          await config.setModGroups('endfield', ['Old', 'New'], 'rossi'),
          isTrue,
        );
        expect(
          await config.setModGroups('endfield', ['Other'], 'perlica'),
          isTrue,
        );
        load();
        multi();
        expect(
          (await bulk().setActive(['Old', 'Other', 'Hud'], true)).failed,
          isEmpty,
        );
        load();
        container
            .read(activationModeProvider.notifier)
            .setValue(ActivationMode.single);

        final result = await bulk().setActive(['New', 'Map'], true);

        expect(result.done, ['New', 'Map']);
        expect(manager.reloads, 2);
        expect(linked(), {'New', 'Other', 'Hud', 'Map'});
        expect(config.activeMods.toSet(), {'New', 'Other', 'Hud', 'Map'});
      },
    );

    test(
      'a character that keeps its old mod does not get a second one',
      () async {
        addMod('Old');
        addMod('New');
        expect(
          await config.setModGroups('endfield', ['Old', 'New'], 'rossi'),
          isTrue,
        );
        load();
        expect((await bulk().setActive(['Old'], true)).done, ['Old']);
        load();
        chmod('555', links);

        final result = await bulk().setActive(['New'], true);
        chmod('755', links);

        expect(result.done, isEmpty);
        expect(result.failed, {'New': 'Could not switch off "Old"'});
        expect(linked(), {'Old'});
        expect(config.activeMods, ['Old']);
      },
      skip: Platform.isWindows,
    );

    test('switching off leaves the ini files of mods that were off', () async {
      expect(await config.setPersistModSettings(false), isTrue);
      addMod('On');
      addMod('Off');
      const ini = '[Constants]\nglobal persist \$swap = 3\n';
      for (final name in ['On', 'Off']) {
        File(p.join(library, name, 'mod.ini')).writeAsStringSync(ini);
      }
      load();
      expect((await bulk().setActive(['On'], true)).done, ['On']);

      expect((await bulk().setActive(['On', 'Off'], false)).done, [
        'On',
        'Off',
      ]);

      expect(File(p.join(library, 'Off', 'mod.ini')).readAsStringSync(), ini);
      expect(
        File(p.join(library, 'On', 'mod.ini')).readAsStringSync(),
        isNot(ini),
      );
    });

    test(
      'a batch keeps the live values of every mod it switches off',
      () async {
        addMod('A');
        addMod('B');
        load();
        expect((await bulk().setActive(['A', 'B'], true)).done, ['A', 'B']);
        File(p.join(tmp.path, 'efmi', 'd3dx_user.ini')).writeAsStringSync(
          '[Constants]\n'
          r'$\mods\a\mod.ini\swap = 2'
          '\n'
          r'$\mods\b\sub\mod.ini\hat = 1'
          '\n'
          r'$\mods\other\mod.ini\hat = 7'
          '\n',
        );

        expect((await bulk().setActive(['A', 'B'], false)).done, ['A', 'B']);

        expect(config.getModPersistState('A'), {r'$\mods\a\mod.ini\swap': '2'});
        expect(config.getModPersistState('B'), {
          r'$\mods\b\sub\mod.ini\hat': '1',
        });
        expect(config.getModPersistState('other'), isNull);
      },
    );

    test('a game switch halfway does not touch the new game', () async {
      addMod('A');
      final other = File(p.join(tmp.path, 'zzmi', 'd3dx_user.ini'))
        ..parent.createSync()
        ..writeAsStringSync(r'$\mods\a\mod.ini\swap = 2');
      await config.setXxmiPaths(
        'zzz',
        p.join(tmp.path, 'zzz'),
        p.join(tmp.path, 'zzmi', 'Mods'),
      );
      expect(await config.setPersistModSettings(false), isTrue);

      final running = manager.setModsActive(['A'], true);
      expect(await config.setCurrentGame('zzz'), isTrue);

      expect(await running, isEmpty);
      expect(linked(), {'A'});
      expect(other.readAsStringSync(), r'$\mods\a\mod.ini\swap = 2');
      expect(manager.reloads, 0);
      expect(config.activeMods, isEmpty);
      expect(await config.setCurrentGame('endfield'), isTrue);
      expect(config.activeMods, ['A']);
    });

    test('nothing is switched once another game is selected', () async {
      addMod('A');
      load();
      expect(await config.setCurrentGame('zzz'), isTrue);

      final result = await bulk().setActive(['A'], true);

      expect(result.done, isEmpty);
      expect(result.failed.keys, ['A']);
      expect(linked(), isEmpty);
    });

    test('mods can be deleted before the game folder is set', () async {
      addMod('A');
      load();
      await config.setXxmiPaths('endfield', library, '');

      expect((await bulk().setActive(['A'], true)).failed.keys, ['A']);
      expect((await bulk().delete(['A'])).done, ['A']);
      expect(Directory(library).listSync(), isEmpty);
    });

    test('delete takes the links first and forgets the mods', () async {
      for (final name in ['A', 'B', 'Kept']) {
        addMod(name);
        expect(await config.addFavoriteMod(name), isTrue);
      }
      expect(
        await config.setModGroups('endfield', ['A', 'Kept'], 'rossi'),
        isTrue,
      );
      await config.setMarketplaceInstalled('endfield', 1, true, name: 'A');
      await config.setMarketplaceInstalled('endfield', 2, true, name: 'Kept');
      load();
      multi();
      expect((await bulk().setActive(['A', 'Kept'], true)).done, ['A', 'Kept']);
      load();

      final result = await bulk().delete(['A', 'B', 'Ghost']);

      expect(result.done, ['A', 'B']);
      expect(result.failed, {'Ghost': 'Mod is no longer in the library'});
      expect(Directory(library).listSync().map((e) => p.basename(e.path)), [
        'Kept',
      ]);
      expect(linked(), {'Kept'});
      expect(config.activeMods, ['Kept']);
      expect(config.favoriteMods, ['Kept']);
      expect(config.modCharacterTags, {'Kept': 'rossi'});
      expect(config.marketplaceInstalls('endfield'), {'2': 'Kept'});
    });

    test('a mod whose link stays is not deleted', () async {
      addMod('A');
      load();
      expect((await bulk().setActive(['A'], true)).done, ['A']);
      expect(await config.addFavoriteMod('A'), isTrue);
      load();
      chmod('555', links);

      final result = await bulk().delete(['A']);
      chmod('755', links);

      expect(result.done, isEmpty);
      expect(result.failed, {'A': 'Could not remove its link from the game'});
      expect(File(p.join(library, 'A', 'mod.ini')).existsSync(), isTrue);
      expect(config.favoriteMods, ['A']);
    }, skip: Platform.isWindows);

    test(
      'a library that cannot be written keeps every mod whole',
      () async {
        addMod('A', ['mod.ini', 'a.dds', 'b.dds']);
        load();
        chmod('555', library);

        final result = await bulk().delete(['A']);
        chmod('755', library);

        expect(result.done, isEmpty);
        expect(result.failed.keys, ['A']);
        expect(Directory(p.join(library, 'A')).listSync(), hasLength(3));
      },
      skip: Platform.isWindows,
    );

    test('a mod is deleted whole or not at all', () async {
      addMod('Stubborn', ['mod.ini', 'sub/a.dds']);
      addMod('Held', ['mod.ini', 'a.dds']);
      load();
      chmod('555', p.join(library, 'Stubborn', 'sub'));
      chmod('555', p.join(library, 'Held'));

      final result = await bulk().delete(['Stubborn', 'Held']);
      expect(Process.runSync('chmod', ['-R', '755', library]).exitCode, 0);

      expect(result.done, ['Stubborn']);
      expect(result.failed.keys, ['Held']);
      expect(Directory(p.join(library, 'Stubborn')).existsSync(), isFalse);
      expect(Directory(p.join(library, 'Held')).listSync(), hasLength(2));
      expect(await manager.scanMods(), ['Held']);
    }, skip: Platform.isWindows);

    test('a name that leaves the library is never deleted', () async {
      addMod('A');
      final outside = Directory(p.join(tmp.path, 'outside'))..createSync();
      show([
        for (final name in ['', '.', '..', '../outside', outside.path])
          ModInfo(
            id: name,
            name: name,
            characterId: 'unknown',
            isActive: false,
          ),
      ]);

      final result = await bulk().delete([
        '',
        '.',
        '..',
        '../outside',
        outside.path,
      ]);

      expect(result.done, isEmpty);
      expect(result.failed, hasLength(5));
      expect(outside.existsSync(), isTrue);
      expect(File(p.join(library, 'A', 'mod.ini')).existsSync(), isTrue);
    });

    test('a deleted mod leaves the profiles, a kept one does not', () async {
      for (final name in ['A', 'B', 'C']) {
        addMod(name);
      }
      load();
      final profiles = ModProfiles(
        current: 'Main',
        selections: const {
          'Main': ['A', 'B'],
          'Test': ['A', 'C'],
        },
      );
      expect(
        await config.setModProfilesOf('endfield', profiles.toJson()),
        isTrue,
      );

      expect((await bulk().delete(['A', 'Ghost'])).done, ['A']);
      expect(
        ModProfiles.fromJson(config.modProfilesOf('endfield')).selections,
        {
          'Main': ['B'],
          'Test': ['C'],
        },
      );

      // Not readable, so not overwritten either.
      expect(await config.setModProfilesOf('endfield', '{"new":1}'), isTrue);
      load();
      expect((await bulk().delete(['B'])).done, ['B']);
      expect(config.modProfilesOf('endfield'), '{"new":1}');
    });

    test(
      'single mode refuses a profile with two mods of a character',
      () async {
        for (final name in ['A', 'B', 'C', 'Hud', 'Map']) {
          addMod(name);
        }
        expect(
          await config.setModGroups('endfield', ['A', 'B'], 'rossi'),
          isTrue,
        );
        load();
        expect((await bulk().setActive(['C'], true)).done, ['C']);
        load();
        final profiles = ModProfiles(
          current: 'Main',
          selections: const {
            'Main': [],
            'Both': ['A', 'B', 'Hud', 'Map'],
            'One': ['A', 'Gone', 'Hud'],
          },
        );
        expect(
          await config.setModProfilesOf('endfield', profiles.toJson()),
          isTrue,
        );
        manager.reloads = 0;

        final refused = await bulk().switchProfile(profiles, 'Both');

        expect(refused.refused.single.names, unorderedEquals(['A', 'B']));
        expect(refused.profiles.current, 'Main');
        expect(refused.active, {'C'});
        expect(linked(), {'C'});
        expect(config.modProfilesOf('endfield'), profiles.toJson());
        expect(manager.reloads, 0);

        container.read(savedActiveModsProvider.notifier).setValue(['Map']);
        final one = await bulk().switchProfile(profiles, 'One');
        expect(one.refused, isEmpty);
        expect(one.missing, ['Gone']);
        expect(one.failed, isEmpty);
        expect(one.profiles.current, 'One');
        expect(one.profiles.selections['Main'], ['C', 'Map']);
        expect(one.reloaded, isTrue);
        expect(manager.reloads, 1);
        expect(linked(), {'A', 'Hud'});

        multi();
        final both = await bulk().switchProfile(one.profiles, 'Both');
        expect(both.active, {'A', 'B', 'Hud', 'Map'});
        await expectLater(
          bulk().switchProfile(profiles, 'Nowhere'),
          throwsArgumentError,
        );
      },
    );

    test(
      'assigning is one write, and unknown takes the character away',
      () async {
        for (final name in ['A', 'B', 'C']) {
          addMod(name);
        }
        expect(await config.setModGroups('endfield', ['C'], 'rossi'), isTrue);
        load();
        config.writes = 0;

        final result = await bulk().assign(['A', 'B', 'Ghost'], 'perlica');

        expect(result.done, ['A', 'B']);
        expect(result.failed.keys, ['Ghost']);
        expect(config.modCharacterTags, {
          'A': 'perlica',
          'B': 'perlica',
          'C': 'rossi',
        });
        expect(config.writes, 1);

        expect((await bulk().assign(['A', 'C'], 'unknown')).done, ['A', 'C']);
        expect(config.modCharacterTags, {'B': 'perlica'});
        await expectLater(bulk().assign(['A'], ''), throwsArgumentError);
        await expectLater(bulk().assign(['A'], 'all'), throwsArgumentError);
      },
    );
  });

  group('Silver Palace', () {
    late String game;
    late String pakMods;

    setUp(() async {
      game = p.join(tmp.path, 'Silver Palace');
      pakMods = p.join(game, 'SilverPalace', 'Content', 'Paks', SilverPalaceDetection.modFolderName);
      Directory(p.dirname(pakMods)).createSync(recursive: true);
      File(
          p.join(
            game,
            'SilverPalace',
            'Binaries',
            'Win64',
            SilverPalaceDetection.shippingExe,
          ),
        )
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('exe');
      expect(await config.setGamePathOf('sp', game), isTrue);
      expect(await config.setLibraryPathOf('sp', library), isTrue);
      await select(GameType.silverPalace);
      multi();
    });

    void load() => show(
      NteModsAdapter(SilverPalaceModManager.fromConfig(config)!).listMods(),
    );

    bool inGame(String path) => File(p.join(pakMods, path)).existsSync();

    test('switches the pak files, with one write each way', () async {
      addMod('A', ['a.pak']);
      addMod('B', ['b.pak', 'b.utoc']);
      addMod('Dll', ['x.pak', 'x.dll']);
      load();

      final on = await bulk().setActive(['A', 'B', 'Dll'], true);

      expect(on.done, ['A', 'B']);
      expect(on.failed, {'Dll': SilverPalaceModManager.dllRefusal});
      expect(inGame('A/a.pak') && inGame('B/b.pak'), isTrue);
      expect(Directory(p.join(pakMods, 'Dll')).existsSync(), isFalse);
      expect(config.enabledModsOf('sp'), ['A', 'B']);
      expect(config.writes, 1);

      load();
      final off = await bulk().setActive(['A', 'B'], false);
      expect(off.done, ['A', 'B']);
      expect(inGame('A/a.pak') || inGame('B/b.pak'), isFalse);
      expect(config.enabledModsOf('sp'), isEmpty);
      expect(config.writes, 2);
    });

    test(
      'one mod that cannot be copied does not stop the others',
      () async {
        addMod('A', ['a.pak']);
        addMod('Bad', ['bad.pak']);
        addMod('C', ['c.pak']);
        load();
        chmod('000', p.join(library, 'Bad', 'bad.pak'));

        final result = await bulk().setActive(['A', 'Bad', 'C'], true);

        expect(result.done, ['A', 'C']);
        expect(result.failed.keys, ['Bad']);
        expect(inGame('A/a.pak') && inGame('C/c.pak'), isTrue);
      },
      skip: Platform.isWindows,
    );

    test('a mod the game still holds stays in the library', () async {
      for (final name in ['A', 'Held']) {
        addMod(name, ['$name.pak']);
        expect(await config.setModCategoryOf('sp', name, 'Hats'), isTrue);
      }
      expect(await config.setFavoriteModsOf('sp', ['A', 'Held']), isTrue);
      load();
      expect((await bulk().setActive(['A', 'Held'], true)).done, ['A', 'Held']);
      load();
      chmod('555', p.join(pakMods, 'Hats', 'Held'));

      final result = await bulk().delete(['A', 'Held']);
      chmod('755', p.join(pakMods, 'Hats', 'Held'));

      expect(result.done, ['A']);
      expect(result.failed.keys, ['Held']);
      expect(File(p.join(library, 'Held', 'Held.pak')).existsSync(), isTrue);
      expect(Directory(p.join(library, 'A')).existsSync(), isFalse);
      expect(config.modCategoriesOf('sp'), {'Held': 'Hats'});
      expect(config.favoriteModsOf('sp'), ['Held']);
      expect(manager.reloads, 0);
    }, skip: Platform.isWindows);

    test(
      'half a mod in the game counts as off, and goes with the mod',
      () async {
        for (final name in ['A', 'B']) {
          addMod(name, ['$name.pak', '$name.ucas']);
        }
        load();
        expect((await bulk().setActive(['A', 'B'], true)).done, ['A', 'B']);
        File(p.join(pakMods, 'A', 'A.ucas')).deleteSync();
        File(p.join(pakMods, 'B', 'B.ucas')).deleteSync();
        load();
        expect(
          container.read(loadedModsProvider).any((mod) => mod.isActive),
          isFalse,
        );

        expect((await bulk().delete(['A'])).done, ['A']);
        expect((await bulk().setActive(['B'], false)).done, ['B']);

        expect(inGame('A/A.pak') || inGame('B/B.pak'), isFalse);
        expect(config.enabledModsOf('sp'), isEmpty);
      },
    );

    test('assigning moves the mods that are on', () async {
      addMod('On', ['on.pak']);
      addMod('Off', ['off.pak']);
      load();
      expect((await bulk().setActive(['On'], true)).done, ['On']);
      load();
      config.writes = 0;

      final result = await bulk().assign(['On', 'Off'], 'Hats');

      expect(result.done, ['On', 'Off']);
      expect(config.modCategoriesOf('sp'), {'On': 'Hats', 'Off': 'Hats'});
      expect(config.writes, 1);
      expect(inGame('Hats/On/on.pak'), isTrue);
      expect(inGame('On/on.pak'), isFalse);
      expect(Directory(p.join(pakMods, 'Hats', 'Off')).existsSync(), isFalse);
    });

    test('without the game folder every mod says so', () async {
      addMod('A', ['a.pak']);
      load();
      expect(await config.setGamePathOf('sp', ''), isTrue);

      for (final result in [
        await bulk().setActive(['A'], true),
        await bulk().assign(['A'], 'Hats'),
        await bulk().delete(['A']),
      ]) {
        expect(result.done, isEmpty);
        expect(result.failed, {'A': 'Set the game folder in settings first'});
      }
      expect(Directory(p.join(library, 'A')).existsSync(), isTrue);
    });
  });

  group('NTE', () {
    setUp(() async {
      final game = p.join(tmp.path, 'nte');
      final inner = p.join(game, 'Client', 'WindowsNoEditor', 'HT');
      for (final file in [
        p.join(inner, 'Binaries', 'Win64', 'HTGame.exe'),
        p.join(inner, 'Content', 'Paks', 'global.ucas'),
        p.join(inner, 'Content', 'Paks', 'global.utoc'),
        p.join(game, 'NTEGlobalLauncher.exe'),
        p.join(game, 'NTEGlobal', 'NTEGlobalGame.exe'),
        p.join(game, 'NTEGlobal', 'NTEGlobalLauncher.exe'),
        p.join(game, 'NTEGlobal', 'NTEGlobalUpdate.exe'),
      ]) {
        File(file)
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('x');
      }
      expect(await config.setNteGamePath(game), isTrue);
      expect(await config.setNteLibraryPath(library), isTrue);
      await select(GameType.nte);
      multi();
    });

    test('switches several mods with one write', () async {
      addMod('A', ['a.pak']);
      addMod('B', ['b.pak']);
      final nte = NteModManager.fromConfig(config)!;
      show(NteModsAdapter(nte).listMods());

      final on = await bulk().setActive(['A', 'B'], true);

      // The loader is missing and its files are not there to install it.
      expect(on.done, ['A', 'B']);
      expect(on.failed.keys, [NteModManager.loaderResultKey]);
      expect(nte.listMods().every((mod) => mod.enabled), isTrue);
      expect(config.nteEnabledMods, ['A', 'B']);
      expect(config.writes, 1);

      show(NteModsAdapter(nte).listMods());
      expect((await bulk().setActive(['A', 'B'], false)).failed, isEmpty);
      expect(nte.listMods().any((mod) => mod.enabled), isFalse);
      expect(config.nteEnabledMods, isEmpty);
    });
  });

  group('Deadlock', () {
    late String addons;
    late DeadlockModManager deadlock;

    setUp(() async {
      final game = p.join(tmp.path, 'Deadlock');
      addons = p.join(game, 'game', 'citadel', 'addons');
      File(p.join(game, 'game', 'citadel', 'gameinfo.gi'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          '"GameInfo"\n{\n\tFileSystem\n\t{\n\t\tSearchPaths\n\t\t{\n'
          '\t\t\tGame\t\t\t\tcitadel\n\t\t}\n\t}\n}\n',
        );
      expect(await config.setDeadlockGamePath(game), isTrue);
      expect(await config.setDeadlockLibraryPath(library), isTrue);
      deadlock = DeadlockModManager.fromConfig(config)!;
      await select(GameType.deadlock);
      multi();
    });

    void load() => show(NteModsAdapter(deadlock).listMods());

    List<String> files() => [
      if (Directory(addons).existsSync())
        for (final file in Directory(addons).listSync()) p.basename(file.path),
    ]..sort();

    test('every mod gets a slot of its own, with one write', () async {
      for (final name in ['A', 'B', 'C']) {
        addMod(name, ['${name}_dir.vpk', '${name}_000.vpk']);
      }
      load();

      expect((await bulk().setActive(['A', 'B', 'C'], true)).done, [
        'A',
        'B',
        'C',
      ]);

      expect(config.deadlockSlots, {'A': 1, 'B': 2, 'C': 3});
      expect(files(), hasLength(6));
      expect(config.writes, 1);

      load();
      expect((await bulk().setActive(['A', 'C'], false)).done, ['A', 'C']);
      expect(config.deadlockSlots, {'B': 2});
      expect(files(), ['pak02_000.vpk', 'pak02_dir.vpk']);
      expect(config.writes, 2);
    });

    test('mods beyond the last slot are named, the others go in', () async {
      addMod('A', ['A_dir.vpk']);
      addMod('B', ['B_dir.vpk']);
      expect(
        await config.setDeadlockSlots({
          for (var slot = 1; slot <= 98; slot++) 'taken$slot': slot,
        }),
        isTrue,
      );
      load();

      final result = await bulk().setActive(['A', 'B'], true);

      expect(result.done, ['A']);
      expect(result.failed, {
        'B': 'Deadlock only loads 99 mods at once, disable one first',
      });
      expect(files(), ['pak99_dir.vpk']);
      expect(config.deadlockSlots['A'], 99);
      expect(config.deadlockSlots, isNot(contains('B')));
    });

    test(
      'a copy that breaks off leaves neither files nor a slot',
      () async {
        addMod('A', ['A_dir.vpk']);
        addMod('Bad', ['Bad_000.vpk', 'Bad_dir.vpk']);
        addMod('C', ['C_dir.vpk']);
        load();
        chmod('000', p.join(library, 'Bad', 'Bad_dir.vpk'));

        final result = await bulk().setActive(['A', 'Bad', 'C'], true);

        expect(result.done, ['A', 'C']);
        expect(result.failed.keys, ['Bad']);
        expect(config.deadlockSlots, {'A': 1, 'C': 3});
        expect(files(), ['pak01_dir.vpk', 'pak03_dir.vpk']);
      },
      skip: Platform.isWindows,
    );

    test('a mod that is on already is not copied again', () async {
      addMod('On', ['On_dir.vpk']);
      addMod('Off', ['Off_dir.vpk']);
      load();
      expect((await bulk().setActive(['On'], true)).done, ['On']);
      load();
      chmod('000', p.join(library, 'On', 'On_dir.vpk'));

      final result = await bulk().setActive(['On', 'Off'], true);

      expect(result.done, ['On', 'Off']);
      expect(files(), ['pak01_dir.vpk', 'pak02_dir.vpk']);
    }, skip: Platform.isWindows);

    test('nothing is copied while its slot cannot be stored', () async {
      addMod('A', ['A_dir.vpk']);
      load();
      config.savesSlots = false;

      final result = await bulk().setActive(['A'], true);

      expect(result.done, isEmpty);
      expect(result.failed, {'A': 'Could not save the change'});
      expect(files(), isEmpty);
    });

    test('delete frees the slot of a mod whose files are gone', () async {
      addMod('A', ['A_dir.vpk']);
      load();
      expect((await bulk().setActive(['A'], true)).done, ['A']);
      File(p.join(addons, 'pak01_dir.vpk')).deleteSync();
      load();

      expect((await bulk().delete(['A'])).done, ['A']);
      expect(config.deadlockSlots, isEmpty);
      expect(Directory(library).listSync(), isEmpty);
    });

    test('assigning only stores the hero', () async {
      addMod('A', ['A_dir.vpk']);
      load();

      expect((await bulk().assign(['A'], 'haze')).done, ['A']);
      expect(config.deadlockModCategories, {'A': 'haze'});
      expect(files(), isEmpty);
    });
  });
}
