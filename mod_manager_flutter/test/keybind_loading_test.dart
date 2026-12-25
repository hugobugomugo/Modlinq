import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/models/character_info.dart';
import 'package:modlinq/services/app_log.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/mod_manager_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late String library;
  late ProviderContainer container;
  late ModManagerService manager;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('keybind_loading_');
    library = p.join(tmp.path, 'mods');
    final config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
    await config.setZzzPaths(library, p.join(tmp.path, 'links'));
    container = ProviderContainer();
    manager = ModManagerService(config, container);
    AppLog.clear();
  });

  tearDown(() {
    container.dispose();
    tmp.deleteSync(recursive: true);
  });

  void writeIni(String path, List<int> bytes) => File(p.join(library, path))
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  CharacterInfo group(String id, List<String> mods) => CharacterInfo(
    id: id,
    name: id,
    skins: [
      for (final mod in mods)
        ModInfo(id: mod, name: mod, characterId: id, isActive: false),
    ],
  );

  test('a mod shows its keys in every group it is in', () async {
    writeIni('Coat/mod.ini', '[KeyHat]\nkey = F1\n'.codeUnits);
    writeIni('Coat/parts/menu.ini', '[KeyMenu]\nkey = F2\n'.codeUnits);
    writeIni('Plain/mod.ini', '[TextureOverride]\nhash = 1\n'.codeUnits);

    final groups = await manager.enrichCharactersWithKeybinds([
      group('all', ['Coat', 'Plain', 'Gone']),
      group('ellen', ['Coat']),
    ]);

    for (final shown in groups) {
      final keys = shown.skins.first.keybinds!.map((k) => k.keyValue);
      expect(keys, unorderedEquals(['F1', 'F2']), reason: shown.id);
    }
    expect(groups.first.skins[1].keybinds, isNull);
    expect(groups.first.skins[2].keybinds, isNull);
  });

  test('an unreadable ini costs only itself and is still logged', () async {
    writeIni('Broken/mod.ini', [0x5B, 0xFF, 0xFE, 0x5D]);
    writeIni('Coat/mod.ini', '[KeyHat]\nkey = F1\n'.codeUnits);

    final groups = await manager.enrichCharactersWithKeybinds([
      group('all', ['Broken', 'Coat']),
    ]);

    expect(groups.single.skins.first.keybinds, isNull);
    expect(groups.single.skins.last.keybinds, hasLength(1));
    final errors = AppLog.recent().where((e) => e.level == LogLevel.error);
    expect(errors.single.message, contains('Broken'));
  });
}
