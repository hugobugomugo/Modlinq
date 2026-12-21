import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/mod_manager_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late ConfigService config;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('xxmi_auto_tag_');
    // Must stay inside tmp: without it this writes the real user config.
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
    container = ProviderContainer();
  });

  tearDown(() {
    container.dispose();
    tmp.deleteSync(recursive: true);
  });

  /// Points [game] at a fresh library holding one folder per name.
  Future<ModManagerService> libraryFor(String game, List<String> mods) async {
    final library = p.join(tmp.path, game, 'mods');
    final links = p.join(tmp.path, game, 'links');
    Directory(links).createSync(recursive: true);
    for (final name in mods) {
      File(p.join(library, name, 'mod.ini'))
        ..createSync(recursive: true)
        ..writeAsStringSync('; nothing to detect here');
    }
    expect(await config.setXxmiPaths(game, library, links), isTrue);
    expect(await config.setCurrentGame(game), isTrue);
    return ModManagerService(config, container);
  }

  test('endfield mods are tagged with endfield operators only', () async {
    final manager = await libraryFor('endfield', [
      'Yvonne Bikini',
      'Zhuang Fangyi Ink Cheongsam',
      'Billy Kid Racer',
    ]);

    final tags = await manager.autoTagAllMods();

    expect(tags, {
      'Yvonne Bikini': 'yvonne',
      'Zhuang Fangyi Ink Cheongsam': 'zhuang_fangyi',
    });
  });

  test('zzz mods are never tagged with an endfield operator', () async {
    final manager = await libraryFor('zzz', ['Yvonne Bikini', 'Billy Kid Racer']);

    final tags = await manager.autoTagAllMods();

    expect(tags, {'Billy Kid Racer': 'billy'});
  });
}
