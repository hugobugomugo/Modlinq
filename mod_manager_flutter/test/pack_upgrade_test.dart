import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/core/app_version.dart';
import 'package:modlinq/packs/pack_startup.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// The key list of a real profile from before packs, every path pointed at
/// `<tmp>` and every mod name replaced: what the first start of the new
/// version finds on an existing install.
const String _fixture = 'test/fixtures/upgrade_shared_preferences.json';

Map<String, Object> _profile(String root) {
  final raw = jsonDecode(File(_fixture).readAsStringSync()) as Map<String, dynamic>;
  final values = <String, Object>{};
  for (final entry in raw.entries) {
    final key = entry.key.replaceFirst('flutter.', '');
    final value = entry.value;
    values[key] = switch (value) {
      final String text => text.replaceAll('<tmp>', root),
      final List<dynamic> list => list.cast<String>().toList(),
      final bool flag => flag,
      _ => throw StateError('unexpected value type for $key'),
    };
  }
  return values;
}

/// sha256 of every file below [dir], by relative path.
Map<String, String> _tree(String dir) => {
  for (final entity in Directory(dir).listSync(recursive: true, followLinks: false))
    if (entity is File)
      p.relative(entity.path, from: dir): '${sha256.convert(entity.readAsBytesSync())}',
};

void main() {
  late Directory tmp;
  late String games;
  late String appData;
  late String installDir;
  late String configDir;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pack_upgrade_');
    games = p.join(tmp.path, 'profile');
    appData = p.join(tmp.path, 'appdata');
    installDir = p.join(tmp.path, 'install');
    configDir = p.join(tmp.path, 'config');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// Fills every configured folder the way an existing install looks: an NTE
  /// loader in the game, mods in the libraries and links folders.
  void seedFolders(Map<String, Object> values) {
    for (final entry in values.entries) {
      final value = entry.value;
      if (value is! String || !value.startsWith(games)) continue;
      File(p.join(value, 'Mod 1', 'mod.ini'))
        ..createSync(recursive: true)
        ..writeAsStringSync('${entry.key} mod');
    }
    final win64 = p.join(values['game_path_nte']! as String, 'Client', 'Binaries', 'Win64');
    File(p.join(win64, 'loader.asi'))
      ..createSync(recursive: true)
      ..writeAsStringSync('installed loader');
    File(p.join(win64, 'dsound.dll')).writeAsStringSync('installed proxy');
    File(p.join(appData, 'bundled', 'nte_loader', 'loader.asi'))
      ..createSync(recursive: true)
      ..writeAsStringSync('old extracted loader');
  }

  Future<ConfigService> start(SharedPreferences prefs) async {
    final config = ConfigService(prefs, configDirectory: configDir);
    final _ = await config.loadFromFile();
    return config;
  }

  PackStartup startup(ConfigService config) => PackStartup(
    config: config,
    store: PackStore(p.join(appData, 'packs')),
    appDataPath: appData,
    installDir: installDir,
    appVersion: appVersion,
  );

  test('the first start keeps every setting and file, adds the games, drops hiding', () async {
    final values = _profile(games);
    seedFolders(values);
    SharedPreferences.setMockInitialValues(values);
    final prefs = await SharedPreferences.getInstance();
    final config = await start(prefs);
    final before = config.debugSnapshot();
    final filesBefore = _tree(games);

    final result = await startup(config).run();

    expect(result.migrated, isTrue);
    expect(result.toInstall, ['zzz', 'nte', 'deadlock', 'sp']);
    for (final status in result.statuses.values) {
      expect(status.state, PackState.missing);
    }

    final after = config.debugSnapshot();
    expect(after['installed_games'], ['zzz', 'nte', 'deadlock', 'sp']);
    expect(after.containsKey('game_hidden'), isFalse);
    for (final key in before.keys) {
      if (key == 'game_hidden') continue;
      expect(after[key], before[key], reason: key);
    }
    expect(after.keys.toSet(), {...before.keys, 'installed_games'}..remove('game_hidden'));

    expect(_tree(games), filesBefore, reason: 'nothing in a game or library folder may change');
    expect(Directory(p.join(appData, 'bundled')).existsSync(), isFalse);
  });

  test('the next start replays config.json and changes nothing', () async {
    final values = _profile(games);
    seedFolders(values);
    SharedPreferences.setMockInitialValues(values);
    final prefs = await SharedPreferences.getInstance();
    final first = await start(prefs);
    final _ = await startup(first).run();
    final migrated = first.debugSnapshot();
    final settled = (await start(prefs)).debugSnapshot();
    final filesSettled = _tree(games);
    expect(settled, migrated, reason: 'replaying config.json must not bring anything back');

    final restarted = await start(prefs);
    final second = await startup(restarted).run();

    expect(second.migrated, isFalse);
    expect(restarted.debugSnapshot(), settled);
    expect(_tree(games), filesSettled);
  });
}
