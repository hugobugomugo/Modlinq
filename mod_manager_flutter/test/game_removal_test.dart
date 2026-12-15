import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/games/game_module.dart';
import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/packs/game_removal.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/game_process_watch.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tmp;
  late ConfigService config;
  late PackStore store;
  late String library;
  late String appData;
  late String installDir;

  GameProcessWatch processes({String running = ''}) => GameProcessWatch(
    supported: true,
    list: (exe) async => ProcessResult(0, 0, exe == running ? '$exe 1 Console' : '', ''),
  );

  GameRemoval removal({String running = '', String? home}) => GameRemoval(
    config: config,
    store: store,
    processes: processes(running: running),
    protectedPaths: [appData, installDir],
    home: home,
  );

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('game_removal_');
    appData = p.join(tmp.path, 'appdata');
    installDir = p.join(tmp.path, 'install');
    library = p.join(tmp.path, 'sp_library');
    File(p.join(library, 'Cool Mod', 'cool_P.pak'))
      ..createSync(recursive: true)
      ..writeAsStringSync('pak');
    store = PackStore(p.join(appData, 'packs'));
    File(p.join(store.dirOf('sp'), 'manifest.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');

    SharedPreferences.setMockInitialValues({
      'installed_games': ['nte', 'sp'],
      'current_game': 'sp',
      'game_path_sp': p.join(tmp.path, 'not_a_game'),
      'enabled_mods_sp': ['Cool Mod'],
      'hidden_mods_sp': ['Other'],
      'library_path_sp': library,
      'favorite_mods_sp': ['Cool Mod'],
      'game_order': ['sp', 'nte'],
      'game_favorites': ['sp'],
      'game_categories': '{"sp":"Gacha","nte":"Gacha"}',
      'game_path_nte': '/games/nte',
    });
    config = ConfigService(await SharedPreferences.getInstance(), configDirectory: tmp.path);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  GameModule sp() => GameRegistry.of(GameType.silverPalace);

  test('a running game is refused and nothing changes', () async {
    final report = await removal(running: 'SilverPalaceClient-Win64-Shipping.exe')
        .remove(sp(), keepMods: false);

    expect(report.refusedRunning, isTrue);
    expect(report.done, isEmpty);
    expect(config.installedGames, ['nte', 'sp']);
    expect(config.gamePathOf('sp'), isNotNull);
    expect(Directory(library).existsSync(), isTrue);
    expect(Directory(store.dirOf('sp')).existsSync(), isTrue);
  });

  test('keeping mods drops settings but keeps the library', () async {
    final report = await removal().remove(sp(), keepMods: true);

    expect(report.refusedRunning, isFalse);
    expect(report.failed, isEmpty);
    expect(config.gamePathOf('sp'), isNull);
    expect(config.enabledModsOf('sp'), isEmpty);
    expect(config.hiddenMods('sp'), isEmpty);
    expect(config.libraryPathOf('sp'), library);
    expect(config.favoriteModsOf('sp'), ['Cool Mod']);
    expect(Directory(library).existsSync(), isTrue);
    expect(Directory(store.dirOf('sp')).existsSync(), isFalse);
    expect(config.installedGames, ['nte']);
    expect(config.currentGame, 'nte');
    expect(config.gameOrder, ['nte']);
    expect(config.gameFavorites, isEmpty);
    expect(config.gameCategories, {'nte': 'Gacha'});
    expect(config.nteGamePath, '/games/nte');
  });

  test('not keeping mods deletes the library and its records', () async {
    final report = await removal().remove(sp(), keepMods: false);

    expect(report.failed, isEmpty);
    expect(Directory(library).existsSync(), isFalse);
    expect(config.libraryPathOf('sp'), isNull);
    expect(config.favoriteModsOf('sp'), isEmpty);
  });

  test('isSafeToDelete refuses roots, home, protected folders and their parents', () {
    final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE']!;
    final protectedPaths = [appData, installDir];

    expect(GameRemoval.isSafeToDelete('', protectedPaths), isFalse);
    expect(GameRemoval.isSafeToDelete('/', protectedPaths), isFalse);
    expect(GameRemoval.isSafeToDelete(home, protectedPaths), isFalse);
    expect(GameRemoval.isSafeToDelete(p.dirname(home), protectedPaths), isFalse);
    expect(GameRemoval.isSafeToDelete(appData, protectedPaths), isFalse);
    expect(GameRemoval.isSafeToDelete('$appData/', protectedPaths), isFalse);
    expect(GameRemoval.isSafeToDelete(tmp.path, protectedPaths), isFalse);
    expect(GameRemoval.isSafeToDelete(installDir, protectedPaths), isFalse);
    expect(GameRemoval.isSafeToDelete(library, protectedPaths), isTrue);
    expect(GameRemoval.isSafeToDelete(p.join(appData, 'sp_mods'), protectedPaths), isTrue);
  });

  test('a library at home is refused and the other steps still run', () async {
    // A stand-in home, so a bug here can never touch the real one.
    final home = library;
    final canary = File(p.join(home, 'Cool Mod', 'cool_P.pak'));

    final report = await removal(home: home).remove(sp(), keepMods: false);

    expect(report.failed.keys, ['library']);
    expect(report.failed['library'], 'refused: $home');
    expect(canary.existsSync(), isTrue);
    expect(config.gamePathOf('sp'), isNull);
    expect(config.libraryPathOf('sp'), isNull);
    expect(config.installedGames, ['nte']);
    expect(Directory(store.dirOf('sp')).existsSync(), isFalse);
  });

  test('a library holding another game\'s library is refused and that one survives', () async {
    final zzzLibrary = p.join(tmp.path, 'Mods');
    final wwLibrary = p.join(zzzLibrary, 'WW');
    final wwMod = File(p.join(wwLibrary, 'Wave', 'wave.ini'))..createSync(recursive: true);
    final prefs = await SharedPreferences.getInstance();
    final ok = await config.setInstalledGames(['zzz', 'ww']) &&
        await prefs.setString('mods_path', zzzLibrary) &&
        await prefs.setString('mods_path_ww', wwLibrary);
    expect(ok, isTrue);

    final report = await removal().remove(GameRegistry.of(GameType.zzz), keepMods: false);

    expect(report.failed['library'], 'refused: $zzzLibrary');
    expect(wwMod.existsSync(), isTrue);
    expect(config.installedGames, ['ww']);
  });

  test('a library holding a game folder is refused', () async {
    final gameFolder = p.join(library, 'Game');
    Directory(gameFolder).createSync();
    expect(await config.setGamePathOf('sp', gameFolder), isTrue);

    final report = await removal().remove(sp(), keepMods: false);

    expect(report.failed['library'], 'refused: $library');
    expect(Directory(gameFolder).existsSync(), isTrue);
  });

  test('removing the last game leaves no selection behind', () async {
    final _ = await config.setInstalledGames(['sp']);

    final report = await removal().remove(sp(), keepMods: true);

    expect(report.failed, isEmpty);
    expect(config.installedGames, isEmpty);
    expect(GameRegistry.installed(config), isEmpty);
  });

  test('every module declares what removal touches', () {
    for (final module in GameRegistry.modules) {
      expect(module.processNames, isNotEmpty, reason: module.key);
      expect(module.settingsKeys, isNotEmpty, reason: module.key);
      expect(module.libraryKeys, isNotEmpty, reason: module.key);
      expect(module.settingsKeys, isNot(contains('mod_persist_states')));
      expect(module.libraryKeys, isNot(contains('mod_persist_states')));
    }
  });
}
