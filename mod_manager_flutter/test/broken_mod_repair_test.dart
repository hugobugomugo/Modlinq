import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/services/broken_mod_repair.dart';
import 'package:modlinq/services/broken_mods.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/gamebanana_client.dart';
import 'package:modlinq/services/marketplace_installer.dart';
import 'package:modlinq/services/marketplace_queue.dart';
import 'package:modlinq/services/platform_service_factory.dart';

GameBananaFile _file(String name, int year, {String? scan}) => GameBananaFile(
  name: name,
  size: 1,
  downloadUrl: 'https://gamebanana.com/dl/$name',
  addedAt: DateTime(year),
  analysisResult: scan,
);

class _FakeClient extends GameBananaClient {
  final Map<int, List<GameBananaFile>> byMod;
  int calls = 0;

  _FakeClient(this.byMod);

  @override
  Future<List<GameBananaFile>> files(int modId) async {
    calls++;
    return byMod[modId] ?? (throw StateError('no mod $modId'));
  }
}

/// The repair moves split parts aside and queues a reinstall that keeps the
/// broken mod's name. Nothing it touches is deleted.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('newestFile picks the newest clean archive', () {
    final picked = MarketplaceInstaller.newestFile([
      _file('old.zip', 2025),
      _file('new.zip', 2026),
      _file('flagged.zip', 2027, scan: 'suspicious'),
      _file('readme.txt', 2027),
    ]);

    expect(picked?.name, 'new.zip');
    expect(MarketplaceInstaller.newestFile(const []), isNull);
  });

  group('repair', () {
    late Directory tmp;
    late String library;
    late String links;
    late String backup;
    late ConfigService config;
    late _FakeClient client;
    late Completer<void> release;
    late MarketplaceQueue queue;
    late BrokenModRepair repair;

    void mod(String name, List<String> files) {
      for (final file in files) {
        File(p.join(library, name, file))
          ..createSync(recursive: true)
          ..writeAsStringSync('x');
      }
    }

    Future<void> activate(String name) async {
      Link(p.join(links, name)).createSync(p.join(library, name));
      expect(await config.addActiveMod(name), isTrue);
    }

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('broken_repair_');
      library = (Directory(p.join(tmp.path, 'library'))..createSync()).path;
      links = (Directory(p.join(tmp.path, 'Mods'))..createSync()).path;
      backup = p.join(tmp.path, 'data', 'backup', 'broken', 'endfield');

      SharedPreferences.setMockInitialValues({});
      config = ConfigService(
        await SharedPreferences.getInstance(),
        configDirectory: tmp.path,
      );
      expect(await config.setCurrentGame('endfield'), isTrue);
      expect(await config.setXxmiPaths('endfield', library, links), isTrue);
      expect(
        await config.setMarketplaceInstalled(
          'endfield',
          754351,
          true,
          name: 'Kay',
        ),
        isTrue,
      );

      mod('Kay', ['Textures/body.dds']);
      mod('Kay - Buffers', ['Body.buf']);
      mod('Kay - Meshes', ['Body.vb']);
      await activate('Kay');
      await activate('Kay - Buffers');
      await activate('Kay - Meshes');

      client = _FakeClient({
        754351: [_file('old.zip', 2025), _file('new.zip', 2026)],
      });
      release = Completer<void>();
      queue = MarketplaceQueue(
        worker: (job, _) async {
          await release.future;
          File(p.join(library, job.replaces!, 'Kay.ini')).writeAsStringSync('');
          return job.replaces!;
        },
      );
      repair = BrokenModRepair(
        config: config,
        client: client,
        queue: queue,
        platform: PlatformServiceFactory.getInstance(),
      );
    });

    tearDown(() {
      queue.dispose();
      tmp.deleteSync(recursive: true);
    });

    Future<BrokenModScan> scan() =>
        BrokenMods.scan(library, config.marketplaceInstalls('endfield'));

    test('backs up parts, unlinks them and queues the reinstall', () async {
      final result = await repair.run('endfield', await scan(), backup);

      expect(result.queued, 1);
      expect(result.movedParts, 2);
      expect(result.failed, isEmpty);

      for (final part in ['Kay - Buffers', 'Kay - Meshes']) {
        expect(Directory(p.join(library, part)).existsSync(), isFalse);
        expect(Directory(p.join(backup, part)).existsSync(), isTrue);
        expect(
          FileSystemEntity.typeSync(p.join(links, part), followLinks: false),
          FileSystemEntityType.notFound,
        );
        expect(config.activeMods, isNot(contains(part)));
      }
      expect(
        File(p.join(backup, 'Kay - Buffers', 'Body.buf')).existsSync(),
        isTrue,
      );

      expect(FileSystemEntity.isLinkSync(p.join(links, 'Kay')), isTrue);
      expect(config.activeMods, contains('Kay'));

      final job = queue.value.single;
      expect(job.mod.id, 754351);
      expect(job.file.name, 'new.zip');
      expect(job.gameKey, 'endfield');
      expect(job.replaces, 'Kay');

      // Clicked again while the download runs: nothing moves, nothing queues.
      final again = await repair.run('endfield', await scan(), backup);
      expect(again.queued, 0);
      expect(again.movedParts, 0);
      expect(queue.value, hasLength(1));

      release.complete();
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i < 100 && !queue.value.single.isFinished; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(queue.value.single.status, MarketplaceJobStatus.done);

      // Reinstalled: the next run finds nothing.
      final after = await scan();
      expect(after.mods, isEmpty);
      final third = await repair.run('endfield', after, backup);
      expect(third.queued, 0);
      expect(Directory(backup).listSync(), hasLength(2));
    });

    test('a mod with no download keeps its parts', () async {
      client.byMod.clear();

      final result = await repair.run('endfield', await scan(), backup);

      expect(result.queued, 0);
      expect(result.failed, hasLength(1));
      expect(Directory(p.join(library, 'Kay - Buffers')).existsSync(), isTrue);
      expect(
        FileSystemEntity.isLinkSync(p.join(links, 'Kay - Buffers')),
        isTrue,
      );
      expect(queue.value, isEmpty);
    });

    test('refuses while another game is selected', () async {
      final found = await scan();
      expect(await config.setCurrentGame('zzz'), isTrue);

      await expectLater(
        repair.run('endfield', found, backup),
        throwsA(isA<StateError>()),
      );
      expect(Directory(p.join(library, 'Kay - Buffers')).existsSync(), isTrue);
      expect(queue.value, isEmpty);
    });
  });

  test('replaceXxmiFolder swaps in place and keeps the old files', () async {
    final tmp = Directory.systemTemp.createTempSync('xxmi_replace_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final library = p.join(tmp.path, 'library');
    final backup = p.join(tmp.path, 'backup');
    File(
      p.join(library, 'Kay', 'Textures', 'a.dds'),
    ).createSync(recursive: true);
    File(p.join(library, 'Kay (2)', 'Kay.ini')).createSync(recursive: true);
    final link = Link(p.join(tmp.path, 'Mods', 'Kay'))
      ..createSync(p.join(library, 'Kay'), recursive: true);

    final kept = await MarketplaceInstaller.replaceXxmiFolder(
      library,
      'Kay',
      'Kay (2)',
      backup,
    );

    expect(File(p.join(library, 'Kay', 'Kay.ini')).existsSync(), isTrue);
    expect(Directory(p.join(library, 'Kay (2)')).existsSync(), isFalse);
    expect(File(p.join(link.path, 'Kay.ini')).existsSync(), isTrue);
    expect(kept, p.join(backup, 'Kay'));
    expect(File(p.join(kept, 'Textures', 'a.dds')).existsSync(), isTrue);
    expect(Directory(library).listSync().map((e) => p.basename(e.path)), [
      'Kay',
    ]);
  });
  for (final lockedName in ['Kay', 'Kay (2)']) {
    test(
      'replaceXxmiFolder puts everything back when $lockedName is locked',
      () async {
        final tmp = Directory.systemTemp.createTempSync('xxmi_replace_fail_');
        final library = p.join(tmp.path, 'library');
        final backup = p.join(tmp.path, 'backup');
        File(
          p.join(library, 'Kay', 'Textures', 'a.dds'),
        ).createSync(recursive: true);
        File(p.join(library, 'Kay (2)', 'Kay.ini')).createSync(recursive: true);
        final locked = p.join(library, lockedName);
        expect(Process.runSync('chmod', ['555', locked]).exitCode, 0);
        addTearDown(() {
          Process.runSync('chmod', ['755', locked]);
          tmp.deleteSync(recursive: true);
        });

        await expectLater(
          MarketplaceInstaller.replaceXxmiFolder(
            library,
            'Kay',
            'Kay (2)',
            backup,
          ),
          throwsA(isA<StateError>()),
        );

        expect(
          File(p.join(library, 'Kay', 'Textures', 'a.dds')).existsSync(),
          isTrue,
        );
        expect(File(p.join(library, 'Kay', 'Kay.ini')).existsSync(), isFalse);
        expect(
          File(p.join(library, 'Kay (2)', 'Kay.ini')).existsSync(),
          isTrue,
        );
        expect(Directory(backup).existsSync(), isFalse);
      },
      skip: Platform.isWindows,
    );
  }
}
