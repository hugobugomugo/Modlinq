import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/models/character_info.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/gamebanana_client.dart';
import 'package:modlinq/services/marketplace_queue.dart';
import 'package:modlinq/services/mod_updates.dart';
import 'package:modlinq/utils/mod_updates_provider.dart';
import 'package:modlinq/utils/state_providers.dart';

/// Which installed marketplace mods have a newer upload. GameBanana is a free
/// API, so it is asked rarely, and a machine that is offline must not notice.
void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('mod_updates_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  final installed = DateTime(2026, 6, 1);
  final before = installed.subtract(const Duration(days: 1));
  final after = installed.add(const Duration(days: 1));

  GameBananaFile file(String name, DateTime? addedAt, {String? scan}) =>
      GameBananaFile(
        name: name,
        size: 1,
        downloadUrl: 'https://example.invalid/$name',
        addedAt: addedAt,
        analysisResult: scan,
      );

  /// A mod folder with [files], all changed at [changed].
  InstalledMod mod(
    int id, {
    DateTime? at,
    Map<String, DateTime> files = const {},
  }) {
    final dir = Directory(p.join(tmp.path, 'library', 'Mod $id'))
      ..createSync(recursive: true);
    for (final MapEntry(key: name, value: changed) in files.entries) {
      File(p.join(dir.path, name))
        ..writeAsStringSync('')
        ..setLastModifiedSync(changed);
    }
    return (id: id, name: 'Mod $id', dir: dir.path, installedAt: at);
  }

  group('ModUpdateCheck.ask', () {
    /// GameBanana's download page listing [files].
    http.Response page(List<GameBananaFile> files) => http.Response(
      jsonEncode({
        '_aFiles': [
          for (final file in files)
            {
              '_sFile': file.name,
              '_nFilesize': file.size,
              '_sDownloadUrl': file.downloadUrl,
              '_tsDateAdded': file.addedAt!.millisecondsSinceEpoch ~/ 1000,
              '_sAnalysisResult': file.analysisResult,
            },
        ],
      }),
      200,
    );

    int idOf(http.Request request) => int.parse(request.url.pathSegments[2]);

    Future<ModUpdateAnswer> ask(
      List<InstalledMod> mods,
      Future<http.Response> Function(int id) answer, {
      Duration timeout = ModUpdateCheck.requestTimeout,
    }) => ModUpdateCheck.ask(
      GameBananaClient(client: MockClient((request) => answer(idOf(request)))),
      mods,
      timeout: timeout,
    );

    test('finds what was uploaded after the install', () async {
      final answer = await ask(
        [mod(1, at: installed), mod(2, at: installed)],
        (id) async => page([
          file('new.zip', id == 1 ? after : before),
          file('old.zip', before),
        ]),
      );

      expect(answer.reached, isTrue);
      expect(answer.problems, isEmpty);
      expect(answer.files[1]!.map((f) => f.name), ['new.zip']);
      expect(answer.files[2], isEmpty);
    });

    test(
      'files the app edits do not make an old install look new',
      () async {
        final late = after.add(const Duration(days: 1));

        final answer = await ask([
          mod(
            1,
            files: {'body.dds': before, 'mod.ini': late, 'Preview.png': late},
          ),
          mod(2, files: {'body.dds': late, 'mod.ini': before}),
        ], (id) async => page([file('new.zip', after)]));

        expect(answer.files[1], hasLength(1));
        expect(answer.files[2], isEmpty);
      },
      skip: Platform.isWindows ? 'goes by creation time there' : null,
    );

    test('a mod that is gone from the library is not asked about', () async {
      final asked = <int>[];

      final answer = await ask(
        [
          (
            id: 7,
            name: 'Gone',
            dir: p.join(tmp.path, 'gone'),
            installedAt: installed,
          ),
        ],
        (id) async {
          asked.add(id);
          return page([file('new.zip', after)]);
        },
      );

      expect(asked, isEmpty);
      expect(answer.files, isEmpty);
      expect(answer.reached, isTrue);
    });

    test(
      'a mod GameBanana took down has no files, whatever the status',
      () async {
        final answer = await ask(
          [for (var id = 1; id <= 8; id++) mod(id, at: installed)],
          (id) async => id < 8
              ? http.Response(
                  '{"_sErrorCode":"NO_SUCH_RECORD"}',
                  id.isEven ? 200 : 404,
                )
              : page([file('new.zip', after)]),
        );

        expect(answer.reached, isTrue);
        expect(answer.problems, isEmpty);
        expect(answer.files, hasLength(8));
        expect(
          [
            for (final MapEntry(key: id, value: files) in answer.files.entries)
              if (files.isNotEmpty) id,
          ],
          [8],
        );
      },
    );

    test('trouble with one mod does not stop the others', () async {
      final answer = await ask(
        [for (var id = 1; id <= 8; id++) mod(id, at: installed)],
        (id) async =>
            id < 8 ? http.Response('', 500) : page([file('new.zip', after)]),
      );

      expect(answer.reached, isTrue);
      expect(answer.files.keys, [8]);
      expect(answer.problems, hasLength(7));
      expect(answer.problems.first, contains('Mod 1'));
    });

    test('stops when GameBanana asks for less', () async {
      var asked = 0;

      final answer = await ask(
        [for (var id = 1; id <= 40; id++) mod(id, at: installed)],
        (id) async {
          asked++;
          return id < 8
              ? page([file('new.zip', after)])
              : http.Response('', 429);
        },
      );

      expect(answer.reached, isFalse);
      expect(answer.files, hasLength(7));
      expect(asked, 12);
    });

    test('offline stops after the first few', () async {
      var asked = 0;

      final answer = await ask(
        [for (var id = 1; id <= 40; id++) mod(id, at: installed)],
        (id) async {
          asked++;
          throw const SocketException('Failed host lookup');
        },
      );

      expect(answer.reached, isFalse);
      expect(answer.files, isEmpty);
      expect(asked, lessThanOrEqualTo(6));
    });

    test('a connection that hangs counts as offline', () async {
      final answer = await ask(
        [mod(1, at: installed)],
        (id) => Completer<http.Response>().future,
        timeout: const Duration(milliseconds: 50),
      );

      expect(answer.reached, isFalse);
    });

    test('asks for a handful at a time', () async {
      var running = 0;
      var most = 0;

      final answer = await ask(
        [for (var id = 1; id <= 20; id++) mod(id, at: installed)],
        (id) async {
          running++;
          if (running > most) most = running;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          running--;
          return page([file('new.zip', after)]);
        },
      );

      expect(answer.files, hasLength(20));
      expect(most, inInclusiveRange(2, 6));
    });

    test('runs in an isolate of its own', () async {
      final answer = await const ModUpdateCheck().run([
        (
          id: 7,
          name: 'Gone',
          dir: p.join(tmp.path, 'gone'),
          installedAt: installed,
        ),
      ]);

      expect(answer.reached, isTrue);
    });
  });

  group('modUpdatesProvider', () {
    late ConfigService config;
    late _FakeCheck check;
    late MarketplaceQueue queue;

    ProviderContainer container() {
      final container = ProviderContainer(
        overrides: [
          configServiceProvider.overrideWith((ref) async => config),
          modUpdateCheckProvider.overrideWithValue(check),
          marketplaceQueueProvider.overrideWithValue(queue),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    /// What the badges show right now.
    Future<Map<String, List<String>>> shown(ProviderContainer container) async {
      await pumpEventQueue();
      final updates = await container.read(modUpdatesProvider.future);
      return {
        for (final MapEntry(key: name, value: update) in updates.entries)
          name: [for (final file in update.files) file.name],
      };
    }

    Future<bool> run(ProviderContainer container, {bool force = false}) =>
        container.read(modUpdatesProvider.notifier).check(force: force);

    /// Moves the last check of [gameKey] to [ago] before now.
    Future<void> backdate(String gameKey, Duration ago) async {
      final record = jsonDecode(config.modUpdatesOf(gameKey)!) as Map;
      record['checkedAt'] = DateTime.now().subtract(ago).millisecondsSinceEpoch;
      expect(await config.setModUpdatesOf(gameKey, jsonEncode(record)), isTrue);
    }

    final soon = DateTime.now().add(const Duration(days: 1));

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      config = ConfigService(prefs, configDirectory: tmp.path);
      check = _FakeCheck();
      queue = MarketplaceQueue(
        worker: (job, onProgress) async {
          final _ = await config.setMarketplaceInstalled(
            job.gameKey,
            job.mod.id,
            true,
            name: job.replaces,
          );
          return job.replaces!;
        },
      );

      final paths = await config.setXxmiPaths(
        'zzz',
        p.join(tmp.path, 'zzz'),
        p.join(tmp.path, 'zzz_links'),
      );
      expect(paths, isTrue);
      for (final (id, name) in [(1, 'Kay'), (2, 'Ellen'), (3, 'Miyabi')]) {
        final saved = await config.setMarketplaceInstalled(
          'zzz',
          id,
          true,
          name: name,
        );
        expect(saved, isTrue);
      }
    });

    test('shows what the check found, and again after a restart', () async {
      check.files = {
        1: [file('kay2.zip', soon)],
        2: const [],
      };
      final first = container();
      expect(await shown(first), isEmpty);

      expect(await run(first), isTrue);
      expect(await shown(first), {
        'Kay': ['kay2.zip'],
      });
      expect(check.asked.single.map((mod) => mod.name), [
        'Kay',
        'Ellen',
        'Miyabi',
      ]);
      expect(check.asked.single.first.dir, p.join(tmp.path, 'zzz', 'Kay'));
      expect(check.asked.single.first.installedAt, isNotNull);
      expect(ModUpdateRecord.read(config, 'zzz').files.keys, [1]);

      expect(await shown(container()), {
        'Kay': ['kay2.zip'],
      });
      expect(check.asked, hasLength(1));
    });

    test('asks once an hour, or when told to', () async {
      final all = container();

      expect(await run(all), isTrue);
      expect(await run(all), isTrue);
      expect(check.asked, hasLength(1));

      expect(await run(all, force: true), isTrue);
      expect(check.asked, hasLength(2));

      await backdate('zzz', const Duration(minutes: 59));
      expect(await run(all), isTrue);
      expect(check.asked, hasLength(2));

      await backdate('zzz', const Duration(minutes: 61));
      expect(await run(all), isTrue);
      expect(check.asked, hasLength(3));

      // The clock was set back since: "in an hour" could be in a year.
      await backdate('zzz', const Duration(days: -365));
      expect(await run(all), isTrue);
      expect(check.asked, hasLength(4));
    });

    test('two requests at once share one check', () async {
      final all = container();

      final done = await Future.wait([run(all), run(all, force: true)]);

      expect(done, [isTrue, isTrue]);
      expect(check.asked, hasLength(1));
    });

    test('a game without marketplace mods asks nothing', () async {
      final all = container();
      all.read(selectedGameProvider.notifier).setValue(GameType.deadlock);

      expect(await run(all, force: true), isTrue);

      expect(check.asked, isEmpty);
      expect(await shown(all), isEmpty);
    });

    test('offline keeps what is known and tries again next time', () async {
      check.files = {
        1: [file('kay2.zip', soon)],
      };
      final all = container();
      expect(await run(all), isTrue);
      await backdate('zzz', const Duration(hours: 2));

      check
        ..files = {
          2: [file('ellen2.zip', soon)],
        }
        ..reached = false;
      expect(await run(all), isFalse);
      expect(await shown(all), {
        'Kay': ['kay2.zip'],
        'Ellen': ['ellen2.zip'],
      });

      expect(await run(all), isFalse);
      expect(check.asked, hasLength(3));
    });

    test('a mod without an answer keeps its badge', () async {
      check.files = {
        1: [file('kay2.zip', soon)],
        2: [file('ellen2.zip', soon)],
      };
      final all = container();
      expect(await run(all), isTrue);

      check.files = {2: const []};
      expect(await run(all, force: true), isTrue);

      expect(await shown(all), {
        'Kay': ['kay2.zip'],
      });
    });

    test('a check that breaks is a failed one, not a crash', () async {
      check.error = StateError('isolate died');
      final all = container();

      expect(await run(all), isFalse);
      check.error = null;
      expect(await run(all), isTrue);
    });

    test('an update that is gone from GameBanana loses its badge', () async {
      check.files = {
        1: [file('kay2.zip', soon)],
      };
      final all = container();
      expect(await run(all), isTrue);

      check.files = {1: const []};
      expect(await run(all, force: true), isTrue);

      expect(await shown(all), isEmpty);
    });

    test('newest first, without what GameBanana flagged', () async {
      check.files = {
        1: [
          file('blue.zip', soon),
          file('bad.zip', soon.add(const Duration(days: 9)), scan: 'warn'),
          file('red.zip', soon.add(const Duration(hours: 1)), scan: 'ok'),
        ],
        2: [file('bad.zip', soon, scan: 'warn')],
      };
      final all = container();

      expect(await run(all), isTrue);

      expect(await shown(all), {
        'Kay': ['red.zip', 'blue.zip'],
      });
      final update = (await all.read(modUpdatesProvider.future))['Kay']!;
      expect(update.newest.name, 'red.zip');
      expect(update.modId, 1);
    });

    test('the badge goes when the mod is updated', () async {
      final soonOver = DateTime.now().add(const Duration(milliseconds: 5));
      check.files = {
        1: [file('kay2.zip', soonOver)],
        2: [file('ellen2.zip', soon)],
      };
      final all = container();
      expect(await run(all), isTrue);
      expect(await shown(all), hasLength(2));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(all.read(modUpdatesProvider.notifier).install('Kay'), isTrue);
      final job = queue.jobFor(1, 'zzz')!;
      expect((job.replaces, job.file.name), ('Kay', 'kay2.zip'));

      expect(await shown(all), {
        'Ellen': ['ellen2.zip'],
      });
      expect(queue.jobFor(1, 'zzz')!.status, MarketplaceJobStatus.done);
      expect(await shown(container()), {
        'Ellen': ['ellen2.zip'],
      });
    });

    test('installs the file the user picked, and only known updates', () async {
      final red = file('red.zip', soon);
      check.files = {
        1: [file('blue.zip', soon), red],
      };
      final all = container();
      expect(await run(all), isTrue);
      final _ = await shown(all);
      final updates = all.read(modUpdatesProvider.notifier);

      expect(updates.install('Ellen'), isFalse);
      expect(updates.install('Kay', file: red), isTrue);
      expect(queue.jobFor(1, 'zzz')!.file.name, 'red.zip');
      expect(updates.install('Kay'), isFalse, reason: 'already queued');
    });

    test('follows a mod that is renamed or deleted', () async {
      check.files = {
        1: [file('kay2.zip', soon)],
        2: [file('ellen2.zip', soon)],
      };
      final all = container();
      expect(await run(all), isTrue);
      expect(await shown(all), hasLength(2));

      expect(
        await config.renameMarketplaceInstall('zzz', 'Kay', 'Agent Kay'),
        isTrue,
      );
      expect(await config.forgetMarketplaceInstall('zzz', 'Ellen'), isTrue);
      // The mods screen loads its list again after both.
      all.read(charactersProvider.notifier).setValue([
        CharacterInfo(id: 'all', name: 'All', skins: const []),
      ]);

      expect(await shown(all), {
        'Agent Kay': ['kay2.zip'],
      });

      check.files = const {};
      expect(await run(all, force: true), isTrue);
      final record = ModUpdateRecord.read(config, 'zzz');
      expect(record.files.keys, [1], reason: 'the deleted mod is forgotten');
    });

    test('a check that ends after a game switch stays with its game', () async {
      final saved = await config.setMarketplaceInstalled(
        'nte',
        9,
        true,
        name: 'Mint',
      );
      expect(saved, isTrue);
      final gate = Completer<void>();
      check
        ..files = {
          1: [file('kay2.zip', soon)],
        }
        ..gate = gate.future;
      final all = container();

      final zzz = run(all);
      all.read(selectedGameProvider.notifier).setValue(GameType.nte);
      expect(await shown(all), isEmpty);
      gate.complete();

      expect(await zzz, isTrue);
      expect(await shown(all), isEmpty);
      expect(config.modUpdatesOf('nte'), isNull);
      all.read(selectedGameProvider.notifier).setValue(GameType.zzz);
      expect(await shown(all), {
        'Kay': ['kay2.zip'],
      });
    });

    test('an unreadable record is a check that never ran', () async {
      for (final broken in ['{', '[]', '{"checkedAt":"x","files":{"1":[3]}}']) {
        expect(await config.setModUpdatesOf('zzz', broken), isTrue);
        final all = container();

        expect(await shown(all), isEmpty, reason: broken);
        final asked = check.asked.length;
        expect(await run(all), isTrue);
        expect(check.asked, hasLength(asked + 1), reason: broken);
      }
    });
  });

  test('the records go with the library of a removed game', () {
    for (final module in GameRegistry.modules) {
      expect(
        module.libraryKeys,
        containsAll([
          'marketplace_installed_at_${module.key}',
          'marketplace_updates_${module.key}',
        ]),
      );
    }
  });
}

class _FakeCheck extends ModUpdateCheck {
  final List<List<InstalledMod>> asked = [];
  Map<int, List<GameBananaFile>> files = const {};
  bool reached = true;
  Object? error;
  Future<void>? gate;

  @override
  Future<ModUpdateAnswer> run(List<InstalledMod> mods) async {
    asked.add(mods);
    await gate;
    if (error case final error?) throw error;
    return ModUpdateAnswer(files: files, reached: reached, problems: const []);
  }
}
