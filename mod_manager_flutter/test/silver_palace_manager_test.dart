import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/silver_palace/silver_palace_detection.dart';
import 'package:modlinq/games/silver_palace/silver_palace_manager.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/game_process_watch.dart';
import 'package:modlinq/services/marketplace_installer.dart';

const _dllRefusal =
    'DLL mods are not supported for Silver Palace: the game ships AntiCheatExpert';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late String gameRoot;
  late String libraryRoot;
  late ConfigService config;
  late SilverPalaceModManager manager;

  var gameRunning = false;

  String modsDir() =>
      p.join(gameRoot, 'SilverPalace', 'Content', 'Paks', 'ModlinqMods');

  String legacyDir() =>
      p.join(gameRoot, 'SilverPalace', 'Content', 'Paks', '~mods');

  GameProcessWatch watch() => GameProcessWatch(
    supported: true,
    list: (exe) async =>
        ProcessResult(0, 0, gameRunning ? '$exe  1234 Console' : '', ''),
  );

  String sourceMod(String name, List<String> files) {
    final dir = Directory(p.join(tmp.path, 'src', name))
      ..createSync(recursive: true);
    for (final file in files) {
      File(p.join(dir.path, file)).writeAsStringSync(file);
    }
    return dir.path;
  }

  Future<void> importOne(String name, List<String> files) async {
    final skipped = <String, String>{};
    final mods = await manager.import([sourceMod(name, files)], skipped: skipped);
    expect(skipped, isEmpty);
    expect(mods.single.name, name);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    gameRunning = false;
    tmp = Directory.systemTemp.createTempSync('sp_mgr_');
    gameRoot = p.join(tmp.path, 'Silver Palace');
    libraryRoot = p.join(tmp.path, 'library');

    Directory(p.join(gameRoot, 'SilverPalace', 'Content', 'Paks'))
        .createSync(recursive: true);
    File(p.join(
      gameRoot, 'SilverPalace', 'Binaries', 'Win64',
      SilverPalaceDetection.shippingExe,
    ))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('exe');

    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
    expect(await config.setGamePathOf('sp', gameRoot), isTrue);
    expect(await config.setLibraryPathOf('sp', libraryRoot), isTrue);

    manager = SilverPalaceModManager.fromConfig(config, processes: watch())!;
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('no manager without a valid game folder', () async {
    expect(await config.setGamePathOf('sp', ''), isTrue);
    expect(SilverPalaceModManager.fromConfig(config), isNull);

    expect(await config.setGamePathOf('sp', p.join(tmp.path, 'nowhere')), isTrue);
    expect(SilverPalaceModManager.fromConfig(config), isNull);
  });

  test('library defaults to silver_palace_mods in app data', () async {
    expect(await config.setLibraryPathOf('sp', ''), isTrue);
    expect(
      p.basename(SilverPalaceModManager.resolveLibraryPath(config)),
      'silver_palace_mods',
    );
  });

  test('enable copies pak, ucas and utoc into ~mods/<name>', () async {
    await importOne('RedRose_v2', ['a_P.pak', 'a_P.ucas', 'a_P.utoc']);

    final result = await manager.setEnabled('RedRose_v2', true);

    expect(result.applied, ['RedRose_v2']);
    for (final file in ['a_P.pak', 'a_P.ucas', 'a_P.utoc']) {
      expect(File(p.join(modsDir(), 'RedRose_v2', file)).existsSync(), isTrue);
    }
    expect(manager.listMods().single.enabled, isTrue);
    expect(config.enabledModsOf('sp'), ['RedRose_v2']);
  });

  test('disable removes ~mods/<name> and nothing else in ~mods', () async {
    await importOne('Skin', ['b_P.pak']);
    await manager.setEnabled('Skin', true);
    final foreign = File(p.join(modsDir(), 'Other_P.pak'))
      ..writeAsStringSync('hand placed');

    await manager.setEnabled('Skin', false);

    expect(Directory(p.join(modsDir(), 'Skin')).existsSync(), isFalse);
    expect(foreign.existsSync(), isTrue);
    expect(config.enabledModsOf('sp'), isEmpty);
  });

  test('import refuses a folder with a pak and winmm.dll', () async {
    final skipped = <String, String>{};
    final mods = await manager.import(
      [sourceMod('Injector', ['c_P.pak', 'winmm.dll'])],
      skipped: skipped,
    );

    expect(mods, isEmpty);
    expect(skipped.values.single, _dllRefusal);
    expect(manager.listMods(), isEmpty);
  });

  test('import refuses an ini-only folder with "not a pak mod"', () async {
    final skipped = <String, String>{};
    final mods = await manager.import(
      [sourceMod('Tweaks', ['Engine.ini'])],
      skipped: skipped,
    );

    expect(mods, isEmpty);
    expect(skipped.values.single, 'not a pak mod');
  });

  test('a dll dropped into the library by hand is never enabled', () async {
    await importOne('Sneaky', ['d_P.pak']);
    File(p.join(libraryRoot, 'Sneaky', 'dxgi.dll')).writeAsStringSync('x');

    final result = await manager.setEnabled('Sneaky', true);

    expect(result.errors['Sneaky'], _dllRefusal);
    expect(Directory(p.join(modsDir(), 'Sneaky')).existsSync(), isFalse);
  });

  test('syncWithIntent reinstalls an enabled mod after ~mods was wiped', () async {
    await importOne('Skin', ['b_P.pak']);
    await manager.setEnabled('Skin', true);
    Directory(modsDir()).deleteSync(recursive: true);

    final result = await manager.syncWithIntent();

    expect(result.applied, ['Skin']);
    expect(File(p.join(modsDir(), 'Skin', 'b_P.pak')).existsSync(), isTrue);
  });

  test('rename keeps enabled state, category and favorite', () async {
    await importOne('Old', ['e_P.pak']);
    await manager.setEnabled('Old', true);
    await manager.setCategory('Old', 'gratia');
    await manager.toggleFavorite('Old');

    final renamed = await manager.rename('Old', 'New');

    expect(renamed.enabled, isTrue);
    expect(renamed.category, 'gratia');
    expect(manager.isFavorite('New'), isTrue);
    expect(manager.isFavorite('Old'), isFalse);
    expect(config.enabledModsOf('sp'), ['New']);
    expect(Directory(p.join(modsDir(), 'gratia', 'Old')).existsSync(), isFalse);
    expect(File(p.join(modsDir(), 'gratia', 'New', 'e_P.pak')).existsSync(), isTrue);
  });

  test('delete removes library copy, installed copy and config entries', () async {
    await importOne('Gone', ['f_P.pak']);
    await manager.setEnabled('Gone', true);
    await manager.setCategory('Gone', 'alf');
    await manager.toggleFavorite('Gone');

    await manager.delete('Gone');

    expect(Directory(p.join(libraryRoot, 'Gone')).existsSync(), isFalse);
    expect(Directory(p.join(modsDir(), 'alf', 'Gone')).existsSync(), isFalse);
    expect(config.enabledModsOf('sp'), isEmpty);
    expect(config.favoriteModsOf('sp'), isEmpty);
    expect(config.modCategoriesOf('sp'), isEmpty);
  });

  test('a mod the game still holds is not deleted from the library', () async {
    await importOne('Held', ['h_P.pak']);
    await manager.setEnabled('Held', true);
    final installed = p.join(modsDir(), 'Held');
    void chmod(String mode) =>
        expect(Process.runSync('chmod', [mode, installed]).exitCode, 0);
    chmod('555');
    addTearDown(() => chmod('755'));

    await expectLater(
      manager.delete('Held'),
      throwsA(isA<FileSystemException>()),
    );

    expect(Directory(p.join(libraryRoot, 'Held')).existsSync(), isTrue);
    expect(config.enabledModsOf('sp'), ['Held']);
  }, skip: Platform.isWindows);

  test('a hand-installed ~mods folder of the same name keeps its files', () async {
    final mine = File(p.join(modsDir(), 'Skin', 'mine_P.pak'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('hand placed');
    await importOne('Skin', ['b_P.pak']);

    await manager.setEnabled('Skin', true);
    expect(mine.existsSync(), isTrue);
    expect(File(p.join(modsDir(), 'Skin', 'b_P.pak')).existsSync(), isTrue);

    await manager.setEnabled('Skin', false);
    expect(mine.existsSync(), isTrue);
    expect(File(p.join(modsDir(), 'Skin', 'b_P.pak')).existsSync(), isFalse);
  });

  test('enable leaves a same-named folder inside a hand-made pack alone', () async {
    final mine = File(p.join(modsDir(), 'MyPack', 'Skin', 'mine_P.pak'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('hand placed');
    await importOne('Skin', ['b_P.pak']);

    await manager.setEnabled('Skin', true);
    await manager.setEnabled('Skin', false);

    expect(mine.existsSync(), isTrue);
    expect(Directory(p.join(modsDir(), 'Skin')).existsSync(), isFalse);
  });

  test('a category with a path separator is refused', () async {
    await importOne('Skin', ['b_P.pak']);
    await expectLater(manager.setCategory('Skin', 'Other/Misc'), throwsArgumentError);
    expect(config.modCategoriesOf('sp'), isEmpty);
  });

  test('a dll-only mod gets the anti-cheat refusal, not "not a pak mod"', () async {
    final skipped = <String, String>{};
    final mods = await manager.import(
      [sourceMod('Hook', ['winmm.dll', 'hook.asi'])],
      skipped: skipped,
    );

    expect(mods, isEmpty);
    expect(skipped.values.single, _dllRefusal);
    expect(manager.listMods(), isEmpty);
  });

  test('a marketplace update replaces the installed pak', () async {
    await importOne('Skin', ['b_P.pak']);
    await manager.setEnabled('Skin', true);
    final zip = p.join(tmp.path, 'update.zip');
    File(zip).writeAsBytesSync(ZipEncoder().encode(
      Archive()..addFile(ArchiveFile.string('b_P.pak', 'new')),
    ));

    await MarketplaceInstaller.replaceInLibrary(manager, zip, 'Skin');

    expect(File(p.join(modsDir(), 'Skin', 'b_P.pak')).readAsStringSync(), 'new');
    expect(manager.listMods().single.enabled, isTrue);
  });

  group('migration to ModlinqMods', () {
    Future<void> seedLegacy() async {
      await importOne('Skin', ['b_P.pak']);
      await manager.setCategory('Skin', 'alf');
      expect(await config.setEnabledModsOf('sp', ['Skin']), isTrue);
      File(p.join(legacyDir(), 'alf', 'Skin', 'b_P.pak'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('b_P.pak');
    }

    test('moves an enabled copy to ModlinqMods/<category>', () async {
      await seedLegacy();
      final hand = File(p.join(legacyDir(), 'alf', 'mine_P.pak'))
        ..writeAsStringSync('hand');

      final _ = await manager.syncWithIntent();

      expect(File(p.join(modsDir(), 'alf', 'Skin', 'b_P.pak')).existsSync(), isTrue);
      expect(Directory(p.join(legacyDir(), 'alf', 'Skin')).existsSync(), isFalse);
      expect(hand.existsSync(), isTrue);
      expect(config.spModsFolderMigrated, isTrue);
    });

    test('empty ~mods category folders and ~mods itself are removed', () async {
      await seedLegacy();

      expect(await manager.migrateModsFolder(), isTrue);

      expect(Directory(legacyDir()).existsSync(), isFalse);
      expect(File(p.join(modsDir(), 'alf', 'Skin', 'b_P.pak')).existsSync(), isTrue);
    });

    test('runs once', () async {
      await seedLegacy();
      expect(await manager.migrateModsFolder(), isTrue);

      final later = File(p.join(legacyDir(), 'alf', 'Skin', 'b_P.pak'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('again');
      expect(await manager.migrateModsFolder(), isTrue);

      expect(later.existsSync(), isTrue);
    });

    test('a running game postpones it', () async {
      await seedLegacy();
      gameRunning = true;

      expect(await manager.migrateModsFolder(), isFalse);

      expect(config.spModsFolderMigrated, isFalse);
      expect(File(p.join(legacyDir(), 'alf', 'Skin', 'b_P.pak')).existsSync(), isTrue);
      expect(Directory(modsDir()).existsSync(), isFalse);

      gameRunning = false;
      expect(await manager.migrateModsFolder(), isTrue);
      expect(File(p.join(modsDir(), 'alf', 'Skin', 'b_P.pak')).existsSync(), isTrue);
    });

    test('a blocked target leaves ~mods untouched', () async {
      await seedLegacy();
      Directory(p.join(modsDir(), 'alf', 'Skin', 'b_P.pak'))
          .createSync(recursive: true);

      expect(await manager.migrateModsFolder(), isFalse);

      expect(config.spModsFolderMigrated, isFalse);
      expect(File(p.join(legacyDir(), 'alf', 'Skin', 'b_P.pak')).existsSync(), isTrue);
    });

    test('a failed copy rolls back what this run copied', () async {
      await importOne('Aaa', ['a_P.pak']);
      await importOne('Zzz', ['z_P.pak']);
      expect(await config.setEnabledModsOf('sp', ['Aaa', 'Zzz']), isTrue);
      for (final name in ['Aaa', 'Zzz']) {
        File(p.join(legacyDir(), name, '${name.toLowerCase()[0]}_P.pak'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('x');
      }
      // A file where Zzz's folder must go: the pre-check cannot see it,
      // the copy throws after Aaa went through.
      File(p.join(modsDir(), 'Zzz')).createSync(recursive: true);

      expect(await manager.migrateModsFolder(), isFalse);

      expect(Directory(p.join(modsDir(), 'Aaa')).existsSync(), isFalse);
      expect(File(p.join(legacyDir(), 'Aaa', 'a_P.pak')).existsSync(), isTrue);
      expect(config.spModsFolderMigrated, isFalse);
    });

    test('removeLegacyCopies keeps hand-placed files and their folders', () async {
      await seedLegacy();
      final hand = File(p.join(legacyDir(), 'alf', 'mine_P.pak'))
        ..writeAsStringSync('hand');
      final mod = manager.listMods().single;

      final failed = manager.removeLegacyCopies([mod]);

      expect(failed, isEmpty);
      expect(hand.existsSync(), isTrue);
      expect(Directory(p.join(legacyDir(), 'alf', 'Skin')).existsSync(), isFalse);
    });
  });

  test('unknown mod names are reported, not thrown', () async {
    final result = await manager.setEnabled('Missing', true);
    expect(result.errors.keys.single, 'Missing');
    await expectLater(manager.setEnabled('', true), throwsArgumentError);
  });
}
