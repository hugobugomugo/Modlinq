import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/integrity/library_hashes.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/packs/game_removal.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/game_process_watch.dart';
import 'package:modlinq/services/mod_manager_service.dart';
import 'package:modlinq/services/nte_mod_manager.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// Everything Modlinq itself does to a library keeps the hash records in
/// step, so a later check only reports what somebody else changed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late LibraryHashStore store;
  late ConfigService config;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('hash_hooks_');
    store = LibraryHashStore(p.join(tmp.path, 'hashes'));
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
      libraryHashes: store,
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  String write(String path, String content) {
    File(p.join(tmp.path, path))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    return p.join(tmp.path, path);
  }

  Future<Map<String, Map<String, String>>> recorded(String key) async {
    await store.idle(key);
    final records = LibraryRecords.readSync(store.fileOf(key), key);
    return {
      for (final MapEntry(key: name, value: record) in records.mods.entries)
        name: {for (final file in record.files) file.path: file.sha256},
    };
  }

  String sumOf(String content) => '${sha256.convert(content.codeUnits)}';

  group('pak library', () {
    late NteModManager manager;

    setUp(() async {
      expect(await config.setNteGamePath(p.join(tmp.path, 'game')), isTrue);
      expect(
        await config.setNteLibraryPath(p.join(tmp.path, 'library')),
        isTrue,
      );
      manager = NteModManager.fromConfig(config)!;
    });

    test('import, rename and delete', () async {
      write('src/Skin/a.pak', 'one');
      final zip = p.join(tmp.path, 'Zipped.zip');
      File(zip).writeAsBytesSync(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile.string('z.pak', 'zip')),
        ),
      );

      final imported = await manager.import([
        p.join(tmp.path, 'src', 'Skin'),
        zip,
      ], skipped: {});
      expect(imported, hasLength(2));
      expect(await recorded('nte'), {
        'Skin': {'a.pak': sumOf('one')},
        'Zipped': {'z.pak': sumOf('zip')},
      });

      expect((await manager.rename('Skin', 'Coat')).name, 'Coat');
      await manager.delete('Zipped');
      expect(await recorded('nte'), {
        'Coat': {'a.pak': sumOf('one')},
      });
    });

    test('an update records the new files under the old name', () async {
      write('src/Skin/a.pak', 'one');
      write('src/Skin (update)/a.pak', 'two');
      for (final name in ['Skin', 'Skin (update)']) {
        expect(
          await manager.import([p.join(tmp.path, 'src', name)], skipped: {}),
          hasLength(1),
        );
      }

      manager.library.replaceMod('Skin', 'Skin (update)');

      expect(await recorded('nte'), {
        'Skin': {'a.pak': sumOf('two')},
      });
    });
  });

  group('linked library', () {
    late String library;
    late ProviderContainer container;
    late ModManagerService manager;

    setUp(() async {
      library = p.join(tmp.path, 'library');
      Directory(library).createSync();
      expect(
        await config.setZzzPaths(library, p.join(tmp.path, 'Mods')),
        isTrue,
      );
      container = ProviderContainer();
      manager = ModManagerService(config, container);
    });
    tearDown(() => container.dispose());

    Future<void> import(String name, String ini) async {
      write('src/$name/mod.ini', ini);
      final (imported, _) = await manager.importMods([
        p.join(tmp.path, 'src', name),
      ]);
      expect(imported, [name]);
    }

    test('import, rename and delete', () async {
      await import('A', 'a');
      await import('B', 'b');
      expect(await manager.renameMod('A', 'Coat'), isTrue);
      expect(await manager.deleteMod('B'), isTrue);

      expect(await recorded('zzz'), {
        'Coat': {'mod.ini': sumOf('a')},
      });
    });

    test('an import belongs to the game it started in', () async {
      write('src/A/mod.ini', 'a');
      final pending = manager.importMods([p.join(tmp.path, 'src', 'A')]);
      expect(await config.setCurrentGame('ww'), isTrue);
      final _ = await pending;

      expect((await recorded('zzz')).keys, ['A']);
      expect(await recorded('ww'), isEmpty);
    });

    test(
      'persist values Modlinq writes into an ini are not a change',
      () async {
        const ini = '[Constants]\nglobal persist \$swap = 3\n';
        await import('Skin', ini);
        final onDisk = File(p.join(library, 'Skin', 'mod.ini'));

        // Persist off: switching the mod off resets its values.
        expect(await config.setPersistModSettings(false), isTrue);
        expect(await manager.activateMod('Skin', reload: false), isTrue);
        expect(await manager.deactivateMod('Skin', reload: false), isTrue);
        final reset = onDisk.readAsStringSync();
        expect(reset, isNot(ini));
        expect((await recorded('zzz'))['Skin'], {'mod.ini': sumOf(reset)});

        // Persist on: switching it on writes the remembered values back.
        expect(await config.setPersistModSettings(true), isTrue);
        await config.saveModPersistStates({
          'Skin': {r'$\mods\skin\mod.ini\swap': '7'},
        });
        expect(await manager.activateMod('Skin', reload: false), isTrue);
        final restored = onDisk.readAsStringSync();
        expect(restored, contains('7'));
        expect((await recorded('zzz'))['Skin'], {'mod.ini': sumOf(restored)});
      },
    );

    test('an ini written by the keybind editor is not a change', () async {
      await import('Skin', 'key = a');
      final ini = File(p.join(library, 'Skin', 'mod.ini'))
        ..writeAsStringSync('key = b');

      manager.recordIniWrite('Skin', ini.path);

      expect((await recorded('zzz'))['Skin'], {'mod.ini': sumOf('key = b')});
    });
  });

  test('forgetting mods drops their records and keeps the others', () async {
    for (final name in ['A', 'B', 'C']) {
      write('library/$name/mod.ini', name);
      final dir = p.join(tmp.path, 'library', name);
      expect(await store.recordMod('zzz', dir), isTrue);
    }

    expect(await config.forgetMods('zzz', {'A', 'B'}), isTrue);

    expect((await recorded('zzz')).keys, ['C']);
  });

  test('removing a game drops its records only with its mods', () async {
    for (final keepMods in [true, false]) {
      final library = p.join(tmp.path, 'sp_library');
      write('sp_library/Skin/a.pak', 'one');
      expect(await config.setInstalledGames(['nte', 'sp']), isTrue);
      expect(await config.setLibraryPathOf('sp', library), isTrue);
      expect(await store.recordMod('sp', p.join(library, 'Skin')), isTrue);

      final report = await GameRemoval(
        config: config,
        store: PackStore(p.join(tmp.path, 'packs')),
        processes: GameProcessWatch(
          supported: true,
          list: (_) async => ProcessResult(0, 0, '', ''),
        ),
        protectedPaths: [p.join(tmp.path, 'appdata')],
        home: p.join(tmp.path, 'home'),
      ).remove(GameRegistry.of(GameType.silverPalace), keepMods: keepMods);

      expect(report.failed, isEmpty);
      expect(File(store.fileOf('sp')).existsSync(), keepMods);
    }
  });
}
