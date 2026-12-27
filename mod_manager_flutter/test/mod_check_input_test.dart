import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/games/silver_palace/silver_palace_detection.dart';
import 'package:modlinq/integrity/mod_check_input.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// What the checks read from the settings before they leave the UI isolate.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late ConfigService config;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('check_input_');
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  ModCheckInput? read(GameType game) => ModCheckInput.read(game, config);

  test('a game without its folders has no input', () async {
    for (final game in GameType.values) {
      if (game.usesPakMods) {
        final library = p.join(tmp.path, 'library');
        expect(await config.setLibraryPathOf(game.key, library), isTrue);
      }
      expect(read(game), isNull, reason: game.key);
    }
    expect(await config.setZzzPaths('/mods', ' '), isTrue);
    expect(read(GameType.zzz), isNull);
  });

  test('every linked game reads its own keys', () async {
    for (final key in ConfigService.xxmiGames) {
      expect(await config.setXxmiPaths(key, '/lib/$key', '/game/$key'), isTrue);
      expect(await config.setCurrentGame(key), isTrue);
      expect(await config.addActiveMod('Mod of $key'), isTrue);
      expect(
        await config.setMarketplaceInstalled(key, 7, true, name: 'Store $key'),
        isTrue,
      );
    }
    for (final key in ConfigService.xxmiGames) {
      final input = read(GameTypeX.fromKey(key))!;
      expect(input.game.key, key);
      expect(input.libraryRoot, '/lib/$key');
      expect(input.gameTarget, '/game/$key');
      expect(input.enabled, {'Mod of $key'});
      expect(input.marketplaceMods, {'Store $key'});
    }
  });

  test('NTE brings its folders, intent and categories', () async {
    expect(await config.setNteGamePath('/game'), isTrue);
    expect(await config.setNteLibraryPath('/lib'), isTrue);
    expect(await config.setEnabledModsOf('nte', ['A']), isTrue);
    expect(await config.setModCategoryOf('nte', 'A', 'Zero'), isTrue);

    final input = read(GameType.nte)!;
    expect(input.libraryRoot, '/lib');
    expect(input.gameRoot, '/game');
    expect(p.basename(input.gameTarget), '~mods');
    expect(p.basename(input.asiTarget!), 'Win64');
    expect(input.enabled, {'A'});
    expect(input.categories, {'A': 'Zero'});
  });

  test('Silver Palace needs a folder that holds the game', () async {
    final root = p.join(tmp.path, 'game');
    expect(await config.setLibraryPathOf('sp', '/lib'), isTrue);
    expect(await config.setGamePathOf('sp', root), isTrue);
    expect(read(GameType.silverPalace), isNull);

    Directory(
      p.join(root, 'SilverPalace', 'Content', 'Paks'),
    ).createSync(recursive: true);
    File(
      p.join(
        root,
        'SilverPalace',
        'Binaries',
        'Win64',
        SilverPalaceDetection.shippingExe,
      ),
    ).createSync(recursive: true);
    final input = read(GameType.silverPalace)!;
    expect(input.gameRoot, root);
    expect(p.isWithin(root, input.gameTarget), isTrue);
  });

  test('Deadlock goes by its load-order slots', () async {
    expect(await config.setGamePathOf('deadlock', '/game'), isTrue);
    expect(await config.setLibraryPathOf('deadlock', '/lib'), isTrue);
    await config.setDeadlockSlots({'A': 3});

    final input = read(GameType.deadlock)!;
    expect(input.slots, {'A': 3});
    expect(input.enabled, {'A'});
    expect(p.basename(input.gameTarget), 'addons');
  });
}
