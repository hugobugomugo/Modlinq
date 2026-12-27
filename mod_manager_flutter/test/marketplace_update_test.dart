import 'dart:async';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/deadlock/deadlock_manager.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/gamebanana_client.dart';
import 'package:modlinq/services/marketplace_installer.dart';
import 'package:modlinq/services/nte_mod_installer.dart';
import 'package:modlinq/services/nte_mod_library.dart';
import 'package:modlinq/services/nte_mod_manager.dart';

const _gameinfo = '''
"GameInfo"
{
	FileSystem
	{
		SearchPaths
		{
			Game				citadel
		}
	}
}
''';

GameBananaFile _file(String name, {DateTime? addedAt}) => GameBananaFile(
  name: name,
  size: 1,
  downloadUrl: 'https://gamebanana.com/dl/$name',
  addedAt: addedAt,
);

/// A folder something else has open, the way Windows refuses to rename it.
class _HeldOpen implements Directory {
  final Directory _real;

  _HeldOpen(this._real);

  @override
  String get path => _real.path;

  @override
  bool existsSync() => _real.existsSync();

  @override
  List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  }) => _real.listSync(recursive: recursive, followLinks: followLinks);

  @override
  Directory renameSync(String newPath) =>
      throw FileSystemException('held open', path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Updating a marketplace mod swaps its files and keeps everything keyed by
/// its name. Old skins broke the camera after a Deadlock update, and the fix
/// was a newer upload of the same mod.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('checkTargetGame', () {
    late ConfigService config;
    late Directory tmp;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmp = Directory.systemTemp.createTempSync('target_game_');
      config = ConfigService(
        await SharedPreferences.getInstance(),
        configDirectory: tmp.path,
      );
    });

    tearDown(() => tmp.deleteSync(recursive: true));

    test('an xxmi job fails while another game is selected', () async {
      expect(await config.setCurrentGame('zzz'), isTrue);

      expect(
        () => MarketplaceInstaller.checkTargetGame(GameType.endfield, config),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Arknights: Endfield'),
          ),
        ),
      );
    });

    test('an xxmi job runs while its own game is selected', () async {
      expect(await config.setCurrentGame('endfield'), isTrue);

      MarketplaceInstaller.checkTargetGame(GameType.endfield, config);
    });

    test('a pak game job runs whatever is selected', () async {
      expect(await config.setCurrentGame('zzz'), isTrue);

      MarketplaceInstaller.checkTargetGame(GameType.nte, config);
    });
  });

  group('newerFiles', () {
    final installed = DateTime(2026, 10, 11);

    List<String> namesOf(List<GameBananaFile> files) =>
        files.map((file) => file.name).toList();

    test('keeps archives uploaded after the install, in listed order', () {
      final files = MarketplaceInstaller.newerFiles([
        _file('old_sounds.zip', addedAt: DateTime(2026, 6, 3)),
        _file('dark.7z', addedAt: DateTime(2026, 11, 5)),
        _file('default.7z', addedAt: DateTime(2026, 11, 5)),
      ], installed);

      expect(namesOf(files), ['dark.7z', 'default.7z']);
    });

    test('nothing when the install is current', () {
      expect(
        MarketplaceInstaller.newerFiles([
          _file('skin.zip', addedAt: DateTime(2026, 10, 1)),
        ], installed),
        isEmpty,
      );
    });

    test('nothing when GameBanana gives no upload time', () {
      expect(
        MarketplaceInstaller.newerFiles([_file('skin.zip')], installed),
        isEmpty,
      );
    });

    test('skips attachments that are not archives, same as an install', () {
      final files = MarketplaceInstaller.newerFiles([
        _file('readme.txt', addedAt: DateTime(2026, 12, 1)),
        _file('skin.zip', addedAt: DateTime(2026, 11, 1)),
      ], installed);

      expect(namesOf(files), ['skin.zip']);
    });
  });

  group('replaceInLibrary', () {
    late Directory tmp;
    late String gameRoot;
    late String libraryRoot;
    late DeadlockModManager manager;

    String addonFile(int slot) => p.join(
      gameRoot,
      'game',
      'citadel',
      'addons',
      'pak${slot.toString().padLeft(2, '0')}_dir.vpk',
    );

    void addLibraryMod(String name, String content) {
      File(p.join(libraryRoot, name, 'skin_dir.vpk'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);
    }

    String zipWith(String content) {
      final archive = Archive()
        ..addFile(ArchiveFile.string('skin_dir.vpk', content));
      final path = p.join(tmp.path, 'download.zip');
      File(path).writeAsBytesSync(ZipEncoder().encode(archive));
      return path;
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmp = Directory.systemTemp.createTempSync('marketplace_update_');
      gameRoot = p.join(tmp.path, 'Deadlock');
      libraryRoot = p.join(tmp.path, 'library');

      File(p.join(gameRoot, 'game', 'citadel', 'gameinfo.gi'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(_gameinfo);

      final config = ConfigService(
        await SharedPreferences.getInstance(),
        configDirectory: tmp.path,
      );
      await config.setDeadlockGamePath(gameRoot);
      await config.setDeadlockLibraryPath(libraryRoot);
      manager = DeadlockModManager.fromConfig(config)!;
    });

    tearDown(() => tmp.deleteSync(recursive: true));

    test('an enabled mod gets the new files in its old slot', () async {
      addLibraryMod('First', 'first');
      addLibraryMod('Mita over Mina', 'old');
      await manager.setEnabled('First', true);
      await manager.setEnabled('Mita over Mina', true);
      final slot = manager.installer.slotOf('Mita over Mina')!;

      final name = await MarketplaceInstaller.replaceInLibrary(
        manager,
        zipWith('camera fix'),
        'Mita over Mina',
      );

      expect(name, 'Mita over Mina');
      expect(manager.installer.slotOf('Mita over Mina'), slot);
      expect(File(addonFile(slot)).readAsStringSync(), 'camera fix');
      expect(manager.listMods().map((m) => m.name), [
        'First',
        'Mita over Mina',
      ]);
    });

    test('a disabled mod is updated and stays off', () async {
      addLibraryMod('Mita over Mina', 'old');

      await MarketplaceInstaller.replaceInLibrary(
        manager,
        zipWith('camera fix'),
        'Mita over Mina',
      );

      final mod = manager.library.findMod('Mita over Mina')!;
      expect(File(mod.files.single).readAsStringSync(), 'camera fix');
      expect(manager.installer.slotOf('Mita over Mina'), isNull);
    });

    test('new files that cannot take the name give it back', () {
      addLibraryMod('Skin', 'old');
      addLibraryMod('Skin (update)', 'new');

      expect(
        () => IOOverrides.runZoned(
          () => manager.library.replaceMod('Skin', 'Skin (update)'),
          createDirectory: (path) {
            final real = Zone.root.run(() => Directory(path));
            return p.basename(path) == 'Skin (update)' ? _HeldOpen(real) : real;
          },
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(manager.listMods().map((m) => m.name), ['Skin', 'Skin (update)']);
      final kept = File(p.join(libraryRoot, 'Skin', 'skin_dir.vpk'));
      expect(kept.readAsStringSync(), 'old');
    });

    test('files that cannot be swapped in leave the old mod, still on', () async {
      final nte = NteModManager(
        library: NteModLibrary(libraryRoot),
        installer: NteModInstaller(gameRoot),
        config: manager.config,
      );
      File(p.join(libraryRoot, 'Skin', 'skin.pak'))
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
      expect((await nte.setEnabled('Skin', true)).applied, ['Skin']);
      // A file sits where the old folder is parked during the swap.
      File(p.join(libraryRoot, 'Skin.modlinq-old')).writeAsStringSync('');
      final download = p.join(tmp.path, 'download.zip');
      File(download).writeAsBytesSync(
        ZipEncoder().encode(Archive()..addFile(ArchiveFile.string('skin.pak', 'new'))),
      );

      await expectLater(
        MarketplaceInstaller.replaceInLibrary(nte, download, 'Skin'),
        throwsA(anything),
      );

      final left = nte.listMods().single;
      expect(left.name, 'Skin');
      expect(left.enabled, isTrue);
      expect(File(left.files.single).readAsStringSync(), 'old');
    });

    test(
      'a mod deleted meanwhile is refused and leaves no leftovers',
      () async {
        await expectLater(
          MarketplaceInstaller.replaceInLibrary(
            manager,
            zipWith('camera fix'),
            'Mita over Mina',
          ),
          throwsStateError,
        );
        expect(manager.listMods(), isEmpty);
      },
    );
  });
}
