import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/silver_palace/silver_palace_detection.dart';
import 'package:modlinq/games/silver_palace/silver_palace_manager.dart';
import 'package:modlinq/games/silver_palace/silver_palace_module.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/game_process_watch.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late String root;
  late String win64;
  late String paks;
  late ConfigService config;
  var gameRunning = false;

  GameProcessWatch watch() => GameProcessWatch(
    supported: true,
    list: (exe) async =>
        ProcessResult(0, 0, gameRunning ? '$exe  1234 Console' : '', ''),
  );

  void write(String path, String body) {
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(body);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    gameRunning = false;
    tmp = Directory.systemTemp.createTempSync('sp_cleanup_');
    root = p.join(tmp.path, 'Silver Palace');
    win64 = p.join(root, 'SilverPalace', 'Binaries', 'Win64');
    paks = p.join(root, 'SilverPalace', 'Content', 'Paks');
    Directory(paks).createSync(recursive: true);
    write(p.join(win64, SilverPalaceDetection.shippingExe), 'exe');
    write(p.join(win64, SilverPalaceDetection.baseDll), 'base');
    write(
      p.join(root, 'SilverPalace', 'Saved', 'Version', 'Version.txt'),
      '1.0.1.16\r\n',
    );

    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
    expect(await config.setGamePathOf('sp', root), isTrue);
    expect(
      await config.setLibraryPathOf('sp', p.join(tmp.path, 'library')),
      isTrue,
    );

    final manager = SilverPalaceModManager.fromConfig(config, processes: watch())!;
    final src = Directory(p.join(tmp.path, 'src', 'Skin'))
      ..createSync(recursive: true);
    File(p.join(src.path, 'b_P.pak')).writeAsStringSync('b_P.pak');
    final skipped = <String, String>{};
    final imported = await manager.import([src.path], skipped: skipped);
    expect(imported.length, 1);
    expect(skipped, isEmpty);
    await manager.setCategory('Skin', 'alf');
    expect(await config.setEnabledModsOf('sp', ['Skin']), isTrue);

    write(p.join(root, 'dbghelp.dll'), 'fake');
    write(p.join(win64, 'dbghelp.dll'), 'fake');
    write(p.join(win64, 'Everlight', 'Everlight.asi'), 'asi');
    write(p.join(win64, 'Everlight', 'Configuration', 'Everlight.cfg'), 'cfg');
    write(p.join(win64, 'Everlight', 'Configuration', 'Everlight.sig'), 'sig');
    write(p.join(paks, 'ModlinqMods', 'alf', 'Skin', 'b_P.pak'), 'b_P.pak');
    write(p.join(paks, '~mods', 'alf', 'Skin', 'b_P.pak'), 'b_P.pak');
    write(p.join(paks, '~mods', 'alf', 'mine_P.pak'), 'hand');
    write(p.join(win64, 'other.dll'), 'other');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('removes loader, ModlinqMods and own ~mods copies, keeps the rest', () async {
    await SilverPalaceModule(processes: watch()).removeGameChanges(config);

    expect(File(p.join(root, 'dbghelp.dll')).existsSync(), isTrue);
    expect(File(p.join(win64, 'dbghelp.dll')).existsSync(), isTrue);
    expect(Directory(p.join(paks, 'ModlinqMods')).existsSync(), isFalse);
    expect(File(p.join(win64, 'Everlight', 'Everlight.asi')).existsSync(), isFalse);
    expect(File(p.join(paks, '~mods', 'alf', 'Skin', 'b_P.pak')).existsSync(), isFalse);
    expect(File(p.join(paks, '~mods', 'alf', 'mine_P.pak')).existsSync(), isTrue);
    expect(File(p.join(win64, 'other.dll')).existsSync(), isTrue);
  });

  test('a library mod with asi and dll never costs a foreign Win64 dll', () async {
    final lib = p.join(tmp.path, 'library', 'Hand');
    write(p.join(lib, 'foo.asi'), 'asi');
    write(p.join(lib, 'dbghelp.dll'), 'dll');
    write(p.join(win64, 'foo.asi'), 'asi');
    write(p.join(win64, 'dbghelp.dll'), 'dll');
    final manager = SilverPalaceModManager.fromConfig(config, processes: watch())!;

    final failed = manager.removeLegacyCopies(manager.listMods());
    expect(failed, isEmpty);
    expect(File(p.join(win64, 'dbghelp.dll')).existsSync(), isTrue);
    expect(File(p.join(win64, 'foo.asi')).existsSync(), isTrue);

    await SilverPalaceModule(processes: watch()).removeGameChanges(config);
    expect(File(p.join(win64, 'dbghelp.dll')).existsSync(), isTrue);
    expect(File(p.join(win64, 'foo.asi')).existsSync(), isTrue);
  });

  test('a running game makes removeGameChanges throw and keeps every file', () async {
    gameRunning = true;

    await expectLater(
      SilverPalaceModule(processes: watch()).removeGameChanges(config),
      throwsA(isA<StateError>()),
    );

    expect(File(p.join(win64, 'Everlight', 'Everlight.asi')).existsSync(), isTrue);
    expect(File(p.join(paks, 'ModlinqMods', 'alf', 'Skin', 'b_P.pak')).existsSync(), isTrue);
    expect(File(p.join(paks, '~mods', 'alf', 'Skin', 'b_P.pak')).existsSync(), isTrue);
    expect(File(p.join(win64, 'dbghelp.dll')).existsSync(), isTrue);
  });

  test('no valid game folder does nothing', () async {
    expect(await config.setGamePathOf('sp', p.join(tmp.path, 'nowhere')), isTrue);

    await SilverPalaceModule(processes: watch()).removeGameChanges(config);

    expect(File(p.join(win64, 'Everlight', 'Everlight.asi')).existsSync(), isTrue);
  });

  test('settingsKeys include the migration flag', () {
    expect(const SilverPalaceModule().settingsKeys, contains('sp_mods_folder_migrated'));
  });
}
