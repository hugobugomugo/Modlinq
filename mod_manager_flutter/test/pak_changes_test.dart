import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/silver_palace/silver_palace_detection.dart';
import 'package:modlinq/games/silver_palace/silver_palace_manager.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/game_process_watch.dart';

/// Changes that start while another one still copies in the background.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late Directory game;
  late String library;
  late SilverPalaceModManager manager;

  void mod(String name, {required int files, required int size}) {
    final bytes = List<int>.filled(size, 7);
    for (var i = 0; i < files; i++) {
      File(p.join(library, name, 'f${i}_P.pak'))
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
    }
  }

  List<String> inGame() => [
    if (game.existsSync())
      for (final entry in game.listSync(recursive: true).whereType<File>())
        p.relative(entry.path, from: game.path),
  ]..sort();

  Future<void> untilCopying() async {
    for (var i = 0; i < 5000 && inGame().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(inGame(), isNotEmpty);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('pak_changes_');
    final root = p.join(tmp.path, 'SP');
    library = p.join(tmp.path, 'library');
    game = Directory(
      p.join(root, 'SilverPalace', 'Content', 'Paks', SilverPalaceInstall.modFolderName),
    );
    game.parent.createSync(recursive: true);
    File(p.join(root, 'SilverPalace', 'Binaries', 'Win64', SilverPalaceDetection.shippingExe))
        .createSync(recursive: true);
    final config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
    expect(await config.setGamePathOf('sp', root), isTrue);
    expect(await config.setLibraryPathOf('sp', library), isTrue);
    expect(await config.setSpModsFolderMigrated(), isTrue);
    manager = SilverPalaceModManager.fromConfig(
      config,
      processes: GameProcessWatch(
        supported: true,
        list: (_) async => ProcessResult(0, 0, '', ''),
      ),
    )!;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a delete waits for the copy and leaves nothing in the game', () async {
    mod('Big', files: 300, size: 1 << 18);
    final on = manager.setEnabled('Big', true);
    await untilCopying();
    await manager.delete('Big');
    expect((await on).applied, ['Big']);
    expect(inGame(), isEmpty);
    expect(Directory(p.join(library, 'Big')).existsSync(), isFalse);
  });

  test('a rename waits for the copy and leaves no second one', () async {
    mod('Big', files: 300, size: 1 << 18);
    final on = manager.setEnabled('Big', true);
    await untilCopying();
    final renamed = await manager.rename('Big', 'Small');
    final _ = await on;
    expect(renamed.name, 'Small');
    expect(inGame().map((file) => p.split(file).first).toSet(), {'Small'});
    expect(manager.listMods().single.enabled, isTrue);
  });

  test('a reload in the middle does not bring switched off mods back', () async {
    final names = [for (var i = 0; i < 40; i++) 'M$i'];
    for (final name in names) {
      mod(name, files: 40, size: 100);
    }
    final _ = await manager.setAllEnabled(names, true);
    final off = manager.setAllEnabled(names, false);
    final reload = manager.syncWithIntent();
    expect((await off).applied, hasLength(40));
    expect((await reload).applied, isEmpty);
    expect((await manager.syncWithIntent()).applied, isEmpty);
    expect(inGame(), isEmpty);
  });

  test('a file that cannot be put in place leaves no half of it', () async {
    mod('A', files: 1, size: 10);
    Directory(p.join(game.path, 'A', 'f0_P.pak', 'x')).createSync(recursive: true);
    expect((await manager.setEnabled('A', true)).hasFailures, isTrue);
    expect(inGame(), isEmpty);
  });

  test('a folder set aside by a delete is no mod', () {
    mod('A', files: 1, size: 10);
    mod('.modlinq-update-1', files: 1, size: 10);
    expect(manager.listMods().map((mod) => mod.name), ['A']);
  });
}
