import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/packs/pack_contents.dart';
import 'package:modlinq/packs/pack_manifest.dart';
import 'package:modlinq/packs/pack_startup.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// Writes a complete pack for [key] into [dir], manifest included.
void writePack(String dir, String key, String version) {
  File(p.join(dir, packFolders[key]!.first, 'a.png'))
    ..createSync(recursive: true)
    ..writeAsStringSync('png');
  final manifest = buildManifestSync(dir, key, version);
  File(p.join(dir, packManifestName)).writeAsStringSync(manifest.encode());
}

void main() {
  late Directory tmp;
  late String appData;
  late String installDir;
  late PackStore store;

  Future<ConfigService> configWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return ConfigService(await SharedPreferences.getInstance(), configDirectory: tmp.path);
  }

  PackStartup startup(ConfigService config) => PackStartup(
    config: config,
    store: store,
    appDataPath: appData,
    installDir: installDir,
    appVersion: '2.0.0',
  );

  Map<String, Object> existingUser() => {
    'first_run': false,
    'game_path_nte': '/games/nte',
    'game_path_sp': '/games/sp',
    'game_hidden': ['zzz'],
    'current_game': 'deadlock',
  };

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pack_startup_');
    appData = p.join(tmp.path, 'appdata');
    installDir = p.join(tmp.path, 'install');
    store = PackStore(p.join(appData, 'packs'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('an existing config migrates to the games it uses', () async {
    final config = await configWith(existingUser());

    final result = await startup(config).run();

    expect(result.migrated, isTrue);
    expect(config.installedGames, ['nte', 'deadlock', 'sp']);
    expect(config.hiddenGames, isEmpty);
    expect(result.toInstall, ['nte', 'deadlock', 'sp']);
  });

  test('migration offline lists every wanted game as missing and does not throw', () async {
    final config = await configWith(existingUser());

    final result = await startup(config).run();

    expect(result.statuses.keys.toSet(), {'nte', 'deadlock', 'sp'});
    for (final status in result.statuses.values) {
      expect(status.state, PackState.missing);
    }
  });

  test('enabled mods make a game wanted', () async {
    final config = await configWith({
      'first_run': false,
      'current_game': 'nte',
      'active_mods_ww': ['Rover'],
      'slots_deadlock': '{"Big Hat":1}',
    });

    await startup(config).run();

    expect(config.installedGames, ['ww', 'nte', 'deadlock']);
  });

  test('endfield folders or enabled mods make endfield wanted', () async {
    final withFolder = await configWith({
      'first_run': false,
      'current_game': 'zzz',
      'mods_path_endfield': '/lib/endfield',
    });
    await startup(withFolder).run();
    expect(withFolder.installedGames, ['zzz', 'endfield']);

    final withMods = await configWith({
      'first_run': false,
      'current_game': 'nte',
      'active_mods_endfield': ['Yvonne Bikini'],
    });
    await startup(withMods).run();
    expect(withMods.installedGames, ['nte', 'endfield']);
  });

  test('a first run does not migrate', () async {
    final config = await configWith({...existingUser(), 'first_run': true});

    final result = await startup(config).run();

    expect(result.migrated, isFalse);
    expect(config.installedGames, isNull);
    expect(config.hiddenGames, ['zzz']);
    expect(result.toInstall, isEmpty);
  });

  test('a pack of a game that is not installed is deleted, not reinstalled', () async {
    final config = await configWith({
      'first_run': false,
      'installed_games': ['sp'],
    });
    writePack(store.dirOf('zzz'), 'zzz', '2.0.0');
    writePack(store.dirOf('sp'), 'sp', '2.0.0');

    final result = await startup(config).run();

    expect(Directory(store.dirOf('zzz')).existsSync(), isFalse);
    expect(result.toInstall, isEmpty);
    expect(result.statuses.keys, ['sp']);
    expect(result.statuses['sp']!.state, PackState.ok);
  });

  test('the old bundled folder is deleted', () async {
    final config = await configWith({'first_run': false, 'installed_games': <String>[]});
    File(p.join(appData, 'bundled', 'nte_loader', 'loader.asi'))
      ..createSync(recursive: true)
      ..writeAsStringSync('asi');

    await startup(config).run();

    expect(Directory(p.join(appData, 'bundled')).existsSync(), isFalse);
  });

  test('old game files in the install folder are deleted', () async {
    final config = await configWith({'first_run': false, 'installed_games': <String>[]});
    final assets = p.join(installDir, 'data', 'flutter_assets', 'assets');
    File(p.join(assets, 'nte_loader', 'loader.asi'))
      ..createSync(recursive: true)
      ..writeAsStringSync('asi');
    File(p.join(assets, 'integrity.json')).writeAsStringSync('{}');
    File(p.join(assets, 'icon.png')).writeAsStringSync('png');

    await startup(config).run();

    expect(Directory(p.join(assets, 'nte_loader')).existsSync(), isFalse);
    expect(File(p.join(assets, 'integrity.json')).existsSync(), isFalse);
    expect(File(p.join(assets, 'icon.png')).existsSync(), isTrue);
  });

  test('an outdated installed pack is queued for install', () async {
    final config = await configWith({
      'first_run': false,
      'installed_games': ['nte', 'sp'],
    });
    writePack(store.dirOf('nte'), 'nte', '1.0.0');
    writePack(store.dirOf('sp'), 'sp', '2.0.0');

    final result = await startup(config).run();

    expect(result.migrated, isFalse);
    expect(result.toInstall, ['nte']);
    expect(result.statuses['nte']!.state, PackState.outdated);
  });

  test('a damaged pack is reported, not queued', () async {
    final config = await configWith({
      'first_run': false,
      'installed_games': ['sp'],
    });
    writePack(store.dirOf('sp'), 'sp', '2.0.0');
    File(p.join(store.dirOf('sp'), 'characters_sp', 'a.png')).writeAsStringSync('PNG');

    final result = await startup(config).run();

    expect(result.toInstall, isEmpty);
    expect(result.statuses['sp']!.state, PackState.damaged);
  });

  test('migration leaves every other setting as it was', () async {
    final values = {
      ...existingUser(),
      'enabled_mods_nte': ['Mod A'],
      'library_path_nte': '/lib/nte',
      'mods_path': '/lib/zzz',
      'active_mods': ['Ellen'],
    };
    final config = await configWith(values);

    await startup(config).run();

    final after = config.debugSnapshot();
    for (final entry in values.entries) {
      if (entry.key == 'game_hidden') continue;
      expect(after[entry.key], entry.value, reason: entry.key);
    }
    expect(after.containsKey('game_hidden'), isFalse);
  });
}
