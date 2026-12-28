import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/mod_manager_service.dart';
import 'package:modlinq/utils/cancellation_token.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late ProviderContainer container;
  late ModManagerService manager;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('mod_scan_');

    final modsPath = p.join(tmp.path, 'mods');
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

  void addMod(String name) {
    final dir = Directory(p.join(manager.modsPath!, name))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'mod.ini')).writeAsStringSync('[Constants]');
  }

  test('returns every mod when nothing cancels the scan', () async {
    addMod('Alpha');
    addMod('Beta');
    addMod('Gamma');

    final mods = await manager.getModsInfo();

    expect(mods.map((m) => m.id), containsAll(['Alpha', 'Beta', 'Gamma']));
  });

  test('does no per-mod work once the token is cancelled', () async {
    addMod('Alpha');
    addMod('Beta');
    addMod('Gamma');

    final mods = await manager.getModsInfo(
      cancelled: CancellationToken()..cancel(),
    );

    expect(mods, isEmpty);
  });

  test('an uncancelled token behaves like no token at all', () async {
    addMod('Alpha');

    final mods = await manager.getModsInfo(cancelled: CancellationToken());

    expect(mods.map((m) => m.id), ['Alpha']);
  });

  group('links in the game', () {
    late String links;

    setUp(() async {
      links = p.join(tmp.path, 'links');
      addMod('Alpha');
      addMod('Beta');
      expect(await manager.setModsActive(['Alpha', 'Beta'], true), isEmpty);
    });

    bool linked(String name) => FileSystemEntity.isLinkSync(p.join(links, name));

    test('one whose mod left the library is taken out', () async {
      Directory(p.join(tmp.path, 'mods', 'Beta')).deleteSync(recursive: true);

      final mods = await manager.getModsInfo();

      expect([for (final mod in mods) (mod.id, mod.isActive)], [('Alpha', true)]);
      expect([linked('Alpha'), linked('Beta')], [true, false]);
      expect(await manager.activeNames(), {'Alpha'});
    });

    test('all stay while the library cannot be read', () async {
      final library = Directory(p.join(tmp.path, 'mods'));
      final away = library.renameSync(p.join(tmp.path, 'unplugged'));
      expect(await manager.getModsInfo(), isEmpty);
      expect(linked('Alpha') && linked('Beta'), isTrue);

      // The empty mount point of a drive that is not there.
      library.createSync();
      expect(await manager.getModsInfo(), isEmpty);
      expect(linked('Alpha') && linked('Beta'), isTrue);

      library.deleteSync();
      final _ = away.renameSync(library.path);
      final back = await manager.getModsInfo();
      expect([for (final mod in back) mod.isActive], [true, true]);
    });
  });
}
