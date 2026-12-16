import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_version.dart';
import '../games/game_registry.dart';
import '../services/api_service.dart';
import '../services/app_log.dart';
import '../services/config_service.dart';
import '../services/update_service.dart';
import '../utils/path_helper.dart';
import 'pack_contents.dart';
import 'pack_installer.dart';
import 'pack_startup.dart';
import 'pack_store.dart';

/// One pack download, as the Games panel shows it.
class PackJob {
  /// 0..1 while a download runs.
  final double progress;

  /// Why the last attempt failed, or null.
  final String? error;
  final bool running;

  const PackJob({this.progress = 0, this.error, this.running = false});
}

class PacksState {
  /// Pack state of every installed game.
  final Map<String, PackStatus> statuses;

  /// Downloads started in this session, running or finished.
  final Map<String, PackJob> jobs;

  /// True when this start migrated a config from before packs.
  final bool migrated;

  /// True once the start-up pass is done. Until then `installed_games` may
  /// still be about to be written, so an empty game list means nothing yet.
  final bool ready;

  const PacksState({
    this.statuses = const {},
    this.jobs = const {},
    this.migrated = false,
    this.ready = false,
  });

  /// Ready with no installed game and no download running: the mods and
  /// marketplace tabs have nothing to show.
  bool get noGames {
    if (!ready || statuses.isNotEmpty) return false;
    if (jobs.length > packKeys.length) throw StateError('more pack jobs than packs');
    for (final job in jobs.values) {
      if (job.running) return false;
    }
    return true;
  }

  /// Whether the selection has to move onto an installed game, coming from
  /// [previous]: once when the start-up pass is done, so the stored game
  /// replaces the built-in default, and whenever [selected] is not installed.
  bool needsGamePick(PacksState? previous, String selected) {
    if (selected.isEmpty) throw ArgumentError.value(selected, 'selected');
    if (statuses.length > packKeys.length) throw StateError('more pack states than packs');
    if (!ready || statuses.isEmpty) return false;
    final firstReady = previous == null || !previous.ready;
    return firstReady || !statuses.containsKey(selected);
  }

  PacksState copyWith({
    Map<String, PackStatus>? statuses,
    Map<String, PackJob>? jobs,
    bool? migrated,
    bool? ready,
  }) => PacksState(
    statuses: statuses ?? this.statuses,
    jobs: jobs ?? this.jobs,
    migrated: migrated ?? this.migrated,
    ready: ready ?? this.ready,
  );
}

/// Owns pack state for the whole app: the start-up pass, downloads and
/// their progress. Nothing here throws to the UI; failures land in
/// [PackJob.error] and the log.
class PacksNotifier extends Notifier<PacksState> {
  Future<List<String>>? _startup;

  /// The cancel handle of every running download, by game key.
  final Map<String, PackCancel> _cancels = {};

  @override
  PacksState build() => const PacksState();

  /// Runs [PackStartup] once per app run, then fetches what it asked for,
  /// one pack at a time.
  Future<void> start() async {
    if (_startup != null) return;
    final startup = _runStartup();
    _startup = startup;

    final toInstall = await startup;
    if (toInstall.length > packKeys.length) throw StateError('more packs queued than exist');
    for (final key in toInstall) {
      // A game removed while an earlier pack downloaded is skipped here.
      await _fetch(key, addToInstalled: false);
    }
  }

  Future<List<String>> _runStartup() async {
    try {
      final result = await runStartupPass(await loadConfig());
      if (!ref.mounted) return const [];
      state = state.copyWith(statuses: result.statuses, migrated: result.migrated, ready: true);
      return result.toInstall;
    } catch (e, stack) {
      AppLog.error('Pack start-up failed', error: e, stack: stack);
      final statuses = await _damagedStatuses('$e');
      if (ref.mounted) state = state.copyWith(statuses: statuses, ready: true);
      return const [];
    }
  }

  /// Every installed game marked damaged with [error], so a failed start-up
  /// pass still shows the games and offers Repair instead of hiding them.
  Future<Map<String, PackStatus>> _damagedStatuses(String error) async {
    if (error.isEmpty) throw ArgumentError.value(error, 'error');
    try {
      final installed = GameRegistry.installed(await loadConfig());
      if (installed.length > packKeys.length) throw StateError('more games installed than exist');
      return {for (final module in installed) module.key: PackStatus(PackState.damaged, error)};
    } catch (e, stack) {
      AppLog.error('Reading the installed games failed', error: e, stack: stack);
      return const {};
    }
  }

  /// Adds [key] to the installed games and fetches its pack. Never throws:
  /// a failure is stored in `jobs[key].error` and the old pack, if any,
  /// stays in use.
  Future<void> install(String key) async {
    if (!packKeys.contains(key)) {
      AppLog.warn('Ignoring install of unknown pack', details: key);
      return;
    }
    if (!ref.mounted) return;
    await _fetch(key, addToInstalled: true);
  }

  /// [addToInstalled] is the user asking for the game. Without it the pack
  /// is only fetched while the game is still installed.
  Future<void> _fetch(String key, {required bool addToInstalled}) async {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    if (state.jobs[key]?.running ?? false) return;
    final cancel = PackCancel();
    _cancels[key] = cancel;
    _setJob(key, const PackJob(running: true));

    final port = ReceivePort();
    final progress = port.listen((message) {
      if (message is double && ref.mounted) _setJob(key, PackJob(running: true, progress: message));
    });
    var added = false;
    try {
      // A start-up sweep deletes half-finished installs, so wait for it.
      final startup = _startup;
      if (startup != null) {
        final _ = await startup;
      }
      final config = await loadConfig();
      if (addToInstalled) {
        added = await _addInstalled(config, key);
      } else if (!_isInstalled(config, key)) {
        AppLog.info('Skipping the pack of a removed game', details: key);
        _forget(key);
        return;
      }
      final status = await fetchPack(key, port.sendPort, cancel);
      await _finish(key, status, null);
    } on PackCancelled {
      await _cancelled(key, added);
    } catch (e, stack) {
      AppLog.error('Installing pack $key failed', error: e, stack: stack);
      await _finish(key, await _verifyQuietly(key), '$e');
    } finally {
      if (identical(_cancels[key], cancel)) _cancels.remove(key);
      await progress.cancel();
      port.close();
    }
  }

  /// Stops [key]'s running download. The old pack, if any, stays in use.
  /// Without a running download it only logs.
  Future<void> cancel(String key) async {
    if (!packKeys.contains(key)) {
      AppLog.warn('Ignoring cancel of unknown pack', details: key);
      return;
    }
    final running = _cancels[key];
    if (running == null) {
      AppLog.info('No pack download to cancel', details: key);
      return;
    }
    AppLog.info('Cancelling pack download', details: key);
    running.cancel();
  }

  /// Winds a cancelled install down: a game this install added is dropped
  /// again, a game that was already there keeps its old pack.
  Future<void> _cancelled(String key, bool added) async {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    if (!ref.mounted) return;
    AppLog.info('Pack install cancelled', details: key);
    if (added) await _dropInstalledQuietly(key);
    if (!await _stillInstalled(key)) {
      _forget(key);
      return;
    }
    final status = await _verifyQuietly(key);
    if (!ref.mounted) return;
    state = state.copyWith(
      statuses: {...state.statuses, key: status},
      jobs: {...state.jobs}..remove(key),
    );
  }

  Future<void> _dropInstalledQuietly(String key) async {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    try {
      final config = await loadConfig();
      final installed = [...?config.installedGames];
      if (installed.length > 64) throw StateError('installed_games has ${installed.length} entries');
      installed.remove(key);
      if (!await config.setInstalledGames(installed)) {
        AppLog.warn('Could not drop a cancelled game from the installed games', details: key);
      }
    } catch (e, stack) {
      AppLog.error('Dropping cancelled game $key failed', error: e, stack: stack);
    }
  }

  /// Checks every installed game's pack and repairs a damaged one with the
  /// same download the Games panel runs, so it shows there and can be
  /// cancelled. A game whose download is already running is left alone
  /// and reported busy. One line per game.
  Future<List<String>> checkFiles() async {
    if (!ref.mounted) throw StateError('packs state is gone');
    final installed = GameRegistry.installed(await loadConfig());
    if (installed.length > packKeys.length) throw StateError('more games installed than exist');

    final lines = <String>[];
    for (final module in installed) {
      lines.add(await _checkAndRepair(module.key));
    }
    return lines;
  }

  /// One line for [key]: its state, or what the repair did.
  Future<String> _checkAndRepair(String key) async {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    if (!ref.mounted) return '$key not checked';
    if (_running(key)) return '$key busy';
    final status = await _verifyQuietly(key);
    if (status.state != PackState.damaged) return '$key ${status.state.name}';

    AppLog.warn('Pack $key damaged', details: status.detail);
    // The Games panel may have started it while the check ran.
    if (!ref.mounted) return '$key not repaired';
    if (_running(key)) return '$key busy';
    await _fetch(key, addToInstalled: false);
    if (!ref.mounted) return '$key not repaired';

    final job = state.jobs[key];
    if (job == null) return '$key repair cancelled';
    final error = job.error;
    if (error != null) return '$key repair failed: $error';
    return '$key repaired ${state.statuses[key]?.state.name ?? 'gone'}';
  }

  bool _running(String key) {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    if (state.jobs.length > packKeys.length) throw StateError('more pack jobs than packs');
    return state.jobs[key]?.running ?? false;
  }

  /// Checks every installed game's pack again, e.g. after a removal.
  Future<void> refresh() async {
    try {
      final installed = GameRegistry.installed(await loadConfig());
      if (installed.length > packKeys.length) throw StateError('more games installed than exist');

      final statuses = <String, PackStatus>{};
      for (final module in installed) {
        statuses[module.key] = await _verifyQuietly(module.key);
      }
      final jobs = <String, PackJob>{};
      for (final entry in state.jobs.entries) {
        if (entry.value.running || statuses.containsKey(entry.key)) jobs[entry.key] = entry.value;
      }
      if (ref.mounted) state = state.copyWith(statuses: statuses, jobs: jobs);
    } catch (e, stack) {
      AppLog.error('Refreshing pack state failed', error: e, stack: stack);
    }
  }

  /// The config every pack step reads. Tests hand in their own.
  @protected
  Future<ConfigService> loadConfig() async {
    if (!ref.mounted) throw StateError('packs state is gone');
    final config = await ApiService.getConfigService();
    if (!ref.mounted) throw StateError('packs state is gone');
    return config;
  }

  /// The folder holding every pack. Tests point it at a temp folder.
  @protected
  PackStore openStore() {
    final root = PackStore.defaultRoot();
    if (root.trim().isEmpty) throw StateError('no app data folder');
    if (!ref.mounted) throw StateError('packs state is gone');
    return PackStore(root);
  }

  /// The once-per-run [PackStartup] pass.
  @protected
  Future<StartupResult> runStartupPass(ConfigService config) {
    final installDir = UpdateService.installDir().path;
    if (installDir.trim().isEmpty) throw StateError('no install folder');
    if (!ref.mounted) throw StateError('packs state is gone');
    return PackStartup(
      config: config,
      store: openStore(),
      appDataPath: PathHelper.getAppDataPath(),
      installDir: installDir,
      appVersion: appVersion,
    ).run();
  }

  /// Downloads and installs [key]'s pack, reporting 0..1 on [progress].
  /// Throws [PackCancelled] when [cancel] stopped it.
  @protected
  Future<PackStatus> fetchPack(String key, SendPort progress, PackCancel cancel) {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    final installDir = UpdateService.installDir().path;
    if (installDir.trim().isEmpty) throw StateError('no install folder');
    return PackInstaller(
      store: openStore(),
      installDir: installDir,
      appVersion: appVersion,
    ).install(key, progress: progress, cancel: cancel);
  }

  /// True when this call added [key].
  static Future<bool> _addInstalled(ConfigService config, String key) async {
    final installed = [...?config.installedGames];
    if (installed.length > 64) throw StateError('installed_games has ${installed.length} entries');
    if (installed.contains(key)) return false;
    if (!await config.setInstalledGames([...installed, key])) {
      throw StateError('could not save the installed games');
    }
    return true;
  }

  static bool _isInstalled(ConfigService config, String key) {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    final installed = config.installedGames ?? const <String>[];
    if (installed.length > 64) throw StateError('installed_games has ${installed.length} entries');
    return installed.contains(key);
  }

  /// A config that cannot be read counts as installed, so nothing is
  /// deleted on a guess.
  Future<bool> _stillInstalled(String key) async {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    if (!ref.mounted) return true;
    try {
      return _isInstalled(await loadConfig(), key);
    } catch (e, stack) {
      AppLog.error('Reading the installed games failed', error: e, stack: stack);
      return true;
    }
  }

  Future<void> _deletePackQuietly(String key) async {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    try {
      if (!await openStore().delete(key)) {
        AppLog.warn('The pack of a removed game is still there', details: key);
      }
    } catch (e, stack) {
      AppLog.error('Deleting pack $key failed', error: e, stack: stack);
    }
  }

  Future<PackStatus> _verifyQuietly(String key) async {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    try {
      return await openStore().verify(key, appVersion);
    } catch (e) {
      return PackStatus(PackState.damaged, '$e');
    }
  }

  void _setJob(String key, PackJob job) {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    if (!ref.mounted) return;
    state = state.copyWith(jobs: {...state.jobs, key: job});
  }

  /// Drops [key] from the panel once its game is gone.
  void _forget(String key) {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    if (!ref.mounted) return;
    state = state.copyWith(
      statuses: {...state.statuses}..remove(key),
      jobs: {...state.jobs}..remove(key),
    );
  }

  Future<void> _finish(String key, PackStatus status, String? error) async {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    if (!ref.mounted) return;
    if (!await _stillInstalled(key)) {
      // Removed while it downloaded: the swap just put a pack in place for
      // a game that is gone, so it goes too.
      await _deletePackQuietly(key);
      _forget(key);
      return;
    }
    if (!ref.mounted) return;
    state = state.copyWith(
      statuses: {...state.statuses, key: status},
      jobs: {...state.jobs, key: PackJob(progress: error == null ? 1 : 0, error: error)},
    );
  }
}

final packsProvider = NotifierProvider<PacksNotifier, PacksState>(PacksNotifier.new);
