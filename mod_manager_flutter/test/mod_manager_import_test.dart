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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('mod_import_');

    modsPath = p.join(tmp.path, 'mods');
    final linksPath = p.join(tmp.path, 'links');
    Directory(modsPath).createSync(recursive: true);
    Directory(linksPath).createSync(recursive: true);

    // Must stay inside tmp: without it this writes the real user config.
    final config = ConfigService(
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

  test('a folder holding the mods folder is not copied into itself', () async {
    writeFile(p.join(modsPath, 'Existing', 'mod.ini'), 'ini');

    final (imported, _) = await manager.importMods([tmp.path]);

    expect(imported, isEmpty);
    expect(
      Directory(p.join(modsPath, p.basename(tmp.path))).existsSync(),
      isFalse,
    );
  });
}
