import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/packs/pack_installer.dart';
import 'package:modlinq/packs/pack_startup.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:modlinq/packs/packs_provider.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// The real notifier with config, store, start-up pass and download
/// swapped for scripted ones.
class _ScriptedPacks extends PacksNotifier {
  final ConfigService config;
  final PackStore store;
  final StartupResult? startup;

  /// Taken out of `installed_games` while the first pack downloads, the
  /// way the Games panel removal does it.
  final String? removeDuringFirst;

  /// Holds every download until completed, so a test can cancel it.
  final Completer<void>? gate;
  final List<String> fetched = [];

  _ScriptedPacks({
    required this.config,
    required this.store,
    this.startup,
    this.removeDuringFirst,
    this.gate,
  });

  @override
  Future<ConfigService> loadConfig() async => config;

  @override
  PackStore openStore() => store;

  @override
  Future<StartupResult> runStartupPass(ConfigService config) async =>
      startup ?? (throw const FileSystemException('Permission denied', '/packs'));

  @override
  Future<PackStatus> fetchPack(String key, SendPort progress, PackCancel cancel) async {
    fetched.add(key);
    final waitFor = gate;
    if (waitFor != null) await waitFor.future;
    if (cancel.isCancelled) throw PackCancelled(key);
    final removed = removeDuringFirst;
    if (removed != null && fetched.length == 1) {
      final rest = [...?config.installedGames]..remove(removed);
      expect(await config.setInstalledGames(rest), isTrue);
      expect(await store.delete(removed), isTrue);
      await refresh();
    }
    // What a finished swap leaves behind.
    File(p.join(store.dirOf(key), 'manifest.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    return const PackStatus(PackState.ok);
  }
}

void main() {
  late Directory tmp;
  late ConfigService config;
  late PackStore store;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('packs_provider_');
    store = PackStore(p.join(tmp.path, 'packs'));
    SharedPreferences.setMockInitialValues({
      'installed_games': ['zzz', 'nte', 'deadlock'],
    });
    config = ConfigService(await SharedPreferences.getInstance(), configDirectory: tmp.path);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  (ProviderContainer, _ScriptedPacks) open(_ScriptedPacks packs) {
    final container = ProviderContainer(overrides: [packsProvider.overrideWith(() => packs)]);
    addTearDown(container.dispose);
    final _ = container.read(packsProvider);
    return (container, packs);
  }

  const queued = StartupResult(
    migrated: true,
    statuses: {
      'zzz': PackStatus(PackState.missing),
      'nte': PackStatus(PackState.missing),
      'deadlock': PackStatus(PackState.missing),
    },
    toInstall: ['zzz', 'nte', 'deadlock'],
  );

  test('a game removed while the first-start packs download stays removed', () async {
    final (container, packs) = open(
      _ScriptedPacks(config: config, store: store, startup: queued, removeDuringFirst: 'deadlock'),
    );

    await container.read(packsProvider.notifier).start();

    expect(packs.fetched, ['zzz', 'nte']);
    expect(config.installedGames, ['zzz', 'nte']);
    expect(container.read(packsProvider).statuses.keys, unorderedEquals(['zzz', 'nte']));
    expect(container.read(packsProvider).jobs.containsKey('deadlock'), isFalse);
    expect(Directory(store.dirOf('deadlock')).existsSync(), isFalse);
  });

  test('a game removed while its own pack downloads leaves no pack and no status', () async {
    final (container, packs) = open(
      _ScriptedPacks(config: config, store: store, removeDuringFirst: 'sp'),
    );
    expect(await config.setInstalledGames(['zzz']), isTrue);

    await container.read(packsProvider.notifier).install('sp');

    expect(packs.fetched, ['sp']);
    expect(config.installedGames, ['zzz']);
    expect(container.read(packsProvider).statuses.containsKey('sp'), isFalse);
    expect(container.read(packsProvider).jobs.containsKey('sp'), isFalse);
    expect(Directory(store.dirOf('sp')).existsSync(), isFalse);
  });

  /// Starts installing [key] behind a closed gate, cancels it, then opens
  /// the gate and waits for the install to wind down.
  Future<ProviderContainer> cancelWhileRunning(String key) async {
    final gate = Completer<void>();
    final (container, _) = open(_ScriptedPacks(config: config, store: store, gate: gate));
    final packs = container.read(packsProvider.notifier);

    final run = packs.install(key);
    for (var i = 0; i < 100; i++) {
      if (container.read(packsProvider).jobs[key]?.running ?? false) break;
      await Future<void>.delayed(Duration.zero);
    }
    expect(container.read(packsProvider).jobs[key]?.running, isTrue);

    await packs.cancel(key);
    gate.complete();
    await run;
    return container;
  }

  test('cancelling a first install drops the game again', () async {
    final container = await cancelWhileRunning('sp');

    final state = container.read(packsProvider);
    expect(config.installedGames, ['zzz', 'nte', 'deadlock']);
    expect(state.statuses.containsKey('sp'), isFalse);
    expect(state.jobs.containsKey('sp'), isFalse);
    expect(Directory(store.dirOf('sp')).existsSync(), isFalse);
  });

  test('cancelling a repair keeps the game', () async {
    final container = await cancelWhileRunning('nte');

    final state = container.read(packsProvider);
    expect(config.installedGames, contains('nte'));
    expect(state.statuses.containsKey('nte'), isTrue);
    expect(state.jobs.containsKey('nte'), isFalse);
  });

  /// Leaves an unreadable manifest in [key]'s pack folder.
  void damage(String key) {
    File(p.join(store.dirOf(key), 'manifest.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
  }

  test('check files repairs a damaged pack through the download job', () async {
    final (container, packs) = open(_ScriptedPacks(config: config, store: store));
    damage('nte');

    final lines = await container.read(packsProvider.notifier).checkFiles();

    expect(packs.fetched, ['nte']);
    expect(lines, contains('nte repaired ok'));
    expect(container.read(packsProvider).jobs['nte']?.running, isFalse);
    expect(container.read(packsProvider).jobs['nte']?.error, isNull);
  });

  test('check files leaves a running download alone and reports it busy', () async {
    final gate = Completer<void>();
    final (container, packs) = open(_ScriptedPacks(config: config, store: store, gate: gate));
    final notifier = container.read(packsProvider.notifier);
    damage('nte');

    final run = notifier.install('nte');
    for (var i = 0; i < 100; i++) {
      if (container.read(packsProvider).jobs['nte']?.running ?? false) break;
      await Future<void>.delayed(Duration.zero);
    }
    expect(container.read(packsProvider).jobs['nte']?.running, isTrue);

    final lines = await notifier.checkFiles();

    expect(lines, contains('nte busy'));
    expect(packs.fetched, ['nte']);
    gate.complete();
    await run;
    expect(packs.fetched, ['nte']);
  });

  test('cancel without a running download changes nothing', () async {
    final (container, _) = open(_ScriptedPacks(config: config, store: store));
    final before = container.read(packsProvider);

    await container.read(packsProvider.notifier).cancel('zzz');

    expect(container.read(packsProvider), same(before));
    expect(config.installedGames, ['zzz', 'nte', 'deadlock']);
  });

  test('a failed start-up pass still lists every installed game, as damaged', () async {
    final (container, packs) = open(_ScriptedPacks(config: config, store: store));

    await container.read(packsProvider.notifier).start();

    final state = container.read(packsProvider);
    expect(state.ready, isTrue);
    expect(state.statuses.keys, unorderedEquals(['zzz', 'nte', 'deadlock']));
    expect(state.statuses['nte']?.state, PackState.damaged);
    expect(state.statuses['nte']?.detail, contains('Permission denied'));
    expect(state.noGames, isFalse);
    expect(packs.fetched, isEmpty);
  });

  test('no games only once ready, with nothing installed and nothing running', () {
    expect(const PacksState().noGames, isFalse);
    expect(const PacksState(ready: true).noGames, isTrue);
    expect(
      const PacksState(ready: true, jobs: {'nte': PackJob(running: true)}).noGames,
      isFalse,
    );
    expect(
      const PacksState(ready: true, statuses: {'nte': PackStatus(PackState.ok)}).noGames,
      isFalse,
    );
  });

  test('the first ready state picks a game even when the default one is installed', () {
    const statuses = {
      'zzz': PackStatus(PackState.ok),
      'deadlock': PackStatus(PackState.ok),
    };
    const starting = PacksState();
    const ready = PacksState(ready: true, statuses: statuses);

    // Start-up: the stored game has to win over the built-in zzz default.
    expect(ready.needsGamePick(starting, 'zzz'), isTrue);
    expect(ready.needsGamePick(null, 'zzz'), isTrue);
    // Later changes only move a selection that is no longer installed.
    expect(ready.needsGamePick(ready, 'zzz'), isFalse);
    expect(ready.needsGamePick(ready, 'sp'), isTrue);
    expect(starting.needsGamePick(null, 'zzz'), isFalse);
    expect(const PacksState(ready: true).needsGamePick(starting, 'zzz'), isFalse);
  });
}
