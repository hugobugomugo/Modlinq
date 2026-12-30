import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/games/silver_palace/silver_palace_detection.dart';
import 'package:modlinq/integrity/file_scan.dart';
import 'package:modlinq/integrity/installed_mods_check.dart';
import 'package:modlinq/integrity/integrity_check.dart';
import 'package:modlinq/integrity/integrity_finding.dart';
import 'package:modlinq/integrity/integrity_provider.dart';
import 'package:modlinq/integrity/integrity_repair.dart';
import 'package:modlinq/integrity/library_check.dart';
import 'package:modlinq/integrity/library_hashes.dart';
import 'package:modlinq/integrity/mod_check_input.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/gamebanana_client.dart';
import 'package:modlinq/services/marketplace_queue.dart';
import 'package:modlinq/services/mod_manager_service.dart';
import 'package:modlinq/services/platform_service_factory.dart';
import 'package:modlinq/utils/state_providers.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

GameBananaFile _file(String name, {String? scan}) => GameBananaFile(
  name: name,
  size: 1,
  downloadUrl: 'https://gamebanana.com/dl/$name',
  analysisResult: scan,
);

/// The real notifier after a check that found [findings].
class _CheckedNotifier extends IntegrityNotifier {
  final List<IntegrityFinding> findings;
  final IntegrityRepairer repairer;

  _CheckedNotifier(this.findings, this.repairer);

  @override
  IntegrityState build() => IntegrityState(
    report: IntegrityReport(
      findings: findings,
      finishedAt: DateTime.utc(2027),
      took: Duration.zero,
    ),
  );

  @override
  Future<IntegrityRepairer> openRepairer() async => repairer;
}

class _FakeClient extends GameBananaClient {
  List<GameBananaFile> answer = const [];

  @override
  Future<List<GameBananaFile>> files(int modId) async => answer;
}

/// What the buttons next to a finding do, and what they never touch.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late ConfigService config;
  late LibraryHashStore hashes;
  late ProviderContainer container;
  late _FakeClient client;
  late MarketplaceQueue queue;
  late List<MarketplaceJob> jobs;
  String? jobError;

  /// The folders of the linked game and of the pak game.
  late String zzzLibrary;
  late String zzzMods;
  late String spLibrary;
  late String spMods;

  File write(String path, [String content = 'x']) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('integrity_repair_');
    SharedPreferences.setMockInitialValues({});
    hashes = LibraryHashStore(p.join(tmp.path, 'hashes'));
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
      libraryHashes: hashes,
    );

    zzzLibrary = p.join(tmp.path, 'zzz_library');
    zzzMods = p.join(tmp.path, 'XXMI', 'Mods');
    final _ = Directory(zzzMods)..createSync(recursive: true);
    expect(await config.setZzzPaths(zzzLibrary, zzzMods), isTrue);

    final content = p.join(tmp.path, 'game', 'SilverPalace');
    spMods = p.join(content, 'Content', 'Paks', SilverPalaceInstall.modFolderName);
    spLibrary = p.join(tmp.path, 'sp_library');
    final _ = Directory(p.dirname(spMods))..createSync(recursive: true);
    final _ = write(
      p.join(content, 'Binaries', 'Win64', SilverPalaceDetection.shippingExe),
    );
    expect(await config.setGamePathOf('sp', p.join(tmp.path, 'game')), isTrue);
    expect(await config.setLibraryPathOf('sp', spLibrary), isTrue);

    client = _FakeClient();
    jobs = [];
    jobError = null;
    queue = MarketplaceQueue(
      worker: (job, _) async {
        jobs.add(job);
        final error = jobError;
        if (error != null) throw StateError(error);
        return job.replaces ?? '';
      },
    );
    container = ProviderContainer();
  });
  tearDown(() {
    container.dispose();
    queue.dispose();
    tmp.deleteSync(recursive: true);
  });

  IntegrityRepairer repairer() => IntegrityRepairer(
    config: config,
    hashes: hashes,
    platform: PlatformServiceFactory.getInstance(),
    linkedMods: ModManagerService(config, container),
    client: client,
    queue: queue,
  );

  Future<String?> repair(IntegrityFinding finding, FindingAction action) =>
      repairer().run(finding, action);

  Future<List<IntegrityFinding>> check(GameType game) =>
      checkInstalledMods(ModCheckInput.read(game, config)!, deep: true);

  Future<IntegrityFinding> only(GameType game, FindingKind kind) async {
    final found = await check(game);
    expect(found.map((f) => f.kind), [kind]);
    return found.single;
  }

  group('linked mods', () {
    setUp(() async {
      final _ = write(p.join(zzzLibrary, 'A', 'mod.ini'));
      expect(await config.addXxmiActiveMod('zzz', 'A'), isTrue);
    });

    Link link(String name) => Link(p.join(zzzMods, name));

    test('a missing link is made again', () async {
      final finding = await only(GameType.zzz, FindingKind.linkMissing);
      expect(await repair(finding, FindingAction.relink), isNull);
      expect(link('A').targetSync(), p.join(zzzLibrary, 'A'));
      expect(await check(GameType.zzz), isEmpty);
    });

    test('a link to nowhere and one to somewhere else', () async {
      final other = write(p.join(tmp.path, 'other', 'mine.ini'));
      link('A').createSync(p.join(tmp.path, 'gone'));
      final dangling = await only(GameType.zzz, FindingKind.linkDangling);
      expect(await repair(dangling, FindingAction.relink), isNull);
      expect(await check(GameType.zzz), isEmpty);

      link('A').updateSync(other.parent.path);
      final elsewhere = await only(GameType.zzz, FindingKind.linkElsewhere);
      expect(await repair(elsewhere, FindingAction.repoint), isNull);
      expect(await check(GameType.zzz), isEmpty);
      expect(other.existsSync(), isTrue);
    });

    test('a mods folder that is gone comes back with its links', () async {
      final _ = write(p.join(zzzLibrary, 'B', 'mod.ini'));
      final _ = write(p.join(zzzLibrary, 'Off', 'mod.ini'));
      expect(await config.addXxmiActiveMod('zzz', 'B'), isTrue);
      Directory(zzzMods).deleteSync();

      final finding = await only(GameType.zzz, FindingKind.modsFolderMissing);
      expect(await repair(finding, FindingAction.relink), isNull);
      expect(await check(GameType.zzz), isEmpty);
      expect(link('Off').existsSync(), isFalse);
    });

    test('nothing is linked over a real folder', () async {
      final finding = await only(GameType.zzz, FindingKind.linkMissing);
      final mine = write(p.join(zzzMods, 'A', 'mine.ini'));
      expect(
        await repair(finding, FindingAction.relink),
        startsWith('Changed'),
      );
      expect(mine.existsSync(), isTrue);
    });

    test('a linked mod is recorded as on, also in config.json', () async {
      link(
        'B',
      ).createSync(write(p.join(zzzLibrary, 'B', 'mod.ini')).parent.path);
      link('A').createSync(p.join(zzzLibrary, 'A'));
      final finding = await only(GameType.zzz, FindingKind.linkedNotRecorded);
      expect(await config.setCurrentGame('sp'), isTrue);

      expect(await repair(finding, FindingAction.recordOn), isNull);
      expect(config.xxmiActiveModsOf('zzz'), ['A', 'B']);
      expect(
        File(p.join(tmp.path, 'config.json')).readAsStringSync(),
        contains('"B"'),
      );
    });
  });

  group('pak mods', () {
    setUp(() async {
      for (final file in ['a.pak', 'b.pak']) {
        final _ = write(p.join(spLibrary, 'Skin', file), 'library $file');
      }
      expect(await config.setEnabledModsOf('sp', ['Skin']), isTrue);
    });

    File game(String mod, String file) => File(p.join(spMods, mod, file));

    void install(String mod, [Set<String> skip = const {}]) {
      for (final file in Directory(p.join(spLibrary, mod)).listSync()) {
        final name = p.basename(file.path);
        if (skip.contains(name)) continue;
        final _ = write(
          game(mod, name).path,
          (file as File).readAsStringSync(),
        );
      }
    }

    test('missing files go back, an edited one stays', () async {
      install('Skin', {'b.pak'});
      final finding = await only(
        GameType.silverPalace,
        FindingKind.gameFilesMissing,
      );
      final _ = write(game('Skin', 'a.pak').path, 'edited');
      expect(await repair(finding, FindingAction.restoreMissing), isNull);
      expect(game('Skin', 'a.pak').readAsStringSync(), 'edited');
      expect(
        await sameContent(
          game('Skin', 'b.pak').path,
          p.join(spLibrary, 'Skin', 'b.pak'),
        ),
        isTrue,
      );
    });

    test('copy from library replaces what differs', () async {
      install('Skin', {'b.pak'});
      final _ = write(game('Skin', 'a.pak').path, 'edited');
      final finding = await only(
        GameType.silverPalace,
        FindingKind.gameFilesDiffer,
      );
      expect(await repair(finding, FindingAction.copyFromLibrary), isNull);
      expect(await check(GameType.silverPalace), isEmpty);
      expect(Directory(p.join(spMods, 'Skin')).listSync(), hasLength(2));
    });

    test('a mod switched off since the check gets nothing back', () async {
      final finding = await only(
        GameType.silverPalace,
        FindingKind.gameFilesMissing,
      );
      expect(await config.setEnabledModsOf('sp', []), isTrue);
      expect(
        await repair(finding, FindingAction.restoreMissing),
        startsWith('Changed'),
      );
      expect(Directory(spMods).existsSync(), isFalse);
    });

    test('a leftover copy goes, other files next to it stay', () async {
      install('Skin', {'b.pak'});
      expect(await config.setEnabledModsOf('sp', []), isTrue);
      final mine = write(p.join(spMods, 'Skin', 'mine.txt'));
      final finding = await only(
        GameType.silverPalace,
        FindingKind.partialCopy,
      );
      expect(finding.count, 1);

      expect(await repair(finding, FindingAction.removeLeftover), isNull);
      expect(game('Skin', 'a.pak').existsSync(), isFalse);
      expect(mine.existsSync(), isTrue);
      expect(await check(GameType.silverPalace), isEmpty);
    });

    test('a second copy goes, the one the game uses stays', () async {
      install('Skin');
      final second = p.join(spMods, 'Old', 'Skin');
      final _ = write(p.join(second, 'a.pak'), 'library a.pak');
      final finding = await only(GameType.silverPalace, FindingKind.secondCopy);
      expect(await repair(finding, FindingAction.removeLeftover), isNull);
      expect(Directory(second).existsSync(), isFalse);
      expect(await check(GameType.silverPalace), isEmpty);
      expect(game('Skin', 'a.pak').existsSync(), isTrue);
    });

    test('more leftovers than the check showed are not removed', () async {
      install('Skin', {'b.pak'});
      expect(await config.setEnabledModsOf('sp', []), isTrue);
      final finding = await only(
        GameType.silverPalace,
        FindingKind.partialCopy,
      );
      final _ = write(p.join(spMods, 'Old', 'Skin', 'a.pak'));
      expect(
        await repair(finding, FindingAction.removeLeftover),
        startsWith('Changed'),
      );
      expect(game('Skin', 'a.pak').existsSync(), isTrue);
    });

    test('a copied mod is recorded as on', () async {
      install('Skin');
      expect(await config.setEnabledModsOf('sp', ['Other']), isTrue);
      final finding = await only(
        GameType.silverPalace,
        FindingKind.copiedNotRecorded,
      );
      expect(await repair(finding, FindingAction.recordOn), isNull);
      expect(config.enabledModsOf('sp'), ['Other', 'Skin']);
    });

    test('repairing the scope leaves an edited game file alone', () async {
      install('Skin', {'b.pak'});
      final _ = write(p.join(spLibrary, 'Tail', 'tail.pak'), 'library');
      final edited = write(game('Tail', 'tail.pak').path, 'edited');
      expect(await config.setEnabledModsOf('sp', ['Skin', 'Tail']), isTrue);
      final found = await check(GameType.silverPalace);
      expect(found.map((f) => f.kind), [
        FindingKind.gameFilesMissing,
        FindingKind.gameFilesDiffer,
      ]);

      final notifier = _CheckedNotifier(found, repairer());
      final scope = ProviderContainer(
        overrides: [integrityProvider.overrideWith(() => notifier)],
      );
      addTearDown(scope.dispose);
      expect(scope.read(integrityProvider).repaired, isEmpty);

      expect(await notifier.repairScope(IntegrityScope.mods), 1);
      expect(scope.read(integrityProvider).repaired, {found.first.id});
      expect(edited.readAsStringSync(), 'edited');
      expect((await check(GameType.silverPalace)).map((f) => f.kind), [
        FindingKind.gameFilesDiffer,
      ]);
    });

    test('the size pass counts mods that differ, once per run', () async {
      install('Skin', {'b.pak'});
      final _ = write(p.join(spLibrary, 'Tail', 'tail.pak'), 'library');
      final _ = write(game('Tail', 'tail.pak').path, 'edited');
      expect(await config.setEnabledModsOf('sp', ['Skin', 'Tail']), isTrue);

      final scope = ProviderContainer(
        overrides: [configServiceProvider.overrideWith((ref) async => config)],
      );
      addTearDown(scope.dispose);
      final notifier = scope.read(integrityProvider.notifier);
      final sp = GameRegistry.of(GameType.silverPalace);
      expect(await notifier.quickCheck(sp), 1);
      expect(await notifier.quickCheck(sp), 0);
      expect(await notifier.quickCheck(GameRegistry.of(GameType.zzz)), 0);
    });

    test('no folders are made where the game is gone', () async {
      final finding = await only(
        GameType.silverPalace,
        FindingKind.gameFilesMissing,
      );
      Directory(p.join(tmp.path, 'game')).deleteSync(recursive: true);
      expect(await repair(finding, FindingAction.restoreMissing), isNotNull);
      expect(Directory(p.join(tmp.path, 'game')).existsSync(), isFalse);
    });
  });

  group('mod library', () {
    Future<List<IntegrityFinding>> library(GameType game) async {
      final result = await checkLibrary(
        ModCheckInput.read(game, config)!,
        hashes.fileOf(game.key),
      );
      return result.findings;
    }

    Future<IntegrityFinding> changed(GameType game, String dir) async {
      final file = write(p.join(dir, 'M', 'a.pak'));
      expect(await hashes.recordMod(game.key, file.parent.path), isTrue);
      final _ = write(file.path, 'changed');
      return (await library(game)).single;
    }

    test('accepting takes the files as they are', () async {
      final finding = await changed(GameType.silverPalace, spLibrary);
      expect(finding.kind, FindingKind.libraryModChanged);
      expect(await repair(finding, FindingAction.accept), isNull);
      expect(await library(GameType.silverPalace), isEmpty);
    });

    test('a mod that is gone is forgotten, unless it came back', () async {
      final _ = await changed(GameType.silverPalace, spLibrary);
      final aside = p.join(tmp.path, 'aside');
      final _ = Directory(p.join(spLibrary, 'M')).renameSync(aside);
      final gone = (await library(GameType.silverPalace)).single;
      expect(gone.kind, FindingKind.libraryModGone);

      final _ = Directory(aside).renameSync(p.join(spLibrary, 'M'));
      expect(await repair(gone, FindingAction.forget), startsWith('Changed'));
      final _ = Directory(p.join(spLibrary, 'M')).renameSync(aside);
      expect(await repair(gone, FindingAction.forget), isNull);
      expect(await library(GameType.silverPalace), isEmpty);
    });

    test('a pak mod is deleted from library, game and settings', () async {
      final finding = await changed(GameType.silverPalace, spLibrary);
      final copy = write(p.join(spMods, 'M', 'a.pak'));
      expect(await config.setEnabledModsOf('sp', ['M']), isTrue);
      expect(await repair(finding, FindingAction.deleteMod), isNull);
      expect(Directory(p.join(spLibrary, 'M')).existsSync(), isFalse);
      expect(copy.existsSync(), isFalse);
      expect(config.enabledModsOf('sp'), isEmpty);
    });

    test('a linked mod is deleted only while its game is selected', () async {
      final finding = await changed(GameType.zzz, zzzLibrary);
      final folder = Directory(p.join(zzzLibrary, 'M'));
      expect(await config.setCurrentGame('sp'), isTrue);
      expect(
        await repair(finding, FindingAction.deleteMod),
        'Select Zenless Zone Zero in the sidebar to delete its mods or '
        'download them again.',
      );
      expect(folder.existsSync(), isTrue);

      expect(await config.setCurrentGame('zzz'), isTrue);
      expect(await repair(finding, FindingAction.deleteMod), isNull);
      expect(folder.existsSync(), isFalse);
    });

    group('download again', () {
      late IntegrityFinding finding;

      setUp(() async {
        expect(
          await config.setMarketplaceInstalled('sp', 77, true, name: 'M'),
          isTrue,
        );
        finding = await changed(GameType.silverPalace, spLibrary);
      });

      Future<String?> download() =>
          repair(finding, FindingAction.downloadAgain);

      test('takes the file the mod came from', () async {
        expect(finding.marketplace, isTrue);
        expect(await hashes.setArchive('sp', 'M', 'x.zip'), isTrue);
        client.answer = [_file('y.zip'), _file('x.zip'), _file('notes.txt')];
        expect(await download(), isNull);
        expect(jobs.single.file.name, 'x.zip');
        expect(jobs.single.replaces, 'M');
        expect(jobs.single.mod.id, 77);
        expect(jobs.single.gameKey, 'sp');
      });

      test('takes the only file, but never guesses between two', () async {
        client.answer = [_file('new.zip'), _file('notes.txt')];
        expect(await download(), isNull);
        expect(jobs.single.file.name, 'new.zip');

        client.answer = [_file('a.zip'), _file('b.zip')];
        expect(
          await download(),
          'Several files on GameBanana, reinstall it from the marketplace',
        );
        client.answer = [_file('a.zip', scan: 'suspicious')];
        expect(
          await download(),
          'GameBanana flagged this file, reinstall it from the marketplace',
        );
        client.answer = const [];
        expect(await download(), contains('no download'));
        expect(jobs, hasLength(1));
      });

      test('says why the download failed', () async {
        client.answer = [_file('a.zip')];
        jobError = 'Checksum mismatch, install aborted';
        expect(await download(), contains('Checksum mismatch'));
      });
    });
  });
}
