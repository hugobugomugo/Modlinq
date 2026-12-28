import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/deadlock/deadlock_gameinfo.dart';
import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/games/silver_palace/silver_palace_detection.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/services/config_service.dart';

void main() {
  late Directory tmp;
  late ConfigService config;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('loader_problem_');
    SharedPreferences.setMockInitialValues({});
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: p.join(tmp.path, 'config'),
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void write(List<String> parts, String content) => File(p.joinAll([tmp.path, ...parts]))
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  Future<String?> problemOf(GameType game) => GameRegistry.of(game).loaderProblem(config);

  test('no game folder is not a loader problem', () async {
    for (final game in GameType.values) {
      expect(await problemOf(game), isNull, reason: game.key);
    }
  });

  test('silver palace says when everlight cannot load the mods', () async {
    write(
      ['SilverPalace', 'Binaries', 'Win64', SilverPalaceDetection.shippingExe],
      'a build nobody knows',
    );
    final _ = Directory(p.join(tmp.path, 'SilverPalace', 'Content', 'Paks'))
      ..createSync(recursive: true);
    expect(await config.setGamePathOf('sp', tmp.path), isTrue);

    expect(await problemOf(GameType.silverPalace), contains('does not support'));
  });

  test('nte says when its loader files are gone', () async {
    const ht = ['Client', 'WindowsNoEditor', 'HT'];
    write([...ht, 'Binaries', 'Win64', 'HTGame.exe'], '');
    write([...ht, 'Content', 'Paks', 'global.ucas'], '');
    write([...ht, 'Content', 'Paks', 'global.utoc'], '');
    write(['NTEGlobalLauncher.exe'], '');
    for (final name in ['Game', 'Launcher', 'Update']) {
      write(['NTEGlobal', 'NTEGlobal$name.exe'], '');
    }
    expect(await config.setNteGamePath(tmp.path), isTrue);

    expect(await problemOf(GameType.nte), contains('mod loader'));
  });

  test('deadlock notices a game update that dropped the addons entry', () async {
    write(
      ['game', 'citadel', 'gameinfo.gi'],
      '"GameInfo"\n{\n\tSearchPaths\n\t{\n\t\tGame\tcitadel\n\t\tGame\tcore\n\t}\n}\n',
    );
    expect(await config.setDeadlockGamePath(tmp.path), isTrue);
    expect(await problemOf(GameType.deadlock), contains('gameinfo.gi'));

    DeadlockGameinfo(tmp.path).patch();
    expect(await problemOf(GameType.deadlock), isNull);
  });
}
