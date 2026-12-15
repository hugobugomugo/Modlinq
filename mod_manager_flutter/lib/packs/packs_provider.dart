import 'dart:async';
import 'dart:isolate';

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
      await install(key);
    }
  }

  Future<List<String>> _runStartup() async {
    try {
      final config = await ApiService.getConfigService();
      final result = await PackStartup(
        config: config,
        store: PackStore(PackStore.defaultRoot()),
        appDataPath: PathHelper.getAppDataPath(),
        installDir: UpdateService.installDir().path,
        appVersion: appVersion,
      ).run();
      if (!ref.mounted) return const [];
      state = state.copyWith(statuses: result.statuses, migrated: result.migrated, ready: true);
      return result.toInstall;
    } catch (e, stack) {
      AppLog.error('Pack start-up failed', error: e, stack: stack);
      if (ref.mounted) state = state.copyWith(ready: true);
      return const [];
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
    if (state.jobs[key]?.running ?? false) return;
    _setJob(key, const PackJob(running: true));

    // A start-up sweep deletes half-finished installs, so wait for it.
    final startup = _startup;
    if (startup != null) {
      final _ = await startup;
    }

    final port = ReceivePort();
    final progress = port.listen((message) {
      if (message is double && ref.mounted) _setJob(key, PackJob(running: true, progress: message));
    });
    try {
      final config = await ApiService.getConfigService();
      await _addInstalled(config, key);
      final status = await PackInstaller(
        store: PackStore(PackStore.defaultRoot()),
        installDir: UpdateService.installDir().path,
        appVersion: appVersion,
      ).install(key, progress: port.sendPort);
      _finish(key, status, null);
    } catch (e, stack) {
      AppLog.error('Installing pack $key failed', error: e, stack: stack);
      _finish(key, await _verifyQuietly(key), '$e');
    } finally {
      await progress.cancel();
      port.close();
    }
  }

  /// Checks every installed game's pack again, e.g. after a removal.
  Future<void> refresh() async {
    try {
      final config = await ApiService.getConfigService();
      final installed = GameRegistry.installed(config);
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

  static Future<void> _addInstalled(ConfigService config, String key) async {
    final installed = [...?config.installedGames];
    if (installed.length > 64) throw StateError('installed_games has ${installed.length} entries');
    if (installed.contains(key)) return;
    if (!await config.setInstalledGames([...installed, key])) {
      throw StateError('could not save the installed games');
    }
  }

  static Future<PackStatus> _verifyQuietly(String key) async {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    try {
      return await PackStore(PackStore.defaultRoot()).verify(key, appVersion);
    } catch (e) {
      return PackStatus(PackState.damaged, '$e');
    }
  }

  void _setJob(String key, PackJob job) {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    if (!ref.mounted) return;
    state = state.copyWith(jobs: {...state.jobs, key: job});
  }

  void _finish(String key, PackStatus status, String? error) {
    if (!packKeys.contains(key)) throw ArgumentError.value(key, 'key');
    if (!ref.mounted) return;
    state = state.copyWith(
      statuses: {...state.statuses, key: status},
      jobs: {...state.jobs, key: PackJob(progress: error == null ? 1 : 0, error: error)},
    );
  }
}

final packsProvider = NotifierProvider<PacksNotifier, PacksState>(PacksNotifier.new);
