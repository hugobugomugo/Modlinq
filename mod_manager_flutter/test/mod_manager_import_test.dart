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
  late String modsPath;
  late ProviderContainer container;
  late ModManagerService manager;
  late ConfigService config;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('mod_import_');

    modsPath = p.join(tmp.path, 'mods');
    final linksPath = p.join(tmp.path, 'links');
    Directory(modsPath).createSync(recursive: true);
    Directory(linksPath).createSync(recursive: true);

    // Must stay inside tmp: without it this writes the real user config.
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
    await config.setZzzPaths(modsPath, linksPath);

    container = ProviderContainer();
    manager = ModManagerService(config, container);
  });

  tearDown(() {
    container.dispose();
    tmp.deleteSync(recursive: true);
  });

  void writeFile(String path, String content) {
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  test('a game switch during an import keeps the mod in the first game', () async {
    final efLib = p.join(tmp.path, 'ef_lib');
    Directory(efLib).createSync(recursive: true);
    await config.setXxmiPaths('endfield', efLib, p.join(tmp.path, 'ef_links'));
    expect(await config.setCurrentGame('endfield'), isTrue);
    final source = p.join(tmp.path, 'download', 'Yvonne Coat');
    writeFile(p.join(source, 'mod.ini'), 'ini');

    final pending = manager.importMods([source]);
    expect(await config.setCurrentGame('zzz'), isTrue);
    final (imported, _) = await pending;

    expect(imported, ['Yvonne Coat']);
    expect(Directory(p.join(efLib, 'Yvonne Coat')).existsSync(), isTrue);
    expect(Directory(p.join(modsPath, 'Yvonne Coat')).existsSync(), isFalse);
  });

  test('a folder is copied with its whole tree', () async {
    final source = p.join(tmp.path, 'download', 'CoolSkin');
    writeFile(p.join(source, 'mod.ini'), 'ini');
    writeFile(p.join(source, 'textures', 'deep', 'body.dds'), 'dds');
    Directory(p.join(source, 'empty')).createSync(recursive: true);

    final (imported, _) = await manager.importMods([source]);

    final copy = p.join(modsPath, 'CoolSkin');
    expect(imported, ['CoolSkin']);
    expect(File(p.join(copy, 'mod.ini')).readAsStringSync(), 'ini');
    expect(
      File(p.join(copy, 'textures', 'deep', 'body.dds')).readAsStringSync(),
      'dds',
    );
    expect(Directory(p.join(copy, 'empty')).existsSync(), isTrue);
  });

  group('character detection on import', () {
    Future<String?> tagOf(String name, {Map<String, String> files = const {}}) async {
      final source = p.join(tmp.path, 'download', name);
      Directory(source).createSync(recursive: true);
      for (final entry in files.entries) {
        writeFile(p.join(source, entry.key), entry.value);
      }
      final (_, tags) = await manager.importMods([source]);
      return tags[name];
    }

    test('the parts a mod replaces win over its folder name', () async {
      final parts = [for (var i = 0; i < 8; i++) '[TextureOverrideEllenBody$i]'].join('\n');
      expect(await tagOf('Billy Outfit', files: {'mod.ini': parts}), 'ellen');
    });

    test('the files pick among the characters a folder name holds', () async {
      final tag = await tagOf('Alice dress for Jane', files: {'JaneHairA.ib': 'x'});
      expect(tag, 'jane');
    });

    test('an effect mod with parts of everybody stays untagged', () async {
      final parts = [for (final who in ['Lucia', 'Seed']) for (var i = 0; i < 9; i++) '[Resource$who$i]'].join('\n');
      expect(await tagOf('RabbitFX', files: {'mod.ini': '$parts\n[ResourceNormalMap]'}), isNull);
    });

    test('a subfolder name is used when no ini names anyone', () async {
      final tag = await tagOf('Outfit', files: {'Zhu Yuan/body.dds': 'dds'});
      expect(tag, 'zhuyuan');
    });

    test('the longer alias wins over the one it contains', () async {
      expect(await tagOf('Starlight Billy Jacket'), 'starlightbilly');
    });

    test('Wuthering Waves aliases are matched as words', () async {
      expect(await config.setXxmiPaths('ww', config.zzzModsPath!, config.zzzSaveModsPath!), isTrue);
      expect(await config.setCurrentGame('ww'), isTrue);

      expect(await tagOf('Spectro Rover Coat'), 'rover_spectro');
    });

    test('another game\'s names never tag a zzz mod', () async {
      expect(await tagOf('Spectro Rover Coat'), isNull);
    });

    test('a name with no known agent stays untagged', () async {
      expect(await tagOf('Generic UI Tweak'), isNull);
    });
  });

  test('a mod that cannot be copied whole leaves nothing behind', () async {
    final broken = p.join(tmp.path, 'download', 'Broken');
    writeFile(p.join(broken, 'mod.ini'), 'ini');
    writeFile(p.join(broken, 'locked', 'body.dds'), 'dds');
    final good = p.join(tmp.path, 'download', 'Good');
    writeFile(p.join(good, 'mod.ini'), 'ini');
    final locked = p.join(broken, 'locked', 'body.dds');
    expect(Process.runSync('chmod', ['000', locked]).exitCode, 0);

    final (imported, _) = await manager.importMods([broken, good]);

    expect(imported, ['Good']);
    expect(Directory(p.join(modsPath, 'Broken')).existsSync(), isFalse);
  }, skip: Platform.isWindows);

  test('a folder holding the mods folder is not copied into itself', () async {
    writeFile(p.join(modsPath, 'Existing', 'mod.ini'), 'ini');

    final (imported, _) = await manager.importMods([tmp.path]);

    expect(imported, isEmpty);
    expect(
      Directory(p.join(modsPath, p.basename(tmp.path))).existsSync(),
      isFalse,
    );
  });

  test('only deleting a mod drops its character tag', () async {
    writeFile(p.join(modsPath, 'Ellen Coat', 'mod.ini'), 'ini');
    expect(await config.setModCharacterTag('Ellen Coat', 'ellen'), isTrue);
    expect(await config.setModCharacterTag('Not On Disk', 'jane'), isTrue);

    expect(await manager.getModsInfo(), hasLength(1));
    expect(config.modCharacterTags, hasLength(2));

    expect(await manager.deleteMod('Ellen Coat'), isTrue);
    expect(config.modCharacterTags, {'Not On Disk': 'jane'});
  });
}
