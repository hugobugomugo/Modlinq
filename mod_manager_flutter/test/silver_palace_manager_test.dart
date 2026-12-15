import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/silver_palace/silver_palace_detection.dart';
import 'package:modlinq/games/silver_palace/silver_palace_manager.dart';
import 'package:modlinq/services/config_service.dart';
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

  String modsDir() =>
      p.join(gameRoot, 'SilverPalace', 'Content', 'Paks', '~mods');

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

    manager = SilverPalaceModManager.fromConfig(config)!;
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

  test('unknown mod names are reported, not thrown', () async {
    final result = await manager.setEnabled('Missing', true);
    expect(result.errors.keys.single, 'Missing');
    await expectLater(manager.setEnabled('', true), throwsArgumentError);
  });
}
