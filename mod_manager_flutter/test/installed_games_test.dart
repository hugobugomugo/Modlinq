import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tmp;

  Future<ConfigService> configWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return ConfigService(await SharedPreferences.getInstance(), configDirectory: tmp.path);
  }

  setUp(() => tmp = Directory.systemTemp.createTempSync('installed_games_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('never decided reads as null and lists nothing', () async {
    final config = await configWith({});

    expect(config.installedGames, isNull);
    expect(GameRegistry.installed(config), isEmpty);
  });

  test('installed follows the list in registry order', () async {
    final config = await configWith({
      'installed_games': ['sp', 'zzz', 'nte'],
    });

    expect(GameRegistry.installed(config).map((m) => m.key).toList(), ['zzz', 'nte', 'sp']);
  });

  test('unknown keys are ignored', () async {
    final config = await configWith({
      'installed_games': ['minecraft', 'deadlock'],
    });

    expect(GameRegistry.installed(config).map((m) => m.key).toList(), ['deadlock']);
  });

  test('setInstalledGames stores known keys once', () async {
    final config = await configWith({});

    expect(await config.setInstalledGames(['nte', 'nte', 'sp']), isTrue);
    expect(config.installedGames, ['nte', 'sp']);
    expect(() => config.setInstalledGames(['Bad Key']), throwsArgumentError);
  });

  test('removeKeys deletes and keeps them deleted after a restart', () async {
    final config = await configWith({});
    expect(await config.setZzzPaths('/lib/zzz', '/game/zzz'), isTrue);

    expect(await config.removeKeys(['save_mods_path', 'active_mods']), isTrue);
    expect(config.zzzSaveModsPath, isNull);

    // The next start replays config.json into the store.
    final restarted = ConfigService(await SharedPreferences.getInstance(), configDirectory: tmp.path);
    expect(await restarted.loadFromFile(), isTrue);
    expect(restarted.zzzSaveModsPath, isNull);
    expect(restarted.activeMods, isEmpty);
    expect(restarted.zzzModsPath, '/lib/zzz');
  });

  group('fallbackGame', () {
    test('picks the first other installed game', () async {
      final config = await configWith({
        'installed_games': ['nte', 'sp'],
      });

      expect(GameRegistry.fallbackGame(config, GameType.nte), GameType.silverPalace);
      expect(GameRegistry.fallbackGame(config, GameType.silverPalace), GameType.nte);
    });

    test('is null when nothing else is installed', () async {
      final config = await configWith({
        'installed_games': ['sp'],
      });

      expect(GameRegistry.fallbackGame(config, GameType.silverPalace), isNull);
      expect(GameRegistry.fallbackGame(await configWith({}), GameType.zzz), isNull);
    });
  });
}
